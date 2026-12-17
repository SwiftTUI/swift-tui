import SwiftTUICore

/// Keep a source offset while paging so resizing a definition preserves
/// the user's position. Definitions use the editor's grapheme and cell rules.
struct EditorDefinition: Equatable {
  let source: TextInputSource
  private let cache = TextInputLayoutCache()

  init(_ text: String) { source = TextInputSource(text) }

  static func == (lhs: Self, rhs: Self) -> Bool { lhs.cache === rhs.cache }

  func page(at offset: Int, width: Int, delta: Int = 0) -> (
    index: Int, count: Int, range: Range<Int>
  ) {
    let cells = width >= 12 ? width - 4 : max(1, width)
    let layout = cache.layout(
      for: source.text, width: cells, options: .init(showsWrapMarkers: false))
    let current = layout.rowIndex(for: .init(offset: TextOffset(offset)))
    let index = min(max(0, current + delta), layout.lines.count - 1)
    return (index, layout.lines.count, layout.lines[index].sourceRange.offsets)
  }
}

/// A panel borrows the control's single keyboard stop. Text entered here is
/// never sent to the document's keymap or submit action.
struct EditorPanel {
  enum Kind: Equatable {
    case menu
    case find
    case replace(all: Bool)
    case replacement(all: Bool)
    case literal
    case review
    case loading
    case suggestions(range: Range<Int>, choices: [String])
    case definition(EditorDefinition)
  }

  var kind: Kind
  var input = TextInputValue()
  var index = 0
  var choicePage = 0
  var showSearchSummary = false
  let revision: UInt64
  let selection: TextSelection
  let offset: CellPoint?
  let client: TextEditingClient?
  var isAssistance: Bool {
    switch kind {
    case .loading, .suggestions, .definition: true
    default: false
    }
  }

  var isSearch: Bool {
    switch kind {
    case .find, .replace: true
    default: false
    }
  }

  mutating func selectAll(_ text: String) {
    input = .init(text: text, selection: .init(anchor: TextOffset(0), head: TextOffset(text.count)))
  }

  func preview(cells: Int) -> String {
    let head = input.source.index(at: input.selection.head.rawValue)
    // Reserve the caret first. A wide query must scroll by cells even in
    // the single row that doubles as the compact status display.
    var remaining = max(0, min(cells, 160) - 1)
    func visible(_ characters: some Sequence<Character>) -> String {
      var result = ""
      for character in characters.prefix(remaining) {
        let glyph: Character
        if character.isNewline {
          glyph = "↵"
        } else if character == "\t" {
          glyph = "⇥"
        } else {
          glyph = TextInputLayoutMapBuilder.displayedCharacter(character)
        }
        let width = cellWidth(of: glyph)
        guard width <= remaining else { break }
        result.append(glyph)
        remaining -= width
      }
      return result
    }
    let before = visible(input.text[..<head].reversed())
    return String(before.reversed()) + "▏" + visible(input.text[head...])
  }
}

package struct EditorPanelPresentation: View, Sendable {
  var prompt: String?
  var spokenPrompt: String?
  var choice: String?
  var visibleChoice: String?
  var choicePages = 1
  var feedback: String?
  var alignment: Alignment = .bottomLeading
  var compact = false
  var capturesInput = false
  var showsArrows = false
  var badgeWidth: Int?

  var announcement: String? {
    let title = spokenPrompt ?? prompt
    guard let choice = feedback ?? choice else { return title }
    return (title.map { $0 + " · " } ?? "") + choice
  }

  package var body: some View {
    if let prompt {
      VStack(alignment: .leading, spacing: 0) {
        if !compact || choice == nil {
          Text(verbatim: prompt).bold().lineLimit(1)
        }
        if let choice {
          Text(verbatim: (showsArrows ? "↑ ↓ " : "") + (visibleChoice ?? choice)).reverse()
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(width: badgeWidth, alignment: .leading)
      .foregroundStyle(.primary)
      .background(.background)
      .clipped()
      .accessibilityHidden()
    }
  }
}

extension TextInputController {
  var availableActions: [TextEditingCommand] {
    guard !isSecure, enabled else { return [] }
    return TextEditingCommand.menuCommands.filter(canPerform)
  }

  private func filteredActions(_ filter: String) -> [TextEditingCommand] {
    let actions = availableActions
    guard !filter.isEmpty else { return actions }
    let filter = filter.lowercased()
    var exact: [TextEditingCommand] = []
    var prefixes: [TextEditingCommand] = []
    var partial: [TextEditingCommand] = []
    for command in actions {
      let label = services.name(for: command).lowercased()
      if label == filter {
        exact.append(command)
      } else if label.hasPrefix(filter) {
        prefixes.append(command)
      } else if label.contains(filter) {
        partial.append(command)
      }
    }
    return exact + prefixes + partial
  }

  var panelPresentation: EditorPanelPresentation {
    guard focused && !isSecure else { return .init() }
    let mode =
      session.document.isSelecting ? "Selecting" : (session.document.overwrite ? "Overwrite" : nil)
    guard session.panel != nil || session.status != nil || mode != nil else { return .init() }
    var result = EditorPanelPresentation()
    let height = viewport?.clippedViewportRect.size.height ?? 1
    let width = viewport?.clippedViewportRect.size.width ?? 1
    result.compact = height <= 1
    if let viewport, let layout = layout() {
      let caret = layout.caretPoint(for: displayValue.selection.headPosition)
      let visible = viewport.visibleContent.origin
      if result.compact && session.panel == nil {
        // A status must never permanently replace the only editable row.
        let column = max(0, min(caret.x - visible.x, width - 1))
        if column < width / 2 {
          result.alignment = .topTrailing
          result.badgeWidth = max(0, width - column - 1)
        } else {
          result.alignment = .topLeading
          result.badgeWidth = column
        }
      } else if caret.y - visible.y >= height / 2 {
        result.alignment = .topLeading
      }
    }
    guard let panel = session.panel else {
      result.prompt = session.status ?? mode
      return result
    }
    func prompt(_ label: String, compact: String = "") -> String {
      let abbreviated = width <= label.count + 4
      let prefix = abbreviated ? (width > compact.count ? compact : "") : label + "  "
      if abbreviated {
        result.spokenPrompt = label + "  " + panel.preview(cells: 160)
      }
      return prefix + panel.preview(cells: width - prefix.count)
    }
    result.capturesInput = true
    switch panel.kind {
    case .menu:
      let actions = filteredActions(panel.input.text)
      result.prompt = prompt("Edit")
      if actions.indices.contains(panel.index) {
        let action = actions[panel.index]
        let hint = shortcutLabels(for: action).first.map { "  " + $0 } ?? ""
        result.choice = services.name(for: action) + hint + "  \(panel.index + 1)/\(actions.count)"
      } else {
        result.choice = "No commands"
      }
    case .find, .replace:
      let title = panel.kind == .find ? "Find" : "Replace"
      let exact = session.find.matchesCase ? "case" : "ignore case"
      let whole = session.find.wholeWords ? "whole words" : "anywhere"
      result.prompt = prompt(title)
      let summary = session.find.summary + "  Ctrl+C " + exact + "  Ctrl+G " + whole
      result.feedback = summary
      if !result.compact || panel.showSearchSummary { result.choice = summary }
    case .replacement(let all):
      result.prompt = prompt(all ? "Replace all with" : "Replace with")
      if !result.compact { result.choice = session.find.summary + "  Return to apply" }
    case .literal:
      result.prompt = prompt("Literal · Ctrl+G to review", compact: "^G ")
      if !result.compact { result.choice = "Return for newline · Esc to cancel" }
    case .review:
      let count = panel.input.source.count
      let description = count == 1 ? "1 character" : "\(count) characters"
      result.prompt = "Paste \(description)?"
      let verb = panel.index == 0 ? "Insert" : "Cancel"
      result.choice = result.compact ? "\(verb) \(description)" : verb
    case .loading:
      result.prompt = "Checking…  Esc to cancel"
    case .suggestions(_, let choices):
      result.prompt = "Suggestions · Return or Tab to accept"
      if choices.indices.contains(panel.index) {
        result.choice = choices[panel.index] + "  \(panel.index + 1)/\(choices.count)"
      }
    case .definition(let definition):
      let page = definition.page(at: panel.index, width: width)
      result.prompt = "Definition \(page.index + 1)/\(page.count) · Esc to close"
      result.choice = definition.source.substring(page.range)
    }
    if width >= 12 && result.choice != nil {
      switch panel.kind {
      case .menu, .suggestions, .find, .replace, .review, .definition: result.showsArrows = true
      default: break
      }
    }
    // Keep the complete label for accessibility. Very narrow controls
    // can browse every cell of an otherwise ambiguous command name.
    if let choice = result.choice, panel.kind != .review {
      let cells = max(1, width - (result.showsArrows ? 4 : 0))
      let map = TextInputLayoutMapBuilder.build(
        for: choice, width: cells, options: .init(wrapping: .grapheme))
      result.choicePages = map.lines.count
      if map.lines.count > 1 {
        let row = min(panel.choicePage, map.lines.count - 1)
        result.visibleChoice = TextInputSource(choice).substring(map.lines[row].sourceRange.offsets)
      }
    }
    return result
  }

  func present(_ kind: EditorPanel.Kind) {
    session.closePanel()
    session.status = nil
    session.panel = EditorPanel(
      kind: kind, revision: revision, selection: value.selection,
      offset: viewport.map { $0.contentPoint(forScreenPoint: $0.viewportRect.origin) },
      client: .current)
    invalidate()
  }

  func openPanel(_ command: TextEditingCommand) -> TextEditingResult {
    guard !isSecure else { return .unavailable }
    session.cancelClipboard()
    session.pointer.cancel()
    if command == .editMenu {
      present(.menu)
    } else if command == .pasteLiterally {
      present(.literal)
    } else if (command == .findNext || command == .findPrevious) && !session.find.query.isEmpty {
      let backwards = command == .findPrevious
      let range = value.selection.range.offsets
      session.find.update(
        in: value.source, startingAt: backwards ? range.lowerBound : range.upperBound,
        tokenizer: tokenizer, backwards: backwards)
      return acceptFind()
    } else {
      present(
        command == .replace || command == .replaceAll
          ? .replace(all: command == .replaceAll) : .find)
      if !value.selection.isCollapsed {
        session.find.query = value.source.substring(value.selection.range.offsets)
      }
      session.panel?.selectAll(session.find.query)
      updateFind()
    }
    announcePanel()
    return .consumed
  }

  private func announcePanel() {
    if let text = panelPresentation.announcement { AccessibilityAnnouncer.announce(text) }
    invalidate()
  }

  private func updateFind() {
    guard let panel = session.panel, panel.isSearch else { return }
    session.find.query = panel.input.text
    session.find.update(
      in: value.source, startingAt: panel.selection.range.offsets.lowerBound, tokenizer: tokenizer)
  }

  private func acceptFind() -> TextEditingResult {
    guard let range = session.find.current else {
      status("No matches")
      return .consumed
    }
    session.closePanel()
    place(.init(anchor: TextOffset(range.lowerBound), head: TextOffset(range.upperBound)))
    status(session.find.summary)
    return .changed
  }

  func dismissPanel() {
    session.cancelClipboard()
    guard let panel = session.panel else { return }
    session.closePanel()
    if panel.revision == revision {
      if panel.selection != value.selection { place(panel.selection) }
      if let offset = panel.offset {
        _ = scroll?.scrollTo(
          x: offset.x, y: offset.y, scopeIdentity: viewport?.scrollIdentity ?? identity)
      }
    }
    invalidate()
  }

  private func editPrompt(_ command: TextInputCommand) {
    guard var panel = session.panel else { return }
    switch panel.kind {
    case .menu, .find, .replace, .replacement, .literal: break
    default: return
    }
    let promptTraits: TextInputTraits = panel.kind == .menu ? .singleLine : .multiline
    let mutation = reducer.reduce(panel.input, command: command, traits: promptTraits, layout: nil)
    if mutation.value.text.utf8.count > 8 * 1024 * 1024 {
      AccessibilityAnnouncer.announce("Input exceeds the size limit")
      return
    }
    panel.input = mutation.value
    panel.index = 0
    panel.choicePage = 0
    panel.showSearchSummary = false
    session.panel = panel
    if mutation.shouldWriteBinding && panel.isSearch { updateFind() }
    announcePanel()
  }

  func appendToPanel(_ string: String) {
    guard let panel = session.panel, panel.client?.id == TextEditingClient.current?.id,
      panel.revision == revision
    else { return }
    editPrompt(.insertText(string))
  }

  private func pageChoice(_ delta: Int) {
    let pages = panelPresentation.choicePages
    guard pages > 1, let current = session.panel?.choicePage else { return }
    session.panel?.choicePage = (min(current, pages - 1) + delta + pages) % pages
    invalidate()
  }

  func stepPanel(_ delta: Int) {
    guard let panel = session.panel else { return }
    session.panel?.choicePage = 0
    let count: Int
    switch panel.kind {
    case .menu: count = filteredActions(panel.input.text).count
    case .suggestions(_, let choices): count = choices.count
    case .review: count = 2
    case .definition(let definition):
      let width = viewport?.clippedViewportRect.size.width ?? 1
      session.panel?.index =
        definition.page(at: panel.index, width: width, delta: delta).range.lowerBound
      announcePanel()
      return
    case .find, .replace:
      session.find.step(delta)
      session.panel?.showSearchSummary = true
      announcePanel()
      return
    default: return
    }
    guard count > 0 else { return }
    session.panel?.index = ((panel.index + delta) % count + count) % count
    announcePanel()
  }

  func acceptPanel() {
    guard let panel = session.panel, panel.revision == revision,
      panel.client?.id == TextEditingClient.current?.id, !synchronize()
    else { return }
    switch panel.kind {
    case .menu:
      let actions = filteredActions(panel.input.text)
      guard actions.indices.contains(panel.index) else { return }
      let command = actions[panel.index]
      session.closePanel()
      invalidate()
      if perform(command) == .unavailable && session.status == nil { status("Command unavailable") }
    case .find: _ = acceptFind()
    case .replace(let all):
      guard session.find.current != nil else {
        announcePanel()
        return
      }
      session.panel?.kind = .replacement(all: all)
      session.panel?.choicePage = 0
      session.panel?.input = .init()
      announcePanel()
    case .replacement(let all):
      guard isEditable,
        let mutation = session.find.replacement(
          in: value, with: panel.input.text, all: all, traits: traits, reducer: reducer)
      else {
        session.closePanel()
        status("Replacement exceeds the size limit")
        return
      }
      session.closePanel()
      applyMutation(mutation)
      if !session.document.historyWasBroken {
        status(all ? "Replaced \(session.find.ranges.count) matches" : "Replaced one match")
      }
    case .literal:
      editPrompt(.insertText("\n"))
    case .review:
      session.closePanel()
      if panel.index == 0 { _ = paste(panel.input.text) }
      invalidate()
    case .suggestions(let range, let choices):
      guard isEditable, panel.selection == value.selection, choices.indices.contains(panel.index)
      else {
        dismissPanel()
        return
      }
      session.closePanel()
      applyMutation(
        reducer.replace(value, range: range, with: choices[panel.index], traits: traits))
      invalidate()
    case .loading: break
    case .definition: dismissPanel()
    }
  }

  func handlePanel(_ press: KeyPress) -> Bool {
    guard let panel = session.panel else { return false }
    guard panel.client?.id == TextEditingClient.current?.id else { return true }
    guard revision == panel.revision else {
      dismissPanel()
      return true
    }
    if performPanelShortcut(press.shortcut, in: panel) { return true }
    if let alternate = press.alternateShortcut, performPanelShortcut(alternate, in: panel) {
      return true
    }
    if panel.isAssistance {
      session.closePanel()
      invalidate()
      return false
    }
    if let text = press.committedCharacters { appendToPanel(text) }
    return true
  }

  private func performPanelShortcut(_ chord: KeyPress, in panel: EditorPanel) -> Bool {
    if panel.isAssistance {
      // Typing, paste and movement continue editing while a provider is
      // busy. Only a visible candidate can claim an acceptance chord.
      switch (chord.key, chord.modifiers, panel.kind) {
      case (.escape, [], _), (.return, [], .definition),
        (.return, [], .suggestions), (.tab, [], .suggestions), (.tab, .shift, .suggestions),
        (.arrowUp, [], .definition), (.arrowDown, [], .definition),
        (.character("p"), .ctrl, .definition), (.character("n"), .ctrl, .definition),
        (.pageUp, [], .suggestions), (.pageDown, [], .suggestions),
        (.character("b"), .ctrl, .suggestions), (.character("f"), .ctrl, .suggestions),
        (.arrowUp, [], .suggestions), (.arrowDown, [], .suggestions),
        (.character("p"), .ctrl, .suggestions), (.character("n"), .ctrl, .suggestions):
        break
      default: return false
      }
    }
    switch (chord.key, chord.modifiers) {
    case (.escape, []):
      dismissPanel()
    case (.return, []):
      acceptPanel()
    case (.character("g"), .ctrl) where panel.kind == .literal:
      session.panel?.kind = .review
      announcePanel()
    case (.character("g"), .ctrl) where panel.isSearch,
      (.character("w"), .ctrl) where panel.isSearch:
      session.panel?.showSearchSummary = true
      session.find.wholeWords.toggle()
      updateFind()
      announcePanel()
    case (.character("c"), .ctrl) where panel.isSearch:
      session.panel?.showSearchSummary = true
      session.find.matchesCase.toggle()
      updateFind()
      announcePanel()
    case (.pageUp, []), (.character("b"), .ctrl): pageChoice(-1)
    case (.pageDown, []), (.character("f"), .ctrl): pageChoice(1)
    case (.arrowUp, []), (.character("p"), .ctrl): stepPanel(-1)
    case (.arrowDown, []), (.character("n"), .ctrl): stepPanel(1)
    case (.tab, []):
      if case .suggestions = panel.kind {
        acceptPanel()
      } else if panel.kind == .literal {
        editPrompt(.insertText("\t"))
      } else {
        stepPanel(1)
      }
    case (.tab, .shift): stepPanel(-1)
    case (.backspace, []): editPrompt(.delete(to: .left))
    case (.delete, []): editPrompt(.delete(to: .right))
    case (.arrowLeft, []): editPrompt(.move(.left, selecting: false))
    case (.arrowRight, []): editPrompt(.move(.right, selecting: false))
    case (.home, []): editPrompt(.move(.documentStart, selecting: false))
    case (.end, []): editPrompt(.move(.documentEnd, selecting: false))
    case (.character("a"), .ctrl): editPrompt(.selectAll)
    case (.character("u"), .ctrl):
      editPrompt(.selectAll)
      editPrompt(.insertText(""))
    default: return false
    }
    return true
  }
}
