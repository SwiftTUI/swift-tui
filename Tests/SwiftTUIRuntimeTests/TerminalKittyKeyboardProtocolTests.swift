import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime

#if canImport(Darwin) || canImport(Glibc)
  import Dispatch
  @_spi(Testing) import SwiftTUITestSupport
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

/// Host-side Kitty keyboard protocol enablement, including the probe
/// (`CSI ? u` piggybacking `CSI c`), the flag push after entering the
/// alternate screen, and the pop before leaving it.
@MainActor
@Suite
struct TerminalKittyKeyboardProtocolTests {
  @Test("Modified F12 and Control+Command never become reader mode or reader exit commands")
  func readerGuards() throws {
    let controller = ProtocolMockTerminalController()
    let terminal = makeHost(controller: controller)
    let host = TerminalReaderHost(terminal: terminal, enabled: false)
    let input = TerminalReaderInput(source: InputReader(), host: host)
    let modified = InputEvent.key(.functionKey(12), modifiers: .command)
    #expect(try input.process(modified).events == [modified])
    #expect(!host.isReading)
    _ = try input.process(.key(.functionKey(12)))
    #expect(host.isReading)
    for modifier in [EventModifiers.command, .meta, .hyper, .shift, .alt] {
      let result = try input.process(.key(.character("c"), modifiers: [.ctrl, modifier]))
      #expect(!result.exit && result.events.isEmpty)
    }
    #expect(try input.process(.key(.character("c"), modifiers: .ctrl)).exit)
  }

  @Test("reader commands use base letters only when the primary chord is unbound")
  func readerBaseLetters() throws {
    let host = TerminalReaderHost(
      terminal: makeHost(controller: ProtocolMockTerminalController()), enabled: true)
    let input = TerminalReaderInput(source: InputReader(), host: host)
    func control(_ primary: Character, _ base: Character) -> InputEvent {
      .key(
        KeyPress(.character(primary), modifiers: .ctrl, metadata: .init(baseKey: .character(base))))
    }
    _ = try input.process(.key(.character("ф")))
    #expect(host.commandIsBeingTyped)
    #expect(try !input.process(control("в", "d")).exit)
    #expect(try !input.process(control("г", "u")).exit)
    #expect(!host.commandIsBeingTyped)
    #expect(try !input.process(control("u", "c")).exit)
    #expect(try input.process(control("в", "d")).exit)
    #expect(try input.process(control("с", "c")).exit)
  }

  @Test("reader mode retains terminal history, suppresses probes and restores normal input on exit")
  func readerMode() throws {
    let controller = ProtocolMockTerminalController(readResponses: [])
    let host = makeHost(controller: controller)
    host.readerMode = true
    try host.enterSession()
    try host.exitSession()
    let output = controller.writes.joined()
    #expect(output.contains("\u{001B}[?2004h"))
    #expect(output.contains("\u{001B}[?2004l"))
    #expect(!output.contains("1049") && !output.contains("1002") && !output.contains("[2J"))
    #expect(!output.contains("[?u"))
  }

  private static func report(_ flags: Int) -> [UInt8] {
    Array("\u{1B}[?\(flags)u\u{1B}[?62;4c".utf8)
  }
  private static let query = "\u{1B}[?u\u{1B}[c"
  private static let push5 = "\u{1B}[>5u"
  private static let push1 = "\u{1B}[>1u"
  private static let pop = "\u{1B}[<u"
  private static let flagsReportWithDeviceAttributes = Array(
    "\u{001B}[?1u\u{001B}[?62;4c".utf8
  )
  private static let deviceAttributesOnly = Array("\u{001B}[?62;4c".utf8)

  @Test("Supporting terminals get the enhancement push after the alternate screen")
  func supportingTerminalGetsPush() throws {
    let controller = ProtocolMockTerminalController(
      readResponses: [Self.report(0), Self.report(5)]
    )
    let host = makeHost(controller: controller)

    try host.enterSession()
    #expect(host.keyboardFlags == 5)
    #expect(host.resolvedInputCapabilities.keyboardProtocol == .kitty)
    try host.exitSession()
    #expect(host.resolvedInputCapabilities.keyboardProtocol == .classic)

    let output = controller.writes.joined()
    let altScreenRange = try #require(output.firstLiteralRange(of: "\u{001B}[?1049h"))
    let pushRange = try #require(output.firstLiteralRange(of: Self.push5))
    #expect(altScreenRange.upperBound <= pushRange.lowerBound)
  }

  @Test("Disabling raw mode pops the enhancement before leaving the alternate screen")
  func exitSessionPopsBeforeAlternateScreenExit() throws {
    let controller = ProtocolMockTerminalController(
      readResponses: [Self.report(0), Self.report(5)]
    )
    let host = makeHost(controller: controller)

    try host.enterSession()
    try host.exitSession()

    let output = controller.writes.joined()
    let popRange = try #require(output.firstLiteralRange(of: "\u{001B}[<u"))
    let exitRange = try #require(output.firstLiteralRange(of: "\u{001B}[?1049l"))
    #expect(popRange.upperBound <= exitRange.lowerBound)
  }

  @Test("Terminals without the protocol get no push and no pop")
  func unsupportingTerminalGetsNoPush() throws {
    let controller = ProtocolMockTerminalController(
      readResponses: [Self.deviceAttributesOnly]
    )
    let host = makeHost(controller: controller)

    try host.enterSession()
    try host.exitSession()

    let output = controller.writes.joined()
    // The probe itself ran (DA-terminated), but no flags were pushed.
    #expect(output.contains("\u{001B}[?u"))
    #expect(!output.contains(Self.push5))
    #expect(!output.contains("\u{001B}[<u"))
  }

  @Test("SWIFTTUI_KITTY_KEYBOARD=0 suppresses the probe entirely")
  func killSwitchSuppressesProbe() throws {
    let controller = ProtocolMockTerminalController(
      readResponses: [Self.report(0), Self.report(5)]
    )
    let host = makeHost(
      controller: controller,
      environment: ["TERM": "xterm-kitty", "SWIFTTUI_KITTY_KEYBOARD": "0"]
    )

    try host.enterSession()
    try host.exitSession()

    let output = controller.writes.joined()
    #expect(!output.contains("\u{001B}[?u"))
    #expect(!output.contains(Self.push5))
  }

  @Test("Terminal multiplexers suppress the probe (tmux owns the panes)")
  func multiplexerSuppressesProbe() throws {
    let controller = ProtocolMockTerminalController(
      readResponses: [Self.report(0), Self.report(5)]
    )
    let host = makeHost(
      controller: controller,
      environment: ["TERM": "xterm-kitty", "TMUX": "/tmp/tmux-1000/default,42,0"]
    )

    try host.enterSession()
    try host.exitSession()

    let output = controller.writes.joined()
    #expect(!output.contains("\u{001B}[?u"))
    #expect(!output.contains(Self.push5))
  }

  @Test(
    "Orderly exit ends synchronized output only after an incomplete frame", arguments: [0, 1, 2])
  func synchronizedOutputCleanup(failure: Int) throws {
    let controller = ProtocolMockTerminalController()
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0, outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24), controller: controller,
      capabilityProfile: .init(
        glyphLevel: .unicode, colorLevel: .none, emitsStyleEscapeSequences: false,
        supportsSynchronizedOutput: true),
      environment: ["TERM": "xterm-kitty"], keyboardReporting: .classic)
    host.capabilityProbe.hasProbedAppearance = true
    try host.enterSession()
    defer { try? host.exitSession() }
    let frame = RasterSurface(size: .init(width: 4, height: 1), lines: ["test"])
    controller.failNextFrame.value = failure != 0
    _ = try host.present(frame)
    if failure != 0 {
      #expect(throws: TerminalHostError.self) { try host.drainPendingOutput() }
    }
    if failure == 2 { _ = try host.present(frame) }
    try host.exitSession()
    let reset = try #require(controller.writes.last)
    #expect(reset.contains(TerminalEscapeSequences.exitAlternateScreen))
    #expect(reset.contains(TerminalEscapeSequences.endSynchronizedOutput) == (failure == 1))
    if failure == 0 {
      let endings = controller.writes.filter {
        $0.hasSuffix(TerminalEscapeSequences.endSynchronizedOutput)
      }
      #expect(endings.count == 1)
    }
  }

  @Test("Crash-path reset bytes include the pop while pushed")
  func processExitResetIncludesPop() {
    let reset = TerminalEscapeSequences.processExitReset(
      mouseCoordinateMode: .cells,
      hoverEnabled: false,
      kittyKeyboardPushed: true
    )
    let popRange = reset.firstLiteralRange(of: "\u{001B}[<u")
    #expect(reset.hasPrefix(TerminalEscapeSequences.endSynchronizedOutput))
    let exitRange = reset.firstLiteralRange(of: "\u{001B}[?1049l")
    #expect(popRange != nil)
    #expect(exitRange != nil)
    if let popRange, let exitRange {
      #expect(popRange.upperBound <= exitRange.lowerBound)
    }

    let unpushed = TerminalEscapeSequences.processExitReset(
      mouseCoordinateMode: .cells,
      hoverEnabled: false,
      kittyKeyboardPushed: false
    )
    #expect(!unpushed.contains("\u{001B}[<u"))
  }

  @Test("Flags report parsing tolerates the piggybacked device attributes")
  func flagsReportParsing() {
    #expect(parseKittyKeyboardFlagsReport(from: Self.flagsReportWithDeviceAttributes) == 1)
    #expect(parseKittyKeyboardFlagsReport(from: Self.deviceAttributesOnly) == nil)
    #expect(parseKittyKeyboardFlagsReport(from: []) == nil)
    // DA arriving before the flags report must not mask it.
    #expect(
      parseKittyKeyboardFlagsReport(
        from: Array("\u{001B}[?62;4c\u{001B}[?5u".utf8)
      ) == 5
    )
  }

  @Test("Readback confirms a subset, retries one insufficient reply, or restores on timeout")
  func confirmFlags() throws {
    let query = Self.query
    let push5 = Self.push5
    let push1 = Self.push1
    let pop = Self.pop
    let first = query + push5 + query + pop
    let retry = first + push1 + query + pop
    let cases: [([Int], Int?, String)] = [
      ([], nil, query), ([0], nil, first), ([5, 1], 1, first), ([0, 5], 5, first),
      ([0, 4, 1], 1, retry), ([0, 4, 4], nil, retry), ([1, 0], nil, retry),
    ]
    for (replies, expected, trace) in cases {
      let controller = ProtocolMockTerminalController(readResponses: replies.map(Self.report))
      let host = makeHost(controller: controller)
      try host.enterSession()
      #expect(host.keyboardFlags == expected)
      #expect(
        host.resolvedInputCapabilities.keyboardProtocol == (expected == nil ? .classic : .kitty))
      try host.exitSession()
      #expect(keyboardTraffic(controller) == trace)
    }
  }

  @Test("A probe never starts inside queued paste or OSC bytes from a previous query")
  func pendingProbeInput() throws {
    let escape = "\u{1B}"
    for (start, end) in [
      ("\(escape)[200~", "\(escape)[201~"),
      ("\(escape)]5522;", "\(escape)\\"),
    ] {
      let controller = ProtocolMockTerminalController(readResponses: [
        Self.report(0), Self.report(5),
      ])
      let host = makeHost(controller: controller)
      let reader = InputReader()
      host.inputSuspensionGate = reader
      reader.replayProbeInput(Array(start.utf8))
      try host.enterSession()
      #expect(host.keyboardFlags == nil)
      try host.exitSession()
      #expect(keyboardTraffic(controller).isEmpty)
      reader.replayProbeInput(Self.report(0) + Array(end.utf8))
      // Complete queued input no longer prevents a fresh session's query.
      try host.enterSession()
      #expect(host.keyboardFlags == 5)
      try host.exitSession()
      #expect(keyboardTraffic(controller) == Self.query + Self.push5 + Self.query + Self.pop)
    }
  }

  @Test("A flags reply followed by a partial paste cannot start a speculative push")
  func pendingPasteBeforeReadback() throws {
    let controller = ProtocolMockTerminalController(readResponses: [
      Self.report(0) + Array("\u{1B}[200~".utf8), Self.report(5),
    ])
    let host = makeHost(controller: controller)
    let reader = InputReader()
    host.inputSuspensionGate = reader
    try host.enterSession()
    #expect(host.keyboardFlags == nil)
    try host.exitSession()
    #expect(keyboardTraffic(controller) == Self.query)
    #expect(reader.hasIncompleteEnvelope)
  }

  @Test("A hint only selects the decoder and never changes the terminal")
  func hintsAndClassic() throws {
    for hint in [nil, TerminalKeyboardProtocol.kitty, .xterm, .classic] {
      let controller = ProtocolMockTerminalController(readResponses: [Self.report(0)])
      let host = makeHost(controller: controller)
      host.keyboardReporting = hint == nil ? .classic : .kitty
      host.keyboardProtocolHint = hint
      try host.enterSession()
      #expect(host.resolvedInputCapabilities.keyboardProtocol == (hint ?? .classic))
      try host.exitSession()
      #expect(keyboardTraffic(controller).isEmpty)
    }
  }

  @Test("Multiplexers require an explicit pane-local query and a positive response")
  func multiplexerOptIn() throws {
    for environment in [["STY": "1234.session"], ["TERM": "tmux"], ["TERM": "screen-256color"]] {
      let controller = ProtocolMockTerminalController(readResponses: [
        Self.deviceAttributesOnly, Self.report(0), Self.report(5),
      ])
      let host = makeHost(controller: controller, environment: environment)
      try host.enterSession()
      try host.exitSession()
      #expect(keyboardTraffic(controller).isEmpty)
      host.keyboardReporting = .kitty
      try host.enterSession()
      #expect(host.keyboardFlags == nil)
      try host.exitSession()
      #expect(keyboardTraffic(controller) == Self.query)
      try host.enterSession()
      #expect(host.keyboardFlags == 5)
      try host.exitSession()
      #expect(
        keyboardTraffic(controller) == Self.query + Self.query + Self.push5 + Self.query + Self.pop)
      #expect(!controller.writes.joined().contains("\u{1B}P"))
    }
  }

  @Test("Reader switches restore the old screen and reprobe each new screen")
  func readerSwitch() throws {
    let controller = ProtocolMockTerminalController(
      readResponses: [0, 5, 0, 1].flatMap { Self.report($0).map { [$0] } })
    let host = makeHost(controller: controller)
    try host.enterSession()
    #expect(host.keyboardFlags == 5)
    try host.setReaderMode(true)
    #expect(host.keyboardFlags == nil)
    #expect(host.resolvedInputCapabilities.keyboardProtocol == .classic)
    let session = Self.query + Self.push5 + Self.query + Self.pop
    #expect(keyboardTraffic(controller) == session)
    try host.setReaderMode(false)
    #expect(host.keyboardFlags == 1)
    try host.exitSession()
    #expect(keyboardTraffic(controller) == session + session)
  }

  @Test("A failed push still restores its screen, a failed attribute restore never pops twice")
  func rollback() throws {
    let controller = ProtocolMockTerminalController(
      readResponses: [Self.report(0), Self.report(0), Self.report(5)])
    let host = makeHost(controller: controller)
    var crashPlans: [String] = []
    host.crashResetChanged = { crashPlans.append(String(decoding: $0, as: UTF8.self)) }
    controller.failNextPush.value = true
    #expect(throws: KittyMockFailure.self) { try host.enterSession() }
    #expect(keyboardTraffic(controller) == Self.query + Self.push5 + Self.pop)
    #expect(crashPlans.contains { $0.contains(Self.pop) })
    #expect(host.keyboardFlags == nil)
    try host.enterSession()
    controller.failNextRestore.value = true
    #expect(throws: KittyMockFailure.self) { try host.exitSession() }
    #expect(crashPlans.last?.isEmpty == true)
    try host.exitSession()
    let first = Self.query + Self.push5 + Self.pop
    #expect(keyboardTraffic(controller) == first + Self.query + Self.push5 + Self.query + Self.pop)
  }

  @Test("A query can only be answered outside another terminal envelope")
  func queryDemultiplexing() {
    let fake = "\u{1B}[?5u\u{1B}[?62;4c"
    for sample in [
      "\u{1B}[200~\(fake)\u{1B}[201~", "\u{1B}]5522;\(fake)\u{7}", "\u{1B}P\(fake)\u{1B}\\",
    ] {
      #expect(parseKittyKeyboardFlagsReport(from: Array(sample.utf8)) == nil)
      #expect(parseKittyKeyboardFlagsReport(from: Array(sample.utf8) + Self.report(0)) == 0)
    }
  }

  #if canImport(Darwin) || canImport(Glibc)
    @Test(
      "A real PTY replays keyboard and clipboard probe input once in wire order",
      .timeLimit(.minutes(1)))
    func interleavedPTY() async throws {
      var master: Int32 = -1
      var slave: Int32 = -1
      try #require(unsafe openpty(&master, &slave, nil, nil, nil) == 0)
      defer {
        _ = close(master)
        _ = close(slave)
      }
      var original = termios()
      try #require(unsafe tcgetattr(slave, &original) == 0)
      let host = POSIXTerminalHost(
        inputFileDescriptor: slave, outputFileDescriptor: slave,
        fallbackSize: .init(width: 80, height: 24), controller: POSIXTerminalController(),
        capabilityProfile: .trueColor, environment: ["TERM": "xterm-kitty"],
        mouseInputResolution: .preResolved(.cell))
      host.capabilityProbe.hasProbedAppearance = true
      let reader = InputReader(fileDescriptor: slave)
      host.inputSuspensionGate = reader
      let stream = reader.inputEvents()
      let received = LockedBox<[InputEvent]>([])
      let inputDone = AsyncEvent()
      let readDone = AsyncEvent()
      let writeDone = AsyncEvent()
      let collector = Task.detached {
        for await event in stream {
          received.withLock { $0.append(event) }
          if event == .key(.character("q")) { inputDone.fire() }
          if event == .key(.character("r")) { readDone.fire() }
          if event == .key(.character("s")) { writeDone.fire() }
        }
      }
      let drained = AsyncEvent()
      reader.setReadSourcesDrainedHandlerForTesting { drained.fire() }
      let peerDone = AsyncEvent()
      do {
        let peerReady = AsyncEvent()
        let startup = LockedBox("")
        let query = Self.query
        let osc = "\u{1B}]5522;"
        let st = "\u{1B}\\"
        let mime = "dGV4dC9wbGFpbg=="
        let read = "\(osc)type=read;\(mime)\(st)"
        let writeEnd = "\(osc)type=wdata\(st)"
        let replies = [
          (query, "a\u{1B}[1;9D\u{1B}[?0u\u{1B}[?62;4c"),
          (query, "\u{1B}]5522;ignored\u{7}b\u{1B}[1;9C\u{1B}[?5u\u{1B}[?62;4c"),
          ("\u{1B}[?5522$p", "\u{1B}[1;9A\u{1B}[?5522;2$y"),
          (
            read,
            "\(osc)type=read:status=OK\(st)r"
              + "\(osc)type=read:status=DATA:mime=\(mime);eA==\(st)"
              + "\(osc)type=read:status=DONE\(st)"
          ),
          (writeEnd, "\(osc)type=write:status=DONE\(st)s"),
        ]
        DispatchQueue.global().async { [master] in
          defer { peerDone.fire() }
          peerReady.fire()
          for (marker, reply) in replies {
            guard let observed = Self.readPTY(master, through: marker) else { return }
            if marker == query { startup.withLock { $0 += observed } }
            var bytes = Array(reply.utf8)
            guard unsafe write(master, &bytes, bytes.count) == bytes.count else { return }
          }
        }
        await peerReady.wait()
        try host.enterSession()
        defer { try? host.exitSession() }
        #expect(startup.value.hasSuffix(query + Self.push5 + query))
        try #require(host.keyboardFlags == 5)
        var raw = termios()
        try #require(unsafe tcgetattr(slave, &raw) == 0)
        #expect(raw.c_iflag & tcflag_t(IXON | IXOFF) == 0)
        #expect(raw.c_lflag & tcflag_t(ISIG) == 0)
        var bytes = Array("\u{1B}[1;10D\u{1B}[200~line\r\u{1B}[1;9A\u{1B}[201~\u{1B}[?1uq".utf8)
        try #require(unsafe write(master, &bytes, bytes.count) == bytes.count)
        await inputDone.wait()
        try #require(try host.readClipboard() == "x")
        await readDone.wait()
        try #require(try host.writeEditorClipboard("x") == .confirmed)
        await peerDone.wait()
        await writeDone.wait()
        #expect(
          received.value == [
            .key(.character("a")), .key(.character("b")), .key(.arrowRight, modifiers: .command),
            .key(.arrowLeft, modifiers: [.shift, .command]),
            .paste(PasteEvent(content: "line\r\u{1B}[1;9A")), .key(.character("q")),
            .key(.arrowUp, modifiers: .command), .key(.character("r")), .key(.character("s")),
          ])
        try host.exitSession()
        let reset = try #require(Self.readPTY(master, through: "\u{1B}[?1049l"))
        #expect(
          reset.hasSuffix(
            TerminalEscapeSequences.processExitReset(
              mouseCoordinateMode: .cells, hoverEnabled: false, kittyKeyboardPushed: true,
              endingSynchronizedOutput: false)))
        var restored = termios()
        try #require(unsafe tcgetattr(slave, &restored) == 0)
        #expect(restored.c_iflag == original.c_iflag && restored.c_lflag == original.c_lflag)
      } catch {
        await peerDone.wait()
        collector.cancel()
        await drained.wait()
        throw error
      }
      collector.cancel()
      await drained.wait()
    }

    private nonisolated static func readPTY(_ peer: Int32, through marker: String) -> String? {
      var text = ""
      var bytes = [UInt8](repeating: 0, count: 1024)
      while !text.hasSuffix(marker) && text.utf8.count < 8_192 {
        var readiness = pollfd(fd: peer, events: Int16(POLLIN), revents: 0)
        guard unsafe poll(&readiness, 1, 1_000) == 1 else { return nil }
        let count = unsafe read(peer, &bytes, bytes.count)
        guard count > 0 else { return nil }
        text += String(decoding: bytes.prefix(count), as: UTF8.self)
      }
      return text
    }
  #endif

  private func keyboardTraffic(_ controller: ProtocolMockTerminalController) -> String {
    controller.writes.compactMap { write -> String? in
      if [Self.query, Self.push1, Self.push5].contains(write) { return write }
      return write.contains(Self.pop) ? Self.pop : nil
    }.joined()
  }

  private func makeHost(
    controller: ProtocolMockTerminalController,
    environment: [String: String] = ["TERM": "xterm-kitty"]
  ) -> POSIXTerminalHost {
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .trueColor,
      environment: environment
    )
    // The appearance detection's OSC queries run before the keyboard
    // probe and would consume the queued read responses; mark it probed
    // so the queue lines up with the keyboard flags query.
    host.capabilityProbe.hasProbedAppearance = true
    return host
  }
}

private enum KittyMockFailure: Error { case failure }

/// Minimal TTY mock for keyboard-protocol tests. Reports no cell pixel
/// metrics so `enterSession` skips the SGR-pixels mode probe and the
/// queued read responses line up with the keyboard flags query.
final class ProtocolMockTerminalController: TerminalControlling {
  private let queuedReadResponsesStorage: LockedBox<[[UInt8]]>
  let failNextPush = LockedBox(false)
  let failNextFrame = LockedBox(false)
  let failNextRestore = LockedBox(false)
  private let writesStorage = LockedBox<[String]>([])

  private(set) var writes: [String] {
    get { writesStorage.value }
    set { writesStorage.value = newValue }
  }

  init(readResponses: [[UInt8]] = []) {
    queuedReadResponsesStorage = LockedBox(readResponses)
  }

  func isATTY(_: Int32) -> Bool {
    true
  }

  func enterRawMode(input _: Int32, output _: Int32) throws -> TerminalModeSnapshot {
    TerminalModeSnapshot()
  }

  func restore(_: TerminalModeSnapshot, input _: Int32, output _: Int32) throws {
    if failNextRestore.value {
      failNextRestore.value = false
      throw KittyMockFailure.failure
    }
  }

  func windowSize(of _: Int32) throws -> CellSize {
    .init(width: 80, height: 24)
  }

  func cellPixelSize(of _: Int32) throws -> PixelSize? {
    nil
  }

  func write(_ output: String, to _: Int32) throws {
    if output.hasPrefix(TerminalEscapeSequences.beginSynchronizedOutput), failNextFrame.value {
      failNextFrame.value = false
      writesStorage.withLock { $0.append(TerminalEscapeSequences.beginSynchronizedOutput) }
      throw KittyMockFailure.failure
    }
    writesStorage.withLock { $0.append(output) }
    if output == "\u{1B}[>5u", failNextPush.value {
      failNextPush.value = false
      throw KittyMockFailure.failure
    }
  }

  func read(
    from _: Int32,
    maxBytes _: Int,
    timeoutMilliseconds _: Int
  ) throws -> [UInt8] {
    queuedReadResponsesStorage.withLock { queuedReadResponses in
      guard !queuedReadResponses.isEmpty else {
        return []
      }
      return queuedReadResponses.removeFirst()
    }
  }
}
