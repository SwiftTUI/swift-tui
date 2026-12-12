extension DrawPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    switch (self, other) {
    case (.none, .none):
      return true
    case (.text(let lhsText), .text(let rhsText)):
      return lhsText == rhsText
    case (.textFigure(let lhsPayload), .textFigure(let rhsPayload)):
      return lhsPayload == rhsPayload
    case (.text(let lhsText), .richText(let rhsPayload)):
      return lhsText == rhsPayload.visibleText
    case (.richText(let lhsPayload), .text(let rhsText)):
      return lhsPayload.visibleText == rhsText
    case (.richText(let lhsPayload), .richText(let rhsPayload)):
      return lhsPayload.visibleText == rhsPayload.visibleText
    case (.image(let lhsPayload), .image(let rhsPayload)):
      return lhsPayload.isEquivalentForMeasurement(to: rhsPayload)
    case (.shape, .shape):
      return true
    case (.rule, .rule):
      return true
    case (.foreignSurface, .foreignSurface):
      // LayoutEngine+CellSize fills the proposal. Grid cells are draw inputs.
      return true
    case (.canvas, .canvas):
      // ``Canvas`` is the arbitrary-drawing escape hatch.  The layout
      // engine reserves a cell frame and the rasterizer calls the user
      // closure on the surface — the drawing's content has zero
      // influence on the parent's proposed size or its own measured
      // size, exactly the way ``.shape`` and ``.rule`` work.  Treating
      // two canvases as measurement-equivalent unconditionally lets
      // the layout cache reuse them across animation tick frames.
      //
      // Without this carve-out the catch-all ``default: false`` below
      // forces every animation tick to invalidate the measurement
      // cache for the canvas leaf, and that cascades up the entire
      // ancestor spine via the recursive
      // ``ResolvedNode.isEquivalentForMeasurement`` walk — pegging the
      // run loop on any view tree that pairs an animated property
      // with a ``Canvas`` further down the same scroll content.
      return true
    case (.list(let lhsPayload), .list(let rhsPayload)):
      return lhsPayload.isEquivalentForMeasurement(to: rhsPayload)
    case (.table(let lhsPayload), .table(let rhsPayload)):
      return lhsPayload.isEquivalentForMeasurement(to: rhsPayload)
    default:
      return false
    }
  }
}

extension ImagePayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    isResizable == other.isResizable
      && scalingMode == other.scalingMode
      && resolvedAsset?.pixelSize == other.resolvedAsset?.pixelSize
      && resolvedAsset?.intrinsicCellSize == other.resolvedAsset?.intrinsicCellSize
  }
}

extension ListPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    style == other.style
      && selectedRowIndex == other.selectedRowIndex
      // The retained visible-layout product includes selection chrome.
      && selectedRowIndices == other.selectedRowIndices
      && showsSelectionMarker == other.showsSelectionMarker
      // Not `items.count`: a viewport-backed payload stores no items, so its
      // row count lives in `virtualRowCount` and comparing the arrays alone
      // would call two differently-sized collections equivalent.
      && rowCount == other.rowCount
      && items.isEquivalentForMeasurement(to: other.items)
      && sectionItemsAreEquivalentForMeasurement(to: other)
  }
}

extension ListPayload {
  private func sectionItemsAreEquivalentForMeasurement(to other: Self) -> Bool {
    guard let sectionItems, let others = other.sectionItems else {
      return sectionItems == nil && other.sectionItems == nil
    }
    return sectionItems.isEquivalentForMeasurement(to: others)
  }
}

extension Array where Element == ListItemPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    count == other.count
      && zip(self, other).allSatisfy { lhsItem, rhsItem in
        lhsItem.isEquivalentForMeasurement(to: rhsItem)
      }
  }
}

extension ListItemPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    kind == other.kind
      && text == other.text
      && rowSeparators == other.rowSeparators
      && sectionSeparators == other.sectionSeparators
  }
}

extension TablePayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    style == other.style
      && showsHeaders == other.showsHeaders
      && rowCount == other.rowCount
      && columns.isEquivalentForMeasurement(to: other.columns)
      && rows.isEquivalentForMeasurement(to: other.rows)
  }
}

extension Array where Element == TableColumnPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    count == other.count
      && zip(self, other).allSatisfy { lhsColumn, rhsColumn in
        lhsColumn.isEquivalentForMeasurement(to: rhsColumn)
      }
  }
}

extension TableColumnPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    title == other.title
      && width == other.width
      && alignment == other.alignment
      && titleAlignment == other.titleAlignment
  }
}

extension Array where Element == TableRowPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    count == other.count
      && zip(self, other).allSatisfy { lhsRow, rhsRow in
        lhsRow.isEquivalentForMeasurement(to: rhsRow)
      }
  }
}

extension TableRowPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    cells.isEquivalentForMeasurement(to: other.cells)
      && rowSeparators == other.rowSeparators
  }
}

extension Array where Element == TableCellPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    count == other.count
      && zip(self, other).allSatisfy { lhsCell, rhsCell in
        lhsCell.isEquivalentForMeasurement(to: rhsCell)
      }
  }
}

extension TableCellPayload {
  package func isEquivalentForMeasurement(
    to other: Self
  ) -> Bool {
    text == other.text
  }
}
