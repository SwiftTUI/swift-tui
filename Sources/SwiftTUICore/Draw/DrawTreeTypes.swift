public struct PreformattedTextRun: Equatable, Sendable {
  public var content: String
  public var style: TextStyle

  public init(
    content: String,
    style: TextStyle = .init()
  ) {
    self.content = content
    self.style = style
  }
}

public struct PreformattedTextLine: Equatable, Sendable {
  public var runs: [PreformattedTextRun]

  public init(runs: [PreformattedTextRun]) {
    self.runs = Self.normalizedRuns(from: runs)
  }

  public var content: String {
    runs.map(\.content).joined()
  }

  private static func normalizedRuns(from runs: [PreformattedTextRun]) -> [PreformattedTextRun] {
    var normalized: [PreformattedTextRun] = []

    for run in runs where !run.content.isEmpty {
      if var previous = normalized.last, previous.style == run.style {
        previous.content += run.content
        normalized[normalized.count - 1] = previous
      } else {
        normalized.append(run)
      }
    }

    return normalized
  }
}

public indirect enum DrawCommand: Equatable, Sendable {
  case group(bounds: CellRect, children: [DrawCommand])
  case text(
    bounds: CellRect,
    content: String,
    style: TextStyle,
    lineLimit: Int?,
    truncationMode: TextTruncationMode,
    wrappingStrategy: TextWrappingStrategy
  )
  case preformattedText(
    bounds: CellRect,
    lines: [String],
    style: TextStyle
  )
  case styledPreformattedText(
    bounds: CellRect,
    lines: [PreformattedTextLine],
    style: TextStyle
  )
  case richText(
    bounds: CellRect,
    payload: RichTextPayload,
    lineLimit: Int?,
    truncationMode: TextTruncationMode,
    wrappingStrategy: TextWrappingStrategy
  )
  case image(bounds: CellRect, identity: Identity, payload: ImagePayload)
  case fill(
    bounds: CellRect,
    geometry: ShapeGeometry,
    insetAmount: Int,
    style: AnyShapeStyle,
    mode: ShapeFillMode
  )
  case stroke(
    bounds: CellRect,
    geometry: ShapeGeometry,
    insetAmount: Int,
    style: AnyShapeStyle,
    strokeStyle: StrokeStyle,
    strokeBorder: Bool,
    backgroundStyle: BorderBackgroundStyle? = nil
  )
  case rule(bounds: CellRect, style: AnyShapeStyle, strokeStyle: StrokeStyle, stackAxis: Axis?)
  /// A layout-reserved border drawn by the rasterizer into the cells
  /// that `LayoutBehavior.border(...)`
  /// reserved during layout. The outer `bounds` is the full wrapper frame.
  /// It includes the reserved border rows and columns.
  /// The rasterizer applies the display width for each border side as an inset.
  /// This calculation gives the interior region that the border surrounds.
  ///
  /// When `blend` is non-nil the rasterizer ignores the per-side
  /// `foreground` and instead samples a color for every perimeter cell
  /// from `BorderBlend.samplePerimeter(width:height:phase:)`, walking
  /// the cells clockwise.  `blendPhase` rotates the gradient start
  /// point around the perimeter for chasing-light animation.
  case border(
    bounds: CellRect,
    stroke: StrokeStyle,
    foreground: BorderEdgeStyle?,
    background: BorderBackgroundStyle?,
    blend: BorderBlend?,
    blendPhase: Double,
    sides: Edge.Set
  )
  /// The draw payload and cell bounds for a `Canvas` view.
  /// The rasterizer uses the cell bounds to set the size of a `CanvasGrid` buffer.
  /// Then it calls the user implementation of `CanvasDrawing.draw(into:)`.
  /// At paint time, the rasterizer resolves `foregroundStyle` to a concrete `Color`.
  /// It passes this color to `CanvasContext` as the initial foreground.
  case canvas(
    bounds: CellRect,
    payload: CanvasPayload,
    foregroundStyle: AnyShapeStyle
  )
  case foreignSurface(bounds: CellRect, payload: any ForeignSurfacePayload)
  case clip(bounds: CellRect, child: DrawCommand)
}

extension DrawCommand {
  // The switch has no `default`: a new case does not compile until it has an
  // arm here. With a `default`, a new case would compile and a value of it
  // would be unequal to itself.
  public static func == (lhs: DrawCommand, rhs: DrawCommand) -> Bool {
    switch lhs {
    case .group(let lhsBounds, let lhsChildren):
      guard case .group(let rhsBounds, let rhsChildren) = rhs else { return false }
      return lhsBounds == rhsBounds && lhsChildren == rhsChildren
    case .text(
      let lhsBounds,
      let lhsContent,
      let lhsStyle,
      let lhsLineLimit,
      let lhsTruncationMode,
      let lhsWrappingStrategy
    ):
      guard
        case .text(
          let rhsBounds,
          let rhsContent,
          let rhsStyle,
          let rhsLineLimit,
          let rhsTruncationMode,
          let rhsWrappingStrategy
        ) = rhs
      else { return false }
      return lhsBounds == rhsBounds
        && lhsContent == rhsContent
        && lhsStyle == rhsStyle
        && lhsLineLimit == rhsLineLimit
        && lhsTruncationMode == rhsTruncationMode
        && lhsWrappingStrategy == rhsWrappingStrategy
    case .preformattedText(let lhsBounds, let lhsLines, let lhsStyle):
      guard case .preformattedText(let rhsBounds, let rhsLines, let rhsStyle) = rhs
      else { return false }
      return lhsBounds == rhsBounds && lhsLines == rhsLines && lhsStyle == rhsStyle
    case .styledPreformattedText(let lhsBounds, let lhsLines, let lhsStyle):
      guard case .styledPreformattedText(let rhsBounds, let rhsLines, let rhsStyle) = rhs
      else { return false }
      return lhsBounds == rhsBounds && lhsLines == rhsLines && lhsStyle == rhsStyle
    case .richText(
      let lhsBounds,
      let lhsPayload,
      let lhsLineLimit,
      let lhsTruncationMode,
      let lhsWrappingStrategy
    ):
      guard
        case .richText(
          let rhsBounds,
          let rhsPayload,
          let rhsLineLimit,
          let rhsTruncationMode,
          let rhsWrappingStrategy
        ) = rhs
      else { return false }
      return lhsBounds == rhsBounds
        && lhsPayload == rhsPayload
        && lhsLineLimit == rhsLineLimit
        && lhsTruncationMode == rhsTruncationMode
        && lhsWrappingStrategy == rhsWrappingStrategy
    case .image(let lhsBounds, let lhsIdentity, let lhsPayload):
      guard case .image(let rhsBounds, let rhsIdentity, let rhsPayload) = rhs
      else { return false }
      return lhsBounds == rhsBounds && lhsIdentity == rhsIdentity && lhsPayload == rhsPayload
    case .fill(let lhsBounds, let lhsGeometry, let lhsInsetAmount, let lhsStyle, let lhsMode):
      guard
        case .fill(let rhsBounds, let rhsGeometry, let rhsInsetAmount, let rhsStyle, let rhsMode) =
          rhs
      else { return false }
      return lhsBounds == rhsBounds
        && lhsGeometry == rhsGeometry
        && lhsInsetAmount == rhsInsetAmount
        && lhsStyle == rhsStyle
        && lhsMode == rhsMode
    case .stroke(
      let lhsBounds,
      let lhsGeometry,
      let lhsInsetAmount,
      let lhsStyle,
      let lhsStrokeStyle,
      let lhsStrokeBorder,
      let lhsBackgroundStyle
    ):
      guard
        case .stroke(
          let rhsBounds,
          let rhsGeometry,
          let rhsInsetAmount,
          let rhsStyle,
          let rhsStrokeStyle,
          let rhsStrokeBorder,
          let rhsBackgroundStyle
        ) = rhs
      else { return false }
      return lhsBounds == rhsBounds
        && lhsGeometry == rhsGeometry
        && lhsInsetAmount == rhsInsetAmount
        && lhsStyle == rhsStyle
        && lhsStrokeStyle == rhsStrokeStyle
        && lhsStrokeBorder == rhsStrokeBorder
        && lhsBackgroundStyle == rhsBackgroundStyle
    case .rule(let lhsBounds, let lhsStyle, let lhsStrokeStyle, let lhsStackAxis):
      guard case .rule(let rhsBounds, let rhsStyle, let rhsStrokeStyle, let rhsStackAxis) = rhs
      else { return false }
      return lhsBounds == rhsBounds
        && lhsStyle == rhsStyle
        && lhsStrokeStyle == rhsStrokeStyle
        && lhsStackAxis == rhsStackAxis
    case .border(
      let lhsBounds,
      let lhsSet,
      let lhsForeground,
      let lhsBackground,
      let lhsBlend,
      let lhsBlendPhase,
      let lhsSides
    ):
      guard
        case .border(
          let rhsBounds,
          let rhsSet,
          let rhsForeground,
          let rhsBackground,
          let rhsBlend,
          let rhsBlendPhase,
          let rhsSides
        ) = rhs
      else { return false }
      return lhsBounds == rhsBounds
        && lhsSet == rhsSet
        && lhsForeground == rhsForeground
        && lhsBackground == rhsBackground
        && lhsBlend == rhsBlend
        && lhsBlendPhase == rhsBlendPhase
        && lhsSides == rhsSides
    case .canvas(let lhsBounds, let lhsPayload, let lhsForegroundStyle):
      guard case .canvas(let rhsBounds, let rhsPayload, let rhsForegroundStyle) = rhs
      else { return false }
      return lhsBounds == rhsBounds
        && lhsPayload == rhsPayload
        && lhsForegroundStyle == rhsForegroundStyle
    case .foreignSurface(let lhsBounds, let lhsPayload):
      guard case .foreignSurface(let rhsBounds, let rhsPayload) = rhs else { return false }
      // The grid is all the rasterizer paints, and `DrawPayload` compares it
      // the same way.
      return lhsBounds == rhsBounds && lhsPayload.grid == rhsPayload.grid
    case .clip(let lhsBounds, let lhsChild):
      guard case .clip(let rhsBounds, let rhsChild) = rhs else { return false }
      return lhsBounds == rhsBounds && lhsChild == rhsChild
    }
  }
}

/// A node in the draw tree emitted before rasterization.
///
/// Draw extraction owns lowered paint commands, post-child paint commands, and
/// the style/environment snapshots rasterization needs to paint those commands.
/// Geometry and resolved metadata are read from the current placed tree and
/// projected here; `DrawNode` is not a layout reuse source or a semantic source
/// of truth.
package struct DrawNode: Equatable, Sendable {
  package var viewNodeID: ViewNodeID?
  package var identity: Identity
  package var environmentSnapshot: EnvironmentSnapshot
  package var bounds: CellRect {
    didSet { recomputeSubtreeAggregates() }
  }
  package var clipBounds: CellRect?
  package var metadata: DrawMetadata {
    didSet { recomputeSubtreeAggregates() }
  }
  package var drawEffects: DrawEffects {
    didSet { recomputeSubtreeAggregates() }
  }
  package var commands: [DrawCommand] {
    didSet { recomputeSubtreeAggregates() }
  }
  /// Commands that must paint **after** this node's children have been
  /// fully painted.  Used by features that overdraw their children, such
  /// as inset-placement borders whose edge glyphs occupy the outermost
  /// cells of the child's frame and must therefore win the paint order
  /// against the child's own content.  Most nodes leave this empty.
  package var postCommands: [DrawCommand] {
    didSet { recomputeSubtreeAggregates() }
  }
  #if os(WASI)
    @SegmentedChildren
  #endif
  package var children: [DrawNode] {
    didSet {
      recomputeSubtreeAggregates()
    }
  }
  // Pack extraction context in the low bit and the shape-clip flag in the sign
  // without widening this hot value beyond its 256-byte stack budget.
  private var subtreeNodeSummary: Int
  package var subtreeNodeCount: Int { abs(subtreeNodeSummary) >> 5 }
  package var hasInheritedDrawContext: Bool { abs(subtreeNodeSummary) & 1 != 0 }
  package var subtreeHasCellEffect: Bool { abs(subtreeNodeSummary) & 2 != 0 }
  package var isTransient: Bool { abs(subtreeNodeSummary) & 4 != 0 }
  package var subtreeDrawsInViewport: Bool { abs(subtreeNodeSummary) & 8 != 0 }
  package var subtreeHasPreparedCells: Bool { abs(subtreeNodeSummary) & 16 != 0 }
  package var subtreeHasShapeClip: Bool { subtreeNodeSummary < 0 }
  /// The absolute union of this node's layout and paint bounds and every descendant's
  /// `subtreeBounds`. `.offset`/`.position` bake their translation into the
  /// *child's* absolute bounds (the wrapper keeps its own slot), so a node's own
  /// `bounds` is not a sound basis for the incremental-repaint row cull: a
  /// translated descendant can paint rows far outside its ancestor's slot. The
  /// cull must test this subtree extent instead. For normally-contained layouts
  /// children sit within the parent, so `subtreeBounds == bounds` and the cull is
  /// unchanged.
  package private(set) var subtreeBounds: CellRect

  package init(
    viewNodeID: ViewNodeID? = nil,
    identity: Identity,
    environmentSnapshot: EnvironmentSnapshot = .init(),
    bounds: CellRect,
    clipBounds: CellRect? = nil,
    metadata: DrawMetadata = .init(),
    drawEffects: DrawEffects = .init(),
    commands: [DrawCommand] = [],
    postCommands: [DrawCommand] = [],
    children: [DrawNode] = [],
    hasInheritedDrawContext: Bool = false,
    isTransient: Bool = false
  ) {
    self.viewNodeID = viewNodeID
    self.identity = identity
    self.environmentSnapshot = environmentSnapshot
    self.bounds = bounds
    self.clipBounds = clipBounds
    self.metadata = metadata
    self.drawEffects = drawEffects
    self.commands = commands
    self.postCommands = postCommands
    self.children = children
    subtreeNodeSummary = 32 | (hasInheritedDrawContext ? 1 : 0) | (isTransient ? 4 : 0)
    subtreeBounds = bounds
    recomputeSubtreeAggregates()
  }

  /// Own ink can extend beyond the layout slot (for example a negative
  /// shape inset). Both surface allocation and damage use this same extent.
  package var paintBounds: CellRect {
    var result = bounds
    for command in commands + postCommands {
      for ink in command.inkRects { result = result.union(ink) }
    }
    for effect in drawEffects.ordered {
      guard case .cellLayer(let pass) = effect else { continue }
      switch pass.shader.region {
      case .source, .viewport: break
      case .rect(let local):
        result = result.union(
          CellRect(
            origin: .init(
              x: SaturatingConversion.adding(bounds.origin.x, local.origin.x),
              y: SaturatingConversion.adding(bounds.origin.y, local.origin.y)), size: local.size))
      case .outset(let x, let y):
        let dx = max(0, x)
        let dy = max(0, y)
        let left = SaturatingConversion.subtracting(bounds.origin.x, dx)
        let top = SaturatingConversion.subtracting(bounds.origin.y, dy)
        let right = SaturatingConversion.adding(bounds.maxX, dx)
        let bottom = SaturatingConversion.adding(bounds.maxY, dy)
        let width = right.subtractingReportingOverflow(left)
        let height = bottom.subtractingReportingOverflow(top)
        // The viewport flag handles an unrepresentable outset. A truncated
        // rectangle here could displace the finite subtree entirely offscreen.
        guard !width.overflow, !height.overflow else { continue }
        result = result.union(
          CellRect(
            origin: .init(x: left, y: top),
            size: .init(width: width.partialValue, height: height.partialValue)))
      }
    }
    return result
  }

  private mutating func recomputeSubtreeAggregates() {
    var count = 1
    var hasShapeClip = !metadata.shapeClips.isEmpty
    var hasCellEffect = drawEffects.ordered.contains {
      if case .cellLayer = $0 { true } else { false }
    }
    var hasPreparedCells =
      hasCellEffect
      && drawEffects.ordered.contains {
        if case .cellLayer(let pass) = $0, case .prepared = pass.shader.program { return true }
        return false
      }
    var drawsInViewport = drawEffects.ordered.contains {
      guard case .cellLayer(let pass) = $0 else { return false }
      switch pass.shader.region {
      case .viewport: return true
      case .outset(let dx, let dy):
        // An extent wider than Int.max cannot be represented by a CellRect.
        // Defer the cull to the viewport-clipped region calculation.
        func overflows(_ start: Int, _ end: Int, _ distance: Int) -> Bool {
          let left = SaturatingConversion.subtracting(start, max(0, distance))
          let right = SaturatingConversion.adding(end, max(0, distance))
          return right.subtractingReportingOverflow(left).overflow
        }
        return overflows(bounds.origin.x, bounds.maxX, dx)
          || overflows(bounds.origin.y, bounds.maxY, dy)
      default: return false
      }
    }
    var extent = paintBounds
    for child in children {
      count += child.subtreeNodeCount
      hasShapeClip = hasShapeClip || child.subtreeHasShapeClip
      hasCellEffect = hasCellEffect || child.subtreeHasCellEffect
      hasPreparedCells = hasPreparedCells || child.subtreeHasPreparedCells
      drawsInViewport = drawsInViewport || child.subtreeDrawsInViewport
      extent = extent.union(child.subtreeBounds)
    }
    let summary =
      (count << 5) | (hasInheritedDrawContext ? 1 : 0) | (hasCellEffect ? 2 : 0)
      | (isTransient ? 4 : 0) | (drawsInViewport ? 8 : 0) | (hasPreparedCells ? 16 : 0)
    subtreeNodeSummary = hasShapeClip ? -summary : summary
    subtreeBounds = extent
  }
}

extension DrawNode {
  /// Whether two draw nodes paint identically *ignoring their children*.
  ///
  /// Rasterization is a pure function of the draw tree, so two nodes that agree
  /// here write the same cells. The incremental-damage producer uses this to
  /// keep an ancestor of a changed descendant from damaging its own (typically
  /// much larger) slot: the ancestor is walked into, not painted over.
  ///
  /// Mirrors the stored properties minus `children` and the derived subtree
  /// aggregates; keep the two in step. `DrawNodePaintProjectionTotalityTests`
  /// fails on any stored field that is neither compared here nor explicitly
  /// exempted there.
  package func paintProjectionEquals(
    _ other: DrawNode
  ) -> Bool {
    identity == other.identity
      && bounds == other.bounds
      && clipBounds == other.clipBounds
      && metadata == other.metadata
      && drawEffects == other.drawEffects
      && isTransient == other.isTransient
      && commands == other.commands
      && postCommands == other.postCommands
      && environmentSnapshot == other.environmentSnapshot
  }
}

extension DrawNode: DeeplyNestedValueTree {
  /// `children` *is* the storage here, so the drain pays one
  /// `recomputeSubtreeAggregates` on the root being drained and touches no
  /// other node. Measured teardown bound without the flatten: 248 B inline,
  /// ~267 B of stack per level, depth (1952, 1984] on a 512 KiB worker stack —
  /// the same cliff class as `MeasuredNode`/`PlacedNode`, and reachable from
  /// the retained previous-frame draw products, not just live frame trees.
  package var _treeChildren: [DrawNode] {
    get { children }
    set { children = newValue }
  }
}

#if os(WASI)
  extension DrawNode: SegmentedTreeNode {
    package var unprotectedChildDepth: UInt8 { $children }
  }
#endif
