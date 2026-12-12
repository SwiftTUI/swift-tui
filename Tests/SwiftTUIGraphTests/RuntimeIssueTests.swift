import Testing

@testable import SwiftTUIGraph
@testable import SwiftTUIPrimitives

@Suite("Runtime issue")
struct RuntimeIssueTests {
  private enum DropReason: String, RuntimeIssueReason {
    case unterminated
    case overlong
  }

  private static func issue(
    reason: DropReason? = nil, detail: String? = nil, identity: Identity? = nil,
    viewType: String? = nil, message: String = "dropped"
  ) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning, code: "test.input", origin: .terminal, message: message,
      reason: reason.map(RuntimeIssue.Reason.init), detail: detail, identity: identity,
      viewType: viewType)
  }

  @Test("the description names the origin, the view, its type, the reason and the detail")
  func descriptionNamesEveryField() {
    let full = Self.issue(
      reason: .overlong, detail: "\u{1B}[200~", identity: Identity(components: ["root", "list"]),
      viewType: "App.Inbox")
    #expect(
      full.description
        == #"SwiftTUI runtime warning [test.input] from terminal at root/list in App.Inbox "#
        + #"(overlong) dropped [\u{1b}[200~]"#)
    #expect(
      Self.issue().description == "SwiftTUI runtime warning [test.input] from terminal dropped")
  }

  @Test("the detail holds no control character and is cut at its limit")
  func detailIsEscapedAndBounded() throws {
    let hostile = try #require(
      Self.issue(detail: "\u{1B}]0;title\u{07}\r\n" + String(repeating: "é", count: 4_000)).detail)
    #expect(hostile.hasPrefix(#"\u{1b}]0;title\u{7}\r\n"#))
    #expect(hostile.hasSuffix("é..."))
    #expect(hostile.utf8.count <= RuntimeIssue.maximumDetailBytes)
    #expect(
      !hostile.unicodeScalars.contains { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) })
    let exact = String(repeating: "x", count: RuntimeIssue.maximumDetailBytes)
    #expect(Self.issue(detail: exact).detail == exact)
    #expect(Self.issue(detail: exact + "x").detail?.utf8.count == RuntimeIssue.maximumDetailBytes)
  }

  @Test("bytes become printable text")
  func bytesBecomeText() {
    #expect(
      RuntimeIssue.detail(ofBytes: [0x1B, 0x5B, 0x41, 0x5C, 0xFF, 0x00]) == #"\x1b[A\\\xff\x00"#)
    #expect(
      RuntimeIssue.detail(ofBytes: repeatElement(0xFF, count: 1_000_000)).utf8.count
        <= RuntimeIssue.maximumDetailBytes + 4)
  }

  @Test("code, reason and view make an issue; message and detail do not")
  func keyIsCodeReasonAndView() {
    let root = Identity(components: ["root"])
    var tally = RuntimeIssueTally()
    let isFirst = [
      Self.issue(reason: .overlong, detail: "1", identity: root),
      Self.issue(reason: .overlong, detail: "2", identity: root),
      Self.issue(reason: .overlong, identity: root, message: "other words"),
      Self.issue(reason: .unterminated, identity: root),
      Self.issue(reason: .overlong),
      Self.issue(reason: .overlong, identity: root, viewType: "App.Inbox"),
    ].map { tally.record($0) }
    #expect(isFirst == [true, false, false, true, true, true])
    #expect(tally.entries.map(\.repeatCount) == [2, 0, 0, 0])
    #expect(tally.issues.first?.detail == "1", "the first occurrence keeps its detail")
    #expect(tally.repeated.map(\.repeatCount) == [2])
  }

  @Test("merged counts add up and do not overflow")
  func mergedCounts() {
    var tally = RuntimeIssueTally()
    tally.merge(.init(issue: Self.issue(), repeatCount: 4))
    tally.merge(.init(issue: Self.issue(), repeatCount: 3))
    #expect(tally.entries.map(\.repeatCount) == [7])
    tally.merge(.init(issue: Self.issue(), repeatCount: .max))
    #expect(tally.entries.map(\.repeatCount) == [.max])
  }

  @Test(
    "a declaration is the framework's by its module",
    arguments: [
      ("SwiftTUIViews.Toggle", true),
      ("SwiftTUIViews.VStack<App.Page>", true),
      ("(extension in SwiftTUIViews):SwiftTUICore.Image.Frame", true),
      ("App.Page", false),
      ("App.Wrapper<SwiftTUIViews.Text>", false),
      ("(extension in App):SwiftTUIViews.Text.Badge", false),
      ("App.(private).Row", false),
      ("SwiftTUIRuntimeTests.Probe", false),
    ])
  func frameworkDeclarations(name: String, isFramework: Bool) {
    #expect(AuthoredBodyType.isFrameworkDeclaration(name) == isFramework)
  }
}
