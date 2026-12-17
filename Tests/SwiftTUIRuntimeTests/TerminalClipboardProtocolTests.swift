import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime

@MainActor
@Suite
struct TerminalClipboardProtocolTests {
  private static let query = "\u{1B}[?5522$p"
  private static let supported = "\u{1B}[?5522;2$y"
  private static let mime = "dGV4dC9wbGFpbg=="
  private static func osc(_ body: String) -> String {
    "\u{1B}]5522;\(body)\u{1B}\\"
  }

  private func host(_ replies: [String], fragmented: Bool = false) throws -> (
    POSIXTerminalHost, ProtocolMockTerminalController, ClipboardProbeReader
  ) {
    let responses = replies.flatMap { fragmented ? $0.utf8.map { [$0] } : [Array($0.utf8)] }
    let controller = ProtocolMockTerminalController(readResponses: responses)
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0, outputFileDescriptor: 1, fallbackSize: .init(width: 80, height: 24),
      controller: controller, capabilityProfile: .trueColor,
      environment: ["SSH_CONNECTION": "remote", "TERM": "xterm-256color"],
      mouseInputResolution: .preResolved(.cell), keyboardReporting: .classic)
    host.capabilityProbe.hasProbedAppearance = true
    let reader = ClipboardProbeReader()
    host.inputSuspensionGate = reader
    try host.enterSession()
    return (host, controller, reader)
  }

  @Test("Clipboard support is probed independently, once and only on demand")
  func read() throws {
    let open = Self.osc("type=read:status=OK")
    let first = Self.osc("status=DATA:type=read:mime=\(Self.mime);ww==")
    let last = Self.osc("type=read:status=DATA:mime=\(Self.mime);qQ==")
    let done = Self.osc("type=read:status=DONE")
    let fake = "\u{1B}[200~\(done)\u{1B}[201~"
    let (host, controller, reader) = try host(
      [
        "a" + Self.supported, open + first + "b" + fake + last + done,
        open + Self.osc("type=read:status=DATA:mime=\(Self.mime);eA==") + done,
      ], fragmented: true)
    defer { try? host.exitSession() }
    #expect(!controller.writes.contains(Self.query))
    #expect(try host.readClipboard() == "é")
    #expect(try host.readPrimarySelection() == "x")
    #expect(
      controller.writes.suffix(3) == [
        Self.query, Self.osc("type=read;\(Self.mime)"),
        Self.osc("type=read:loc=primary;\(Self.mime)"),
      ])
    #expect(!controller.writes.joined().contains("\u{1B}[?u"))
    var parser = TerminalInputParser()
    let events = parser.feed(reader.input.value)
    #expect(events == [.key(.character("a")), .key(.character("b")), .paste(.init(content: done))])
    #expect(parser.flush().isEmpty)
    #expect(reader.suspensions.value == 2)
  }

  @Test("A cut can rely on DONE only after the complete UTF-8 stream was sent")
  func write() throws {
    let (host, controller, _) = try host([
      Self.supported, Self.osc("type=write:status=DONE"),
    ])
    defer { try? host.exitSession() }
    let value = String(repeating: "x", count: 4_094) + "😉"
    #expect(try host.writeEditorClipboard(value) == .confirmed)
    let bytes = Array(value.utf8)
    let head = StyleTransportBase64.encode(Array(bytes.prefix(4_095)))
    let tail = StyleTransportBase64.encode(Array(bytes.dropFirst(4_095)))
    #expect(StyleTransportBase64.decode(head + tail) == bytes)
    #expect(
      controller.writes.suffix(5) == [
        Self.query, Self.osc("type=write"),
        Self.osc("type=wdata:mime=\(Self.mime);\(head)"),
        Self.osc("type=wdata:mime=\(Self.mime);\(tail)"), Self.osc("type=wdata"),
      ])
  }

  @Test("Permission denial never falls back to a different clipboard")
  func permission() throws {
    let (host, controller, _) = try host([
      Self.supported, Self.osc("type=write:status=EPERM"), Self.osc("type=read:status=EPERM"),
      Self.osc("type=write:status=DONE"),
    ])
    defer { try? host.exitSession() }
    do {
      _ = try host.writeEditorClipboard("preserve")
      Issue.record("A denied write appeared to succeed")
    } catch {
      #expect(ClipboardFailure(error).editorOutcome == .denied)
    }
    do {
      _ = try host.readClipboard()
      Issue.record("A denied read appeared to succeed")
    } catch {
      #expect(ClipboardFailure(error).editorOutcome == .denied)
    }
    #expect(!controller.writes.joined().contains("\u{1B}]52;"))
    #expect(try host.writeEditorClipboard("retry") == .confirmed)
  }

  @Test("Timeout quarantines the connection and a late reply remains opaque")
  func timeout() throws {
    let (host, controller, _) = try host([Self.supported, ""])
    defer { try? host.exitSession() }
    do {
      _ = try host.writeEditorClipboard("retain")
      Issue.record("A timed out write appeared to succeed")
    } catch {
      #expect(ClipboardFailure(error).editorOutcome == .timeout)
    }
    let count = controller.writes.count
    #expect(throws: ClipboardFailure.self) { try host.readClipboard() }
    #expect(throws: ClipboardFailure.self) { try host.writeEditorClipboard("again") }
    #expect(controller.writes.count == count)
    var parser = TerminalInputParser()
    let late = Self.osc("type=write:status=DONE") + "q"
    #expect(late.utf8.flatMap { parser.feed([$0]) } == [.key(.character("q"))])
  }

  @Test("Malformed, truncated and premature packets cannot confirm a write")
  func rejectCorruptAcknowledgement() throws {
    let done = Self.osc("type=write:status=DONE")
    for packet in [
      done + done, Self.osc("type=read:status=DONE"),
      Self.osc("type=write:status=DONE:status=DONE"), Self.osc("type=write:status=DONE;bad"),
      Self.osc("type=write:status=DONE:" + String(repeating: "x", count: 9_000)),
      "\u{1B}]5522;type=write:status=DONE\u{7}",
    ] {
      let (host, _, _) = try host([Self.supported, packet])
      defer { try? host.exitSession() }
      #expect(throws: ClipboardFailure.self) { try host.writeEditorClipboard("keep") }
      #expect(host.clipboardChannel.quarantined)
    }
    for report in [Self.supported, "\u{1B}[?5522;0$y", ""] {
      let (host, controller, _) = try host([report + done])
      defer { try? host.exitSession() }
      #expect(throws: ClipboardFailure.self) { try host.writeEditorClipboard("keep") }
      #expect(host.clipboardChannel.quarantined)
      #expect(controller.writes.last == Self.query)
    }
  }

  @Test("Read chunks require correct order, canonical padding, one MIME and strict UTF-8")
  func invalidChunks() {
    let open = "type=read:status=OK"
    let data = "type=read:status=DATA:mime=\(Self.mime);"
    let done = "type=read:status=DONE"
    let oversize = StyleTransportBase64.encode([UInt8](repeating: 97, count: 4097))
    for sequence in [
      [done], [open, open], [open, "type=read:status=EPERM"],
      [data + "eA=="], [open, data + "eA"], [open, data + "eB=="],
      [open, data + "eA=\n="], [open, data + "eA=X"], [open, data + "/w==", done],
      [open, data + oversize], [open, "type=read:status=DATA:mime=aW1hZ2UvcG5n;eA=="],
      [open, "type=read:status=DATA;YQ=="], [open, "type=read:status=DONE:unknown=x"],
    ] {
      var transfer = TerminalClipboardTransfer(.read(primary: false))
      #expect(throws: ClipboardFailure.self) {
        for packet in sequence { try transfer.consume(Array(packet.utf8)) }
      }
    }
  }

  @Test("A classic terminal sends OSC 52 without ever confirming delivery", arguments: [0, 4])
  func fallback(mode: Int) throws {
    let (host, controller, _) = try host(["\u{1B}[?5522;\(mode)$y"])
    defer { try? host.exitSession() }
    #expect(try host.writeEditorClipboard("abc") == .sent)
    #expect(controller.writes.suffix(2) == [Self.query, "\u{1B}]52;c;YWJj\u{7}"])
    #expect(try host.readPrimarySelection() == nil)
    #expect(throws: ClipboardFailure.self) { try host.readClipboard() }
  }

  @Test("A probe never takes over in the middle of an existing terminal envelope")
  func outstandingInput() throws {
    let (host, controller, reader) = try host([Self.supported])
    defer { try? host.exitSession() }
    reader.pending.value = true
    #expect(throws: ClipboardFailure.self) { try host.readClipboard() }
    #expect(!controller.writes.contains(Self.query))
  }

  @Test("Linux clipboard adapters distinguish primary selection, UTF-8 and fallback commands")
  func linux() {
    let environment = ["WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0"]
    #expect(
      LocalClipboard.linuxAdapter(
        for: .read(primary: true), in: environment, executable: { _ in true })
        == .command("/usr/bin/wl-paste", ["--no-newline", "--type", "text", "--primary"]))
    #expect(
      LocalClipboard.linuxAdapter(
        for: .write, in: environment, executable: { $0.hasSuffix("xclip") })
        == .command("/usr/bin/xclip", ["-selection", "clipboard", "-target", "UTF8_STRING", "-in"]))
    #expect(
      LocalClipboard.linuxAdapter(
        for: .read(primary: true), in: environment, executable: { $0.hasSuffix("xsel") })
        == .command("/usr/bin/xsel", ["--primary", "--output"]))
    #expect(
      LocalClipboard.linuxAdapter(
        for: .read(primary: true), in: [:], executable: { _ in true }) == nil)
  }

  #if os(macOS) || os(Linux)
    @Test("Local helpers preserve bytes, bound running time and reject invalid UTF-8")
    func localSubprocesses() throws {
      let value = "e\u{301}\n😉\n"
      #expect(try readCommandOutput("/usr/bin/printf", arguments: ["%s", value]) == value)
      #expect(throws: ClipboardFailure.self) {
        try readCommandOutput("/usr/bin/printf", arguments: ["\\377"])
      }
      try LocalClipboard.command("/bin/cat", []).write(String(repeating: value, count: 16_384))
      do {
        _ = try runClipboardCommand(
          "/bin/sleep", arguments: ["5"], input: nil, timeout: .milliseconds(30))
        Issue.record("The helper exceeded its deadline")
      } catch {
        #expect(error.reason == .timedOut)
      }
    }
  #endif
}

private final class ClipboardProbeReader: TerminalInputSuspending {
  let pending = LockedBox(false)
  let suspensions = LockedBox(0)
  let input = LockedBox<[UInt8]>([])
  var hasIncompleteEnvelope: Bool { pending.value }
  func withInputSuspended<T>(_ body: () throws -> T) rethrows -> T {
    suspensions.withLock { $0 += 1 }
    return try body()
  }
  func replayProbeInput(_ bytes: [UInt8]) {
    input.withLock { $0.append(contentsOf: bytes) }
  }
}
