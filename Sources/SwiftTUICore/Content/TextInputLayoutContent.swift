/// Snapshot retained by the protected text leaf. Geometry is shared across
/// measurement, painting, semantic extraction and input dispatch. A secure
/// field supplies only its masked display string.
package struct TextInputLayoutContent: Equatable, Sendable {
  package let text: String
  package let selection: TextSelection
  package let options: TextInputLayoutOptions
  package let cache: TextInputLayoutCache
  package let isFocused: Bool
  package let cursorFollowsFocus: Bool
  package let isPrompt: Bool
  package let isField: Bool
  package let spellingRanges: [Range<Int>]
  package let revision: UInt64?

  package init(
    text: String, selection: TextSelection, options: TextInputLayoutOptions,
    cache: TextInputLayoutCache, isFocused: Bool, cursorFollowsFocus: Bool,
    isPrompt: Bool = false, isField: Bool = false,
    spellingRanges: [Range<Int>] = [], revision: UInt64? = nil
  ) {
    self.text = text
    self.selection = selection
    self.options = options
    self.cache = cache
    self.isFocused = isFocused
    self.cursorFollowsFocus = cursorFollowsFocus
    self.isPrompt = isPrompt
    self.isField = isField
    self.spellingRanges = spellingRanges
    self.revision = revision
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.selection == rhs.selection && lhs.options == rhs.options && lhs.isFocused == rhs.isFocused
      && lhs.cursorFollowsFocus == rhs.cursorFollowsFocus && lhs.isPrompt == rhs.isPrompt
      && lhs.isField == rhs.isField && lhs.spellingRanges == rhs.spellingRanges
      && ((lhs.cache === rhs.cache && lhs.revision != nil && lhs.revision == rhs.revision)
        || lhs.text.hasSameEditingBytes(as: rhs.text))
  }

  func layout(width: Int?) -> TextInputLayoutMap {
    var map = cache.layout(
      for: text, width: width, options: options, isPrompt: isPrompt, revision: revision)
    // An unwrapped row is cached at its natural width. At placement it can
    // have another cell for the caret or a selected trailing newline.
    if options.wrapping == .none, let width {
      map.viewport.size.width = max(width, map.contentSize.width)
    }
    return map
  }

  func size(width: Int?) -> CellSize {
    let map = layout(width: width)
    let measured = map.contentSize
    if options.wrapping != .none, let width {
      // Match the ScrollView's inner proposal even when the widest row
      // leaves whitespace. Rewrapping at that row's width is not equivalent.
      return .init(width: max(0, width), height: measured.height)
    }
    let needsCell =
      (!isField && options.wrapping == .none)
      || (isFocused && !isPrompt && (isField || !cursorFollowsFocus)
        && map.caretPoint(for: selection.headPosition).x == measured.width)
    return .init(
      width: max(1, measured.width + (needsCell ? 1 : 0)), height: measured.height)
  }

  /// Emit just the visible window, using the preformatted raster path so
  /// glyph order, tabs, markers and the caret cannot cause a second wrap.
  func draw(bounds: CellRect, viewport: CellRect?, style: TextStyle) -> DrawCommand {
    let map = layout(width: bounds.size.width)
    let intersection = viewport.map { bounds.intersection($0) ?? .zero } ?? bounds
    let origin = CellPoint(
      x: SaturatingConversion.subtracting(intersection.origin.x, bounds.origin.x),
      y: SaturatingConversion.subtracting(intersection.origin.y, bounds.origin.y))
    let clip = CellRect(origin: origin, size: intersection.size)
    var rows: [PreformattedTextLine] = []
    let first = max(0, clip.origin.y)
    let end = min(map.lines.count, clip.maxY)
    if !clip.isEmpty, first < end {
      let caret = map.caretPoint(for: selection.headPosition)
      for row in first..<end {
        rows.append(
          paint(
            map.lines[row], clip: clip, width: bounds.size.width,
            caret: isFocused && selection.isCollapsed && caret.y == row ? caret.x : nil))
      }
    }
    return .styledPreformattedText(bounds: intersection, lines: rows, style: style)
  }

  private func paint(
    _ line: TextInputLayoutLine, clip: CellRect, width: Int, caret: Int?
  ) -> PreformattedTextLine {
    let selection = isFocused ? self.selection.range : nil
    let separator =
      selection?.intersects(line.consumedRange) == true
      ? line.separatorColumn(width: width) : nil
    let caretCell = caret.map { min($0, max(0, width - 1)) }
    let atEdge = caret.map { $0 >= width } == true
    var runs: [PreformattedTextRun] = []
    func append(_ text: String, style: TextStyle = .init()) {
      if let index = runs.indices.last, runs[index].style == style {
        runs[index].content.append(contentsOf: text)
      } else {
        runs.append(.init(content: text, style: style))
      }
    }
    if let marker = line.leadingMarker, clip.origin.x == 0 { append(String(marker)) }
    for index in line.visibleIndices(in: clip) {
      let cluster = line.clusters[index]
      guard cluster.cellWidth > 0 else { continue }
      let cells = cluster.originX..<cluster.endX
      let isSeparator = separator.map(cells.contains) == true
      let selected = selection?.intersects(cluster.textRange) == true
      let isCaret = caretCell.map(cells.contains) == true && (atEdge || !cursorFollowsFocus)
      var style = TextStyle()
      if selected || isSeparator || isCaret { style.emphasis = .reverse }
      if isSeparator || (isCaret && atEdge) {
        style.underlineStyle = .init()
      } else if isMisspelled(at: cluster.textRange.lowerBound.rawValue) {
        style.underlineStyle = .init(pattern: .curly)
      }
      if cluster.display != "\t", cluster.cellWidth > 1, clip.size.width == 1 {
        // An unwrapped viewport can be narrower than one glyph. Keep its
        // natural scrolling extent and give either visible half a cue.
        append("…", style: style)
      } else if cluster.display == "\t" || cluster.originX < clip.origin.x
        || cluster.endX > clip.maxX
      {
        let count = min(cluster.endX, clip.maxX) - max(cluster.originX, clip.origin.x)
        if count > 0 { append(String(repeating: " ", count: count), style: style) }
      } else {
        append(String(cluster.display), style: style)
      }
    }
    let end = line.relativeClusters.last?.endX ?? 0
    if clip.origin.x <= end && end < clip.maxX {
      if let marker = line.trailingMarker {
        // A wrap marker is decoration. A caret sharing this cell is an
        // insertion bar, never reverse video belonging to the selection.
        let bar = !cursorFollowsFocus && caretCell == end
        append(String(marker), style: .init(underlineStyle: bar ? .init() : nil))
      } else if separator == end {
        let newline =
          line.breakKind == .hard && (selection?.upperBound.rawValue ?? 0) >= line.sourceEnd
        append(newline ? "↵" : "·", style: .init(emphasis: .reverse))
      } else if !cursorFollowsFocus && caretCell == end {
        append("_")
      }
    }
    return .init(runs: runs)
  }

  /// Tokenization yields ordered, disjoint source ranges. Search by source
  /// index because glyphs on a bidi row can arrive in either direction.
  private func isMisspelled(at offset: Int) -> Bool {
    var low = 0
    var high = spellingRanges.count
    while low < high {
      let mid = low + (high - low) / 2
      if spellingRanges[mid].upperBound <= offset {
        low = mid + 1
      } else {
        high = mid
      }
    }
    return low < spellingRanges.count && spellingRanges[low].lowerBound <= offset
  }
}
