package struct ListDisplayLine: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case text(String, TextStyle)
    case row(
      marker: String,
      markerStyle: TextStyle,
      text: String,
      textStyle: TextStyle,
      backgroundStyle: AnyShapeStyle?
    )
    case separator(AnyShapeStyle)
  }

  var kind: Kind
  var isHeader: Bool
  var rowIndex: Int?
  var sectionIndex: Int?
  var itemIndex: Int?
  /// The truncation mode for this line's flattened text, carried from the
  /// item payload so authored/ambient modes survive the flattening.
  package var truncationMode: TextTruncationMode
  /// Cells this line occupies. Hosted rows, headers and footers use their
  /// measured heights; generated separators and payload-only lines use one.
  package var height: Int
  /// This line's first cell, relative to the layout's content bounds.
  ///
  /// The line model used to have no height concept at all: every consumer
  /// assumed `y == lineIndex`, while placement separately accumulated an
  /// `additionalYOffset` for tall rows. That is register item D19 — the two
  /// conventions disagree for every line after a multi-cell row, which is
  /// what painted a selection marker one cell above its own content.
  package var yOffset: Int

  init(
    kind: Kind,
    isHeader: Bool,
    rowIndex: Int?,
    sectionIndex: Int? = nil,
    itemIndex: Int? = nil,
    height: Int = 1,
    yOffset: Int = 0,
    truncationMode: TextTruncationMode = .tail
  ) {
    self.kind = kind
    self.isHeader = isHeader
    self.rowIndex = rowIndex
    self.sectionIndex = sectionIndex
    self.itemIndex = itemIndex
    self.height = height
    self.yOffset = yOffset
    self.truncationMode = truncationMode
  }
}

package struct ListVisibleLayout: Equatable, Sendable {
  package var contentBounds: CellRect
  package var lines: [ListDisplayLine]
  package var sectionChromeBounds: [CellRect]
  /// Total cells the visible lines occupy, which exceeds `lines.count`
  /// whenever any row measured taller than one cell.
  package var totalContentHeight: Int
  /// The largest row anchor from whole-row fitting, shared with navigation.
  package var maximumAnchorRow: Int? { scrollMetadata?.maximumAnchorRow }
  /// Cell-based position and measured endpoints for browser scroll chaining.
  package var scrollPosition: CollectionScrollPosition? { scrollMetadata?.position }
  package var scrollMetadata: CollectionScrollLayoutMetadata?
  package var bodyClip: CellRect? { scrollMetadata?.bodyClip(in: contentBounds) }

  package init(
    contentBounds: CellRect,
    lines: [ListDisplayLine],
    sectionChromeBounds: [CellRect],
    totalContentHeight: Int? = nil
  ) {
    self.contentBounds = contentBounds
    self.lines = lines
    self.sectionChromeBounds = sectionChromeBounds
    self.totalContentHeight =
      totalContentHeight ?? SaturatingConversion.sum(lines.lazy.map { max(1, $0.height) })
  }

  /// Returns a copy translated into absolute coordinates by `delta`.
  package func translated(by delta: CellPoint) -> ListVisibleLayout {
    var copy = self
    copy.contentBounds = CellRect(
      origin: .init(
        x: SaturatingConversion.adding(contentBounds.origin.x, delta.x),
        y: SaturatingConversion.adding(contentBounds.origin.y, delta.y)),
      size: contentBounds.size
    )
    copy.sectionChromeBounds = sectionChromeBounds.map { rect in
      CellRect(
        origin: .init(
          x: SaturatingConversion.adding(rect.origin.x, delta.x),
          y: SaturatingConversion.adding(rect.origin.y, delta.y)),
        size: rect.size
      )
    }
    return copy
  }
}
