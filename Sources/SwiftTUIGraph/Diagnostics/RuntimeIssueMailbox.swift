import Synchronization

/// The runtime issues that were raised outside the frame that reports them.
///
/// An event handler has no resolving frame to buffer an issue into:
/// `ViewGraph.frameRuntimeIssues` resets at `beginFrame`, before the frame
/// head reads it. Code off the main actor, such as an input parser or a writer
/// thread, reaches no run loop at all. Both record here, from any thread. The
/// next frame head drains the mailbox into that frame's issue channel. The
/// frame drains it again after its raster stage, which checks what it draws, and
/// the end of a session reports what no frame drained.
///
/// A frame that is abandoned without reporting its issues (cancelled before
/// its tail, skipped on a stale baseline, elided, aborted) returns what it
/// drained with ``requeue(_:)``, so the next reported frame surfaces them.
///
/// An issue that repeats before a frame drains it only adds to a count, so a
/// flood of bad input cannot fill the mailbox.
///
/// The mailbox belongs to the process: in a process with several graphs the
/// next frame to render surfaces the pending issues.
package enum RuntimeIssueMailbox {
  private static let process = Contents()

  /// A mailbox that stands in for the process's own in the current task. A test
  /// harness binds one, so that it gets the issues of its own scene and not
  /// those that another test left behind.
  @TaskLocal package static var substitute: Contents?

  /// The mailbox of the current task. Code that runs later in a place without
  /// the task's values, such as a dispatch queue, takes this while it still has
  /// them, and records to what it took.
  package static var current: Contents { substitute ?? process }

  /// `operation`, so that it records to the mailbox of the current task also on
  /// a dispatch queue, which has none of the values of a task.
  package static func keepingCurrent<Value>(
    _ operation: @escaping @Sendable () -> Value
  ) -> @Sendable () -> Value {
    guard let substitute else { return operation }
    return { $substitute.withValue(substitute, operation: operation) }
  }

  package static var pending: [RuntimeIssue] { current.pending }

  package static func record(_ issue: RuntimeIssue) {
    let named = ViewNodeContext.withEvaluatingNode { node in
      node.ownerGraph?.namingAuthor(of: issue) ?? issue
    }
    let issue = named ?? issue
    RuntimeIssueTrap.check(issue)
    current.record(issue)
  }

  /// Records the issue that `type` raises, once in a session. A check that runs
  /// for many views in each frame uses this: a repeat costs a lookup, and makes
  /// no issue.
  package static func record(onceFor type: Any.Type, _ issue: () -> RuntimeIssue) {
    guard current.isFirst(of: type) else { return }
    record(issue())
  }

  package static func drain() -> [RuntimeIssue] { current.drain() }

  /// Returns issues a frame drained but never reported to the front of the
  /// mailbox, ahead of the ones recorded since, each once.
  package static func requeue(_ issues: [RuntimeIssue]) {
    guard !issues.isEmpty else { return }
    current.requeue(issues)
  }

  /// Takes the repeats that were counted here, for the session that ends. The
  /// next session reports each type again.
  package static func takeRepeats() -> [RuntimeIssueTally.Entry] { current.takeRepeats() }
}

extension RuntimeIssueMailbox {
  /// What one mailbox holds.
  package final class Contents: Sendable {
    private struct State {
      var pending = RuntimeIssueTally()
      /// The counts of issues that a frame has drained since.
      var repeats = RuntimeIssueTally()
      /// The types that `record(onceFor:_:)` has seen in this session.
      var types: Set<ObjectIdentifier> = []
    }

    private let state = Mutex(State())

    package init() {}

    package var pending: [RuntimeIssue] { state.withLock { $0.pending.issues } }

    /// Adds an issue that occurred `repeatCount` times after the first.
    package func record(_ issue: RuntimeIssue, repeatCount: Int = 0) {
      state.withLock { state in
        state.pending.record(issue)
        guard repeatCount > 0 else { return }
        state.pending.merge(.init(issue: issue, repeatCount: repeatCount))
      }
    }

    package func drain() -> [RuntimeIssue] {
      state.withLock { state in
        let drained = state.pending
        state.pending = RuntimeIssueTally()
        for entry in drained.repeated { state.repeats.merge(entry) }
        return drained.issues
      }
    }

    func requeue(_ issues: [RuntimeIssue]) {
      state.withLock { state in
        var restored = RuntimeIssueTally()
        for issue in issues { restored.record(issue) }
        for entry in state.pending.entries {
          restored.record(entry.issue)
          restored.merge(entry)
        }
        state.pending = restored
      }
    }

    func isFirst(of type: Any.Type) -> Bool {
      state.withLock { $0.types.insert(ObjectIdentifier(type)).inserted }
    }

    package func takeRepeats() -> [RuntimeIssueTally.Entry] {
      state.withLock { state in
        state.types = []
        return state.repeats.takeRepeated()
      }
    }
  }
}
