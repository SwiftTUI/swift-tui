/// The cluster surface the wrapping algorithm reads. `TextCluster` is the
/// rendered conformer; `TextInputLayoutMapBuilder` wraps
/// source-indexed clusters through the SAME algorithm so the caret movement
/// map and the rendered rows can never disagree on wrap points (F140 — the
/// map previously re-implemented wrapping at character granularity, so
/// Up/Down and click-to-caret targeted rows the renderer never drew).
package protocol TextWrappableCluster {
  var character: Character { get set }
  var cellWidth: Int { get set }
  /// The marker glyph synthesized when an over-wide word-like token is split
  /// mid-word. Synthesized clusters have no source position; conformers that
  /// carry source indices must mint these index-free.
  static func continuationMarker(character: Character, cellWidth: Int) -> Self
}

extension TextCluster: TextWrappableCluster {
  package static func continuationMarker(
    character: Character,
    cellWidth: Int
  ) -> TextCluster {
    TextCluster(character: character, cellWidth: cellWidth)
  }
}

/// A source cluster paired with its index in the logical, pre-wrap line, so a
/// wrapped row can be mapped back to the point in that line where it starts.
///
/// Truncation needs that mapping: the last visible row must be folded back into
/// the remainder of *its own* logical line, and separator whitespace dropped at
/// a wrap point means the row's clusters alone cannot recover where it began.
/// Continuation markers are synthesized by wrapping and carry no source
/// position, exactly as ``TextWrappableCluster`` requires — which is what makes
/// them distinguishable from real content.
///
/// Wrapping this payload as the *primary* wrap (rather than re-wrapping a
/// second instantiation afterwards) is what makes the mapping structural: there
/// is one wrap, so there is nothing for a second one to disagree with.
internal struct SourceIndexedCluster: TextWrappableCluster {
  var sourceIndex: Int?
  var cluster: TextCluster

  var character: Character {
    get { cluster.character }
    set { cluster.character = newValue }
  }
  var cellWidth: Int {
    get { cluster.cellWidth }
    set { cluster.cellWidth = newValue }
  }

  static func continuationMarker(
    character: Character,
    cellWidth: Int
  ) -> SourceIndexedCluster {
    .init(
      sourceIndex: nil,
      cluster: TextCluster(character: character, cellWidth: cellWidth)
    )
  }
}

func wrapTextLine(
  _ line: [TextCluster],
  width: Int?,
  wrappingStrategy: TextWrappingStrategy,
  rowBudget: Int? = nil
) -> [TextLayoutLine] {
  wrapTextLineClusters(
    line,
    width: width,
    wrappingStrategy: wrappingStrategy,
    rowBudget: rowBudget
  ).map(TextLayoutLine.init(clusters:))
}

/// The single wrapping implementation, generic over the cluster payload so
/// every consumer wraps identically. Returns the wrapped rows as cluster
/// arrays; rows may contain synthesized continuation markers, and separator
/// whitespace at a wrap point is dropped (not represented in any row).
///
/// **Payload independence (convention).** The algorithm reads only `character`
/// and `cellWidth`, so every conformer wraps at identical row boundaries
/// regardless of what else it carries. Keep it that way: a future field that
/// influenced a wrap point would silently desynchronize consumers that wrap the
/// same text through different instantiations — notably the caret movement map
/// (`TextInputLayoutMapBuilder`, F140), which exists precisely so the map and
/// the rendered rows cannot disagree.
///
/// - Parameter rowBudget: when non-`nil`, stop after emitting this many rows.
///   The result is then exactly `prefix(rowBudget)` of the unbudgeted wrap:
///   rows are flushed left to right and never revised once appended, so
///   stopping early cannot change a row already produced. Values below 1 are
///   clamped, keeping the "never returns an empty row list" postcondition that
///   every caller relies on.
package func wrapTextLineClusters<Cluster: TextWrappableCluster>(
  _ line: [Cluster],
  width: Int?,
  wrappingStrategy: TextWrappingStrategy,
  rowBudget: Int? = nil,
  editorOptions: TextInputLayoutOptions? = nil
) -> [[Cluster]] {
  guard let width, editorOptions?.wrapping != TextEditorWrapping.none else {
    return [expandingTabs(line, from: 0, options: editorOptions)]
  }

  guard width > 0 else {
    return [[]]
  }

  guard !line.isEmpty else {
    return [[]]
  }

  switch wrappingStrategy {
  case .wordBoundary:
    let fitting = line.map { cluster in
      guard cluster.cellWidth > width else { return cluster }
      var replacement = cluster
      replacement.character = "…"
      replacement.cellWidth = 1
      return replacement
    }
    let budget = rowBudget.map { max(1, $0) }
    if editorOptions?.wrapping == .grapheme {
      return clusterWrappedLines(
        for: fitting, width: width, rowBudget: budget, editorOptions: editorOptions)
    }
    return wrapTextLineOnWordBoundaries(
      fitting, width: width, rowBudget: budget, editorOptions: editorOptions)
  }
}

/// A tab's width depends on the cell column of the row it actually joins.
/// It remains one cluster, including in hit tests and source selection.
private func expandingTabs<Cluster: TextWrappableCluster>(
  _ line: [Cluster], from origin: Int, options: TextInputLayoutOptions?
) -> [Cluster] {
  guard let options, line.contains(where: { $0.character == "\t" }) else { return line }
  var column = origin
  return line.map { source in
    var cluster = source
    if source.character == "\t" {
      cluster.cellWidth = options.tabWidth - column % options.tabWidth
    }
    column += cluster.cellWidth
    return cluster
  }
}

private struct TextWrapRun<Cluster: TextWrappableCluster> {
  enum Kind {
    case whitespace
    case token(isWordLike: Bool)
  }

  var kind: Kind
  var clusters: [Cluster]

  var cellWidth: Int {
    clusters.reduce(0) { $0 + $1.cellWidth }
  }
}

private func wrapTextLineOnWordBoundaries<Cluster: TextWrappableCluster>(
  _ clusters: [Cluster],
  width: Int,
  rowBudget: Int?,
  editorOptions: TextInputLayoutOptions?
) -> [[Cluster]] {
  let runs = textWrapRuns(in: clusters)
  var result: [[Cluster]] = []
  var currentClusters: [Cluster] = []
  var currentWidth = 0
  var pendingSeparator: [Cluster]?
  var isAtSourceLineStart = true

  /// True once `result` holds every row the caller asked for. Rows only enter
  /// `result` through a flush, and a flush leaves `currentClusters` empty, so
  /// anything still unconsumed at that point could only land in row
  /// `rowBudget` or later — rows the caller has said it will not read.
  func isBudgetExhausted() -> Bool {
    guard let rowBudget else {
      return false
    }
    return result.count >= rowBudget
  }

  func flushCurrentLine() {
    result.append(currentClusters)
    currentClusters = []
    currentWidth = 0
  }

  func appendClusters(_ clusters: [Cluster]) {
    for cluster in clusters {
      guard !isBudgetExhausted() else { return }
      if !currentClusters.isEmpty, cluster.cellWidth > width - currentWidth {
        flushCurrentLine()
        guard !isBudgetExhausted() else { return }
      }
      var placed = cluster
      if let editorOptions, cluster.character == "\t" {
        placed.cellWidth = min(
          width - currentWidth, editorOptions.tabWidth - currentWidth % editorOptions.tabWidth)
      }
      currentClusters.append(placed)
      currentWidth += placed.cellWidth
    }
  }

  func adoptWrappedLines(_ lines: [[Cluster]]) {
    guard !lines.isEmpty else {
      return
    }

    if !currentClusters.isEmpty {
      flushCurrentLine()
    }

    for line in lines.dropLast() {
      if isBudgetExhausted() {
        return
      }
      result.append(line)
    }
    if isBudgetExhausted() {
      return
    }

    let lastLine = lines.last!
    currentClusters = lastLine
    currentWidth = lastLine.reduce(0) { $0 + $1.cellWidth }
  }

  func appendTokenRun(
    _ clusters: [Cluster],
    isWordLike: Bool
  ) {
    let tokenWidth = clusters.reduce(0) { $0 + $1.cellWidth }

    if currentWidth + tokenWidth <= width {
      appendClusters(clusters)
      return
    }

    if tokenWidth <= width {
      if !currentClusters.isEmpty {
        flushCurrentLine()
      }
      appendClusters(clusters)
      return
    }

    if !currentClusters.isEmpty, currentClusters.last.map(isWhitespaceCluster) == true {
      flushCurrentLine()
    }

    if isWordLike, editorOptions?.showsWrapMarkers != false {
      // Rows still wanted from this token: what the caller has left, minus the
      // one `adoptWrappedLines` holds back in `currentClusters` — plus that
      // held-back row itself, since it is `lines.last` rather than an appended
      // one. Without this, a single unbroken multi-kilobyte token under
      // `lineLimit(1)` would be split into thousands of marker-wrapped rows to
      // show two.
      let wordRowBudget = rowBudget.map { budget in
        budget - result.count == Int.max ? Int.max : max(1, budget - result.count) + 1
      }
      adoptWrappedLines(
        wrapWordLikeClusters(clusters, width: width, rowBudget: wordRowBudget)
      )
      return
    }

    appendClusters(clusters)
  }

  for run in runs {
    if isBudgetExhausted() {
      break
    }
    switch run.kind {
    case .whitespace:
      if isAtSourceLineStart {
        appendClusters(run.clusters)
      } else {
        pendingSeparator = run.clusters
      }
    case .token(let isWordLike):
      if let pending = pendingSeparator {
        let separatorClusters = expandingTabs(pending, from: currentWidth, options: editorOptions)
        let separatorWidth = separatorClusters.reduce(0) { $0 + $1.cellWidth }

        if !currentClusters.isEmpty,
          currentWidth + separatorWidth + run.cellWidth <= width
        {
          appendClusters(separatorClusters)
        } else if !currentClusters.isEmpty {
          flushCurrentLine()
        }
        pendingSeparator = nil
      }

      appendTokenRun(run.clusters, isWordLike: isWordLike)
      isAtSourceLineStart = false
    }
  }

  if let pendingSeparator, !isBudgetExhausted(), !currentClusters.isEmpty {
    // Trailing separators may occupy the remainder of this row, but cannot
    // manufacture another row (or a truncation indicator) by themselves.
    let expanded = expandingTabs(pendingSeparator, from: currentWidth, options: editorOptions)
    let fitting = prefixByCellWidth(expanded[...], maxWidth: width - currentWidth)
    appendClusters(fitting)
  }

  // The trailing partial row becomes row `result.count`. Under an exhausted
  // budget that index is past what the caller asked for, so flushing it would
  // overshoot rather than complete a prefix.
  if !isBudgetExhausted(), !currentClusters.isEmpty || result.isEmpty {
    flushCurrentLine()
  }

  return result
}

private func textWrapRuns<Cluster: TextWrappableCluster>(
  in clusters: [Cluster]
) -> [TextWrapRun<Cluster>] {
  guard let firstCluster = clusters.first else {
    return []
  }

  var result: [TextWrapRun<Cluster>] = []
  var currentClusters: [Cluster] = [firstCluster]
  var currentIsWhitespace = isWhitespaceCluster(firstCluster)

  func flushCurrentRun() {
    guard !currentClusters.isEmpty else {
      return
    }

    result.append(
      TextWrapRun(
        kind: currentIsWhitespace
          ? .whitespace : .token(isWordLike: isWordLikeToken(currentClusters)),
        clusters: currentClusters
      )
    )
    currentClusters = []
  }

  for cluster in clusters.dropFirst() {
    let isWhitespace = isWhitespaceCluster(cluster)
    if isWhitespace == currentIsWhitespace,
      currentClusters.last.map({ !isBreakAfter($0.character) }) ?? true
    {
      currentClusters.append(cluster)
      continue
    }

    flushCurrentRun()
    currentClusters = [cluster]
    currentIsWhitespace = isWhitespace
  }

  flushCurrentRun()
  return result
}

func wrapWordLikeClusters<Cluster: TextWrappableCluster>(
  _ clusters: [Cluster],
  width: Int,
  rowBudget: Int? = nil,
  continuing: Bool = false
) -> [[Cluster]] {
  guard width >= 3 else {
    return clusterWrappedLines(for: clusters, width: width, rowBudget: rowBudget)
  }

  let continuationMarker = Cluster.continuationMarker(character: "–", cellWidth: 1)
  let firstLineContentWidth = width - continuationMarker.cellWidth
  let middleLineContentWidth = width - (continuationMarker.cellWidth * 2)

  guard firstLineContentWidth > 0, middleLineContentWidth > 0 else {
    return clusterWrappedLines(for: clusters, width: width, rowBudget: rowBudget)
  }

  // The marker scan below is append-only EXCEPT for one path: a cluster too
  // wide to start a middle line makes it abandon everything built so far and
  // re-wrap the whole token through `clusterWrappedLines`. A budget that
  // stopped before reaching such a cluster would therefore return rows the
  // unbudgeted wrap never emits — a prefix violation, not merely less work.
  // Ruling the case out up front (an integer scan, no rows materialized)
  // restores the prefix property; when it cannot be ruled out the scan simply
  // runs unbudgeted and stays correct.
  let effectiveRowBudget =
    clusters.allSatisfy { $0.cellWidth <= middleLineContentWidth } ? rowBudget : nil

  var remaining = clusters[...]
  var remainingCellWidth = sliceCellWidth(remaining)
  var lines: [[Cluster]] = []

  while !remaining.isEmpty {
    if let effectiveRowBudget, lines.count >= effectiveRowBudget {
      break
    }
    if lines.isEmpty && !continuing {
      let content = prefixByCellWidth(remaining, maxWidth: firstLineContentWidth)
      let contentCellWidth = sliceCellWidth(content[...])
      remaining = remaining.dropFirst(content.count)
      remainingCellWidth -= contentCellWidth
      guard !remaining.isEmpty else {
        lines.append(content)
        break
      }
      lines.append(content + [continuationMarker])
      continue
    }

    if remainingCellWidth + continuationMarker.cellWidth <= width {
      lines.append([continuationMarker] + Array(remaining))
      remaining = []
      remainingCellWidth = 0
      continue
    }

    let content = prefixByCellWidth(remaining, maxWidth: middleLineContentWidth)
    let contentCellWidth = sliceCellWidth(content[...])
    remaining = remaining.dropFirst(content.count)
    remainingCellWidth -= contentCellWidth
    guard !content.isEmpty else {
      return clusterWrappedLines(for: clusters, width: width)
    }
    lines.append([continuationMarker] + content + [continuationMarker])
  }

  return lines
}

func wrapWordLikeClustersForTesting(
  _ clusters: [TextCluster],
  width: Int
) -> [TextLayoutLine] {
  wrapWordLikeClusters(clusters, width: width).map(TextLayoutLine.init(clusters:))
}

private func prefixByCellWidth<Cluster: TextWrappableCluster>(
  _ clusters: ArraySlice<Cluster>,
  maxWidth: Int
) -> [Cluster] {
  guard maxWidth > 0 else {
    return []
  }

  var result: [Cluster] = []
  var usedWidth = 0

  for cluster in clusters {
    guard usedWidth + cluster.cellWidth <= maxWidth else {
      break
    }
    result.append(cluster)
    usedWidth += cluster.cellWidth
  }

  return result
}

private func sliceCellWidth<Cluster: TextWrappableCluster>(
  _ clusters: ArraySlice<Cluster>
) -> Int {
  clusters.reduce(0) { $0 + $1.cellWidth }
}

private func clusterWrappedLines<Cluster: TextWrappableCluster>(
  for clusters: [Cluster],
  width: Int,
  rowBudget: Int? = nil,
  editorOptions: TextInputLayoutOptions? = nil
) -> [[Cluster]] {
  var result: [[Cluster]] = []
  var currentClusters: [Cluster] = []
  var currentWidth = 0

  func isBudgetExhausted() -> Bool {
    guard let rowBudget else {
      return false
    }
    return result.count >= rowBudget
  }

  func flushCurrentLine() {
    result.append(currentClusters)
    currentClusters = []
    currentWidth = 0
  }

  for cluster in clusters {
    if isBudgetExhausted() { break }
    if !currentClusters.isEmpty, cluster.cellWidth > width - currentWidth {
      flushCurrentLine()
      if isBudgetExhausted() { break }
    }
    var placed = cluster
    if let editorOptions, cluster.character == "\t" {
      placed.cellWidth = min(
        width - currentWidth, editorOptions.tabWidth - currentWidth % editorOptions.tabWidth)
    }
    currentClusters.append(placed)
    currentWidth += placed.cellWidth
  }

  if !isBudgetExhausted(), !currentClusters.isEmpty || result.isEmpty {
    flushCurrentLine()
  }

  return result
}

private func isWhitespaceCluster<Cluster: TextWrappableCluster>(
  _ cluster: Cluster
) -> Bool {
  if let ascii = cluster.character.asciiValue {
    return ascii == 32 || (9...13).contains(ascii)
  }
  return cluster.character.unicodeScalars.allSatisfy {
    $0.properties.isWhitespace && $0.value != 0xA0 && $0.value != 0x2007 && $0.value != 0x202F
  }
}

private func isBreakAfter(_ character: Character) -> Bool {
  if let ascii = character.asciiValue { return ascii == 45 }
  return character == "–" || character == "—"
}

func isASCIILetterOrDigit(_ value: UInt8) -> Bool {
  switch value {
  case 48...57, 65...90, 97...122: true
  default: false
  }
}

private func isWordLikeToken<Cluster: TextWrappableCluster>(
  _ clusters: [Cluster]
) -> Bool {
  guard !clusters.isEmpty else {
    return false
  }

  var containsNonApostrophe = false
  for cluster in clusters {
    guard cluster.cellWidth > 0 else {
      return false
    }

    let character = cluster.character
    if let ascii = character.asciiValue {
      if ascii == 39 { continue }  // apostrophe
      guard isASCIILetterOrDigit(ascii) else { return false }
      containsNonApostrophe = true
      continue
    }
    if character == "’" { continue }

    for scalar in character.unicodeScalars {
      guard !scalar.properties.isWhitespace, isWordLikeScalar(scalar) else {
        return false
      }
    }

    containsNonApostrophe = true
  }

  return containsNonApostrophe
}

private func isWordLikeScalar(_ scalar: Unicode.Scalar) -> Bool {
  switch scalar.properties.generalCategory {
  case .uppercaseLetter,
    .lowercaseLetter,
    .titlecaseLetter,
    .modifierLetter,
    .otherLetter,
    .decimalNumber,
    .letterNumber,
    .otherNumber,
    .nonspacingMark,
    .spacingMark,
    .enclosingMark:
    return true
  default:
    return false
  }
}
