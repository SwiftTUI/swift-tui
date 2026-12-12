/// Why a boundary parser dropped a part of its input.
///
/// A parser returns a case of an enum of this kind, and not `nil`, so that the
/// compiler makes its caller handle the drop.
package protocol DropReason: RuntimeIssueReason, Error {
  /// The issue that reports the drop. `detail` is what the first occurrence
  /// held.
  func issue(detail: String?) -> RuntimeIssue
}

/// The input that a boundary parser dropped since its owner last reported it:
/// for each reason, what the first occurrence held and how often it came again.
///
/// The parser adds to the tally, and its owner reports it once for each read.
/// A flood of bad bytes therefore takes one lock for each read and builds one
/// text for each reason. A parser that drops nothing does no work here.
package struct DropTally<Reason: DropReason>: Sendable {
  private var entries: [(reason: Reason, detail: String?, repeatCount: Int)] = []

  package init() {}

  /// The reasons of the drops that are not reported yet.
  package var reasons: [Reason] { entries.map(\.reason) }

  package mutating func add(_ reason: Reason, detail: @autoclosure () -> String? = nil) {
    if let index = entries.firstIndex(where: { $0.reason == reason }) {
      entries[index].repeatCount += 1
    } else {
      entries.append((reason, detail(), 0))
    }
  }

  /// Hands the drops to `mailbox` and forgets them.
  package mutating func report(to mailbox: RuntimeIssueMailbox.Contents) {
    guard !entries.isEmpty else { return }
    for entry in entries {
      mailbox.record(entry.reason.issue(detail: entry.detail), repeatCount: entry.repeatCount)
    }
    entries.removeAll(keepingCapacity: true)
  }
}
