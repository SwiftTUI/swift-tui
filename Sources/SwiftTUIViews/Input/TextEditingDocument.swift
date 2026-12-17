import SwiftTUICore

/// Editing state independent of focus, bindings, presentation, and device I/O.
/// The terminal reader runs this same state machine on a private draft.
package struct TextEditingDocument: Sendable {
  package private(set) var value: TextInputValue
  package private(set) var history = TextEditingHistory()
  package private(set) var revision: UInt64 = 0
  package private(set) var isSelecting = false
  package private(set) var overwrite: Bool
  package private(set) var yankBuffer = ""
  package private(set) var historyWasBroken = false
  private var consecutiveKill = false

  package init(value: TextInputValue, overwrite: Bool = false, revision: UInt64 = 0) {
    self.value = value.clampingSelection()
    self.overwrite = overwrite
    self.revision = revision
  }

  package mutating func configure(options: TextEditorOptions, previous: TextEditorOptions?) {
    if previous?.overwrite != options.overwrite { overwrite = options.overwrite }
    history.enforceLimits(options)
  }

  package mutating func finishGroup(preservingKill: Bool = false) {
    if !preservingKill { consecutiveKill = false }
    history.finishGroup()
  }

  package mutating func endInteraction() {
    finishGroup()
    isSelecting = false
  }

  package mutating func resetColumn() { value.preferredVisualColumn = nil }

  package mutating func place(_ selection: TextSelection) {
    endInteraction()
    value.selection = selection
    value = value.clampingSelection()
    resetColumn()
  }

  package mutating func escapeSelection() {
    place(.caret(at: value.selection.headPosition))
  }

  /// Installs one validated mutation. Secure fields never retain a history
  /// group or a yank buffer. Host edits choose their insertion range upstream.
  package mutating func apply(
    _ mutation: TextInputMutation, traits: TextInputTraits, options: TextEditorOptions,
    kind: TextEditingHistory.Kind = .isolated, now: MonotonicInstant
  ) {
    historyWasBroken = false
    if let change = mutation.change {
      guard options.isEditable else { return }
      if !traits.isSecure {
        historyWasBroken = !history.record(
          before: value, after: mutation.value, change: change,
          kind: kind, now: now, options: options)
      }
      revision &+= 1
    } else {
      history.finishGroup()
    }
    // Replacing the selection with the same bytes still ends selection mode.
    if mutation.changedRange != nil { isSelecting = false }
    value = mutation.value
    consecutiveKill = false
  }

  package func canPerform(
    _ command: TextEditingCommand, traits: TextInputTraits, options: TextEditorOptions
  ) -> Bool {
    let selected = !value.selection.isCollapsed
    if traits.isSecure {
      switch command.operation {
      case .move, .delete, .selectAll, .startSelection, .finishSelection, .toggleSelection,
        .paste, .pasteWithinApp, .insert, .submit, .consume, .passThrough, .focusNext,
        .focusPrevious:
        break
      default: return false
      }
    }
    if !options.isEditable {
      switch command.operation {
      case .move, .select, .selectAll, .scroll, .startSelection, .finishSelection,
        .toggleSelection, .copy, .copyWithinApp, .find, .findNext, .findPrevious, .lookup,
        .editMenu, .passThrough, .consume, .focusNext, .focusPrevious:
        break
      default: return false
      }
    }
    if !traits.isMultiline {
      switch command.operation {
      case .insertNewline, .openLine, .indent, .outdent, .insertTab, .deleteLine, .duplicateLine,
        .moveLinesUp, .moveLinesDown, .scroll, .select(.paragraph),
        .move(.pageUp, _), .move(.pageDown, _), .move(.up, _), .move(.down, _):
        return false
      default: break
      }
    }
    switch command.operation {
    case .startSelection: return !isSelecting
    case .finishSelection: return isSelecting
    case .undo: return history.canUndo
    case .redo: return history.canRedo
    case .yank: return !yankBuffer.isEmpty
    case .transposeCharacters, .transposeWords: return !selected
    case .copy, .cut, .copyWithinApp, .cutWithinApp, .uppercase, .lowercase, .titleCase:
      return selected
    case .passThrough: return false
    default: return true
    }
  }

  /// Executes a source operation. Effects such as submit and clipboard I/O
  /// remain with the initiating controller. A nil result is unavailable.
  @discardableResult
  package mutating func perform(
    _ command: TextEditingCommand, traits: TextInputTraits, options: TextEditorOptions,
    layout: TextInputLayoutMap?, tokenizer: TextWordTokenizer = .unicode,
    typing: Bool = false, now: MonotonicInstant = .now()
  ) -> TextInputMutation? {
    guard canPerform(command, traits: traits, options: options) else { return nil }
    let reducer = TextInputReducer(tokenizer: tokenizer)
    var kind = TextEditingHistory.Kind.isolated
    var isKill = false
    var mutation: TextInputMutation
    switch command.operation {
    case .startSelection, .finishSelection, .toggleSelection:
      finishGroup()
      isSelecting = command == .toggleSelection ? !isSelecting : command == .startSelection
      return .init(value: value, shouldRequestFrame: true)
    case .toggleOverwrite:
      finishGroup()
      overwrite.toggle()
      return .init(value: value, shouldRequestFrame: true)
    case .undo, .redo:
      let restored = command == .undo ? history.undo(value) : history.redo(value)
      guard let restored else { return nil }
      endInteraction()
      historyWasBroken = false
      value = restored
      revision &+= 1
      return .init(value: value, shouldWriteBinding: true, shouldRequestFrame: true)
    case .move(let target, let extending):
      mutation = reducer.move(
        target, in: value, selecting: extending || isSelecting, layout: layout, traits: traits)
    case .select(let unit):
      mutation = reducer.reduce(value, command: .select(unit), traits: traits, layout: layout)
    case .selectAll:
      mutation = reducer.reduce(value, command: .selectAll, traits: traits, layout: layout)
    case .delete(let target):
      if value.selection.isCollapsed {
        if target == .left { kind = .backward }
        if target == .right { kind = .forward }
      }
      mutation = reducer.reduce(value, command: .delete(to: target), traits: traits, layout: layout)
    case .insert(let text):
      // A replacement starts a new typing group. History checks the previous
      // selection before joining subsequent keystrokes to this first edit.
      if typing && !text.contains(where: \.isNewline) {
        kind = .typing
      }
      mutation = reducer.typed(text, into: value, overwrite: typing && overwrite, traits: traits)
    case .insertNewline, .openLine:
      mutation = reducer.newline(
        value, openLine: command == .openLine, traits: traits, options: options)
    case .insertTab:
      let column =
        layout?.caretPoint(for: value.selection.headPosition).x
        ?? value.selection.head.rawValue
      let tab = options.layout.tabWidth
      let text =
        options.tab == .soft
        ? String(repeating: " ", count: tab - (max(0, column) % tab)) : "\t"
      mutation = reducer.typed(text, into: value, overwrite: false, traits: traits)
    case .indent, .outdent:
      mutation = reducer.indent(
        value, outdent: command == .outdent, traits: traits, options: options)
    case .transposeCharacters, .transposeWords:
      mutation = reducer.transpose(value, words: command == .transposeWords, traits: traits)
    case .uppercase, .lowercase, .titleCase:
      mutation = reducer.changeCase(command, in: value, traits: traits)
    case .deleteLine, .duplicateLine, .moveLinesUp, .moveLinesDown:
      mutation = reducer.lines(command, in: value, traits: traits)
    case .killToParagraphStart, .killToParagraphEnd:
      let backward = command == .killToParagraphStart
      let head = value.selection.head.rawValue
      var range = value.selection.range.offsets
      if range.isEmpty {
        let paragraph = value.source.line(at: head, paragraph: true)
        if backward {
          let start = head == paragraph.lowerBound ? max(0, head - 1) : paragraph.lowerBound
          range = start..<head
        } else {
          let end =
            head == paragraph.upperBound
            ? min(head + 1, value.source.count)
            : paragraph.upperBound
          range = head..<end
        }
      }
      if !range.isEmpty {
        let slice = value.source.substring(range)
        if !consecutiveKill { yankBuffer = "" }
        yankBuffer = backward ? slice + yankBuffer : yankBuffer + slice
        isKill = true
      }
      mutation = reducer.replace(value, range: range, with: "", traits: traits)
    case .yank:
      mutation = reducer.typed(yankBuffer, into: value, overwrite: false, traits: traits)
    default: return nil
    }
    apply(mutation, traits: traits, options: options, kind: kind, now: now)
    consecutiveKill = isKill
    return mutation
  }
}
