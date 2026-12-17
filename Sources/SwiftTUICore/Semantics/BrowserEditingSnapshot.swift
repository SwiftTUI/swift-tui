/// Connection-scoped editing information added to a committed presentation.
/// It carries the selected device's shortcuts, never a document copy. The
/// accessibility node keyed by the same opaque target owns that value.
package struct BrowserEditingSnapshot: Equatable, Sendable {
  /// A retained frame can outlive its input connection. This opaque reference
  /// prevents a replay from answering a new client's clipboard request.
  package final class Client: Equatable, Sendable {
    package init() {}
    package static func == (lhs: Client, rhs: Client) -> Bool { lhs === rhs }
  }

  package let client: Client?
  package let target: String
  package let generation: UInt64
  package let revision: UInt64
  package let acknowledged: UInt64
  package let accepted: Bool
  package let typingTransformed: Bool
  package let capture: [KeyPress]
  package let editor: AccessibilityRole?
  package let editable: Bool
  package let panelActive: Bool
  package let clipboard: EditorClipboardRequest?
  package let placement: AccessibilityTextInput?

  package init(
    target: String, generation: UInt64, revision: UInt64, acknowledged: UInt64,
    accepted: Bool, capture: [KeyPress], editor: AccessibilityRole? = nil,
    editable: Bool = false, panelActive: Bool = false, clipboard: EditorClipboardRequest? = nil,
    placement: AccessibilityTextInput? = nil, client: Client? = nil, typingTransformed: Bool = false
  ) {
    self.client = client
    self.target = target
    self.generation = generation
    self.revision = revision
    self.acknowledged = acknowledged
    self.accepted = accepted
    self.typingTransformed =
      typingTransformed && accepted && acknowledged > 0
      && editable && !panelActive && (editor == .textEditor || editor == .textField)
    self.capture = capture
    self.editor = editor
    self.editable = editable
    self.panelActive = panelActive && editor != .secureField
    self.clipboard = clipboard
    self.placement = editor == .secureField ? nil : placement
  }
}
