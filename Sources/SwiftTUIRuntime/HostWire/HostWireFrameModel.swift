import SwiftTUICore
import Synchronization

private let hostWireEpochCounter = Atomic<UInt32>(0)

private func nextHostWireEpochID() -> HostWireEpochID {
  HostWireEpochID(rawValue: hostWireEpochCounter.wrappingAdd(1, ordering: .relaxed).newValue)
}

/// Identifies one encoding epoch of a host wire. Each negotiated encoding
/// state gets a new one. The record key `epoch` carries the number.
///
/// A type of its own, so that an epoch is not mixed with a record generation
/// or a geometry revision.
package struct HostWireEpochID: Hashable, Sendable {
  package var rawValue: UInt32

  package init(rawValue: UInt32) {
    self.rawValue = rawValue
  }
}

extension HostWireEpochID: ExpressibleByIntegerLiteral {
  package init(integerLiteral value: UInt32) {
    rawValue = value
  }
}

extension HostWireEpochID: CustomStringConvertible {
  package var description: String {
    String(rawValue)
  }
}

/// The number of one record within its encoding epoch. The first record of an
/// epoch is 1. The record keys `gen` and `baselineGen` carry the number.
package struct HostWireGeneration: Comparable, Hashable, Sendable {
  package var rawValue: UInt64

  package init(rawValue: UInt64) {
    self.rawValue = rawValue
  }

  package static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

extension HostWireGeneration: ExpressibleByIntegerLiteral {
  package init(integerLiteral value: UInt64) {
    rawValue = value
  }
}

extension HostWireGeneration: CustomStringConvertible {
  package var description: String {
    String(rawValue)
  }
}

/// The shared cross-host wire model: every semantic value the host encoders
/// emit, derived **once** per presented frame from the
/// ``HostFrameProjection`` seam.
///
/// `HostWireFrameEncoder` — the converged wire every host emits since the
/// legacy Android keyed-JSON format retired — is a *format adapter* over
/// this model: it owns the RS-framed byte shape while reading every emitted
/// value from here — row/cell traversal and span math, style-table
/// interning, hyperlink run derivation, accessibility/scroll/focus
/// projections, and the image pre-blend gate. The transport fixtures
/// byte-freeze the format; this model changes where values come from,
/// never what bytes leave the process.
package struct HostWireFrameModel {
  // MARK: - Frame-level values

  package let geometryRevision: HostGeometryRevision?
  package let viewportRevision: UInt64?
  package let sequence: SemanticFrameSequence?
  package let gridSize: CellSize
  package let preferredLayoutSize: CellSize?
  package let focusedIdentity: Identity?
  package let damage: HostDamage?
  /// The derived focus indicator (`nil` when the frame carried no
  /// semantic snapshot). Emission gates stay adapter-owned: web emits only
  /// when a focused identity exists; Android always emits.
  package let focusIndicator: FocusIndicator?
  /// The resolved terminal appearance for hosts that consume a
  /// runtime-owned style (the converged Android stream). Host config, not
  /// frame content — `nil` everywhere the host owns its appearance, and the
  /// encoder omits the additive key entirely.
  package let terminalStyle: TerminalRenderStyle?

  // MARK: - Cell surface

  /// The raster the cell-surface derivations traverse. The raw cell walk
  /// stays adapter-side (measured: materializing an intermediate cell
  /// representation regressed encode cost beyond noise); the *derivations*
  /// a walk feeds — style-table interning, hyperlink runs, plain-text rows —
  /// live here so they cannot drift between hosts.
  package let surface: RasterSurface

  // MARK: - Hyperlink runs

  package struct LinkRun {
    package let start: Int
    package let span: Int
    package let target: Int
  }

  package struct LinkRow {
    package let y: Int
    package let runs: [LinkRun]
  }

  // MARK: - Semantic projections

  package struct WireAccessibilityNode {
    package let idPath: String
    package let parentIDPath: String?
    package let rect: CellRect
    package let roleToken: String
    package let label: String?
    package let hint: String?
    package let hidden: Bool
    package let liveRegionToken: String?
    package let cursorAnchor: CellPoint?
    package let isFocused: Bool
    package let isAccessibilityFocused: Bool
    package let navigationCategories: [String]
    package let actionTarget: String?
    package let properties: AccessibilityProperties?
    package let control: AccessibilityControlState?
    package let selectionOptionRects: [String: CellRect]
    package let textSelection: [Int]?
    package let isEnabled: Bool

    package init(
      _ node: AccessibilityNode,
      focusedIdentity: Identity?
    ) {
      idPath = node.identity.path
      parentIDPath = node.parentIdentity?.path
      rect = node.rect
      roleToken = node.role.wireToken
      label = node.label
      hint = node.hint
      hidden = node.hidden
      liveRegionToken = node.liveRegion?.wireToken
      cursorAnchor = node.cursorAnchor
      isFocused = node.runtimeFocusIdentity == focusedIdentity
      isAccessibilityFocused = node.isAccessibilityFocused
      navigationCategories = node.navigationCategories
      actionTarget = node.actionTarget
      properties = node.properties
      control = node.control
      selectionOptionRects = node.selectionOptionRects
      textSelection =
        node.role == .secureField
        ? nil
        : node.textInput.map { input in
          let head = input.insertionOffset
          let anchor =
            head == input.selection.lowerBound
            ? input.selection.upperBound : input.selection.lowerBound
          return [anchor, head]
        }
      isEnabled = node.isEnabled
    }
  }

  package struct WireAnnouncement {
    package let message: String
    package let politenessToken: String

    package init(
      _ announcement: AccessibilityAnnouncement
    ) {
      message = announcement.message
      politenessToken = announcement.politeness.wireToken
    }
  }

  package struct WireScrollRegion {
    package let idPath: String
    package let viewportRect: CellRect
    package let contentOffset: CellPoint
    package let contentSize: CellSize

    package init(
      _ route: ScrollRoute
    ) {
      idPath = route.identity.path
      viewportRect = route.viewportRect
      contentOffset = route.contentOffset
      contentSize = route.contentBounds.size
    }
  }

  package private(set) var accessibilityNodes: [WireAccessibilityNode]
  package let paragraphs: [ParagraphRegion]
  package let accessibilityAnnouncements: [WireAnnouncement]
  package let accessibilityActionResponse: AccessibilityActionResponse?
  package let accessibilityFocusRequest: AccessibilityFocusRequest?
  package let scrollRegions: [WireScrollRegion]
  package let dragRegions: [CellRect]

  // MARK: - Images

  /// Attachments pass through untransformed; payload resolution is
  /// per-adapter (web reads file sources, Android forwards identifiers) but
  /// the pre-blend gate is shared — see ``blendedImagePayload(for:compositor:fallbackBackground:)``.
  package let imageAttachments: [RasterImageAttachment]

  package func omittingAccessibilityTree() -> Self {
    var copy = self
    copy.accessibilityNodes = []
    return copy
  }

  // MARK: - Construction

  package init(
    _ projection: HostFrameProjection,
    terminalStyle: TerminalRenderStyle? = nil
  ) {
    self.init(
      surface: projection.raster,
      sequence: projection.sequence,
      semanticSnapshot: projection.semantics,
      focusedIdentity: projection.focusedIdentity,
      damage: projection.rasterDamage,
      preferredLayoutSize: projection.preferredLayoutSize,
      terminalStyle: terminalStyle,
      geometryRevision: projection.hostGeometryStamp?.revision,
      viewportRevision: projection.hostGeometryStamp?.viewportRevision
    )
  }

  package init(
    surface: RasterSurface,
    sequence: SemanticFrameSequence?,
    semanticSnapshot: SemanticSnapshot?,
    focusedIdentity: Identity?,
    damage: HostDamage?,
    preferredLayoutSize: CellSize?,
    terminalStyle: TerminalRenderStyle? = nil,
    geometryRevision: HostGeometryRevision? = nil,
    viewportRevision: UInt64? = nil
  ) {
    self.geometryRevision = geometryRevision
    self.viewportRevision = viewportRevision
    self.sequence = sequence
    self.surface = surface
    gridSize = surface.size
    self.preferredLayoutSize = preferredLayoutSize
    self.focusedIdentity = focusedIdentity
    self.damage = HostWireBudget.clippedDamage(damage, in: surface.size)
    focusIndicator = semanticSnapshot?.focusIndicator(for: focusedIdentity)
    self.terminalStyle = terminalStyle
    accessibilityNodes = (semanticSnapshot?.accessibilityNodes ?? []).map { node in
      WireAccessibilityNode(node, focusedIdentity: focusedIdentity)
    }
    paragraphs = Self.visibleParagraphs(semanticSnapshot?.paragraphs ?? [], in: surface.size)
    accessibilityActionResponse = semanticSnapshot?.accessibilityActionResponse
    accessibilityFocusRequest = semanticSnapshot?.accessibilityFocusRequest
    accessibilityAnnouncements = (semanticSnapshot?.accessibilityAnnouncements ?? [])
      .map(WireAnnouncement.init)
    scrollRegions = (semanticSnapshot?.scrollRoutes ?? []).map(WireScrollRegion.init)
    dragRegions = Self.visibleDragRegions(semanticSnapshot, in: surface.size)
    imageAttachments = surface.imageAttachments
  }

  /// Project capture-on-press targets at cell resolution. Scroll bodies have their
  /// own directional extent records, including when all their content fits.
  private static func visibleDragRegions(_ snapshot: SemanticSnapshot?, in size: CellSize)
    -> [CellRect]
  {
    guard let snapshot, HostWireBudget.admits(size),
      snapshot.interactionRegions.contains(where: \.captureOnPress)
    else { return [] }
    let scrollBodies = Set(snapshot.scrollRoutes.map(\.identity))
    func captures(_ region: InteractionRegion) -> Bool {
      region.captureOnPress && !scrollBodies.contains(region.route.identity)
    }
    let viewport = CellRect(origin: .zero, size: size)
    let bounds = snapshot.interactionRegions.reduce(CellRect.zero) { bounds, region in
      guard captures(region), let rect = region.rect.intersection(viewport) else { return bounds }
      return bounds.union(rect)
    }
    guard !bounds.isEmpty else { return [] }

    // Apply the same hit order as RunLoop.hitTarget. A tap-only control covering
    // part of a draggable view must leave that part available to the page.
    let ordered = snapshot.interactionRegions.sorted(by: InteractionRegion.isBehind)
    // A single unobstructed rectangular drag target (e.g. a slider track)
    // needs no cell mask or row expansion.
    if let top = ordered.last(where: { $0.rect.intersection(bounds) != nil }),
      captures(top), top.rect.intersection(bounds) == bounds,
      top.contentShape == nil, top.ancestorContentShapes.isEmpty
    {
      return [bounds]
    }
    var cells = Array(repeating: false, count: bounds.size.width * bounds.size.height)
    for region in ordered {
      guard let rect = region.rect.intersection(bounds) else { continue }
      let captured = captures(region)
      for y in rect.origin.y..<rect.maxY {
        for x in rect.origin.x..<rect.maxX where region.contains(.cellFallback(.init(x: x, y: y))) {
          cells[(y - bounds.origin.y) * bounds.size.width + x - bounds.origin.x] = captured
        }
      }
    }
    var result: [CellRect] = []
    for y in 0..<bounds.size.height {
      var start: Int?
      for x in 0...bounds.size.width {
        if x < bounds.size.width && cells[y * bounds.size.width + x] {
          if start == nil { start = x }
        } else if let first = start {
          result.append(
            .init(
              origin: .init(x: bounds.origin.x + first, y: bounds.origin.y + y),
              size: .init(width: x - first, height: 1)))
          start = nil
        }
      }
    }
    return result
  }

  /// Ambiguous overlapping paragraphs are omitted as a group. Raster text is
  /// still presented unchanged; a rectangular boundary must never claim the
  /// text of a different authored paragraph. Work and storage stay grid-bounded.
  private static func visibleParagraphs(_ paragraphs: [ParagraphRegion], in size: CellSize)
    -> [ParagraphRegion]
  {
    guard !paragraphs.isEmpty, HostWireBudget.admits(size) else { return [] }
    let viewport = CellRect(origin: .zero, size: size)
    var occupied = Set<Int>()
    var identities = Set<Identity>()
    var result: [ParagraphRegion] = []
    for paragraph in paragraphs {
      guard let rect = paragraph.rect.intersection(viewport) else { continue }
      guard identities.insert(paragraph.identity).inserted else { return [] }
      for y in rect.origin.y..<(rect.origin.y + rect.size.height) {
        for x in rect.origin.x..<(rect.origin.x + rect.size.width) {
          guard occupied.insert(y * size.width + x).inserted else { return [] }
        }
      }
      result.append(.init(identity: paragraph.identity, rect: rect))
    }
    return result
  }

  // MARK: - Cell-surface derivations

  /// Derives the hyperlink run table: deduplicated targets plus per-row runs
  /// of consecutive same-target cells (rows with no links are omitted).
  /// Continuation cells neither extend nor close a run — their lead cell's
  /// span already covers them.
  package func linkTable() -> (rows: [LinkRow], targets: [String]) {
    var linkTargets: [String] = []
    var targetIndices: [String: Int] = [:]
    var linkRows: [LinkRow] = []
    for (y, row) in surface.cells.enumerated() {
      var runs: [LinkRun] = []
      var runStart = 0
      var runSpan = 0
      var runTarget = -1
      func closeRun() {
        guard runSpan > 0 else {
          return
        }
        runs.append(LinkRun(start: runStart, span: runSpan, target: runTarget))
        runSpan = 0
      }
      for (x, cell) in row.enumerated() {
        guard !cell.isContinuation else {
          continue
        }
        guard let hyperlink = cell.hyperlink else {
          closeRun()
          continue
        }
        let target: Int
        if let existing = targetIndices[hyperlink] {
          target = existing
        } else {
          target = linkTargets.count
          targetIndices[hyperlink] = target
          linkTargets.append(hyperlink)
        }
        let span = Self.visibleSpan(cell, at: x, width: gridSize.width)
        if runSpan > 0, runTarget == target, runStart + runSpan == x {
          runSpan += span
        } else {
          closeRun()
          runStart = x
          runSpan = span
          runTarget = target
        }
      }
      closeRun()
      if !runs.isEmpty {
        linkRows.append(LinkRow(y: y, runs: runs))
      }
    }
    return (linkRows, linkTargets)
  }

  /// Missing trailing rows are empty, both in keyframes and row replacement deltas.
  package func row(at index: Int) -> [RasterCell] {
    surface.cells.indices.contains(index) ? surface.cells[index] : []
  }

  /// A clipped lead retains its glyph but cannot claim columns outside the grid.
  /// Text tuples and hyperlink runs must describe the same occupied columns.
  package static func visibleSpan(_ cell: RasterCell, at column: Int, width: Int) -> Int {
    guard column >= 0, column < width else { return 0 }
    return min(max(1, cell.spanWidth), width - column)
  }

  /// The damaged row indexes a delta record re-transmits: unique, sorted,
  /// bounded to the grid.
  package var deltaRowIndexes: [Int] {
    guard let damage else {
      return []
    }
    return Array(Set(damage.textRows.map(\.row)))
      .filter { $0 >= 0 && $0 < gridSize.height }
      .sorted()
  }

  /// The single image pre-blend gate both hosts share: a compositing-tagged
  /// attachment resolves to its deterministic pre-blended PNG payload (or
  /// `nil` for the raw-source path). Each adapter keeps its own compositor
  /// instance so per-host cache behavior is unchanged.
  package static func blendedImagePayload(
    for attachment: RasterImageAttachment,
    compositor: ImageBlendCompositor,
    fallbackBackground: Color
  ) -> BlendedImageEncodedPayload? {
    compositor.encodedPNGPayload(
      for: attachment,
      fallbackBackground: fallbackBackground
    )
  }
}

/// Cross-frame encoding state for a delta-capable host wire: the persistent
/// style table, the transmitted-image dedup set, and the delta baseline.
/// Every transport that writes the host wire holds one: the browser, the
/// localhost WebHost and Android.
package struct HostWireEncodingState: Sendable {
  package let epochID: HostWireEpochID
  package var recordsEncoded: UInt64
  package var geometryRevisionsEnabled: Bool
  package var sharedViewportEnabled: Bool
  package var deltaEnabled: Bool
  /// Whether deltas may carry only the styles appended since their baseline,
  /// keyed by `stylesBase`. Negotiated, because the shape mis-indexes on a
  /// decoder that replaces its table wholesale.
  package var styleAppendEnabled: Bool
  /// Whether a full frame tells the client that the application is a debug
  /// build. A browser shows the application's runtime issues on the page then.
  package var announcesDebugBuild: Bool
  package var knownImageIDs: Set<ImageWireID>
  package var persistentStyles: HostWireStyleTable
  package var hasBaseline: Bool
  package var baselineSize: CellSize?
  /// Deduplicates the diagnostic during one uninterrupted omission episode.
  package var omitsAccessibility = false

  package init(
    deltaEnabled: Bool,
    geometryRevisionsEnabled: Bool = false,
    sharedViewportEnabled: Bool = false,
    styleAppendEnabled: Bool = false,
    announcesDebugBuild: Bool = false,
    knownImageIDs: Set<ImageWireID> = [],
    hasBaseline: Bool = false,
    baselineSize: CellSize? = nil,
    epochID: HostWireEpochID? = nil
  ) {
    self.epochID = epochID ?? nextHostWireEpochID()
    recordsEncoded = 0
    self.deltaEnabled = deltaEnabled
    self.geometryRevisionsEnabled = geometryRevisionsEnabled
    self.sharedViewportEnabled = sharedViewportEnabled
    self.styleAppendEnabled = styleAppendEnabled
    self.announcesDebugBuild = announcesDebugBuild
    self.knownImageIDs = knownImageIDs
    persistentStyles = HostWireStyleTable(gridSize: baselineSize)
    self.hasBaseline = hasBaseline
    self.baselineSize = baselineSize
  }
}

extension HostWireFrameModel {
  /// Whether this frame may ship as a delta against `state`'s baseline.
  /// Callers gate on `state.deltaEnabled` first; this decides the
  /// frame-shape half: a usable baseline of the same grid size and damage
  /// that does not demand a full repaint.
  package enum DeltaDecision {
    case full
    case delta(HostDamage)
  }

  package func deltaDecision(
    for state: HostWireEncodingState
  ) -> DeltaDecision {
    guard let damage,
      state.hasBaseline,
      let baselineSize = state.baselineSize,
      baselineSize == gridSize,
      !damage.requiresFullTextRepaint,
      !damage.requiresFullGraphicsReplay
    else {
      return .full
    }
    return .delta(damage)
  }

}

extension HostWireEncodingState {
  /// Advances and returns the generation for the next emitted record in this
  /// encoding epoch.
  package mutating func nextGen() -> HostWireGeneration {
    recordsEncoded &+= 1
    return HostWireGeneration(rawValue: recordsEncoded)
  }

  package mutating func requestResync(
    _ request: HostWireResyncRequest
  ) {
    switch request.scope {
    case .keyframe:
      hasBaseline = false
    case .images(let imageIDs):
      if imageIDs.isEmpty {
        knownImageIDs.removeAll(keepingCapacity: true)
      } else {
        knownImageIDs.subtract(imageIDs)
      }
    }
  }

  /// Re-anchors the delta baseline after a full-frame emission: the
  /// persistent style table restarts from the emitted frame's table.
  package mutating func rebaseline(
    onFrameStyles styles: HostWireStyleTable,
    gridSize: CellSize
  ) {
    persistentStyles = styles
    hasBaseline = true
    baselineSize = gridSize
  }

  /// Records that a delta frame was emitted, keeping the persistent style
  /// table accumulated by the delta rows.
  package mutating func recordDeltaBaseline(
    gridSize: CellSize
  ) {
    hasBaseline = true
    baselineSize = gridSize
  }
}
