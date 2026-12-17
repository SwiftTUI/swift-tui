import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime

/// Coverage for kitty keyboard protocol envelopes (`ESC [ <params> u`),
/// parsed unconditionally by ``TerminalInputParser`` (F14 stage 2).
///
/// The protocol's flag 1 (disambiguate escape codes) re-encodes exactly the
/// keys whose legacy byte forms are ambiguous: the bare ESC key, ctrl+letter
/// combinations that collide with control characters (ctrl+j = LF = Enter,
/// ctrl+i = Tab), and alt+letter's ESC prefix. Keys with unambiguous legacy
/// encodings (arrows, tilde keys, F1–F12) keep those encodings even in
/// enhanced mode, so the stage-1 paths stay load-bearing alongside this one.
@MainActor
@Suite
struct KittyKeyboardProtocolParserTests {
  // MARK: - The ctrl+j collision (the fix this stage exists for)

  @Test("Ctrl+J arrives as its own key, distinct from Enter")
  func ctrlJIsDistinctFromEnter() {
    var parser = TerminalInputParser()
    let events = parser.feed(Array("\u{1B}[106;5u".utf8))
    #expect(events == [.key(KeyPress(.character("j"), modifiers: .ctrl))])
  }

  @Test("Legacy linefeed still maps to Enter for non-enhanced terminals")
  func legacyLinefeedRemainsEnter() {
    var parser = TerminalInputParser()
    let events = parser.feed([0x0A])
    #expect(events == [.key(KeyPress(.return))])
  }

  @Test("Ctrl+I arrives as its own key, distinct from Tab")
  func ctrlIIsDistinctFromTab() {
    var parser = TerminalInputParser()
    let events = parser.feed(Array("\u{1B}[105;5u".utf8))
    #expect(events == [.key(KeyPress(.character("i"), modifiers: .ctrl))])
  }

  // MARK: - Disambiguated core keys

  @Test("CSI 27u delivers the Escape key")
  func escapeCodePointDelivers() {
    var parser = TerminalInputParser()
    let events = parser.feed(Array("\u{1B}[27u".utf8))
    #expect(events == [.key(KeyPress(.escape))])
  }

  @Test(
    "Modified control keys map through with their modifiers",
    arguments: [
      ("\u{1B}[13;2u", Key.return, EventModifiers.shift),
      ("\u{1B}[9;5u", Key.tab, EventModifiers.ctrl),
      ("\u{1B}[32;5u", Key.space, EventModifiers.ctrl),
      ("\u{1B}[127;3u", Key.backspace, EventModifiers.alt),
      ("\u{1B}[106;6u", Key.character("j"), EventModifiers([.ctrl, .shift])),
      ("\u{1B}[111;3u", Key.character("o"), EventModifiers.alt),
    ] as [(String, Key, EventModifiers)]
  )
  func modifiedKeysMapThrough(
    sequence: String,
    key: Key,
    modifiers: EventModifiers
  ) {
    var parser = TerminalInputParser()
    let events = parser.feed(Array(sequence.utf8))
    #expect(events == [.key(KeyPress(key, modifiers: modifiers))])
  }

  // MARK: - Functional code points

  @Test("F-key code points map to functionKey cases")
  func functionKeyCodePointsMap() {
    var parser = TerminalInputParser()
    #expect(
      parser.feed(Array("\u{1B}[57364;2u".utf8))
        == [.key(KeyPress(.functionKey(1), modifiers: .shift))]
    )
    #expect(parser.feed(Array("\u{1B}[57387u".utf8)) == [.key(KeyPress(.functionKey(24)))])
  }

  @Test("Keypad Enter (57414) delivers Return")
  func keypadEnterDeliversReturn() {
    var parser = TerminalInputParser()
    let events = parser.feed(Array("\u{1B}[57414u".utf8))
    #expect(events == [.key(KeyPress(.return))])
  }

  @Test("Unmapped private-use functional codes are consumed without an event")
  func unmappedFunctionalCodesConsumeSilently() {
    var parser = TerminalInputParser()
    // KP_0 (57399) and CAPS_LOCK (57358) have no Key mapping. The
    // envelope must vanish whole — never an Escape plus literal text.
    let events = parser.feed(Array("\u{1B}[57399u\u{1B}[57358ua".utf8))
    #expect(events == [.key(KeyPress(.character("a")))])
  }

  // MARK: - Tolerated enhancement subparameters

  @Test("Alternate-key subparameters use the base code point")
  func alternateKeysUseBaseCodePoint() {
    var parser = TerminalInputParser()
    // code:shifted-code is available with flag 4.
    let events = parser.feed(Array("\u{1B}[106:74;5u".utf8))
    #expect(events == [.key(KeyPress(.character("j"), modifiers: .ctrl))])
  }

  @Test("Press and repeat event types deliver; release is swallowed")
  func eventTypesFilterReleases() {
    var parser = TerminalInputParser()
    #expect(
      parser.feed(Array("\u{1B}[106;5:1u".utf8))
        == [.key(KeyPress(.character("j"), modifiers: .ctrl))]
    )
    #expect(
      parser.feed(Array("\u{1B}[106;5:2u".utf8))
        == [.key(KeyPress(.character("j"), modifiers: .ctrl))]
    )
    // A release must not double-fire, and must not strand following input.
    #expect(
      parser.feed(Array("\u{1B}[106;5:3ua".utf8))
        == [.key(KeyPress(.character("a")))]
    )
  }

  @Test("Lock-state modifier bits are dropped; the key still delivers")
  func lockStateBitsAreDropped() {
    var parser = TerminalInputParser()
    // 69 = 1 + ctrl(4) + caps_lock(64).
    let events = parser.feed(Array("\u{1B}[106;69u".utf8))
    #expect(events == [.key(KeyPress(.character("j"), modifiers: .ctrl))])
  }

  @Test("Unnegotiated high modifiers (super/hyper/meta) swallow the event")
  func unrepresentableModifiersSwallowEvent() {
    var parser = TerminalInputParser()
    // 9 = 1 + super(8). Delivering super+j as plain "j" would type text
    // the user never intended; the envelope is consumed silently.
    let events = parser.feed(Array("\u{1B}[106;9ua".utf8))
    #expect(events == [.key(KeyPress(.character("a")))])
  }

  // MARK: - Robustness

  @Test("Split-fed envelopes buffer until the terminator arrives")
  func splitFeedBuffers() {
    var parser = TerminalInputParser()
    #expect(parser.feed(Array("\u{1B}[106;5".utf8)).isEmpty)
    #expect(parser.feed(Array("u".utf8)) == [.key(KeyPress(.character("j"), modifiers: .ctrl))])
  }

  @Test("Malformed envelopes are consumed without corrupting following input")
  func malformedEnvelopesConsumeSilently() {
    var parser = TerminalInputParser()
    // An unmappable control code point (5) and an empty modifier section:
    // the envelope must vanish whole, never leaking parameter text.
    let events = parser.feed(Array("\u{1B}[5;ua".utf8))
    #expect(events == [.key(KeyPress(.character("a")))])
  }

  @Test("Legacy modified CSI keys still parse (no regression from the u-branch)")
  func legacyModifiedCSIKeysUnaffected() {
    var parser = TerminalInputParser()
    #expect(
      parser.feed(Array("\u{1B}[1;5P".utf8))
        == [.key(KeyPress(.functionKey(1), modifiers: .ctrl))]
    )
    #expect(
      parser.feed(Array("\u{1B}[3;5~".utf8))
        == [.key(KeyPress(.delete, modifiers: .ctrl))]
    )
  }

  @Test("Kitty and xterm disambiguate the same chords at every read boundary")
  func modifierVectors() {
    let vectors: [(String, Key, EventModifiers)] = [
      ("1;9D", .arrowLeft, .command), ("1;9C", .arrowRight, .command),
      ("1;10C", .arrowRight, [.shift, .command]), ("1;9A", .arrowUp, .command),
      ("1;9B", .arrowDown, .command), ("1;13D", .arrowLeft, [.ctrl, .command]),
      ("1;9H", .home, .command), ("1;9F", .end, .command), ("1;9P", .functionKey(1), .command),
      ("3;9~", .delete, .command), ("13;9u", .return, .command),
      ("97;9u", .character("a"), .command), ("122:90;10u", .character("z"), [.shift, .command]),
    ]
    for (body, key, modifiers) in vectors {
      let bytes = Array("\u{1B}[\(body)q".utf8)
      var xterm = modifiers
      xterm.remove(.command)
      xterm.insert(.meta)
      for dialect in [TerminalKeyboardProtocol.kitty, .xterm, .classic] {
        var expected = [InputEvent.key(.character("q"))]
        if dialect != .classic {
          expected.insert(.key(key, modifiers: dialect == .kitty ? modifiers : xterm), at: 0)
        }
        for boundary in 0...bytes.count {
          var parser = TerminalInputParser(keyboardProtocol: dialect)
          let first = parser.feed(Array(bytes[..<boundary]))
          let last = parser.feed(Array(bytes[boundary...]))
          #expect(first + last == expected)
          #expect(parser.flush().isEmpty)
        }
      }
    }
  }

  @Test("C0, SS3, CSI and xterm modifyOtherKeys stay live across all modes")
  func sharedSubset() {
    let vectors: [(String, InputEvent)] = [
      ("\u{1B}[13;2u", .key(.return, modifiers: .shift)),
      ("\u{1B}[3;5~", .key(.delete, modifiers: .ctrl)),
      ("\u{1B}[127;3u", .key(.backspace, modifiers: .alt)),
      ("\u{1B}[1;5D", .key(.arrowLeft, modifiers: .ctrl)),
      ("\u{1B}b", .key(.character("b"), modifiers: .alt)),
      ("\u{1B}\u{7F}", .key(.backspace, modifiers: .alt)),
      ("\u{1B}OF", .key(.end)), ("\u{1B}OH", .key(.home)),
      ("\u{1B}[27;9;97~", .key(.character("a"), modifiers: .meta)),
      ("\u{1}", .key(.character("a"), modifiers: .ctrl)),
      ("\u{5}", .key(.character("e"), modifiers: .ctrl)),
      ("\t", .key(.tab)), ("\n", .key(.return)), ("\r", .key(.return)),
      ("\u{8}", .key(.backspace)), ("\u{7F}", .key(.backspace)),
    ]
    for (sequence, expected) in vectors {
      for dialect in [TerminalKeyboardProtocol.kitty, .xterm, .classic] {
        var parser = TerminalInputParser(keyboardProtocol: dialect)
        let events = sequence.utf8.flatMap { parser.feed([$0]) }
        #expect(events == [expected])
      }
    }
  }

  @Test(
    "Lock bits, alternate layouts, repeats and committed composition stay out of chord identity")
  func keyMetadata() throws {
    var parser = KeyParser(keyboardProtocol: .kitty)
    let bytes = Array("\u{1B}[122:90:121;202:2u\u{1B}[97;73u\u{1B}[0;;101:769:98u".utf8)
    let keys = bytes.flatMap { parser.feed([$0]) }
    try #require(keys.count == 3)
    let redo = keys[0]
    #expect(redo == KeyPress(.character("z"), modifiers: [.shift, .command]))
    #expect(redo.isRepeat && redo.capsLock && redo.numLock)
    #expect(redo.shiftedKey == .character("Z"))
    #expect(redo.baseKey == .character("y"))
    #expect(redo.committedText == nil)
    #expect(keys[1] == KeyPress(.character("a"), modifiers: .command))
    #expect(keys[1].capsLock && !keys[1].numLock)
    #expect(keys[2].committedText == "e\u{301}b")
    #expect(
      parser.feed(Array("\u{1B}[1095::97;64u".utf8)) == [
        KeyPress(.character("ч"), modifiers: [.ctrl, .shift, .alt, .command, .hyper, .meta])
      ])
    #expect(parser.feed([0x1B]).isEmpty)
    #expect(parser.flush() == [KeyPress(.escape)])
  }

  @Test("Windows navigation records preserve lock metadata under every VT dialect")
  func windowsNavigationLocks() {
    let bytes = Array("\u{1B}[1;198:2D".utf8)
    for dialect in [TerminalKeyboardProtocol.classic, .xterm, .kitty] {
      var parser = TerminalInputParser(
        mouseCoordinateMode: .cells, keyboardProtocol: dialect, windowsConsole: true)
      let events = bytes.flatMap { parser.feed([$0]) }
      #expect(events == [.key(.arrowLeft, modifiers: [.shift, .ctrl])])
      if case .key(let press) = events.first {
        #expect(press.capsLock && press.numLock && press.isRepeat)
      }
      if dialect != .kitty {
        var vt = TerminalInputParser(keyboardProtocol: dialect)
        #expect(vt.feed(bytes).isEmpty)
      }
    }
  }

  @Test("A pending envelope keeps the protocol of its first byte")
  func envelopeDialect() {
    let packet = Array("\u{1B}[1;9D".utf8)
    for split in 1..<packet.count {
      var parser = TerminalInputParser(keyboardProtocol: .xterm)
      #expect(parser.feed(Array(packet[..<split])).isEmpty)
      parser.updateKeyboardProtocol(.kitty)
      let output = parser.feed(Array(packet[split...]) + packet)
      #expect(
        output == [.key(.arrowLeft, modifiers: .meta), .key(.arrowLeft, modifiers: .command)])
    }
  }

  @Test("Release reports, unknown modifiers and malformed envelopes do not leak suffixes")
  func consumeUnsupportedKeys() {
    for body in [
      "1;9:3D", "3;9:3~", "127;3:3u", "1;257A", "1095;257u",
      "97::;9u", "97:;9u", "97;5:4u", "97;9;55296u", "97;9;13u", "97;9;97;98u",
      "97:65:66:67;1u", "97;1:2:3u", "97;1;" + String(repeating: "97:", count: 64) + "98u",
      String(repeating: "9", count: 10_000) + ";1:2u",
    ] {
      var parser = TerminalInputParser(keyboardProtocol: .kitty)
      let bytes = Array("\u{1B}[\(body)x".utf8)
      let events = bytes.flatMap { parser.feed([$0]) }
      #expect(events == [.key(.character("x"))])
      #expect(parser.flush().isEmpty)
    }
  }

  @Test("Slow OSC and bracketed paste remain opaque across the short Escape timer")
  func slowFramedInput() {
    let mailbox = RuntimeIssueMailbox.Contents()
    var decoder = TerminalInputEventDecoder<InputEvent>(
      mouseCoordinateMode: .cells, keyboardProtocol: .kitty, issues: mailbox,
      transform: { parser, input in parser.feed(input) },
      flushTransform: { parser in parser.flush() })
    let start = ContinuousClock.now
    #expect(decoder.decode(Array("\u{1B}]".utf8), at: start).isEmpty)
    #expect(decoder.flushEscapeIfIdle(at: start + .seconds(1)).isEmpty)
    #expect(decoder.decode(Array("5522;type=read;".utf8), at: start + .seconds(1)).isEmpty)
    #expect(decoder.flushEscapeIfIdle(at: start + .seconds(2)).isEmpty)
    let payload = String(repeating: "Ü", count: 32_768)
    #expect(decoder.decode(Array((payload + "secret\u{1B}\\\u{1B}[200~line\r").utf8)).isEmpty)
    #expect(decoder.flushEscapeIfIdle(at: start + .seconds(4)).isEmpty)
    let rest = "Û201~\u{1B}[?5u\u{1B}[1;9D\u{1B}]52;c;x\u{7}"
    let events = (rest + "\u{1B}[201~q").utf8.flatMap { decoder.decode([$0]) }
    #expect(events == [.paste(PasteEvent(content: "line\r" + rest)), .key(.character("q"))])
    #expect(mailbox.pending.isEmpty)
  }

  @Test("An oversized paste consumes its complete tail including split closing markers")
  func oversizedPaste() {
    var parser = TerminalInputParser()
    #expect(parser.feed(Array("\u{1B}[200~".utf8)).isEmpty)
    let chunk = [UInt8](repeating: 0x61, count: 1024 * 64)
    for _ in 0..<(TerminalInputParser.maximumPasteBytes / chunk.count) {
      #expect(parser.feed(chunk).isEmpty)
    }
    let rest = "secret\r\u{1B}[1;5D\u{1B}[201~q"
    let events = rest.utf8.flatMap { parser.feed([$0]) }
    #expect(events == [.key(.character("q"))])
    #expect(parser.drops.reasons == [.oversizedPaste])
  }
}
