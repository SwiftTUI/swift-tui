import SwiftTUICore

/// The outcome of invoking a focused editor operation.
public enum TextEditingResult: Equatable, Sendable {
  /// The target has disappeared or cannot perform the operation.
  case unavailable
  /// A pass-through binding declined the chord.
  case ignored
  /// The editor accepted a command that did not change the document or selection.
  case consumed
  /// The operation changed the document or its directed selection.
  case changed
  /// A client or service must respond before the operation can finish.
  case pending
}

extension TextInputController {
  var panelInput: TextEditingPanelInput? {
    guard let panel = session.panel else { return nil }
    if panel.kind == .review { return .review }
    return panel.isAssistance ? .assistance : .prompt
  }

  var typingTransformation: StateValueIdentity? {
    guard isEditable, !isSecure, !panelActive, session.marked == nil else { return nil }
    return session.typingTransformation
  }

  // A semantic-only field has a document and an input route, but no cells
  // on which to paint an interactive panel. The keyboard route also remains
  // available to a painted editor while its toolbar has focus.
  private var canPresentPanel: Bool {
    !isSecure && (focused || keys?.permitsEditorAction?(identity) != false)
  }

  private func requiresPanel(_ command: TextEditingCommand) -> Bool {
    switch command.operation {
    case .editMenu, .pasteLiterally, .find, .replace, .replaceAll, .checkSpelling,
      .complete, .correctSpelling, .substitute, .lookup:
      return true
    case .findNext, .findPrevious: return session.find.query.isEmpty
    case .nextMisspelling: return session.spellingRanges.isEmpty
    default: return false
    }
  }

  func capturedKeys(convention: TextEditingConvention) -> [KeyPress] {
    var bindings = map.bindings(for: convention)
    if !traits.isMultiline {
      if bindings[KeyPress(.return)] == .insertNewline { bindings[KeyPress(.return)] = .submit }
      bindings = bindings.filter { $0.value != .insertNewline }
    }
    if traits.isMultiline && options.tab != .traverse {
      for modifiers: EventModifiers in [[], .shift] {
        let tab = KeyPress(.tab, modifiers: modifiers, metadata: .init(convention: convention))
        if let command = map.resolve(tab, traits: traits, options: options), command != .passThrough
        {
          bindings[tab] = command
        }
      }
    }
    if !canPresentPanel {
      bindings = bindings.filter { !requiresPanel($0.value) }
    }
    if panelInput == .prompt {
      // A prompt consumes the browser's paste event. Capturing its native
      // shortcut here would suppress that event before the text arrives.
      for key in [
        KeyPress(.character("v"), modifiers: .ctrl),
        KeyPress(.character("v"), modifiers: .command),
        KeyPress(.insert, modifiers: .shift),
      ] where bindings[key] == .paste {
        bindings.removeValue(forKey: key)
      }
    }
    if panelActive {
      for key: Key in [
        .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .home, .end, .pageUp,
        .pageDown, .tab, .backspace, .delete, .return, .escape, .space,
      ] {
        bindings[KeyPress(key)] = .consume
      }
      bindings[KeyPress(.tab, modifiers: .shift)] = .consume
      for letter: Character in ["g", "p", "n", "w", "c", "r", "a", "u", "b", "f"] {
        bindings[KeyPress(.character(letter), modifiers: .ctrl)] = .consume
      }
    }
    if panelActive || session.document.isSelecting {
      bindings[KeyPress(.escape)] = .consume
    }
    return Array(bindings.keys)
  }

  func handle(_ press: KeyPress) -> Bool {
    guard enabled, !session.isPublishing else { return false }
    let panelWasOpen = session.panel != nil
    let changed = synchronize()
    if changed && panelWasOpen { return true }
    if press.metadata.transport == .browser && (changed || session.documentToken !== token) {
      // An authored handler can replace the binding and decline the key.
      invalidate()
      return true
    }
    session.noteClient(key: press.metadata)
    if session.marked != nil { return true }
    session.pointer.cancel()
    if handlePanel(press) { return true }
    if press == KeyPress(.escape), session.document.isSelecting {
      place(.caret(at: value.selection.headPosition))
      status("Selection canceled")
      return true
    }
    if let command = map.resolve(press, traits: traits, options: options) {
      if command == .passThrough || (requiresPanel(command) && !canPresentPanel) { return false }
      if command == .copy, value.selection.isCollapsed,
        KeyPressMatch.key(.character("c"), modifiers: .ctrl).matches(press)
      {
        return false
      }
      if command == .submit && submit == nil {
        guard map.hasOverride(for: press) else { return false }
        session.document.finishGroup()
        #if DEBUG
          RuntimeIssueMailbox.record(
            RuntimeIssue(
              severity: .warning, code: .Input.missingSubmitAction, origin: .app,
              message: "The text editing map binds Submit without an enclosing onSubmit action."))
        #endif
        return true
      }
      if case .move(let direction, let extending) = command.operation,
        !extending && !session.document.isSelecting && press.modifiers.isEmpty,
        value.selection.isCollapsed && traits.isMultiline,
        press.key == .arrowUp || press.key == .arrowDown, let boundary, let map = layout()
      {
        let row = map.rowIndex(for: value.selection.headPosition)
        if direction == .up && row == 0 && boundary(.upAtFirstRow) == .handled { return true }
        if direction == .down && row == map.lines.count - 1
          && boundary(.downAtLastRow) == .handled
        {
          return true
        }
      }
      if !traits.isMultiline, case .move(let movement, _) = command.operation,
        movement == .up || movement == .down || movement == .pageUp || movement == .pageDown
      {
        return false
      }
      let result = perform(command)
      if result == .unavailable { session.document.finishGroup() }
      // A single-line field can yield an unmodified horizontal arrow to
      // directional focus once it runs out of text. Explicit edge commands,
      // selection extension and multiline navigation stay in the editor.
      if !traits.isMultiline, !session.document.isSelecting, press.modifiers.isEmpty,
        !map.hasOverride(for: press), result == .consumed,
        (press.key == .arrowLeft && command == .move(.left))
          || (press.key == .arrowRight && command == .move(.right))
      {
        return false
      }
      return true
    }
    guard let string = press.committedCharacters else { return false }
    guard isEditable else { return true }
    _ = perform(.insertText(string), typing: true)
    return true
  }

  func canPerform(_ command: TextEditingCommand) -> Bool {
    guard enabled, !session.isPublishing, session.marked == nil,
      !requiresPanel(command) || canPresentPanel,
      TextEditingClient.current?.clipboard.isCurrent != false,
      session.document.canPerform(command, traits: traits, options: options)
    else { return false }
    switch command.operation {
    case .submit: return submit != nil
    case .pasteWithinApp: return appClipboard?.read() != nil
    case .copyWithinApp, .cutWithinApp: return appClipboard != nil
    case .focusPrevious, .focusNext: return keys?.traverseFocus != nil
    default: return true
    }
  }

  @discardableResult
  func perform(_ command: TextEditingCommand, typing: Bool = false) -> TextEditingResult {
    guard command != .passThrough else { return .ignored }
    guard canPerform(command) else { return .unavailable }
    session.noteClient()
    if let panel = session.panel {
      guard panel.client?.id == TextEditingClient.current?.id else { return .unavailable }
      session.closePanel()
      invalidate()
    }
    switch command.operation {
    case .consume:
      session.document.finishGroup()
      return .consumed
    case .submit:
      session.document.finishGroup()
      submit?()
      return .consumed
    case .focusNext, .focusPrevious:
      session.document.endInteraction()
      keys?.traverseFocus?(command == .focusNext ? 1 : -1)
      return .consumed
    case .scroll(let direction):
      session.document.finishGroup()
      scrollByCommand(direction)
      return .consumed
    case .copy, .cut, .paste, .copyWithinApp, .cutWithinApp, .pasteWithinApp:
      session.document.finishGroup()
      return clipboardAction(command)
    case .editMenu, .pasteLiterally, .find, .replace, .replaceAll, .findNext, .findPrevious:
      // Choosing successive kills via the menu has the same effect as
      // pressing their shortcuts. The chosen command ends the sequence.
      session.document.finishGroup(preservingKill: command == .editMenu)
      return openPanel(command)
    case .complete, .checkSpelling, .nextMisspelling, .correctSpelling, .learnWord,
      .ignoreWord, .substitute, .lookup:
      session.document.finishGroup()
      return requestLanguageService(command)
    default: break
    }
    let geometry: TextInputLayoutMap?
    switch command.operation {
    case .move, .select(.row), .insertTab, .delete(.rowStart), .delete(.rowEnd),
      .delete(.up), .delete(.down), .delete(.pageUp), .delete(.pageDown):
      geometry = layout()
    default: geometry = nil
    }
    let original = value
    guard
      let mutation = session.document.perform(
        command, traits: traits, options: options, layout: geometry,
        tokenizer: tokenizer, typing: typing, now: now())
    else { return .unavailable }
    if typing, case .insert(let string) = command.operation, !isSecure,
      let correction = smartEdit(after: string)
    {
      // Keep two undo groups but publish only the final binding value.
      session.document.apply(correction, traits: traits, options: options, now: now())
      if TextEditingClient.current?.isBrowser == true {
        session.typingTransformation = StateValueIdentity()
      }
      publish(
        .init(value: value, shouldWriteBinding: true, shouldRequestFrame: true), from: original)
    } else {
      if mutation.overwroteText, !isSecure, TextEditingClient.current?.isBrowser == true {
        session.typingTransformation = StateValueIdentity()
      }
      publish(mutation, from: original)
    }
    switch command.operation {
    case .startSelection, .finishSelection, .toggleSelection:
      status(session.document.isSelecting ? "Selection started" : "Selection finished")
    case .toggleOverwrite:
      status(session.document.overwrite ? "Overwrite" : "Insert")
    case .undo, .redo: status(services.name(for: command))
    case .move(.pageUp, _): scrollByCommand(.pageUp)
    case .move(.pageDown, _): scrollByCommand(.pageDown)
    default: break
    }
    return mutation.shouldWriteBinding || value.selection != original.selection
      ? .changed : .consumed
  }

  func performHostCommand(_ command: HostEditingCommand) -> Bool {
    dispatch {
      guard !synchronize(), !session.isPublishing else { return false }
      let action: TextEditingCommand =
        switch command {
        case .undo: .undo
        case .redo: .redo
        case .menu: .editMenu
        case .copy: .copy
        case .cut: .cut
        case .paste: .paste
        case .selectAll: .selectAll
        case .submit: .submit
        case .insertNewline: .insertNewline
        }
      return perform(action) != .unavailable
    }
  }

  func rejectPaste() {
    guard enabled else { return }
    status("Paste exceeds the size limit")
  }

  func paste(_ content: String) -> Bool {
    guard enabled, !session.isPublishing else { return true }
    let panelWasOpen = session.panel != nil
    if synchronize() && panelWasOpen { return true }
    guard content.utf8.count <= 8 * 1024 * 1024 else {
      rejectPaste()
      return true
    }
    let normalized = normalizedPaste(content)
    if let panel = session.panel, panel.isAssistance {
      guard panel.client?.id == TextEditingClient.current?.id else { return true }
      session.closePanel()
      invalidate()
    } else if session.panel != nil {
      appendToPanel(normalized)
      return true
    }
    if isEditable && session.marked == nil && !normalized.isEmpty {
      _ = perform(.insertText(normalized))
    }
    return true
  }

  func normalizedPaste(_ content: String) -> String {
    var text = ""
    for character in content {
      if character.isNewline && !traits.isMultiline { continue }
      text.append(character == "\r" || character == "\r\n" ? "\n" : character)
    }
    return text
  }
}

extension KeyPress {
  /// C0 and DEL represent actions. A modified chord is text only when its
  /// producer explicitly supplied committed text, e.g. an AltGr composition.
  var committedCharacters: String? {
    if let text = committedText { return text.isEmpty ? nil : text }
    guard modifiers.subtracting(.shift).isEmpty else { return nil }
    switch key {
    case .space: return " "
    case .character(let primary):
      let character: Character
      if modifiers == .shift, case .character(let shifted) = shiftedKey {
        character = shifted
      } else {
        character = primary
      }
      guard !character.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
      else { return nil }
      return String(character)
    default: return nil
    }
  }
}
