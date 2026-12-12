import SwiftTUICore
@_spi(Testing) import SwiftTUITestSupport
import Synchronization
import Testing

@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// A style is part of the environment of the views below it. A style that
/// cannot be compared counts as changed, so those views are resolved again
/// each time the modifier that applies it is. The type of the style is reported,
/// once.
@MainActor
@Suite("A style that denies reuse")
struct StyleReuseDenialTests {
  @Test("a style that is not Equatable is resolved again in each frame, and reported once")
  func opaque() throws {
    let evaluations = Evaluations()
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 12, height: 2), expecting: [.Style.reuseDenied]
    ) {
      Page(style: OpaqueStyle(evaluations: evaluations))
    }
    let first = evaluations.count
    try harness.press(KeyPress(.return))
    try harness.press(KeyPress(.return))
    #expect(harness.frame.lines.first?.contains("step 2") == true)
    #expect(evaluations.count == first + 2)
    let issue = try #require(harness.runtimeIssues.first)
    #expect(harness.runtimeIssues.count == 1)
    #expect(issue.typedCode == .Style.reuseDenied)
    #expect(issue.reason == .init(StyleReuseDenial.notEquatable))
    #expect(issue.origin == .app)
    #expect(issue.viewType?.hasSuffix(".OpaqueStyle") == true, "\(issue)")
  }

  @Test("a style that is Equatable is reused")
  func equatable() throws {
    let evaluations = Evaluations()
    let harness = try RunLoopTestHarness(size: CellSize(width: 12, height: 2)) {
      Page(style: ComparedStyle(evaluations: evaluations))
    }
    let first = evaluations.count
    try harness.press(KeyPress(.return))
    try harness.press(KeyPress(.return))
    #expect(harness.frame.lines.first?.contains("step 2") == true)
    #expect(evaluations.count == first)
  }

  @Test("each type is reported once in a session, and again in the next one")
  func sessions() {
    let mailbox = RuntimeIssueMailbox.Contents()
    let evaluations = Evaluations()
    func compare() {
      RuntimeIssueMailbox.$substitute.withValue(mailbox) {
        for _ in 0..<3 {
          let opaque = OpaqueStyle(evaluations: evaluations)
          #expect(!styleValuesAreEqualForReuse(opaque, opaque))
          #expect(!styleValuesAreEqualForReuse(OtherOpaqueStyle(), OtherOpaqueStyle()))
          let compared = ComparedStyle(evaluations: evaluations)
          #expect(styleValuesAreEqualForReuse(compared, compared))
        }
      }
    }
    compare()
    #expect(mailbox.drain().count == 2)
    compare()
    #expect(mailbox.pending.isEmpty)
    #expect(mailbox.takeRepeats().isEmpty)
    compare()
    #expect(mailbox.pending.count == 2)
  }
}

private final class Evaluations: Sendable {
  private let total = Mutex(0)
  var count: Int { total.withLock { $0 } }
  func add() { total.withLock { $0 += 1 } }
}

private struct OpaqueStyle: LabelStyle {
  let evaluations: Evaluations

  func makeBody(configuration: LabelStyleConfiguration) -> some View {
    let _ = evaluations.add()
    configuration.title
  }
}

private struct OtherOpaqueStyle: LabelStyle {
  func makeBody(configuration: LabelStyleConfiguration) -> some View { configuration.title }
}

private struct ComparedStyle: LabelStyle, Equatable {
  let evaluations: Evaluations

  static func == (lhs: Self, rhs: Self) -> Bool { lhs.evaluations === rhs.evaluations }

  func makeBody(configuration: LabelStyleConfiguration) -> some View {
    let _ = evaluations.add()
    configuration.title
  }
}

/// A button that changes the page, above a view that the change does not touch.
private struct Page<Style: LabelStyle>: View {
  let style: Style
  @State private var step = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("step \(step)") { step += 1 }.buttonStyle(.plain)
      VStack { Quiet() }.labelStyle(style)
    }
  }
}

private struct Quiet: View, Equatable {
  var body: some View { Label("quiet") { Text("*") } }
}
