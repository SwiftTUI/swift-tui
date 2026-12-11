/// The rows in which a frame differs from the frame that the host was last
/// given.
///
/// Hosts can use this value to avoid repainting a full ``RasterSurface``.
/// The previous submitted frame must remain compatible.
/// A `nil` damage value means that the host must treat the frame as a full repaint.
public struct HostDamage: Equatable, Sendable {
  /// A dirty text row and the column ranges changed within that row.
  ///
  /// An empty ``columnRanges`` array means the entire row is dirty.
  public struct TextRow: Equatable, Sendable {
    public var row: Int
    public var columnRanges: [Range<Int>]

    public init(
      row: Int,
      columnRanges: [Range<Int>] = []
    ) {
      self.row = row
      self.columnRanges = HostDamage.normalizeColumnRanges(columnRanges)
    }
  }

  public var textRows: [TextRow]
  package var graphicsInvalidation: Set<Identity>
  public var requiresFullTextRepaint: Bool
  public var requiresFullGraphicsReplay: Bool

  public init(
    dirtyRows: Set<Int> = [],
    requiresFullTextRepaint: Bool = false,
    requiresFullGraphicsReplay: Bool = false
  ) {
    self.init(
      textRows: dirtyRows.sorted().map { TextRow(row: $0) },
      requiresFullTextRepaint: requiresFullTextRepaint,
      requiresFullGraphicsReplay: requiresFullGraphicsReplay
    )
  }

  public init(
    textRows: [TextRow],
    requiresFullTextRepaint: Bool = false,
    requiresFullGraphicsReplay: Bool = false
  ) {
    self.init(
      textRows: textRows,
      graphicsInvalidation: [],
      requiresFullTextRepaint: requiresFullTextRepaint,
      requiresFullGraphicsReplay: requiresFullGraphicsReplay
    )
  }

  package init(
    dirtyRows: Set<Int> = [],
    graphicsInvalidation: Set<Identity> = [],
    requiresFullTextRepaint: Bool = false,
    requiresFullGraphicsReplay: Bool = false
  ) {
    self.init(
      textRows: dirtyRows.sorted().map { TextRow(row: $0) },
      graphicsInvalidation: graphicsInvalidation,
      requiresFullTextRepaint: requiresFullTextRepaint,
      requiresFullGraphicsReplay: requiresFullGraphicsReplay
    )
  }

  package init(
    textRows: [TextRow] = [],
    graphicsInvalidation: Set<Identity> = [],
    requiresFullTextRepaint: Bool = false,
    requiresFullGraphicsReplay: Bool = false
  ) {
    self.textRows = HostDamage.normalizeTextRows(textRows)
    self.graphicsInvalidation = graphicsInvalidation
    self.requiresFullTextRepaint = requiresFullTextRepaint
    self.requiresFullGraphicsReplay = requiresFullGraphicsReplay
  }

  public var dirtyRows: Set<Int> {
    Set(textRows.map(\.row))
  }

  public func columnRanges(for row: Int) -> [Range<Int>]? {
    textRows.first { $0.row == row }?.columnRanges
  }

  package static func normalizeTextRows(
    _ textRows: [TextRow]
  ) -> [TextRow] {
    var groupedRanges: [Int: [Range<Int>]] = [:]
    var fullRows: Set<Int> = []

    for textRow in textRows {
      if textRow.columnRanges.isEmpty {
        fullRows.insert(textRow.row)
        groupedRanges[textRow.row] = []
        continue
      }
      if fullRows.contains(textRow.row) {
        continue
      }
      groupedRanges[textRow.row, default: []].append(contentsOf: textRow.columnRanges)
    }

    return groupedRanges.keys.sorted().map { row in
      if fullRows.contains(row) {
        return TextRow(row: row)
      }
      return TextRow(row: row, columnRanges: groupedRanges[row] ?? [])
    }
  }

  private static func normalizeColumnRanges(
    _ columnRanges: [Range<Int>]
  ) -> [Range<Int>] {
    let normalized =
      columnRanges
      .map { range in
        let lowerBound = max(0, range.lowerBound)
        let upperBound = max(lowerBound, range.upperBound)
        return lowerBound..<upperBound
      }
      .filter { !$0.isEmpty }
      .sorted { lhs, rhs in
        if lhs.lowerBound == rhs.lowerBound {
          return lhs.upperBound < rhs.upperBound
        }
        return lhs.lowerBound < rhs.lowerBound
      }

    guard let first = normalized.first else {
      return []
    }

    var merged: [Range<Int>] = [first]
    for range in normalized.dropFirst() {
      let lastIndex = merged.index(before: merged.endIndex)
      let lastRange = merged[lastIndex]
      if range.lowerBound <= lastRange.upperBound {
        merged[lastIndex] = lastRange.lowerBound..<max(lastRange.upperBound, range.upperBound)
      } else {
        merged.append(range)
      }
    }
    return merged
  }
}
