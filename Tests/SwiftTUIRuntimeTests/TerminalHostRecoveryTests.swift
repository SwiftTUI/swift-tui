#if !os(Windows)
  import Synchronization
  import Testing

  @testable import SwiftTUICore
  @testable import SwiftTUIRuntime

  /// What the terminal host does when a query, a read or a restore fails.
  @MainActor
  @Suite
  struct TerminalHostRecoveryTests {
    @Test("a query that fails leaves its capability off and the session runs")
    func failedQueries() throws {
      let controller = FaultyController()
      controller.faults.withLock { $0.reads = true }
      let host = makeHost(controller)
      let heuristic = host.appearance
      let mailbox = RuntimeIssueMailbox.Contents()
      try RuntimeIssueMailbox.$substitute.withValue(mailbox) {
        try host.enterSession()
        #expect(host.appearance == heuristic)
        #expect(host.resolvedInputCapabilities.keyboardProtocol == .classic)
        #expect(
          host.resolvedGraphicsCapabilities(probingProtocols: true).supportedProtocols.isEmpty)
        try host.exitSession()
      }
      let issue = try #require(mailbox.drain().first)
      #expect(issue.typedCode == .Terminal.queryFailed)
      #expect(issue.detail == "read")
      let repeats = try #require(mailbox.takeRepeats().first)
      #expect(repeats.repeatCount > 0)
    }

    @Test("a terminal that gives no reply is not an issue")
    func silentTerminal() throws {
      let host = makeHost(FaultyController())
      let mailbox = RuntimeIssueMailbox.Contents()
      try RuntimeIssueMailbox.$substitute.withValue(mailbox) {
        try host.enterSession()
        _ = host.resolvedGraphicsCapabilities(probingProtocols: true)
        try host.exitSession()
      }
      #expect(mailbox.drain().isEmpty)
    }

    @Test("a colour reply that holds no colour leaves the colour of the heuristic")
    func unreadableColour() throws {
      let controller = FaultyController()
      controller.faults.withLock { $0.reply = Array("\u{1B}]10;teal-ish\u{07}".utf8) }
      let host = makeHost(controller)
      let heuristic = host.appearance
      let mailbox = RuntimeIssueMailbox.Contents()
      try RuntimeIssueMailbox.$substitute.withValue(mailbox) {
        try host.enterSession()
        #expect(host.appearance.foregroundColor == heuristic.foregroundColor)
        try host.exitSession()
      }
      let issues = mailbox.drain()
      #expect(issues.map(\.typedCode) == [.Terminal.unreadableReply], "\(issues)")
      #expect(issues.first?.detail?.contains("teal-ish") == true, "\(issues)")
    }

    @Test(
      "a size that cannot be read is the fallback size",
      arguments: [true, false])
    func unreadableSize(isTerminal: Bool) {
      let controller = FaultyController()
      controller.faults.withLock {
        $0.size = true
        $0.isTerminal = isTerminal
      }
      let host = makeHost(controller)
      let mailbox = RuntimeIssueMailbox.Contents()
      RuntimeIssueMailbox.$substitute.withValue(mailbox) {
        for _ in 0..<3 { #expect(host.surfaceSize == CellSize(width: 80, height: 24)) }
      }
      // A pipe or a file has no size, which is not an issue.
      #expect(
        mailbox.drain().map(\.typedCode) == (isTerminal ? [.Terminal.queryFailed] : []))
      #expect(mailbox.takeRepeats().map(\.repeatCount) == (isTerminal ? [2] : []))
    }

    @Test("an entry that fails throws its own error when the rollback fails too")
    func failedRollback() {
      let controller = FaultyController()
      controller.faults.withLock {
        $0.writes = true
        $0.restores = true
      }
      let host = makeHost(controller)
      let mailbox = RuntimeIssueMailbox.Contents()
      RuntimeIssueMailbox.$substitute.withValue(mailbox) {
        #expect(throws: FaultyController.Fault.write) { try host.enterSession() }
      }
      #expect(controller.restoreCount.withLock { $0 } == 1)
      #expect(mailbox.drain().contains { $0.typedCode == .Terminal.restoreFailed })
    }

    private func makeHost(_ controller: FaultyController) -> POSIXTerminalHost {
      POSIXTerminalHost(
        inputFileDescriptor: 0, outputFileDescriptor: 1,
        fallbackSize: CellSize(width: 80, height: 24), controller: controller,
        capabilityProfile: .trueColor, environment: [:], usesTerminalEditOperations: false,
        pointerPrecisionPolicy: .cellOnly)
    }
  }

  private final class FaultyController: TerminalControlling {
    enum Fault: Error { case read, write, size, restore }
    struct Faults {
      var isTerminal = true
      var reads = false
      var writes = false
      var size = false
      var restores = false
      var reply: [UInt8] = []
    }

    let faults = Mutex(Faults())
    let restoreCount = Mutex(0)

    func isATTY(_: Int32) -> Bool { faults.withLock(\.isTerminal) }
    func enterRawMode(input _: Int32, output _: Int32) throws -> TerminalModeSnapshot {
      TerminalModeSnapshot()
    }
    func restore(_: TerminalModeSnapshot, input _: Int32, output _: Int32) throws {
      restoreCount.withLock { $0 += 1 }
      if faults.withLock(\.restores) { throw Fault.restore }
    }
    func windowSize(of _: Int32) throws -> CellSize {
      if faults.withLock(\.size) { throw Fault.size }
      return CellSize(width: 40, height: 10)
    }
    func cellPixelSize(of _: Int32) throws -> PixelSize? { nil }
    func write(_: String, to _: Int32) throws {
      if faults.withLock(\.writes) { throw Fault.write }
    }
    func read(from _: Int32, maxBytes _: Int, timeoutMilliseconds _: Int) throws -> [UInt8] {
      if faults.withLock(\.reads) { throw Fault.read }
      return faults.withLock { faults in
        defer { faults.reply = [] }
        return faults.reply
      }
    }
  }
#endif
