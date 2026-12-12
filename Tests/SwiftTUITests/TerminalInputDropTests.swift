import Testing

@testable import SwiftTUIRuntime

/// What the terminal input parser does with bytes that make no event.
///
/// Each input is followed by a `q`, which shows that the parser drops only the
/// bytes of the input and goes on with the next one.
@Suite
struct TerminalInputDropTests {
  struct Input: CustomTestStringConvertible, Sendable {
    var name: String
    var bytes: [UInt8]
    var testDescription: String { name }

    init(_ name: String, _ bytes: [UInt8]) {
      self.name = name
      self.bytes = bytes
    }

    init(_ name: String, _ text: String) { self.init(name, Array(text.utf8)) }
  }

  static let unreadable: [Input] = [
    Input("a UTF-8 continuation byte alone", [0x85]),
    Input("a UTF-8 lead byte without its continuation", [0xE2]),
    Input("a surrogate in UTF-8", [0xED, 0xA0, 0x80]),
    Input("a Kitty sub-parameter that is not a number", "\u{1B}[97;1:Xu"),
    Input("a tilde key without a number", "\u{1B}[~"),
    Input("a tilde key with a number that overflows", "\u{1B}[99999999999999999999~"),
    Input("an arrow with an empty modifier", "\u{1B}[1;A"),
    Input("a Kitty key without a code", "\u{1B}[;2u"),
    Input("a Kitty key with a modifier of zero", "\u{1B}[97;0u"),
    Input("a Kitty key with an unknown event type", "\u{1B}[97;1:9u"),
    Input("a Kitty key with a code beyond Unicode", "\u{1B}[1114112u"),
    Input("a mouse report with a letter", "\u{1B}[<0;x"),
    Input("a mouse report with two numbers", "\u{1B}[<0;1M"),
    Input("a mouse report with a number that overflows", "\u{1B}[<0;99999999999999999999;1M"),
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
  }

  @Test("a byte that breaks a sequence is read again as input")
  func brokenSequence() {
    var parser = TerminalInputParser()
    #expect(
      parser.feed(Array("\u{1B}[1;2\u{01}".utf8))
        == [.key(KeyPress(.character("a"), modifiers: .ctrl))])
  }

  @Test(
    "a sequence without its end is dropped when the input goes quiet",
    arguments: [
      Input("a CSI sequence", "\u{1B}[1;2"),
      Input("a mouse report", "\u{1B}[<0;1"),
      Input("a control string", "\u{1B}]10;rgb"),
    ])
  func unterminated(input: Input) {
    var parser = TerminalInputParser()
    #expect(parser.feed(input.bytes).isEmpty)
    #expect(parser.flush().isEmpty)
    #expect(parser.feed(Array("q".utf8)) == [.key(.character("q"))])
  }

  @Test("a paste without its end is delivered when the input goes quiet")
  func unterminatedPaste() {
    var parser = TerminalInputParser()
    #expect(parser.feed(Array("\u{1B}[200~half".utf8)).isEmpty)
    #expect(parser.flush() == [.paste(PasteEvent(content: "half"))])
    #expect(parser.feed(Array("q".utf8)) == [.key(.character("q"))])
  }
}
