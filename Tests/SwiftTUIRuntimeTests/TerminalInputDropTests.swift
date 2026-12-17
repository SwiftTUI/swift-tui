import Testing

@testable import SwiftTUIRuntime

/// What the terminal input parser does with bytes that make no event.
///
/// Each input is followed by a `q`, which shows that the parser drops only the
/// bytes of the input and goes on with the next one. Bytes without a meaning have
/// a reason, and a complete sequence that SwiftTUI does not support has none.
@Suite
struct TerminalInputDropTests {
  struct Input: CustomTestStringConvertible, Sendable {
    var name: String
    var bytes: [UInt8]
    var reason: TerminalInputDropReason?
    var testDescription: String { name }

    init(_ name: String, _ bytes: [UInt8], _ reason: TerminalInputDropReason? = nil) {
      self.name = name
      self.bytes = bytes
      self.reason = reason
    }

    init(_ name: String, _ text: String, _ reason: TerminalInputDropReason? = nil) {
      self.init(name, Array(text.utf8), reason)
    }
  }

  static let unreadable: [Input] = [
    Input("a UTF-8 continuation byte alone", [0x85], .invalidUTF8),
    Input("a UTF-8 lead byte without its continuation", [0xE2], .invalidUTF8),
    Input("a surrogate in UTF-8", [0xED, 0xA0, 0x80], .invalidUTF8),
    Input("a Kitty sub-parameter that is not a number", "\u{1B}[97;1:Xu", .malformedParameter),
    Input("a tilde key without a number", "\u{1B}[~", .malformedParameter),
    Input(
      "a tilde key with a number that overflows", "\u{1B}[99999999999999999999~", .numberOutOfRange),
    Input("an arrow with an empty modifier", "\u{1B}[1;A", .malformedParameter),
    Input("a Kitty key without a code", "\u{1B}[;2u", .malformedParameter),
    Input("a Kitty key with a modifier of zero", "\u{1B}[97;0u", .malformedParameter),
    Input("a Kitty key with an unknown event type", "\u{1B}[97;1:9u", .malformedParameter),
    Input("a Kitty key with a code beyond Unicode", "\u{1B}[1114112u", .malformedParameter),
    Input("a mouse report with a letter", "\u{1B}[<0;x", .malformedSequence),
    Input("a mouse report with two numbers", "\u{1B}[<0;1M", .malformedParameter),
    Input(
      "a mouse report with a number that overflows", "\u{1B}[<0;99999999999999999999;1M",
      .numberOutOfRange),
  ]

  static let unsupported: [Input] = [
    Input("an SS3 final that no key has", "\u{1B}Oz"),
    Input("a tilde key that no key has", "\u{1B}[9~"),
    Input("a tilde key with the Super modifier", "\u{1B}[3;9~"),
    Input("a Kitty media key", "\u{1B}[57428u"),
    Input("a Kitty key release", "\u{1B}[97;1:3u"),
    Input("a Kitty key with the Super modifier", "\u{1B}[106;9u"),
    Input("an arrow release with a sub-parameter", "\u{1B}[1;1:3A"),
    Input("a mouse button that no button has", "\u{1B}[<128;1;1M"),
    Input("a mouse report of the X10 kind", [0x1B, 0x5B, 0x4D, 0x20, 0x21, 0x21]),
    Input("a late device attributes reply", "\u{1B}[?62;4c"),
    Input("a late Kitty flags reply", "\u{1B}[?5u"),
    Input("a late mode reply", "\u{1B}[?1016;2$y"),
    Input("a late cursor position reply", "\u{1B}[12;40R"),
    Input("a late colour reply", "\u{1B}]10;rgb:f/f/f\u{07}"),
  ]

  @Test("input that the parser drops makes no event", arguments: unreadable + unsupported)
  func dropped(input: Input) {
    var parser = TerminalInputParser()
    #expect(parser.feed(input.bytes + Array("q".utf8)) == [.key(.character("q"))])
    #expect(parser.flush().isEmpty)
    #expect(parser.drops.reasons == (input.reason.map { [$0] } ?? []))
  }

  @Test("a byte that breaks a sequence is read again as input")
  func brokenSequence() {
    var parser = TerminalInputParser()
    #expect(
      parser.feed(Array("\u{1B}[1;2\u{01}".utf8))
        == [.key(KeyPress(.character("a"), modifiers: .ctrl))])
    #expect(parser.drops.reasons == [.malformedSequence])
  }

  @Test(
    "a sequence without its end is dropped when the input goes quiet",
    arguments: [
      Input("a CSI sequence", "\u{1B}[1;2"),
      Input("a mouse report", "\u{1B}[<0;1"),
      Input("a control string", "\u{1B}]10;rgb"),
      Input("an OSC that resembles a paste", "\u{1B}]200~opaque"),
      Input("a DCS that resembles a paste", "\u{1B}P200~opaque"),
      Input("a C1 OSC with a paste-like suffix", [0x9D] + Array("x200~opaque".utf8)),
    ])
  func unterminated(input: Input) {
    var parser = TerminalInputParser()
    #expect(parser.feed(input.bytes).isEmpty)
    #expect(parser.flush().isEmpty)
    #expect(parser.drops.reasons == [.unterminatedSequence])
    #expect(parser.feed(Array("q".utf8)) == [.key(.character("q"))])
  }

  @Test("a paste without its end is delivered when the input goes quiet")
  func unterminatedPaste() {
    var parser = TerminalInputParser()
    #expect(parser.feed(Array("\u{1B}[200~half".utf8)).isEmpty)
    #expect(parser.flush() == [.paste(PasteEvent(content: "half"))])
    #expect(parser.drops.reasons == [.unterminatedPaste])
    #expect(parser.feed(Array("q".utf8)) == [.key(.character("q"))])
  }

  @Test("an issue does not show what a control string or a paste holds")
  func secrets() {
    let mailbox = RuntimeIssueMailbox.Contents()
    var parser = TerminalInputParser()
    for input in ["\u{1B}[200~secret", "\u{1B}]52;c;secret"] {
      _ = parser.feed(Array(input.utf8))
      _ = parser.flush()
      parser.reportDrops(to: mailbox)
    }
    #expect(mailbox.pending.compactMap(\.detail) == ["6 bytes", "\\x1b]52, 13 bytes"])
    for prefix in ["\u{1B}]", "\u{1B}P", "\u{1B}^", "\u{1B}_"] {
      let privateMailbox = RuntimeIssueMailbox.Contents()
      _ = parser.feed(Array((prefix + "secret1234").utf8))
      _ = parser.flush()
      parser.reportDrops(to: privateMailbox)
      let detail = privateMailbox.pending.first?.detail
      #expect(detail?.contains("secret") == false)
    }
  }

  @Test("the injected reader counts reports and redacts CSI text parameters")
  func injectedReader() throws {
    let mailbox = RuntimeIssueMailbox.Contents()
    let reader = RuntimeIssueMailbox.$substitute.withValue(mailbox) {
      InjectedTerminalInputReader(mouseFlushScheduling: .manual)
    }
    for _ in 0..<3 { reader.send(Array("\u{1B}[97;0u\u{1B}[98;0uq".utf8)) }
    reader.send([0xFF])
    reader.send(Array("\u{1B}[1;2".utf8))
    reader.finish()

    let issues = mailbox.drain()
    #expect(issues.allSatisfy { $0.typedCode == .Input.unreadableTerminalInput })
    #expect(issues.allSatisfy { $0.origin == .terminal })
    #expect(
      issues.map(\.reason?.rawValue)
        == ["malformedParameter", "invalidUTF8", "unterminatedSequence"])
    #expect(issues.map(\.detail) == ["7 CSI bytes", "\\xff", "5 CSI bytes"])
    #expect(mailbox.takeRepeats().map(\.repeatCount) == [5])
  }

  @Test("polling escape timeouts require a full quiet interval after the latest bytes")
  func pollingEscapeTimeoutUsesLatestInput() {
    var decoder = TerminalInputEventDecoder<InputEvent>(
      mouseCoordinateMode: .cells,
      transform: { parser, input in parser.feed(input) },
      flushTransform: { parser in parser.flush() }
    )
    let start = ContinuousClock.now
    let delay = Duration.milliseconds(InputReaderTiming.escapeDisambiguationDelayMilliseconds)
    #expect(decoder.decode([0x1B], at: start).isEmpty)
    #expect(decoder.flushEscapeIfIdle(at: start + delay / 2).isEmpty)
    #expect(decoder.decode([0x5B], at: start + delay / 2).isEmpty)
    #expect(decoder.flushEscapeIfIdle(at: start + delay).isEmpty)
    #expect(decoder.decode([0x41], at: start + delay) == [.key(.arrowUp)])
    #expect(decoder.flushEscapeIfIdle(at: start + delay * 2).isEmpty)
    #expect(decoder.decode([0x1B], at: start + delay * 3).isEmpty)
    #expect(decoder.decode([], at: start + delay * 4).isEmpty)
    #expect(decoder.flushEscapeIfIdle(at: start + delay * 4) == [.key(.escape)])
    #expect(decoder.flushEscapeIfIdle(at: start + delay * 5).isEmpty)
  }

  @Test("the decoder of a terminal's input reports what the parser drops")
  func decoder() {
    let mailbox = RuntimeIssueMailbox.Contents()
    var decoder = TerminalInputEventDecoder<InputEvent>(
      mouseCoordinateMode: .cells,
      issues: mailbox,
      transform: { parser, bytes in parser.feed(bytes) },
      flushTransform: { parser in parser.flush() })
    #expect(decoder.decode(Array("\u{1B}[<0;xq".utf8)) == [.key(.character("q"))])
    #expect(decoder.decode(Array("\u{1B}[<0".utf8)).isEmpty)
    #expect(decoder.flushEscape().isEmpty)
    #expect(
      mailbox.pending.map(\.reason?.rawValue) == ["malformedSequence", "unterminatedSequence"])
  }
}
