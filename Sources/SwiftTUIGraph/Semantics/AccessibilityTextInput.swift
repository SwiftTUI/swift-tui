/// The directed text selection in UTF-16 code units for the terminal reader
/// and browser editors. Secure inputs never publish this payload.
///
/// Offsets refer to the source string, including its original line endings.
/// Soft wrapping and visual continuation markers add no offsets. Bounds
/// describe the last rendered frame in screen cells after scrolling and
/// clipping. Scrolling away from a selection can hide either endpoint
/// without changing its source offsets.
public final class AccessibilityTextInput: Equatable, Sendable {
  /// The selected range. An empty range represents a caret.
  public let selection: Range<Int>
  /// The moving end of the selection, preserving its direction. The opposite
  /// endpoint is the fixed anchor. When collapsed both ends share this offset.
  public let insertionOffset: Int
  /// The visible fixed end of the selection in screen cells, or nil when clipped.
  public let anchorBounds: CellRect?
  /// The visible insertion indicator in screen cells, or nil when clipped.
  /// At the full right edge the indicator shares the final displayed cell
  /// without changing the source position in ``insertionOffset``.
  public let caretBounds: CellRect?
  /// The selection's visible spans in screen cells, in visual row order.
  /// A single bidirectional row can have several disjoint spans.
  public let selectionRects: [CellRect]
  /// The smallest UTF-16 range enclosing the visible source characters,
  /// or nil when no source position is visible. On mixed-direction rows
  /// this interval can enclose hidden characters between visible runs.
  public let visibleRange: Range<Int>?

  /// Creates an accessible selection, optionally including its placed geometry.
  public init(
    selection: Range<Int>, insertionOffset: Int, anchorBounds: CellRect? = nil,
    caretBounds: CellRect? = nil,
    selectionRects: [CellRect] = [], visibleRange: Range<Int>? = nil
  ) {
    self.selection = selection
    self.insertionOffset = insertionOffset
    self.anchorBounds = anchorBounds
    self.caretBounds = caretBounds
    self.selectionRects = selectionRects
    self.visibleRange = visibleRange
  }

  public static func == (lhs: AccessibilityTextInput, rhs: AccessibilityTextInput) -> Bool {
    lhs === rhs
      || (lhs.selection == rhs.selection && lhs.insertionOffset == rhs.insertionOffset
        && lhs.anchorBounds == rhs.anchorBounds && lhs.caretBounds == rhs.caretBounds
        && lhs.selectionRects == rhs.selectionRects
        && lhs.visibleRange == rhs.visibleRange)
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

/// Committed placement of an input's protected content. The viewport excludes
/// style insets and reserved scroll tracks. Ancestor clips can hide part of it
/// without changing the width used to wrap or the height used to page.
package struct TextInputViewport: Equatable, Sendable {
  package var viewportRect: CellRect
  package var contentBounds: CellRect
  package var clippedViewportRect: CellRect
  package var scrollIdentity: Identity?

  package init(
    viewportRect: CellRect, contentBounds: CellRect, clippedViewportRect: CellRect? = nil,
    scrollIdentity: Identity? = nil
  ) {
    self.viewportRect = viewportRect
    self.contentBounds = contentBounds
    self.clippedViewportRect = clippedViewportRect ?? viewportRect
    self.scrollIdentity = scrollIdentity
  }

  package func contentPoint(forScreenPoint point: CellPoint) -> CellPoint {
    CellPoint(
      x: SaturatingConversion.subtracting(point.x, contentBounds.origin.x),
      y: SaturatingConversion.subtracting(point.y, contentBounds.origin.y))
  }

  package func contentLocation(forScreenLocation location: Point) -> Point {
    Point(
      x: location.x - Double(contentBounds.origin.x),
      y: location.y - Double(contentBounds.origin.y))
  }

  package var visibleContent: CellRect {
    CellRect(
      origin: contentPoint(forScreenPoint: clippedViewportRect.origin),
      size: clippedViewportRect.size)
  }
}
