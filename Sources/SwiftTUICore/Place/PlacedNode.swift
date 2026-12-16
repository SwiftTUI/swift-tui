@_spi(Testing) import SwiftTUIPrimitives

/// Semantic role assigned to a placed node for extraction and rendering.
package enum SemanticRole: String, Equatable, Sendable {
  case generic
  case container
  case control
  case scroll
  case overlay
}

/// Resolved-to-placed metadata projection.
///
/// Placement owns geometry, but semantics, draw, lifecycle, and animation still
/// need a current snapshot of selected resolved metadata after retained
/// placement reuse. This value names that projection and is the only
/// construction/synchronization path for mirrors copied from `ResolvedNode` into
/// `PlacedNode`. It deliberately does not prescribe `PlacedNode`'s physical
/// storage shape.
package struct PlacedNodeResolvedMetadata: Equatable, Sendable {
  package var viewNodeID: ViewNodeID?
  /// The resolved node's identity. A placement reuse pairs cached
  /// placed nodes with current resolved nodes positionally, and a pure
  /// identity move (two content-identical siblings swapping order — an open
  /// menu's duplicate-label rows reversing) is invisible to the geometry
  /// gate: `placementEquivalence` reports `.geometryReusable` and relies on
  /// this projection to refresh every resolved mirror. Omitting identity
  /// here left the reused placed subtree carrying the STALE identities, so
  /// hit regions dispatched the departed occurrence's identity (menu-023).
  /// `.identical` (the sync-skip fast path) proves identity equality per
  /// node, so it can never serve a stale identity.
  package var identity: Identity
  package var kind: NodeKind
  package var environmentSnapshot: EnvironmentSnapshot
  package var semanticRole: SemanticRole
  package var layoutMetadata: LayoutMetadata
  package var drawMetadata: DrawMetadata
  package var drawEffects: DrawEffects
  package var surfaceComposition: SurfaceCompositionMetadata
  package var semanticMetadata: SemanticMetadata
  package var lifecycleMetadata: LifecycleMetadata
  package var drawPayload: DrawPayload
  package var layoutBehavior: LayoutBehavior
  package var isTransient: Bool
  package var matchedGeometry: MatchedGeometryConfig?
  /// The transaction under which a property was written that layout realizes
  /// and the frame tail animates.
  package var realizedAnimationTransaction: TransactionSnapshot?

  package init(
    viewNodeID: ViewNodeID? = nil,
    identity: Identity = .init(components: [String]()),
    kind: NodeKind = .view(.unknown),
    environmentSnapshot: EnvironmentSnapshot = .init(),
    semanticRole: SemanticRole = .generic,
    layoutMetadata: LayoutMetadata = .init(),
    drawMetadata: DrawMetadata = DrawMetadata(),
    drawEffects: DrawEffects = .init(),
    surfaceComposition: SurfaceCompositionMetadata = .normal,
    semanticMetadata: SemanticMetadata = SemanticMetadata(),
    lifecycleMetadata: LifecycleMetadata = .init(),
    drawPayload: DrawPayload = .none,
    layoutBehavior: LayoutBehavior = .intrinsic,
    isTransient: Bool = false,
    matchedGeometry: MatchedGeometryConfig? = nil,
    realizedAnimationTransaction: TransactionSnapshot? = nil
  ) {
    self.viewNodeID = viewNodeID
    self.identity = identity
    self.kind = kind
    self.environmentSnapshot = environmentSnapshot
    self.semanticRole = semanticRole
    self.layoutMetadata = layoutMetadata
    self.drawMetadata = drawMetadata
    self.drawEffects = drawEffects
    self.surfaceComposition = surfaceComposition
    self.semanticMetadata = semanticMetadata
    self.lifecycleMetadata = lifecycleMetadata
    self.drawPayload = drawPayload
    self.layoutBehavior = layoutBehavior
    self.isTransient = isTransient
    self.matchedGeometry = matchedGeometry
    self.realizedAnimationTransaction = realizedAnimationTransaction
  }

  package init(
    resolved: ResolvedNode,
    semanticRole: SemanticRole
  ) {
    self.init(
      viewNodeID: resolved.viewNodeID,
      identity: resolved.identity,
      kind: resolved.kind,
      environmentSnapshot: resolved.environmentSnapshot,
      semanticRole: semanticRole,
      layoutMetadata: resolved.layoutMetadata,
      drawMetadata: resolved.drawMetadata,
      drawEffects: resolved.drawEffects,
      surfaceComposition: resolved.surfaceComposition,
      semanticMetadata: resolved.semanticMetadata,
      lifecycleMetadata: resolved.lifecycleMetadata,
      drawPayload: resolved.drawPayload,
      layoutBehavior: resolved.layoutBehavior,
      isTransient: resolved.isTransient,
      matchedGeometry: resolved.matchedGeometry,
      realizedAnimationTransaction: resolved.drawEffects.hasPlacement
        || resolved.drawMetadata.baseStyle.explicitOpacity != nil
        || resolved.kind == .view(.offset)
        || resolved.drawMetadata.contentTransition != nil
        || (resolved.drawPayload != .none && resolved.environmentSnapshot.style.tintStyle != nil)
        ? resolved.transactionSnapshot : nil
    )
  }
}

/// Estimated frame for a lazy container's never-placed child, derived from
/// the container's allocation snapshot at place time. The offsets are the
/// exact frames placement would assign, so a `scrollTo` aimed at an
/// out-of-window row can target the estimate and let materialization catch
/// up once the viewport arrives.
package struct LazyChildScrollEstimate: Equatable, Sendable {
  package var isEstimated: Bool = true
  package var identity: Identity
  package var rect: CellRect

  package init(identity: Identity, rect: CellRect) {
    self.identity = identity
    self.rect = rect
  }
}

/// Sparse placement products and animation intent kept out of `PlacedNode`'s inline footprint.
///
/// Deep placed trees are destroyed recursively by Swift value semantics, so
/// adding another inline field to `PlacedNode` can exhaust the thread stack at
/// otherwise-supported depths. Grouping sparse allocation products behind one
/// copy-on-write box keeps the recursive node size stable.
package struct PlacedNodePlacementMetadata: Equatable, Sendable {
  package var lazyChildScrollEstimates: [LazyChildScrollEstimate]?
  /// The lazy allocation that produced this node's placement. Windowed
  /// measurement retains it through the placed tree because indexed lazy
  /// nodes intentionally do not embed their realized rows in the measured
  /// tree and therefore may be absent from its retained index.
  package var lazyStackAllocationSnapshot: LazyStackAllocationSnapshot?
  /// The viewport that selected and refined the actual placed fragments.
  package var indexedContainerPlacementViewport: ScrollViewportContext?
  package var scrollAnchorCorrection: LazyScrollAnchorCorrection? = nil
  package var hostedCollectionTableColumnWidths: [Int]?
  package var scrollViewportRect: CellRect?
  /// Viewport explicitly chosen by the parent layout for this content child.
  package var parentScrollViewportRect: CellRect?
  package var hostedListVisibleLayout: ListVisibleLayout?
  package var hostedTableVisibleLayout: TableVisibleLayout?
  package var realizedAnimationTransaction: TransactionSnapshot?

  package var isEmpty: Bool {
    lazyChildScrollEstimates == nil && lazyStackAllocationSnapshot == nil
      && indexedContainerPlacementViewport == nil
      && scrollAnchorCorrection == nil
      && hostedCollectionTableColumnWidths == nil
      && scrollViewportRect == nil && parentScrollViewportRect == nil
      && hostedListVisibleLayout == nil
      && hostedTableVisibleLayout == nil
      && realizedAnimationTransaction == nil
  }
}

/// A node after layout has assigned concrete bounds.
///
/// Placement owns final bounds, content bounds, clipping, child placement,
/// and subtree counts. A node has no z-index: the draw walk visits `children`
/// in order, so a later child draws over an earlier one. The resolved-derived
/// fields are projections refreshed through `PlacedNodeResolvedMetadata`;
/// they are not independent sources of resolved truth.
package struct PlacedNode: Equatable, Sendable {
  package var viewNodeID: ViewNodeID?
  package var identity: Identity
  package var kind: NodeKind
  package var environmentSnapshot: EnvironmentSnapshot
  package var bounds: CellRect {
    didSet {
      recomputeSubtreeAggregates()
    }
  }
  package var contentBounds: CellRect
  /// A nested scroll owns its overflow; ancestors see its allocated viewport.
  /// Its full content bounds remain available to its own routes and indicators.
  package var contentBoundsForParent: CellRect {
    semanticMetadata.scrollRole == nil ? contentBounds : bounds
  }
  package var clipBounds: CellRect?
  #if os(WASI)
    @SegmentedChildren
  #endif
  package var children: [PlacedNode] {
    didSet {
      recomputeSubtreeAggregates()
    }
  }
  package var semanticRole: SemanticRole
  package var layoutMetadata: LayoutMetadata
  package var drawMetadata: DrawMetadata
  package var drawEffects: DrawEffects
  package var surfaceComposition: SurfaceCompositionMetadata
  private var _semanticMetadata: Boxed<SemanticMetadata>?
  package var semanticMetadata: SemanticMetadata {
    // Borrowed, not copied: the semantics walk reads several fields of every
    // node, and a copy retains and releases each of the value's references.
    _read {
      if let boxed = _semanticMetadata {
        yield boxed.value
      } else {
        yield defaultSemanticMetadata
      }
    }
    set {
      if newValue == SemanticMetadata() {
        _semanticMetadata = nil
      } else {
        _semanticMetadata = Boxed(newValue)
      }
    }
    _modify {
      if _semanticMetadata == nil {
        _semanticMetadata = Boxed(SemanticMetadata())
      }
      defer {
        if _semanticMetadata?.value == SemanticMetadata() {
          _semanticMetadata = nil
        }
      }
      yield &_semanticMetadata!.value
    }
  }
  package var lifecycleMetadata: LifecycleMetadata
  package var drawPayload: DrawPayload
  /// Mirror of ``ResolvedNode/layoutBehavior`` for cases that need to
  /// flow through to the draw extractor / rasterizer (currently just
  /// `LayoutBehavior.border(...)`).
  ///
  /// Boxed and optional on purpose — storing a bare `LayoutBehavior`
  /// inline would grow ``PlacedNode`` by ~1.6 kB per node (because
  /// `LayoutBehavior` has non-indirect large cases like `.stack` and
  /// `.flexibleFrame`) and recursively destroying deep trees would
  /// then overflow the thread stack. `nil` is the common case: only
  /// border wrappers actually populate this field.
  package var _boxedLayoutBehavior: Boxed<LayoutBehavior>?
  package var layoutBehavior: LayoutBehavior {
    _read {
      if let boxed = _boxedLayoutBehavior {
        yield boxed.value
      } else {
        yield intrinsicLayoutBehavior
      }
    }
    set {
      if case .intrinsic = newValue {
        _boxedLayoutBehavior = nil
      } else {
        _boxedLayoutBehavior = Boxed(newValue)
      }
    }
  }
  package private(set) var subtreeNodeCount: Int
  /// The absolute union of this node's `bounds` and every descendant's
  /// `subtreeBounds`. `.offset`/`.position` bake their translation into the
  /// *child's* absolute bounds (the wrapper keeps its own slot), so a node's
  /// own `bounds` is not a sound basis for a reuse hint: a translated
  /// descendant can paint rows far outside its ancestor's slot. Damage
  /// producers must use this subtree extent. For normally-contained layouts
  /// children sit within the parent, so `subtreeBounds == bounds`. Mirrors
  /// ``DrawNode/subtreeBounds``; kept fresh by the `bounds`/`children`
  /// `didSet` recomputes (the animation overlay translates bounds in place
  /// after construction).
  package private(set) var subtreeBounds: CellRect
  /// Mirror of ``ResolvedNode/isTransient``.  Set by the animation
  /// controller's removal-overlay injection path, propagated through
  /// measure and place by the layout engine, and filtered out by the
  /// semantic extractor and every other consumer whose state must
  /// track only the committed tree.
  package var isTransient: Bool = false
  /// Mirror of ``ResolvedNode/matchedGeometry``.  Propagated from
  /// the resolved tree by the layout engine so the animation
  /// controller can compute matched-geometry bounds during
  /// capture+diff.
  package var matchedGeometry: MatchedGeometryConfig?
  /// Estimated frames for this lazy container's never-placed children —
  /// see ``LazyChildScrollEstimate``. Populated only on lazy containers
  /// whose allocation covers more children than the visible window placed;
  /// `nil` everywhere else.
  private var _placementMetadata: Boxed<PlacedNodePlacementMetadata>?
  package var placementMetadata: PlacedNodePlacementMetadata {
    _read {
      if let boxed = _placementMetadata {
        yield boxed.value
      } else {
        yield emptyPlacementMetadata
      }
    }
    set {
      _placementMetadata = newValue.isEmpty ? nil : Boxed(newValue)
    }
  }
  package var realizedAnimationTransaction: TransactionSnapshot? {
    get { placementMetadata.realizedAnimationTransaction }
    set {
      var metadata = placementMetadata
      metadata.realizedAnimationTransaction = newValue
      placementMetadata = metadata
    }
  }
  package var lazyChildScrollEstimates: [LazyChildScrollEstimate]? {
    get { placementMetadata.lazyChildScrollEstimates }
    set {
      var metadata = placementMetadata
      metadata.lazyChildScrollEstimates = newValue
      placementMetadata = metadata
    }
  }
  package var lazyStackAllocationSnapshot: LazyStackAllocationSnapshot? {
    get { placementMetadata.lazyStackAllocationSnapshot }
    set {
      var metadata = placementMetadata
      metadata.lazyStackAllocationSnapshot = newValue
      placementMetadata = metadata
    }
  }
  /// Measurement-discovered auto widths for an indexed hosted Table.
  package var hostedCollectionTableColumnWidths: [Int]? {
    get { placementMetadata.hostedCollectionTableColumnWidths }
    set {
      var metadata = placementMetadata
      metadata.hostedCollectionTableColumnWidths = newValue
      placementMetadata = metadata
    }
  }
  /// The measure-derived visible layout for a hosted List, translated into
  /// absolute coordinates. Draw and semantics consume this rather than
  /// re-deriving their own, which is what keeps a tall row's marker,
  /// separator, semantics rect, and content on the same cells.
  package var hostedListVisibleLayout: ListVisibleLayout? {
    get { placementMetadata.hostedListVisibleLayout }
    set {
      var metadata = placementMetadata
      metadata.hostedListVisibleLayout = newValue
      placementMetadata = metadata
    }
  }
  /// The measure-derived visible layout for a hosted Table, translated into
  /// absolute coordinates — the table twin of ``hostedListVisibleLayout``.
  package var hostedTableVisibleLayout: TableVisibleLayout? {
    get { placementMetadata.hostedTableVisibleLayout }
    set {
      var metadata = placementMetadata
      metadata.hostedTableVisibleLayout = newValue
      placementMetadata = metadata
    }
  }
  /// The rect scroll routing should treat as this node's viewport, when that
  /// differs from `bounds`.
  ///
  /// A hosted collection draws its rows into an INSET sub-rect of its bounds:
  /// container chrome takes a border row, content insets take more, and the
  /// overflow indicators claim two more lines. Publishing `bounds` as the
  /// viewport makes every scroll consumer — focus-reveal above all — believe
  /// two or three more rows are visible than are actually drawn, so it starts
  /// scrolling while the target is still on screen. Publishing the drawn rect
  /// makes the scroll registry and the collection's own window agree.
  package var scrollViewportRect: CellRect? {
    get { placementMetadata.scrollViewportRect }
    set {
      var metadata = placementMetadata
      metadata.scrollViewportRect = newValue
      placementMetadata = metadata
    }
  }
  package var resolvedMetadata: PlacedNodeResolvedMetadata {
    get {
      PlacedNodeResolvedMetadata(
        viewNodeID: viewNodeID,
        identity: identity,
        kind: kind,
        environmentSnapshot: environmentSnapshot,
        semanticRole: semanticRole,
        layoutMetadata: layoutMetadata,
        drawMetadata: drawMetadata,
        drawEffects: drawEffects,
        surfaceComposition: surfaceComposition,
        semanticMetadata: semanticMetadata,
        lifecycleMetadata: lifecycleMetadata,
        drawPayload: drawPayload,
        layoutBehavior: layoutBehavior,
        isTransient: isTransient,
        matchedGeometry: matchedGeometry,
        realizedAnimationTransaction: realizedAnimationTransaction
      )
    }
    set {
      applyResolvedMetadata(newValue)
    }
  }

  package init(
    viewNodeID: ViewNodeID? = nil,
    identity: Identity,
    resolvedMetadata: PlacedNodeResolvedMetadata,
    bounds: CellRect,
    contentBounds: CellRect? = nil,
    clipBounds: CellRect? = nil,
    children: [PlacedNode] = []
  ) {
    self.init(
      viewNodeID: viewNodeID ?? resolvedMetadata.viewNodeID,
      identity: identity,
      kind: resolvedMetadata.kind,
      environmentSnapshot: resolvedMetadata.environmentSnapshot,
      bounds: bounds,
      contentBounds: contentBounds,
      clipBounds: clipBounds,
      children: children,
      semanticRole: resolvedMetadata.semanticRole,
      layoutMetadata: resolvedMetadata.layoutMetadata,
      drawMetadata: resolvedMetadata.drawMetadata,
      drawEffects: resolvedMetadata.drawEffects,
      surfaceComposition: resolvedMetadata.surfaceComposition,
      semanticMetadata: resolvedMetadata.semanticMetadata,
      lifecycleMetadata: resolvedMetadata.lifecycleMetadata,
      drawPayload: resolvedMetadata.drawPayload,
      layoutBehavior: resolvedMetadata.layoutBehavior,
      isTransient: resolvedMetadata.isTransient,
      matchedGeometry: resolvedMetadata.matchedGeometry
    )
    realizedAnimationTransaction = resolvedMetadata.realizedAnimationTransaction
  }

  package init(
    viewNodeID: ViewNodeID? = nil,
    identity: Identity,
    kind: NodeKind = .view(.unknown),
    environmentSnapshot: EnvironmentSnapshot = .init(),
    bounds: CellRect,
    contentBounds: CellRect? = nil,
    clipBounds: CellRect? = nil,
    children: [PlacedNode] = [],
    semanticRole: SemanticRole = .generic,
    layoutMetadata: LayoutMetadata = .init(),
    drawMetadata: DrawMetadata = DrawMetadata(),
    drawEffects: DrawEffects = .init(),
    surfaceComposition: SurfaceCompositionMetadata = .normal,
    semanticMetadata: SemanticMetadata = SemanticMetadata(),
    lifecycleMetadata: LifecycleMetadata = .init(),
    drawPayload: DrawPayload = .none,
    layoutBehavior: LayoutBehavior = .intrinsic,
    isTransient: Bool = false,
    matchedGeometry: MatchedGeometryConfig? = nil
  ) {
    self.viewNodeID = viewNodeID
    self.identity = identity
    self.kind = kind
    self.environmentSnapshot = environmentSnapshot
    self.bounds = bounds
    self.contentBounds = contentBounds ?? bounds
    self.clipBounds = clipBounds
    self.children = children
    self.semanticRole = semanticRole
    self.layoutMetadata = layoutMetadata
    self.drawMetadata = drawMetadata
    self.drawEffects = drawEffects
    self.surfaceComposition = surfaceComposition
    if semanticMetadata == SemanticMetadata() {
      _semanticMetadata = nil
    } else {
      _semanticMetadata = Boxed(semanticMetadata)
    }
    self.lifecycleMetadata = lifecycleMetadata
    self.drawPayload = drawPayload
    if case .intrinsic = layoutBehavior {
      _boxedLayoutBehavior = nil
    } else {
      _boxedLayoutBehavior = Boxed(layoutBehavior)
    }
    self.isTransient = isTransient
    self.matchedGeometry = matchedGeometry
    _placementMetadata = nil
    subtreeNodeCount = 1
    subtreeBounds = bounds
    recomputeSubtreeAggregates()
  }

  private mutating func applyResolvedMetadata(_ metadata: PlacedNodeResolvedMetadata) {
    viewNodeID = metadata.viewNodeID
    identity = metadata.identity
    kind = metadata.kind
    environmentSnapshot = metadata.environmentSnapshot
    semanticRole = metadata.semanticRole
    layoutMetadata = metadata.layoutMetadata
    drawMetadata = metadata.drawMetadata
    drawEffects = metadata.drawEffects
    surfaceComposition = metadata.surfaceComposition
    semanticMetadata = metadata.semanticMetadata
    lifecycleMetadata = metadata.lifecycleMetadata
    drawPayload = metadata.drawPayload
    layoutBehavior = metadata.layoutBehavior
    isTransient = metadata.isTransient
    matchedGeometry = metadata.matchedGeometry
    realizedAnimationTransaction = metadata.realizedAnimationTransaction
  }

  private mutating func recomputeSubtreeAggregates() {
    var count = 1
    var extent = bounds
    for child in children {
      count += child.subtreeNodeCount
      extent = extent.union(child.subtreeBounds)
    }
    subtreeNodeCount = count
    subtreeBounds = extent
  }

  package mutating func synchronizeResolvedPhaseMetadata(
    from resolved: ResolvedNode,
    semanticRole: SemanticRole
  ) {
    resolvedMetadata = .init(resolved: resolved, semanticRole: semanticRole)
  }

  package func collectLifecycleNodes(
    into nodes: inout [LifecycleStateNode]
  ) {
    var stack: [PlacedNode] = [self]
    while let node = stack.popLast() {
      // Transient (animation removal overlay) subtrees do not
      // participate in the lifecycle coordinator.  Their onAppear /
      // onDisappear / task closures already fired against the
      // committed tree's lifetime, and the exit animation is a
      // purely visual afterimage.
      if node.isTransient { continue }
      if !node.lifecycleMetadata.isEmpty {
        nodes.append(
          LifecycleStateNode(
            identity: node.identity,
            appearHandlerIDs: node.lifecycleMetadata.appearIDs,
            disappearHandlerIDs: node.lifecycleMetadata.disappearIDs,
            tasks: node.lifecycleMetadata.tasks
          )
        )
      }

      for child in node.children.reversed() {
        stack.append(child)
      }
    }
  }
}

extension PlacedNode {
  /// Explicit, iterative `==`.
  ///
  /// `children ==` recursed through array equality, which is invisible at the
  /// call site and reachable over unbounded-depth placed trees. Converted
  /// regardless of the current caller inventory: enumerating "who compares a
  /// deep tree" is exactly the fragile analysis this work exists to delete.
  /// Same field set; conjunct order is not observable, so `subtreeNodeCount`
  /// moves first as an O(1) early-out.
  package static func == (lhs: Self, rhs: Self) -> Bool {
    var pending: [(Self, Self)] = [(lhs, rhs)]
    while let (lhs, rhs) = pending.popLast() {
      guard Self.haveEqualNodeFields(lhs, rhs) else { return false }
      for index in lhs.children.indices.reversed() {
        pending.append((lhs.children[index], rhs.children[index]))
      }
    }
    return true
  }

  /// The retained index compares children separately so it can propagate a
  /// changed leaf to its ancestors without re-comparing the entire subtree.
  static func haveEqualNodeFields(_ lhs: Self, _ rhs: Self) -> Bool {
    guard
      lhs.subtreeNodeCount == rhs.subtreeNodeCount,
      lhs.identity == rhs.identity,
      lhs.kind == rhs.kind,
      lhs.environmentSnapshot == rhs.environmentSnapshot,
      lhs.bounds == rhs.bounds,
      lhs.contentBounds == rhs.contentBounds,
      lhs.clipBounds == rhs.clipBounds,
      lhs.children.count == rhs.children.count,
      lhs.semanticRole == rhs.semanticRole,
      lhs.layoutMetadata == rhs.layoutMetadata,
      lhs.drawMetadata == rhs.drawMetadata,
      lhs.drawEffects == rhs.drawEffects,
      lhs.surfaceComposition == rhs.surfaceComposition,
      lhs.semanticMetadata == rhs.semanticMetadata,
      lhs.lifecycleMetadata == rhs.lifecycleMetadata,
      lhs.drawPayload == rhs.drawPayload,
      lhs.layoutBehavior == rhs.layoutBehavior,
      lhs.isTransient == rhs.isTransient,
      lhs.matchedGeometry == rhs.matchedGeometry,
      lhs.placementMetadata == rhs.placementMetadata
    else {
      return false
    }
    return true
  }
}

extension PlacedNode: DeeplyNestedValueTree {
  package var _treeChildren: [PlacedNode] {
    get { children }
    set { children = newValue }
  }
}

// The values a placed node's boxed fields read as while unset. File-scoped so
// the accessors can lend them without building a value per read.
private let defaultSemanticMetadata = SemanticMetadata()
private let intrinsicLayoutBehavior = LayoutBehavior.intrinsic
private let emptyPlacementMetadata = PlacedNodePlacementMetadata()

#if os(WASI)
  extension PlacedNode: SegmentedTreeNode {
    package var unprotectedChildDepth: UInt8 { $children }
  }
#endif
