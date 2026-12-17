import Observation
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

@MainActor
@Observable
private final class EditingJourney {
  var text: String
  var selection: TextEditorSelection?
  var second = ""
  var submits = 0
  var writes = 0
  var placements = 0
  var enabled = true
  var visible = true
  var editable = true
  var map = TextEditingKeymap.automatic
  @ObservationIgnored var actions: TextEditorActions?
  @ObservationIgnored var boundaries: [TextEditorBoundary] = []

  init(_ text: String = "abcdef", caret: Int = 2) {
    self.text = text
    selection = .init(anchor: caret, head: caret)
  }

  var binding: Binding<String> {
    Binding(
      get: { self.text },
      set: {
        self.writes += 1
        self.text = $0
      })
  }

  var selected: Binding<TextEditorSelection?> {
    Binding(
      get: { self.selection },
      set: {
        self.placements += 1
        self.selection = $0
      })
  }

  var next: Binding<String> { Binding(get: { self.second }, set: { self.second = $0 }) }
}

@MainActor
@Suite("Built-in editor journeys", .serialized)
struct TextEditingJourneyTests {
  private func send<V: View>(
    _ input: String, through harness: RunLoopTestHarness<V>,
    dialect: TerminalKeyboardProtocol = .classic
  ) throws {
    var parser = TerminalInputParser(keyboardProtocol: dialect)
    for byte in input.utf8 {
      for event in parser.feed([byte]) {
        switch event {
        case .key(let key): try harness.press(key)
        case .paste(let paste): try harness.paste(paste.content)
        default: Issue.record("Expected keyboard input")
        }
      }
    }
  }

  private func menu<V: View>(_ name: String, in harness: RunLoopTestHarness<V>) throws {
    try send("\u{7}\(name)\r", through: harness)
  }

  @Test(
    "menu, delivered Super, and classic VT select identical final cells",
    arguments: [
      ("\u{7}Row Start\r\u{7}Start Selection\r\u{5}", TerminalKeyboardProtocol.classic),
      ("\u{1B}[1;9D\u{1B}[1;10C", .kitty), ("\u{1B}[H\u{1B}[1;2F", .classic),
    ])
  func limitedInput(start: String, dialect: TerminalKeyboardProtocol) throws {
    let model = EditingJourney()
    let harness = try RunLoopTestHarness(size: .init(width: 4, height: 4)) {
      VStack(alignment: .leading, spacing: 0) {
        TextEditor(text: model.binding, selection: model.selected)
          .textEditorStyle(.plain)
          .textEditorOptions(.init(showsWrapMarkers: false))
          .frame(width: 4, height: 3)
        TextField("", text: model.next).textFieldStyle(.plain)
      }
    }
    defer { harness.shutdown() }
    try send(start, through: harness, dialect: dialect)
    #expect(model.text == "abcdef")
    #expect(
      model.selection?.range == 0..<4, "\(String(describing: model.selection)) \(harness.lines)")
    #expect(model.selection?.head == 4)
    #expect(model.selection?.headAffinity == .upstream)
    try menu("Copy Within App", in: harness)
    if start.first == "\u{7}" { try menu("Finish Selection", in: harness) }
    try menu("Document End", in: harness)
    #expect(model.selection?.range == 6..<6)
    #expect(model.writes == 0)
    try menu("Paste Within App", in: harness)
    #expect(model.text == "abcdefabcd")
    #expect(model.selection?.head == 10)
    try send("\u{1A}", through: harness)
    #expect(model.text == "abcdef")
    try menu("Redo", in: harness)
    #expect(model.text == "abcdefabcd")
    try menu("Find", in: harness)
    try send("ef\r", through: harness)
    #expect(model.selection?.range == 4..<6)
    try send("!\t?", through: harness)
    #expect(model.text == "abcd!abcd")
    #expect(model.second == "?")
    #expect(model.writes == 4)
  }

  @Test(
    "Kitty keeps shifted text and resolves base-layout panel shortcuts without changing the text")
  func internationalKeys() throws {
    let model = EditingJourney()
    let harness = try RunLoopTestHarness(size: .init(width: 36, height: 4)) {
      TextEditor(text: model.binding, selection: model.selected)
    }
    defer { harness.shutdown() }
    let controlG = "\u{1B}[1087::103;5u"
    try send(
      "\u{1B}[97:65;2u\u{1B}[49:33;2u\u{1B}[1092:1060:97;2u", through: harness, dialect: .kitty)
    #expect(model.text == "abA!Фcdef")
    // Explicit associated text takes priority over either key alternative.
    try send("\u{1B}[97:65;2;197u", through: harness, dialect: .kitty)
    #expect(model.text == "abA!ФÅcdef")
    try send(controlG + "Paste Literally\rxyz", through: harness, dialect: .kitty)
    // Primary Ctrl+U clears the prompt even when the base layout reports G.
    try send(
      "\u{1B}[117::103;5u\u{1B}[1092:1060:97;2u" + controlG + "\r", through: harness,
      dialect: .kitty)
    #expect(model.text == "abA!ФÅФcdef")
    try send("\u{1A}", through: harness)
    #expect(model.text == "abA!ФÅcdef")
  }

  @Test(
    "A consumed shortcut ends typing even when no action is available",
    arguments: [TextEditingCommand.consume, .copy])
  func consumedShortcut(_ command: TextEditingCommand) throws {
    let model = EditingJourney("", caret: 0)
    let harness = try RunLoopTestHarness(size: .init(width: 36, height: 4)) {
      TextEditor(text: model.binding)
        .textEditingKeymap(.terminal.binding(.functionKey(6), to: command))
    }
    defer { harness.shutdown() }
    try send("a", through: harness)
    try harness.press(.init(.functionKey(6)))
    try send("b\u{1A}", through: harness)
    #expect(model.text == "a")
  }

  @Test("classic Ctrl+A and a submit-on-Return composer still allow literal multiline input")
  func literalComposer() throws {
    let model = EditingJourney()
    let harness = try RunLoopTestHarness(size: .init(width: 36, height: 4)) {
      TextEditor(text: model.binding, selection: model.selected)
        .textEditingKeymap(.classic.binding(.return, to: .submit))
        .onSubmit { model.submits += 1 }
    }
    defer { harness.shutdown() }
    try send("\u{1}", through: harness)
    #expect(model.selection?.range == 0..<6)
    try menu("Paste Literally", in: harness)
    try send("one\rtwo", through: harness)
    #expect(model.writes == 0)
    try send("\u{7}\r", through: harness)
    #expect(model.text == "one\ntwo")
    #expect(model.submits == 0)
    try send("\r", through: harness)
    #expect(model.submits == 1)
    try send("\u{1A}", through: harness)
    #expect(model.text == "abcdef")
    #expect(model.selection?.range == 0..<6)
  }

  @Test("a newline-only literal paste preserves the selection in a single-line field")
  func literalField() throws {
    let model = EditingJourney()
    let harness = try RunLoopTestHarness(size: .init(width: 36, height: 4)) {
      TextField("Text", text: model.binding).textEditingKeymap(.classic)
    }
    defer { harness.shutdown() }
    try send("\u{1}", through: harness)
    try menu("Paste Literally", in: harness)
    try send("\r\u{7}\r", through: harness)
    #expect(model.text == "abcdef")
    #expect(model.writes == 0)
    try menu("Paste Literally", in: harness)
    try send("a\rb\u{7}\r", through: harness)
    #expect(model.text == "ab")
    #expect(model.writes == 1)
    try send("\u{1A}", through: harness)
    #expect(model.text == "abcdef")
  }

  @Test(
    "custom vertical deletions use the same displayed rows as movement",
    arguments: [
      (TextEditingMovement.up, "abghijkl"), (.down, "abcdefkl"),
      (.pageUp, "abghijkl"), (.pageDown, "abcdefkl"),
    ])
  func verticalDeletion(direction: TextEditingMovement, remaining: String) throws {
    let model = EditingJourney("abcdefghijkl", caret: 6)
    let harness = try RunLoopTestHarness(size: .init(width: 4, height: 2)) {
      TextEditor(text: model.binding, selection: model.selected)
        .textEditorStyle(.plain)
        .textEditorOptions(.init(showsWrapMarkers: false))
        .textEditingKeymap(.automatic.binding(.character("x"), to: .delete(to: direction)))
        .scrollIndicators(.hidden)
        .frame(width: 4, height: 2)
    }
    defer { harness.shutdown() }
    try send("x", through: harness)
    #expect(model.text == remaining)
    try send("\u{1A}", through: harness)
    #expect(model.text == "abcdefghijkl")
    #expect(model.selection?.range == 6..<6)
  }

  @Test("a scoped action follows toolbar focus and cannot operate after removal")
  func toolbar() throws {
    let model = EditingJourney()
    let harness = try RunLoopTestHarness(size: .init(width: 25, height: 6)) {
      TextEditorReader { actions in
        let _ = model.actions = actions
        VStack {
          if model.visible {
            TextEditor(text: model.binding, selection: model.selected)
              .frame(width: 20, height: 3)
          }
          Button("Insert") { _ = actions.perform(.insertNewline) }
        }
      }
    }
    defer { harness.shutdown() }
    let actions = try #require(model.actions)
    #expect(actions.canPerform(.insertNewline))
    #expect(actions.shortcuts(for: .editMenu).isEmpty)
    #expect(actions.perform(.passThrough) == .unavailable)
    try send("\t\r", through: harness)
    #expect(model.text == "ab\ncdef")
    try send("!", through: harness)
    #expect(model.text == "ab\n!cdef")
    #expect(actions.shortcuts(for: .editMenu) == ["Ctrl+G", "F4"])
    model.visible = false
    try harness.render()
    #expect(actions.perform(.undo) == .unavailable)
    #expect(!actions.canPerform(.insertNewline))
  }

  @Test("focusing an unrelated editor revokes a reader target even when the proxy was idle")
  func toolbarScope() throws {
    let model = EditingJourney()
    let harness = try RunLoopTestHarness(size: .init(width: 40, height: 8)) {
      VStack {
        TextEditorReader { actions in
          let _ = model.actions = actions
          VStack {
            TextEditor(text: model.binding).frame(height: 2)
            Button("Insert") { _ = actions.perform(.insertNewline) }
              .disabled(!actions.canPerform(.insertNewline))
          }
        }
        TextField("Outside", text: model.next)
        Button("Outside action") {}
      }
    }
    defer { harness.shutdown() }
    let actions = try #require(model.actions)
    #expect(actions.canPerform(.insertNewline))
    try send("\t\r", through: harness)
    #expect(model.text == "abcdef\n")
    try send("\t\t!\t", through: harness)
    #expect(model.second == "!")
    #expect(actions.perform(.insertNewline) == .unavailable)
    #expect(actions.commands.isEmpty)
    #expect(model.text == "abcdef\n")
  }

  @Test("selectable-only blocks key, paste, proxy and undo routes and allows find")
  func selectableOnly() throws {
    let model = EditingJourney()
    let harness = try RunLoopTestHarness(size: .init(width: 40, height: 5)) {
      TextEditorReader { actions in
        let _ = model.actions = actions
        TextEditor(text: model.binding, selection: model.selected)
          .textEditorOptions(.init(isEditable: model.editable))
      }
    }
    defer { harness.shutdown() }
    try send("x", through: harness)
    model.editable = false
    try harness.render()
    try harness.paste("bad")
    try send("y\u{1A}\r", through: harness)
    let actions = try #require(model.actions)
    #expect(actions.perform(.insertText("bad")) == .unavailable)
    #expect(actions.perform(.undo) == .unavailable)
    #expect(actions.perform(.replaceAll) == .unavailable)
    try menu("Find", in: harness)
    try send("cd\r", through: harness)
    #expect(model.text == "abxcdef")
    #expect(model.selection?.range == 3..<5)
    #expect(actions.canPerform(.copyWithinApp))
  }

  @Test("case-folded replacement, menu cancellation and undo preserve source bytes")
  func findAndReplace() throws {
    let model = EditingJourney("Straße, STRASSE. Straße", caret: 0)
    let harness = try RunLoopTestHarness(size: .init(width: 30, height: 5)) {
      TextEditor(text: model.binding, selection: model.selected)
    }
    defer { harness.shutdown() }
    let original = model.text
    try menu("Find", in: harness)
    try send("strasse", through: harness)
    try harness.press(.init(.escape))
    #expect(model.selection?.range == 0..<0)
    try menu("Replace All", in: harness)
    try send("strasse\rRoad\r", through: harness)
    #expect(model.text == "Road, Road. Road")
    #expect(model.writes == 1)
    try send("\u{1A}", through: harness)
    #expect(model.text.utf8.elementsEqual(original.utf8))
    #expect(model.selection?.range == 0..<0)
  }

  @Test("adjacent kills through the Edit menu share the same yank buffer")
  func menuYank() throws {
    let model = EditingJourney("ab\ncd", caret: 0)
    let harness = try RunLoopTestHarness(size: .init(width: 38, height: 4)) {
      TextEditor(text: model.binding, selection: model.selected)
    }
    defer { harness.shutdown() }
    try menu("Cut to Paragraph End", in: harness)
    #expect(model.text == "\ncd")
    try menu("Cut to Paragraph End", in: harness)
    #expect(model.text == "cd")
    try menu("Yank", in: harness)
    #expect(model.text == "ab\ncd")
  }

  @Test("replace all keeps a broken history warning visible")
  func replaceHistoryBreak() throws {
    let model = EditingJourney("a a", caret: 0)
    let harness = try RunLoopTestHarness(size: .init(width: 40, height: 4)) {
      TextEditor(text: model.binding, selection: model.selected)
        .textEditorOptions(.init(historyByteLimit: 3))
    }
    defer { harness.shutdown() }
    try menu("Replace All", in: harness)
    try send("a\rb\r", through: harness)
    #expect(model.text == "b b")
    #expect(harness.lines.contains { $0.contains("Edit exceeds the undo limit") })
    try send("\u{1A}", through: harness)
    #expect(model.text == "b b")
  }

  @Test("automatic rewrites undo to the typed token and never change a paste")
  func smartEdits() throws {
    let model = EditingJourney("", caret: 0)
    let dictionary = TextEditingDictionary(words: ["the"], replacements: ["teh": "the"])
    let harness = try RunLoopTestHarness(size: .init(width: 30, height: 5)) {
      TextEditor(text: model.binding, selection: model.selected)
        .textEditingServices(.init(dictionary: dictionary))
        .textEditorOptions(.init(smartQuotes: true, smartDashes: true, automaticCorrection: true))
    }
    defer { harness.shutdown() }
    try send("teh ", through: harness)
    #expect(model.text == "the ")
    #expect(model.writes == 4)
    try send("\u{1A}", through: harness)
    #expect(model.text == "teh ")
    try harness.paste("teh --\"")
    #expect(model.text == "teh teh --\"")
    try send("--", through: harness)
    #expect(model.text.hasSuffix("—"))
  }

  @Test("movement at a vertical boundary invokes only the unmodified recall callback")
  func boundaries() throws {
    let model = EditingJourney()
    let harness = try RunLoopTestHarness(size: .init(width: 24, height: 4)) {
      TextEditor(text: model.binding, selection: model.selected)
        .onTextEditorBoundary {
          model.boundaries.append($0)
          return .handled
        }
    }
    defer { harness.shutdown() }
    try harness.press(.init(.arrowUp))
    try harness.press(.init(.arrowDown))
    try harness.press(.init(.arrowUp, modifiers: .shift))
    #expect(model.boundaries == [.upAtFirstRow, .downAtLastRow])
    #expect(model.writes == 0)
  }
}
