package struct TableDisplaySegment: Equatable, Sendable {
  var content: String
  var style: TextStyle
}

package struct TableDisplayLine: Equatable, Sendable {
  enum Role: Equatable, Sendable {
    case topBorder
    case header
    case headerSeparator
    case row
    case rowSeparator
    case overflow
    case bottomBorder
  }
  var segments: [TableDisplaySegment]
  var backgroundStyle: AnyShapeStyle?
  var role: Role
  var isSelectedRow: Bool
  var rowIndex: Int?
  /// Cells this line occupies. Greater than 1 when the hosted row measured
  /// taller than one cell; 1 for every chrome line and for the payload-only
  /// line model, whose rows are single-line text.
  package var height: Int
  /// This line's first cell, relative to the layout's content bounds.
  ///
  /// Tables carried the same D19 convention split lists did: draw painted
  /// every line at `bounds.y + lineIndex` with height 1 while placement
  /// separately accumulated an `additionalYOffset` for tall rows, so the two
  /// disagreed for every line after a multi-cell row.
  package var yOffset: Int

  init(
    segments: [TableDisplaySegment],
    backgroundStyle: AnyShapeStyle?,
    role: Role,
    isSelectedRow: Bool,
    rowIndex: Int?,
    height: Int = 1,
    yOffset: Int = 0
  ) {
    self.segments = segments
    self.backgroundStyle = backgroundStyle
    self.role = role
    self.isSelectedRow = isSelectedRow
    self.rowIndex = rowIndex
    self.height = height
    self.yOffset = yOffset
  }
}

/// The visible display lines of a table, the column widths they were laid out
/// against, and the rect they occupy.
///
/// The table twin of ``ListVisibleLayout``: derived once at measure from the
/// real measured row heights, translated by placement, and consumed by draw
/// and semantics rather than re-derived by each.
package struct TableVisibleLayout: Equatable, Sendable {
  package var contentBounds: CellRect
  package var lines: [TableDisplayLine]
  package var widths: [Int]
  /// Total cells the visible lines occupy, which exceeds `lines.count`
  /// whenever a hosted row measured taller than one cell.
  package var totalContentHeight: Int
  /// The largest row anchor from whole-row fitting when taller rows require
  /// a different endpoint from the uniform-row estimate.
  package var maximumAnchorRow: Int? { scrollMetadata?.maximumAnchorRow }
  /// Cell-based position and measured endpoints for browser scroll chaining.
  package var scrollPosition: CollectionScrollPosition? { scrollMetadata?.position }
  package var scrollMetadata: CollectionScrollLayoutMetadata?
  package var bodyClip: CellRect? { scrollMetadata?.bodyClip(in: contentBounds) }

  package init(
    contentBounds: CellRect,
    lines: [TableDisplayLine],
    widths: [Int],
    totalContentHeight: Int? = nil
  ) {
    self.contentBounds = contentBounds
    self.lines = lines
    self.widths = widths
    self.totalContentHeight =
      totalContentHeight ?? SaturatingConversion.sum(lines.lazy.map { max(1, $0.height) })
  }

  /// Returns a copy translated into absolute coordinates by `delta`.
  package func translated(by delta: CellPoint) -> TableVisibleLayout {
    var copy = self
    copy.contentBounds = CellRect(
      origin: .init(
        x: SaturatingConversion.adding(contentBounds.origin.x, delta.x),
        y: SaturatingConversion.adding(contentBounds.origin.y, delta.y)),
      size: contentBounds.size
    )
    return copy
  }
}
