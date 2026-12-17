/// A destination in source text or in the currently displayed rows.
public enum TextEditingMovement: String, CaseIterable, Hashable, Sendable {
  /// Left.
  case left
  /// Right.
  case right
  /// Up.
  case up
  /// Down.
  case down
  /// Row Start.
  case rowStart
  /// Row End.
  case rowEnd
  /// Line Start.
  case lineStart
  /// Line End.
  case lineEnd
  /// Document Start.
  case documentStart
  /// Document End.
  case documentEnd
  /// Previous Word.
  case previousWord
  /// Word End.
  case wordEnd
  /// Next Word.
  case nextWord
  /// Paragraph Start.
  case paragraphStart
  /// Paragraph End.
  case paragraphEnd
  /// Page Up.
  case pageUp
  /// Page Down.
  case pageDown

  package var name: String {
    switch self {
    case .left: "Left"
    case .right: "Right"
    case .up: "Up"
    case .down: "Down"
    case .rowStart: "Row Start"
    case .rowEnd: "Row End"
    case .lineStart: "Line Start"
    case .lineEnd: "Line End"
    case .documentStart: "Document Start"
    case .documentEnd: "Document End"
    case .previousWord: "Previous Word"
    case .wordEnd: "Word End"
    case .nextWord: "Next Word"
    case .paragraphStart: "Paragraph Start"
    case .paragraphEnd: "Paragraph End"
    case .pageUp: "Page Up"
    case .pageDown: "Page Down"
    }
  }
}

/// The unit selected by a text editing command.
public enum TextEditingUnit: String, CaseIterable, Hashable, Sendable {
  /// A word at or just before the caret.
  case word
  /// A displayed row, excluding wrap decorations.
  case row
  /// A logical line, including its separator when present.
  case line
  /// A paragraph, which can span line separators.
  case paragraph
}

/// Scrolling operations that leave both selection endpoints unchanged.
public enum TextEditingScroll: String, CaseIterable, Hashable, Sendable {
  /// Scrolls to the first row.
  case start
  /// Scrolls to the last row.
  case end
  /// Scrolls up by one displayed row.
  case up
  /// Scrolls down by one displayed row.
  case down
  /// Scrolls up by a viewport, keeping one row in common.
  case pageUp
  /// Scrolls down by a viewport, keeping one row in common.
  case pageDown
}

/// A remappable editing operation shared by text controls, menus, and readers.
///
/// Use the factories to describe movement or deletion without sending synthetic
/// keys. Commands are still subject to the target's editing and privacy rules.
public struct TextEditingCommand: Hashable, Sendable, Identifiable {
  package enum Operation: Hashable, Sendable {
    case move(TextEditingMovement, extending: Bool)
    case delete(TextEditingMovement)
    case select(TextEditingUnit)
    case scroll(TextEditingScroll)
    case insert(String)
    case selectAll
    case startSelection
    case finishSelection
    case toggleSelection
    case copy
    case cut
    case paste
    case copyWithinApp
    case cutWithinApp
    case pasteWithinApp
    case pasteLiterally
    case undo
    case redo
    case insertNewline
    case openLine
    case insertTab
    case indent
    case outdent
    case toggleOverwrite
    case killToParagraphStart
    case killToParagraphEnd
    case yank
    case transposeCharacters
    case transposeWords
    case uppercase
    case lowercase
    case titleCase
    case deleteLine
    case duplicateLine
    case moveLinesUp
    case moveLinesDown
    case find
    case findNext
    case findPrevious
    case replace
    case replaceAll
    case complete
    case checkSpelling
    case nextMisspelling
    case correctSpelling
    case learnWord
    case ignoreWord
    case substitute
    case lookup
    case editMenu
    case submit
    case focusNext
    case focusPrevious
    case passThrough
    case consume
  }

  package let operation: Operation

  /// A stable, language-independent identifier for the command.
  public let id: String

  /// The default English name, suitable for shortcut help and command menus.
  public let displayName: String

  private init(_ operation: Operation, _ id: String, _ displayName: String) {
    self.operation = operation
    self.id = id
    self.displayName = displayName
  }

  /// Moves the head to a destination, optionally extending from the anchor.
  public static func move(_ destination: TextEditingMovement, extending: Bool = false) -> Self {
    Self(
      .move(destination, extending: extending),
      (extending ? "extend." : "move.") + destination.rawValue,
      (extending ? "Select to " : "") + destination.name)
  }

  /// Deletes a nonempty selection first, otherwise deletes to the destination.
  public static func delete(to destination: TextEditingMovement) -> Self {
    Self(.delete(destination), "delete." + destination.rawValue, "Delete to " + destination.name)
  }

  /// Selects the unit containing the active end of the selection.
  public static func select(_ unit: TextEditingUnit) -> Self {
    Self(
      .select(unit), "select." + unit.rawValue,
      "Select " + unit.rawValue.prefix(1).uppercased() + unit.rawValue.dropFirst())
  }

  /// Scrolls the editor without moving the insertion point.
  public static func scroll(_ direction: TextEditingScroll) -> Self {
    let name: String =
      switch direction {
      case .start: "to Start"
      case .end: "to End"
      case .up: "Up"
      case .down: "Down"
      case .pageUp: "Page Up"
      case .pageDown: "Page Down"
      }
    return Self(.scroll(direction), "scroll." + direction.rawValue, "Scroll " + name)
  }

  /// Replaces the current selection with literal text in one transaction.
  public static func insertText(_ text: String) -> Self {
    Self(.insert(text), "insert", "Insert Text")
  }

  /// Selects the entire document.
  public static let selectAll = Self(.selectAll, "selectAll", "Select All")

  /// Fixes the anchor so that subsequent movements extend the selection.
  public static let startSelection = Self(.startSelection, "startSelection", "Start Selection")

  /// Stops extending the selection and preserves the range.
  public static let finishSelection = Self(.finishSelection, "finishSelection", "Finish Selection")

  /// Starts or finishes persistent selection mode.
  public static let toggleSelection = Self(.toggleSelection, "toggleSelection", "Toggle Selection")

  /// Copies the selection to the originating host.
  public static let copy = Self(.copy, "copy", "Copy")

  /// Deletes the selection only after the host confirms the clipboard write.
  public static let cut = Self(.cut, "cut", "Cut")

  /// Requests text from the originating host.
  public static let paste = Self(.paste, "paste", "Paste")

  /// Copies the selection to this client's in-app clipboard.
  public static let copyWithinApp = Self(.copyWithinApp, "copyWithinApp", "Copy Within App")

  /// Cuts to this client's in-app clipboard.
  public static let cutWithinApp = Self(.cutWithinApp, "cutWithinApp", "Cut Within App")

  /// Inserts the text explicitly copied within the app.
  public static let pasteWithinApp = Self(.pasteWithinApp, "pasteWithinApp", "Paste Within App")

  /// Collects a preview of unframed input before inserting it.
  public static let pasteLiterally = Self(.pasteLiterally, "pasteLiterally", "Paste Literally")

  /// Reverses one edit group and restores its starting selection.
  public static let undo = Self(.undo, "undo", "Undo")

  /// Reapplies an undone edit group.
  public static let redo = Self(.redo, "redo", "Redo")

  /// Inserts a line feed, optionally inheriting indentation.
  public static let insertNewline = Self(.insertNewline, "insertNewline", "Insert Newline")

  /// Opens a line without advancing the caret.
  public static let openLine = Self(.openLine, "openLine", "Open Line")

  /// Inserts a tab or the configured soft tab.
  public static let insertTab = Self(.insertTab, "insertTab", "Insert Tab")

  /// Indents each selected logical line in one edit.
  public static let indent = Self(.indent, "indent", "Indent")

  /// Removes a level of indentation from each selected line.
  public static let outdent = Self(.outdent, "outdent", "Outdent")

  /// Switches between insertion and overwrite for typed text.
  public static let toggleOverwrite = Self(.toggleOverwrite, "toggleOverwrite", "Toggle Overwrite")

  /// Cuts back to the paragraph start into this editor's yank buffer.
  public static let killToParagraphStart = Self(
    .killToParagraphStart, "killToParagraphStart", "Cut to Paragraph Start")

  /// Cuts to the paragraph end into this editor's yank buffer.
  public static let killToParagraphEnd = Self(
    .killToParagraphEnd, "killToParagraphEnd", "Cut to Paragraph End")

  /// Inserts the last sequence of consecutive paragraph cuts.
  public static let yank = Self(.yank, "yank", "Yank")

  /// Exchanges adjacent graphemes on the current line.
  public static let transposeCharacters = Self(
    .transposeCharacters, "transposeCharacters", "Transpose Characters")

  /// Exchanges the words beside the insertion point.
  public static let transposeWords = Self(.transposeWords, "transposeWords", "Transpose Words")

  /// Makes the selected text uppercase.
  public static let uppercase = Self(.uppercase, "uppercase", "Uppercase")

  /// Makes the selected text lowercase.
  public static let lowercase = Self(.lowercase, "lowercase", "Lowercase")

  /// Capitalizes words in the selected text.
  public static let titleCase = Self(.titleCase, "titleCase", "Title Case")

  /// Deletes the current logical lines.
  public static let deleteLine = Self(.deleteLine, "deleteLine", "Delete Line")

  /// Duplicates the current logical lines.
  public static let duplicateLine = Self(.duplicateLine, "duplicateLine", "Duplicate Line")

  /// Moves the selected lines above the preceding line.
  public static let moveLinesUp = Self(.moveLinesUp, "moveLinesUp", "Move Lines Up")

  /// Moves the selected lines below the following line.
  public static let moveLinesDown = Self(.moveLinesDown, "moveLinesDown", "Move Lines Down")

  /// Searches the editor's current document.
  public static let find = Self(.find, "find", "Find")

  /// Selects the next search result, wrapping at the end.
  public static let findNext = Self(.findNext, "findNext", "Find Next")

  /// Selects the previous result, wrapping at the beginning.
  public static let findPrevious = Self(.findPrevious, "findPrevious", "Find Previous")

  /// Opens find and replace.
  public static let replace = Self(.replace, "replace", "Replace")

  /// Replaces all matches of the current query in one edit.
  public static let replaceAll = Self(.replaceAll, "replaceAll", "Replace All")

  /// Shows completions for the current word.
  public static let complete = Self(.complete, "complete", "Complete")

  /// Checks the document and marks spelling suggestions.
  public static let checkSpelling = Self(.checkSpelling, "checkSpelling", "Check Spelling")

  /// Selects the next word with a spelling mark.
  public static let nextMisspelling = Self(.nextMisspelling, "nextMisspelling", "Next Misspelling")

  /// Offers corrections for the current word.
  public static let correctSpelling = Self(.correctSpelling, "correctSpelling", "Correct Spelling")

  /// Adds the current word to the local vocabulary.
  public static let learnWord = Self(.learnWord, "learnWord", "Learn Word")

  /// Skips further spelling checks for this word in this document.
  public static let ignoreWord = Self(.ignoreWord, "ignoreWord", "Ignore Word")

  /// Offers a configured text substitution.
  public static let substitute = Self(.substitute, "substitute", "Substitute")

  /// Displays a definition from the configured language service.
  public static let lookup = Self(.lookup, "lookup", "Look Up")

  /// Opens the searchable menu of available editing commands.
  public static let editMenu = Self(.editMenu, "editMenu", "Edit Menu")

  /// Runs the enclosing submit action without inserting a newline.
  public static let submit = Self(.submit, "submit", "Send")

  /// Moves keyboard focus to the next control.
  public static let focusNext = Self(.focusNext, "focusNext", "Focus Next")

  /// Moves keyboard focus to the previous control.
  public static let focusPrevious = Self(.focusPrevious, "focusPrevious", "Focus Previous")

  /// Declines this chord and suppresses its default editor binding.
  public static let passThrough = Self(.passThrough, "passThrough", "Pass Through")

  /// Consumes this chord without running its default action.
  public static let consume = Self(.consume, "consume", "Consume")

  /// Commands offered by the built-in menu, in browsing order.
  package static let menuCommands: [Self] = {
    var commands: [Self] = [
      .startSelection, .finishSelection, .selectAll,
      .copy, .cut, .paste, .copyWithinApp, .cutWithinApp, .pasteWithinApp,
      .pasteLiterally, .undo, .redo, .find, .findNext, .findPrevious, .replace, .replaceAll,
      .insertNewline, .openLine, .submit, .insertTab, .indent, .outdent, .toggleOverwrite,
    ]
    commands += TextEditingUnit.allCases.map { .select($0) }
    commands += TextEditingMovement.allCases.map { .move($0) }
    commands += TextEditingMovement.allCases.map { .move($0, extending: true) }
    commands += TextEditingMovement.allCases.filter {
      ![.up, .down, .pageUp, .pageDown].contains($0)
    }.map { .delete(to: $0) }
    commands += TextEditingScroll.allCases.map { .scroll($0) }
    commands += [
      .killToParagraphStart, .killToParagraphEnd, .yank, .transposeCharacters,
      .transposeWords, .uppercase, .lowercase, .titleCase, .deleteLine, .duplicateLine,
      .moveLinesUp, .moveLinesDown, .complete, .checkSpelling, .nextMisspelling,
      .correctSpelling, .learnWord, .ignoreWord, .substitute, .lookup, .focusNext, .focusPrevious,
    ]
    return commands
  }()
}
