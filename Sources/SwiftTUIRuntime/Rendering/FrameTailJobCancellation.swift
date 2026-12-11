import SwiftTUICore
import Synchronization

/// The state of one frame-tail job, as its cancellation token holds it.
///
/// This is the life of the job, not the ending of the frame. A frame whose job
/// completed can still be dropped or skipped at the commit stage; see
/// ``FrameEnding`` for how a frame ended. Tests read the raw values as the
/// names of the states. The diagnostics columns do not print them: they print
/// the frame's ending.
package enum FrameTailJobState: String, Sendable {
  case queued
  case started
  case completed
  case cancelledBeforeStart = "cancelled_before_start"
}

/// How one frame ended.
///
/// Every frame that the run loop acquires has exactly one ending. Only
/// `committed` gives frame artifacts and a presentation.
package enum FrameEnding: CaseIterable, Equatable, Sendable {
  /// The frame ran through its commit stage.
  case committed
  /// The off-screen elision gate fired. The reduced commit ran; no tail ran
  /// and nothing was presented.
  case elided
  /// A newer render intent cancelled the tail job while the job was queued.
  /// The tail never ran, and the prepared head was abandoned.
  case cancelledBeforeStart
  /// The tail completed, and the completed-frame policy dropped the frame
  /// because a newer render intent had superseded it.
  case droppedCompleted
  /// The tail completed, but a sibling frame had committed after this frame's
  /// head was prepared. To commit the frame or to drop it would rewind the
  /// sibling's commit, so the head was discarded without a restore.
  case skippedStaleBaseline

  /// The text of the `tail_job_state` diagnostics column and of the progress
  /// probe's `tailJobState` for this ending.
  ///
  /// A stale-baseline skip prints the same text as a cancel before start;
  /// ``tailCancelReasonColumn`` tells the two apart. Tools read these strings.
  package var tailJobStateColumn: String {
    switch self {
    case .committed:
      "completed"
    case .elided:
      "-"
    case .cancelledBeforeStart, .skippedStaleBaseline:
      "cancelled_before_start"
    case .droppedCompleted:
      "dropped_completed"
    }
  }

  /// The text of the `tail_cancel_reason` diagnostics column for this ending.
  package var tailCancelReasonColumn: String {
    switch self {
    case .committed, .elided, .droppedCompleted:
      "-"
    case .cancelledBeforeStart:
      "newer_render_intent"
    case .skippedStaleBaseline:
      "stale_baseline"
    }
  }
}

/// What the cancellable render path gives the run loop for one frame: the
/// frame's ending, with the values that the run loop needs to act on it.
package enum CancellableRenderOutcome {
  case committed(CommittedFrame)
  case elided
  case cancelledBeforeStart(UncommittedFrame)
  case droppedCompleted(UncommittedFrame, CompletedFrameDropDecision)
  case skippedStaleBaseline(UncommittedFrame)

  package struct CommittedFrame {
    package var artifacts: FrameArtifacts
    package var newestDesiredGeneration: RenderGeneration
    package var completedFrameDropDecision: CompletedFrameDropDecision
  }

  /// What a frame reports when it ran a head but committed nothing.
  package struct UncommittedFrame {
    package var runtimeIssues: [RuntimeIssue]
    package var renderGeneration: RenderGeneration
    package var newestDesiredGeneration: RenderGeneration
  }

  package var ending: FrameEnding {
    switch self {
    case .committed:
      .committed
    case .elided:
      .elided
    case .cancelledBeforeStart:
      .cancelledBeforeStart
    case .droppedCompleted:
      .droppedCompleted
    case .skippedStaleBaseline:
      .skippedStaleBaseline
    }
  }

  /// The committed frame's artifacts; `nil` for every other ending.
  package var artifacts: FrameArtifacts? {
    guard case .committed(let frame) = self else {
      return nil
    }
    return frame.artifacts
  }

  /// The completed-frame policy's decision, for the two endings that reach it.
  package var completedFrameDropDecision: CompletedFrameDropDecision? {
    switch self {
    case .committed(let frame):
      frame.completedFrameDropDecision
    case .droppedCompleted(_, let decision):
      decision
    case .elided, .cancelledBeforeStart, .skippedStaleBaseline:
      nil
    }
  }
}

final class FrameTailJobCancellationToken: Sendable {
  private struct State: Sendable {
    var jobState: FrameTailJobState = .queued
    var nextWaiterID: UInt64 = 0
    var waiters: [UInt64: CheckedContinuation<FrameTailJobState, Never>] = [:]
    var queueExitObservers: [@Sendable () -> Void] = []
  }

  private let state = Mutex(State())

  var currentState: FrameTailJobState {
    state.withLock(\.jobState)
  }

  func cancelBeforeStart() -> Bool {
    transitionQueued(to: .cancelledBeforeStart)
  }

  func markStarted() -> Bool {
    if transitionQueued(to: .started) {
      return true
    }

    switch currentState {
    case .queued:
      preconditionFailure("Queued frame-tail token failed to transition.")
    case .cancelledBeforeStart:
      return false
    case .started, .completed:
      return true
    }
  }

  func markCompleted() {
    state.withLock { state in
      if state.jobState == .started {
        state.jobState = .completed
      }
    }
  }

  func waitUntilLeavesQueue() async -> FrameTailJobState {
    if currentState != .queued {
      return currentState
    }

    let waiterIDLock = OSAllocatedUnfairLock<UInt64?>(uncheckedState: nil)
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        if Task.isCancelled {
          continuation.resume(returning: currentState)
          return
        }

        let immediate = state.withLock { state -> FrameTailJobState? in
          guard state.jobState == .queued else {
            return state.jobState
          }
          let waiterID = state.nextWaiterID
          state.nextWaiterID &+= 1
          state.waiters[waiterID] = continuation
          waiterIDLock.withLockUnchecked { $0 = waiterID }
          return nil
        }
        if let immediate {
          continuation.resume(returning: immediate)
          return
        }
        if Task.isCancelled,
          let waiterID = waiterIDLock.withLockUnchecked({ $0 }),
          let continuation = removeWaiter(id: waiterID)
        {
          continuation.resume(returning: currentState)
        }
      }
    } onCancel: {
      guard let waiterID = waiterIDLock.withLockUnchecked({ $0 }),
        let continuation = removeWaiter(id: waiterID)
      else {
        return
      }
      continuation.resume(returning: currentState)
    }
  }

  private func transitionQueued(
    to newState: FrameTailJobState
  ) -> Bool {
    let resumptions = state.withLock {
      state -> ([CheckedContinuation<FrameTailJobState, Never>], [@Sendable () -> Void])? in
      guard state.jobState == .queued else {
        return nil
      }
      state.jobState = newState
      let waiters = Array(state.waiters.values)
      state.waiters.removeAll(keepingCapacity: true)
      let observers = state.queueExitObservers
      state.queueExitObservers.removeAll(keepingCapacity: true)
      return (waiters, observers)
    }

    guard let (waiters, observers) = resumptions else {
      return false
    }
    for waiter in waiters {
      waiter.resume(returning: newState)
    }
    for observer in observers {
      observer()
    }
    return true
  }

  private func removeWaiter(
    id: UInt64
  ) -> CheckedContinuation<FrameTailJobState, Never>? {
    state.withLock { state in
      state.waiters.removeValue(forKey: id)
    }
  }
}

/// The token doubles as the release latch for the queued-cancellation
/// signal wait: that wait holds only while the job sits in the queue, so any
/// queue exit — worker start or cancel-before-start — retires it without
/// cancelling the waiting task (`swift-tui-org/docs/swift-tui/KNOWN-TEST-FLAKES.md` entry 14).
extension FrameTailJobCancellationToken: PendingFrameWaitReleasing {
  var isReleased: Bool {
    currentState != .queued
  }

  func onRelease(_ waker: @escaping @Sendable () -> Void) {
    let fireInline = state.withLock { state -> Bool in
      guard state.jobState == .queued else {
        return true
      }
      state.queueExitObservers.append(waker)
      return false
    }
    if fireInline {
      waker()
    }
  }
}
