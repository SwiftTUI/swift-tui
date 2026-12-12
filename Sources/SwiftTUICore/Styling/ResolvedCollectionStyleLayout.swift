import Synchronization

/// Instrumentation (the F118 probe pattern): counts how many times a
/// list's visible layout is DERIVED, as opposed to consumed from the measured
/// product. Register item D19 is exactly this count being one per phase.
///
/// Armed by ``FeatureGate/collectionProbes`` (`SWIFTTUI_COLLECTION_PROBES`):
/// always on in DEBUG, opt-in in release. The run loop resets it at each frame
/// head and samples it at commit into the `list_layout_derivations` column of
/// `frames.tsv`.
///
/// Unlike its sibling ``IndexedChildRealizationProbe`` this probe is not
/// main-actor isolated — list layout derivation runs on the frame-tail worker —
/// so the armed latch lives inside the same `Mutex` as the counter. Folding it
/// in costs nothing: a call already takes that lock, and the probe fires once
/// per derivation rather than once per row.
package enum ListLayoutDerivationProbe {
  private struct State {
    var isArmed: Bool
    var derivationCount: Int
  }

  private static let state = Mutex(
    State(
      isArmed: FeatureGate.collectionProbes.initialIsEnabled(),
      derivationCount: 0
    )
  )

  /// Whether the probe counts. Settable so a test can measure the disarmed
  /// path (DEBUG defaults armed, so an unarmed assertion has no other way to
  /// reach that state).
  package static var isArmed: Bool {
    get { state.withLock { $0.isArmed } }
    set { state.withLock { $0.isArmed = newValue } }
  }

  /// Derivations since the last ``reset()``. Always readable — the existing
  /// DEBUG suites assert on it directly and arming is additive to them.
  package static var derivationCount: Int {
    state.withLock { $0.derivationCount }
  }

  /// The same count, or `nil` when the probe is disarmed — the read the
  /// per-frame diagnostics sample takes. See
  /// ``IndexedChildRealizationProbe/realizedChildCountIfArmed`` for why the
  /// disarmed case must not collapse to zero.
  package static var derivationCountIfArmed: Int? {
    state.withLock { $0.isArmed ? $0.derivationCount : nil }
  }

  package static func recordDerivation() {
    state.withLock {
      guard $0.isArmed else {
        return
      }
      $0.derivationCount += 1
    }
  }

  package static func reset() {
    state.withLock { $0.derivationCount = 0 }
  }
}

/// The resolved display-line window of a list, and the line arithmetic it was
/// derived from.
///
/// Display line 0 is row 0: chrome border rows are layout-bearing content
/// insets outside the scrollable stream, never lines of the stream itself.
package struct ListLineWindow: Equatable, Sendable {
  /// The first visible display line.
  package var offset: Int
  /// How many display lines the viewport shows, after reserving the two
  /// overflow-indicator lines when they apply.
  package var visibleLineCount: Int
  /// The list's total display-line count.
  package var displayLineCount: Int
  /// Display lines per row: 2 when the style draws row separators.
  package var rowSpan: Int

  package var end: Int {
    min(displayLineCount, SaturatingConversion.adding(offset, visibleLineCount))
  }
}

extension ResolvedListStyle {
  /// Display lines one row of a viewport-backed list occupies.
  package var listRowDisplaySpan: Int {
    showsRowSeparators ? 2 : 1
  }

  /// Whether the list paints a box around each section.
  package var boxesEachSection: Bool {
    container != nil && chromeScope == .eachSection
  }

  /// Whether the list draws a line for `sectionBreak` between two sections. A
  /// list that boxes its sections draws none: the borders part them.
  package func drawsSectionSeparator(for sectionBreak: ListItemPayload) -> Bool {
    !boxesEachSection && showsSectionSeparators && listSectionSeparatorIsVisible(sectionBreak)
  }

  /// The display-line window a viewport-backed list shows.
  ///
  /// This is the single place the window offset is derived: the draw-side line
  /// builder and the input-side scroll currency both call it, so "where am I
  /// looking" has one definition instead of one per phase. When rows are known
  /// to be taller than one cell the line builder fits the window by cell
  /// instead, and publishes the anchor row that shows the last row so the
  /// currency's clamp agrees with what it drew.
  ///
  /// `anchorRowIndex` is the stored scroll currency. When it is `nil` the
  /// offset falls back to the historical selection-centred derivation, which
  /// keeps payload-only callers byte-identical.
  package func viewportBackedListWindow(
    itemCount: Int,
    selectedRowIndex: Int?,
    anchorRowIndex: Int?,
    showsIndicators: Bool,
    viewportLineCount: Int
  ) -> ListLineWindow {
    let rowSpan = listRowDisplaySpan
    let displayLineCount = itemCount <= 0 ? 0 : itemCount * rowSpan - (rowSpan - 1)
    let visibleLineCount =
      displayLineCount > viewportLineCount && showsIndicators && viewportLineCount >= 3
      ? max(1, viewportLineCount - 2)
      : viewportLineCount
    let maxOffset = max(0, displayLineCount - visibleLineCount)
    let offset: Int
    if let anchorRowIndex {
      let anchorRow = min(max(0, anchorRowIndex), max(0, itemCount - 1))
      offset = min(max(0, anchorRow * rowSpan), maxOffset)
    } else {
      let selectedRow = min(max(selectedRowIndex ?? 0, 0), max(0, itemCount - 1))
      let selectedLine = selectedRow * rowSpan
      offset = min(max(0, selectedLine - (visibleLineCount / 2)), maxOffset)
    }

    return ListLineWindow(
      offset: offset,
      visibleLineCount: visibleLineCount,
      displayLineCount: displayLineCount,
      rowSpan: rowSpan
    )
  }

  /// The visible display lines for `payload` inside `bounds`, with each line's
  /// height and content-relative `yOffset` resolved.
  ///
  /// `rowHeights` maps a row index to the cells its hosted child measured.
  /// Absent (payload-only callers, and any row not in the map) a row is one
  /// cell tall — the historical model, so those callers are unaffected.
  /// Supplying it is what makes measure, place, draw, and semantics agree on
  /// where a tall row's chrome goes (register item D19).
  /// `itemSizes` carries eager child measurements by payload item index, so
  /// authored headers and footers contribute their measured cells too.
  /// `rowWindow` bounds line GENERATION to a band of rows, for the case where
  /// `bounds` is not the viewport: inside a `ScrollView` a hosted collection is
  /// laid out against its own full content height, so asking for "the visible
  /// lines" over those bounds builds one display line per row of the whole
  /// dataset even though only a window of rows was ever realized. Passing the
  /// measured window keeps the line array O(window); the skipped rows still
  /// occupy their cells, arithmetically: one each, or the height `rowHeights`
  /// retained for a row known to be taller.
  package func visibleListLayout(
    for payload: ListPayload,
    in bounds: CellRect,
    rowHeights: [Int: Int]? = nil,
    hiddenSeparators: Set<Int> = [],
    itemSizes: [ChildAllocation] = [],
    rowWindow: Range<Int>? = nil
  ) -> ListVisibleLayout {
    ListLayoutDerivationProbe.recordDerivation()
    let contentBounds = listContentBounds(in: bounds)
    let geometry = CollectionScrollGeometry(
      rowCount: payload.rowCount, rowSpan: listRowDisplaySpan, rowHeights: rowHeights ?? [:],
      hiddenSeparators: payload.itemsWithoutSeparator(hiddenByRows: hiddenSeparators),
      places: payload.sectionItems?.places)
    let usesPosition =
      payload.scrollAnchor?.requiresCellWindow == true
      && (!payload.isViewportBacked || geometry.displayLineCount > contentBounds.size.height)
    if contentBounds.size.height > 0,
      usesPosition || !hiddenSeparators.isEmpty || payload.sectionItems != nil
    {
      return positionedListLayout(
        for: payload, in: contentBounds, geometry: geometry,
        rowHeights: rowHeights, itemSizes: itemSizes, rowWindow: rowWindow)
    }
    let generated = visibleListLines(
      for: payload,
      viewportLineCount: contentBounds.size.height,
      geometry: geometry,
      rowHeights: rowHeights,
      itemSizes: itemSizes,
      rowWindow: rowWindow
    )
    var lines = generated.lines
    // A windowed generation covers only the realized rows, so the known-tall
    // rows before and after it add their extra cells arithmetically.
    let windowRows = generated.isWindowed ? lines.compactMap(\.rowIndex) : []
    let extraBefore =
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
    var cursor = SaturatingConversion.adding(generated.firstLinePosition, extraBefore)
    for index in lines.indices {
      let height = listLineHeight(
        lines[index], rowHeights: rowHeights, itemSizes: itemSizes)
      lines[index].height = height
      lines[index].yOffset = cursor
      cursor = SaturatingConversion.adding(cursor, height)
    }
    let totalContentHeight = SaturatingConversion.sum([
      cursor, generated.trailingLineCount, extraAfter,
    ])

    var layout = ListVisibleLayout(
      contentBounds: contentBounds,
      lines: lines,
      sectionChromeBounds: sectionChromeBounds(
        for: payload,
        lines: lines,
        in: contentBounds,
        geometry: geometry,
        totalContentHeight: totalContentHeight,
        isWindowed: generated.isWindowed
      ),
      totalContentHeight: totalContentHeight
    )
    // Row extents and the visible interval use dataset-body cells. A realized
    // window only bounds generation; it does not move the viewport itself.
    let navigation: CollectionScrollLayout?
    if payload.isViewportBacked {
      let showsIndicatorLines =
        geometry.displayLineCount > contentBounds.size.height
        && payload.showsIndicators && contentBounds.size.height >= 3
      let capacity = max(0, contentBounds.size.height - (showsIndicatorLines ? 2 : 0))
      let offset: Int
      if let position = generated.scrollPosition {
        offset = position.cellOffset
      } else if geometry.displayLineCount <= contentBounds.size.height {
        offset = 0
      } else {
        let window = viewportBackedListWindow(
          itemCount: payload.rowCount,
          selectedRowIndex: payload.selectedRowIndex,
          anchorRowIndex: payload.scrollAnchor?.rowIndex(rowCount: payload.rowCount),
          showsIndicators: payload.showsIndicators,
          viewportLineCount: contentBounds.size.height
        )
        let row = geometry.lineRange(forRow: window.offset / listRowDisplaySpan)
        offset = window.offset.isMultiple(of: listRowDisplaySpan) ? row.lowerBound : row.upperBound
      }
      // Inside a ScrollView the bounds are the whole body and only the rows
      // the enclosing viewport declares were generated; the band sizes from them.
      let realizedRows = windowRows.min().flatMap { first in
        windowRows.max().map { first..<($0 + 1) }
      }
      navigation = CollectionScrollLayout(
        geometry: geometry,
        visibleLines: offset..<SaturatingConversion.adding(offset, capacity),
        anchor: payload.scrollAnchor,
        realizedRows: realizedRows)
    } else {
      navigation = generated.navigation
    }
    layout.scrollMetadata = CollectionScrollLayoutMetadata(
      maximumAnchorRow: generated.maximumAnchorRow,
      position: generated.scrollPosition,
      navigation: navigation
    )
    return layout
  }

  /// Explicit cell positioning can start inside a row. Preserve that row's
  /// measured origin and clip it, instead of rounding the requested line away.
  private func positionedListLayout(
    for payload: ListPayload, in bounds: CellRect,
    geometry estimatedGeometry: CollectionScrollGeometry,
    rowHeights: [Int: Int]?, itemSizes: [ChildAllocation], rowWindow: Range<Int>?
  ) -> ListVisibleLayout {
    var geometry = estimatedGeometry
    var body: [ListDisplayLine] = []
    if !payload.isViewportBacked {
      body = materializedListLines(for: payload)
      var cursor = 0
      var ranges: [Range<Int>] = []
      for index in body.indices {
        body[index].height = listLineHeight(
          body[index], rowHeights: rowHeights, itemSizes: itemSizes)
        body[index].yOffset = cursor
        let next = SaturatingConversion.adding(cursor, body[index].height)
        if body[index].rowIndex != nil { ranges.append(cursor..<next) }
        cursor = next
      }
      geometry = .init(rowRanges: ranges, displayLineCount: cursor)
    }
    let indicators =
      payload.showsIndicators && geometry.displayLineCount > bounds.size.height
      && bounds.size.height >= 3
    let capacity = bounds.size.height - (indicators ? 2 : 0)
    // A window between two edges shows whole lines of a list with sections, as
    // it does when the list resolved all of its rows.
    let wholeLines =
      payload.sectionItems == nil || payload.scrollAnchor?.requiresCellWindow == true
      ? nil
      : sectionedListWindow(
        in: geometry, anchor: payload.scrollAnchor, selectedRowIndex: payload.selectedRowIndex,
        showsIndicators: payload.showsIndicators, viewportLineCount: bounds.size.height)
    let offset =
      wholeLines?.offset
      ?? positionedListOffset(for: payload, in: geometry, capacity: capacity)
    let band = geometry.displayLineCount <= bounds.size.height ? rowWindow : nil
    let end = SaturatingConversion.adding(offset, capacity)
    if payload.isViewportBacked {
      body = windowedListLines(for: payload, in: geometry, lines: offset..<end, band: band)
    }
    var lines = body.filter {
      $0.yOffset < end && SaturatingConversion.adding($0.yOffset, $0.height) > offset
    }
    var showsLastLine = end >= geometry.displayLineCount
    if wholeLines != nil {
      dropPartialLastLine(of: &lines, endingAt: end, capacity: capacity)
      showsLastLine =
        lines.last.map { SaturatingConversion.adding($0.yOffset, $0.height) }
        ?? 0 >= geometry.displayLineCount
    }
    for index in lines.indices {
      lines[index].yOffset = SaturatingConversion.adding(
        SaturatingConversion.subtracting(lines[index].yOffset, offset), indicators ? 1 : 0)
    }
    if indicators {
      let style = TextStyle(foregroundStyle: .semantic(.separator), opacity: payload.opacity)
      lines.insert(
        .init(
          kind: .text(offset == 0 ? "" : "↑", style), isHeader: true,
          rowIndex: nil, yOffset: 0), at: 0)
      lines.append(
        .init(
          kind: .text(showsLastLine ? "" : "↓", style),
          isHeader: true, rowIndex: nil, yOffset: bounds.size.height - 1))
    }
    var layout = ListVisibleLayout(
      contentBounds: bounds, lines: lines,
      sectionChromeBounds: sectionChromeBounds(
        for: payload, lines: lines, in: bounds, geometry: geometry,
        totalContentHeight: min(bounds.size.height, geometry.displayLineCount),
        isWindowed: band != nil),
      totalContentHeight: min(bounds.size.height, geometry.displayLineCount))
    layout.scrollMetadata = .init(
      maximumAnchorRow: wholeLines.map { geometry.row(atOrAfterLine: $0.lastOffset) }
        ?? geometry.maxAnchorRow(viewportLineCount: capacity),
      position: .init(
        cellOffset: offset, isAtStart: offset == 0,
        isAtEnd: wholeLines.map { offset == $0.lastOffset } ?? showsLastLine),
      navigation: .init(
        geometry: geometry, visibleLines: offset..<end, anchor: payload.scrollAnchor,
        realizedRows: band.map { payload.sectionItems?.places.rows(inItems: $0) ?? $0 }),
      bodyStart: indicators ? 1 : 0)
    return layout
  }

  private func positionedListOffset(
    for payload: ListPayload, in geometry: CollectionScrollGeometry, capacity: Int
  ) -> Int {
    if let offset = geometry.positionedOffset(for: payload.scrollAnchor, capacity: capacity) {
      return offset
    }
    let target =
      payload.scrollAnchor.map {
        geometry.line(forRow: $0.rowIndex(rowCount: geometry.rowCount))
      } ?? max(0, geometry.line(forRow: payload.selectedRowIndex ?? 0) - capacity / 2)
    return min(target, max(0, geometry.displayLineCount - capacity))
  }

  /// The lines of a viewport-backed list from the first line of `lines` on,
  /// and in `band` when there is one, with the lines that `geometry` gives
  /// each item.
  private func windowedListLines(
    for payload: ListPayload, in geometry: CollectionScrollGeometry, lines: Range<Int>,
    band: Range<Int>?
  ) -> [ListDisplayLine] {
    let items = geometry.items
    guard items.rowCount > 0 else { return [] }
    var body: [ListDisplayLine] = []
    func append(at position: Int, lines range: Range<Int>) {
      var line = viewportBackedListLine(
        at: position, payload: payload, usesSectionChrome: boxesEachSection,
        rowSpan: items.rowSpan)
      line.height = range.count
      line.yOffset = range.lowerBound
      body.append(line)
    }
    let itemsEnd = band?.upperBound ?? items.rowCount
    var item = max(items.row(atOrBeforeLine: lines.lowerBound), band?.lowerBound ?? 0)
    while item < itemsEnd, items.line(forRow: item) < lines.upperBound {
      let range = items.lineRange(forRow: item)
      append(at: item * items.rowSpan, lines: range)
      if items.rowSpan > 1, item + 1 < items.rowCount,
        items.line(forRow: item + 1) > range.upperBound
      {
        append(
          at: item * items.rowSpan + 1,
          lines: range.upperBound..<SaturatingConversion.adding(range.upperBound, 1))
      }
      item += 1
    }
    return body
  }

  /// Leaves a last line that does not fit for the next scroll step. The only
  /// line shows its first cells, and so does section chrome that no viewport
  /// of this height can show whole.
  private func dropPartialLastLine(
    of lines: inout [ListDisplayLine], endingAt end: Int, capacity: Int
  ) {
    guard lines.count > 1, let last = lines.last,
      SaturatingConversion.adding(last.yOffset, last.height) > end,
      last.rowIndex != nil || last.height <= capacity
    else { return }
    lines.removeLast()
  }

  /// The window of whole lines that a list with sections shows: its first
  /// line, the first line of the last such window, and its height without the
  /// overflow indicators.
  ///
  /// Without an anchor the window is around the selected row, or else around
  /// the first one.
  package func sectionedListWindow(
    in geometry: CollectionScrollGeometry, anchor: CollectionScrollAnchor?,
    selectedRowIndex: Int?, showsIndicators: Bool, viewportLineCount: Int
  ) -> (offset: Int, lastOffset: Int, visibleLineCount: Int) {
    guard geometry.displayLineCount > viewportLineCount else { return (0, 0, viewportLineCount) }
    let capacity =
      showsIndicators && viewportLineCount >= 3 ? viewportLineCount - 2 : viewportLineCount
    let items = geometry.items
    /// The first line at or after `line` that starts an item or a separator.
    func lineStart(atOrAfter line: Int) -> Int {
      let range = items.lineRange(forRow: items.row(atOrBeforeLine: line))
      if line <= range.lowerBound || line >= range.upperBound { return line }
      return range.upperBound < items.displayLineCount ? range.upperBound : range.lowerBound
    }
    func lineStart(atOrBefore line: Int) -> Int {
      let range = items.lineRange(forRow: items.row(atOrBeforeLine: line))
      return line >= range.upperBound ? line : range.lowerBound
    }
    let lastOffset = lineStart(atOrAfter: geometry.displayLineCount - capacity)
    func window(from offset: Int) -> (offset: Int, lastOffset: Int, visibleLineCount: Int) {
      (min(offset, lastOffset), lastOffset, capacity)
    }
    switch anchor {
    case .start: return window(from: 0)
    case .end: return window(from: lastOffset)
    case .row(let row), .position(let row, _): return window(from: geometry.line(forRow: row))
    case nil: break
    }
    guard geometry.rowCount > 0 else { return window(from: 0) }
    let selectedRow = selectedRowIndex.flatMap { (0..<geometry.rowCount).contains($0) ? $0 : nil }
    let selected = geometry.lineRange(forRow: selectedRow ?? 0)
    let centred = lineStart(atOrBefore: max(0, selected.lowerBound - capacity / 2))
    let selectedEnd = SaturatingConversion.adding(
      selected.lowerBound, min(capacity, selected.count))
    if selectedEnd <= SaturatingConversion.adding(centred, capacity) {
      return window(from: centred)
    }
    // A tall header that the centred window would start with can push the
    // selected row out of it.
    return window(from: lineStart(atOrAfter: max(0, selectedEnd - capacity)))
  }

  package func listChromeBounds(
    for layout: ListVisibleLayout,
    in bounds: CellRect
  ) -> [CellRect] {
    guard container != nil else {
      return []
    }

    switch chromeScope {
    case .wholeList:
      return [bounds]
    case .eachSection:
      return layout.sectionChromeBounds
    }
  }

  package func measuredListIdealSize(
    for payload: ListPayload
  ) -> CellSize {
    if payload.isViewportBacked {
      let horizontalInset = contentInsets.horizontal
      let verticalInset = contentInsets.vertical
      let rowCount = payload.rowCount
      let markerWidth = payload.showsSelectionMarker && rowCount > 0 ? 2 : 0
      let lineCount = CollectionScrollGeometry(
        rowCount: rowCount, rowSpan: listRowDisplaySpan,
        hiddenSeparators: payload.itemsWithoutSeparator(hiddenByRows: []),
        places: payload.sectionItems?.places
      ).displayLineCount
      return CellSize(
        width: SaturatingConversion.adding(markerWidth, horizontalInset),
        height: SaturatingConversion.adding(lineCount, verticalInset)
      )
    }
    let horizontalInset = contentInsets.horizontal
    let perSectionVerticalInset = contentInsets.vertical
    let usesSectionChrome = container != nil && chromeScope == .eachSection
    let lineMetrics = payload.items.enumerated().reduce(
      into: (width: 0, height: 0, rowIndex: 0, sectionCount: 0, sectionHasContent: false)
    ) { partial, element in
      let (index, item) = element
      switch item.kind {
      case .header, .footer:
        partial.width = max(
          partial.width, layoutText(for: item.text, width: nil).size.width)
        partial.height += 1
        partial.sectionHasContent = true
      case .row:
        let prefix =
          if payload.showsSelectionMarker {
            partial.rowIndex == payload.selectedRowIndex ? "> " : "  "
          } else {
            ""
          }
        partial.width = max(
          partial.width,
          layoutText(for: prefix + item.text, width: nil).size.width
        )
        partial.height += 1
        partial.sectionHasContent = true
        if showsRowSeparators,
          listRowSeparatorIsVisible(
            current: item,
            next: payload.items.dropFirst(index + 1).first
          )
        {
          partial.width = max(partial.width, 1)
          partial.height += 1
        }
        partial.rowIndex += 1
      case .sectionBreak:
        if usesSectionChrome {
          if partial.sectionHasContent {
            partial.sectionCount += 1
            partial.sectionHasContent = false
          }
          return
        }
        if showsSectionSeparators, listSectionSeparatorIsVisible(item) {
          partial.height += 1
          partial.width = max(partial.width, 1)
        }
      }
    }
    let sectionCount =
      if usesSectionChrome {
        lineMetrics.sectionCount + (lineMetrics.sectionHasContent ? 1 : 0)
      } else {
        0
      }
    let verticalInset =
      if usesSectionChrome {
        SaturatingConversion.multiplying(max(1, sectionCount), perSectionVerticalInset)
      } else {
        perSectionVerticalInset
      }

    return CellSize(
      width: SaturatingConversion.adding(lineMetrics.width, horizontalInset),
      height: SaturatingConversion.adding(lineMetrics.height, verticalInset)
    )
  }

  /// The rect a list lays its display lines into: its bounds minus the
  /// style's content insets. Serves both payload paths — the materialized
  /// line model shares the same O(1) band arithmetic.
  ///
  /// Scroll routing publishes this as the collection's viewport instead of the
  /// node's full bounds. The difference is the container chrome and content
  /// insets — the cells that the node occupies but never draws rows
  /// into. Publishing the full bounds makes every scroll consumer believe that
  /// many more rows are visible than are drawn, so reveal-shaped decisions
  /// fire while the target is still on screen — and, with the border rows now
  /// layout-bearing, the anchor arithmetic pins a top row the real window
  /// never shows.
  ///
  /// The overflow-indicator lines are deliberately NOT subtracted here: they
  /// live inside this rect, and the consumers that care re-derive them through
  /// ``viewportBackedListWindow(itemCount:selectedRowIndex:anchorRowIndex:showsIndicators:viewportLineCount:)``,
  /// which takes exactly this height as its input.
  package func viewportBackedListContentBounds(
    for payload: ListPayload,
    in bounds: CellRect
  ) -> CellRect? {
    listContentBounds(in: bounds)
  }

  /// The cells a list's display lines are laid into for `bounds`.
  package func listContentHeight(
    in bounds: CellRect
  ) -> Int {
    listContentBounds(in: bounds).size.height
  }

  private func listContentBounds(
    in bounds: CellRect
  ) -> CellRect {
    // Vertical insets are layout-bearing for every chrome scope, matching the
    // horizontal axis and `measuredListIdealSize` (which reserves them on
    // both payload paths). `eachSection` styles used to zero them and model
    // the border rows as scrollable spacer lines instead — so an overflowing
    // list slid a real row under the stroked box (only one spacer fits in a
    // contiguous window) and the row erased the border's horizontal run.
    CellRect(
      origin: .init(
        x: SaturatingConversion.adding(bounds.origin.x, contentInsets.leading),
        y: SaturatingConversion.adding(bounds.origin.y, contentInsets.top)
      ),
      size: .init(
        width: max(
          0,
          SaturatingConversion.subtracting(
            SaturatingConversion.subtracting(bounds.size.width, contentInsets.leading),
            contentInsets.trailing)),
        height: max(
          0,
          SaturatingConversion.subtracting(
            SaturatingConversion.subtracting(bounds.size.height, contentInsets.top),
            contentInsets.bottom))
      )
    )
  }

  /// Generated lines, plus what the caller needs to place them inside content
  /// they do not fully cover: the content-relative line position the first
  /// generated line sits at, and how many one-cell lines follow the last one.
  /// Both are zero unless `rowWindow` bounded the generation.
  private typealias GeneratedListLines = (
    lines: [ListDisplayLine],
    firstLinePosition: Int,
    trailingLineCount: Int,
    isWindowed: Bool,
    maximumAnchorRow: Int?,
    scrollPosition: CollectionScrollPosition?,
    navigation: CollectionScrollLayout?
  )

  private func visibleListLines(
    for payload: ListPayload,
    viewportLineCount: Int,
    geometry: CollectionScrollGeometry,
    rowHeights: [Int: Int]?,
    itemSizes: [ChildAllocation],
    rowWindow: Range<Int>?
  ) -> GeneratedListLines {
    if payload.isViewportBacked {
      return viewportBackedVisibleListLines(
        for: payload,
        viewportLineCount: viewportLineCount,
        geometry: geometry,
        rowHeights: rowHeights,
        rowWindow: rowWindow
      )
    }
    return materializedVisibleListLines(
      for: payload,
      viewportLineCount: viewportLineCount,
      rowHeights: rowHeights,
      itemSizes: itemSizes
    )
  }

  private func listLineHeight(
    _ line: ListDisplayLine,
    rowHeights: [Int: Int]?,
    itemSizes: [ChildAllocation]
  ) -> Int {
    // Item indices include authored headers and footers; selectable row indices
    // do not. Generated separators have no measured child and remain one cell.
    if case .separator = line.kind {
      return 1
    }
    if let itemIndex = line.itemIndex,
      itemSizes.indices.contains(itemIndex)
    {
      return max(1, itemSizes[itemIndex].size.height)
    }
    return line.rowIndex.flatMap { rowHeights?[$0] }.map { max(1, $0) } ?? 1
  }

  private func materializedVisibleListLines(
    for payload: ListPayload,
    viewportLineCount: Int,
    rowHeights: [Int: Int]?,
    itemSizes: [ChildAllocation]
  ) -> GeneratedListLines {
    var displayLines = materializedListLines(for: payload)
    return windowMaterializedListLines(
      &displayLines,
      for: payload,
      viewportLineCount: viewportLineCount,
      rowHeights: rowHeights,
      itemSizes: itemSizes
    )
  }

  /// Materializing lines and windowing them each reserve a large -Onone
  /// frame. Keep those frames sequential: nesting them exhausted the 256 KiB
  /// headroom thread on Windows when a custom layout measured a hosted list.
  /// The inout array preserves the materialization's unique storage.
  @inline(never)
  private func windowMaterializedListLines(
    _ displayLines: inout [ListDisplayLine],
    for payload: ListPayload,
    viewportLineCount: Int,
    rowHeights: [Int: Int]?,
    itemSizes: [ChildAllocation]
  ) -> GeneratedListLines {
    var cursor = 0
    var rowRanges: [Range<Int>] = []
    for index in displayLines.indices {
      let height = listLineHeight(
        displayLines[index], rowHeights: rowHeights, itemSizes: itemSizes)
      displayLines[index].height = height
      displayLines[index].yOffset = cursor
      let next = SaturatingConversion.adding(cursor, height)
      if displayLines[index].rowIndex != nil {
        rowRanges.append(cursor..<next)
      }
      cursor = next
    }
    let geometry = CollectionScrollGeometry(rowRanges: rowRanges, displayLineCount: cursor)
    guard viewportLineCount > 0, !displayLines.isEmpty else {
      let navigation = CollectionScrollLayout(
        geometry: geometry, visibleLines: 0..<0, anchor: payload.scrollAnchor)
      return ([], 0, 0, false, nil, nil, navigation)
    }
    let showsIndicatorLines =
      cursor > viewportLineCount
      && payload.showsIndicators && viewportLineCount >= 3
    let capacity = showsIndicatorLines ? max(1, viewportLineCount - 2) : viewportLineCount
    var maxOffset = displayLines.count
    var tailCells = 0
    while maxOffset > 0,
      SaturatingConversion.adding(tailCells, displayLines[maxOffset - 1].height) <= capacity
    {
      maxOffset -= 1
      tailCells += displayLines[maxOffset].height
    }
    maxOffset = min(maxOffset, displayLines.count - 1)
    let offset: Int
    if cursor <= viewportLineCount {
      offset = 0
    } else if let anchor = payload.scrollAnchor {
      // Start and end include section-only cells. A row anchor targets that
      // row's measured position, even when a header precedes the first row.
      switch anchor {
      case .start:
        offset = 0
      case .row(let rowIndex), .position(let rowIndex, _):
        let anchorLine =
          displayLines.firstIndex { $0.rowIndex == max(0, rowIndex) }
          ?? displayLines.count - 1
        offset = min(anchorLine, maxOffset)
      case .end:
        offset = maxOffset
      }
    } else if let selectedLine = selectedListLineIndex(
      in: displayLines, selectedRowIndex: payload.selectedRowIndex)
    {
      let selectedCell = displayLines[selectedLine].yOffset
      let startCell = max(0, selectedCell - capacity / 2)
      let centredLine = displayLines.lastIndex { $0.yOffset <= startCell } ?? 0
      let selectedHeight = min(capacity, displayLines[selectedLine].height)
      let selectedEnd = SaturatingConversion.adding(selectedCell, selectedHeight)
      let centredEnd = SaturatingConversion.adding(displayLines[centredLine].yOffset, capacity)
      if selectedEnd <= centredEnd {
        offset = min(centredLine, maxOffset)
      } else {
        // Rounding the centred start into a tall header can hide the selected
        // row. Keep preceding lines only when the measured row still fits.
        let fittedLine =
          displayLines.firstIndex { $0.yOffset >= selectedEnd - capacity }
          ?? selectedLine
        offset = min(fittedLine, maxOffset)
      }
    } else {
      offset = 0
    }
    var end = offset
    var cells = 0
    while end < displayLines.count,
      SaturatingConversion.adding(cells, displayLines[end].height) <= capacity
    {
      cells += displayLines[end].height
      end += 1
    }
    if end == offset {
      // An oversized row still places its first cells inside the viewport.
      cells = displayLines[offset].height
      end = offset + 1
    } else if end < displayLines.count, cells < capacity,
      displayLines[end].rowIndex == nil, displayLines[end].height > capacity
    {
      // Section chrome taller than a viewport can never fit as a whole.
      // Show its leading cells after the final row rather than leaving an
      // artificial blank gap before the end-positioned footer window.
      cells = SaturatingConversion.adding(cells, displayLines[end].height)
      end += 1
    }
    var visible = Array(displayLines[offset..<end])
    let cellOffset = displayLines[offset].yOffset
    let maximumAnchorRow = geometry.row(atOrAfterLine: displayLines[maxOffset].yOffset)
    let position = CollectionScrollPosition(
      cellOffset: cellOffset, isAtStart: offset == 0, isAtEnd: offset == maxOffset)
    let navigation = CollectionScrollLayout(
      geometry: geometry,
      visibleLines: cellOffset..<SaturatingConversion.adding(cellOffset, capacity),
      anchor: payload.scrollAnchor)
    if showsIndicatorLines {
      let style = TextStyle(foregroundStyle: .semantic(.separator), opacity: payload.opacity)
      func indicator(_ symbol: String) -> ListDisplayLine {
        ListDisplayLine(kind: .text(symbol, style), isHeader: true, rowIndex: nil)
      }
      // A list laid out at a saturated content height (STUI-1333) has a
      // capacity no surface shows; fill lines past the raster's per-axis cap
      // are never drawn.
      visible.append(
        contentsOf: Array(
          repeating: indicator(""),
          count: min(max(0, capacity - cells), Rasterizer.maximumSurfaceExtent)))
      visible.insert(indicator(offset == 0 ? "" : "↑"), at: 0)
      visible.append(indicator(end >= displayLines.count ? "" : "↓"))
    }
    return (visible, 0, 0, false, maximumAnchorRow, position, navigation)
  }

  private func viewportBackedVisibleListLines(
    for payload: ListPayload,
    viewportLineCount: Int,
    geometry: CollectionScrollGeometry,
    rowHeights: [Int: Int]?,
    rowWindow: Range<Int>?
  ) -> GeneratedListLines {
    guard viewportLineCount > 0, payload.rowCount > 0 else {
      return ([], 0, 0, false, nil, nil, nil)
    }

    let usesSectionChrome = container != nil && chromeScope == .eachSection
    let window = viewportBackedListWindow(
      itemCount: payload.rowCount,
      selectedRowIndex: payload.selectedRowIndex,
      anchorRowIndex: payload.scrollAnchor?.rowIndex(rowCount: payload.rowCount),
      showsIndicators: payload.showsIndicators,
      viewportLineCount: viewportLineCount
    )
    let rowSpan = window.rowSpan
    let displayLineCount = window.displayLineCount
    var offset = window.offset
    var end = window.end
    // Bound generation to the rows that were actually realized — but ONLY when
    // these bounds cover the whole content, which is the `ScrollView` case the
    // window exists for. That condition is what makes a windowed line's
    // `yOffset` mean the same thing as an unwindowed one's: with the content
    // fully covered, `offset` is 0 and no overflow indicators are inserted, so
    // a line's offset is its position in the content. Where the bounds really
    // are a viewport, offsets are viewport-relative and windowing them would
    // shift every row.
    var isWindowed = false
    if let rowWindow, !rowWindow.isEmpty, viewportLineCount >= displayLineCount {
      let windowStart = max(offset, rowWindow.lowerBound * rowSpan)
      let windowEnd = min(end, rowWindow.upperBound * rowSpan)
      if windowStart < windowEnd, windowEnd - windowStart < end - offset {
        offset = windowStart
        end = windowEnd
        isWindowed = true
      }
    }
    var visible = (offset..<end).map { position in
      viewportBackedListLine(
        at: position,
        payload: payload,
        usesSectionChrome: usesSectionChrome,
        rowSpan: rowSpan
      )
    }

    if isWindowed {
      // No overflow indicators: a windowed generation only happens when the
      // bounds cover the whole content, where nothing is hidden to indicate.
      return (visible, offset, max(0, displayLineCount - end), true, nil, nil, nil)
    }

    if geometry.displayLineCount > displayLineCount {
      return heightAwareViewportListLines(
        for: payload,
        window: window,
        viewportLineCount: viewportLineCount,
        geometry: geometry,
        rowHeights: rowHeights ?? [:],
        usesSectionChrome: usesSectionChrome
      )
    }

    guard displayLineCount > viewportLineCount,
      payload.showsIndicators,
      viewportLineCount >= 3
    else {
      return (visible, 0, 0, false, nil, nil, nil)
    }

    let indicatorStyle = TextStyle(
      foregroundStyle: .semantic(.separator),
      opacity: payload.opacity
    )
    visible.insert(
      .init(
        kind: .text(offset == 0 ? "" : "↑", indicatorStyle),
        isHeader: true,
        rowIndex: nil
      ),
      at: 0
    )
    visible.append(
      .init(
        kind: .text(end >= displayLineCount ? "" : "↓", indicatorStyle),
        isHeader: true,
        rowIndex: nil
      )
    )
    return (visible, 0, 0, false, nil, nil, nil)
  }

  /// The viewport's lines when rows taller than one cell are known: the
  /// window is measured in cells, so tall rows fill it sooner and the last
  /// rows stay reachable. Row-anchored like the line window — the viewport
  /// starts on a line boundary, and a row that does not fit whole is left for
  /// the next scroll step rather than clipped over the indicator.
  private func heightAwareViewportListLines(
    for payload: ListPayload,
    window: ListLineWindow,
    viewportLineCount: Int,
    geometry: CollectionScrollGeometry,
    rowHeights: [Int: Int],
    usesSectionChrome: Bool
  ) -> GeneratedListLines {
    let rowSpan = window.rowSpan
    let displayLineCount = window.displayLineCount
    func line(at position: Int) -> ListDisplayLine {
      viewportBackedListLine(
        at: position,
        payload: payload,
        usesSectionChrome: usesSectionChrome,
        rowSpan: rowSpan
      )
    }
    guard geometry.displayLineCount > viewportLineCount else {
      return (
        (0..<displayLineCount).map(line(at:)), 0, 0, false, 0,
        .init(cellOffset: 0, isAtStart: true, isAtEnd: true), nil
      )
    }
    func lineHeight(_ position: Int) -> Int {
      rowSpan == 2 && position % 2 == 1 ? 1 : max(1, rowHeights[position / rowSpan] ?? 1)
    }
    let showsIndicatorLines = payload.showsIndicators && viewportLineCount >= 3
    let capacity = showsIndicatorLines ? max(1, viewportLineCount - 2) : viewportLineCount
    // The first line from which the rest of the list fits: the offset that
    // shows its last row. At least the last line is shown.
    var maxOffset = displayLineCount
    var tailCells = 0
    while maxOffset > 0,
      SaturatingConversion.adding(tailCells, lineHeight(maxOffset - 1)) <= capacity
    {
      maxOffset -= 1
      tailCells += lineHeight(maxOffset)
    }
    maxOffset = min(maxOffset, displayLineCount - 1)
    let offset =
      if let anchorRowIndex = payload.scrollAnchor?.rowIndex(rowCount: payload.rowCount) {
        min(max(0, anchorRowIndex) * rowSpan, maxOffset)
      } else {
        min(window.offset, maxOffset)
      }
    var end = offset
    var cells = 0
    while end < displayLineCount, SaturatingConversion.adding(cells, lineHeight(end)) <= capacity {
      cells += lineHeight(end)
      end += 1
    }
    if end == offset {
      // A row taller than the whole viewport still shows its first cells.
      cells = lineHeight(offset)
      end = offset + 1
    }
    var visible = (offset..<end).map(line(at:))
    // Navigation shares the endpoint that fits the final row as a whole.
    let maximumAnchorRow = (maxOffset + rowSpan - 1) / rowSpan
    let anchorRow = geometry.lineRange(forRow: offset / rowSpan)
    let position = CollectionScrollPosition(
      cellOffset: offset.isMultiple(of: rowSpan) ? anchorRow.lowerBound : anchorRow.upperBound,
      isAtStart: offset == 0, isAtEnd: offset == maxOffset)
    guard showsIndicatorLines else {
      return (visible, 0, 0, false, maximumAnchorRow, position, nil)
    }

    let indicatorStyle = TextStyle(
      foregroundStyle: .semantic(.separator),
      opacity: payload.opacity
    )
    func indicator(_ symbol: String) -> ListDisplayLine {
      .init(kind: .text(symbol, indicatorStyle), isHeader: true, rowIndex: nil)
    }
    // Blank lines take the cells a row that did not fit leaves, so the lower
    // indicator stays on the viewport's last line.
    visible.append(
      contentsOf: Array(
        repeating: indicator(""),
        count: min(max(0, capacity - cells), Rasterizer.maximumSurfaceExtent)))
    visible.insert(indicator(offset == 0 ? "" : "↑"), at: 0)
    visible.append(indicator(end >= displayLineCount ? "" : "↓"))
    return (visible, 0, 0, false, maximumAnchorRow, position, nil)
  }

  private func viewportBackedListLine(
    at position: Int,
    payload: ListPayload,
    usesSectionChrome: Bool,
    rowSpan: Int
  ) -> ListDisplayLine {
    let itemIndex = position / rowSpan
    let sectionIndex: Int? =
      usesSectionChrome
      ? payload.sectionItems.map { $0.sectionIndex(ofItem: itemIndex) } ?? 0 : nil
    if rowSpan == 2, position % 2 == 1 {
      return .init(
        kind: .separator(payload.borderStyle ?? .semantic(.separator)),
        isHeader: false,
        rowIndex: nil,
        sectionIndex: sectionIndex
      )
    }
    if let sectionItem = payload.sectionItems?[itemIndex] {
      var line = sectionItemLine(for: sectionItem, at: itemIndex, in: payload)
      line.sectionIndex = sectionIndex
      return line
    }

    let rowIndex = payload.sectionItems?.places.rowIndex(ofItem: itemIndex) ?? itemIndex
    // A viewport-backed payload stores no items: the row is a committed child
    // node and the payload's copy was an empty stub carrying only defaults, so
    // the default is exactly what the stub would have supplied.
    let item =
      payload.items.indices.contains(rowIndex)
      ? payload.items[rowIndex]
      : ListItemPayload(kind: .row, text: "")
    let isSelected = payload.isRowSelected(rowIndex)
    var style = item.style
    if let rowForegroundStyle = item.rowForegroundStyle {
      style.foregroundStyle = rowForegroundStyle
    } else if style.foregroundStyle == nil {
      style.foregroundStyle = payload.foregroundStyle ?? .semantic(.foreground)
    }
    if isSelected, let selectedForegroundStyle = payload.selectedRowForegroundStyle {
      style.foregroundStyle = selectedForegroundStyle
    }
    style.opacity *= payload.opacity
    let marker = payload.selectionMarker(for: rowIndex)
    let markerStyle = TextStyle(
      foregroundStyle: isSelected
        ? (payload.selectedRowMarkerStyle ?? payload.selectedRowForegroundStyle
          ?? payload.foregroundStyle ?? .semantic(.foreground))
        : payload.borderStyle ?? .semantic(.separator),
      opacity: payload.opacity
    )
    return .init(
      kind: .row(
        marker: marker,
        markerStyle: markerStyle,
        text: item.text,
        textStyle: style,
        backgroundStyle: isSelected
          ? (payload.selectedRowBackgroundStyle ?? item.rowBackgroundStyle)
          : item.rowBackgroundStyle
      ),
      isHeader: false,
      rowIndex: rowIndex,
      sectionIndex: sectionIndex,
      itemIndex: itemIndex,
      truncationMode: item.truncationMode ?? .tail
    )
  }

  /// The line of a header, a footer or a break. A break between two boxed
  /// sections is blank: the borders of the boxes take its line.
  private func sectionItemLine(
    for item: ListItemPayload, at itemIndex: Int, in payload: ListPayload
  ) -> ListDisplayLine {
    if item.kind == .sectionBreak {
      return boxesEachSection
        ? .init(
          kind: .text("", TextStyle(opacity: payload.opacity)), isHeader: true, rowIndex: nil)
        : .init(
          kind: .separator(payload.borderStyle ?? .semantic(.separator)), isHeader: true,
          rowIndex: nil, itemIndex: itemIndex)
    }
    var style = item.style
    if style.foregroundStyle == nil {
      style.foregroundStyle =
        item.kind == .header ? AnyShapeStyle(.terminalBorder(.accent)) : .semantic(.muted)
    }
    style.opacity *= payload.opacity
    return .init(
      kind: .text(item.text, style), isHeader: true, rowIndex: nil, itemIndex: itemIndex,
      truncationMode: item.truncationMode ?? .tail)
  }

  private func materializedListLines(
    for payload: ListPayload
  ) -> [ListDisplayLine] {
    var lines: [ListDisplayLine] = []
    var sectionLines: [ListDisplayLine] = []
    var sectionIndex = 0
    var rowIndex = 0
    let usesSectionChrome = container != nil && chromeScope == .eachSection

    func appendLine(_ line: ListDisplayLine) {
      if usesSectionChrome {
        sectionLines.append(line)
      } else {
        lines.append(line)
      }
    }

    func flushSection() {
      guard usesSectionChrome, !sectionLines.isEmpty else {
        return
      }

      // Two spacer lines separate consecutive sections: the previous
      // section's bottom-border row and this section's top-border row.
      // They carry no section index, so the chrome ranges break across them.
      // The outermost border rows are not lines at all — they live in the
      // vertical content insets, which the chrome rects expand back into.
      if sectionIndex > 0 {
        let spacerStyle = TextStyle(opacity: payload.opacity)
        for _ in 0..<2 {
          lines.append(
            .init(
              kind: .text("", spacerStyle),
              isHeader: true,
              rowIndex: nil
            )
          )
        }
      }
      lines.append(
        contentsOf: sectionLines.map { line in
          var sectionLine = line
          sectionLine.sectionIndex = sectionIndex
          return sectionLine
        }
      )
      sectionLines.removeAll(keepingCapacity: true)
      sectionIndex += 1
    }

    for (index, item) in payload.items.enumerated() {
      switch item.kind {
      case .header, .footer:
        appendLine(sectionItemLine(for: item, at: index, in: payload))
      case .row:
        var styleOverride = item.style
        if let rowForegroundStyle = item.rowForegroundStyle {
          styleOverride.foregroundStyle = rowForegroundStyle
        } else if styleOverride.foregroundStyle == nil {
          styleOverride.foregroundStyle = payload.foregroundStyle ?? .semantic(.foreground)
        }
        styleOverride.opacity *= payload.opacity
        let isSelected = payload.isRowSelected(rowIndex)
        let marker =
          payload.selectionMarker(for: rowIndex)
        let markerStyle = TextStyle(
          foregroundStyle: isSelected
            ? (payload.selectedRowMarkerStyle ?? payload.selectedRowForegroundStyle ?? payload
              .foregroundStyle ?? .semantic(.foreground))
            : payload.borderStyle ?? .semantic(.separator),
          opacity: payload.opacity
        )
        if isSelected, let selectedForegroundStyle = payload.selectedRowForegroundStyle {
          styleOverride.foregroundStyle = selectedForegroundStyle
        }
        appendLine(
          .init(
            kind: .row(
              marker: marker,
              markerStyle: markerStyle,
              text: item.text,
              textStyle: styleOverride,
              backgroundStyle: isSelected
                ? (payload.selectedRowBackgroundStyle ?? item.rowBackgroundStyle)
                : item.rowBackgroundStyle
            ),
            isHeader: false,
            rowIndex: rowIndex,
            itemIndex: index,
            truncationMode: item.truncationMode ?? .tail
          )
        )

        if showsRowSeparators,
          listRowSeparatorIsVisible(
            current: item,
            next: payload.items.dropFirst(index + 1).first
          )
        {
          appendLine(
            .init(
              kind: .separator(payload.borderStyle ?? .semantic(.separator)),
              isHeader: false,
              rowIndex: nil
            )
          )
        }
        rowIndex += 1
      case .sectionBreak:
        if usesSectionChrome {
          flushSection()
        } else if drawsSectionSeparator(for: item) {
          lines.append(sectionItemLine(for: item, at: index, in: payload))
        }
      }
    }

    if usesSectionChrome {
      flushSection()
      // An empty payload emits no lines; its empty two-row box comes from the
      // chrome derivation, which strokes the bare vertical insets.
    }

    return lines
  }

  /// The stroked chrome rects for `eachSection` styles. Every rect expands
  /// the content-relative line range back out by the content insets on both
  /// axes, so the border rows/columns land in the reserved insets (or, for
  /// inter-section boundaries, in the spacer lines between the sections) —
  /// never on cells a row occupies.
  ///
  /// A viewport-backed payload without section items has exactly one section,
  /// so its box hugs the visible content directly (clamped to the band,
  /// wrapping the overflow indicators when they show) instead of being derived
  /// from line ranges — which would misplace the border onto the indicator
  /// rows. `isWindowed` (the `ScrollView` case, where the bounds cover the
  /// whole content) strokes the full extent of each section near the generated
  /// lines.
  private func sectionChromeBounds(
    for payload: ListPayload,
    lines: [ListDisplayLine],
    in contentBounds: CellRect,
    geometry: CollectionScrollGeometry,
    totalContentHeight: Int,
    isWindowed: Bool
  ) -> [CellRect] {
    guard container != nil, chromeScope == .eachSection else {
      return []
    }

    func chromeRect(fromLine start: Int, toLine end: Int) -> CellRect {
      CellRect(
        origin: .init(
          x: SaturatingConversion.subtracting(contentBounds.origin.x, contentInsets.leading),
          y: SaturatingConversion.subtracting(
            SaturatingConversion.adding(contentBounds.origin.y, start), contentInsets.top)
        ),
        size: .init(
          width: SaturatingConversion.sum([
            contentBounds.size.width, contentInsets.leading, contentInsets.trailing,
          ]),
          height: SaturatingConversion.sum([
            SaturatingConversion.subtracting(end, start), contentInsets.top,
            contentInsets.bottom,
          ])
        )
      )
    }

    if isWindowed {
      guard let sectionItems = payload.sectionItems else {
        return [chromeRect(fromLine: 0, toLine: totalContentHeight)]
      }
      guard let first = lines.first, let last = lines.last else { return [] }
      // The border of a box is a line beyond the section's own lines.
      let firstShownLine = first.yOffset - contentInsets.top
      let lastShownLine = SaturatingConversion.sum([
        last.yOffset, last.height, contentInsets.bottom,
      ])
      let items = geometry.items
      return sectionItems.sectionRanges(itemCount: payload.itemCount).compactMap { section in
        let start = items.line(forRow: section.lowerBound)
        let end = items.lineRange(forRow: section.upperBound - 1).upperBound
        return start <= lastShownLine && end >= firstShownLine
          ? chromeRect(fromLine: start, toLine: end) : nil
      }
    }

    if payload.isViewportBacked, payload.sectionItems == nil {
      guard payload.rowCount > 0 else {
        return []
      }
      let visibleContentHeight = min(totalContentHeight, contentBounds.size.height)
      return [chromeRect(fromLine: 0, toLine: visibleContentHeight)]
    }

    if lines.isEmpty {
      // An empty grouped payload keeps its empty box: the bare border rows.
      return payload.itemCount == 0 ? [chromeRect(fromLine: 0, toLine: 0)] : []
    }

    var bounds: [CellRect] = []
    var rangeStart: Int?
    var activeSectionIndex: Int?

    func appendRange(endingAt endIndex: Int) {
      guard let start = rangeStart else {
        return
      }
      bounds.append(chromeRect(fromLine: start, toLine: endIndex))
    }

    for line in lines {
      guard let sectionIndex = line.sectionIndex else {
        appendRange(endingAt: line.yOffset)
        rangeStart = nil
        activeSectionIndex = nil
        continue
      }

      if activeSectionIndex != sectionIndex {
        appendRange(endingAt: line.yOffset)
        rangeStart = line.yOffset
        activeSectionIndex = sectionIndex
      }
    }

    appendRange(
      endingAt: lines.last.map { SaturatingConversion.adding($0.yOffset, max(1, $0.height)) }
        ?? 0)

    // When the visible slice's outermost lines carry no section index (an
    // overflow indicator, or a window boundary that landed on a spacer), the
    // ±inset expansion above would stroke the outer border on that line's
    // row instead of the band's reserved border row. Extend the outermost
    // boxes to the band edges so the indicators sit inside the box and the
    // reserved rows carry the border — the same geometry the viewport-backed
    // branch produces directly.
    if !bounds.isEmpty {
      if lines.first?.sectionIndex == nil {
        let first = bounds[0]
        let bandTop = SaturatingConversion.subtracting(contentBounds.origin.y, contentInsets.top)
        bounds[0] = CellRect(
          origin: .init(x: first.origin.x, y: bandTop),
          size: .init(
            width: first.size.width,
            height: SaturatingConversion.adding(
              first.size.height, SaturatingConversion.subtracting(first.origin.y, bandTop))
          )
        )
      }
      if lines.last?.sectionIndex == nil {
        let last = bounds[bounds.count - 1]
        let bandBottom = SaturatingConversion.sum([
          contentBounds.origin.y, contentBounds.size.height, contentInsets.bottom,
        ])
        bounds[bounds.count - 1] = CellRect(
          origin: last.origin,
          size: .init(
            width: last.size.width,
            height: max(
              last.size.height, SaturatingConversion.subtracting(bandBottom, last.origin.y))
          )
        )
      }
    }
    return bounds
  }

  private func selectedListLineIndex(
    in lines: [ListDisplayLine],
    selectedRowIndex: Int?
  ) -> Int? {
    if let selectedRowIndex,
      let selectedIndex = lines.firstIndex(where: { line in
        line.rowIndex == selectedRowIndex
      })
    {
      return selectedIndex
    }

    return lines.firstIndex { line in line.rowIndex != nil }
  }

  private func listRowSeparatorIsVisible(
    current: ListItemPayload,
    next: ListItemPayload?
  ) -> Bool {
    guard let next, next.kind == .row else {
      return false
    }
    if current.rowSeparators.bottom == .hidden || next.rowSeparators.top == .hidden {
      return false
    }
    return true
  }

  private func listSectionSeparatorIsVisible(
    _ item: ListItemPayload
  ) -> Bool {
    if item.sectionSeparators.bottom == .hidden || item.sectionSeparators.top == .hidden {
      return false
    }
    return true
  }
}

extension ListPayload {
  /// The items that no separator line follows: `hidden`, whose rows hide it,
  /// and the ones beside a header, a footer or a break.
  package func itemsWithoutSeparator(hiddenByRows hidden: Set<Int>) -> Set<Int> {
    guard style.showsRowSeparators, let sectionItems else { return hidden }
    return hidden.union(sectionItems.itemsWithoutSeparator)
  }

  /// How many separator lines between two rows are gone when their rows hide
  /// the ones after `hidden`.
  package func separatorCount(hiddenByRows hidden: Set<Int>) -> Int {
    hidden.subtracting(itemsWithoutSeparator(hiddenByRows: [])).count
  }

  /// The item of the row at `row`, and the section items between it and the
  /// next row.
  package func items(fromRow row: Int) -> Range<Int> {
    guard let places = sectionItems?.places else { return row..<(row + 1) }
    let next = row + 1 < rowCount ? places.itemIndex(ofRow: row + 1) : itemCount
    let item = min(places.itemIndex(ofRow: row), max(0, next - 1))
    return item..<next
  }
}
