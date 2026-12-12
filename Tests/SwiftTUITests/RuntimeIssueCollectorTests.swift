@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// The two harnesses that a package outside SwiftTUI tests its views with fail
/// a test on a runtime issue that the test did not declare.
@MainActor
@Suite("Runtime issues in test support")
struct RuntimeIssueCollectorTests {
  private struct Rows: View {
    var names: [String]
    var body: some View {
      VStack {
        ForEach(names, id: \.self) { Text($0) }
      }
    }
  }

  private static let size = CellSize(width: 20, height: 4)

  private nonisolated static func mentions(_ code: RuntimeIssue.Code) -> @Sendable (Issue) -> Bool {
    { issue in
      issue.comments.contains {
        $0.rawValue.contains("did not declare") && $0.rawValue.contains("[\(code.rawValue)]")
      }
    }
  }

  @Test("an undeclared issue fails a test that drives a scene")
  func harnessFailsOnAnUndeclaredIssue() throws {
    try withKnownIssue {
      let harness = try RunLoopTestHarness(size: Self.size) { Rows(names: ["same", "same"]) }
      defer { harness.shutdown() }
      #expect(harness.runtimeIssues.map(\.typedCode) == [.Identity.duplicateEntity])
    } matching: {
      Self.mentions(.Identity.duplicateEntity)($0)
    }
  }

  @Test("an undeclared issue fails a test that renders a view, once for each view")
  func rendererFailsOnAnUndeclaredIssue() {
    let renderer = ViewTestRenderer()
    withKnownIssue {
      _ = renderer.render(Rows(names: ["same", "same"]))
    } matching: {
      Self.mentions(.Identity.duplicateEntity)($0)
    }
    _ = renderer.render(Rows(names: ["same", "same"]))
    #expect(renderer.runtimeIssues.map(\.typedCode) == [.Identity.duplicateEntity])
  }

  @Test("a declared issue does not fail the test, and the test can read it")
  func declaredIssuesPass() throws {
    let harness = try RunLoopTestHarness(
      size: Self.size, expecting: [.Identity.duplicateEntity]
    ) {
      Rows(names: ["same", "same"])
    }
    defer { harness.shutdown() }
    let renderer = ViewTestRenderer(expecting: [.Identity.duplicateEntity])
    _ = renderer.render(Rows(names: ["same", "same"]))
    for issues in [harness.runtimeIssues, renderer.runtimeIssues] {
      #expect(issues.map(\.origin) == [.app])
      #expect(issues.first?.viewType?.hasSuffix("Rows") == true, "\(issues)")
    }
  }

  @Test("an issue that another test left behind does not fail this one")
  func issuesOfOtherTestsAreNotCollected() throws {
    try RuntimeIssueMailbox.$substitute.withValue(RuntimeIssueMailbox.Contents()) {
      RuntimeIssueMailbox.record(
        RuntimeIssue(
          severity: .warning, code: "test.leftover", origin: .app, message: "of another test"))
      let harness = try RunLoopTestHarness(size: Self.size) { Rows(names: ["one", "two"]) }
      harness.shutdown()
      _ = ViewTestRenderer().render(Rows(names: ["one", "two"]))
      #expect(harness.runtimeIssues.isEmpty)
      #expect(RuntimeIssueMailbox.pending.map(\.code) == ["test.leftover"])
    }
  }

  @Test("the end of a driven session reports what its last action raised")
  func shutdownReportsTheLastAction() throws {
    struct Raiser: View {
      var body: some View {
        Button("Raise") {
          RuntimeIssueMailbox.record(
            RuntimeIssue(
              severity: .warning, code: "test.lastAction", origin: .app, message: "raised"))
        }
      }
    }
    let harness = try RunLoopTestHarness(
      size: Self.size, expecting: [RuntimeIssue.Code(rawValue: "test.lastAction")]
    ) {
      Raiser()
    }
    try harness.press(KeyPress(.return))
    harness.shutdown()
    #expect(harness.runtimeIssues.map(\.code) == ["test.lastAction"])
  }
}
