import Synchronization

/// Immutable optional storage keeps collection bookkeeping out of every
/// MeasuredNode's recursive inline footprint, including non-collection nodes.
package final class CollectionScrollLayoutMetadata: Equatable, Sendable {
  package let maximumAnchorRow: Int?
  package let position: CollectionScrollPosition?
  package let navigation: CollectionScrollLayout?
  /// Positioned rows clip to the usable body below fixed chrome/indicators.
  package let bodyStart: Int?

  package init?(
    maximumAnchorRow: Int?,
    position: CollectionScrollPosition?,
    navigation: CollectionScrollLayout? = nil,
    bodyStart: Int? = nil
  ) {
    guard maximumAnchorRow != nil || position != nil || navigation != nil else { return nil }
    self.maximumAnchorRow = maximumAnchorRow
    self.position = position
    self.navigation = navigation
    self.bodyStart = bodyStart
  }

  package func bodyClip(in bounds: CellRect) -> CellRect? {
    guard let bodyStart, let navigation else { return nil }
    return .init(
      origin: .init(x: bounds.origin.x, y: SaturatingConversion.adding(bounds.origin.y, bodyStart)),
      size: .init(width: bounds.size.width, height: navigation.visibleLines.count))
  }

  package static func == (lhs: CollectionScrollLayoutMetadata, rhs: CollectionScrollLayoutMetadata)
    -> Bool
  {
    lhs === rhs
      || (lhs.maximumAnchorRow == rhs.maximumAnchorRow && lhs.position == rhs.position
        && lhs.navigation == rhs.navigation && lhs.bodyStart == rhs.bodyStart)
  }
}

/// Test instrumentation (the F118 probe pattern), the table twin of
/// ``ListLayoutDerivationProbe``: counts how many times a table's visible
/// layout is DERIVED, as opposed to consumed from the measured product.
/// Increments compile out of release.
package enum TableLayoutDerivationProbe {
  private static let counter = Mutex<Int>(0)

  package static var derivationCount: Int {
    counter.withLock { $0 }
  }

  package static func recordDerivation() {
    #if DEBUG
      counter.withLock { $0 += 1 }
    #endif
  }

  package static func reset() {
    #if DEBUG
      counter.withLock { $0 = 0 }
    #endif
  }
}

/// Finds the visible layout of a hosted collection: which display lines show in
/// a rect, and which cells each line occupies.
///
/// Measure derives the layout from the real row heights. Placement moves it to
/// the placed bounds, and draw and semantics read it there, so that all of them
/// agree on the cells of every line. A phase that has no measured layout, such
/// as draw for a payload without hosted rows, derives one.
///
/// The results are ``ListVisibleLayout`` and ``TableVisibleLayout``. This type
/// derives the layout of a table. The style of a list decides its lines, so
/// `ResolvedListStyle.visibleListLayout` derives the layout of a list.
package enum CollectionVisibleLayout {
  /// Chrome display lines a table draws above and below its body.
  ///
  /// The arithmetic form of what ``materializedTableLines(for:widths:)`` emits
  /// for a row-less payload: a top border, the header and its rule when the
  /// table shows headers, and a bottom border. Structural, not stylistic — a
  /// border glyph set that renders as blank still occupies its line, which is
  /// why ``measuredTableIdealSize(for:)`` counts the same cells.
  package static func tableChromeLineCounts(
    for payload: TablePayload
  ) -> (top: Int, bottom: Int) {
    (top: 1 + (payload.showsHeaders ? 2 : 0), bottom: 1)
  }

  /// The rect a viewport-backed table lays its body rows into: its bounds
  /// minus the header and border chrome. `nil` for payloads whose line model
  /// is materialized, where the same answer is not O(1).
  ///
  /// Scroll routing publishes this as the collection's viewport instead of the
  /// node's full bounds, for the same reason
  /// ``ResolvedListStyle/viewportBackedListContentBounds(for:in:)``
  /// does: publishing the full bounds makes every scroll consumer believe two
  /// to four more rows are visible than are drawn — a table's chrome is
  /// thicker than a list's — so reveal-shaped decisions fire while the target
  /// is still on screen.
  ///
  /// The overflow-indicator lines are deliberately NOT subtracted here: they
  /// live inside this rect, and the body-window arithmetic in
  /// ``viewportBackedVisibleTableLines(for:viewportLineCount:showsIndicators:widths:rowHeights:rowWindow:)``
  /// takes exactly this height as its input.
  package static func viewportBackedTableContentBounds(
    for payload: TablePayload,
    in bounds: CellRect
  ) -> CellRect? {
    guard payload.isViewportBacked else {
      return nil
    }
    let chrome = tableChromeLineCounts(for: payload)
    let bounds = tableInsetBounds(for: payload, in: bounds)
    return CellRect(
      origin: .init(x: bounds.origin.x, y: bounds.origin.y + chrome.top),
      size: .init(
        width: bounds.size.width,
        height: max(0, bounds.size.height - chrome.top - chrome.bottom)
      )
    )
  }

  /// The frame and all table lines occupy the area inside the style's insets.
  static func tableInsetBounds(for payload: TablePayload, in bounds: CellRect) -> CellRect {
    let insets = payload.style.contentInsets
    return CellRect(
      origin: .init(x: bounds.origin.x + insets.leading, y: bounds.origin.y + insets.top),
      size: .init(
        width: max(0, bounds.size.width - insets.horizontal),
        height: max(0, bounds.size.height - insets.vertical)))
  }

  /// The visible display lines for `payload` inside `bounds`, with each line's
  /// height and content-relative `yOffset` resolved.
  ///
  /// `rowHeights` maps a row index to the cells its hosted child measured.
  /// Absent (payload-only callers, and any row not in the map) a row is one
  /// cell tall — the historical model, so those callers are unaffected.
  /// Supplying it is what makes measure, place, draw, and semantics agree on
  /// where a tall row's borders and separators go (register item D19).
  /// `rowWindow` bounds line GENERATION to a band of rows, on the same terms as
  /// ``ResolvedListStyle/visibleListLayout(for:in:rowHeights:rowWindow:)``:
  /// inside a `ScrollView` the table is laid out against its own full content
  /// height, so generating "the visible lines" over those bounds builds a line
  /// per row of the whole dataset even though only a window was realized. The
  /// skipped body lines still occupy their cells, arithmetically: one each, or
  /// the height `rowHeights` retained for a row known to be taller.
  ///
  /// `hiddenSeparators` names the viewport-backed rows whose following
  /// separator is hidden (`listRowSeparator(.hidden)`); those lines take no
  /// cell. Materialized payloads carry the same information on their rows.
  static func visibleTableLayout(
    for payload: TablePayload,
    in bounds: CellRect,
    columnWidths: [Int]? = nil,
    rowHeights: [Int: Int]? = nil,
    hiddenSeparators: Set<Int> = [],
    rowWindow: Range<Int>? = nil
  ) -> TableVisibleLayout {
    TableLayoutDerivationProbe.recordDerivation()
    let bounds = tableInsetBounds(for: payload, in: bounds)
    let hiddenSeparators = payload.isViewportBacked ? hiddenSeparators : []
    let geometry = CollectionScrollGeometry(
      rowCount: payload.rowCount, rowSpan: 2, rowHeights: rowHeights ?? [:],
      hiddenSeparators: hiddenSeparators)
    let widths =
      columnWidths
      ?? measureTableColumnWidths(
        columns: payload.columns,
        rows: payload.isViewportBacked ? [] : payload.rows
      )
    if payload.scrollAnchor?.requiresCellWindow == true,
      bounds.size.height > tableChromeLineCounts(for: payload).top + 1,
      !payload.isViewportBacked
        || geometry.displayLineCount > bounds.size.height - tableChromeLineCounts(for: payload).top
          - 1
    {
      return positionedTableLayout(
        for: payload, in: bounds, widths: widths, rowHeights: rowHeights ?? [:],
        hiddenSeparators: hiddenSeparators, geometry: geometry)
    }
    if !payload.isViewportBacked, let rowHeights {
      return materializedHostedTableLayout(
        for: payload, in: bounds, widths: widths, rowHeights: rowHeights)
    }
    let generated = visibleTableLines(
      for: payload,
      viewportLineCount: bounds.size.height,
      geometry: geometry,
      showsIndicators: payload.showsIndicators,
      widths: widths,
      rowHeights: rowHeights,
      hiddenSeparators: hiddenSeparators,
      rowWindow: rowWindow
    )
    var lines = generated.lines
    // `extraCells` is the cells tall rows have added so far. A line's offset is
    // its POSITION in the content plus that. A windowed generation starts with
    // the known-tall rows before the window and ends with those after it.
    let windowRows =
      generated.linePositions == nil
      ? [] : lines.filter { $0.role == .row }.compactMap(\.rowIndex)
    var extraCells =
      windowRows.min().map { first in
        SaturatingConversion.subtracting(geometry.line(forRow: first), first * geometry.rowSpan)
      } ?? 0
    let extraAfter =
      windowRows.max().map { last in
        SaturatingConversion.subtracting(
          SaturatingConversion.subtracting(
            geometry.displayLineCount, geometry.lineRange(forRow: last).upperBound),
          (geometry.rowCount - last - 1) * geometry.rowSpan)
      } ?? 0
    for index in lines.indices {
      let height =
        lines[index].role == .row
        ? (lines[index].rowIndex.flatMap { rowHeights?[$0] }.map { max(1, $0) } ?? 1)
        : 1
      lines[index].height = height
      lines[index].yOffset = SaturatingConversion.adding(
        generated.linePositions?[index] ?? index, extraCells)
      extraCells = SaturatingConversion.adding(extraCells, height - 1)
    }
    var layout = TableVisibleLayout(
      contentBounds: bounds,
      lines: lines,
      widths: widths,
      totalContentHeight: SaturatingConversion.sum([
        generated.totalLineCount, extraCells, extraAfter,
      ])
    )
    // Consume the exact body capacity used by whole-row fitting. Small tables
    // may omit an overflow indicator to preserve a row; recomputing capacity
    // from endpoint flags would incorrectly publish an empty viewport.
    let offset = generated.scrollPosition?.cellOffset ?? 0
    let navigation: CollectionScrollLayout?
    if payload.isViewportBacked {
      // Inside a ScrollView the bounds are the whole body and only the rows
      // the enclosing viewport declares were generated; the band sizes from them.
      let realizedRows = windowRows.min().flatMap { first in
        windowRows.max().map { first..<($0 + 1) }
      }
      navigation = CollectionScrollLayout(
        geometry: geometry,
        visibleLines:
          offset..<SaturatingConversion.adding(
            offset, generated.visibleBodyLineCount),
        anchor: payload.scrollAnchor,
        realizedRows: realizedRows)
    } else {
      navigation = nil
    }
    layout.scrollMetadata = CollectionScrollLayoutMetadata(
      maximumAnchorRow: generated.maximumAnchorRow,
      position: generated.scrollPosition,
      navigation: navigation
    )
    return layout
  }

  private static func positionedTableLayout(
    for payload: TablePayload, in bounds: CellRect, widths: [Int],
    rowHeights: [Int: Int], hiddenSeparators: Set<Int>,
    geometry estimatedGeometry: CollectionScrollGeometry
  ) -> TableVisibleLayout {
    var chromePayload = payload
    if payload.isViewportBacked { chromePayload.rows = [] }
    let all = materializedTableLines(for: chromePayload, widths: widths)
    let topCount = min(all.count, tableChromeLineCounts(for: payload).top)
    let top = Array(all.prefix(topCount))
    var bottom = Array(all.suffix(1))
    var body = payload.isViewportBacked ? [] : Array(all.dropFirst(topCount).dropLast())
    var geometry = estimatedGeometry
    if !payload.isViewportBacked {
      var cursor = 0
      var ranges: [Range<Int>] = []
      for index in body.indices {
        body[index].height = body[index].rowIndex.flatMap { rowHeights[$0] }.map { max(1, $0) } ?? 1
        body[index].yOffset = cursor
        let next = SaturatingConversion.adding(cursor, body[index].height)
        if body[index].rowIndex != nil { ranges.append(cursor..<next) }
        cursor = next
      }
      geometry = .init(rowRanges: ranges, displayLineCount: cursor)
    }
    let bodyCapacity = max(1, bounds.size.height - top.count - bottom.count)
    let indicators =
      payload.showsIndicators && geometry.displayLineCount > bodyCapacity
      && bodyCapacity >= 3
    let capacity = bodyCapacity - (indicators ? 2 : 0)
    let offset = geometry.positionedOffset(for: payload.scrollAnchor, capacity: capacity) ?? 0
    let end = SaturatingConversion.adding(offset, capacity)
    if payload.isViewportBacked, geometry.rowCount > 0 {
      let first = geometry.row(atOrBeforeLine: offset)
      var last = first
      while last < geometry.rowCount, geometry.line(forRow: last) < end { last += 1 }
      let endPosition = min(geometry.rowCount * 2 - 1, last * 2)
      let positions = ((first * 2)..<endPosition).filter {
        $0.isMultiple(of: 2) || !hiddenSeparators.contains($0 / 2)
      }
      body = viewportBackedTableBodyLines(
        positions: positions,
        payload: payload, widths: widths)
      for (index, position) in positions.enumerated() {
        let range = geometry.lineRange(forRow: position / 2)
        body[index].height = position.isMultiple(of: 2) ? range.count : 1
        body[index].yOffset = position.isMultiple(of: 2) ? range.lowerBound : range.upperBound
      }
    }
    let bodyStart = top.count + (indicators ? 1 : 0)
    var lines = top
    for index in lines.indices { lines[index].yOffset = index }
    var visible = body.filter {
      $0.yOffset < end && SaturatingConversion.adding($0.yOffset, $0.height) > offset
    }
    for index in visible.indices {
      visible[index].yOffset = SaturatingConversion.adding(
        SaturatingConversion.subtracting(visible[index].yOffset, offset), bodyStart)
    }
    lines.append(contentsOf: visible)
    if indicators {
      var above = overflowIndicatorLine(
        widths: widths, payload: payload, symbol: offset == 0 ? "" : "↑")
      above.yOffset = top.count
      lines.append(above)
      var below = overflowIndicatorLine(
        widths: widths, payload: payload,
        symbol: end >= geometry.displayLineCount ? "" : "↓")
      below.yOffset = bodyStart + capacity
      lines.append(below)
    }
    for index in bottom.indices {
      bottom[index].yOffset = bounds.size.height - bottom.count + index
    }
    lines.append(contentsOf: bottom)
    var layout = TableVisibleLayout(
      contentBounds: bounds, lines: lines, widths: widths,
      totalContentHeight: bounds.size.height)
    layout.scrollMetadata = .init(
      maximumAnchorRow: geometry.maxAnchorRow(viewportLineCount: capacity),
      position: .init(
        cellOffset: offset, isAtStart: offset == 0,
        isAtEnd: end >= geometry.displayLineCount),
      navigation: .init(
        geometry: geometry, visibleLines: offset..<end, anchor: payload.scrollAnchor),
      bodyStart: bodyStart)
    return layout
  }

  /// Hosted eager rows retain their measured cells, including optional separators.
  /// Payload-only tables keep the historical single-line materialized path.
  private static func materializedHostedTableLayout(
    for payload: TablePayload,
    in bounds: CellRect,
    widths: [Int],
    rowHeights: [Int: Int]
  ) -> TableVisibleLayout {
    let displayLines = materializedTableLines(for: payload, widths: widths)
    let topCount = min(displayLines.count, payload.showsHeaders ? 3 : 1)
    let bottomCount = displayLines.isEmpty ? 0 : 1
    let top = Array(displayLines.prefix(topCount))
    let bottom = Array(displayLines.suffix(bottomCount))
    var body = Array(displayLines.dropFirst(topCount).dropLast(bottomCount))
    var cursor = 0
    var rowRanges: [Range<Int>] = []
    for index in body.indices {
      let height = body[index].rowIndex.flatMap { rowHeights[$0] }.map { max(1, $0) } ?? 1
      body[index].height = height
      body[index].yOffset = cursor
      let next = SaturatingConversion.adding(cursor, height)
      if body[index].rowIndex != nil { rowRanges.append(cursor..<next) }
      cursor = next
    }
    let geometry = CollectionScrollGeometry(rowRanges: rowRanges, displayLineCount: cursor)
    let bodyCapacity = max(0, bounds.size.height - topCount - bottomCount)
    guard bodyCapacity > 0, !body.isEmpty else {
      var lines = Array(displayLines.prefix(max(0, bounds.size.height)))
      for index in lines.indices { lines[index].yOffset = index }
      return TableVisibleLayout(
        contentBounds: bounds, lines: lines, widths: widths, totalContentHeight: lines.count)
    }

    func window(capacity: Int) -> (offset: Int, end: Int, maximum: Int) {
      var maximum = body.count
      var tailCells = 0
      while maximum > 0,
        SaturatingConversion.adding(tailCells, body[maximum - 1].height) <= capacity
      {
        maximum -= 1
        tailCells += body[maximum].height
      }
      maximum = min(maximum, body.count - 1)
      let offset: Int
      if cursor <= capacity {
        offset = 0
      } else if let anchor = payload.scrollAnchor {
        switch anchor {
        case .start:
          offset = 0
        case .row(let row), .position(let row, _):
          let target = body.firstIndex { $0.rowIndex == row } ?? maximum
          offset = min(target, maximum)
        case .end:
          offset = maximum
        }
      } else {
        let selected = selectedTableLineIndex(in: body, rowIndex: payload.selectedRowIndex) ?? 0
        let startCell = max(0, body[selected].yOffset - capacity / 2)
        let centred = body.lastIndex { $0.yOffset <= startCell } ?? 0
        let selectedEnd = SaturatingConversion.adding(
          body[selected].yOffset, min(capacity, body[selected].height))
        if selectedEnd <= SaturatingConversion.adding(body[centred].yOffset, capacity) {
          offset = min(centred, maximum)
        } else {
          let fitted = body.firstIndex { $0.yOffset >= selectedEnd - capacity } ?? selected
          offset = min(fitted, maximum)
        }
      }
      var end = offset
      var cells = 0
      while end < body.count, SaturatingConversion.adding(cells, body[end].height) <= capacity {
        cells += body[end].height
        end += 1
      }
      // Oversized rows still expose their leading cells and remain navigable.
      return (offset, max(end, offset + 1), maximum)
    }

    let maximumIndicators = min(2, bodyCapacity - 1)
    var showsIndicators =
      payload.showsIndicators && cursor > bodyCapacity && bodyCapacity >= 2
    var capacity = bodyCapacity
    var range = window(capacity: capacity)
    if showsIndicators {
      var reservedIndicators = 0
      // A smaller window can expose another hidden edge. Reservations only
      // increase, so both indicator edges settle in at most two refinements.
      for _ in 0..<2 {
        let hiddenEdges = (range.offset > 0 ? 1 : 0) + (range.end < body.count ? 1 : 0)
        let requiredIndicators = min(hiddenEdges, maximumIndicators)
        guard requiredIndicators > reservedIndicators else { break }
        reservedIndicators = requiredIndicators
        capacity = max(1, bodyCapacity - reservedIndicators)
        range = window(capacity: capacity)
      }
    }
    let firstLineHeight = body[range.offset].height
    let firstLineExceedsWindow = firstLineHeight > capacity
    let firstLineFitsBody = firstLineHeight <= bodyCapacity
    if showsIndicators && firstLineExceedsWindow && firstLineFitsBody {
      // Overflow chrome must not make an otherwise fitting row oversized.
      showsIndicators = false
      capacity = bodyCapacity
      range = window(capacity: capacity)
    }
    var visibleBody: [TableDisplayLine] = []
    let hidesAbove = showsIndicators && range.offset > 0
    if hidesAbove {
      visibleBody.append(overflowIndicatorLine(widths: widths, payload: payload, symbol: "↑"))
    }
    visibleBody.append(contentsOf: body[range.offset..<range.end])
    let hasRoomForLowerIndicator = !hidesAbove || maximumIndicators > 1
    let hidesBelow = showsIndicators && range.end < body.count && hasRoomForLowerIndicator
    let usedCells = SaturatingConversion.sum(visibleBody.lazy.map(\.height))
    if cursor > bodyCapacity {
      let padding = max(
        0, SaturatingConversion.subtracting(bodyCapacity - (hidesBelow ? 1 : 0), usedCells))
      // Past the raster's per-axis cap no padding line is drawn (STUI-1333).
      visibleBody.append(
        contentsOf: Array(
          repeating: overflowIndicatorLine(widths: widths, payload: payload, symbol: ""),
          count: min(padding, Rasterizer.maximumSurfaceExtent)))
    }
    if hidesBelow {
      visibleBody.append(overflowIndicatorLine(widths: widths, payload: payload, symbol: "↓"))
    }
    var lines = top + visibleBody + bottom
    var yOffset = 0
    for index in lines.indices {
      lines[index].yOffset = yOffset
      yOffset = SaturatingConversion.adding(yOffset, lines[index].height)
    }
    let offset = body[range.offset].yOffset
    let position = CollectionScrollPosition(
      cellOffset: offset, isAtStart: range.offset == 0, isAtEnd: range.offset == range.maximum)
    let navigation = CollectionScrollLayout(
      geometry: geometry, visibleLines: offset..<SaturatingConversion.adding(offset, capacity),
      anchor: payload.scrollAnchor)
    var layout = TableVisibleLayout(
      contentBounds: bounds, lines: lines, widths: widths, totalContentHeight: yOffset)
    layout.scrollMetadata = CollectionScrollLayoutMetadata(
      maximumAnchorRow: geometry.row(atOrAfterLine: body[range.maximum].yOffset),
      position: position, navigation: navigation)
    return layout
  }

  /// Generated lines, plus what the caller needs when they do not cover the
  /// content contiguously: each line's content-relative POSITION (`nil` when
  /// positions are just the array indices) and the content's total line count.
  private typealias GeneratedTableLines = (
    lines: [TableDisplayLine],
    linePositions: [Int]?,
    totalLineCount: Int,
    maximumAnchorRow: Int?,
    scrollPosition: CollectionScrollPosition?,
    visibleBodyLineCount: Int
  )

  private static func visibleTableLines(
    for payload: TablePayload,
    viewportLineCount: Int,
    geometry: CollectionScrollGeometry,
    showsIndicators: Bool,
    widths: [Int],
    rowHeights: [Int: Int]?,
    hiddenSeparators: Set<Int>,
    rowWindow: Range<Int>?
  ) -> GeneratedTableLines {
    if payload.isViewportBacked {
      return viewportBackedVisibleTableLines(
        for: payload,
        viewportLineCount: viewportLineCount,
        geometry: geometry,
        showsIndicators: showsIndicators,
        widths: widths,
        rowHeights: rowHeights,
        hiddenSeparators: hiddenSeparators,
        rowWindow: rowWindow
      )
    }
    // The materialized line model has no arithmetic row-to-line map, and no
    // hosted children to window against.
    let displayLines = materializedTableLines(
      for: payload,
      widths: widths
    )

    guard viewportLineCount > 0 else {
      return ([], nil, 0, nil, nil, 0)
    }
    guard displayLines.count > viewportLineCount else {
      return (displayLines, nil, displayLines.count, nil, nil, 0)
    }

    let fixedTopCount = min(displayLines.count, payload.showsHeaders ? 3 : 1)
    let fixedBottomCount = displayLines.isEmpty ? 0 : 1
    guard viewportLineCount > fixedTopCount + fixedBottomCount else {
      let clamped = Array(displayLines.prefix(viewportLineCount))
      return (clamped, nil, clamped.count, nil, nil, 0)
    }

    let bodyStart = fixedTopCount
    let bodyEnd = max(bodyStart, displayLines.count - fixedBottomCount)
    let bodyLines = Array(displayLines[bodyStart..<bodyEnd])
    let bodyCapacity = viewportLineCount - fixedTopCount - fixedBottomCount
    let anchorLine = (payload.scrollAnchor?.rowIndex(rowCount: payload.rowCount)).map { row in
      bodyLines.firstIndex { $0.role == .row && ($0.rowIndex ?? -1) >= row }
        ?? max(0, bodyLines.count - 1)
    }

    if bodyLines.count <= bodyCapacity {
      let all =
        Array(displayLines.prefix(fixedTopCount))
        + bodyLines
        + Array(displayLines.suffix(fixedBottomCount))
      return (all, nil, all.count, nil, nil, 0)
    }

    if !showsIndicators {
      let window = visibleTableBodyWindow(
        from: bodyLines, selectedRowIndex: payload.selectedRowIndex,
        lineCapacity: bodyCapacity,
        anchorLine: anchorLine
      )
      let visible =
        Array(displayLines.prefix(fixedTopCount))
        + window.lines
        + Array(displayLines.suffix(fixedBottomCount))
      return (visible, nil, visible.count, nil, nil, 0)
    }

    let anchoredOffset = visibleTableBodyWindow(
      from: bodyLines, selectedRowIndex: payload.selectedRowIndex, lineCapacity: bodyCapacity,
      anchorLine: anchorLine
    ).offset
    let anchoredEnd = min(
      bodyLines.count, SaturatingConversion.adding(anchoredOffset, bodyCapacity))
    let initialHiddenAbove = anchoredOffset > 0
    let initialHiddenBelow = anchoredEnd < bodyLines.count
    let reservedIndicators =
      (initialHiddenAbove ? 1 : 0)
      + (initialHiddenBelow ? 1 : 0)
    let bodyWindowCapacity = max(1, bodyCapacity - reservedIndicators)
    let window = visibleTableBodyWindow(
      from: bodyLines, selectedRowIndex: payload.selectedRowIndex,
      lineCapacity: bodyWindowCapacity,
      anchorLine: anchorLine
    )
    let hiddenAbove = window.offset > 0
    let hiddenBelow = window.offset + window.lines.count < bodyLines.count

    var visibleBody: [TableDisplayLine] = []
    visibleBody.reserveCapacity(min(bodyCapacity, Rasterizer.maximumSurfaceExtent))
    if hiddenAbove {
      visibleBody.append(
        overflowIndicatorLine(
          widths: widths,
          payload: payload,
          symbol: "↑"
        )
      )
    }
    visibleBody.append(contentsOf: window.lines)
    if hiddenBelow, visibleBody.count < bodyCapacity {
      visibleBody.append(
        overflowIndicatorLine(
          widths: widths,
          payload: payload,
          symbol: "↓"
        )
      )
    }

    let visible =
      Array(displayLines.prefix(fixedTopCount))
      + Array(visibleBody.prefix(bodyCapacity))
      + Array(displayLines.suffix(fixedBottomCount))
    return (visible, nil, visible.count, nil, nil, 0)
  }

  private static func viewportBackedVisibleTableLines(
    for payload: TablePayload,
    viewportLineCount: Int,
    geometry: CollectionScrollGeometry,
    showsIndicators: Bool,
    widths: [Int],
    rowHeights: [Int: Int]?,
    hiddenSeparators: Set<Int>,
    rowWindow: Range<Int>?
  ) -> GeneratedTableLines {
    guard viewportLineCount > 0 else {
      return ([], nil, 0, nil, nil, 0)
    }

    var chromePayload = payload
    chromePayload.rows = []
    chromePayload.selectedRowIndex = nil
    chromePayload.isViewportBacked = false
    let chrome = materializedTableLines(for: chromePayload, widths: widths)
    let top = Array(chrome.dropLast())
    let bottom = chrome.last.map { [$0] } ?? []
    guard viewportLineCount > top.count + bottom.count else {
      let clamped = Array(top.prefix(viewportLineCount))
      return (clamped, nil, clamped.count, nil, nil, 0)
    }

    let bodyLineCount = payload.rowCount == 0 ? 0 : payload.rowCount * 2 - 1
    let bodyCapacity = viewportLineCount - top.count - bottom.count
    // The body's cells: a row line is as tall as its hosted row measured, so
    // the rows `rowHeights` knows are taller add their extra cells.
    let bodyCellCount = geometry.displayLineCount
    // A hidden separator keeps its position in the row/separator line model
    // but takes no cell and generates no line.
    func isHiddenSeparator(_ position: Int) -> Bool {
      position % 2 == 1 && hiddenSeparators.contains(position / 2)
    }
    func lineHeight(_ position: Int) -> Int {
      if position % 2 == 0 { return max(1, rowHeights?[position / 2] ?? 1) }
      return isHiddenSeparator(position) ? 0 : 1
    }
    func hiddenSeparatorCount(in positions: Range<Int>) -> Int {
      hiddenSeparators.reduce(0) { $0 + (positions.contains($1 * 2 + 1) ? 1 : 0) }
    }
    guard bodyCellCount > bodyCapacity else {
      // These bounds cover the whole content — the `ScrollView` case, and the
      // only one where windowing is sound: nothing is scrolled out, so no
      // overflow indicators shift the lines and every line's position is its
      // position in the content.
      let totalLineCount = top.count + bodyLineCount + bottom.count
      let allLines = {
        top
          + viewportBackedTableBodyLines(
            positions: 0..<bodyLineCount,
            payload: payload,
            widths: widths,
            hiddenSeparators: hiddenSeparators
          )
          + bottom
      }
      let hiddenTotal = hiddenSeparatorCount(in: 0..<bodyLineCount)
      guard let rowWindow, !rowWindow.isEmpty else {
        return (allLines(), nil, totalLineCount - hiddenTotal, nil, nil, bodyCapacity)
      }

      let windowStart = max(0, rowWindow.lowerBound * 2)
      let windowEnd = min(bodyLineCount, max(0, rowWindow.upperBound * 2))
      guard windowStart < windowEnd, windowEnd - windowStart < bodyLineCount else {
        return (allLines(), nil, totalLineCount - hiddenTotal, nil, nil, bodyCapacity)
      }

      let body = viewportBackedTableBodyLines(
        positions: windowStart..<windowEnd,
        payload: payload,
        widths: widths,
        hiddenSeparators: hiddenSeparators
      )
      // Positions inside the window close up over its hidden separators; the
      // ones before it are already in the first row's geometry line, and the
      // one after the last row is counted with the content after the window.
      var hiddenSoFar = 0
      var bodyPositions: [Int] = []
      for position in windowStart..<windowEnd {
        if isHiddenSeparator(position) {
          hiddenSoFar += 1
        } else {
          bodyPositions.append(top.count + position - hiddenSoFar)
        }
      }
      let lastRow = (windowEnd - 1) / 2
      let hiddenInside = hiddenSeparatorCount(in: windowStart..<(lastRow * 2))
      let hiddenFromWindow = hiddenSeparatorCount(in: windowStart..<bodyLineCount)
      let positions =
        Array(0..<top.count)
        + bodyPositions
        + (bottom.isEmpty ? [] : [top.count + bodyLineCount - hiddenFromWindow])
      return (
        top + body + bottom, positions, totalLineCount - hiddenInside, nil, nil, bodyCapacity
      )
    }

    let selectedRow = geometry.lineRange(
      forRow: min(max(payload.selectedRowIndex ?? 0, 0), max(0, payload.rowCount - 1)))
    /// The line that covers `cell`.
    func position(atCell cell: Int) -> Int {
      let row = geometry.row(atOrBeforeLine: cell)
      return row * 2 + (cell < geometry.lineRange(forRow: row).upperBound ? 0 : 1)
    }
    func firstCell(of position: Int) -> Int {
      let row = geometry.lineRange(forRow: position / 2)
      return position.isMultiple(of: 2) ? row.lowerBound : row.upperBound
    }
    // Centred on the selected row, as far as that leaves its first cells in
    // the window: tall rows before it must not push it out.
    func selectedOffset(capacity: Int) -> Int {
      let centred = position(atCell: max(0, selectedRow.lowerBound - capacity / 2))
      let selectedEnd = SaturatingConversion.adding(
        selectedRow.lowerBound, min(capacity, selectedRow.count))
      if selectedEnd <= SaturatingConversion.adding(firstCell(of: centred), capacity) {
        return centred
      }
      let start = selectedEnd - capacity
      var fitted = position(atCell: start)
      while firstCell(of: fitted) < start { fitted += 1 }
      return fitted
    }
    // A stored anchor pins the top of the body window; without one the window
    // stays centred on the selection, which is what payload-only callers get.
    let anchorRow = payload.scrollAnchor?.rowIndex(rowCount: payload.rowCount)
    let anchorLine = anchorRow.map { rowIndex in
      min(max(0, rowIndex) * 2, max(0, bodyLineCount - 1))
    }
    // The window is measured in cells, so tall rows fill it sooner. With
    // one-cell rows every line is one cell and this is plain line arithmetic.
    func window(capacity: Int) -> (offset: Int, end: Int, maxOffset: Int) {
      // The first line from which the rest of the body fits: the offset that
      // shows the bottom of the table. At least the last line is shown.
      var maxOffset = bodyLineCount
      var tailCells = 0
      while maxOffset > 0,
        SaturatingConversion.adding(tailCells, lineHeight(maxOffset - 1)) <= capacity
      {
        maxOffset -= 1
        tailCells += lineHeight(maxOffset)
      }
      maxOffset = min(maxOffset, max(0, bodyLineCount - 1))
      let offset =
        if let anchorLine {
          min(anchorLine, maxOffset)
        } else {
          min(selectedOffset(capacity: capacity), maxOffset)
        }
      var end = offset
      var cells = 0
      while end < bodyLineCount, SaturatingConversion.adding(cells, lineHeight(end)) <= capacity {
        cells += lineHeight(end)
        end += 1
      }
      return (offset, max(end, min(bodyLineCount, offset + 1)), maxOffset)
    }
    // Publish the first row at the fitted end window so navigation uses the
    // same whole-row endpoint as placement.
    func maximumAnchorRow(_ range: (offset: Int, end: Int, maxOffset: Int)) -> Int? {
      bodyCellCount != bodyLineCount ? (range.maxOffset + 1) / 2 : nil
    }
    func scrollPosition(_ range: (offset: Int, end: Int, maxOffset: Int))
      -> CollectionScrollPosition
    {
      let row = geometry.lineRange(forRow: range.offset / geometry.rowSpan)
      return CollectionScrollPosition(
        cellOffset: range.offset.isMultiple(of: geometry.rowSpan) ? row.lowerBound : row.upperBound,
        isAtStart: range.offset == 0, isAtEnd: range.offset == range.maxOffset)
    }
    // A window whose next row does not fit leaves cells unused. Blank body
    // lines fill them, so the overflow indicator and the closing border stay
    // on the table's last lines instead of floating up under the rows.
    func filled(_ body: [TableDisplayLine], capacity: Int) -> [TableDisplayLine] {
      let used = SaturatingConversion.sum(
        body.lazy.map { $0.rowIndex.map { max(1, rowHeights?[$0] ?? 1) } ?? 1 })
      guard used < capacity else {
        return body
      }
      // A body whose rows saturated past `Int.max` cells (STUI-1333) leaves a
      // capacity no surface can show; lines past the raster's per-axis cap are
      // never drawn, so the fill stops there.
      return body
        + Array(
          repeating: overflowIndicatorLine(widths: widths, payload: payload, symbol: ""),
          count: min(capacity - used, Rasterizer.maximumSurfaceExtent))
    }

    // An overflow line must leave a cell for a row.
    let initial = window(capacity: bodyCapacity)
    let reservedIndicators = min(
      (initial.offset > 0 ? 1 : 0) + (initial.end < bodyLineCount ? 1 : 0), bodyCapacity - 1)
    let bodyWindowCapacity = bodyCapacity - reservedIndicators
    var range = window(capacity: bodyWindowCapacity)
    // Nor must it cut a row that fits the body without it.
    let firstLineHeight = lineHeight(range.offset)
    let cutsFirstLine = bodyWindowCapacity < firstLineHeight && firstLineHeight <= bodyCapacity
    guard showsIndicators, bodyCapacity >= 2, !cutsFirstLine else {
      range = initial
      let visible =
        top
        + filled(
          viewportBackedTableBodyLines(
            positions: range.offset..<range.end,
            payload: payload,
            widths: widths,
            hiddenSeparators: hiddenSeparators
          ),
          capacity: bodyCapacity
        )
        + bottom
      return (
        visible, nil, visible.count, maximumAnchorRow(range), scrollPosition(range), bodyCapacity
      )
    }

    var visibleBody: [TableDisplayLine] = []
    visibleBody.reserveCapacity(min(bodyCapacity, Rasterizer.maximumSurfaceExtent))
    if range.offset > 0 {
      visibleBody.append(
        overflowIndicatorLine(widths: widths, payload: payload, symbol: "↑")
      )
    }
    visibleBody.append(
      contentsOf: viewportBackedTableBodyLines(
        positions: range.offset..<range.end,
        payload: payload,
        widths: widths,
        hiddenSeparators: hiddenSeparators
      )
    )
    let hidesRowsBelow = range.end < bodyLineCount
    visibleBody = filled(visibleBody, capacity: bodyCapacity - (hidesRowsBelow ? 1 : 0))
    if hidesRowsBelow, visibleBody.count < bodyCapacity {
      visibleBody.append(
        overflowIndicatorLine(widths: widths, payload: payload, symbol: "↓")
      )
    }
    let visible = top + Array(visibleBody.prefix(bodyCapacity)) + bottom
    return (
      visible, nil, visible.count, maximumAnchorRow(range), scrollPosition(range),
      bodyWindowCapacity
    )
  }

  private static func viewportBackedTableBodyLines(
    positions: some Sequence<Int>,
    payload: TablePayload,
    widths: [Int],
    hiddenSeparators: Set<Int> = []
  ) -> [TableDisplayLine] {
    let borderStyle = TextStyle(
      foregroundStyle: payload.borderStyle ?? payload.style.borderStyle ?? .semantic(.separator),
      opacity: payload.opacity
    )
    let glyphs = payload.style.borderGlyphs
    return positions.compactMap { position -> TableDisplayLine? in
      if position % 2 == 1 {
        guard !hiddenSeparators.contains(position / 2) else { return nil }
        return TableDisplayLine(
          segments: borderSegments(
            widths: widths,
            glyphs: glyphs,
            position: .middle,
            style: borderStyle
          ),
          backgroundStyle: nil,
          role: .rowSeparator,
          isSelectedRow: false,
          rowIndex: nil
        )
      }

      let rowIndex = position / 2
      let row =
        payload.rows.indices.contains(rowIndex)
        ? payload.rows[rowIndex] : TableRowPayload(cells: [])
      let isSelected = payload.isRowSelected(rowIndex)
      let rowTextStyle = resolvedTableRowTextStyle(
        row: row,
        payload: payload,
        isSelected: isSelected
      )
      let cellSegments = widths.enumerated().map { columnIndex, width in
        let content = columnIndex < row.cells.count ? row.cells[columnIndex].text : ""
        let cellStyle =
          columnIndex < row.cells.count
          ? resolvedTableCellTextStyle(
            cell: row.cells[columnIndex],
            rowStyle: rowTextStyle,
            payload: payload,
            isSelected: isSelected
          )
          : rowTextStyle
        let truncationMode =
          columnIndex < row.cells.count
          ? row.cells[columnIndex].truncationMode ?? .tail
          : .tail
        return TableDisplaySegment(
          content: renderTableCell(
            content,
            width: width,
            alignment: payload.columns[columnIndex].alignment,
            truncationMode: truncationMode
          ),
          style: cellStyle
        )
      }
      return TableDisplayLine(
        segments: rowSegments(
          cells: cellSegments,
          borderStyle: borderStyle,
          glyphs: glyphs
        ),
        backgroundStyle: isSelected
          ? (payload.selectedRowBackgroundStyle ?? row.rowBackgroundStyle)
          : row.rowBackgroundStyle,
        role: .row,
        isSelectedRow: isSelected,
        rowIndex: rowIndex
      )
    }
  }

  private static func materializedTableLines(
    for payload: TablePayload,
    widths: [Int]
  ) -> [TableDisplayLine] {
    let borderStyle = TextStyle(
      foregroundStyle: payload.borderStyle ?? payload.style.borderStyle ?? .semantic(.separator),
      opacity: payload.opacity
    )
    let glyphs = payload.style.borderGlyphs
    var lines: [TableDisplayLine] = [
      .init(
        segments: borderSegments(
          widths: widths,
          glyphs: glyphs,
          position: .top,
          style: borderStyle
        ),
        backgroundStyle: nil,
        role: .topBorder,
        isSelectedRow: false,
        rowIndex: nil
      )
    ]

    if payload.showsHeaders {
      var headerStyle = TextStyle(
        foregroundStyle: payload.style.headerForegroundStyle ?? payload.foregroundStyle
      )
      headerStyle.opacity *= payload.opacity
      lines.append(
        .init(
          segments: rowSegments(
            cells: payload.columns.enumerated().map { index, column in
              .init(
                content: renderTableCell(
                  column.title,
                  width: widths[index],
                  alignment: column.titleAlignment
                ),
                style: headerStyle
              )
            },
            borderStyle: borderStyle,
            glyphs: glyphs
          ),
          backgroundStyle: payload.style.headerBackgroundStyle,
          role: .header,
          isSelectedRow: false,
          rowIndex: nil
        )
      )
      lines.append(
        .init(
          segments: borderSegments(
            widths: widths,
            glyphs: glyphs,
            position: .middle,
            style: borderStyle
          ),
          backgroundStyle: nil,
          role: .headerSeparator,
          isSelectedRow: false,
          rowIndex: nil
        )
      )
    }

    for (index, row) in payload.rows.enumerated() {
      let isSelected = payload.isRowSelected(index)
      let rowTextStyle = resolvedTableRowTextStyle(
        row: row,
        payload: payload,
        isSelected: isSelected
      )
      let cellSegments = widths.enumerated().map { columnIndex, width in
        let content = columnIndex < row.cells.count ? row.cells[columnIndex].text : ""
        let cellStyle =
          columnIndex < row.cells.count
          ? resolvedTableCellTextStyle(
            cell: row.cells[columnIndex],
            rowStyle: rowTextStyle,
            payload: payload,
            isSelected: isSelected
          )
          : rowTextStyle
        let truncationMode =
          columnIndex < row.cells.count
          ? row.cells[columnIndex].truncationMode ?? .tail
          : .tail
        return TableDisplaySegment(
          content: renderTableCell(
            content,
            width: width,
            alignment: payload.columns[columnIndex].alignment,
            truncationMode: truncationMode
          ),
          style: cellStyle
        )
      }

      lines.append(
        .init(
          segments: rowSegments(
            cells: cellSegments,
            borderStyle: borderStyle,
            glyphs: glyphs
          ),
          backgroundStyle: isSelected
            ? (payload.selectedRowBackgroundStyle ?? row.rowBackgroundStyle)
            : row.rowBackgroundStyle,
          role: .row,
          isSelectedRow: isSelected,
          rowIndex: index
        )
      )

      if shouldRenderTableRowSeparator(
        current: row,
        next: payload.rows.dropFirst(index + 1).first
      ) {
        lines.append(
          .init(
            segments: borderSegments(
              widths: widths,
              glyphs: glyphs,
              position: .middle,
              style: borderStyle
            ),
            backgroundStyle: nil,
            role: .rowSeparator,
            isSelectedRow: false,
            rowIndex: nil
          )
        )
      }
    }

    lines.append(
      .init(
        segments: borderSegments(
          widths: widths,
          glyphs: glyphs,
          position: .bottom,
          style: borderStyle
        ),
        backgroundStyle: nil,
        role: .bottomBorder,
        isSelectedRow: false,
        rowIndex: nil
      )
    )

    return lines
  }

  private static func visibleTableBodyWindow(
    from bodyLines: [TableDisplayLine],
    selectedRowIndex: Int?,
    lineCapacity: Int,
    anchorLine: Int? = nil
  ) -> (offset: Int, lines: [TableDisplayLine]) {
    guard lineCapacity > 0 else {
      return (0, [])
    }

    let selectedIndex =
      selectedTableLineIndex(in: bodyLines, rowIndex: selectedRowIndex) ?? 0
    let offset = min(
      max(0, anchorLine ?? (selectedIndex - (lineCapacity / 2))),
      max(0, bodyLines.count - lineCapacity)
    )
    let end = min(bodyLines.count, offset + lineCapacity)
    return (offset, Array(bodyLines[offset..<end]))
  }

  private static func shouldRenderTableRowSeparator(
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

  private static func selectedTableLineIndex(
    in lines: [TableDisplayLine], rowIndex: Int?
  ) -> Int? {
    guard let rowIndex else { return nil }
    return lines.firstIndex { $0.rowIndex == rowIndex }
  }
}
