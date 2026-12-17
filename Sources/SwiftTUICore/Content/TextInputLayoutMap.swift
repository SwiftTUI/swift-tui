/// How a multiline editor fits its text to the available cells.
///
/// Assign this to `TextEditorOptions.wrapping`. Soft wraps affect display,
/// vertical movement and row commands. They leave the bound string and its
/// logical line separators intact.
public enum TextEditorWrapping: Hashable, Sendable {
  /// Prefer word boundaries and split oversized words at grapheme boundaries.
  ///
  /// This is the default. A selected space hidden at a wrap gets an edge
  /// indicator. Continuation markers take display cells and are excluded
  /// from copying and selection.
  case word
  /// Fit as many whole graphemes as possible on each row, without markers.
  case grapheme
  /// Keep each logical line on one row and scroll horizontally as needed.
  case none
}

package struct TextInputLayoutOptions: Equatable, Sendable {
  package var wrapping: TextEditorWrapping
  package var writingDirection: TextEditorWritingDirection
  package var tabWidth: Int
  package var showsWrapMarkers: Bool

  package init(
    wrapping: TextEditorWrapping = .word,
    writingDirection: TextEditorWritingDirection = .automatic,
    tabWidth: Int = 4,
    showsWrapMarkers: Bool = true
  ) {
    self.wrapping = wrapping
    self.writingDirection = writingDirection
    self.tabWidth = min(256, max(1, tabWidth))
    self.showsWrapMarkers = showsWrapMarkers
  }
}

/// Immutable indexed content plus the transform of the current viewport.
/// Row contents are independent of placement, scroll, selection and focus.
package struct TextInputLayoutMap: Equatable, Sendable {
  package private(set) var lines: [TextInputLayoutLine]
  package private(set) var contentSize: CellSize
  package var viewport: CellRect

  init(lines: [TextInputLayoutLine], width: Int?) {
    self.lines = lines.isEmpty ? [.empty] : lines
    let extent = self.lines.reduce(0) { max($0, $1.cellWidth) }
    contentSize = .init(width: extent, height: self.lines.count)
    viewport = .init(origin: .zero, size: .init(width: width ?? extent, height: self.lines.count))
  }

  package var textCount: Int { lines.last?.sourceEnd ?? 0 }

  /// The greatest row start at or before the offset. Only an *actual*
  /// shared boundary has two sides. Hidden whitespace and hard breaks stay
  /// addressable between the last stop of a row and the first of the next.
  package func rowIndex(for position: TextInputPosition) -> Int {
    let offset = position.offset
    if textCount == 0 { return 0 }
    var low = 0
    var high = lines.count
    while low < high {
      let mid = low + (high - low) / 2
      if lines[mid].sourceRange.lowerBound <= offset {
        low = mid + 1
      } else {
        high = mid
      }
    }
    let row = max(0, low - 1)
    if position.affinity == .upstream, row > 0,
      lines[row].sourceRange.lowerBound == offset,
      lines[row - 1].sourceRange.upperBound == offset
    {
      return row - 1
    }
    return row
  }

  package func utf16Offset(for offset: TextOffset) -> Int {
    let line = lines[rowIndex(for: .init(offset: offset))]
    let local = min(max(0, offset.rawValue - line.sourceStart), line.utf16Boundaries.count - 1)
    return line.utf16Start + line.utf16Boundaries[local]
  }

  package func rowStart(for position: TextInputPosition) -> TextInputPosition {
    lines[rowIndex(for: position)].firstPosition
  }

  package func rowEnd(for position: TextInputPosition) -> TextInputPosition {
    lines[rowIndex(for: position)].lastPosition
  }

  package func caretPoint(for position: TextInputPosition) -> CellPoint {
    let line = lines[rowIndex(for: position)]
    return CellPoint(x: line.cellOffset(for: position), y: line.origin.y)
  }

  /// Source-only callers historically ask for the end of the previous row.
  package func caretPoint(for offset: TextOffset) -> CellPoint {
    caretPoint(for: TextInputPosition(offset: offset, affinity: .upstream))
  }

  /// A terminal cursor must sit *on* a cell, including at a full right
  /// edge. Keep this adjustment out of editing, hit testing and the preferred
  /// column. In particular the final grapheme remains inside Shift+End.
  func caretCell(for position: TextInputPosition, width: Int) -> CellPoint {
    let point = caretPoint(for: position)
    return CellPoint(x: min(point.x, max(1, width) - 1), y: point.y)
  }

  package func nearestPosition(to point: CellPoint) -> TextInputPosition {
    lines[min(max(0, point.y), lines.count - 1)].position(atCellColumn: point.x)
  }

  package func nearestPosition(toLocation location: Point) -> TextInputPosition {
    let cell = location.containingCell
    let line = lines[min(max(0, cell.y), lines.count - 1)]
    return line.position(atCellColumn: cell.x, fraction: location.fractionInCell.x)
  }

  package func nearestOffset(to point: CellPoint) -> TextOffset {
    nearestPosition(to: point).offset
  }

  package func verticalPosition(
    from position: TextInputPosition,
    delta: Int,
    preferredVisualColumn: Int?
  ) -> (position: TextInputPosition, preferredVisualColumn: Int) {
    let current = rowIndex(for: position)
    let column = preferredVisualColumn ?? lines[current].cellOffset(for: position)
    let destination = SaturatingConversion.adding(current, delta)
    if destination < 0 { return (.init(offset: TextOffset(0)), column) }
    if destination >= lines.count { return (.init(offset: TextOffset(textCount)), column) }
    return (lines[destination].position(atCellColumn: column), column)
  }

  package func verticalOffset(
    from offset: TextOffset,
    delta: Int,
    preferredVisualColumn: Int?
  ) -> (offset: TextOffset, preferredVisualColumn: Int?) {
    let moved = verticalPosition(
      from: .init(offset: offset, affinity: .upstream), delta: delta,
      preferredVisualColumn: preferredVisualColumn)
    return (moved.position.offset, moved.preferredVisualColumn)
  }

  /// Cross the next visible grapheme in the requested direction. When the
  /// neighboring rows share a source boundary, changing affinity alone is
  /// never a whole key press. A hidden separator still takes one step.
  package func visualPosition(
    from position: TextInputPosition, delta: Int
  ) -> TextInputPosition {
    var result = position
    for _ in 0..<min(delta.magnitude, UInt(textCount) + 1) {
      let next = adjacentPosition(from: result, right: delta > 0)
      guard next != result else { break }
      result = next
    }
    return result
  }

  private func adjacentPosition(
    from position: TextInputPosition, right: Bool
  ) -> TextInputPosition {
    let row = rowIndex(for: position)
    let line = lines[row]
    let forward = right != line.isRightToLeft
    let offset = min(textCount, position.offset.rawValue)
    let visibleEnd = line.sourceRange.upperBound.rawValue
    // A logical paragraph end may be *inside* the row visually. Traverse
    // all visual runs before crossing the hidden separator at its edge.
    if offset <= visibleEnd {
      let boundary = line.visualBoundary(for: position)
      let index = right ? boundary : boundary - 1
      if line.clusters.indices.contains(index) {
        return right ? line.clusters[index].rightPosition : line.clusters[index].leftPosition
      }
    } else if !forward {
      return offset == visibleEnd + 1
        ? line.readingEnd : .init(offset: TextOffset(offset - 1))
    }

    let nextRow = row + (forward ? 1 : -1)
    if forward, visibleEnd < line.sourceEnd {
      let target = min(line.sourceEnd, max(visibleEnd, offset) + 1)
      if target == line.sourceEnd, lines.indices.contains(nextRow) {
        return lines[nextRow].readingStart
      }
      return .init(offset: TextOffset(target))
    }
    guard lines.indices.contains(nextRow) else { return position }
    let next = lines[nextRow]
    if !forward && !next.consumedRange.isEmpty {
      let target = line.sourceStart - 1
      return target == next.sourceRange.upperBound.rawValue
        ? next.readingEnd : .init(offset: TextOffset(target))
    }
    guard let cluster = right ? next.clusters.first : next.clusters.last else {
      return next.firstPosition
    }
    return right ? cluster.rightPosition : cluster.leftPosition
  }

  package func selectionRects(for range: TextRange, clippedTo clip: CellRect? = nil) -> [CellRect] {
    let range = range.clamped(to: TextOffset(textCount))
    guard !range.isEmpty else { return [] }
    let first = max(0, max(clip?.origin.y ?? 0, rowIndex(for: .init(offset: range.lowerBound))))
    let end = min(
      clip?.maxY ?? lines.count,
      rowIndex(for: .init(offset: range.upperBound, affinity: .upstream)) + 1)
    guard first < end else { return [] }

    var rectangles: [CellRect] = []
    for index in first..<end {
      let line = lines[index]
      let columns = line.visibleIndices(in: clip)
      for span in line.spans(overlapping: range, in: columns, width: viewport.size.width) {
        let rect = CellRect(
          origin: .init(x: span.lowerBound, y: index),
          size: .init(width: span.count, height: 1))
        if let clip {
          if let visible = rect.intersection(clip) { rectangles.append(visible) }
        } else {
          rectangles.append(rect)
        }
      }
    }
    return rectangles
  }

  func visibleRange(in rect: CellRect) -> TextRange? {
    guard !rect.isEmpty else { return nil }
    let first = max(0, rect.origin.y)
    let end = min(rect.maxY, lines.count)
    guard first < end else { return nil }
    var lower = textCount
    var upper = 0
    let columns = rect.origin.x..<rect.maxX
    for row in first..<end {
      let line = lines[row]
      let indices = line.visibleIndices(in: rect)
      if indices.count == line.clusters.count, !indices.isEmpty || columns.contains(0) {
        lower = min(lower, line.sourceStart)
        upper = max(upper, line.sourceRange.upperBound.rawValue)
      } else {
        line.forEachRun(in: indices) { run in
          let covered = run.logicalIndices(for: indices)
          lower = min(lower, line.sourceStart + covered.lowerBound)
          upper = max(upper, line.sourceStart + covered.upperBound)
        }
      }
      if !line.consumedRange.isEmpty,
        columns.overlaps(line.separatorSpan(width: viewport.size.width))
      {
        lower = min(lower, line.consumedRange.lowerBound.rawValue)
        upper = max(upper, line.sourceEnd)
      }
    }
    return lower <= upper ? TextRange(TextOffset(lower)..<TextOffset(upper)) : nil
  }
}

package enum TextInputBreak: Equatable, Sendable {
  case soft
  case hard
  case end
}

/// A monotonic stretch of the visual row. Both index ranges are relative
/// to their row, so shifting a paragraph leaves this table reusable.
package struct TextInputVisualRun: Equatable, Sendable {
  package var logical: Range<Int>
  package var visual: Range<Int>
  package var level: UInt8

  func logicalIndices(for visible: Range<Int>) -> Range<Int> {
    let span = visible.clamped(to: visual)
    if level % 2 == 1 {
      let start = logical.upperBound - (span.upperBound - visual.lowerBound)
      return start..<(start + span.count)
    }
    let start = logical.lowerBound + (span.lowerBound - visual.lowerBound)
    return start..<(start + span.count)
  }

  func visualIndices(for selected: Range<Int>) -> Range<Int> {
    let span = selected.clamped(to: logical)
    if level % 2 == 1 {
      let start = visual.upperBound - (span.upperBound - logical.lowerBound)
      return start..<(start + span.count)
    }
    let start = visual.lowerBound + (span.lowerBound - logical.lowerBound)
    return start..<(start + span.count)
  }
}

/// Per-row cluster storage uses row-relative offsets. A change near the top
/// can shift all following row and UTF-16 starts without copying their glyphs.
package struct TextInputLayoutLine: Equatable, Sendable {
  var sourceStart: Int
  var utf16Start: Int
  var utf16Boundaries: [Int]
  var utf8Start: Int
  var utf8Boundaries: [Int]
  var paragraphRow: Int
  var sourceEnd: Int { sourceStart + utf16Boundaries.count - 1 }
  var contentCount: Int
  package var origin: CellPoint
  package var cellWidth: Int
  package var breakKind: TextInputBreak
  var isRightToLeft: Bool
  var leadingMarker: Character?
  var trailingMarker: Character?
  var relativeClusters: [TextInputLayoutCluster]
  var logicalToVisual: [Int]?
  var reorderedRuns: [TextInputVisualRun] = []

  package var sourceRange: TextRange {
    TextRange(TextOffset(sourceStart)..<TextOffset(sourceStart + contentCount))
  }

  package var consumedRange: TextRange {
    TextRange(TextOffset(sourceStart + contentCount)..<TextOffset(sourceEnd))
  }

  package var clusters: TextInputClusters {
    TextInputClusters(storage: relativeClusters, base: sourceStart)
  }

  static let empty = TextInputLayoutLine(
    sourceStart: 0, utf16Start: 0, utf16Boundaries: [0],
    utf8Start: 0, utf8Boundaries: [0], paragraphRow: 0, contentCount: 0,
    origin: .zero, cellWidth: 0, breakKind: .end, isRightToLeft: false,
    relativeClusters: [])

  var firstPosition: TextInputPosition {
    clusters.first?.leftPosition ?? .init(offset: TextOffset(sourceStart))
  }

  var lastPosition: TextInputPosition {
    clusters.last?.rightPosition ?? .init(offset: TextOffset(sourceStart), affinity: .upstream)
  }

  var readingStart: TextInputPosition { isRightToLeft ? lastPosition : firstPosition }
  var readingEnd: TextInputPosition { isRightToLeft ? firstPosition : lastPosition }

  /// Index of the cluster on the right of a directed source boundary.
  func visualBoundary(for position: TextInputPosition) -> Int {
    guard contentCount > 0 else { return 0 }
    let offset = position.offset.rawValue - sourceStart
    if offset > contentCount, !consumedRange.isEmpty { return isRightToLeft ? 0 : contentCount }
    let local = min(contentCount, max(0, offset))
    let after = local == contentCount || (position.affinity == .upstream && local > 0)
    let logicalIndex = after ? local - 1 : local
    let visualIndex = logicalToVisual?[logicalIndex] ?? logicalIndex
    return visualIndex + (after != relativeClusters[visualIndex].isRightToLeft ? 1 : 0)
  }

  func cellOffset(for position: TextInputPosition) -> Int {
    let index = visualBoundary(for: position)
    if index < relativeClusters.count { return relativeClusters[index].originX }
    return relativeClusters.last?.endX ?? 0
  }

  private func firstCluster(endingAfter column: Int) -> Int {
    var low = 0
    var high = relativeClusters.count
    while low < high {
      let mid = low + (high - low) / 2
      if relativeClusters[mid].endX <= column {
        low = mid + 1
      } else {
        high = mid
      }
    }
    return low
  }

  func visibleIndices(in clip: CellRect?) -> Range<Int> {
    guard let clip else { return relativeClusters.indices }
    let first = firstCluster(endingAfter: clip.origin.x)
    var end = firstCluster(endingAfter: clip.maxX)
    if end < relativeClusters.count, relativeClusters[end].originX < clip.maxX { end += 1 }
    return first..<max(first, end)
  }

  func position(atCellColumn column: Int, fraction: Double = 0) -> TextInputPosition {
    let index = firstCluster(endingAfter: column)
    guard index < clusters.count else { return lastPosition }
    let cluster = clusters[index]
    let leading =
      column < cluster.originX
      || (Double(column - cluster.originX) + fraction) * 2 < Double(cluster.cellWidth)
    return leading ? cluster.leftPosition : cluster.rightPosition
  }

  /// Skip the prefix of a long clipped line without walking its characters.
  /// Plain LTR rows need no stored run table.
  package func forEachRun(in indices: Range<Int>, _ visit: (TextInputVisualRun) -> Void) {
    guard !indices.isEmpty, contentCount > 0 else { return }
    if reorderedRuns.isEmpty {
      visit(.init(logical: 0..<contentCount, visual: 0..<contentCount, level: 0))
      return
    }
    var low = 0
    var high = reorderedRuns.count
    while low < high {
      let mid = low + (high - low) / 2
      if reorderedRuns[mid].visual.upperBound <= indices.lowerBound {
        low = mid + 1
      } else {
        high = mid
      }
    }
    while low < reorderedRuns.count, reorderedRuns[low].visual.lowerBound < indices.upperBound {
      visit(reorderedRuns[low])
      low += 1
    }
  }

  /// A hidden separator gets one visible cue, sharing the trailing cell on a
  /// full row. It has its own source range even though it consumes no width.
  func separatorColumn(width: Int) -> Int {
    let trailing = isRightToLeft ? 0 : (relativeClusters.last?.endX ?? 0)
    return min(trailing, max(1, width) - 1)
  }

  /// A full row can end with a wide glyph. Its two cells share one style,
  /// so the reported rectangle must cover the same cells as the painter.
  func separatorSpan(width: Int) -> Range<Int> {
    let column = separatorColumn(width: width)
    let index = firstCluster(endingAfter: column)
    if index < relativeClusters.count, relativeClusters[index].originX <= column {
      let edge = relativeClusters[index]
      return edge.originX..<edge.endX
    }
    return column..<(column + 1)
  }

  func spans(overlapping range: TextRange, in indices: Range<Int>, width: Int) -> [Range<Int>] {
    var result: [Range<Int>] = []
    func include(_ x: Int, _ end: Int) {
      guard x < end else { return }
      if let previous = result.last, x <= previous.upperBound {
        result[result.count - 1] = previous.lowerBound..<max(previous.upperBound, end)
      } else {
        result.append(x..<end)
      }
    }
    let separator = range.intersects(consumedRange) ? separatorSpan(width: width) : nil
    if isRightToLeft, let separator { include(separator.lowerBound, separator.upperBound) }
    let selected =
      (range.lowerBound.rawValue - sourceStart)..<(range.upperBound.rawValue - sourceStart)
    forEachRun(in: indices) { run in
      let visible = run.visualIndices(for: selected).clamped(to: indices)
      guard !visible.isEmpty else { return }
      include(
        relativeClusters[visible.lowerBound].originX, relativeClusters[visible.upperBound - 1].endX)
    }
    if !isRightToLeft, let separator { include(separator.lowerBound, separator.upperBound) }
    return result
  }
}

package struct TextInputClusters: RandomAccessCollection, Sendable {
  let storage: [TextInputLayoutCluster]
  let base: Int
  package var startIndex: Int { 0 }
  package var endIndex: Int { storage.count }

  package subscript(index: Int) -> TextInputLayoutCluster {
    var result = storage[index]
    result.textRange.lowerBound.rawValue += base
    result.textRange.upperBound.rawValue += base
    return result
  }
}

package struct TextInputLayoutCluster: Equatable, Sendable {
  package var textRange: TextRange
  package var display: Character
  package var cellWidth: Int
  package var originX: Int
  package var level: UInt8
  var isRightToLeft: Bool { level % 2 == 1 }
  var endX: Int { originX + cellWidth }
  var leftPosition: TextInputPosition {
    isRightToLeft
      ? .init(offset: textRange.upperBound, affinity: .upstream)
      : .init(offset: textRange.lowerBound)
  }
  var rightPosition: TextInputPosition {
    isRightToLeft
      ? .init(offset: textRange.lowerBound)
      : .init(offset: textRange.upperBound, affinity: .upstream)
  }
}
