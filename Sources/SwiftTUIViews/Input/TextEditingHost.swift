import SwiftTUICore

extension TextInputController {
  private var accessibleActions: [(name: String, command: TextEditingCommand)] {
    let labels = shortcutLabels
    var seen: Set<String> = []
    var result: [(String, TextEditingCommand)] = []
    for command in [TextEditingCommand.editMenu] + availableActions {
      guard command != .editMenu || canPerform(command) else { continue }
      let name = services.name(for: command)
      var label = labels[command]?.first.map { "\(name) (\($0))" } ?? name
      if !seen.insert(label).inserted {
        // Ambiguous translations must not route two operations to one action.
        label += " [\(command.id)]"
        guard seen.insert(label).inserted else { continue }
      }
      result.append((label, command))
    }
    return result
  }

  func accessibilityMetadata(_ input: SemanticMetadata) -> SemanticMetadata {
    var metadata = input
    metadata.participatesInPointerHitTesting = enabled
    metadata.captureOnPress = enabled
    var actions: [AccessibilityActionKind] = [.focus]
    if isEditable { actions += [.setValue, .editText] }
    if !isSecure { actions.append(.selectText) }
    if !options.isEditable { metadata.accessibilityProperties = .init(readOnly: true) }
    var names: [String] = []
    if enabled && !isSecure && focused {
      names = accessibleActions.map(\.name)
      if !names.isEmpty { actions.append(.custom) }
      metadata.accessibilityHint = panelPresentation.announcement
    }
    metadata.accessibilityControl = .init(
      actions: actions, value: isSecure ? nil : .text(displayValue.text), customActions: names)
    return metadata
  }

  func accessibility(_ action: AccessibilityAction) -> AccessibilityActionOutcome {
    guard enabled, !session.isPublishing,
      session.panel == nil || session.panel?.client?.id == TextEditingClient.current?.id
    else { return .unsupported }
    // Reject requests for private selection or named actions before even
    // reading the binding. Direct registry dispatch bypasses host validation.
    if isSecure && action.kind != .editText && action.kind != .setValue { return .unsupported }
    let changed = synchronize()
    if case .custom(let name) = action {
      guard !changed, !isSecure, focused,
        let command = accessibleActions.first(where: { $0.name == name })?.command
      else { return .unsupported }
      return perform(command) == .unavailable ? .unsupported : .changed
    }
    if let marked = session.marked, marked.owner != TextEditingClient.current?.id {
      return .unsupported
    }
    guard isEditable || action.kind == .selectText else { return .unsupported }
    let next: TextInputSource
    let endpoints: TextSelection
    switch action {
    case .editText(let edit), .selectText(let edit):
      if action.kind == .selectText {
        guard value.text.hasSameEditingBytes(as: edit.text) else { return .invalidValue }
        next = value.source
      } else {
        next = TextInputSource(edit.text)
      }
      guard let anchor = next.offset(utf16: edit.anchor),
        let head = next.offset(utf16: edit.head)
      else { return .invalidValue }
      var selection = TextSelection(anchor: TextOffset(anchor), head: TextOffset(head))
      if !isSecure { selection.readerAffinities = edit.readerAffinities }
      endpoints = selection
    case .setValue(.text(let text)):
      guard !text.hasSameEditingBytes(as: value.text) else { return .unchanged }
      next = TextInputSource(text)
      endpoints = .caret(at: TextOffset(next.count))
    default: return .unsupported
    }
    guard traits.isMultiline || !next.text.contains(where: \.isNewline) else {
      return .invalidValue
    }
    session.clearComposition()
    session.closePanel()
    if next.text.hasSameEditingBytes(as: value.text) {
      guard endpoints != value.selection else { return .unchanged }
      place(endpoints)
    } else {
      applyMutation(reducer.reconcile(value, with: .init(source: next, selection: endpoints)))
    }
    return .changed
  }

  var draftVersion: TextEditorDraftVersion {
    .init(
      document: token, revision: session.displayRevision,
      affinities: isSecure ? .init() : displayValue.selection.readerAffinities)
  }

  func acceptsDraft(_ version: TextEditorDraftVersion) -> Bool {
    guard enabled, !session.isPublishing, session.marked == nil,
      session.documentToken === token, draftVersion == version
    else { return false }
    return dispatch {
      // A binding may change after the reader queues Save or the browser
      // sends a key, before the next frame updates the endpoint.
      if synchronize() { invalidate() }
      return token === session.documentToken && draftVersion == version
    }
  }

  func performReadOnlyAction(_ name: String) -> Bool {
    guard !isEditable, enabled else { return false }
    return dispatch { accessibility(.custom(name)) == .changed }
  }

  func retire(clientID: ObjectIdentifier) {
    if session.shortcutClient == clientID {
      session.shortcutClient = nil
      session.transport = .unknown
      session.convention = .terminal
      invalidate()
    }
    if session.clipboard?.request.clientID == clientID { session.cancelClipboard() }
    if session.pointer.press?.client?.id == clientID { session.pointer.cancel() }
    if session.marked?.owner == clientID {
      session.clearComposition()
      reveal()
      invalidate()
    }
    if session.panel?.client?.id == clientID {
      session.closePanel()
      invalidate()
    }
  }

  /// A preedit remains private to its owner until commit. Incoming ranges
  /// address the displayed value, including the previous preedit. Only the
  /// final result enters the text binding and undo history.
  func apply(_ edit: HostTextEdit) -> Bool {
    dispatch {
      if isSecure && (edit.phase == .marked || edit.phase == .selection) { return false }
      guard enabled, !session.isPublishing, !synchronize(), edit.revision == revision,
        edit.replacement.utf8.count <= 8 * 1024 * 1024,
        isEditable || edit.phase == .selection || panelActive
      else { return false }
      let owner = TextEditingClient.current?.id
      if let point = edit.dropLocation {
        guard edit.phase == .paste, isEditable, !isSecure, !panelActive,
          session.marked == nil, viewport?.clippedViewportRect.contains(point) == true,
          let target = position(at: .cellFallback(point))?.offset.rawValue
        else { return false }
        let content = normalizedPaste(edit.replacement)
        guard !content.isEmpty else { return false }
        applyMutation(reducer.replace(value, range: target..<target, with: content, traits: traits))
        return true
      }
      if let marked = session.marked {
        guard marked.owner == owner, marked.revision == revision,
          edit.phase == .marked || edit.phase == .commit || edit.phase == .cancel
        else { return false }
      }
      if edit.phase == .cancel {
        session.clearComposition()
        invalidate()
        return true
      }
      if let panel = panelInput {
        // The host sends panel text against an empty buffer. The prompt or
        // live selection owns placement, even when the caret is mid-document.
        guard panel != .review, session.panel?.client?.id == owner,
          session.panel?.revision == revision,
          edit.phase == .insert || edit.phase == .paste || edit.phase == .commit,
          edit.range == 0..<0, !edit.replacement.isEmpty,
          edit.anchor == edit.head, edit.head == edit.replacement.utf16.count
        else { return false }
        let text = edit.phase == .paste ? normalizedPaste(edit.replacement) : edit.replacement
        guard !text.isEmpty else { return false }
        if panel == .assistance {
          guard isEditable, traits.isMultiline || !text.contains(where: \.isNewline) else {
            return false
          }
          return perform(.insertText(text), typing: edit.phase == .insert) != .unavailable
        }
        appendToPanel(text)
        return true
      }
      if edit.phase == .insert || (isSecure && (edit.phase == .commit || edit.phase == .paste)) {
        guard session.marked == nil else { return false }
        if isSecure {
          guard edit.range == 0..<0 else { return false }
        } else {
          let selection = value.selection.range.offsets
          let lower = value.source.utf16Offset(at: selection.lowerBound)
          let upper = value.source.utf16Offset(at: selection.upperBound)
          guard edit.range == lower..<upper, edit.anchor == edit.head,
            edit.head == lower + edit.replacement.utf16.count,
            traits.isMultiline || !edit.replacement.contains(where: \.isNewline)
          else { return false }
        }
        if edit.phase == .paste { return paste(edit.replacement) }
        return perform(.insertText(edit.replacement), typing: edit.phase == .insert) != .unavailable
      }
      if edit.phase == .selection {
        guard !isSecure, session.marked == nil, edit.replacement.isEmpty,
          let anchor = value.source.offset(utf16: edit.anchor),
          let head = value.source.offset(utf16: edit.head)
        else { return false }
        place(.init(anchor: TextOffset(anchor), head: TextOffset(head)))
        return true
      }

      let displayed = displayValue
      let marking = edit.phase == .marked
      let replacement = edit.phase == .paste ? normalizedPaste(edit.replacement) : edit.replacement
      guard edit.phase != .paste || !replacement.isEmpty,
        traits.isMultiline || !replacement.contains(where: \.isNewline),
        let lower = displayed.source.offset(
          utf16: edit.range.lowerBound, rounding: marking ? .down : .strict),
        let upper = displayed.source.offset(
          utf16: edit.range.upperBound, rounding: marking ? .up : .strict)
      else { return false }
      var mutation = reducer.replace(
        displayed, range: lower..<upper, with: replacement, traits: traits)
      let result = mutation.value.source
      let forward = edit.anchor <= edit.head
      let anchorRounding: TextInputSource.Rounding =
        forward && edit.anchor != edit.head ? .down : .up
      guard
        let anchor = result.offset(
          utf16: edit.anchor, rounding: marking ? anchorRounding : .strict),
        let head = result.offset(
          utf16: edit.head, rounding: marking ? (forward ? .up : .down) : .strict)
      else { return false }
      mutation.value.selection = .init(anchor: TextOffset(anchor), head: TextOffset(head))
      if marking {
        session.document.finishGroup()
        session.cancelClipboard()
        session.cancelLanguageRequest()
        session.marked = .init(
          value: mutation.value, owner: owner, revision: revision)
        session.displayRevision &+= 1
        reveal()
        invalidate()
      } else if session.marked != nil {
        commitComposition(mutation.value)
      } else {
        applyMutation(mutation)
      }
      return true
    }
  }

  private func commitComposition(_ result: TextInputValue) {
    session.clearComposition()
    applyMutation(reducer.reconcile(value, with: result))
  }

  func finalizeCompositionAfterFocusLoss() {
    guard let marked = session.marked else { return }
    let generation = session.focusGeneration
    // Focus may change during layout. Publish after the frame and recheck
    // the owner so a newer host commit cannot be applied a second time.
    Task { @MainActor [weak session] in
      guard let session, let controller = session.controller,
        generation == session.focusGeneration, !controller.focused,
        session.marked?.revision == marked.revision, controller.revision == marked.revision,
        session.marked?.owner == marked.owner, controller.isEditable
      else { return }
      controller.dispatch {
        guard !controller.synchronize() else { return }
        controller.commitComposition(marked.value)
      }
    }
  }
}
