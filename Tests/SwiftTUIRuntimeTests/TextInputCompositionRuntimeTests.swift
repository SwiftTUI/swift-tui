@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
final class EditingRuntimeProbe {
  let identity = testIdentity("TextEditingRuntimeEditor")
  var text: String
  var selection: TextEditorSelection?
  var writes = 0
  var publishes = 0
  var document = 1
  var language = TextEditingServices()
  var transform: (String) -> String = { $0 }

  init(_ text: String, selection: TextEditorSelection? = nil) {
    self.text = text
    self.selection = selection
  }

  var binding: Binding<String> {
    Binding(
      get: { self.text },
      set: {
        self.writes += 1
        self.text = self.transform($0)
      })
  }

  var selected: Binding<TextEditorSelection?> {
    Binding(
      get: { self.selection },
      set: {
        self.publishes += 1
        self.selection = $0
      })
  }

  func harness(
    size: CellSize = .init(width: 22, height: 5), services: TextEditingServices = .init(),
    options: TextEditorOptions = .init(showsWrapMarkers: false)
  ) throws -> StressRuntimeHarness<some View> {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("EditingProbeRoot"), size: size
    ) { [self] in
      TextEditor(text: binding, selection: selected)
        .id(identity).textEditorStyle(.plain)
        .textEditingServices(services).textEditorOptions(options)
    }
    _ = try harness.focus(identity)
    return harness
  }

  func editor<V: View>(_ harness: StressRuntimeHarness<V>) throws -> TextInputController {
    let target = harness.runLoop.liveKeyHandlerRegistry.textEditor(identity: identity)
    return try #require(target as? TextInputController)
  }
}

@MainActor
@Suite("Native edit ownership and pending editor effects", .serialized)
struct TextInputCompositionRuntimeTests {
  private func client() -> TextEditingClient {
    let clipboard = TextEditingClipboard()
    return .init(id: ObjectIdentifier(clipboard), isBrowser: true, clipboard: clipboard)
  }

  private func target<V: View>(_ harness: StressRuntimeHarness<V>, _ probe: EditingRuntimeProbe)
    throws -> String
  {
    let node = try #require(
      harness.runLoop.presentedSemanticSnapshot.accessibilityNodes.first {
        $0.actionIdentity == probe.identity
      })
    return try #require(node.actionTarget)
  }

  @Test("secure focus requests expire on a rebound or externally replaced value, never on typing")
  func secureTargetLifetime() throws {
    let probe = EditingRuntimeProbe("")
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("SecureTargetLifetime"), size: .init(width: 24, height: 2)
    ) {
      SecureField("Password", text: probe.binding.withBindingSource(probe.document))
        .id(probe.identity)
    }
    defer { harness.shutdown() }
    _ = try harness.focus(probe.identity)
    let initial = try target(harness, probe)
    let editor = try probe.editor(harness)
    #expect(editor.perform(.insertText("a")) == .changed)
    _ = try harness.renderAfterExternalMutation()
    #expect(try target(harness, probe) == initial)
    probe.document += 1
    _ = try harness.renderAfterExternalMutation()
    let rebound = try target(harness, probe)
    #expect(rebound != initial)
    #expect(
      harness.runLoop.handleAccessibilityAction(.init(target: initial, action: .focus))
        == .staleTarget)
    probe.text = "b"
    _ = try harness.renderAfterExternalMutation()
    let replaced = try target(harness, probe)
    #expect(replaced != rebound)
    #expect(
      harness.runLoop.handleAccessibilityAction(.init(target: rebound, action: .focus))
        == .staleTarget)
    _ = try harness.renderAfterExternalMutation()
    #expect(try target(harness, probe) == replaced)
    #expect(probe.writes == 1)
  }

  @Test("equal-valued documents have independent histories, panels and pending cut leases")
  func equalRetarget() throws {
    let probe = EditingRuntimeProbe("abc")
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("EditingRetarget"), size: .init(width: 20, height: 3)
    ) {
      TextEditor(text: probe.binding.withBindingSource(probe.document))
        .id(probe.identity)
    }
    defer { harness.shutdown() }
    _ = try harness.focus(probe.identity)
    let first = try probe.editor(harness)
    let oldTarget = try target(harness, probe)
    #expect(first.perform(.insertText("d")) == .changed)
    #expect(first.perform(.selectAll) == .changed)
    let owner = client()
    try TextEditingClient.$current.withValue(owner) {
      #expect(first.perform(.cut) == .pending)
      let request = try #require(first.clipboardRequest)
      probe.document += 1
      _ = try harness.renderAfterExternalMutation()
      let second = try probe.editor(harness)
      #expect(second.documentID != first.documentID)
      #expect(try target(harness, probe) != oldTarget)
      #expect(second.value.selection == .caret(at: TextOffset(4)))
      #expect(!second.canPerform(.undo))
      #expect(!second.completeClipboard(id: request.id, outcome: .confirmed))
      #expect(!first.completeClipboard(id: request.id, outcome: .confirmed))
      #expect(probe.text == "abcd")
      #expect(second.perform(.find) == .consumed)
      probe.document += 1
      _ = try harness.renderAfterExternalMutation()
      let third = try probe.editor(harness)
      #expect(!third.panelActive)
    }
  }

  @Test("equivalent dictionaries preserve marks and suggestions until the entries change")
  func dictionaryChange() async throws {
    let probe = EditingRuntimeProbe("teh")
    func services(words: Set<String>, replacement: String) -> TextEditingServices {
      .init(dictionary: .init(words: words, replacements: ["teh": replacement]))
    }
    probe.language = services(words: ["the", "ten"], replacement: "the")
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("EditingDictionary"), size: .init(width: 30, height: 4)
    ) {
      TextEditor(text: probe.binding).id(probe.identity)
        .textEditingServices(probe.language)
    }
    defer { harness.shutdown() }
    _ = try harness.focus(probe.identity)
    let editor = try probe.editor(harness)
    #expect(editor.perform(.checkSpelling) == .pending)
    await editor.session.languageTask?.value
    #expect(editor.session.spellingRanges == [0..<3])
    #expect(editor.perform(.substitute) == .pending)
    await editor.session.languageTask?.value
    #expect(editor.panelPresentation.choice?.hasPrefix("the") == true)

    probe.language = services(words: ["ten", "the"], replacement: "the")
    _ = try harness.renderAfterExternalMutation()
    let same = try probe.editor(harness)
    #expect(same.session.spellingRanges == [0..<3])
    #expect(same.panelPresentation.choice?.hasPrefix("the") == true)

    probe.language = services(words: ["ten", "the"], replacement: "ten")
    _ = try harness.renderAfterExternalMutation()
    let changed = try probe.editor(harness)
    #expect(!changed.panelActive)
    #expect(changed.perform(.substitute) == .pending)
    await changed.session.languageTask?.value
    #expect(changed.panelPresentation.choice?.hasPrefix("ten") == true)
    #expect(changed.handle(.init(.escape)))
    #expect(changed.perform(.checkSpelling) == .pending)
    await changed.session.languageTask?.value
    #expect(changed.session.spellingRanges == [0..<3])

    probe.language = services(words: ["teh", "ten", "the"], replacement: "ten")
    _ = try harness.renderAfterExternalMutation()
    let accepted = try probe.editor(harness)
    #expect(accepted.session.spellingRanges.isEmpty)
    #expect(accepted.perform(.nextMisspelling) == .pending)
    await accepted.session.languageTask?.value
    #expect(accepted.session.spellingRanges.isEmpty)
    #expect(accepted.value.selection.isCollapsed)
    #expect(probe.writes == 0)
  }

  @Test("changing dictionary tokenization invalidates a pending completion in the same locale")
  func tokenizerChange() async throws {
    let probe = EditingRuntimeProbe("test")
    func services(_ words: Set<String>) -> TextEditingServices {
      .init(tokenizer: .dictionary(words), operations: [.completion]) { _ in
        .suggestions(["testing"])
      }
    }
    probe.language = services(["test"])
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("EditingTokenizer"), size: .init(width: 24, height: 4)
    ) {
      TextEditor(text: probe.binding).id(probe.identity)
        .textEditingServices(probe.language)
    }
    defer { harness.shutdown() }
    _ = try harness.focus(probe.identity)
    let editor = try probe.editor(harness)
    #expect(editor.perform(.complete) == .pending)
    // Both synchronous renders run before the provider can resume on the main actor.
    let task = try #require(editor.session.languageTask)
    probe.language = services(["test"])
    _ = try harness.renderAfterExternalMutation()
    #expect(!task.isCancelled)
    #expect(try probe.editor(harness).panelActive)
    probe.language = services(["te", "st"])
    _ = try harness.renderAfterExternalMutation()
    await task.value
    #expect(task.isCancelled)
    #expect(try !probe.editor(harness).panelActive)
    #expect(probe.writes == 0)
  }

  @Test("changing the provider language invalidates its pending answer")
  func changeLanguage() async throws {
    let probe = EditingRuntimeProbe("test")
    let started = AsyncEvent()
    let finish = AsyncEvent()
    probe.language = .init(locale: "en", operations: [.completion]) { _ in
      started.fire()
      await finish.wait()
      return .suggestions(["testing"])
    }
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("EditingLanguage"), size: .init(width: 24, height: 4)
    ) {
      TextEditor(text: probe.binding).id(probe.identity)
        .textEditingServices(probe.language)
    }
    defer { harness.shutdown() }
    _ = try harness.focus(probe.identity)
    let editor = try probe.editor(harness)
    #expect(editor.perform(.complete) == .pending)
    let pending = try #require(editor.session.languageTask)
    await started.wait()
    probe.language = .init(locale: "sv-SE")
    _ = try harness.renderAfterExternalMutation()
    finish.fire()
    await pending.value
    #expect(pending.isCancelled)
    #expect(try !probe.editor(harness).panelActive)
    #expect(probe.writes == 0)
  }

  @Test("Shortcut hints follow the active keyboard and expire with its browser connection")
  func shortcutSources() throws {
    let probe = EditingRuntimeProbe("abc")
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    #expect(editor.shortcutLabels(for: .editMenu).isEmpty)
    #expect(editor.handle(.init(.arrowLeft, metadata: .init(transport: .classic))))
    #expect(editor.shortcutLabels(for: .editMenu) == ["Ctrl+G", "F4"])
    #expect(editor.shortcutLabels(for: .startSelection) == ["F2"])
    #expect(editor.shortcutLabels(for: .finishSelection).isEmpty)
    #expect(editor.handle(.init(.functionKey(2), metadata: .init(transport: .kitty))))
    #expect(editor.shortcutLabels(for: .startSelection).isEmpty)
    #expect(editor.shortcutLabels(for: .finishSelection) == ["Ctrl+Space", "F2"])
    #expect(editor.handle(.init(.functionKey(2), metadata: .init(transport: .kitty))))
    #expect(
      editor.handle(
        .init(.arrowRight, metadata: .init(convention: .desktop, transport: .windows))))
    #expect(editor.shortcutLabels(for: .editMenu) == ["Shift+F10"])
    #expect(editor.shortcutLabels(for: .find) == ["Ctrl+F"])
    let owner = client()
    let other = client()
    TextEditingClient.$current.withValue(owner) {
      #expect(
        editor.handle(
          .init(.arrowLeft, metadata: .init(convention: .apple, transport: .browser))))
      #expect(editor.shortcutLabels(for: .editMenu) == ["Shift+F10"])
      #expect(editor.shortcutLabels(for: .find) == ["Command+F"])
      #expect(editor.shortcutLabels(for: .complete).isEmpty)
    }
    editor.retire(clientID: try #require(other.id))
    #expect(editor.shortcutLabels(for: .find) == ["Command+F"])
    editor.retire(clientID: try #require(owner.id))
    #expect(editor.shortcutLabels(for: .find).isEmpty)
  }

  @Test(
    "assistive review actions have localized shortcuts and respect separate read-only policy",
    arguments: [false, true])
  func localizedAccess(selectableOnly: Bool) throws {
    let probe = EditingRuntimeProbe("abc", selection: .init(anchor: 0, head: 3))
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("EditingAccessibility"), size: .init(width: 26, height: 4)
    ) {
      TextEditor(text: probe.binding, selection: probe.selected)
        .id(probe.identity)
        .textEditorOptions(.init(isEditable: !selectableOnly))
        .textEditingServices(.init(commandNames: [TextEditingCommand.copyWithinApp.id: "Kopiera"]))
        .textEditingKeymap(
          .terminal.binding(.character("b"), modifiers: .ctrl, to: .copyWithinApp)
        )
        .accessibilityProperties(.init(readOnly: true))
    }
    defer { harness.shutdown() }
    _ = try harness.focus(probe.identity)
    let initial = try #require(
      harness.runLoop.presentedSemanticSnapshot.accessibilityNodes.first {
        $0.actionIdentity == probe.identity
      })
    #expect(initial.control?.customActions.contains("Kopiera") == true)
    try harness.pressKey(
      KeyPress(.character("b"), modifiers: .ctrl, metadata: .init(transport: .classic)))
    let node = try #require(
      harness.runLoop.presentedSemanticSnapshot.accessibilityNodes.first {
        $0.actionIdentity == probe.identity
      })
    let target = try #require(node.actionTarget)
    let label = "Kopiera (Ctrl+B)"
    #expect(node.control?.customActions.contains(label) == true)
    let response = harness.runLoop.handleAccessibilityAction(
      .init(target: target, action: .custom(label)))
    #expect(response == (selectableOnly ? .accepted : .unsupported))
    #expect(
      harness.runLoop.handleAccessibilityAction(
        .init(target: target, action: .setValue(.text("other")))) == .unsupported)
    #expect(probe.writes == 0)
    #expect(probe.text == "abc")
  }

  @Test(
    "Find and Replace can toggle whole words without the browser Close Tab key",
    arguments: [TextEditingCommand.find, .replace])
  func searchShortcut(_ command: TextEditingCommand) throws {
    let probe = EditingRuntimeProbe("word words", selection: .init(anchor: 0, head: 4))
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    _ = editor.perform(command)
    let toggle = KeyPress(
      .character("g"), modifiers: .ctrl,
      metadata: .init(convention: .desktop, transport: .browser))
    #expect(editor.capturedKeys(convention: .desktop).contains(toggle))
    #expect(editor.panelPresentation.announcement?.contains("Ctrl+W") == false)
    #expect(editor.panelPresentation.announcement?.contains("Ctrl+G") == true)
    #expect(editor.handle(toggle))
    #expect(editor.panelPresentation.announcement?.contains("1 of 1") == true)
    #expect(editor.handle(toggle))
    #expect(editor.panelPresentation.announcement?.contains("1 of 2") == true)
    #expect(probe.writes == 0)
  }

  @Test("a compact panel exposes long labels, search results and an intact query")
  func compactPanel() throws {
    let probe = EditingRuntimeProbe("wordword", selection: .init(anchor: 0, head: 4))
    let harness = try probe.harness(size: .init(width: 4, height: 1))
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    _ = editor.perform(.editMenu)
    editor.appendToPanel("Copy Within App")
    let first = editor.panelPresentation.visibleChoice
    let contentWidth = try #require(editor.viewport?.clippedViewportRect.size.width)
    #expect(first == String("Copy".prefix(contentWidth)))
    #expect(editor.panelPresentation.announcement?.contains("Copy Within App") == true)
    _ = editor.handle(.init(.character("f"), modifiers: .ctrl))
    #expect(editor.panelPresentation.visibleChoice != first)
    _ = editor.handle(.init(.character("b"), modifiers: .ctrl))
    #expect(editor.panelPresentation.visibleChoice == first)
    _ = editor.handle(.init(.escape))
    _ = editor.perform(.find)
    #expect(editor.panelPresentation.announcement?.hasPrefix("Find") == true)
    #expect(editor.panelPresentation.announcement?.contains("1 of 2") == true)
    _ = editor.handle(.init(.character("n"), modifiers: .ctrl))
    #expect(editor.panelPresentation.choice?.hasPrefix("2 of 2") == true)
    _ = editor.handle(.init(.return))
    #expect(probe.selection?.range == 4..<8)
    _ = editor.perform(.find)
    editor.appendToPanel("東京")
    #expect(editor.panelPresentation.prompt == "京▏")
    editor.appendToPanel("\u{1B}\t")
    #expect(editor.panelPresentation.prompt == "␛⇥▏")
    #expect(probe.writes == 0)
  }

  @Test("IME and accessibility snapshots share compact undo patches")
  func compactSnapshots() throws {
    let probe = EditingRuntimeProbe("prefix e suffix", selection: .init(anchor: 8, head: 7))
    let harness = try probe.harness(options: .init(historyByteLimit: 6))
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    #expect(
      editor.apply(
        .init(
          revision: editor.revision, range: 7..<8, replacement: "e\u{301}", anchor: 9, head: 9,
          phase: .marked)))
    #expect(
      editor.apply(
        .init(
          revision: editor.revision, range: 7..<9, replacement: "é", anchor: 8, head: 8,
          phase: .commit)))
    #expect(editor.session.document.history.retainedBytes == 3)
    #expect(editor.accessibility(.setValue(.text("prefix a suffix"))) == .changed)
    #expect(editor.session.document.history.retainedBytes == 6)
    #expect(editor.perform(.undo) == .changed)
    #expect(probe.text.utf8.elementsEqual("prefix é suffix".utf8))
    #expect(editor.perform(.undo) == .changed)
    #expect(probe.text == "prefix e suffix")
    #expect(probe.selection == .init(anchor: 8, head: 7))
  }

  @Test("a status badge and the editor lay out the same marked revision")
  func markedLayoutWithBadge() throws {
    let probe = EditingRuntimeProbe("abc")
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    try TextEditingClient.$current.withValue(client()) {
      // Both values occupy three UTF-8 bytes. A revision for the displayed
      // text must never populate the cache with the committed value.
      editor.session.status = "Ready"
      let mark = HostTextEdit(
        revision: 0, range: 0..<3, replacement: "界", anchor: 1, head: 1, phase: .marked)
      #expect(editor.apply(mark))
      #expect(editor.panelPresentation.prompt == "Ready")
      #expect(editor.layout()?.textCount == 1)
      let frame = try harness.renderAfterExternalMutation()
      #expect(frame.contains("界"))
      #expect(!frame.contains("abc"))
      #expect(probe.writes == 0)
      let cancel = HostTextEdit(
        revision: 0, range: 0..<0, replacement: "", anchor: 0, head: 0, phase: .cancel)
      #expect(try probe.editor(harness).apply(cancel))
      let restored = try harness.renderAfterExternalMutation()
      #expect(restored.contains("abc"))
      #expect(probe.writes == 0)
    }
  }

  @Test("preedit and cancellation never publish, commit once and undo in a single step")
  func composition() throws {
    let probe = EditingRuntimeProbe("a😀c", selection: .init(anchor: 2, head: 1))
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    let first = client()
    let other = client()
    let preedit = HostTextEdit(
      revision: 0, range: 1..<3, replacement: "に", anchor: 2, head: 2, phase: .marked)
    let commit = HostTextEdit(
      revision: 0, range: 1..<2, replacement: "日本", anchor: 3, head: 3, phase: .commit)
    TextEditingClient.$current.withValue(first) {
      #expect(editor.apply(preedit) == true)
      #expect(editor.displayValue.text == "aにc")
      #expect(
        !editor.apply(
          .init(
            revision: editor.revision, range: 1..<2, replacement: "x", anchor: 2, head: 2,
            phase: .paste)))
      #expect(editor.displayValue.text == "aにc")
      #expect(editor.handle(.init(.return)) == true)
      #expect(probe.writes == 0)
    }
    TextEditingClient.$current.withValue(other) {
      #expect(editor.apply(commit) == false)
    }
    TextEditingClient.$current.withValue(first) {
      #expect(
        editor.apply(
          .init(
            revision: 0, range: 0..<0, replacement: "", anchor: 0, head: 0, phase: .cancel)) == true
      )
      #expect(editor.displayValue.text == "a😀c")
      #expect(probe.writes == 0)
      #expect(editor.apply(preedit) == true)
      #expect(editor.apply(commit) == true)
      #expect(editor.apply(commit) == false)
      #expect(probe.text == "a日本c")
      #expect(probe.writes == 1)
      #expect(probe.publishes == 1)
      #expect(editor.perform(.undo) == .changed)
      #expect(probe.text == "a😀c")
      #expect(probe.selection == .init(anchor: 2, head: 1))
      #expect(editor.canPerform(.undo) == false)
    }
  }

  @Test("strict edits reject broken UTF-16 and insertions cannot forge a target selection")
  func strictRanges() throws {
    let probe = EditingRuntimeProbe("a😀e\u{301}")
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    for illegal in [-1, 2, 4, 6, Int.max] {
      #expect(
        editor.apply(
          .init(
            revision: 0, range: 0..<0, replacement: "",
            anchor: illegal, head: illegal, phase: .selection)) == false)
    }
    #expect(
      editor.apply(
        .init(
          revision: 0, range: 0..<0, replacement: "x",
          anchor: 1, head: 1, phase: .insert)) == false)
    #expect(
      editor.apply(
        .init(
          revision: 0, range: 1..<2, replacement: "x",
          anchor: 2, head: 2, phase: .commit)) == false)
    #expect(probe.writes == 0)
    #expect(
      editor.apply(
        .init(
          revision: 0, range: 5..<5, replacement: "x",
          anchor: 6, head: 6, phase: .insert)) == true)
    #expect(probe.text == "a😀e\u{301}x")
  }

  @Test("a native paste cannot delete a selection by normalizing to an empty string")
  func emptyFieldPaste() throws {
    let probe = EditingRuntimeProbe("abc")
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("FieldPaste"), size: .init(width: 20, height: 3)
    ) {
      TextField("Text", text: probe.binding).id(probe.identity)
    }
    defer { harness.shutdown() }
    _ = try harness.focus(probe.identity)
    let editor = try probe.editor(harness)
    #expect(editor.perform(.selectAll) == .changed)
    #expect(
      !editor.apply(
        .init(
          revision: editor.revision, range: 0..<3, replacement: "\r\n",
          anchor: 0, head: 0, phase: .paste)))
    #expect(probe.writes == 0)
    #expect(editor.value.selection.range.offsets == 0..<3)
    #expect(!editor.canPerform(.undo))
  }

  @Test("external text, selection-only writes and transformed bindings have distinct histories")
  func replacement() throws {
    let probe = EditingRuntimeProbe("a")
    let harness = try probe.harness()
    defer { harness.shutdown() }
    _ = try harness.pressKey(.init(.character("b")))
    probe.selection = .init(anchor: 0, head: 1)
    _ = try harness.renderAfterExternalMutation()
    let editor = try probe.editor(harness)
    #expect(editor.canPerform(.undo) == true)
    #expect(editor.value.selection.range.offsets == 0..<1)
    #expect(probe.writes == 1)
    probe.text = "new"
    _ = try harness.renderAfterExternalMutation()
    let reset = try probe.editor(harness)
    #expect(!reset.canPerform(.undo))
    #expect(reset.value.selection == .caret(at: TextOffset(3)))
    probe.transform = { $0.uppercased() }
    _ = try harness.pressKey(.init(.character("z")))
    #expect(probe.text == "NEWZ")
    #expect(try !probe.editor(harness).canPerform(.undo))
  }

  @Test("a cut requires current selection, lease, target, revision and confirmation")
  func confirmedCut() throws {
    let probe = EditingRuntimeProbe("abc", selection: .init(anchor: 2, head: 0))
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    let owner = client()
    let wrong = client()
    try TextEditingClient.$current.withValue(owner) {
      for answer: EditorClipboardOutcome in [.denied, .failed, .timeout, .sent] {
        #expect(editor.perform(.cut) == .pending)
        let request = try #require(editor.clipboardRequest)
        #expect(request.text == "ab")
        TextEditingClient.$current.withValue(wrong) {
          #expect(editor.completeClipboard(id: request.id, outcome: .confirmed) == false)
        }
        #expect(editor.completeClipboard(id: request.id, outcome: answer) == true)
        #expect(editor.completeClipboard(id: request.id, outcome: .confirmed) == false)
        #expect(probe.text == "abc")
        #expect(probe.writes == 0)
      }
      #expect(editor.perform(.cut) == .pending)
      let stale = try #require(editor.clipboardRequest)
      _ = editor.perform(.editMenu)
      #expect(editor.handle(.init(.escape)) == true)
      #expect(editor.completeClipboard(id: stale.id, outcome: .confirmed) == false)
      #expect(probe.text == "abc")
      #expect(editor.perform(.cut) == .pending)
      let valid = try #require(editor.clipboardRequest)
      #expect(editor.completeClipboard(id: valid.id, outcome: .confirmed) == true)
      #expect(probe.text == "c")
      #expect(probe.writes == 1)
      #expect(editor.completeClipboard(id: valid.id, outcome: .confirmed) == false)
      #expect(editor.perform(.undo) == .changed)
      #expect(probe.text == "abc")
      #expect(probe.selection == .init(anchor: 2, head: 0))
      #expect(editor.perform(.paste) == .pending)
      let paste = try #require(editor.clipboardRequest)
      probe.text = "outside"
      #expect(editor.completeClipboard(id: paste.id, outcome: .text("old")) == false)
      #expect(probe.text == "outside")
    }
  }

  @Test("retiring a lease cancels only that client's effects and rejects late responses")
  func disconnect() throws {
    let probe = EditingRuntimeProbe("abc", selection: .init(anchor: 2, head: 0))
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    let owner = client()
    let id = try #require(owner.id)
    let other = client()
    let otherID = try #require(other.id)
    try TextEditingClient.$current.withValue(owner) {
      #expect(editor.perform(.editMenu) == .consumed)
      editor.retire(clientID: otherID)
      #expect(editor.panelActive)
      editor.retire(clientID: id)
      #expect(!editor.panelActive)
      #expect(
        editor.apply(
          .init(
            revision: 0, range: 0..<2, replacement: "中", anchor: 1,
            head: 1, phase: .marked)) == true)
      editor.retire(clientID: otherID)
      #expect(editor.displayValue.text == "中c")
      editor.retire(clientID: id)
      #expect(editor.displayValue.text == "abc")
      #expect(editor.perform(.cut) == .pending)
      let request = try #require(editor.clipboardRequest)
      editor.retire(clientID: otherID)
      #expect(editor.clipboardRequest == request)
      owner.clipboard.retire()
      #expect(editor.completeClipboard(id: request.id, outcome: .confirmed) == false)
      editor.retire(clientID: id)
      #expect(editor.clipboardRequest == nil)
    }
    #expect(probe.writes == 0)
  }

  @Test("clipboard and status deadlines use the run loop clock without sleeping")
  func expiry() throws {
    let probe = EditingRuntimeProbe("draft", selection: .init(anchor: 0, head: 5))
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let instant = MonotonicInstant.now()
    harness.runLoop.frameClock = { instant }
    let editor = try probe.editor(harness)
    try TextEditingClient.$current.withValue(client()) {
      #expect(editor.perform(.cut) == .pending)
      let request = try #require(editor.clipboardRequest)
      harness.runLoop.drainGestureDeadlines(at: instant.advanced(by: .seconds(9)))
      #expect(editor.clipboardRequest == request)
      harness.runLoop.drainGestureDeadlines(at: instant.advanced(by: .seconds(10)))
      #expect(editor.clipboardRequest == nil)
      #expect(editor.completeClipboard(id: request.id, outcome: .confirmed) == false)
      #expect(probe.writes == 0)
      #expect(editor.panelPresentation.prompt == "Clipboard request timed out")
      harness.runLoop.drainGestureDeadlines(at: instant.advanced(by: .seconds(13)))
      #expect(editor.panelPresentation.prompt == nil)
    }
  }

  @Test("an overdue acknowledgement cannot win a race with the timeout frame")
  func expiredBeforeCallback() throws {
    let probe = EditingRuntimeProbe("draft", selection: .init(anchor: 5, head: 0))
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let start = MonotonicInstant.now()
    harness.runLoop.frameClock = { start }
    let editor = try probe.editor(harness)
    try TextEditingClient.$current.withValue(client()) {
      #expect(editor.perform(.cut) == .pending)
      let request = try #require(editor.clipboardRequest)
      harness.runLoop.frameClock = { start.advanced(by: .seconds(10)) }
      #expect(editor.completeClipboard(id: request.id, outcome: .confirmed) == false)
      #expect(editor.clipboardRequest == nil)
      #expect(probe.writes == 0)
      #expect(editor.panelPresentation.prompt == "Clipboard request timed out")
      #expect(editor.perform(.cut) == .pending)
      let fresh = try #require(editor.clipboardRequest)
      #expect(editor.completeClipboard(id: fresh.id, outcome: .confirmed) == true)
      #expect(probe.text.isEmpty)
    }
  }

  @Test("the app clipboard retires with its client and never crosses clients")
  func scopedClipboard() throws {
    let probe = EditingRuntimeProbe("abc", selection: .init(anchor: 0, head: 2))
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    let owner = client()
    TextEditingClient.$current.withValue(owner) {
      #expect(editor.perform(.copyWithinApp) == .consumed)
      #expect(owner.clipboard.read() == "ab")
    }
    TextEditingClient.$current.withValue(client()) {
      #expect(editor.perform(.pasteWithinApp) == .unavailable)
    }
    owner.clipboard.retire()
    #expect(owner.clipboard.read() == nil)
    #expect(owner.clipboard.write("expired") == false)
  }

  @Test("typing through an outstanding suggestion cancels its answer without swallowing the key")
  func continueEditing() async throws {
    let started = AsyncEvent()
    let finish = AsyncEvent()
    let provider = TextEditingServices(operations: [.completion]) { _ in
      started.fire()
      await finish.wait()
      return .suggestions(["pending"])
    }
    let probe = EditingRuntimeProbe("pen")
    let harness = try probe.harness(services: provider)
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    #expect(editor.perform(.complete) == .pending)
    let task = try #require(editor.session.languageTask)
    await started.wait()
    _ = try harness.pressKey(.init(.character("s")))
    finish.fire()
    await task.value
    #expect(probe.text == "pens")
    #expect(probe.writes == 1)
    #expect(!editor.panelActive)
  }

  @Test("a dismissed spelling request cannot resurrect stale suggestions")
  func staleProvider() async throws {
    let started = AsyncEvent()
    let finish = AsyncEvent()
    let provider = TextEditingServices(locale: "fr", operations: [.correction]) { request in
      #expect(request.locale == "fr")
      #expect(request.range == 4..<8)
      #expect(request.text == "test")
      started.fire()
      await finish.wait()
      return .suggestions(["replacement"])
    }
    let probe = EditingRuntimeProbe("one test")
    let harness = try probe.harness(services: provider)
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    #expect(editor.perform(.correctSpelling) == .pending)
    let task = try #require(editor.session.languageTask)
    await started.wait()
    _ = try harness.pressKey(.init(.escape))
    probe.text = "changed"
    _ = try harness.renderAfterExternalMutation()
    finish.fire()
    await task.value
    #expect(!editor.panelActive)
    #expect(probe.text == "changed")
    #expect(probe.writes == 0)
  }

  @Test("long definitions can be read from a single row without moving the selection")
  func definition() async throws {
    let words = TextEditingDictionary(
      words: ["word"], definitions: ["word": "one two three four five six seven\nfinal"])
    let probe = EditingRuntimeProbe("word", selection: .init(anchor: 4, head: 0))
    let harness = try probe.harness(
      size: .init(width: 16, height: 1), services: .init(dictionary: words),
      options: .init(isEditable: false))
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    #expect(editor.perform(.lookup) == .pending)
    await editor.session.languageTask?.value
    let first = try #require(editor.panelPresentation.choice)
    #expect(first.hasPrefix("one"))
    #expect(editor.handle(.init(.arrowDown)))
    #expect(editor.panelPresentation.choice != first)
    #expect(editor.handle(.init(.character("p"), modifiers: .ctrl)))
    #expect(editor.panelPresentation.choice == first)
    for _ in 0..<10 { _ = editor.handle(.init(.character("n"), modifiers: .ctrl)) }
    #expect(editor.panelPresentation.choice == "final")
    #expect(editor.handle(.init(.escape)))
    #expect(editor.panelActive == false)
    #expect(probe.selection == .init(anchor: 4, head: 0))
    #expect(probe.writes == 0)
  }

  @Test("completion uses the prefix and replaces the whole word under a collapsed caret")
  func middleCompletion() async throws {
    let caret = TextEditorSelection(anchor: 2, head: 2)
    let probe = EditingRuntimeProbe("paper parcel", selection: caret)
    let provider = TextEditingServices(operations: [.completion]) { request in
      #expect(request.text == "pa")
      #expect(request.range == 0..<2)
      return .suggestions(["paper", "parent"])
    }
    let harness = try probe.harness(services: provider)
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    #expect(editor.perform(.complete) == .pending)
    await editor.session.languageTask?.value
    #expect(editor.handle(.init(.tab)))
    #expect(probe.text == "parcel parcel")
    #expect(probe.selection?.head == 6)
    #expect(editor.perform(.undo) == .changed)
    #expect(probe.text == "paper parcel")
    #expect(probe.selection == caret)
  }

  @Test("dictionary marks, corrections and document completion share the selection reducer")
  func assistance() async throws {
    let words = TextEditingDictionary(words: ["paper", "pen", "the"], replacements: ["teh": "the"])
    let probe = EditingRuntimeProbe("paper teh pa")
    let harness = try probe.harness(services: .init(dictionary: words))
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    #expect(editor.perform(.checkSpelling) == .pending)
    await editor.session.languageTask?.value
    #expect(editor.session.spellingRanges == [6..<9, 10..<12])
    #expect(editor.perform(.nextMisspelling) == .changed)
    #expect(probe.selection?.range == 6..<9)
    #expect(editor.perform(.correctSpelling) == .pending)
    await editor.session.languageTask?.value
    #expect(editor.handle(.init(.return)) == true)
    #expect(probe.text == "paper the pa")
    _ = editor.perform(.move(.documentEnd))
    #expect(editor.perform(.complete) == .pending)
    await editor.session.languageTask?.value
    #expect(editor.handle(.init(.tab)) == true)
    #expect(probe.text == "paper the paper")
    #expect(editor.perform(.undo) == .changed)
    #expect(probe.text == "paper the pa")
  }
}
