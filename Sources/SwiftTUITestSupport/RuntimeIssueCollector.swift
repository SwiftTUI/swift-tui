public import SwiftTUIRuntime
import Testing

/// Collects the runtime issues of the scene under test, and fails the test on
/// each issue that the test did not declare.
///
/// ``RunLoopTestHarness`` and ``ViewTestRenderer`` report to one. A test that
/// builds a run loop or a scene session itself can report to one too, with
/// ``sink``. Nothing is written to the run log.
///
/// A declaration permits an issue and does not require it. To require one,
/// check ``issues``.
@MainActor
@_spi(Testing) public final class RuntimeIssueCollector {
  /// The issues reported so far, each distinct one once, in order.
  @_spi(Testing) public var issues: [RuntimeIssue] { tally.issues }

  private var tally = RuntimeIssueTally()
  private let expectedIssues: Set<RuntimeIssue.Code>

  /// - Parameter expectedIssues: The codes of the issues that the test allows.
  @_spi(Testing) public init(expecting expectedIssues: Set<RuntimeIssue.Code> = []) {
    self.expectedIssues = expectedIssues
  }

  /// A sink that reports to this collector.
  @_spi(Testing) public var sink: RuntimeIssueSink {
    RuntimeIssueSink { [self] issue in
      guard tally.record(issue), !expectedIssues.contains(issue.typedCode) else { return }
      Issue.record("The scene raised a runtime issue that the test did not declare: \(issue)")
    }
  }
}
