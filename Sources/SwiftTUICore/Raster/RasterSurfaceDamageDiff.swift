package enum RasterSurfaceDamageDiff {
  /// Include the graphics work the terminal planner has to perform. Both
  /// incremental rasterization and a fresh cell diff supply the text rows.
  /// The caller chooses its own baseline, last rendered or last presented.
  package static func damage(
    previous: RasterSurface?,
    current: RasterSurface,
    incremental: ArtifactDamage? = nil
  ) -> ArtifactDamage? {
    guard var damage = incremental ?? diff(previous: previous, current: current) else { return nil }
    let images = current.imageAttachments
    guard previous?.imageAttachments == images else {
      // Placements may have moved, disappeared or changed stacking order.
      damage.requiresFullGraphicsReplay = true
      return damage
    }
    guard !images.isEmpty, !damage.textRows.isEmpty else { return damage }
    let rows = damage.dirtyRows
    for image in images where image.visibleBoundsIntersectsAnyDirtyRow(rows) {
      damage.graphicsInvalidation.insert(image.identity)
    }
    return damage
  }

  package static func diff(
    previous: RasterSurface?,
    current: RasterSurface
  ) -> ArtifactDamage? {
    guard let previous else {
      return nil
    }
    guard previous.size == current.size,
      previous.attachments == current.attachments,
      previous.metadata == current.metadata
    else {
      return nil
    }

    var rowRanges: [Int: [Range<Int>]] = [:]
    appendCellDiffs(previous: previous, current: current, to: &rowRanges)
    appendNonCellDiffs(previous: previous, current: current, to: &rowRanges)

    return ArtifactDamage(
      textRows: rowRanges.keys.sorted().map { row in
        ArtifactDamage.TextRow(
          row: row,
          columnRanges: rowRanges[row] ?? []
        )
      }
    )
  }

  /// Shared by full-surface diffing and incremental cell-damage refinement.
  /// Attachment and compositing changes can affect rows with identical cells,
  /// including retained rows outside the incremental repaint scope.
  internal static func appendNonCellDiffs(
    previous: RasterSurface,
    current: RasterSurface,
    to rowRanges: inout [Int: [Range<Int>]]
  ) {
    appendImageDiffs(previous: previous, current: current, to: &rowRanges)
    appendPaintLayerTopologyDiffs(previous: previous, current: current, to: &rowRanges)
  }

  private static func appendCellDiffs(
    previous: RasterSurface,
    current: RasterSurface,
    to rowRanges: inout [Int: [Range<Int>]]
  ) {
    let height = max(
      current.size.height,
      previous.cells.count,
      current.cells.count
    )
    for row in 0..<height {
      let previousRow = row < previous.cells.count ? previous.cells[row] : []
      let currentRow = row < current.cells.count ? current.cells[row] : []
      // Incremental rasterization carries untouched rows over from the
      // previous surface without copying them, so most rows are the same
      // buffer on both sides and the whole-surface diff costs
      // O(rows + cells of repainted rows) rather than O(W×H) per committed
      // frame (F36). The same buffer cannot produce damage: columns beyond
      // both counts read as `.empty` on both sides.
      guard !RasterCell.rowsShareStorage(previousRow, currentRow) else {
        continue
      }
      let width = max(
        current.size.width,
        previousRow.count,
        currentRow.count
      )
      var ranges: [Range<Int>] = []
      var comparator = RasterCellRunComparator()

      for column in 0..<width {
        let previousCell = cell(in: previousRow, at: column)
        let currentCell = cell(in: currentRow, at: column)
        guard !comparator.areEqual(previousCell, currentCell) else {
          continue
        }
        ranges.append(occupiedRange(in: previousRow, at: column, surfaceWidth: width))
        ranges.append(occupiedRange(in: currentRow, at: column, surfaceWidth: width))
      }

      if !ranges.isEmpty {
        rowRanges[row, default: []].append(contentsOf: ranges)
      }
    }
  }

  private static func appendImageDiffs(
    previous: RasterSurface,
    current: RasterSurface,
    to rowRanges: inout [Int: [Range<Int>]]
  ) {
    guard previous.imageAttachments != current.imageAttachments else {
      return
    }
    for attachment in previous.imageAttachments + current.imageAttachments {
      append(rect: attachment.visibleBounds, to: &rowRanges)
    }
  }

  private static func appendPaintLayerTopologyDiffs(
    previous: RasterSurface,
    current: RasterSurface,
    to rowRanges: inout [Int: [Range<Int>]]
  ) {
    guard
      !compositingLayerTopologiesMatch(
        previous: previous.paintLayers,
        current: current.paintLayers
      )
    else {
      return
    }

    for layer in previous.paintLayers where isCompositingSignificant(layer) {
      append(rect: layer.bounds, to: &rowRanges)
    }
    for layer in current.paintLayers where isCompositingSignificant(layer) {
      append(rect: layer.bounds, to: &rowRanges)
    }
  }

  /// Plain cell fragments are fully represented in the collapsed cell grid,
  /// which ``appendCellDiffs`` already compares cell by cell; hosts consume
  /// only cells + image attachments (the layer sidecar is a diagnostics /
  /// future-replay record), so those fragments carry no host-visible
  /// information beyond the grid. Only layers that add compositing information
  /// participate in the topology signature: image layers and effect-carrying
  /// fragments. Including every glyph fragment made the signature O(painted
  /// cells) and unioned the whole screen into damage on any mismatch (F36).
  private static func isCompositingSignificant(
    _ layer: RasterPaintLayer
  ) -> Bool {
    if case .image = layer.content {
      return true
    }
    return !layer.effects.isEmpty
  }

  /// Lockstep comparison of the compositing-significant layer subsequences,
  /// early-exiting on the first mismatch and never materializing signature
  /// arrays. Absolute `order` values are deliberately not compared: stacking
  /// is already encoded by subsequence position, and incremental
  /// rasterization re-mints fresh order numbers for repainted layers, so
  /// comparing them made every incremental frame "differ" from its visually
  /// identical predecessor (F36).
  private static func compositingLayerTopologiesMatch(
    previous: [RasterPaintLayer],
    current: [RasterPaintLayer]
  ) -> Bool {
    var previousIndex = previous.startIndex
    var currentIndex = current.startIndex
    while true {
      while previousIndex < previous.endIndex,
        !isCompositingSignificant(previous[previousIndex])
      {
        previousIndex += 1
      }
      while currentIndex < current.endIndex,
        !isCompositingSignificant(current[currentIndex])
      {
        currentIndex += 1
      }
      let previousExhausted = previousIndex == previous.endIndex
      let currentExhausted = currentIndex == current.endIndex
      if previousExhausted || currentExhausted {
        return previousExhausted && currentExhausted
      }
      guard
        compositingTopologyMatches(
          previous[previousIndex],
          current[currentIndex]
        )
      else {
        return false
      }
      previousIndex += 1
      currentIndex += 1
    }
  }

  private static func compositingTopologyMatches(
    _ previous: RasterPaintLayer,
    _ current: RasterPaintLayer
  ) -> Bool {
    guard previous.bounds == current.bounds,
      previous.effects == current.effects
    else {
      return false
    }
    switch (previous.content, current.content) {
    case (.cells, .cells):
      return true
    case (.image(let previousImage), .image(let currentImage)):
      return previousImage.identity == currentImage.identity
        && previousImage.bounds == currentImage.bounds
        && previousImage.visibleBounds == currentImage.visibleBounds
        && previousImage.compositing?.backdropSignature
          == currentImage.compositing?.backdropSignature
    default:
      return false
    }
  }

  private static func append(
    rect: CellRect,
    to rowRanges: inout [Int: [Range<Int>]]
  ) {
    guard rect.size.width > 0, rect.size.height > 0 else {
      return
    }
    let lowerRow = max(0, rect.origin.y)
    let upperRow = max(lowerRow, rect.maxY)
    let lowerColumn = max(0, rect.origin.x)
    let upperColumn = max(lowerColumn, rect.maxX)
    guard lowerColumn < upperColumn else {
      return
    }
    for row in lowerRow..<upperRow {
      rowRanges[row, default: []].append(lowerColumn..<upperColumn)
    }
  }

  private static func cell(
    in row: [RasterCell],
    at column: Int
  ) -> RasterCell {
    guard column >= 0, column < row.count else {
      return .empty
    }
    return row[column]
  }

  private static func occupiedRange(
    in row: [RasterCell],
    at column: Int,
    surfaceWidth: Int
  ) -> Range<Int> {
    guard column >= 0, column < row.count else {
      return column..<min(surfaceWidth, column + 1)
    }
    let rasterCell = row[column]
    let lead = rasterCell.continuationLeadX ?? column
    let span = max(1, cell(in: row, at: lead).spanWidth)
    return max(0, lead)..<min(surfaceWidth, lead + span)
  }
}

extension RasterImageAttachment {
  package func visibleBoundsIntersectsAnyDirtyRow(_ dirtyRows: Set<Int>) -> Bool {
    guard !dirtyRows.isEmpty else {
      return false
    }

    let lowerRow = visibleBounds.origin.y
    let upperRow = visibleBounds.maxY
    guard lowerRow < upperRow else {
      return false
    }

    return dirtyRows.contains { dirtyRow in
      dirtyRow >= lowerRow && dirtyRow < upperRow
    }
  }
}
