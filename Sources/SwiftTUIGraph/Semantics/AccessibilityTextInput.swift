/// The directed text selection in UTF-16 code units for the terminal reader
/// and browser editors. Secure inputs never publish this payload.
public final class AccessibilityTextInput: Equatable, Sendable {
  /// The selected range. An empty range represents a caret.
  public let selection: Range<Int>
  /// The moving end of the selection, preserving its direction.
  public let insertionOffset: Int

  public init(selection: Range<Int>, insertionOffset: Int) {
    self.selection = selection
    self.insertionOffset = insertionOffset
  }

  public static func == (lhs: AccessibilityTextInput, rhs: AccessibilityTextInput) -> Bool {
    lhs === rhs || (lhs.selection == rhs.selection && lhs.insertionOffset == rhs.insertionOffset)
  }
}

/// Primitive-owned source state. Selection offsets count grapheme clusters.
package struct TextInputAccessibilityText: Equatable, Sendable {
  package let text: String
  package let anchor: Int
  package let head: Int

  package init(text: String, anchor: Int, head: Int) {
    self.text = text
    self.anchor = anchor
    self.head = head
  }
}
