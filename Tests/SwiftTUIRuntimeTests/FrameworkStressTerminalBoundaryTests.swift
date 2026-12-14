import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime

@Suite(
  "SwiftTUI terminal boundary stress behavior",
  .serialized,
  FailOnSoundnessViolationGrowth()
)
struct FrameworkStressTerminalBoundaryTests {
  @Test("stress terminal boundary 011 BEL terminated OSC reply is inert keyboard input")
  func terminalBoundary011BELTerminatedOSCReplyIsInertKeyboardInput() {
    // Hypothesis: an appearance reply racing live input can type its OSC payload into a control.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}]10;rgb:ffff/ffff/ffff\u{0007}q".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 012 ST terminated OSC reply is inert keyboard input")
  func terminalBoundary012STTerminatedOSCReplyIsInertKeyboardInput() {
    // Hypothesis: the two-byte OSC terminator can leak both the reply and a synthetic Escape.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}]11;rgb:0/0/0\u{001B}\\q".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 013 primary device attributes reply is inert keyboard input")
  func terminalBoundary013PrimaryDeviceAttributesReplyIsInertKeyboardInput() {
    // Hypothesis: a delayed DA response can become Escape plus literal parameter keystrokes.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}[?62;4;22cq".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 014 DEC private mode reply is inert keyboard input")
  func terminalBoundary014DECPrivateModeReplyIsInertKeyboardInput() {
    // Hypothesis: a delayed mode report can inject its numeric state into focused text.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}[?1016;2$yq".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 015 window size reply is inert keyboard input")
  func terminalBoundary015WindowSizeReplyIsInertKeyboardInput() {
    // Hypothesis: an asynchronous pixel-size reply can be mistaken for ordinary key presses.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}[4;720;1280tq".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 016 XTSM graphics reply is inert keyboard input")
  func terminalBoundary016XTSMGraphicsReplyIsInertKeyboardInput() {
    // Hypothesis: a late graphics-capability response can leak its dimensions through key routing.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}[?2;0;800;600Sq".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 017 kitty flags report is inert keyboard input")
  func terminalBoundary017KittyFlagsReportIsInertKeyboardInput() {
    // Hypothesis: the capability form of CSI u can be confused with a deliverable key envelope.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}[?5uq".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 018 kitty graphics APC reply is inert keyboard input")
  func terminalBoundary018KittyGraphicsAPCReplyIsInertKeyboardInput() {
    // Hypothesis: a delayed Kitty APC response can leak its control body as typed characters.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}_Gi=42;OK\u{001B}\\q".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 019 DCS response is inert keyboard input")
  func terminalBoundary019DCSResponseIsInertKeyboardInput() {
    // Hypothesis: a DCS capability response can escape its string envelope into key routing.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}P1+r5463=31\u{001B}\\q".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 020 privacy message is inert keyboard input")
  func terminalBoundary020PrivacyMessageIsInertKeyboardInput() {
    // Hypothesis: a PM string from the host can be decomposed into Alt plus printable key presses.
    var parser = TerminalInputParser()

    let events = parser.feed(Array("\u{001B}^host-message\u{001B}\\q".utf8))

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 021 split OSC reply waits for its terminator")
  func terminalBoundary021SplitOSCReplyWaitsForTerminator() {
    // Hypothesis: a read boundary inside OSC can expose a partial response as immediate key input.
    var parser = TerminalInputParser()

    let partial = parser.feed(Array("\u{001B}]10;rgb:ff/".utf8))
    let completed = parser.feed(Array("ff/ff\u{0007}q".utf8))

    #expect(partial.isEmpty)
    #expect(completed == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 022 eight bit CSI reply is inert keyboard input")
  func terminalBoundary022EightBitCSIReplyIsInertKeyboardInput() {
    // Hypothesis: the C1 CSI introducer can be dropped while its reply body is typed literally.
    var parser = TerminalInputParser()
    let bytes = [0x9B] + Array("?62;4cq".utf8)

    let events = parser.feed(bytes)

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 023 eight bit OSC reply is inert keyboard input")
  func terminalBoundary023EightBitOSCReplyIsInertKeyboardInput() {
    // Hypothesis: the C1 OSC introducer can be discarded without suppressing its string payload.
    var parser = TerminalInputParser()
    let bytes = [0x9D] + Array("10;rgb:f/f/f".utf8) + [0x07] + Array("q".utf8)

    let events = parser.feed(bytes)

    #expect(events == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 024 incomplete CSI reply remains buffered")
  func terminalBoundary024IncompleteCSIReplyRemainsBuffered() {
    // Hypothesis: an incomplete terminal reply can emit Escape before its final byte arrives.
    var parser = TerminalInputParser()

    let partial = parser.feed(Array("\u{001B}[?62;4".utf8))
    let completed = parser.feed(Array("cq".utf8))

    #expect(partial.isEmpty)
    #expect(completed == [.key(KeyPress(.character("q")))])
  }

  @Test("stress terminal boundary 025 adjacent replies preserve trailing Unicode input")
  func terminalBoundary025AdjacentRepliesPreserveTrailingUnicodeInput() {
    // Hypothesis: suppressing adjacent OSC and CSI replies can consume the first real UTF-8 scalar.
    var parser = TerminalInputParser()
    let bytes = Array(
      "\u{001B}]10;rgb:f/f/f\u{0007}\u{001B}[?62;4c\u{1F642}".utf8
    )

    let events = parser.feed(bytes)

    #expect(events == [.key(KeyPress(.character("\u{1F642}")))])
  }
}
