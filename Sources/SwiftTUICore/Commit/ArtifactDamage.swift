/// The rows in which the raster surface of a frame differs from the raster
/// surface of the renderer's previous frame.
///
/// Diagnostics and the drop policy read it. A host does not: the run loop can
/// drop a completed frame, so the previous frame of the renderer is not always
/// the frame that the host shows. The run loop makes ``HostDamage`` from the
/// surface that the host was last given.
package struct ArtifactDamage: Equatable, Sendable {
  package typealias TextRow = HostDamage.TextRow

  package var textRows: [TextRow]
  package var graphicsInvalidation: Set<Identity> = []
  package var requiresFullGraphicsReplay = false

  package init(textRows: [TextRow] = []) {
    self.textRows = HostDamage.normalizeTextRows(textRows)
  }

  package var dirtyRows: Set<Int> {
    Set(textRows.map(\.row))
  }

  package func columnRanges(for row: Int) -> [Range<Int>]? {
    textRows.first { $0.row == row }?.columnRanges
  }
}

extension HostDamage {
  /// The same rows, for a host that shows the surface that the damage starts
  /// from.
  package init(_ damage: ArtifactDamage) {
    self.init(
      textRows: damage.textRows,
      graphicsInvalidation: damage.graphicsInvalidation,
      requiresFullGraphicsReplay: damage.requiresFullGraphicsReplay)
  }
}

/// How much of the surface an ``ArtifactDamage`` covers.
public struct ArtifactDamageDiagnostics: Equatable, Sendable {
  public var textRowCount: Int
  public var rangeAwareTextRowCount: Int
  public var textSpanCount: Int
  public var textCellCount: Int
  public var graphicsInvalidationCount: Int
  public var requiresFullTextRepaint: Bool
  public var requiresFullGraphicsReplay: Bool

  public init(
    textRowCount: Int = 0,
    rangeAwareTextRowCount: Int = 0,
    textSpanCount: Int = 0,
    textCellCount: Int = 0,
    graphicsInvalidationCount: Int = 0,
    requiresFullTextRepaint: Bool = false,
    requiresFullGraphicsReplay: Bool = false
  ) {
    self.textRowCount = max(0, textRowCount)
    self.rangeAwareTextRowCount = max(0, rangeAwareTextRowCount)
    self.textSpanCount = max(0, textSpanCount)
    self.textCellCount = max(0, textCellCount)
    self.graphicsInvalidationCount = max(0, graphicsInvalidationCount)
    self.requiresFullTextRepaint = requiresFullTextRepaint
    self.requiresFullGraphicsReplay = requiresFullGraphicsReplay
  }
}

extension ArtifactDamageDiagnostics {
  package init(
    damage: ArtifactDamage,
    surfaceWidth: Int
  ) {
    let clampedSurfaceWidth = max(0, surfaceWidth)
    var rangeAwareTextRowCount = 0
    var textSpanCount = 0
    var textCellCount = 0

    for textRow in damage.textRows {
      if textRow.columnRanges.isEmpty {
        textSpanCount += 1
        textCellCount += clampedSurfaceWidth
        continue
      }

      rangeAwareTextRowCount += 1
      textSpanCount += textRow.columnRanges.count
      textCellCount += textRow.columnRanges.reduce(0) { partial, range in
        partial + max(0, range.upperBound - range.lowerBound)
      }
    }

    self.init(
      textRowCount: damage.textRows.count,
      rangeAwareTextRowCount: rangeAwareTextRowCount,
      textSpanCount: textSpanCount,
      textCellCount: textCellCount,
      graphicsInvalidationCount: damage.graphicsInvalidation.count,
      requiresFullGraphicsReplay: damage.requiresFullGraphicsReplay
    )
  }
}
