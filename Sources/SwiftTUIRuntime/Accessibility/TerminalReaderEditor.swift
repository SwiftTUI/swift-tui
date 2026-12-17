import SwiftTUICore
import SwiftTUIViews

/// Review edits have their own source, selection, clipboard and history.
/// Only Save submits a target-checked action to the application.
package struct TerminalReaderEditor {
  let target: AccessibilityActionTarget
  let version: TextEditorDraftVersion?
  let secure: Bool
  let readOnly: Bool
  let supportsTextEdit: Bool
  let supportsSelection: Bool
  let original: String
  let traits: TextInputTraits
  var document: TextEditingDocument
  var viewport: TextInputViewport?
  var layoutOptions: TextInputLayoutOptions
  private let cache = TextInputLayoutCache()
  private var copied: String?
  private(set) var hasEditedText = false

  init(
    target: AccessibilityActionTarget, source: TextInputSource, selection: TextSelection,
    secure: Bool, multiline: Bool, readOnly: Bool, supportsTextEdit: Bool,
    supportsSelection: Bool, viewport: TextInputViewport?, layout: TextInputLayoutOptions?,
    version: TextEditorDraftVersion?
  ) {
    self.target = target
    self.version = version
    self.secure = secure
    self.readOnly = readOnly
    self.supportsTextEdit = supportsTextEdit
    self.supportsSelection = supportsSelection
    original = source.text
    traits = secure ? .secureField : multiline ? .multiline : .singleLine
    document = .init(value: .init(source: source, selection: selection))
    self.viewport = viewport
    layoutOptions = layout ?? .init()
  }

  var text: String { document.value.text }
  var anchor: Int { document.value.selection.anchor.rawValue }
  var head: Int { document.value.selection.head.rawValue }
  var count: Int { document.value.source.count }
  var unchanged: Bool { text.utf8.elementsEqual(original.utf8) }

  private var options: TextEditorOptions {
    .init(
      wrapping: layoutOptions.wrapping, writingDirection: layoutOptions.writingDirection,
      showsWrapMarkers: layoutOptions.showsWrapMarkers, tabWidth: layoutOptions.tabWidth,
      isEditable: !readOnly)
  }

  private var layout: TextInputLayoutMap? {
    guard !secure, traits.isMultiline, let viewport, viewport.viewportRect.size.width > 0 else {
      return nil
    }
    return cache.layout(
      for: text, viewport: viewport, options: layoutOptions, revision: document.revision)
  }

  var position: String {
    guard !secure else { return "Protected draft." }
    let label: String
    if let layout {
      label = "Row \(layout.rowIndex(for: document.value.selection.headPosition) + 1)."
    } else {
      let line = text.prefix(head).lazy.filter(\.isNewline).count + 1
      label = "Logical line \(line)."
    }
    let selecting = document.isSelecting ? " Selecting." : ""
    let mode = readOnly ? "" : (document.overwrite ? " Overwrite mode." : " Insert mode.")
    return "Selection \(anchor) to \(head) of \(count) characters. \(label)\(selecting)\(mode)"
  }

  var commands: [TextEditingCommand] {
    guard !secure else { return [] }
    return TextEditingCommand.menuCommands.filter { command in
      guard document.canPerform(command, traits: traits, options: options) else { return false }
      switch command.operation {
      case .move, .delete, .select, .selectAll, .startSelection, .finishSelection, .undo, .redo,
        .insertNewline, .openLine, .insertTab, .indent, .outdent, .toggleOverwrite,
        .killToParagraphStart, .killToParagraphEnd, .yank, .transposeCharacters, .transposeWords,
        .uppercase, .lowercase, .titleCase, .deleteLine, .duplicateLine, .moveLinesUp,
        .moveLinesDown, .copyWithinApp, .cutWithinApp:
        return true
      case .pasteWithinApp: return copied != nil
      default: return false
      }
    }
  }

  mutating func replace(_ range: Range<Int>, with content: String, explicit: Bool = false) {
    guard !readOnly else { return }
    let mutation = TextInputReducer().replace(
      document.value, range: range, with: content, traits: traits)
    document.apply(mutation, traits: traits, options: options, now: .now())
    hasEditedText = hasEditedText || explicit || mutation.shouldWriteBinding
  }

  mutating func perform(_ command: TextEditingCommand, typing: Bool = false) -> Bool {
    switch command.operation {
    case .copyWithinApp, .cutWithinApp:
      guard !secure else { return false }
      let range = document.value.selection.range.offsets
      let slice = document.value.source.substring(range)
      guard slice.utf8.count <= 8 * 1024 * 1024 else { return false }
      document.finishGroup()
      copied = slice
      if command == .cutWithinApp { replace(range, with: "") }
    case .pasteWithinApp:
      guard let copied else { return false }
      replace(document.value.selection.range.offsets, with: copied)
    default:
      guard
        let mutation = document.perform(
          command, traits: traits, options: options, layout: typing ? nil : layout, typing: typing)
      else { return false }
      // Each insert is a separate reader command, even in a fast input stream.
      if typing { document.finishGroup() }
      hasEditedText = hasEditedText || mutation.shouldWriteBinding
    }
    return true
  }
}

extension TerminalReaderCommands {
  package mutating func beginEdit() -> TerminalReaderCommandResult {
    guard let chunk = model.currentChunk, let control = chunk.node.control,
      let target = chunk.node.typedActionTarget,
      control.actions.contains(.setValue) || control.actions.contains(.editText)
        || control.actions.contains(.selectText)
    else { return .init(output: "This chunk has no text editor.") }
    let node = chunk.node
    let secure = node.role == .secureField
    let text: String
    if secure {
      text = ""
    } else if case .text(let value) = control.value {
      text = value
    } else {
      return .init(output: "This control does not expose editable text.")
    }
    let source = TextInputSource(text)
    let head = node.textInput?.insertionOffset ?? source.utf16Count
    let anchor = (node.textInput?.selection).map {
      head == $0.lowerBound ? $0.upperBound : $0.lowerBound
    }
    var selected = TextSelection(
      anchor: TextOffset(source.offset(utf16: anchor ?? head, rounding: .down) ?? source.count),
      head: TextOffset(source.offset(utf16: head, rounding: .down) ?? source.count))
    if !secure, let version = chunk.version { selected.readerAffinities = version.affinities }
    editor = .init(
      target: target, source: source, selection: selected, secure: secure,
      multiline: node.role == .textEditor,
      readOnly: node.properties?.readOnly == true
        || (!control.actions.contains(.editText) && !control.actions.contains(.setValue)),
      supportsTextEdit: control.actions.contains(.editText),
      supportsSelection: control.actions.contains(.selectText),
      viewport: chunk.viewport, layout: chunk.layout, version: chunk.version)
    return .init(
      output: secure
        ? "Protected editor. Input is not echoed. Use replace TEXT, then save or cancel."
        : "Text editor. Use read, select START END, insert TEXT, replace TEXT, append-line TEXT, delete, commands, do COMMAND-ID, save, cancel."
    )
  }

  package mutating func editCommand(_ verb: String, value: String) -> TerminalReaderCommandResult {
    guard var draft = editor else { return .init() }
    guard let chunk = model.currentChunk, chunk.node.typedActionTarget == draft.target,
      (chunk.node.role == .secureField) == draft.secure,
      chunk.version == draft.version
    else {
      editor = nil
      return .init(output: "The edited control was removed or review moved. Draft discarded.")
    }
    if !draft.secure {
      guard case .text(let live) = chunk.node.control?.value,
        live.utf8.elementsEqual(draft.original.utf8)
      else {
        editor = nil
        return .init(
          output: "Application text changed during editing. Draft discarded. Use edit again.")
      }
    }
    if let viewport = chunk.viewport, viewport.viewportRect.size.width > 0 {
      draft.viewport = viewport
      draft.layoutOptions = chunk.layout ?? draft.layoutOptions
    }
    switch verb {
    case "read", "":
      return .init(
        output: draft.secure
          ? "Protected draft."
          : TerminalReaderModel.safe(draft.text, limit: 65_536) + "\n" + draft.position)
    case "commands":
      guard !draft.secure else { return .init(output: "Protected draft.") }
      let lines = draft.commands.map { "\($0.id) — \($0.displayName)" }
      return .init(output: "Use do COMMAND-ID.\n" + lines.joined(separator: "\n"))
    case "do":
      guard let command = draft.commands.first(where: { $0.id == value }), draft.perform(command)
      else { return .init(output: "Command unavailable. Use commands for the current list.") }
    case "select":
      let tokens = value.utf8.split(separator: 0x20)
      guard tokens.count == 2,
        let anchor = Int(String(decoding: tokens[0], as: UTF8.self)),
        let head = Int(String(decoding: tokens[1], as: UTF8.self)),
        (0...draft.count).contains(anchor), (0...draft.count).contains(head)
      else {
        return .init(output: "Use select START END with character offsets inside the draft.")
      }
      draft.document.place(.init(anchor: TextOffset(anchor), head: TextOffset(head)))
    case "insert", "replace", "append-line", "delete":
      guard !draft.readOnly, chunk.node.properties?.readOnly != true else {
        return .init(output: "Read-only text permits selection but not edits.")
      }
      let insertion = verb == "delete" ? "" : value
      guard insertion.unicodeScalars.allSatisfy(TerminalReaderModel.isSafeInputScalar) else {
        return .init(
          output: "Control characters are not accepted. Use append-line for line breaks.")
      }
      switch verb {
      case "insert": _ = draft.perform(.insertText(insertion), typing: true)
      case "replace": draft.replace(0..<draft.count, with: insertion, explicit: true)
      case "append-line":
        guard draft.traits.isMultiline else { return .init(output: "Single-line field.") }
        draft.replace(draft.count..<draft.count, with: "\n" + insertion)
      default: draft.replace(draft.document.value.selection.range.offsets, with: insertion)
      }
    case "save":
      if draft.secure && !draft.hasEditedText {
        editor = nil
        return .init(output: "Protected value unchanged.")
      }
      let source = draft.document.value.source
      var edit = AccessibilityTextEdit(
        text: draft.text, anchor: source.utf16Offset(at: draft.anchor),
        head: source.utf16Offset(at: draft.head))
      if !draft.secure { edit.readerAffinities = draft.document.value.selection.readerAffinities }
      let action: AccessibilityAction
      if !draft.secure && draft.unchanged && draft.supportsSelection {
        action = .selectText(edit)
      } else if draft.readOnly || chunk.node.properties?.readOnly == true {
        return .init(output: "Read-only text cannot be changed.")
      } else if draft.supportsTextEdit && !draft.secure {
        action = .editText(edit)
      } else {
        action = .setValue(.text(draft.text))
      }
      let result = request(action, target: draft.target, version: draft.version)
      if result.request != nil { editor = nil }
      return result
    default:
      return .init(
        output:
          "Use read, select START END, insert TEXT, replace TEXT, append-line TEXT, delete, commands, do COMMAND-ID, save, cancel."
      )
    }
    editor = draft
    return .init(
      output: draft.secure ? "Protected draft changed." : "Draft updated. " + draft.position)
  }
}
