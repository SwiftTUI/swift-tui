import Foundation
import Testing

@testable import SwiftTUIRuntime

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

#if canImport(Darwin) || canImport(Glibc)
  @MainActor
  @Suite("Run log", .serialized)
  struct RunLogTests {
    /// A log in a directory of its own, whose standard error is a pipe.
    @MainActor
    private final class Fixture {
      let base = NSTemporaryDirectory() + "run-log-" + UUID().uuidString
      let files: RunFiles
      let log: RunLog
      private var pipes: [Int32] = [-1, -1]

      init(base: String? = nil) throws {
        try #require(unsafe pipe(&pipes) == 0)
        _ = fcntl(pipes[0], F_SETFL, O_NONBLOCK)
        try FileManager.default.createDirectory(
          atPath: self.base, withIntermediateDirectories: true)
        files = RunFiles(
          baseDirectory: base ?? self.base, binaryName: "app",
          start: WallClockInstant(seconds: 0), processID: 7)
        log = RunLog(files: files, standardError: pipes[1])
      }

      var lines: [String] {
        get throws {
          try String(contentsOfFile: files.logPath, encoding: .utf8)
            .split(separator: "\n").map(String.init)
        }
      }

      /// What the log wrote to its standard error since the last read.
      func readStandardError() -> String { readAvailable(pipes[0]) }

      func remove() {
        for descriptor in pipes { _ = close(descriptor) }
        try? FileManager.default.removeItem(atPath: base)
      }
    }

    private static func issue(
      _ code: String, origin: RuntimeIssue.Origin = .app, message: String = "log test"
    ) -> RuntimeIssue {
      RuntimeIssue(severity: .warning, code: code, origin: origin, message: message)
    }

    @Test("each report is one line that begins with its time, in the file and on standard error")
    func reportIsOneTimedLine() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      let issue = Self.issue("test.log.one", message: "two\nlines \u{1B}[2J")
      fixture.log.report(issue)
      let line = try #require(try fixture.lines.first)
      #expect(try fixture.lines.count == 1)
      #expect(
        line.firstMatch(of: #/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z SwiftTUI runtime /#) != nil)
      #expect(line.contains("[test.log.one]"))
      #expect(!line.contains("\u{1B}"))
      #expect(fixture.readStandardError() == line + "\n")
    }

    @Test(
      "the log and stderr escape both the identity and the message on direct and mailbox reports",
      arguments: [
        RuntimeIssue.Code.Toolbar.unhostedItems, .ForEach.staleElementBindingWrite,
        .Identity.duplicateEntity,
      ], [false, true])
    func controlCharacters(code: RuntimeIssue.Code, deferred: Bool) throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      let controls = "\u{1b}\u{7}\n\u{7f}\u{9b}\u{9d}"
      let escaped = #"\u{1b}\u{7}\n\u{7f}\u{9b}\u{9d}"#
      let issue = RuntimeIssue(
        severity: .warning, code: code, origin: .app, message: "message" + controls,
        identity: testIdentity("owner" + controls))
      if deferred {
        let pending = RuntimeIssueMailbox.drain()
        defer { RuntimeIssueMailbox.requeue(pending) }
        RuntimeIssueMailbox.record(issue)
        #expect(fixture.readStandardError().isEmpty)
        fixture.log.finishRun()
      } else {
        RunLog.$substitute.withValue(fixture.log) { RuntimeIssueSink.runLog.report(issue) }
      }
      let line = try #require(try fixture.lines.first)
      #expect(try fixture.lines.count == 1)
      #expect(line.contains("[\(code)]"))
      #expect(line.contains("owner" + escaped))
      #expect(line.hasSuffix("message" + escaped))
      #expect(!line.unicodeScalars.contains { $0.value < 32 || (127...159).contains($0.value) })
      let summary = deferred && RunLog.isDebugBuild ? fixture.log.closingLine ?? "" : ""
      #expect(fixture.readStandardError() == line + "\n" + summary)
      #expect(issue.message == "message" + controls)
      #expect(issue.description.contains("owner" + controls))
      #expect(issue.description.hasSuffix(issue.message))
    }

    @Test("a report longer than a pipe takes at once still reaches standard error")
    func longReport() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      fixture.log.report(
        Self.issue("test.log.long", message: String(repeating: "long ", count: 800)))
      #expect(fixture.readStandardError() == (try fixture.lines.first ?? "") + "\n")
    }

    @Test("a run without reports leaves no file")
    func cleanRunLeavesNothing() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      fixture.log.noteForDebugRun("not a debug run")
      fixture.log.reportRepeats([])
      #expect(fixture.log.closingLine == nil)
      fixture.log.finishRun()
      #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.base).isEmpty)
      #expect(fixture.readStandardError().isEmpty)
    }

    @Test("a report with no scene is written once for each code")
    func reportWithoutSceneIsWrittenOnce() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      for _ in 0..<3 {
        fixture.log.reportWithoutScene(Self.issue("test.log.listener", origin: .host))
      }
      fixture.log.reportWithoutScene(Self.issue("test.log.other", origin: .host))
      #expect(try fixture.lines.count == 2)
      fixture.log.finishRun()
      let last = try #require(try fixture.lines.last)
      #expect(last.hasSuffix("SwiftTUI runtime repeat [test.log.listener] occurred 2 more times"))
      fixture.log.finishRun()
      #expect(try fixture.lines.count == 3, "the counts are written once")
    }

    @Test("the end of a run reports what arrived after the last session")
    func finishRunEmptiesTheMailbox() throws {
      let fixture = try Fixture()
      let pending = RuntimeIssueMailbox.drain()
      defer {
        fixture.remove()
        RuntimeIssueMailbox.requeue(pending)
      }
      RuntimeIssueMailbox.record(Self.issue("test.log.mailbox", origin: .system))
      fixture.log.finishRun()
      #expect(try fixture.lines.map { $0.contains("[test.log.mailbox]") } == [true])
      #expect(RuntimeIssueMailbox.drain().isEmpty)
    }

    @Test("many threads can report at once, and each line arrives whole")
    func concurrentReports() async throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      let log = fixture.log
      let issues = (0..<64).map { Self.issue("test.log.thread\($0)", origin: .host) }
      await withTaskGroup(of: Void.self) { group in
        for issue in issues { group.addTask { log.reportWithoutScene(issue) } }
      }
      let lines = try fixture.lines
      #expect(lines.count == 64)
      #expect(lines.allSatisfy { $0.hasSuffix("log test") })
    }

    @Test("a debug run begins its log with a header at once, and adds late facts to it")
    func debugHeader() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      fixture.log.beginDebugRun(header: ["header one", "header two"])
      fixture.log.beginDebugRun(header: ["a second session"])
      fixture.log.noteForDebugRun("terminal: no reply to a query")
      let lines = try fixture.lines
      #expect(
        lines.map { $0.drop { $0 != " " }.dropFirst() }.map(String.init) == [
          "header one", "header two", "terminal: no reply to a query",
        ])
      #expect(fixture.readStandardError().isEmpty, "the header is for the file only")
    }

    // MARK: The closing line

    @Test("the closing line counts the issues of application code, and names the file")
    func closingLine() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      fixture.log.report(Self.issue("test.log.terminal", origin: .terminal))
      fixture.log.report(Self.issue("test.log.framework", origin: .framework))
      #expect(fixture.log.closingLine == nil, "no issue of application code")
      fixture.log.report(Self.issue("test.log.app"))
      #expect(
        fixture.log.closingLine
          == "SwiftTUI: application code raised 1 runtime issue. See \(fixture.files.logPath)\n")
      fixture.log.report(Self.issue("test.log.app.second"))
      #expect(fixture.log.closingLine?.contains("raised 2 runtime issues.") == true)
      _ = fixture.readStandardError()
      fixture.log.finishRun()
      #if DEBUG
        #expect(fixture.readStandardError() == fixture.log.closingLine)
      #else
        #expect(fixture.readStandardError().isEmpty)
      #endif
    }

    @Test("a log that cannot be written says so, and standard error still gets the report")
    func unwritableLog() throws {
      let fixture = try Fixture(base: "/nonexistent-" + UUID().uuidString)
      defer { fixture.remove() }
      fixture.log.report(Self.issue("test.log.lost"))
      #expect(fixture.readStandardError().contains("test.log.lost"))
      #expect(fixture.log.closingLine?.hasSuffix("could not be written.\n") == true)
    }

    @Test("a host without files reports to standard error alone")
    func noFiles() throws {
      var pipes: [Int32] = [-1, -1]
      try #require(unsafe pipe(&pipes) == 0)
      defer { for descriptor in pipes { _ = close(descriptor) } }
      _ = fcntl(pipes[0], F_SETFL, O_NONBLOCK)
      let log = RunLog(files: nil, standardError: pipes[1])
      log.report(Self.issue("test.log.wasi"))
      #expect(log.path == nil)
      #expect(readAvailable(pipes[0]).contains("[test.log.wasi]"))
      #expect(log.closingLine == "SwiftTUI: application code raised 1 runtime issue.\n")
    }

    // MARK: The terminal that the application draws on

    @Test("a terminal that shows frames, or showed them, never gets a report")
    func presentationTerminalGetsNoReport() throws {
      DiagnosticScreenOwnership.forgetPresentedTerminalsForTesting()
      defer { DiagnosticScreenOwnership.forgetPresentedTerminalsForTesting() }
      var (master, app, viewerMaster, viewer): (Int32, Int32, Int32, Int32) = (-1, -1, -1, -1)
      try #require(unsafe openpty(&master, &app, nil, nil, nil) == 0)
      try #require(unsafe openpty(&viewerMaster, &viewer, nil, nil, nil) == 0)
      // Standard error is the same terminal through a descriptor of its own.
      let alias = dup(app)
      defer {
        for descriptor in [master, app, viewerMaster, viewer, alias] { _ = close(descriptor) }
      }
      let fixture = try Fixture()
      defer { fixture.remove() }
      let sameTerminal = RunLog(files: fixture.files, standardError: alias)
      let otherTerminal = RunLog(files: nil, standardError: viewer)

      // Before the first frame, once the host said where it will draw.
      DiagnosticScreenOwnership.protectTerminal(of: app)
      sameTerminal.report(Self.issue("test.log.before"))
      DiagnosticScreenOwnership.acquire(app)
      sameTerminal.report(Self.issue("test.log.during"))
      otherTerminal.report(Self.issue("test.log.viewer"))
      #expect(readAvailable(viewerMaster).contains("[test.log.viewer]"), "visible at once")
      DiagnosticScreenOwnership.release(app)
      sameTerminal.report(Self.issue("test.log.after"))

      #expect(readAvailable(master).isEmpty)
      #expect(try fixture.lines.count == 3)
      // A shell command that ran no session still shows its reports.
      DiagnosticScreenOwnership.forgetPresentedTerminalsForTesting()
      sameTerminal.report(Self.issue("test.log.command"))
      #expect(readAvailable(master).contains("[test.log.command]"))
    }

    @Test("a presentation that is not a known terminal protects each terminal")
    func unknownPresentationProtectsTerminals() throws {
      DiagnosticScreenOwnership.forgetPresentedTerminalsForTesting()
      defer { DiagnosticScreenOwnership.forgetPresentedTerminalsForTesting() }
      var (master, terminal): (Int32, Int32) = (-1, -1)
      try #require(unsafe openpty(&master, &terminal, nil, nil, nil) == 0)
      defer { for descriptor in [master, terminal] { _ = close(descriptor) } }
      let fixture = try Fixture()
      defer { fixture.remove() }
      DiagnosticScreenOwnership.protectTerminal(of: -1)
      #expect(!DiagnosticScreenOwnership.allowsReport(to: terminal))
      fixture.log.report(Self.issue("test.log.pipe"))
      #expect(fixture.readStandardError().contains("[test.log.pipe]"), "a pipe is no terminal")
    }
  }

  private func readAvailable(_ descriptor: Int32) -> String {
    let flags = fcntl(descriptor, F_GETFL)
    _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
    defer { _ = fcntl(descriptor, F_SETFL, flags) }
    var bytes = [UInt8](repeating: 0, count: 16_384)
    let count = bytes.withUnsafeMutableBytes { unsafe read(descriptor, $0.baseAddress, $0.count) }
    return count > 0 ? String(decoding: bytes.prefix(count), as: UTF8.self) : ""
  }
#endif
