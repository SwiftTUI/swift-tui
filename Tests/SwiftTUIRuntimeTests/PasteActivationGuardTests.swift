import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// F164: pasted content must never activate controls. The bracketed-paste
/// fall-through re-synthesized every pasted character as a key event —
/// `\n`→`.return`, `\t`→`.tab`, `" "`→`.space` — so a multi-line paste with
/// a destructive button focused fired it once per newline, defeating the
/// point of bracketed paste. Synthesis is now gated on a focused consumer
/// that can treat the keys as text (an editing region or a key handler on
/// the focus bubble path), and `.return`/`.tab` are never forgeable from
/// pasted bytes.
@MainActor
@Suite
struct PasteActivationGuardTests {
  @Test("An oversized terminal paste reports once to the focus and discards the entire payload")
  func oversizedPasteFeedback() throws {
    let initial = TextEditorSelection(anchor: 1, head: 4)
    let probe = EditingRuntimeProbe("abcdef", selection: initial)
    let harness = try probe.harness(size: .init(width: 52, height: 5))
    defer { harness.shutdown() }
    let mailbox = RuntimeIssueMailbox.Contents()
    var decoder = TerminalInputEventDecoder<InputEvent>(
      mouseCoordinateMode: .cells,
      currentInputCapabilities: { .init(reportsRejectedPastes: true) },
      issues: mailbox,
      transform: { parser, input in parser.feed(input) },
      flushTransform: { parser in parser.flush() })
    #expect(decoder.decode(Array("\u{1B}[200~".utf8)).isEmpty)
    let chunk = [UInt8](repeating: 0x61, count: 65_536)
    for _ in 0..<(TerminalInputParser.maximumPasteBytes / chunk.count) {
      #expect(decoder.decode(chunk).isEmpty)
    }
    let rejection = decoder.decode(Array("secret\u{3}\r".utf8))
    try #require(rejection == [.paste(.oversized)])
    guard case .paste(let event) = rejection.first else { return }
    #expect(event.rejected && event.content.isEmpty)
    #expect(event != PasteEvent(content: ""))
    harness.runLoop.handlePaste(event)
    let frame = try harness.render()
    #expect(frame.contains("Paste exceeds the size limit"))
    #expect(!frame.contains("secret"))
    #expect(probe.selection == initial && probe.writes == 0 && probe.text == "abcdef")
    #expect(decoder.decode(Array("\u{1B}[1;9D\u{1B}[20".utf8)).isEmpty)
    #expect(decoder.decode(Array("1~x".utf8)) == [.key(.character("x"))])
    #expect(mailbox.pending.count == 1 && mailbox.pending.first?.detail == nil)
  }

  @Test("a multi-line paste with a focused button fires nothing")
  func multiLinePasteWithFocusedButtonFiresNothing() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PasteButtonGuardRoot"),
      size: .init(width: 60, height: 6)
    ) {
      PasteGuardButtonFixture()
    }
    defer { harness.shutdown() }

    _ = try harness.focusText("Delete")
    let frame = try harness.paste("rm -rf /\nyes\n final answer\n")
    #expect(
      frame.contains("activations 0"),
      "pasted newlines/spaces activated the focused button; frame:\n\(frame)"
    )
  }

  @Test("a paste with nothing focused fires nothing and types nothing")
  func pasteWithNoFocusIsDropped() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PasteNoFocusRoot"),
      size: .init(width: 60, height: 6)
    ) {
      PasteGuardKeyLogFixture(requiresFocus: false)
    }
    defer { harness.shutdown() }

    // The fixture's key handler is NOT on the focus path (nothing is
    // focusable), so the paste has no text-capable consumer.
    let frame = try harness.paste("abc\n")
    #expect(
      frame.contains("log []"),
      "an unfocused paste synthesized key events; frame:\n\(frame)"
    )
  }

  @Test("a paste into a focused key-handler view still delivers text characters")
  func pasteIntoKeyHandlerViewDeliversCharacters() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PasteKeyHandlerRoot"),
      size: .init(width: 60, height: 6)
    ) {
      PasteGuardKeyLogFixture(requiresFocus: true)
    }
    defer { harness.shutdown() }

    _ = try harness.focusText("console")
    // Characters and spaces still arrive (REPL-style compat); the newline
    // and tab must NOT synthesize `.return`/`.tab`.
    let frame = try harness.paste("ab c\td\n")
    #expect(
      frame.contains("log [a, b, space, c, d]"),
      "paste into a key-handler view lost its text compat path; frame:\n\(frame)"
    )
  }

  @Test("a paste into a focused key-handler view drops CRLF line endings")
  func pasteIntoKeyHandlerViewDropsCRLF() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PasteCRLFRoot"),
      size: .init(width: 60, height: 6)
    ) {
      PasteGuardKeyLogFixture(requiresFocus: true)
    }
    defer { harness.shutdown() }

    _ = try harness.focusText("console")
    // "\r\n" iterates as ONE Character holding two control scalars (UAX #29
    // GB3), so the control filter must look at scalars, not cluster length.
    let frame = try harness.paste("ab\r\nc\rd\te")
    #expect(
      frame.contains("log [a, b, c, d, e]"),
      "paste leaked line-ending control characters into the key handler; frame:\n\(frame)"
    )
  }
}

@MainActor
private struct PasteGuardButtonFixture: View {
  @State private var activations = 0

  var body: some View {
    VStack {
      Button("Delete") {
        activations += 1
      }
      Text("activations \(activations)")
    }
  }
}

@MainActor
private struct PasteGuardKeyLogFixture: View {
  let requiresFocus: Bool
  @State private var log: [String] = []

  var body: some View {
    VStack {
      if requiresFocus {
        Text("console")
          .focusable()
          .onKeyPress { keyPress in
            record(keyPress)
            return .handled
          }
      } else {
        Text("console")
          .onKeyPress { keyPress in
            record(keyPress)
            return .handled
          }
      }
      Text("log [\(log.joined(separator: ", "))]")
    }
  }

  private func record(_ keyPress: KeyPress) {
    switch keyPress.key {
    case .character(let character):
      log.append(String(character))
    case .space:
      log.append("space")
    case .return:
      log.append("return")
    case .tab:
      log.append("tab")
    default:
      log.append("other")
    }
  }
}
