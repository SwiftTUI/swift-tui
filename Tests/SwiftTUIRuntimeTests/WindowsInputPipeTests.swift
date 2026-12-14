#if os(Windows)
  import CRT
  @_spi(Testing) import SwiftTUITestSupport
  import Testing

  @testable import SwiftTUIRuntime

  @MainActor
  @Suite(.timeLimit(.minutes(1)))
  struct WindowsInputPipeTests {
    @Test("redirected UTF-8 input reaches both streams and finishes", arguments: [false, true])
    func bytesAndEOF(terminalEvents: Bool) async throws {
      let pipe = try WindowsPipeFixture()
      let reader = InputReader(fileDescriptor: pipe.input)
      try pipe.write("é😀q")
      pipe.finish()
      var keys: [KeyPress] = []
      if terminalEvents {
        for await event in reader.inputEvents() {
          if case .key(let key) = event { keys.append(key) }
        }
      } else {
        for await key in reader.events() { keys.append(key) }
      }
      #expect(
        keys == [KeyPress(.character("é")), KeyPress(.character("😀")), KeyPress(.character("q"))])
    }

    @Test("a missing console descriptor ends input without calling the CRT")
    func missingConsole() {
      let controller = WindowsTerminalController()
      #expect(!controller.isATTY(-1))
      #expect(throws: WindowsConsoleReadError(code: 6)) {
        _ = try controller.read(from: -1, maxBytes: 32, timeoutMilliseconds: 0)
      }
      #expect(readWindowsRedirectedInputChunk(from: -1, maxBytes: 32) == .endOfFile)
    }

    @Test("a denied Windows read reports once and finishes", arguments: [false, true])
    func deniedRead(terminalEvents: Bool) async throws {
      let pipe = try WindowsPipeFixture()
      // The write end is a valid handle, but PeekNamedPipe requires read access.
      let reader = InputReader(fileDescriptor: pipe.output)
      let mailbox = RuntimeIssueMailbox.Contents()
      var count = 0
      if terminalEvents {
        let events = RuntimeIssueMailbox.$substitute.withValue(mailbox) { reader.inputEvents() }
        for await _ in events { count += 1 }
      } else {
        let events = RuntimeIssueMailbox.$substitute.withValue(mailbox) { reader.events() }
        for await _ in events { count += 1 }
      }
      #expect(count == 0)
      let issues = mailbox.drain()
      #expect(issues.map(\.typedCode) == [.Input.readFailed])
      #expect(issues.first?.detail == "Win32 error 5")
    }

    @Test("a Windows pipe that nobody reads cannot hold the console writer past its deadline")
    func blockedWrite() throws {
      let pipe = try WindowsPipeFixture()
      let controller = WindowsTerminalController()
      // The fixture requests a 4 KiB pipe. Keep both ends open and never
      // read from it. A large write must encounter backpressure.
      let output = String(repeating: "w", count: 1_048_576)
      let start = ContinuousClock.now
      let budget = TerminalWriteBudget(deadline: start + .milliseconds(100))
      #expect(throws: TerminalHostError.failedToWrite(errno: ETIMEDOUT)) {
        try controller.write(output, to: pipe.output, budget: budget)
      }
      #expect(budget.expired)
      #expect(start.duration(to: .now) < .seconds(2))
    }

    @Test("an idle redirected pipe remains cancellable")
    func idlePipeCancellation() async throws {
      let pipe = try WindowsPipeFixture()
      let reader = InputReader(fileDescriptor: pipe.input)
      let started = AsyncEvent()
      let consumer = Task {
        let stream = reader.inputEvents()
        started.fire()
        for await _ in stream {}
      }
      await started.wait()
      consumer.cancel()
      await consumer.value
    }

    @Test("a suspended pipe reader leaves the external operation's bytes untouched")
    func handoffOwnsInput() async throws {
      let pipe = try WindowsPipeFixture()
      let reader = InputReader(fileDescriptor: pipe.input)
      let stream = reader.events()
      let operation: @MainActor @Sendable () async throws -> Void = {
        try pipe.write("a")
        #expect(readWindowsRedirectedInputChunk(from: pipe.input, maxBytes: 512) == .bytes([0x61]))
      }
      try await reader.withInputSuspended(operation)
      try pipe.write("q")
      pipe.finish()
      var keys: [KeyPress] = []
      for await key in stream { keys.append(key) }
      #expect(keys == [KeyPress(.character("q"))])
    }
  }

  @MainActor
  private final class WindowsPipeFixture {
    let input: Int32
    private(set) var output: Int32

    init() throws {
      var descriptors: [Int32] = [-1, -1]
      try #require(openTestPipe(&descriptors) == 0)
      input = descriptors[0]
      output = descriptors[1]
    }

    func write(_ text: String) throws {
      let bytes = Array(text.utf8)
      let written = bytes.withUnsafeBufferPointer {
        unsafe _write(output, $0.baseAddress, UInt32($0.count))
      }
      try #require(written == bytes.count)
    }

    func finish() {
      closeTestDescriptor(output)
      output = -1
    }

    deinit {
      closeTestDescriptor(input)
      if output >= 0 { closeTestDescriptor(output) }
    }
  }
#endif
