@_spi(Testing) import SwiftTUIPrimitives

extension LayoutEngine {
  /// Eager tables retain the same measured row geometry as indexed tables.
  func measuredHostedTableAllocation(
    for resolved: ResolvedNode,
    childSizes: [ChildAllocation],
    measuredSize: CellSize
  ) -> HostedCollectionAllocationSnapshot? {
    guard case .intrinsic = resolved.layoutBehavior,
      resolved.semanticMetadata.hostedCollectionContainer?.kind == .table,
      resolved.indexedChildSource == nil,
      case .table(let payload) = resolved.drawPayload
    else { return nil }

    let rowHeights = Dictionary(
      uniqueKeysWithValues: childSizes.enumerated().compactMap { index, child in
        child.size.height > 1 ? (index, child.size.height) : nil
      })
    let columnWidths = measureTableColumnWidths(columns: payload.columns, rows: payload.rows)
    return HostedCollectionAllocationSnapshot(
      sourceIndices: Array(childSizes.indices),
      tableColumnWidths: columnWidths,
      tableLayout: CollectionVisibleLayout.visibleTableLayout(
        for: payload,
        in: CellRect(origin: .zero, size: measuredSize),
        columnWidths: columnWidths,
        rowHeights: rowHeights),
      tallRowHeights: rowHeights)
  }

  /// The size of a `Table`, on the terms of ``measuredCollectionSize(for:)``.
  /// A table without columns has nothing to show and takes no space.
  func measuredTableSize(for payload: TablePayload, proposal: ProposedSize) -> CellSize {
    payload.columns.isEmpty ? .zero : measuredCollectionSize(for: proposal)
  }

  /// The size of everything a table can show: its borders, its header and all
  /// its rows at one line each.
  package func tableContentSize(
    for payload: TablePayload
  ) -> CellSize {
    guard !payload.columns.isEmpty else { return .zero }
    let widths = measureTableColumnWidths(
      columns: payload.columns,
      rows: payload.isViewportBacked ? [] : payload.rows
    )
    var lineMetrics = (
      width: borderedTableLineWidth(
        widths: widths,
        glyphs: payload.style.borderGlyphs
      ),
      height: 2
    )

    if payload.showsHeaders {
      lineMetrics.height += 2
    }

    if payload.isViewportBacked {
      lineMetrics.height += payload.rowCount + max(0, payload.rowCount - 1)
    } else {
      for (index, row) in payload.rows.enumerated() {
        lineMetrics.height += 1
        if showsTableRowSeparator(
          current: row,
          next: payload.rows.dropFirst(index + 1).first
        ) {
          lineMetrics.height += 1
        }
      }
    }

    return CellSize(
      width: SaturatingConversion.adding(lineMetrics.width, payload.style.contentInsets.horizontal),
      height: lineMetrics.height + payload.style.contentInsets.vertical
    )
  }

  package func showsTableRowSeparator(
    current: TableRowPayload,
    next: TableRowPayload?
  ) -> Bool {
    guard let next else {
      return false
    }
    if current.rowSeparators.bottom == .hidden || next.rowSeparators.top == .hidden {
      return false
    }
    return true
  }
}
