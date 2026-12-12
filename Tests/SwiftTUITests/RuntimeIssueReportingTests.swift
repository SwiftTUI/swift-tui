@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// What a run loop does with the runtime issues its frames carry: which ones
/// reach the sink, and how often.
@MainActor
@Suite("Runtime issue reporting", .serialized)
struct RuntimeIssueReportingTests {
  private static func issue(_ code: String, at name: String = "owner") -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning, code: code, message: "reporting test issue",
      identity: testIdentity(name))
  }

  /// A button that raises one issue for each press, outside any frame, and a
  /// counter that shows how many presses were presented.
  private struct Raiser: View {
    let issues: [RuntimeIssue]
    @State private var presses = 0

    var body: some View {
      VStack {
        Text("presses \(presses)")
        Button("Raise") {
          let issue = issues[min(presses, issues.count - 1)]
          ImperativeRuntimeIssueQueue.record(issue)
          presses += 1
        }
      }
    }
  }

  private static func reported(
    pressing count: Int, raising issues: [RuntimeIssue]
  ) async throws -> [RuntimeIssue] {
    let harness = try await RuntimeIssueJourneyHarness.start(
      named: "IssueReporting", mode: .sync, showing: "presses 0"
    ) {
      Raiser(issues: issues)
    }
    defer { harness.stop() }
    for press in 1...count {
      try harness.click("Raise")
      try await harness.waitForScreen("press \(press)") { $0.contains("presses \(press)") }
    }
    try await harness.finish()
    return harness.issues.filter { $0.code.hasPrefix("test.reporting") }
  }

  @Test("an issue raised between two frames is reported with the next one")
  func dispatchTimeIssueIsReported() async throws {
    let issue = Self.issue("test.reporting.single")
    #expect(try await Self.reported(pressing: 1, raising: [issue]).map(\.code) == [issue.code])
  }

  @Test("one issue raised on three frames is reported once")
  func repeatedIssueIsReportedOnce() async throws {
    let issue = Self.issue("test.reporting.repeated")
    #expect(try await Self.reported(pressing: 3, raising: [issue]).map(\.code) == [issue.code])
  }

  @Test("issues with two codes, or at two views, are reported apart and in order")
  func distinctIssuesAreReportedApart() async throws {
    let issues = [
      Self.issue("test.reporting.first"),
      Self.issue("test.reporting.second"),
      Self.issue("test.reporting.second", at: "other"),
    ]
    let reported = try await Self.reported(pressing: 3, raising: issues)
    #expect(reported.map(\.code) == issues.map(\.code))
    #expect(reported.map(\.identity) == issues.map(\.identity))
  }
}
