import Testing

@testable import SwiftTUICore
@_spi(Host) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite
struct TextInputRuntimeIntegrationTests {
  @Test(
    "shifted text inserts through the runtime for every text control",
    arguments: [
      "PasteTextField", "PasteSecureField", "PasteTextEditor",
    ])
  func shiftedTextInsertsThroughRuntime(control: String) throws {
    let box = PasteTextBox()
    let runtime = makeTextInputRunLoop {
      if control == "PasteTextField" {
        PasteTextFieldFixture(box: box)
      } else if control == "PasteSecureField" {
        PasteSecureFieldFixture(box: box)
      } else {
        PasteTextEditorFixture(box: box)
      }
    }
    defer { runtime.runLoop.lifecycleCoordinator.shutdown() }
    try renderInitial(runtime.runLoop)
    _ = runtime.runLoop.focusTracker.setFocus(to: testIdentity(control))
    try renderPending(runtime.runLoop)

    for character in ";.-" {
      #expect(runtime.runLoop.handleKeyPress(KeyPress(.character(character))) == nil)
    }
    for character in ":_?AZ!@" {
      #expect(
        runtime.runLoop.handleKeyPress(KeyPress(.character(character), modifiers: .shift)) == nil)
    }
    #expect(runtime.runLoop.handleKeyPress(KeyPress(.space, modifiers: .shift)) == nil)
    #expect(box.value == ";.-:_?AZ!@ ")

    // Shift still extends a selection; the following shifted character replaces it.
    #expect(runtime.runLoop.handleKeyPress(KeyPress(.arrowLeft, modifiers: .shift)) == nil)
    #expect(runtime.runLoop.handleKeyPress(KeyPress(.character("?"), modifiers: .shift)) == nil)
    #expect(box.value == ";.-:_?AZ!@?")
    #expect(runtime.runLoop.handleKeyPress(KeyPress(.character("a"), modifiers: .alt)) == nil)
    #expect(runtime.runLoop.handleKeyPress(KeyPress(.character("Z"), modifiers: .shift)) == nil)
    #expect(box.value == "Z")
  }

  @Test("T244: fallback caret stays on its glyph through real key input")
  func fallbackCaretHasNoTrailingMarker() throws {
    let box = PasteTextBox()
    box.value = "abc"
    let harness = try AnimatorRuntimeHarness {
      PasteTextFieldFixture(box: box).frame(width: 10, height: 1)
    }
    defer { harness.shutdown() }
    _ = harness.runLoop.focusTracker.setFocus(to: testIdentity("PasteTextField"))
    try harness.render()
    #expect(!harness.runLoop.usesTerminalCursorForTextInput)
    #expect(harness.frame.contains("abc"))
    #expect(harness.runLoop.handle(.input(.key(.arrowLeft))) == nil)
    try harness.render()
    #expect(harness.frame.contains("abc"))
    #expect(!harness.frame.contains("_"))
    let surface = try #require(harness.surfaces.last)
    let caretGlyphs = surface.cells.flatMap { $0 }.filter {
      $0.style?.emphasis.contains(.reverse) == true && !$0.isContinuation
    }.map(\.character)
    #expect(caretGlyphs == ["c"])
    #expect(harness.runLoop.handle(.input(.key(.character("X")))) == nil)
    #expect(box.value == "abXc")
  }

  @Test("T244: moving the runtime caret removes the unrelated trailing marker")
  func movedCaretHasNoTrailingMarker() throws {
    let box = PasteTextBox()
    box.value = "abc"
    let runtime = makeTextInputRunLoop { PasteTextFieldFixture(box: box) }
    defer { runtime.runLoop.lifecycleCoordinator.shutdown() }
    try renderInitial(runtime.runLoop)
    _ = runtime.runLoop.focusTracker.setFocus(to: testIdentity("PasteTextField"))
    try renderPending(runtime.runLoop)
    #expect(surfaceText(runtime.host).contains("abc"))
    let endCursor = try #require(runtime.host.movedCursorPoints.last)
    #expect(runtime.runLoop.handleKeyPress(KeyPress(.arrowLeft)) == nil)
    try renderPending(runtime.runLoop)
    #expect(surfaceText(runtime.host).contains("abc"))
    #expect(!surfaceText(runtime.host).contains("_"))
    #expect(runtime.host.movedCursorPoints.last == CellPoint(x: endCursor.x - 1, y: endCursor.y))
    #expect(runtime.runLoop.handleKeyPress(KeyPress(.character("X"))) == nil)
    #expect(box.value == "abXc")
  }

  @Test("TextField key press dispatch edits around a moved caret")
  func textFieldKeyPressDispatchEditsAroundMovedCaret() {
    final class TextBox {
      var value = "ac"
    }

    let box = TextBox()
    let identity = testIdentity("RuntimeTextField")
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = identity

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    _ = renderer.render(
      TextField(
        "Name",
        text: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      )
      .id(identity)
      .textFieldStyle(.plain),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.arrowLeft)))
    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.character("b"))))
    #expect(box.value == "abc")
    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.arrowRight)))
    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.character("d"))))
    #expect(box.value == "abcd")
  }

  @Test("SecureField key press dispatch edits text while rendering a masked value")
  func secureFieldKeyPressDispatchEditsWhileMasked() {
    final class SecretBox {
      var value = "ac"
    }

    let box = SecretBox()
    let identity = testIdentity("RuntimeSecureField")
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = identity

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    _ = renderer.render(
      SecureField(
        "Password",
        text: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      )
      .id(identity)
      .textFieldStyle(.plain),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.arrowLeft)))
    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.character("b"))))
    #expect(box.value == "abc")

    let artifacts = DefaultRenderer().render(
      SecureField(
        "Password",
        text: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      )
      .id(identity)
      .textFieldStyle(.plain),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        applyEnvironmentValues: true
      )
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(surface.contains("•"))
    #expect(!surface.contains("abc"))
    #expect(!surface.contains("Password"))
  }

  @Test("TextField paste dispatch writes the focused binding once")
  func textFieldPasteDispatchWritesFocusedBindingOnce() throws {
    let box = PasteTextBox()
    let runLoop = makeTextInputRunLoop {
      PasteTextFieldFixture(box: box)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: testIdentity("PasteTextField"))

    runLoop.runLoop.handlePaste(PasteEvent(content: "pasted"))

    #expect(box.value == "pasted")
    #expect(box.setCount == 1)
  }

  @Test("TextField Tab moves focus instead of inserting a tab character")
  func textFieldTabMovesFocusInsteadOfInsertingTab() throws {
    let first = PasteTextBox()
    let second = PasteTextBox()
    first.value = "first"
    second.value = "second"
    let runLoop = makeTextInputRunLoop {
      TabTraversalTextFieldFixture(first: first, second: second)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: testIdentity("TabTraversalTextField", "First"))
    try renderPending(runLoop.runLoop)

    #expect(runLoop.runLoop.handleKeyPress(KeyPress(.tab)) == nil)
    try renderPending(runLoop.runLoop)

    #expect(first.value == "first")
    #expect(second.value == "second")
    #expect(!first.value.contains("\t"))
    #expect(!second.value.contains("\t"))
    #expect(
      runLoop.runLoop.focusTracker.currentFocusIdentity
        == testIdentity("TabTraversalTextField", "Second")
    )

    #expect(runLoop.runLoop.handleKeyPress(KeyPress(.tab, modifiers: .shift)) == nil)
    try renderPending(runLoop.runLoop)
    #expect(
      runLoop.runLoop.focusTracker.currentFocusIdentity
        == testIdentity("TabTraversalTextField", "First")
    )
    #expect(!first.value.contains("\t"))
    #expect(!second.value.contains("\t"))
  }

  @Test("SecureField paste dispatch writes once and keeps the pasted value masked")
  func secureFieldPasteDispatchWritesOnceAndKeepsValueMasked() throws {
    let box = PasteTextBox()
    let runLoop = makeTextInputRunLoop {
      PasteSecureFieldFixture(box: box)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: testIdentity("PasteSecureField"))

    runLoop.runLoop.handlePaste(PasteEvent(content: "secret"))
    try renderPending(runLoop.runLoop)

    #expect(box.value == "secret")
    #expect(box.setCount == 1)
    #expect(surfaceText(runLoop.host).contains("•"))
    #expect(!surfaceText(runLoop.host).contains("secret"))
    #expect(!surfaceText(runLoop.host).contains("Password"))
  }

  @Test("TextEditor paste dispatch writes once and preserves newlines")
  func textEditorPasteDispatchWritesOnceAndPreservesNewlines() throws {
    let box = PasteTextBox()
    let runLoop = makeTextInputRunLoop {
      PasteTextEditorFixture(box: box)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: testIdentity("PasteTextEditor"))

    runLoop.runLoop.handlePaste(PasteEvent(content: "line 1\nline 2"))

    #expect(box.value == "line 1\nline 2")
    #expect(box.setCount == 1)
  }

  @Test("TextEditor terminal cursor is default and follows moved caret")
  func textEditorTerminalCursorFollowsMovedCaretByDefault() throws {
    let box = PasteTextBox()
    box.value = "abc"
    let identity = testIdentity("DefaultCursorTextEditor")
    let runLoop = makeTextInputRunLoop {
      TextEditor(text: box.binding())
        .id(identity)
        .frame(width: 12, height: 4)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: identity)
    try renderPending(runLoop.runLoop)

    let firstCursorPoint = try #require(runLoop.host.movedCursorPoints.last)
    #expect(firstCursorPoint.x > 0)
    #expect(!surfaceText(runLoop.host).contains("abc_"))

    #expect(runLoop.runLoop.handleKeyPress(KeyPress(.arrowLeft)) == nil)
    try renderPending(runLoop.runLoop)

    let movedCursorPoint = try #require(runLoop.host.movedCursorPoints.last)
    #expect(movedCursorPoint.x == firstCursorPoint.x - 1)
    #expect(movedCursorPoint.y == firstCursorPoint.y)
    #expect(!surfaceText(runLoop.host).contains("abc_"))
  }

  @Test(
    "TextEditor cursor follows visible wrapped text on its first frame and resize",
    arguments: ["alpha beta 界é Z", "alpha\n\nbeta Z", "abcdefghijklmnopZ"])
  func wrappedEditorCaretUsesCurrentPlacement(text: String) throws {
    let box = PasteTextBox()
    box.value = text
    let identity = testIdentity("WrappedCursorTextEditor")
    var width = 10
    let runtime = makeTextInputRunLoop {
      TextEditor(text: box.binding()).id(identity).frame(width: width, height: 7)
    }
    for currentWidth in [10, 16, 9] {
      width = currentWidth
      runtime.runLoop.scheduler.requestInvalidation(of: [runtime.runLoop.rootIdentity])
      try renderPending(runtime.runLoop)
      let surface = try #require(runtime.host.latestSurface)
      let row = try #require(surface.lines.firstIndex { $0.contains("Z") })
      let column = try #require(surface.lines[row].firstIndex(of: "Z"))
      let prefix = String(surface.lines[row][..<column])
      // A full row has no spare cell. The logical stop is still after
      // the last grapheme, with its terminal cursor on the final cell.
      let viewport = try #require(
        runtime.runLoop.routingSemanticSnapshot.textInputViewports[identity])
      let end = prefix.reduce(0) { $0 + cellWidth(of: $1) } + 1
      let expected = CellPoint(x: min(end, viewport.viewportRect.maxX - 1), y: row)
      let node = try #require(
        runtime.runLoop.routingSemanticSnapshot.accessibilityNodes.first {
          $0.identity == identity
        })
      #expect(node.cursorAnchor == expected)
      #expect(runtime.host.movedCursorPoints.last == expected)
    }
  }

  @Test("TextEditor classic runtime Ctrl+A selects all before replacement")
  func textEditorClassicCtrlASelectsAllBeforeReplacement() throws {
    let box = PasteTextBox()
    box.value = "hello"
    let identity = testIdentity("SelectAllTextEditor")
    let runLoop = makeTextInputRunLoop {
      TextEditor(text: box.binding())
        .textEditingKeymap(.classic)
        .id(identity)
        .frame(width: 20, height: 5)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: identity)

    #expect(runLoop.runLoop.handleKeyPress(KeyPress(.character("a"), modifiers: .ctrl)) == nil)
    #expect(runLoop.runLoop.handleKeyPress(KeyPress(.character("Z"))) == nil)
    #expect(box.value == "Z")
  }

  @Test("TextEditor runtime Ctrl+C copies the selection without exiting")
  func textEditorRuntimeCtrlCCopiesSelectionWithoutExiting() throws {
    let box = PasteTextBox()
    box.value = "hello"
    let identity = testIdentity("CopyTextEditor")
    let runLoop = makeTextInputRunLoop {
      TextEditor(text: box.binding())
        .id(identity)
        .frame(width: 20, height: 5)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: identity)

    #expect(runLoop.runLoop.handleKeyPress(KeyPress(.character("a"), modifiers: .alt)) == nil)
    let reason = runLoop.runLoop.handleKeyPress(KeyPress(.character("c"), modifiers: .ctrl))

    #expect(reason == nil)
    #expect(runLoop.host.clipboardWrites == ["hello"])
    #expect(box.value == "hello")
  }

  @Test("TextEditor runtime Ctrl+X cuts the selection after copying")
  func textEditorRuntimeCtrlXCutsSelectionAfterCopying() throws {
    let box = PasteTextBox()
    box.value = "hello"
    let identity = testIdentity("CutTextEditor")
    let runLoop = makeTextInputRunLoop {
      TextEditor(text: box.binding())
        .id(identity)
        .frame(width: 20, height: 5)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: identity)

    #expect(runLoop.runLoop.handleKeyPress(KeyPress(.character("a"), modifiers: .alt)) == nil)
    let reason = runLoop.runLoop.handleKeyPress(KeyPress(.character("x"), modifiers: .ctrl))

    #expect(reason == nil)
    #expect(runLoop.host.clipboardWrites == ["hello"])
    #expect(box.value == "")
  }

  @Test("TextEditor runtime Ctrl+V pastes host clipboard text")
  func textEditorRuntimeCtrlVPastesHostClipboardText() throws {
    let box = PasteTextBox()
    box.value = "hello "
    let identity = testIdentity("PasteShortcutTextEditor")
    let runLoop = makeTextInputRunLoop {
      TextEditor(text: box.binding())
        .id(identity)
        .frame(width: 20, height: 5)
    }
    runLoop.host.clipboardReadText = "world"

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: identity)

    let reason = runLoop.runLoop.handleKeyPress(KeyPress(.character("v"), modifiers: .ctrl))

    #expect(reason == nil)
    #expect(box.value == "hello world")
    #expect(runLoop.host.clipboardReadCount == 1)
  }

  @Test("SecureField runtime Ctrl+C and Ctrl+X do not expose secure text")
  func secureFieldRuntimeClipboardShortcutsDoNotExposeSecureText() throws {
    let box = PasteTextBox()
    box.value = "secret"
    let identity = testIdentity("ClipboardSecureField")
    let runLoop = makeTextInputRunLoop {
      SecureField("Password", text: box.binding())
        .id(identity)
        .textFieldStyle(.plain)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: identity)

    #expect(runLoop.runLoop.handleKeyPress(KeyPress(.character("a"), modifiers: .alt)) == nil)
    _ = runLoop.runLoop.handleKeyPress(KeyPress(.character("c"), modifiers: .ctrl))
    _ = runLoop.runLoop.handleKeyPress(KeyPress(.character("x"), modifiers: .ctrl))

    #expect(runLoop.host.clipboardWrites.isEmpty)
    #expect(box.value == "secret")
  }

  @Test("TextEditor runtime Ctrl+C with no selection uses default exit binding")
  func textEditorRuntimeCtrlCWithoutSelectionUsesDefaultExitBinding() throws {
    let box = PasteTextBox()
    box.value = "hello"
    let identity = testIdentity("ExitBindingTextEditor")
    let exitKey = KeyPress(.character("c"), modifiers: .ctrl)
    let runLoop = makeTextInputRunLoop {
      TextEditor(text: box.binding())
        .id(identity)
        .frame(width: 20, height: 5)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: identity)

    let reason = runLoop.runLoop.handleKeyPress(exitKey)

    #expect(reason == .userExit(exitKey))
    #expect(box.value == "hello")
  }

  @Test("Control-C on the base layout copies a selection, then exits when it has collapsed")
  func baseLayoutCopyAndExit() throws {
    let box = PasteTextBox()
    box.value = "hello"
    let identity = testIdentity("BaseLayoutTextEditor")
    let runtime = makeTextInputRunLoop {
      TextEditor(text: box.binding()).id(identity).frame(width: 20, height: 5)
    }
    defer { runtime.runLoop.lifecycleCoordinator.shutdown() }
    try renderInitial(runtime.runLoop)
    _ = runtime.runLoop.focusTracker.setFocus(to: identity)
    let chord = KeyPress(
      .character("с"), modifiers: .ctrl, metadata: .init(baseKey: .character("c")))
    #expect(runtime.runLoop.handleKeyPress(.init(.character("a"), modifiers: .alt)) == nil)
    #expect(runtime.runLoop.handleKeyPress(chord) == nil)
    #expect(runtime.host.clipboardWrites == ["hello"])
    #expect(runtime.runLoop.handleKeyPress(.init(.arrowRight)) == nil)
    #expect(runtime.runLoop.handleKeyPress(chord) == .userExit(chord))
    #expect(runtime.host.clipboardWrites == ["hello"])
    #expect(box.value == "hello")
  }

  @Test(
    "A fast completion from a toolbar may resolve before the next frame",
    arguments: [false, true])
  func completionAfterToolbarFocus(renderFirst: Bool) async throws {
    let box = PasteTextBox()
    box.value = "tes"
    let editorID = testIdentity("Language")
    let buttonID = testIdentity("Complete")
    let (loop, _) = makeTextInputRunLoop {
      TextEditorReader { actions in
        VStack {
          TextEditor(text: box.binding()).id(editorID).frame(width: 20, height: 4)
            .textEditingServices(.init(dictionary: .init(words: ["test"])))
          Button("Complete") { actions.perform(.complete) }.id(buttonID)
        }
      }
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    _ = loop.focusTracker.setFocus(to: editorID)
    try renderPending(loop)
    _ = loop.focusTracker.setFocus(to: buttonID)
    try renderPending(loop)
    let editor = try #require(
      loop.liveKeyHandlerRegistry.textEditor(identity: editorID) as? TextInputController)
    _ = loop.handleKeyPress(.init(.return))
    if renderFirst { try renderPending(loop) }
    await editor.session.languageTask?.value
    try renderPending(loop)
    #expect(loop.focusTracker.currentFocusIdentity == editorID)
    #expect(editor.session.languageTask == nil)
    #expect(editor.session.panel?.kind == .suggestions(range: 0..<3, choices: ["test"]))
    _ = loop.handleKeyPress(.init(.return))
    #expect(box.value == "test")
  }

  @Test("TextEditor runtime scrolls to keep the caret visible")
  func textEditorRuntimeScrollsToKeepCaretVisible() throws {
    let box = PasteTextBox()
    box.value = "Line 1\nLine 2\nLine 3\nLine 4\nLine 5\nLine 6"
    let identity = testIdentity("CaretVisibleTextEditor")
    let runLoop = makeTextInputRunLoop {
      TextEditor(text: box.binding())
        .id(identity)
        .frame(width: 18, height: 5)
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: identity)
    try renderPending(runLoop.runLoop)

    let surface = surfaceText(runLoop.host)
    #expect(!surface.contains("Line 1"))
    #expect(surface.contains("Line 6"))
  }

  @Test("Paste falls back to scalar key presses for non-text focused handlers")
  func pasteFallsBackToScalarKeyPressesForNonTextHandlers() throws {
    final class Recorder {
      var keys: [Key] = []
    }

    let recorder = Recorder()
    let identity = testIdentity("PasteKeyFallback")
    let runLoop = makeTextInputRunLoop {
      Text("Target")
        .id(identity)
        .focusable(true)
        .onKeyPress(.any) { keyPress in
          recorder.keys.append(keyPress.key)
          return .handled
        }
    }

    try renderInitial(runLoop.runLoop)
    _ = runLoop.runLoop.focusTracker.setFocus(to: identity)

    runLoop.runLoop.handlePaste(PasteEvent(content: "a b"))

    #expect(recorder.keys == [.character("a"), .space, .character("b")])
  }
}

@MainActor
private final class PasteTextBox {
  var value = ""
  var setCount = 0

  func binding() -> Binding<String> {
    Binding(
      get: { self.value },
      set: { value in
        self.value = value
        self.setCount += 1
      }
    )
  }
}

@MainActor
private struct PasteTextFieldFixture: View {
  let box: PasteTextBox

  var body: some View {
    TextField("Name", text: box.binding())
      .id(testIdentity("PasteTextField"))
      .textFieldStyle(.plain)
  }
}

@MainActor
private struct TabTraversalTextFieldFixture: View {
  let first: PasteTextBox
  let second: PasteTextBox

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      TextField("First", text: first.binding())
        .id(testIdentity("TabTraversalTextField", "First"))
        .textFieldStyle(.plain)
      TextField("Second", text: second.binding())
        .id(testIdentity("TabTraversalTextField", "Second"))
        .textFieldStyle(.plain)
    }
  }
}

@MainActor
private struct PasteSecureFieldFixture: View {
  let box: PasteTextBox

  var body: some View {
    SecureField("Password", text: box.binding())
      .id(testIdentity("PasteSecureField"))
      .textFieldStyle(.plain)
  }
}

@MainActor
private struct PasteTextEditorFixture: View {
  let box: PasteTextBox

  var body: some View {
    TextEditor(text: box.binding())
      .id(testIdentity("PasteTextEditor"))
      .frame(width: 20, height: 5)
  }
}

@MainActor
private func makeTextInputRunLoop<V: View>(
  host suppliedHost: TextInputRuntimeTerminalHost? = nil,
  browser: EditingFrameHost? = nil,
  @ViewBuilder content: @escaping () -> V
) -> (runLoop: RunLoop<Int, V>, host: TextInputRuntimeTerminalHost) {
  let terminalSize = CellSize(width: 40, height: 8)
  let host = suppliedHost ?? TextInputRuntimeTerminalHost(surfaceSizeProvider: { terminalSize })
  let presentationHost: any HostMetricsProvider
  if let browser {
    let shared = SharedSceneHost(terminal: host, terminalIsAttached: true)
    shared.attachBrowser(browser, isConnected: { true })
    presentationHost = shared
  } else {
    presentationHost = host
  }
  let rootIdentity = testIdentity("TextInputRuntimeRoot")
  var environmentValues = EnvironmentValues()
  environmentValues.terminalAppearance = host.appearance
  environmentValues.terminalSize = terminalSize
  let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
  let runLoop = RunLoop(
    rootIdentity: rootIdentity,
    host: presentationHost,
    terminalInputReader: TextInputRuntimeInputReader(),
    signalReader: TextInputRuntimeSignalReader(),
    scheduler: FrameScheduler(),
    sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [rootIdentity]),
    focusTracker: focusTracker,
    environmentValues: environmentValues,
    proposal: .init(width: terminalSize.width, height: terminalSize.height),
    viewBuilder: { _, _ in content() }
  )
  focusTracker.invalidator = runLoop.scheduler
  return (runLoop, host)
}

@MainActor
private func renderInitial<State, V: View>(_ runLoop: RunLoop<State, V>) throws {
  runLoop.scheduler.requestInvalidation(of: [runLoop.rootIdentity])
  var acquiredFrames = 0
  try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
  runLoop.renderer.enableSelectiveEvaluation()
}

@MainActor
private func renderPending<State, V: View>(_ runLoop: RunLoop<State, V>) throws {
  var acquiredFrames = 0
  try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
}

@MainActor
private func surfaceText(_ host: TextInputRuntimeTerminalHost) -> String {
  host.latestSurface?.lines.joined(separator: "\n") ?? ""
}

private class TextInputRuntimeTerminalHost: TerminalHost,
  ClipboardWritingHost, ClipboardReadingHost,
  TerminalCursorFocusHost
{
  var surfaceSize: CellSize { surfaceSizeProvider() }
  let capabilityProfile: TerminalCapabilityProfile
  let appearance: TerminalAppearance
  var graphicsCapabilities: TerminalGraphicsCapabilities { .init() }
  var theme: Theme? { nil }
  private(set) var latestSurface: RasterSurface?
  private(set) var clipboardWrites: [String] = []
  var clipboardReadText: String?
  private(set) var clipboardReadCount = 0
  private(set) var movedCursorPoints: [CellPoint] = []
  private(set) var writes: [String] = []
  private let surfaceSizeProvider: () -> CellSize

  init(
    surfaceSizeProvider: @escaping () -> CellSize,
    capabilityProfile: TerminalCapabilityProfile = .previewUnicode,
    appearance: TerminalAppearance = .fallback
  ) {
    self.surfaceSizeProvider = surfaceSizeProvider
    self.capabilityProfile = capabilityProfile
    self.appearance = appearance
  }

  func enterSession() throws {}
  func exitSession() throws {}
  func writeInvalidatingBaseline(_ output: String) throws { writes.append(output) }
  func clearScreen() throws {}
  func moveCursor(to point: CellPoint) throws { movedCursorPoints.append(point) }

  @discardableResult
  @MainActor
  func writeClipboard(_ text: String) throws -> Bool {
    clipboardWrites.append(text)
    return true
  }

  @MainActor
  func readClipboard() throws -> String? {
    clipboardReadCount += 1
    return clipboardReadText
  }

  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    latestSurface = surface
    return HostOutputMetrics(
      bytesWritten: 0,
      linesTouched: surface.lines.count,
      cellsChanged: 0
    )
  }
}

extension TextInputRuntimeTerminalHost: DamageAwareHost {
  func present(_ surface: RasterSurface, damage _: HostDamage?) throws
    -> HostOutputMetrics
  {
    try present(surface)
  }
}

private final class TextInputRuntimeInputReader: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}

private final class TextInputRuntimeSignalReader: SignalReading {
  func events() -> AsyncStream<String> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}

private final class EditingFrameHost: TextInputRuntimeTerminalHost, SemanticFrameHost,
  BrowserEditingHost
{
  var lease = InputConnectionLease()
  var negotiated = true
  var convention: TextEditingConvention = .apple
  var browserEditingConnection: BrowserEditingConnection? {
    negotiated ? .init(lease: lease, convention: convention) : nil
  }

  private(set) var editing: BrowserEditingSnapshot?

  @discardableResult
  func present(_ frame: SemanticFrame) throws -> HostOutputMetrics {
    editing = frame.semantics.browserEditing
    return try present(frame.raster)
  }
}

private func browserEvent(
  _ name: String, sequence: UInt64, at snapshot: BrowserEditingSnapshot,
  lease: InputConnectionLease,
  _ payload: String, convention: TextEditingConvention = .apple
) throws -> RuntimeEvent {
  let target = HostWireFrameEncoder.jsonString(snapshot.target)
  let fields =
    "\"target\":\(target),\"generation\":\"\(snapshot.generation)\",\"sequence\":\"\(sequence)\""
  let record = try #require(
    BrowserEditingInput(
      recordName: name, json: "{\(fields),\(payload)}", convention: convention))
  return .editing(record, lease: lease)
}

private func browserPanelText(
  _ phase: String, _ text: String, sequence: UInt64, at snapshot: BrowserEditingSnapshot,
  lease: InputConnectionLease
) throws -> RuntimeEvent {
  let replacement = HostWireFrameEncoder.jsonString(text)
  let caret = text.utf16.count
  return try browserEvent(
    "textEdit2", sequence: sequence, at: snapshot, lease: lease,
    #""revision":"\#(snapshot.revision)","phase":"\#(phase)","start":0,"end":0,"#
      + #""replacement":\#(replacement),"anchor":\#(caret),"head":\#(caret)"#)
}

@MainActor
@Suite
struct BrowserEditingRuntimeTests {
  @Test(
    "A writing panel preserves the difference between typing, a native paste and an IME commit",
    arguments: ["insert", "paste", "commit"], [true, false])
  func writingPanelText(phase: String, editable: Bool) async throws {
    let box = PasteTextBox()
    box.value = "swift"
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let id = testIdentity("Word")
    let dictionary = TextEditingDictionary(words: ["swift"], definitions: ["swift": "Fast"])
    let (loop, _) = makeTextInputRunLoop(host: host) {
      TextEditor(text: box.binding()).id(id).frame(width: 20, height: 4)
        .textEditingServices(.init(dictionary: dictionary))
        .textEditorOptions(.init(overwrite: true, isEditable: editable, smartQuotes: true))
        .textEditingKeymap(.apple.binding(.functionKey(2), to: .lookup))
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    let editor = try #require(
      loop.liveKeyHandlerRegistry.textEditor(identity: id) as? TextInputController)
    let initial = try #require(host.editing)
    loop.handle(
      try browserEvent(
        "textEdit2", sequence: 1, at: initial, lease: host.lease,
        #""revision":"\#(initial.revision)","phase":"selection","start":0,"end":0,"#
          + #""replacement":"","anchor":1,"head":1"#))
    try renderPending(loop)
    let positioned = try #require(host.editing)
    loop.handle(
      try browserEvent(
        "key2", sequence: 2, at: positioned, lease: host.lease,
        #""key":"f2","modifiers":0,"phase":"press""#))
    await editor.session.languageTask?.value
    try renderPending(loop)
    let panel = try #require(host.editing)
    try #require(panel.panelActive)
    #expect(editor.panelPresentation.choice == "Fast")
    #expect(panel.capture.contains(KeyPress(.character("v"), modifiers: .command)))
    let payload = phase == "insert" ? "\"" : (phase == "paste" ? "😀\r\n\"" : "漢\"")
    loop.handle(try browserPanelText(phase, payload, sequence: 3, at: panel, lease: host.lease))
    try renderPending(loop)
    let edited = try #require(host.editing)
    #expect(edited.accepted == editable)
    #expect(edited.panelActive == !editable)
    #expect(box.setCount == (editable ? 1 : 0))
    guard editable else {
      #expect(box.value == "swift")
      return
    }
    let expected = ["insert": "s”ift", "paste": "s😀\n\"wift", "commit": "s漢\"wift"]
    #expect(box.value == expected[phase])
    loop.handle(
      try browserEvent(
        "textEdit2", sequence: 4, at: edited, lease: host.lease,
        #""revision":"\#(edited.revision)","command":"undo""#))
    #expect(box.value == (phase == "insert" ? "s\"ift" : "swift"))
  }

  @Test("Invalid panel offsets and empty single-line pastes leave the looked-up word selected")
  func invalidPanelText() async throws {
    let box = PasteTextBox()
    box.value = "swift"
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let dictionary = TextEditingDictionary(words: ["swift"], definitions: ["swift": "Fast"])
    let (loop, _) = makeTextInputRunLoop(host: host) {
      PasteTextFieldFixture(box: box)
        .textEditingServices(.init(dictionary: dictionary))
        .textEditingKeymap(.apple.binding(.functionKey(2), to: .lookup))
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    let initial = try #require(host.editing)
    let editor = try #require(
      loop.liveKeyHandlerRegistry.textEditor(identity: testIdentity("PasteTextField"))
        as? TextInputController)
    loop.handle(
      try browserEvent(
        "textEdit2", sequence: 1, at: initial, lease: host.lease,
        #""revision":"\#(initial.revision)","command":"selectAll""#))
    try renderPending(loop)
    let selected = try #require(host.editing)
    loop.handle(
      try browserEvent(
        "key2", sequence: 2, at: selected, lease: host.lease,
        #""key":"f2","modifiers":0,"phase":"press""#))
    await editor.session.languageTask?.value
    try renderPending(loop)
    let panel = try #require(host.editing)
    try #require(panel.panelActive)
    for event in try [
      browserPanelText("paste", "\r\n", sequence: 3, at: panel, lease: host.lease),
      browserPanelText("commit", "", sequence: 4, at: panel, lease: host.lease),
      browserEvent(
        "textEdit2", sequence: 5, at: panel, lease: host.lease,
        #""revision":"\#(panel.revision)","phase":"commit","start":0,"end":0,"#
          + #""replacement":"😀","anchor":1,"head":1"#),
      browserEvent(
        "textEdit2", sequence: 6, at: panel, lease: host.lease,
        #""revision":"\#(panel.revision)","phase":"paste","start":0,"end":5,"#
          + #""replacement":"x","anchor":1,"head":1"#),
    ] {
      loop.handle(event)
      try renderPending(loop)
      #expect(host.editing?.accepted == false)
      #expect(editor.panelActive)
      #expect(editor.value.selection.range.offsets == 0..<5)
      #expect(box.setCount == 0)
    }
  }

  @Test(
    "Native paste and IME commit still edit a read-only editor's menu and Find query",
    arguments: [TextEditingConvention.apple, .desktop])
  func panelPrompts(convention: TextEditingConvention) throws {
    let box = PasteTextBox()
    box.value = "a漢😀z"
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    host.convention = convention
    let paste = KeyPress(.character("v"), modifiers: convention == .apple ? .command : .ctrl)
    let custom = KeyPress(.character("v"), modifiers: convention == .apple ? .ctrl : .command)
    let shiftInsert = KeyPress(.insert, modifiers: .shift)
    let map = TextEditingKeymap.automatic
      .binding(custom.key, modifiers: custom.modifiers, to: .consume)
      .binding(.functionKey(2), to: .paste)
    let id = testIdentity("Review")
    let (loop, _) = makeTextInputRunLoop(host: host) {
      TextEditor(text: box.binding()).id(id).textEditorOptions(.init(isEditable: false))
        .textEditingKeymap(map)
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    let initial = try #require(host.editing)
    #expect(initial.capture.contains(paste))
    #expect(initial.capture.contains(shiftInsert) == (convention == .desktop))
    loop.handle(
      try browserEvent(
        "textEdit2", sequence: 1, at: initial, lease: host.lease,
        #""revision":"\#(initial.revision)","command":"menu""#))
    try renderPending(loop)
    let enter = #""key":"return","modifiers":0,"phase":"press""#
    let steps: [(UInt64, String, String)] = [(2, "paste", "Find"), (4, "commit", "漢😀")]
    for (sequence, phase, text) in steps {
      let panel = try #require(host.editing)
      try #require(panel.panelActive)
      #expect(!panel.capture.contains(paste))
      #expect(!panel.capture.contains(shiftInsert))
      #expect(panel.capture.contains(custom))
      #expect(panel.capture.contains(KeyPress(.functionKey(2))))
      loop.handle(
        try browserPanelText(phase, text, sequence: sequence, at: panel, lease: host.lease))
      try renderPending(loop)
      let filled = try #require(host.editing)
      #expect(filled.accepted)
      loop.handle(
        try browserEvent(
          "key2", sequence: sequence + 1, at: filled, lease: host.lease, enter,
          convention: convention))
      try renderPending(loop)
    }
    let editor = try #require(
      loop.liveKeyHandlerRegistry.textEditor(identity: id) as? TextInputController)
    #expect(!editor.panelActive)
    #expect(host.editing?.capture.contains(paste) == true)
    #expect(editor.value.selection.range.offsets == 1..<3)
    #expect(box.setCount == 0)
  }

  @Test("The literal paste review rejects text until the user confirms the original input")
  func pasteReview() throws {
    let box = PasteTextBox()
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) {
      PasteTextEditorFixture(box: box)
        .textEditingKeymap(.apple.binding(.functionKey(2), to: .pasteLiterally))
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    let initial = try #require(host.editing)
    loop.handle(
      try browserEvent(
        "key2", sequence: 1, at: initial, lease: host.lease,
        #""key":"f2","modifiers":0,"phase":"press""#))
    try renderPending(loop)
    let prompt = try #require(host.editing)
    try #require(prompt.panelActive)
    loop.handle(try browserPanelText("paste", "abc", sequence: 2, at: prompt, lease: host.lease))
    try renderPending(loop)
    loop.handle(
      try browserEvent(
        "key2", sequence: 3, at: prompt, lease: host.lease,
        #""key":"character","character":"g","modifiers":4,"phase":"press""#))
    try renderPending(loop)
    let review = try #require(host.editing)
    #expect(review.generation != prompt.generation)
    try #require(review.panelActive)
    loop.handle(try browserPanelText("commit", "xyz", sequence: 4, at: review, lease: host.lease))
    try renderPending(loop)
    #expect(host.editing?.accepted == false)
    #expect(box.setCount == 0)
    loop.handle(
      try browserEvent(
        "key2", sequence: 5, at: review, lease: host.lease,
        #""key":"return","modifiers":0,"phase":"press""#))
    #expect(box.value == "abc")
    #expect(box.setCount == 1)
  }

  @Test(
    "An old filter edit cannot reach the document while a new presentation is pending",
    arguments: ["escape", "return"])
  func stalePanelText(key: String) throws {
    let box = PasteTextBox()
    box.value = "swift"
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) { PasteTextEditorFixture(box: box) }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    let initial = try #require(host.editing)
    loop.handle(
      try browserEvent(
        "textEdit2", sequence: 1, at: initial, lease: host.lease,
        #""revision":"\#(initial.revision)","command":"menu""#))
    try renderPending(loop)
    let panel = try #require(host.editing)
    try #require(panel.panelActive)
    loop.handle(
      try browserPanelText("insert", "Look Up", sequence: 2, at: panel, lease: host.lease))
    try renderPending(loop)
    loop.handle(
      try browserEvent(
        "key2", sequence: 3, at: panel, lease: host.lease,
        #""key":"\#(key)","modifiers":0,"phase":"press""#))
    loop.handle(try browserPanelText("paste", "late", sequence: 4, at: panel, lease: host.lease))
    try renderPending(loop)
    let current = try #require(host.editing)
    #expect(!current.accepted)
    #expect(current.generation != panel.generation)
    #expect(current.panelActive == (key == "return"))
    loop.handle(try browserPanelText("commit", "late", sequence: 5, at: panel, lease: host.lease))
    try renderPending(loop)
    #expect(host.editing?.accepted == false)
    #expect(box.value == "swift")
    #expect(box.setCount == 0)
  }

  @Test(
    "Assistive editing without a painted surface keeps direct commands but no panel",
    arguments: [true, false])
  func unpaintedCommands(editable: Bool) throws {
    let box = PasteTextBox()
    box.value = "abc"
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) {
      Text("Plot").accessibilityRepresentation {
        TextField("Lookup", text: box.binding())
          .textEditorOptions(.init(isEditable: editable))
          .textEditingKeymap(.desktop.binding(.functionKey(2), to: .replaceAll))
      }
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    let target = try #require(
      loop.presentedSemanticSnapshot.accessibilityNodes.first { $0.label == "Lookup" }?.actionTarget
    )
    loop.handle(
      .input(
        .accessibility(.init(target: target, action: .focus, requestID: 1)),
        origin: .browser, lease: host.lease))
    try renderPending(loop)
    let initial = try #require(host.editing)
    try #require(initial.target == target)
    #expect(initial.editable == editable)
    #expect(initial.capture.contains(KeyPress(.character("a"), modifiers: .ctrl)))
    #expect(initial.capture.contains(KeyPress(.arrowLeft)))
    #expect(!initial.capture.contains(KeyPress(.functionKey(10), modifiers: .shift)))
    #expect(!initial.capture.contains(KeyPress(.character("f"), modifiers: .ctrl)))
    #expect(!initial.capture.contains(KeyPress(.space, modifiers: .ctrl)))
    #expect(!initial.capture.contains(KeyPress(.functionKey(2))))
    #expect(!initial.capture.contains(KeyPress(.escape)))
    var sequence: UInt64 = 0
    func send(_ name: String, _ payload: String) throws -> BrowserEditingSnapshot {
      sequence += 1
      let current = try #require(host.editing)
      loop.handle(
        try browserEvent(name, sequence: sequence, at: current, lease: host.lease, payload))
      try renderPending(loop)
      let result = try #require(host.editing)
      #expect(result.acknowledged == sequence)
      #expect(result.target == target)
      #expect(!result.panelActive)
      return result
    }
    func command(_ name: String) throws -> BrowserEditingSnapshot {
      let current = try #require(host.editing)
      return try send("textEdit2", "\"revision\":\"\(current.revision)\",\"command\":\"\(name)\"")
    }
    #expect(try command("menu").accepted == false)
    for data in [
      #""key":"f10","modifiers":1"#,
      #""key":"character","character":"f","modifiers":4"#,
      #""key":"f2","modifiers":0"#,
      #""key":"escape","modifiers":0"#,
    ] {
      #expect(try send("key2", data + #","phase":"press""#).accepted == false)
    }
    #expect(try command("selectAll").accepted)
    let copy = try command("copy")
    let request = try #require(copy.clipboard)
    #expect(request.text == "abc")
    #expect(
      try send(
        "clipboardResult2",
        "\"requestID\":\"\(request.id)\",\"outcome\":\"confirmed\""
      ).accepted)
    #expect(box.value == "abc")
    let cut = try command("cut")
    #expect(cut.accepted == editable)
    if editable {
      let request = try #require(cut.clipboard)
      #expect(
        try send(
          "clipboardResult2",
          "\"requestID\":\"\(request.id)\",\"outcome\":\"confirmed\""
        ).accepted)
      #expect(box.value.isEmpty)
      #expect(try command("undo").accepted)
      #expect(box.value == "abc")
      #expect(try command("redo").accepted)
      #expect(box.value.isEmpty)
      let paste = try command("paste")
      let read = try #require(paste.clipboard)
      #expect(
        try send(
          "clipboardResult2",
          "\"requestID\":\"\(read.id)\",\"outcome\":\"text\",\"text\":\"ok\""
        ).accepted)
      #expect(box.value == "ok")
    } else {
      #expect(cut.clipboard == nil)
      #expect(box.value == "abc")
    }
  }

  @Test("A selectable-only painted editor retains Find and Edit")
  func paintedReviewCommands() throws {
    let box = PasteTextBox()
    box.value = "abc"
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) {
      TextField("Lookup", text: box.binding())
        .textEditorOptions(.init(isEditable: false))
        .textEditingKeymap(.desktop)
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    let initial = try #require(host.editing)
    #expect(!initial.editable)
    #expect(initial.capture.contains(KeyPress(.functionKey(10), modifiers: .shift)))
    #expect(initial.capture.contains(KeyPress(.character("f"), modifiers: .ctrl)))
    loop.handle(
      try browserEvent(
        "key2", sequence: 1, at: initial, lease: host.lease,
        #""key":"character","character":"f","modifiers":4,"phase":"press""#))
    try renderPending(loop)
    #expect(host.editing?.panelActive == true)
    #expect(host.editing?.capture.contains(KeyPress(.escape)) == true)
  }

  @Test("Browser editing can enter a virtual search field without adding a keyboard stop")
  func virtualField() throws {
    let first = PasteTextBox()
    let query = PasteTextBox()
    let submitted = PasteTextBox()
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) {
      VStack {
        TextField("First", text: first.binding())
        Text("Plot").accessibilityRepresentation {
          TextField("Find data", text: query.binding())
            .onSubmit { submitted.value = query.value }
        }
      }
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    let node = try #require(
      loop.presentedSemanticSnapshot.accessibilityNodes.first { $0.label == "Find data" })
    let target = try #require(node.actionTarget)
    let identity = try #require(node.actionIdentity)
    let original = try #require(host.editing)
    #expect(original.editor == .textField)
    #expect(original.target != target)
    loop.handle(
      .input(
        .accessibility(.init(target: target, action: .focus, requestID: 1)),
        origin: .browser, lease: host.lease))
    try renderPending(loop)
    let snapshot = try #require(host.editing)
    try #require(snapshot.target == target)
    #expect(snapshot.editor == .textField)
    #expect(snapshot.editable)
    #expect(snapshot.generation != original.generation)
    #expect(loop.focusTracker.currentFocusIdentity == nil)
    #expect(!loop.focusTracker.focusRegions.contains { $0.identity == identity })
    let content =
      "\"revision\":\"\(snapshot.revision)\","
      + #""phase":"insert","start":0,"end":0,"replacement":"a","anchor":1,"head":1"#
    loop.handle(
      try browserEvent("textEdit2", sequence: 1, at: snapshot, lease: host.lease, content))
    try renderPending(loop)
    #expect(query.value == "a")
    #expect(first.value.isEmpty)
    #expect(host.editing?.target == target)
    #expect(host.editing?.accepted == true)
    #expect(host.editing?.acknowledged == 1)
    #expect(host.editing?.revision != snapshot.revision)
    loop.handle(
      try browserEvent(
        "key2", sequence: 2, at: snapshot, lease: host.lease,
        #""key":"character","character":"x","phase":"press","modifiers":0"#))
    try renderPending(loop)
    #expect(query.value == "ax")
    #expect(first.value.isEmpty)
    #expect(host.editing?.target == target)
    loop.handle(
      try browserEvent(
        "key2", sequence: 3, at: snapshot, lease: host.lease,
        #""key":"return","phase":"press","modifiers":0"#))
    try renderPending(loop)
    #expect(submitted.value == "ax")
    loop.handle(
      try browserEvent("textEdit2", sequence: 4, at: snapshot, lease: host.lease, content))
    try renderPending(loop)
    #expect(host.editing?.accepted == false)
    #expect(query.value == "ax")
    loop.handle(
      try browserEvent(
        "key2", sequence: 5, at: snapshot, lease: host.lease,
        #""key":"tab","phase":"press","modifiers":0"#))
    try renderPending(loop)
    #expect(host.editing?.target == original.target)
    #expect(host.editing?.generation != snapshot.generation)
    loop.handle(
      try browserEvent(
        "key2", sequence: 6, at: snapshot, lease: host.lease,
        #""key":"character","character":"y","phase":"press","modifiers":0"#))
    try renderPending(loop)
    #expect(host.editing?.accepted == false)
    #expect(first.value.isEmpty)
    #expect(query.value == "ax")
  }

  @Test(
    "A removed assistive editor cannot transfer its grant to a painted field or a replacement",
    arguments: [false, true])
  func virtualEditorRetirement(secure: Bool) throws {
    let first = PasteTextBox()
    let query = PasteTextBox()
    let removed = PasteTextBox()
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) {
      VStack {
        TextField("First", text: first.binding())
        if removed.value.isEmpty {
          Text("Plot").accessibilityRepresentation {
            if secure {
              SecureField("Lookup", text: query.binding())
            } else {
              TextEditor(text: query.binding()).accessibilityLabel("Lookup")
            }
          }
        }
      }
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    let target = try #require(
      loop.presentedSemanticSnapshot.accessibilityNodes.first { $0.label == "Lookup" }?.actionTarget
    )
    let request = AccessibilityActionRequest(target: target, action: .focus, requestID: 1)
    loop.handle(.input(.accessibility(request), origin: .browser, lease: host.lease))
    try renderPending(loop)
    let snapshot = try #require(host.editing)
    try #require(snapshot.target == target)
    #expect(snapshot.editor == (secure ? .secureField : .textEditor))
    if secure {
      #expect(snapshot.placement == nil)
      loop.handle(
        try browserEvent(
          "textEdit2", sequence: 1, at: snapshot, lease: host.lease,
          "\"revision\":\"\(snapshot.revision)\",\"command\":\"copy\""))
      try renderPending(loop)
      #expect(host.editing?.accepted == false)
      #expect(host.editing?.clipboard == nil)
    }
    let legacyEdit = AccessibilityActionRequest(
      target: target, action: .editText(.init(text: "x", anchor: 1, head: 1)), requestID: 2)
    loop.handle(.input(.accessibility(legacyEdit), origin: .browser, lease: host.lease))
    try renderPending(loop)
    #expect(loop.latestAccessibilityActionResponse?.result == .unsupported)
    #expect(query.value.isEmpty)
    removed.value = "removed"
    loop.scheduler.requestInvalidation(of: [loop.rootIdentity])
    try renderPending(loop)
    #expect(host.editing?.editor == nil)
    #expect(host.editing?.target == "scene")
    #expect(host.editing?.generation != snapshot.generation)
    removed.value = ""
    loop.scheduler.requestInvalidation(of: [loop.rootIdentity])
    try renderPending(loop)
    #expect(loop.handleAccessibilityAction(request) == .staleTarget)
    let content =
      "\"revision\":\"\(snapshot.revision)\","
      + #""phase":"commit","start":0,"end":0,"replacement":"a","anchor":1,"head":1"#
    loop.handle(
      try browserEvent("textEdit2", sequence: 2, at: snapshot, lease: host.lease, content))
    try renderPending(loop)
    #expect(host.editing?.accepted == false)
    #expect(host.editing?.editor == nil)
    #expect(first.value.isEmpty)
    #expect(query.value.isEmpty)
  }

  @Test(
    "A browser is acknowledged only on a negotiated surface and stale editing never reaches another focus"
  )
  func focusLease() throws {
    let first = PasteTextBox()
    let second = PasteTextBox()
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    host.negotiated = false
    let (loop, _) = makeTextInputRunLoop(host: host) {
      TabTraversalTextFieldFixture(first: first, second: second)
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    #expect(host.editing == nil)
    host.negotiated = true
    _ = loop.focusTracker.setFocus(to: testIdentity("TabTraversalTextField", "First"))
    loop.scheduler.requestInput()
    try renderPending(loop)
    let snapshot = try #require(host.editing)
    #expect(snapshot.editor == .textField)
    #expect(snapshot.editable)
    #expect(snapshot.capture.contains(KeyPress(.character("a"), modifiers: .command)))
    let content =
      "\"revision\":\"\(snapshot.revision)\","
      + #""phase":"insert","start":0,"end":0,"replacement":"a","anchor":1,"head":1"#
    let edit = try browserEvent("textEdit2", sequence: 1, at: snapshot, lease: host.lease, content)
    loop.handle(edit)
    try renderPending(loop)
    #expect(first.value == "a")
    #expect(second.value.isEmpty)
    #expect(host.editing?.accepted == true)
    #expect(host.editing?.acknowledged == 1)
    #expect(host.editing?.generation == snapshot.generation)
    #expect(host.editing?.revision != snapshot.revision)
    loop.handle(edit)
    try renderPending(loop)
    #expect(first.setCount == 1)
    loop.handle(
      try browserEvent("textEdit2", sequence: 2, at: snapshot, lease: host.lease, content))
    try renderPending(loop)
    #expect(host.editing?.accepted == false)
    #expect(host.editing?.acknowledged == 2)

    _ = loop.focusTracker.setFocus(to: testIdentity("TabTraversalTextField", "Second"))
    try renderPending(loop)
    #expect(host.editing?.target != snapshot.target)
    #expect(host.editing?.generation != snapshot.generation)
    let staleKey = try browserEvent(
      "key2", sequence: 3, at: snapshot, lease: host.lease,
      #""key":"character","character":"x","phase":"press","modifiers":0"#)
    loop.handle(staleKey)
    try renderPending(loop)
    #expect(host.editing?.accepted == false)
    #expect(host.editing?.acknowledged == 3)
    #expect(first.value == "a")
    #expect(second.value.isEmpty)
    let secondFocus = try #require(host.editing)
    loop.handle(
      try browserEvent(
        "textEdit2", sequence: 4, at: secondFocus, lease: host.lease,
        "\"revision\":\"\(secondFocus.revision)\",\"command\":\"menu\""))
    try renderPending(loop)
    let current = try #require(host.editing)
    #expect(current.panelActive)
    let staleLease = try browserEvent(
      "key2", sequence: 5, at: current, lease: host.lease,
      #""key":"character","character":"x","phase":"press","modifiers":0"#)
    host.lease.retire()
    host.lease = .init()
    loop.handle(staleLease)
    loop.scheduler.requestInput()
    try renderPending(loop)
    #expect(host.editing?.acknowledged == 0)
    #expect(host.editing?.generation != current.generation)
    #expect(host.editing?.panelActive == false)
    #expect(second.value.isEmpty)
  }

  @Test(
    "Browser Escape closes Edit before dismissing a sheet or popping a destination",
    arguments: [true, false])
  func escapeAfterEditMenu(inSheet: Bool) throws {
    final class Presentation { var isPresented = true }
    let presentation = Presentation()
    let presented = Binding(
      get: { presentation.isPresented }, set: { presentation.isPresented = $0 })
    let box = PasteTextBox()
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) {
      if inSheet {
        Text("Root").sheet(isPresented: presented) { PasteTextEditorFixture(box: box) }
      } else {
        NavigationStack {
          Text("Root").navigationDestination(isPresented: presented) {
            PasteTextEditorFixture(box: box)
          }
        }
      }
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    _ = loop.focusTracker.setFocus(to: testIdentity("PasteTextEditor"))
    loop.scheduler.requestInput()
    try renderPending(loop)

    let editor = try #require(host.editing)
    #expect(editor.editor == .textEditor)
    #expect(editor.capture.contains(KeyPress(.escape)))
    #expect(!editor.capture.contains(KeyPress(.escape, modifiers: .shift)))
    loop.handle(
      try browserEvent(
        "textEdit2", sequence: 1, at: editor, lease: host.lease,
        "\"revision\":\"\(editor.revision)\",\"command\":\"menu\""))
    try renderPending(loop)
    let menu = try #require(host.editing)
    #expect(menu.panelActive)
    #expect(menu.capture.contains(KeyPress(.escape)))

    let escape = #""key":"escape","phase":"press","modifiers":0"#
    loop.handle(try browserEvent("key2", sequence: 2, at: menu, lease: host.lease, escape))
    try renderPending(loop)
    let resumed = try #require(host.editing)
    #expect(resumed.accepted)
    #expect(!resumed.panelActive)
    #expect(resumed.target == editor.target)
    #expect(presentation.isPresented)
    // The DOM forwards this second key only if the new frame still claims it.
    #expect(resumed.capture.contains(KeyPress(.escape)))
    loop.handle(try browserEvent("key2", sequence: 3, at: resumed, lease: host.lease, escape))
    try renderPending(loop)
    #expect(!presentation.isPresented)
  }

  @Test("Browser capture combines ancestor interception, application commands and control bindings")
  func capture() throws {
    let box = PasteTextBox()
    let fired = PasteTextBox()
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) {
      Panel(id: "browser-panel") {
        PasteTextEditorFixture(box: box)
      }
      .onKeyPress(.character("k"), modifiers: [.command, .ctrl]) { _ in
        fired.value += "k"
        return .handled
      }
      .keyCommand("Save", key: .character("s"), modifiers: .command) { fired.value += "s" }
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    _ = loop.focusTracker.setFocus(to: testIdentity("PasteTextEditor"))
    try renderPending(loop)
    let snapshot = try #require(host.editing)
    #expect(snapshot.editor == .textEditor)
    #expect(!snapshot.capture.contains(KeyPress(.escape)))
    #expect(snapshot.capture.contains(KeyPress(.arrowLeft, modifiers: .command)))
    #expect(snapshot.capture.contains(KeyPress(.character("k"), modifiers: [.ctrl, .command])))
    #expect(snapshot.capture.contains(KeyPress(.character("s"), modifiers: .command)))
    loop.handle(
      try browserEvent(
        "key2", sequence: 1, at: snapshot, lease: host.lease,
        #""key":"character","character":"K","phase":"press","modifiers":12"#))
    try renderPending(loop)
    loop.handle(
      try browserEvent(
        "key2", sequence: 2, at: snapshot, lease: host.lease,
        #""key":"character","character":"s","phase":"press","modifiers":8"#))
    try renderPending(loop)
    #expect(fired.value == "ks")
    #expect(box.value.isEmpty)
    loop.handle(
      try browserEvent(
        "key2", sequence: 3, at: snapshot, lease: host.lease,
        #""key":"character","character":"ы","alternate":"s","phase":"press","modifiers":8"#))
    try renderPending(loop)
    #expect(fired.value == "kss")
    loop.handle(
      try browserEvent(
        "key2", sequence: 4, at: snapshot, lease: host.lease,
        #""key":"character","character":"x","phase":"press","modifiers":63"#))
    try renderPending(loop)
    #expect(host.editing?.accepted == false)
    #expect(box.value.isEmpty)
  }

  @Test(
    "A browser secure proxy exposes no selection, editing geometry, clipboard export or history")
  func secureProxy() throws {
    let box = PasteTextBox()
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) { PasteSecureFieldFixture(box: box) }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    _ = loop.focusTracker.setFocus(to: testIdentity("PasteSecureField"))
    try renderPending(loop)
    let initial = try #require(host.editing)
    #expect(initial.editor == .secureField)
    #expect(initial.editable)
    loop.handle(
      try browserEvent(
        "textEdit2", sequence: 1, at: initial, lease: host.lease,
        "\"revision\":\"\(initial.revision)\","
          + #""phase":"commit","start":0,"end":0,"replacement":"private","anchor":7,"head":7"#))
    try renderPending(loop)
    #expect(box.value == "private")
    let snapshot = try #require(host.editing)
    #expect(snapshot.accepted)
    #expect(snapshot.placement == nil)
    let wire = try HostWireFrameEncoder.encodeBrowserEditing(snapshot)
    #expect(!wire.contains("private"))
    for (index, payload) in [
      #""command":"undo""#, #""command":"cut""#, #""command":"copy""#, #""command":"menu""#,
      #""phase":"selection","start":0,"end":0,"replacement":"","anchor":0,"head":7"#,
      #""phase":"paste","start":0,"end":0,"replacement":"x","anchor":0,"head":0,"dropX":0,"dropY":0"#,
    ].enumerated() {
      loop.handle(
        try browserEvent(
          "textEdit2", sequence: UInt64(index + 2), at: snapshot, lease: host.lease,
          "\"revision\":\"\(snapshot.revision)\",\(payload)"))
      try renderPending(loop)
      #expect(host.editing?.accepted == false)
      #expect(host.editing?.clipboard == nil)
      #expect(box.value == "private")
    }
  }

  @Test(
    "Only an intentional rewrite of the acknowledged insert can authorize more typing",
    arguments: ["overwrite", "same", "smart", "ordinary", "binding", "replaced"])
  func transformedTyping(_ mode: String) throws {
    let box = PasteTextBox()
    let smart = mode == "smart"
    box.value = smart ? "-" : "abc"
    let binding = Binding(
      get: { box.value },
      set: { box.value = mode == "binding" ? $0.uppercased() : $0 })
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let id = testIdentity("Typed")
    let (loop, _) = makeTextInputRunLoop(host: host) {
      TextEditor(text: binding).id(id)
        .textEditorOptions(.init(overwrite: mode != "ordinary", smartDashes: smart))
        .frame(width: 20, height: 4)
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    _ = loop.focusTracker.setFocus(to: id)
    try renderPending(loop)
    if !smart {
      let initial = try #require(host.editing)
      loop.handle(
        try browserEvent(
          "textEdit2", sequence: 1, at: initial, lease: host.lease,
          #""revision":"\#(initial.revision)","phase":"selection","start":0,"end":0,"replacement":"","anchor":0,"head":0"#
        ))
      try renderPending(loop)
      try #require(host.editing?.accepted == true)
    }
    let current = try #require(host.editing)
    #expect(!current.typingTransformed)
    let start = smart ? 1 : 0
    let letter = smart ? "-" : (mode == "same" ? "a" : "x")
    let insert =
      #""revision":"\#(current.revision)","phase":"insert","start":\#(start),"end":\#(start),"replacement":"\#(letter)","anchor":\#(start + 1),"head":\#(start + 1)"#
    loop.handle(try browserEvent("textEdit2", sequence: 2, at: current, lease: host.lease, insert))
    if mode == "replaced" { box.value = "xyz" }
    try renderPending(loop)
    let result = try #require(host.editing)
    #expect(result.accepted)
    #expect(result.acknowledged == 2)
    let expected = [
      "smart": "—", "same": "abc", "ordinary": "xabc", "binding": "XBC", "replaced": "xyz",
      "overwrite": "xbc",
    ]
    #expect(box.value == expected[mode])
    let authorized = mode == "overwrite" || mode == "smart" || mode == "same"
    #expect(result.typingTransformed == authorized)
    let wire = try HostWireFrameEncoder.encodeBrowserEditing(result)
    #expect(wire.contains(#""typingTransformed":true"#) == authorized)
    loop.handle(
      try browserEvent(
        "key2", sequence: 3, at: result, lease: host.lease,
        #""key":"arrowLeft","phase":"press","modifiers":0"#))
    try renderPending(loop)
    #expect(host.editing?.typingTransformed == false)
  }

  @Test("A queued browser key cannot edit a replacement that has not been presented")
  func keyDuringReplacement() throws {
    let box = PasteTextBox()
    box.value = "prior"
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: host) { PasteSecureFieldFixture(box: box) }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    _ = loop.focusTracker.setFocus(to: testIdentity("PasteSecureField"))
    try renderPending(loop)
    let initial = try #require(host.editing)
    let backspace = #""key":"backspace","phase":"press","modifiers":0"#
    box.value = "fresh"
    for sequence in 1...2 {
      loop.handle(
        try browserEvent(
          "key2", sequence: UInt64(sequence), at: initial, lease: host.lease, backspace))
      #expect(box.value == "fresh")
    }
    try renderPending(loop)
    let replacement = try #require(host.editing)
    #expect(!replacement.accepted)
    #expect(replacement.acknowledged == 2)
    #expect(replacement.generation != initial.generation)
    loop.handle(
      try browserEvent("key2", sequence: 3, at: replacement, lease: host.lease, backspace))
    try renderPending(loop)
    #expect(host.editing?.accepted == true)
    #expect(box.value == "fres")
  }

  @Test("A browser cut is conditional on its client's correlated clipboard result")
  func conditionalCut() throws {
    let box = PasteTextBox()
    box.value = "a😀b"
    let host = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let terminal = EditingFrameHost(surfaceSizeProvider: { CellSize(width: 40, height: 8) })
    let (loop, _) = makeTextInputRunLoop(host: terminal, browser: host) {
      PasteTextEditorFixture(box: box)
    }
    defer { loop.lifecycleCoordinator.shutdown() }
    try renderInitial(loop)
    _ = loop.focusTracker.setFocus(to: testIdentity("PasteTextEditor"))
    try renderPending(loop)
    let snapshot = try #require(host.editing)
    loop.handle(
      try browserEvent(
        "textEdit2", sequence: 1, at: snapshot, lease: host.lease,
        "\"revision\":\"\(snapshot.revision)\","
          + #""phase":"selection","start":0,"end":0,"replacement":"","anchor":3,"head":1"#))
    try renderPending(loop)
    #expect(host.editing?.accepted == true)
    let selection = try #require(host.editing)
    let cut = "\"revision\":\"\(selection.revision)\",\"command\":\"cut\""
    loop.handle(try browserEvent("textEdit2", sequence: 2, at: selection, lease: host.lease, cut))
    try renderPending(loop)
    let request = try #require(host.editing?.clipboard)
    #expect(request.operation == .cut)
    #expect(request.text == "😀")
    #expect(request.clientID == ObjectIdentifier(host.lease))
    #expect(box.value == "a😀b")
    #expect(host.clipboardWrites.isEmpty)
    #expect(terminal.latestSurface != nil)
    #expect(terminal.editing == nil)
    #expect(terminal.clipboardWrites.isEmpty)
    let success = "\"requestID\":\"\(request.id)\",\"outcome\":\"confirmed\""
    loop.handle(
      try browserEvent(
        "clipboardResult2", sequence: 3, at: selection, lease: .init(), success))
    try renderPending(loop)
    #expect(box.value == "a😀b")
    #expect(host.editing?.clipboard?.id == request.id)
    loop.handle(
      try browserEvent(
        "clipboardResult2", sequence: 3, at: selection, lease: host.lease,
        "\"requestID\":\"\(request.id)\",\"outcome\":\"denied\""))
    try renderPending(loop)
    #expect(box.value == "a😀b")
    #expect(host.editing?.clipboard == nil)
    loop.handle(try browserEvent("textEdit2", sequence: 4, at: selection, lease: host.lease, cut))
    try renderPending(loop)
    let next = try #require(host.editing?.clipboard)
    #expect(next.id != request.id)
    loop.handle(
      try browserEvent(
        "clipboardResult2", sequence: 5, at: selection, lease: host.lease, success))
    try renderPending(loop)
    #expect(box.value == "a😀b")
    #expect(host.editing?.accepted == false)
    loop.handle(
      try browserEvent(
        "clipboardResult2", sequence: 6, at: selection, lease: host.lease,
        "\"requestID\":\"\(next.id)\",\"outcome\":\"confirmed\""))
    try renderPending(loop)
    #expect(host.editing?.accepted == true)
    #expect(box.value == "ab")
    #expect(host.editing?.clipboard == nil)
  }
}
