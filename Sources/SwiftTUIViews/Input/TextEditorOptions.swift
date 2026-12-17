public import SwiftTUICore

/// A directed selection in Swift Character offsets. Both endpoints are
/// insertion boundaries. An empty range may have distinct affinities.
public struct TextEditorSelection: Hashable, Sendable {
  /// The fixed end when extending a selection.
  public var anchor: Int
  /// The active end where the caret is drawn.
  public var head: Int
  /// The displayed side of the anchor at a soft wrap.
  public var anchorAffinity: TextEditorAffinity
  /// The displayed side of the head at a soft wrap.
  public var headAffinity: TextEditorAffinity

  /// Creates a selection in either direction. The editor clamps external offsets.
  public init(
    anchor: Int, head: Int,
    anchorAffinity: TextEditorAffinity = .downstream,
    headAffinity: TextEditorAffinity = .downstream
  ) {
    self.anchor = anchor
    self.head = head
    self.anchorAffinity = anchorAffinity
    self.headAffinity = headAffinity
  }

  /// Creates a collapsed selection at an insertion point.
  public static func caret(at offset: Int, affinity: TextEditorAffinity = .downstream) -> Self {
    Self(anchor: offset, head: offset, anchorAffinity: affinity, headAffinity: affinity)
  }

  /// The ordered half-open range used for copying and replacement.
  public var range: Range<Int> { min(anchor, head)..<max(anchor, head) }

  package init(_ selection: TextSelection) {
    self.init(
      anchor: selection.anchor.rawValue, head: selection.head.rawValue,
      anchorAffinity: selection.anchorAffinity, headAffinity: selection.headAffinity)
  }

  package func clamped(to count: Int) -> TextSelection {
    TextSelection(
      anchor: TextOffset(min(anchor, count)), head: TextOffset(min(head, count)),
      anchorAffinity: anchorAffinity, headAffinity: headAffinity)
  }
}

/// An attempted plain vertical movement out of a multiline editor.
public enum TextEditorBoundary: Equatable, Sendable {
  /// Up was pressed on the first displayed row.
  case upAtFirstRow
  /// Down was pressed on the last displayed row.
  case downAtLastRow
}

/// Behavior and storage limits for a subtree of text editors.
public struct TextEditorOptions: Equatable, Sendable {
  /// What happens when a multiline editor receives Tab.
  public enum TabBehavior: Sendable {
    /// Tab and Shift-Tab move focus.
    case traverse
    /// Tab inserts a literal tab character.
    case literal
    /// Tab inserts spaces to the next cell stop.
    case soft
    /// Tab indents the selected lines and Shift-Tab outdents them.
    case indent
  }

  /// How the editor breaks long lines.
  public var wrapping: TextEditorWrapping
  /// How a paragraph chooses its base writing direction.
  public var writingDirection: TextEditorWritingDirection
  /// Whether to reserve cells for visual continuation markers.
  public var showsWrapMarkers: Bool
  /// The number of cells between tab stops, clamped to 1 through 256.
  public var tabWidth: Int
  /// Tab handling, independent of the terminal's keyboard protocol.
  public var tab: TabBehavior
  /// Use a tab character for an indentation level. Otherwise use spaces.
  public var indentWithTabs: Bool
  /// Copy leading whitespace when a newline is entered.
  public var autoIndent: Bool
  /// Start in overwrite mode for typed text. Paste and composition always replace explicit ranges.
  public var overwrite: Bool
  /// Whether to permit mutations. A selectable-only editor still supports navigation and copy.
  public var isEditable: Bool
  /// Maximum undo and redo transactions retained together. Zero disables history.
  public var historyLimit: Int
  /// Maximum combined UTF-8 payload of the reversible edit slices.
  public var historyByteLimit: Int
  /// Apply typographic quotation marks to typed text.
  public var smartQuotes: Bool
  /// Convert a typed pair of hyphens into an em dash.
  public var smartDashes: Bool
  /// Uppercase a letter typed at the beginning of a sentence.
  public var sentenceCapitalization: Bool
  /// Enable dictionary corrections at committed typing boundaries.
  public var automaticCorrection: Bool

  /// Creates plain-text options. Automatic rewrites are off by default.
  public init(
    wrapping: TextEditorWrapping = .word,
    writingDirection: TextEditorWritingDirection = .automatic,
    showsWrapMarkers: Bool = true,
    tabWidth: Int = 4,
    tab: TabBehavior = .traverse,
    indentWithTabs: Bool = false,
    autoIndent: Bool = false,
    overwrite: Bool = false,
    isEditable: Bool = true,
    historyLimit: Int = 100,
    historyByteLimit: Int = 8 * 1024 * 1024,
    smartQuotes: Bool = false,
    smartDashes: Bool = false,
    sentenceCapitalization: Bool = false,
    automaticCorrection: Bool = false
  ) {
    self.wrapping = wrapping
    self.writingDirection = writingDirection
    self.showsWrapMarkers = showsWrapMarkers
    self.tabWidth = tabWidth
    self.tab = tab
    self.indentWithTabs = indentWithTabs
    self.autoIndent = autoIndent
    self.overwrite = overwrite
    self.isEditable = isEditable
    self.historyLimit = historyLimit
    self.historyByteLimit = historyByteLimit
    self.smartQuotes = smartQuotes
    self.smartDashes = smartDashes
    self.sentenceCapitalization = sentenceCapitalization
    self.automaticCorrection = automaticCorrection
  }

  package var layout: TextInputLayoutOptions {
    TextInputLayoutOptions(
      wrapping: wrapping, writingDirection: writingDirection,
      tabWidth: tabWidth, showsWrapMarkers: showsWrapMarkers)
  }

  package var indentation: String {
    indentWithTabs ? "\t" : String(repeating: " ", count: layout.tabWidth)
  }
}

private enum EditingKeymapKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue = TextEditingKeymap.automatic
}

private enum EditorOptionsKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue = TextEditorOptions()
}

private enum EditorBoundaryKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue: TextEditorBoundaryAction? = nil
}

package struct TextEditorBoundaryAction: Sendable {
  var scope: ImperativeStateOwnerScopeSnapshot?
  var action: @MainActor @Sendable (TextEditorBoundary) -> KeyPressResult

  @MainActor
  func callAsFunction(_ boundary: TextEditorBoundary) -> KeyPressResult {
    withImperativeStateOwnerScope(scope) { action(boundary) }
  }
}

extension EnvironmentValues {
  /// The effective editing map. The closest override replaces its ancestor.
  public var textEditingKeymap: TextEditingKeymap {
    get { self[EditingKeymapKey.self] }
    set { self[EditingKeymapKey.self] = newValue }
  }

  /// Editing options for text controls in this subtree.
  public var textEditorOptions: TextEditorOptions {
    get { self[EditorOptionsKey.self] }
    set { self[EditorOptionsKey.self] = newValue }
  }

  package var editorBoundaryAction: TextEditorBoundaryAction? {
    get { self[EditorBoundaryKey.self] }
    set { self[EditorBoundaryKey.self] = newValue }
  }
}

extension View {
  /// Sets the editing keymap for the text controls in this subtree.
  @MainActor
  public func textEditingKeymap(_ keymap: TextEditingKeymap) -> some View {
    environment(\.textEditingKeymap, keymap)
  }

  /// Configures behavior such as wrapping, Tab, history limits, and read-only selection.
  @MainActor
  public func textEditorOptions(_ options: TextEditorOptions) -> some View {
    environment(\.textEditorOptions, options)
  }

  /// Handles unmodified Up or Down leaving a multiline editor with a collapsed selection.
  @MainActor
  public func onTextEditorBoundary(
    _ action: @escaping @MainActor @Sendable (TextEditorBoundary) -> KeyPressResult
  ) -> some View {
    environment(
      \.editorBoundaryAction,
      TextEditorBoundaryAction(scope: currentImperativeStateOwnerScopeSnapshot(), action: action))
  }
}
