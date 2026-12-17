/// Everything one semantic walk collects from a placed tree.
private struct SemanticCollection {
  var interactionRegions: [InteractionRegion] = []
  var focusRegions: [FocusRegion] = []
  var accessibilityActionRegions: [AccessibilityActionRegion] = []
  /// Scope chains of the command/chrome-hosting regions (Role A: `Panel`,
  /// `NavigationStack`, …) visible this frame. A host is a focus *scope* but
  /// never a focus *target* — it does not participate in top-level focus, so it
  /// emits no focus region at all (nothing to prune). Each path includes the
  /// host's own scope identity (a host is a `focusScopeBoundary`). After the
  /// walk these resolve to `SemanticSnapshot.activeCommandScopePath`.
  var commandHostScopePaths: [[Identity]] = []
  var scrollRoutes: [ScrollRoute] = []
  var programmaticScrollRoutes: [ScrollRoute] = []
  var navigationRoutes: [NavigationRoute] = []
  var selectionRoutes: [SelectionRoute] = []
  var textInputViewports: [Identity: TextInputViewport] = [:]
  var textInputOptions: [Identity: TextInputLayoutOptions] = [:]
  var namedCoordinateSpaces: [NamedCoordinateSpace: CellRect] = [:]
  var modalNodes: [(identity: Identity, scope: [Identity])] = []
  /// The deepest modal focus scope the walk has met.
  var activeAccessibilityModal: [Identity]?
  /// The nearest focus-region owner at or above each node on the walk's
  /// current path.
  var focusAncestors: [Identity?] = []
  var focusSourceOwners: [Identity: Identity] = [:]
  /// Where each open focus-order-anchored subtree's regions begin.
  var anchoredFocusStarts: [Identity: Int] = [:]
  var anchoredFocusGroups: [(anchor: Identity, identities: [Identity])] = []
}

/// Whether a node may publish interaction, given its own state and what its
/// ancestors disabled.
private struct NodeAvailability {
  var isEnabled: Bool
  /// The node and every ancestor accept interaction.
  var interactionsEnabled: Bool
  var allowsPointerHitTesting: Bool
  var participatesInTopLevelFocus: Bool

  init(of node: PlacedNode, context: SemanticExtractor.VisitContext) {
    isEnabled = node.environmentSnapshot.style.isEnabled
    interactionsEnabled =
      isEnabled
      && !context.interactionsDisabledOnChain
      && node.semanticMetadata.interactionAvailability.isEnabled
    allowsPointerHitTesting =
      !context.hitTestingDisabledOnChain
      && node.semanticMetadata.allowsHitTesting
    participatesInTopLevelFocus = node.participatesInTopLevelFocus
  }
}

/// Extracts focus, interaction, action, selection, and scroll routing from a
/// placed tree.
package struct SemanticExtractor: Sendable {
  /// Whether to run the `accessibilityWarnings` full-tree walk. Its output is
  /// consumed ONLY by the JSON renderer (`.json` output mode) and the
  /// assistive-output testing seam; no focus/scroll/routing/TUI consumer reads
  /// it. Default `true` preserves behavior; the runtime passes `false` for the
  /// common terminal (`.tui`) path so the walk becomes dead work it can skip.
  private let extractsAccessibilityWarnings: Bool

  package init() {
    self.init(extractsAccessibilityWarnings: true)
  }

  /// Package initializer that lets the runtime disable the accessibility-warnings
  /// walk for non-accessibility output. Kept `package` so the optimization flag
  /// stays off the public API surface (the public `init()` is unchanged).
  package init(extractsAccessibilityWarnings: Bool) {
    self.extractsAccessibilityWarnings = extractsAccessibilityWarnings
  }

  /// Extracts semantic routing data from `placed`.
  ///
  /// The input is the effective placed tree for the current frame: retained
  /// placement has already refreshed resolved-derived mirrors, and animation
  /// overlays may already be injected. Transient overlay nodes are filtered
  /// here so routing remains tied to the committed tree.
  package func extract(from placed: PlacedNode) -> SemanticSnapshot {
    var collection = SemanticCollection()
    var hitTestOrder = 0
    walk(
      placed,
      hitTestOrder: &hitTestOrder,
      preVisit: { node, context, order, nextHitTestOrder in
        collectOnEntry(
          node, context: context, order: order, nextHitTestOrder: &nextHitTestOrder,
          into: &collection)
      },
      postVisit: { node, context, nextHitTestOrder in
        collectOnExit(
          node, context: context, nextHitTestOrder: &nextHitTestOrder, into: &collection)
      }
    )
    applyFocusOrderAnchors(to: &collection)
    let activeCommandScopePath = resolveActiveCommandScopePath(
      from: collection.commandHostScopePaths)

    let scrollTargets = scrollTargets(from: placed)
    let activeAccessibilityModal = collection.activeAccessibilityModal
    let accessibilityExtraction = accessibilityNodesAndVisualLabelRoutes(
      from: placed, textInputViewports: collection.textInputViewports,
      focusRegions: collection.focusRegions
        + collection.accessibilityActionRegions.map(\.route),
      modalScopeIdentities: activeAccessibilityModal.map { active in
        Set(collection.modalNodes.filter { $0.scope == active }.map(\.identity))
      }
    )
    let accessibilityWarnings =
      extractsAccessibilityWarnings
      ? accessibilityWarnings(
        from: placed,
        visualLabelRoutes: accessibilityExtraction.visualLabelRoutes
      ) : []

    var snapshot = SemanticSnapshot(
      interactionRegions: collection.interactionRegions,
      focusRegions: collection.focusRegions,
      navigationRoutes: collection.navigationRoutes,
      scrollRoutes: collection.scrollRoutes,
      scrollTargets: scrollTargets,
      selectionRoutes: collection.selectionRoutes,
      namedCoordinateSpaces: collection.namedCoordinateSpaces,
      accessibilityNodes: accessibilityExtraction.nodes,
      accessibilityWarnings: accessibilityWarnings,
      activeCommandScopePath: activeCommandScopePath
    )
    snapshot.activeModalScopePath = activeAccessibilityModal
    snapshot.mountedModalScopePaths = Set(collection.modalNodes.map(\.scope))
    snapshot.accessibilityActionRegions = collection.accessibilityActionRegions
    snapshot.programmaticScrollRoutes = collection.programmaticScrollRoutes
    snapshot.textInputViewports = collection.textInputViewports
    snapshot.textInputOptions = collection.textInputOptions
    return snapshot
  }

  /// Collects what a node publishes on the way down the tree, before its
  /// children: its assistive action regions, focus region, interaction
  /// region, payload routes and scroll route.
  private func collectOnEntry(
    _ node: PlacedNode,
    context: VisitContext,
    order: Int,
    nextHitTestOrder: inout Int,
    into collection: inout SemanticCollection
  ) {
    let interactionStart = collection.interactionRegions.count
    let focusStart = collection.focusRegions.count
    defer {
      let owner =
        collection.focusRegions[focusStart...].first { $0.identity == node.identity }?.identity
        ?? collection.focusAncestors.last.flatMap { $0 }
      collection.focusAncestors.append(owner)
      collection.focusSourceOwners[node.identity] = owner
      constrainInteractions(
        &collection.interactionRegions, from: interactionStart, context: context)
    }
    if node.layoutMetadata.focusOrderAnchor != nil {
      collection.anchoredFocusStarts[node.identity] = collection.focusRegions.count
    }
    if let owner = node.layoutMetadata.textInputContentOwner {
      let bounds = semanticBounds(for: node)
      let route = collection.programmaticScrollRoutes.last {
        $0.identity.isDescendant(of: owner) && node.identity.isDescendant(of: $0.identity)
      }
      let viewport =
        node.placementMetadata.parentScrollViewportRect
        ?? route?.viewportRect ?? context.clipRect ?? bounds
      let inheritedClip = combinedClipRect(
        inherited: context.clipRect, next: context.textInputClipRect)
      let clip = inheritedClip.map { viewport.intersection($0) ?? .zero } ?? viewport
      collection.textInputOptions[owner] = node.layoutMetadata.textInputPresentation?.options
      collection.textInputViewports[owner] = .init(
        viewportRect: viewport, contentBounds: bounds,
        clippedViewportRect: clip, scrollIdentity: route?.identity)
    }
    if let path = context.modalFocusScopePath {
      collection.modalNodes.append((node.identity, path))
      if path.count >= (collection.activeAccessibilityModal?.count ?? 0) {
        collection.activeAccessibilityModal = path
      }
    }
    let availability = NodeAvailability(of: node, context: context)

    appendAccessibilityActionRegions(
      for: node, context: context, availability: availability, into: &collection)
    if node.semanticMetadata.accessibilityStructure?.isVirtual == true {
      appendVirtualSemantics(
        for: node, context: context, availability: availability,
        nextHitTestOrder: &nextHitTestOrder, into: &collection)
      return
    }

    if node.kind == .view(.navigationStack) {
      collection.navigationRoutes.append(NavigationRoute(identity: node.identity))
    }
    if availability.isEnabled, let space = node.semanticMetadata.namedCoordinateSpace {
      collection.namedCoordinateSpaces[space] = node.bounds
    }

    // A command/chrome host (Role A) is a focus scope but not a focus
    // target — it does not participate in top-level focus, so it never
    // reaches the focus-region emission below. Record its scope chain
    // separately for the active/visible context. Its descendants stay
    // reachable unless it also seals (a `.sealed` Panel), which the walk's
    // `sealingParentOnChain` already enforces.
    if node.semanticMetadata.isCommandHost, availability.interactionsEnabled,
      !context.sealingParentOnChain
    {
      collection.commandHostScopePaths.append(context.scopePath)
    }

    appendFocusRegion(for: node, context: context, availability: availability, into: &collection)
    appendInteractionRegion(
      for: node, context: context, availability: availability, order: order, into: &collection)
    if availability.interactionsEnabled {
      appendPayloadSemantics(
        for: node,
        scopePath: context.scopePath,
        sectionIdentity: context.sectionIdentity,
        modalFocusScopePath: context.modalFocusScopePath,
        clippedTo: context.clipRect,
        sealingParentOnChain: context.sealingParentOnChain,
        allowsPointerHitTesting: availability.allowsPointerHitTesting,
        interactionRegions: &collection.interactionRegions,
        focusRegions: &collection.focusRegions,
        nextHitTestOrder: &nextHitTestOrder
      )
    }
    appendScrollRoute(for: node, context: context, availability: availability, into: &collection)
  }

  /// Appends the routes assistive technology acts through that keyboard
  /// traversal does not already publish: a collection's navigator or reviewed
  /// row, a row's selection action, a tab view's tabs, and a control's own
  /// assistive operations.
  private func appendAccessibilityActionRegions(
    for node: PlacedNode,
    context: VisitContext,
    availability: NodeAvailability,
    into collection: inout SemanticCollection
  ) {
    let sealingParentOnChain = context.sealingParentOnChain
    if !sealingParentOnChain {
      let navigator = node.semanticMetadata.accessibilityStructure?.collectionNavigation
      let review = node.semanticMetadata.hostedCollectionItem?.review
      if let identity = navigator?.identity ?? review?.identity,
        let rect = interactionRect(for: node, clippedTo: context.clipRect)
      {
        collection.accessibilityActionRegions.append(
          AccessibilityActionRegion(
            identity: identity, rect: rect, focusInteractions: .automatic,
            scopePath: context.scopePath, sectionIdentity: context.sectionIdentity,
            modalFocusScopePath: context.modalFocusScopePath,
            ownerNodeID: review?.ownerNodeID ?? node.viewNodeID, ownerIdentity: node.identity))
      }
    }

    if let selection = node.semanticMetadata.hostedCollectionItem?.selection,
      availability.interactionsEnabled, !sealingParentOnChain,
      let rect = interactionRect(for: node, clippedTo: context.clipRect)
    {
      collection.accessibilityActionRegions.append(
        AccessibilityActionRegion(
          identity: selection.actionIdentity, rect: rect, focusInteractions: .activate,
          scopePath: context.scopePath, sectionIdentity: context.sectionIdentity,
          modalFocusScopePath: context.modalFocusScopePath,
          ownerNodeID: selection.ownerNodeID, ownerIdentity: selection.actionIdentity))
    }

    if let tabs = node.semanticMetadata.accessibilityStructure?.tabs, !sealingParentOnChain {
      for tab in tabs {
        collection.accessibilityActionRegions.append(
          AccessibilityActionRegion(
            identity: tab.identity, rect: semanticBounds(for: node),
            focusInteractions: .activate,
            scopePath: context.scopePath, sectionIdentity: context.sectionIdentity,
            modalFocusScopePath: context.modalFocusScopePath,
            ownerNodeID: node.viewNodeID, ownerIdentity: node.identity))
      }
    }

    // Assistive operations have their own scope, independent of the role
    // and keyboard traversal. Runtime dispatch still checks enabled state,
    // read-only policy, owner currency, and the active modal boundary.
    if node.semanticMetadata.accessibilityControl?.actions.isEmpty == false,
      // Ordinary keyboard targets already publish this owner and scope.
      // Static/custom-role and disabled controls need an assistive route.
      !availability.participatesInTopLevelFocus || !availability.interactionsEnabled,
      !sealingParentOnChain
    {
      collection.accessibilityActionRegions.append(
        AccessibilityActionRegion(
          identity: node.identity, rect: semanticBounds(for: node),
          focusInteractions: .automatic, scopePath: context.scopePath,
          sectionIdentity: context.sectionIdentity,
          modalFocusScopePath: context.modalFocusScopePath,
          ownerNodeID: node.viewNodeID, ownerIdentity: node.identity))
    }
  }

  /// Collects a virtual accessibility node: one that exists for assistive
  /// technology only. Its focus and payload routes are assistive action
  /// regions, and it publishes no pointer region at all.
  private func appendVirtualSemantics(
    for node: PlacedNode,
    context: VisitContext,
    availability: NodeAvailability,
    nextHitTestOrder: inout Int,
    into collection: inout SemanticCollection
  ) {
    guard availability.interactionsEnabled, !context.sealingParentOnChain else { return }
    if availability.participatesInTopLevelFocus {
      collection.accessibilityActionRegions.append(
        AccessibilityActionRegion(
          identity: node.identity, rect: semanticBounds(for: node),
          focusInteractions: node.semanticMetadata.focusInteractions,
          scopePath: context.scopePath, sectionIdentity: context.sectionIdentity,
          modalFocusScopePath: context.modalFocusScopePath,
          ownerNodeID: node.viewNodeID, ownerIdentity: node.identity))
    }
    // The payload walk makes routes in the shape of focus regions. For a
    // virtual node they are assistive action regions, never keyboard stops.
    var ignoredPointerRegions: [InteractionRegion] = []
    var payloadRoutes: [FocusRegion] = []
    appendPayloadSemantics(
      for: node, scopePath: context.scopePath, sectionIdentity: context.sectionIdentity,
      modalFocusScopePath: context.modalFocusScopePath, clippedTo: context.clipRect,
      sealingParentOnChain: false, allowsPointerHitTesting: false,
      interactionRegions: &ignoredPointerRegions,
      focusRegions: &payloadRoutes,
      nextHitTestOrder: &nextHitTestOrder)
    collection.accessibilityActionRegions.append(
      contentsOf: payloadRoutes.map(AccessibilityActionRegion.init))
  }

  /// Appends the node's keyboard focus region, when it takes top-level focus.
  private func appendFocusRegion(
    for node: PlacedNode,
    context: VisitContext,
    availability: NodeAvailability,
    into collection: inout SemanticCollection
  ) {
    let focusEnabled =
      availability.interactionsEnabled
      || (node.semanticMetadata.allowsFocusWhenDisabled
        && !context.interactionsDisabledOnChain
        && node.semanticMetadata.interactionAvailability.isEnabled)
    guard availability.participatesInTopLevelFocus, focusEnabled, !context.sealingParentOnChain
    else { return }
    collection.focusRegions.append(
      FocusRegion(
        identity: node.identity,
        rect: semanticBounds(for: node),
        focusInteractions: node.semanticMetadata.focusInteractions,
        scopePath: context.scopePath,
        sectionIdentity: context.sectionIdentity,
        modalFocusScopePath: context.modalFocusScopePath,
        ownerNodeID: node.viewNodeID,
        ownerIdentity: node.identity,
        collectionFocusTarget: node.semanticMetadata.hostedCollectionContainer?.focusTarget
      )
    )
  }

  /// Appends the node's pointer region: its authored content shape when it
  /// has one, else its clipped bounds.
  private func appendInteractionRegion(
    for node: PlacedNode,
    context: VisitContext,
    availability: NodeAvailability,
    order: Int,
    into collection: inout SemanticCollection
  ) {
    guard
      availability.interactionsEnabled
        && availability.allowsPointerHitTesting
        && (availability.participatesInTopLevelFocus
          || node.semanticMetadata.participatesInPointerHitTesting)
    else { return }
    let computedRect = interactionRect(for: node, clippedTo: context.clipRect)
    let explicitPath = transformedExplicitInteractionPath(for: node)
    let pathRect = explicitPath.flatMap { interactionRect(for: $0, clippedTo: context.clipRect) }
    let finalRect =
      pathRect
      ?? transformedExplicitInteractionRect(for: node)
      ?? computedRect
    guard let finalRect else { return }
    collection.interactionRegions.append(
      InteractionRegion(
        identity: node.identity,
        rect: finalRect,
        route: primaryRoute(
          for: node.semanticMetadata.explicitRouteIdentity ?? node.identity,
          ownerNodeID: node.viewNodeID
        ),
        hitTestOrder: order,
        captureOnPress: node.semanticMetadata.captureOnPress,
        contentShape: explicitPath,
        pointerGesturePriority: node.semanticMetadata.pointerGesturePriority
      )
    )
  }

  /// Appends the scroll route of a scrolling node, with the collection layout
  /// facts a hosted list or table published.
  private func appendScrollRoute(
    for node: PlacedNode,
    context: VisitContext,
    availability: NodeAvailability,
    into collection: inout SemanticCollection
  ) {
    guard let scrollRole = node.semanticMetadata.scrollRole else { return }
    var route = ScrollRoute(
      identity: node.identity,
      viewNodeID: node.viewNodeID,
      viewportRect: node.scrollViewportRect ?? node.bounds,
      contentBounds: node.contentBounds,
      structuralHostChain: context.structuralHostChain
    )
    route.reducesMotion = node.environmentSnapshot.style.renderingReduceMotion
    route.scrollAnchorCorrection =
      node.children.first?.placementMetadata.scrollAnchorCorrection
    route.collectionScrollPosition =
      node.hostedTableVisibleLayout?.scrollPosition
      ?? node.hostedListVisibleLayout?.scrollPosition
    route.collectionMaximumAnchorRow =
      node.hostedTableVisibleLayout?.maximumAnchorRow
      ?? node.hostedListVisibleLayout?.maximumAnchorRow
    route.collectionScrollLayout =
      node.hostedTableVisibleLayout?.scrollMetadata?.navigation
      ?? node.hostedListVisibleLayout?.scrollMetadata?.navigation
    route.collectionInteractionRows =
      node.semanticMetadata.hostedCollectionContainer?.interactionRows
    // A disabled scroll view still answers programmatic commands; only
    // interactive input honours `.disabled` (STUI-1317).
    collection.programmaticScrollRoutes.append(route)
    if availability.interactionsEnabled {
      collection.scrollRoutes.append(route)
      collection.selectionRoutes.append(
        SelectionRoute(identity: node.identity, role: scrollRole)
      )
    }
  }

  /// Collects what a node publishes on the way back up the tree, after its
  /// children: its scroll indicators, which sit above its content.
  private func collectOnExit(
    _ node: PlacedNode,
    context: VisitContext,
    nextHitTestOrder: inout Int,
    into collection: inout SemanticCollection
  ) {
    defer { _ = collection.focusAncestors.popLast() }
    let interactionStart = collection.interactionRegions.count
    defer {
      constrainInteractions(
        &collection.interactionRegions, from: interactionStart, context: context)
    }
    defer {
      if let anchor = node.layoutMetadata.focusOrderAnchor,
        let start = collection.anchoredFocusStarts.removeValue(forKey: node.identity)
      {
        collection.anchoredFocusGroups.append(
          (anchor, collection.focusRegions[start...].map(\.identity)))
      }
    }
    guard node.semanticMetadata.accessibilityStructure?.isVirtual != true else { return }
    let allowsPointerHitTesting =
      !context.hitTestingDisabledOnChain
      && node.semanticMetadata.allowsHitTesting
    guard node.environmentSnapshot.style.isEnabled else {
      return
    }

    if !context.sealingParentOnChain
      && !context.interactionsDisabledOnChain
      && node.semanticMetadata.interactionAvailability.isEnabled
    {
      appendScrollIndicatorSemantics(
        for: node,
        scopePath: context.scopePath,
        sectionIdentity: context.sectionIdentity,
        modalFocusScopePath: context.modalFocusScopePath,
        clippedTo: context.clipRect,
        allowsPointerHitTesting: allowsPointerHitTesting,
        interactionRegions: &collection.interactionRegions,
        focusRegions: &collection.focusRegions,
        nextHitTestOrder: &nextHitTestOrder
      )
    }
  }

  /// Moves each group of focus regions authored with a focus-order anchor to
  /// sit directly after the anchor's own regions in traversal order.
  private func applyFocusOrderAnchors(to collection: inout SemanticCollection) {
    for group in collection.anchoredFocusGroups {
      let anchor = collection.focusSourceOwners[group.anchor] ?? group.anchor
      let members = Set(group.identities)
      let inserted = collection.focusRegions.filter { members.contains($0.identity) }
      guard !inserted.isEmpty, !members.contains(anchor),
        collection.focusRegions.contains(where: {
          $0.identity == anchor || $0.ownerIdentity == anchor
        })
      else { continue }
      collection.focusRegions.removeAll { members.contains($0.identity) }
      if let index = collection.focusRegions.lastIndex(where: {
        $0.identity == anchor || $0.ownerIdentity == anchor
      }) {
        collection.focusRegions.insert(contentsOf: inserted, at: index + 1)
      }
    }
  }

  package func extract(
    from placed: PlacedNode,
    retained input: RetainedSemanticExtractionInput?
  ) -> SemanticSnapshot {
    if let input, input.proof == .wholeTreeIdentical {
      return input.previousSnapshot
    }
    return extract(from: placed)
  }

  /// Resolves the active/visible-context scope chain from the command hosts
  /// visible this frame. SwiftUI-faithful (the "M2" rule): with no focus, a key
  /// command activates by visible context only when that context is
  /// unambiguous.
  ///
  /// Returns the deepest host's scope chain **iff** every visible host lies on
  /// that single nested chain (each is an ancestor — a prefix — of the deepest),
  /// so the hosts are totally ordered by nesting. If two hosts diverge (a split
  /// or multi-pane layout with no shared deepest descendant), the active context
  /// is ambiguous and resolves to empty: a key command then fires nothing, and
  /// the app is expected to set focus to disambiguate. A single host — or a
  /// straight nested stack of them — always resolves. Each path already includes
  /// its host's own scope identity, so dispatch walks the full host chain
  /// shallowest-first.
  private func resolveActiveCommandScopePath(
    from hostScopePaths: [[Identity]]
  ) -> [Identity] {
    guard let deepest = hostScopePaths.max(by: { $0.count < $1.count }) else {
      return []
    }
    let allOnSingleChain = hostScopePaths.allSatisfy { deepest.starts(with: $0) }
    return allOnSingleChain ? deepest : []
  }
}

extension SemanticExtractor {
  /// The per-node traversal context threaded through the semantics walk.
  ///
  /// Bundles the routing state that each node inherits from its ancestors so
  /// the visitor closures and recursive frames forward a single labeled value
  /// instead of a long positional argument list. Child contexts are derived by
  /// copying with modification, mirroring the original frame propagation.
  struct VisitContext {
    let scopePath: [Identity]
    let sectionIdentity: Identity?
    let modalFocusScopePath: [Identity]?
    let clipRect: CellRect?
    /// Explicit draw clips constrain visible caret and selection cells.
    /// They leave layout, ordinary hit testing and focus regions unchanged.
    var textInputClipRect: CellRect? = nil
    var pointerClipRect: CellRect? = nil
    var pointerClipPaths: [Path] = []
    /// `true` when an ancestor on the current walk chain is marked
    /// `sealsFocusDescendants`. Propagated to descendants so focus
    /// region emission can skip them even though the sealing node
    /// itself is emitted normally.
    let sealingParentOnChain: Bool
    let interactionsDisabledOnChain: Bool
    /// `true` when an ancestor has disabled pointer hit testing. Unlike
    /// `interactionsDisabledOnChain`, this suppresses only pointer regions;
    /// keyboard focus and key-driven interaction remain available.
    let hitTestingDisabledOnChain: Bool
    /// The walk-parent identities recorded at each identity re-root boundary
    /// (`.id(_:)` entity hosts, portal-hosted content) above this node,
    /// outermost first. Identity-prefix containment checks cannot cross a
    /// re-root; this chain preserves the placed tree's structural containment
    /// for scope matching (scroll reader scopes are the consumer).
    var structuralHostChain: [Identity] = []
  }

  private func walk(
    _ node: PlacedNode,
    scopePath: [Identity] = [],
    sectionIdentity: Identity? = nil,
    clipRect: CellRect? = nil,
    hitTestOrder: inout Int,
    preVisit: (PlacedNode, VisitContext, Int, inout Int) -> Void,
    postVisit: (PlacedNode, VisitContext, inout Int) -> Void
  ) {
    enum Phase {
      case enter
      case exit
    }

    struct Frame {
      let node: PlacedNode
      let context: VisitContext
      let phase: Phase
    }

    var stack: [Frame] = [
      Frame(
        node: node,
        context: VisitContext(
          scopePath: scopePath,
          sectionIdentity: sectionIdentity,
          modalFocusScopePath: nil,
          clipRect: clipRect,
          sealingParentOnChain: false,
          interactionsDisabledOnChain: false,
          hitTestingDisabledOnChain: false
        ),
        phase: .enter
      )
    ]

    while let frame = stack.popLast() {
      // Transient nodes (animation removal overlays) render but do
      // not contribute to semantics, focus, or interaction routing.
      // Skip them and their entire subtree — the committed tree is
      // the authoritative source for routing.
      if frame.node.isTransient { continue }
      switch frame.phase {
      case .enter:
        let focusScopeIdentity =
          frame.node.semanticMetadata.focusScopeIdentity ?? frame.node.identity
        let nodeScopePath =
          frame.node.semanticMetadata.focusScopeBoundary
          ? frame.context.scopePath + [focusScopeIdentity]
          : frame.context.scopePath
        let nodeSectionIdentity =
          frame.node.semanticMetadata.focusSectionBoundary
          ? frame.node.identity
          : frame.context.sectionIdentity
        let nodeModalFocusScopePath =
          isModalPresentationScope(frame.node.semanticMetadata)
          ? nodeScopePath
          : frame.context.modalFocusScopePath
        let nodeClipRect = combinedClipRect(
          inherited: frame.context.clipRect,
          next: frame.node.clipBounds
        )
        let textInputClip = combinedClipRect(
          inherited: frame.context.textInputClipRect,
          next: frame.node.drawMetadata.clipsToBounds ? frame.node.bounds : nil)
        let constrainsChildren = frame.node.layoutMetadata.constrainsDescendantPointerTargets
        let explicitPath =
          constrainsChildren
          ? transformedExplicitInteractionPath(for: frame.node) : nil
        let ownPointerClip: CellRect? =
          if !constrainsChildren {
            nil
          } else if let explicitPath {
            interactionRect(for: explicitPath, clippedTo: nodeClipRect)
              ?? .init(origin: .zero, size: .zero)
          } else {
            transformedExplicitInteractionRect(for: frame.node)
          }
        let pointerClip = combinedClipRect(
          inherited: frame.context.pointerClipRect, next: ownPointerClip)
        let pointerPaths = frame.context.pointerClipPaths + (explicitPath.map { [$0] } ?? [])
        let nodeContext = VisitContext(
          scopePath: nodeScopePath,
          sectionIdentity: nodeSectionIdentity,
          modalFocusScopePath: nodeModalFocusScopePath,
          clipRect: nodeClipRect,
          textInputClipRect: textInputClip,
          pointerClipRect: pointerClip, pointerClipPaths: pointerPaths,
          sealingParentOnChain: frame.context.sealingParentOnChain,
          interactionsDisabledOnChain: frame.context.interactionsDisabledOnChain,
          hitTestingDisabledOnChain: frame.context.hitTestingDisabledOnChain,
          structuralHostChain: frame.context.structuralHostChain
        )
        let nodeHitTestOrder = hitTestOrder
        hitTestOrder += 1

        preVisit(
          frame.node,
          nodeContext,
          nodeHitTestOrder,
          &hitTestOrder
        )

        stack.append(
          Frame(
            node: frame.node,
            context: nodeContext,
            phase: .exit
          )
        )

        let contentClip = frame.node.drawMetadata.scrollIndicatorAppearance.map {
          frame.node.scrollViewportRect ?? $0.insetBounds(frame.node.bounds)
        }
        let childContext = VisitContext(
          scopePath: nodeScopePath,
          sectionIdentity: nodeSectionIdentity,
          modalFocusScopePath: nodeModalFocusScopePath,
          clipRect: combinedClipRect(inherited: nodeClipRect, next: contentClip),
          textInputClipRect: textInputClip,
          pointerClipRect: pointerClip, pointerClipPaths: pointerPaths,
          sealingParentOnChain: frame.context.sealingParentOnChain
            || frame.node.semanticMetadata.sealsFocusDescendants,
          interactionsDisabledOnChain: frame.context.interactionsDisabledOnChain
            || !frame.node.semanticMetadata.interactionAvailability.isEnabled,
          hitTestingDisabledOnChain: frame.context.hitTestingDisabledOnChain
            || !frame.node.semanticMetadata.allowsHitTesting,
          structuralHostChain: frame.context.structuralHostChain
        )
        for child in frame.node.children.reversed() {
          var context = childContext
          // A child whose identity does not extend this node's is an
          // identity re-root boundary; record this node as its structural
          // host so containment queries can cross the boundary.
          if child.identity != frame.node.identity,
            !child.identity.isDescendant(of: frame.node.identity)
          {
            context.structuralHostChain.append(frame.node.identity)
          }
          stack.append(
            Frame(
              node: child,
              context: context,
              phase: .enter
            )
          )
        }
      case .exit:
        postVisit(
          frame.node,
          frame.context,
          &hitTestOrder
        )
      }
    }
  }

  private func combinedClipRect(
    inherited: CellRect?,
    next: CellRect?
  ) -> CellRect? {
    switch (inherited, next) {
    case (.none, .none):
      nil
    case (.some(let inherited), .none):
      inherited
    case (.none, .some(let next)):
      next
    case (.some(let inherited), .some(let next)):
      inherited.intersection(next) ?? .init(origin: .zero, size: .zero)
    }
  }

  /// Applies one inherited constraint path to every route a primitive emits,
  /// including synthetic rows, indicators and gestures. Keyboard focus does
  /// not use pointer content shapes.
  private func constrainInteractions(
    _ regions: inout [InteractionRegion], from start: Int, context: VisitContext
  ) {
    guard context.pointerClipRect != nil || !context.pointerClipPaths.isEmpty else { return }
    var index = start
    while index < regions.count {
      // Empty regions veto ancestor-action fallback for keyboard-only actions.
      // Their presence remains meaningful even though they cannot be clicked.
      if let clip = context.pointerClipRect, !regions[index].rect.isEmpty {
        guard let rect = regions[index].rect.intersection(clip) else {
          regions.remove(at: index)
          continue
        }
        regions[index].rect = rect
      }
      regions[index].ancestorContentShapes = context.pointerClipPaths
      index += 1
    }
  }

  private func isModalPresentationScope(
    _ metadata: SemanticMetadata
  ) -> Bool {
    switch metadata.accessibilityRole {
    case .alert, .confirmationDialog, .sheet:
      true
    case .popover:
      // Interactive popovers create a scope; read-only tips do not. Keep
      // return-focus bookkeeping aligned with that presentation policy.
      metadata.focusScopeBoundary
    default:
      false
    }
  }

  private func scrollTargets(from node: PlacedNode) -> [ScrollTarget] {
    struct Frame {
      var node: PlacedNode
      var activeScrollIdentity: Identity?
    }

    var targets: [ScrollTarget] = []
    var stack = [Frame(node: node, activeScrollIdentity: nil)]

    while let frame = stack.popLast() {
      if frame.node.isTransient { continue }

      if let activeScrollIdentity = frame.activeScrollIdentity,
        frame.node.identity != activeScrollIdentity
      {
        let rect = semanticBounds(for: frame.node)
        if !rect.isEmpty {
          targets.append(
            ScrollTarget(
              identity: frame.node.identity,
              scrollIdentity: activeScrollIdentity,
              rect: rect
            )
          )
        }
      }

      let childScrollIdentity =
        frame.node.semanticMetadata.scrollRole == nil
        ? frame.activeScrollIdentity
        : frame.node.identity
      // A lazy container's never-placed children have no placed nodes for
      // the walk to visit — publish their allocation-derived estimates so a
      // `scrollTo` can target an out-of-window row (the estimate is the
      // exact frame placement would assign).
      if let childScrollIdentity,
        let estimates = frame.node.lazyChildScrollEstimates
      {
        for estimate in estimates where !estimate.rect.isEmpty {
          targets.append(
            ScrollTarget(
              identity: estimate.identity,
              scrollIdentity: childScrollIdentity,
              rect: estimate.rect,
              role: .lazyElement
            )
          )
          targets[targets.count - 1].isEstimated = estimate.isEstimated
        }
      }
      for child in frame.node.children.reversed() {
        stack.append(
          Frame(
            node: child,
            activeScrollIdentity: childScrollIdentity
          )
        )
      }
    }

    return targets
  }

  private func interactionRect(
    for node: PlacedNode,
    clippedTo clipRect: CellRect?
  ) -> CellRect? {
    // A scroll body's hit target is its content viewport. Indicator tracks
    // have separate routes, and the direct-pan guard compares this target
    // with the published scroll viewport to distinguish an inner control.
    // Lists and tables publish a viewport too, for their scroll routes, but
    // their border ring has no route of its own: a wheel or press there
    // belongs to the collection, so their hit target stays the full bounds.
    let semanticBounds =
      node.drawMetadata.scrollIndicatorAppearance != nil
      ? node.scrollViewportRect ?? semanticBounds(for: node)
      : semanticBounds(for: node)
    guard let clipRect else {
      return semanticBounds.isEmpty ? nil : semanticBounds
    }
    return semanticBounds.intersection(clipRect)
  }

  func semanticBounds(
    for node: PlacedNode
  ) -> CellRect {
    switch node.layoutBehavior {
    case .offset(let x, let y):
      return translated(
        node.bounds,
        by: .init(x: x, y: y)
      )
    case .intrinsic, .stack, .lazyStack, .overlay, .padding, .safeAreaIgnoring, .safeAreaInset,
      .border, .frame, .position, .flexibleFrame, .decoration, .viewThatFits, .custom:
      return node.bounds
    }
  }

  private func transformedExplicitInteractionRect(
    for node: PlacedNode
  ) -> CellRect? {
    guard let rect = node.semanticMetadata.explicitInteractionRect else {
      return nil
    }

    // The user supplies the rect in node-local coordinates (origin =
    // top-left of the modified view). Translate by `semanticBounds`
    // — which already incorporates the `.offset` layoutBehavior — so
    // this overload is consistent with `transformedExplicitInteractionPath`
    // below. Without this translation the rect would be interpreted
    // as absolute terminal coordinates, silently misbehaving for any
    // view not placed at (0, 0).
    let bounds = semanticBounds(for: node)
    return translated(rect, by: .init(x: bounds.origin.x, y: bounds.origin.y))
  }

  private func transformedExplicitInteractionPath(
    for node: PlacedNode
  ) -> Path? {
    guard let path = node.semanticMetadata.explicitInteractionPath else {
      return nil
    }

    let bounds = semanticBounds(for: node)
    return path.translatedBy(
      dx: Double(bounds.origin.x),
      dy: Double(bounds.origin.y)
    )
  }

  private func interactionRect(
    for path: Path,
    clippedTo clipRect: CellRect?
  ) -> CellRect? {
    guard let bounds = path.boundingRect else {
      return nil
    }

    guard let minX = Int(exactly: bounds.origin.x.rounded(.down)),
      let minY = Int(exactly: bounds.origin.y.rounded(.down)),
      let maxX = Int(exactly: bounds.maxX.rounded(.up)),
      let maxY = Int(exactly: bounds.maxY.rounded(.up))
    else { return nil }
    let (width, widthOverflow) = maxX.subtractingReportingOverflow(minX)
    let (height, heightOverflow) = maxY.subtractingReportingOverflow(minY)
    guard !widthOverflow, !heightOverflow else { return nil }
    let rect = CellRect(
      origin: CellPoint(x: minX, y: minY),
      size: CellSize(width: width, height: height)
    )
    guard !rect.isEmpty else {
      return nil
    }
    guard let clipRect else {
      return rect
    }
    return rect.intersection(clipRect)
  }

  private func translated(
    _ rect: CellRect,
    by delta: CellPoint
  ) -> CellRect {
    CellRect(
      origin: .init(
        x: SaturatingConversion.adding(rect.origin.x, delta.x),
        y: SaturatingConversion.adding(rect.origin.y, delta.y)
      ),
      size: rect.size
    )
  }
}
