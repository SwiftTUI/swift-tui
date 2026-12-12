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
      severity: .warning, code: code, origin: .app, message: "reporting test issue",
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
          RuntimeIssueMailbox.record(issue)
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

  // W4: the key of an issue is its code, its reason and its view. Garbage from
  // a terminal differs in its message and its detail only.
  @Test("issues that differ only in message or detail are one issue, and are counted")
  func floodIsCountedNotReported() async throws {
    var tally = RuntimeIssueTally()
    for byte in UInt8.min...UInt8.max {
      let first = tally.record(
        RuntimeIssue(
          severity: .warning, code: "test.reporting.flood", origin: .terminal,
          message: "byte \(byte)", detail: RuntimeIssue.detail(ofBytes: [byte])))
      #expect(first == (byte == 0))
    }
    #expect(tally.entries.map(\.repeatCount) == [255])
    #expect(tally.issues.map(\.detail) == ["\\x00"])
  }

  @Test("the end of a session hands the repeat counts to the sink")
  func repeatCountsReachTheSink() async throws {
    let issue = Self.issue("test.reporting.repeated")
    let harness = try await RuntimeIssueJourneyHarness.start(
      named: "IssueRepeats", mode: .sync, showing: "presses 0"
    ) {
      Raiser(issues: [issue])
    }
    defer { harness.stop() }
    for press in 1...3 {
      try harness.click("Raise")
      try await harness.waitForScreen("press \(press)") { $0.contains("presses \(press)") }
    }
    #expect(harness.repeats.isEmpty, "counts arrive at the end, not with each frame")
    try await harness.finish()
    #expect(
      harness.repeats.filter { $0.issue.code == issue.code }.map(\.repeatCount) == [2])
  }

  // MARK: Issues from outside the main actor

  private static func mail(_ issue: RuntimeIssue, count: Int = 1) async {
    await withTaskGroup(of: Void.self) { group in
      for _ in 0..<count {
        group.addTask { @concurrent in RuntimeIssueMailbox.record(issue) }
      }
    }
  }

  @Test("an issue from another thread is reported with the next frame, and its repeats count")
  func offMainIssueIsReportedWithTheNextFrame() async throws {
    let issue = Self.issue("test.reporting.thread")
    let harness = try await RuntimeIssueJourneyHarness.start(
      named: "IssueMailbox", mode: .sync, showing: "presses 0"
    ) {
      Raiser(issues: [Self.issue("test.reporting.other")])
    }
    defer { harness.stop() }
    await Self.mail(issue, count: 200)
    try harness.click("Raise")
    try await harness.waitForScreen("the press") { $0.contains("presses 1") }
    #expect(harness.issues.filter { $0.code == issue.code }.count == 1)
    await Self.mail(issue, count: 5)
    try await harness.finish()
    #expect(harness.issues.filter { $0.code == issue.code }.count == 1)
    #expect(harness.repeats.filter { $0.issue.code == issue.code }.map(\.repeatCount) == [204])
  }

  @Test("an issue that no frame follows is reported when the session ends")
  func offMainIssueIsReportedAtTheEnd() async throws {
    let issue = Self.issue("test.reporting.late")
    let harness = try await RuntimeIssueJourneyHarness.start(
      named: "IssueMailboxEnd", mode: .sync, showing: "presses 0"
    ) {
      Raiser(issues: [issue])
    }
    defer { harness.stop() }
    await Self.mail(issue)
    #expect(!harness.issues.contains { $0.code == issue.code })
    try await harness.finish()
    #expect(harness.issues.filter { $0.code == issue.code }.count == 1)
  }

  @Test("an abandoned frame's issues go back ahead of later ones, and keep their counts")
  func requeueKeepsOrderAndCounts() {
    let pending = RuntimeIssueMailbox.drain()
    _ = RuntimeIssueMailbox.takeRepeats()
    defer { RuntimeIssueMailbox.requeue(pending) }
    let (first, second) = (Self.issue("test.mailbox.first"), Self.issue("test.mailbox.second"))
    for _ in 0..<3 { RuntimeIssueMailbox.record(first) }
    let drained = RuntimeIssueMailbox.drain()
    RuntimeIssueMailbox.record(second)
    RuntimeIssueMailbox.record(first)
    RuntimeIssueMailbox.requeue(drained)
    #expect(RuntimeIssueMailbox.drain() == [first, second])
    #expect(RuntimeIssueMailbox.takeRepeats().map(\.repeatCount) == [3])
    #expect(RuntimeIssueMailbox.takeRepeats().isEmpty)
  }

  // MARK: Issues that a configuration carries

  @Test("the first frame reports the issues of the configuration, once")
  func configurationIssuesAreReportedWithTheFirstFrame() async throws {
    let configuration = RuntimeConfiguration.detect(
      environment: ["SWIFTTUI_COMPANION": "sometimes"], isStdoutTTY: true)
    let harness = try await RuntimeIssueJourneyHarness.start(
      named: "IssueConfiguration", mode: .sync, configuration: configuration,
      showing: "ready"
    ) {
      Text("ready")
    }
    defer { harness.stop() }
    #expect(harness.issues == configuration.issues)
    try await harness.finish()
    #expect(harness.issues == configuration.issues)
    #expect(harness.repeats.isEmpty)
  }

  // MARK: The view type that a report names

  private struct Badge: View {
    let code: String

    var body: some View {
      RuntimeIssueMailbox.record(
        RuntimeIssue(
          severity: .warning, code: code, origin: .app, message: "raised in a body"))
      return Text("badge")
    }
  }

  private struct Page: View {
    var body: some View {
      VStack {
        HStack { Badge(code: "test.author.badge") }
        Text("decorated").modifier(Decoration())
      }
    }
  }

  private struct Decoration: ViewModifier {
    func body(content: Content) -> some View {
      RuntimeIssueMailbox.record(
        RuntimeIssue(
          severity: .warning, code: "test.author.decoration", origin: .app,
          message: "raised in a modifier"))
      return content
    }
  }

  private struct Duplicates: View {
    var body: some View {
      VStack {
        ForEach(["a", "a"], id: \.self) { Text($0) }
      }
    }
  }

  private static func viewTypes<Root: View>(
    of codes: [String], showing text: String, @ViewBuilder root: @escaping @MainActor () -> Root
  ) async throws -> [String: String] {
    let harness = try await RuntimeIssueJourneyHarness.start(
      named: "IssueAuthors", mode: .sync, showing: text, root: root)
    defer { harness.stop() }
    try await harness.finish()
    return harness.issues.reduce(into: [:]) { result, issue in
      if codes.contains(issue.code) { result[issue.code] = issue.viewType }
    }
  }

  @Test("an issue names the view or the modifier whose body raised it")
  func issueNamesTheBodyThatRaisedIt() async throws {
    let types = try await Self.viewTypes(
      of: ["test.author.badge", "test.author.decoration"], showing: "badge"
    ) { Page() }
    #expect(types["test.author.badge"]?.hasSuffix(".Badge") == true, "\(types)")
    #expect(types["test.author.decoration"]?.hasSuffix(".Decoration") == true, "\(types)")
    #expect(types.values.allSatisfy { $0.hasPrefix("SwiftTUIRuntimeTests.") }, "\(types)")
  }

  @Test("an issue found after the body ran names the application's view around it")
  func lateIssueNamesTheViewAround() async throws {
    let code = RuntimeIssue.Code.Identity.duplicateEntity.rawValue
    let types = try await Self.viewTypes(of: [code], showing: "a") { Duplicates() }
    #expect(types[code]?.hasSuffix(".Duplicates") == true, "\(types)")
  }
}
