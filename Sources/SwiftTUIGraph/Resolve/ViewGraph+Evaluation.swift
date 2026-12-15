// Evaluation: one node from `beginEvaluation` to `finishEvaluation`, what that
// evaluation records for the frame, and the escalation of a changed preference.

/// The frame head's second evaluation of nodes it has already evaluated on
/// the same frame (``ViewGraph/reevaluatingThisFrame(_:)``): which graph is
/// being evaluated again, and the nodes it had evaluated when the pass began.
///
/// Like the other resolve scopes this is task-local context, not graph
/// state. It opens and closes inside one synchronous call of the frame head.
package struct ViewGraphReevaluationScope: Sendable {
  var graph: ObjectIdentifier
  var evaluatedNodeIDs: Set<ViewNodeID>

  @TaskLocal static var current: ViewGraphReevaluationScope?
}

extension ViewGraph {
  package func requestDeclaredChildRecomposition(owner: ViewNodeID) {
    guard let node = nodesByNodeID[owner], !node.isEvaluating else {
      return
    }
    declaredChildRecompositionOwners.insert(owner)
  }

  package func takeDeclaredChildRecompositionRequests() -> Set<ViewNodeID> {
    defer { declaredChildRecompositionOwners.removeAll(keepingCapacity: true) }
    return declaredChildRecompositionOwners.filter { nodesByNodeID[$0] != nil }
  }

  /// The nodes this graph had evaluated on this frame when the frame head
  /// began to evaluate some of them again, after the frontier that evaluated
  /// them had unwound (``reevaluatingThisFrame(_:)``). `nil` at any other
  /// time, and for another graph's pass.
  private func reevaluationBaseline() -> Set<ViewNodeID>? {
    guard let scope = ViewGraphReevaluationScope.current, scope.graph == ObjectIdentifier(self)
    else { return nil }
    return scope.evaluatedNodeIDs
  }

  /// Runs `body`, which evaluates again nodes that this frame has already
  /// evaluated, with other inputs than the first time.
  ///
  /// The frame head does this for the views of an inserted transition body
  /// that conform to `Animatable`: they resolve with the data of the
  /// identity phase, and run again with the data their animation starts at.
  /// The views above composed the output of the first run. So while `body`
  /// runs, a node that commits other preferences than its earlier evaluation
  /// on this frame did requests the escalation, whether or not the node was
  /// there when the frame began and whether or not its ancestor was
  /// evaluated on this frame: that ancestor read the first output. An
  /// ancestor that is being evaluated right now reads the new one, as
  /// always.
  ///
  /// The pass is a scope of one synchronous call, so it is task-local
  /// context (``ViewGraphReevaluationScope``) and not a field of the graph:
  /// no checkpoint can be taken while it is open.
  package func reevaluatingThisFrame<Result>(_ body: () -> Result) -> Result {
    let scope = ViewGraphReevaluationScope(
      graph: ObjectIdentifier(self), evaluatedNodeIDs: evaluatedNodeIDsThisFrame)
    return ViewGraphReevaluationScope.$current.withValue(scope) {
      body()
    }
  }

  /// A dirty-frontier evaluation committed preferences that differ from the
  /// node's previous commit. Its ancestors were served from committed
  /// snapshots this frame — snapshots computed over the OLD child
  /// preferences — so any ancestor that consumes preferences in its own
  /// resolve (a `NavigationStack` reading destination declarations, an
  /// `overlayPreferenceValue`, a toolbar or title host, the presentation
  /// portal root reading the pop chain) is stale. Ancestors re-compose
  /// preferences in their bodies (the framework never patches committed
  /// values after the fact), and a changed
  /// value propagates to the root unless some level clears its key, so the
  /// frame escalates to the root evaluator: exactly a root frame's cost, paid
  /// only on frames where a resolve-time preference actually changed (org
  /// task T173: a `navigationDestination(isPresented:)` push whose write
  /// invalidated only the modifier never re-resolved the stack, so the
  /// destination did not render — in the asynchronous production driver as
  /// well). A root or descent evaluation is excluded by construction: the
  /// ancestor is then mid-evaluation and consumes the fresh value itself.
  private func notePreferenceOutputChanged(for node: ViewNode) {
    guard let ancestor = node.parent ?? node.evaluationHost else {
      // No live link to whatever consumes this node: a pushed navigation
      // destination's content is resolved out-of-band by its stack and is
      // parented by neither a committed child nor a hosted-detached edge.
      // Only the evaluation root legitimately has no ancestor, and a
      // re-evaluated root left nothing served above it.
      if node.viewNodeID == root?.viewNodeID {
        preferenceDeltaNotesThisFrame.append("changed \(node.identity.path) -> root")
        return
      }
      preferenceDeltaNotesThisFrame.append(
        "changed \(node.identity.path) -> root escalation (no ancestor link)"
      )
      preferenceDeltaEscalationRequested = true
      return
    }
    guard !ancestor.isEvaluating,
      reevaluationBaseline() != nil || !evaluatedNodeIDsThisFrame.contains(ancestor.viewNodeID)
    else {
      preferenceDeltaNotesThisFrame.append(
        "changed \(node.identity.path) -> \(ancestor.identity.path) is \(ancestor.isEvaluating ? "evaluating" : "evaluated")"
      )
      return
    }
    preferenceDeltaNotesThisFrame.append(
      "changed \(node.identity.path) -> root escalation (\(ancestor.identity.path) was served)"
    )
    preferenceDeltaEscalationRequested = true
  }

  /// Whether a frontier evaluation left a served ancestor stale this frame;
  /// clears the request so a root evaluation runs once.
  package func takePreferenceDeltaEscalation() -> Bool {
    defer { preferenceDeltaEscalationRequested = false }
    return preferenceDeltaEscalationRequested
  }

  package func beginEvaluation(
    identity: Identity,
    entityIdentity: EntityIdentity? = nil,
    invalidator: (any Invalidating)?,
    suppressesStructuralLifecycle: Bool = false
  ) -> ViewNode {
    let node = findOrCreateNode(
      for: identity,
      entityIdentity: entityIdentity
    )
    node.prepareForFrame(currentFrameID)
    if !node.wasVisitedThisFrame {
      frameOrder.append(node.viewNodeID)
    }
    // Record the fresh evaluation. Unlike `frameOrder` (which also gains reused
    // roots via `recordReusedSubtree`), this set gathers only nodes whose body
    // is actually recomputed this frame, so the transition-collection prune can
    // tell a re-evaluated dropped declaration from an untouched reused one.
    evaluatedNodeIDsThisFrame.insert(node.viewNodeID)
    // A genuine re-resolve repays every environment drift owed at or below
    // this node: the descent about to run rebuilds each context below it from
    // current values. This is also what keeps drift a *re-entry-only* repair —
    // a fresh descent to a drifted boundary always passes through an
    // ancestor's evaluation first, so the drift is gone before the boundary's
    // own (now current) context is built. Free unless something is owing.
    clearEnvironmentDriftAtAndBelow(node)
    #if DEBUG
      if !node.isEvaluating {
        if node.wasPresentAtFrameStart, node.parent?.isEvaluating == true,
          debugBodyChanges.storage.pending[node.viewNodeID] == nil
        {
          debugBodyChanges.note(.ancestor, owner: node.viewNodeID)
        }
        debugBodyChanges.beginOwner(node.viewNodeID, initial: !node.wasPresentAtFrameStart)
      }
    #endif
    node.pushEvaluationDepth(
      frameID: currentFrameID,
      invalidator: invalidator,
      suppressesStructuralLifecycle: suppressesStructuralLifecycle
    )
    if node.isAtOutermostEvaluationDepth {
      lifecycleEvaluationTargetsRecordedByOwner[node.viewNodeID] = []
    }
    return node
  }

  /// Resolves (or creates) the graph node whose authoring scope is installed
  /// while dynamic properties update ahead of the reuse door. Unlike
  /// ``beginEvaluation``, this does not mark the node visited or clear its
  /// committed freshness, so a certified update may still take reuse.
  package func prepareDynamicPropertyUpdate(
    identity: Identity,
    entityIdentity: EntityIdentity? = nil
  ) -> ViewNode {
    let node = findOrCreateNode(for: identity, entityIdentity: entityIdentity)
    node.prepareForFrame(currentFrameID)
    node.beginDynamicPropertyUpdate()
    return node
  }

  package func setSuppressesStructuralLifecycle(
    _ suppressesStructuralLifecycle: Bool,
    for identity: Identity
  ) {
    nodeIfExists(for: identity)?.setSuppressesStructuralLifecycle(suppressesStructuralLifecycle)
  }

  /// Whether a claim of `entityIdentity` at `identity` would cross-identity
  /// adopt a node whose body resolution is currently on the stack. A forwarded
  /// (`EntityRouteProvidingView`) claim from a wrapper-derived interior
  /// `resolveNode` — a `.frame`/`.padding` content wrapper re-resolving the
  /// same chain one level down — must not steal the node an enclosing level of
  /// the chain claimed moments ago: re-indexing it away from the enclosing
  /// identity aliases the parent's committed child pairing (the stamp-coherence
  /// trap). Cross-frame adoption (the routed node is idle) and same-identity
  /// re-entrant claims (the transparent-chain collapse) are unaffected.
  package func entityRouteTargetsMidEvaluationNode(
    _ entityIdentity: EntityIdentity,
    claimedAt identity: Identity
  ) -> Bool {
    guard let routedNodeID = entityRoutingTable.route(entityIdentity),
      let node = nodeIfExists(for: routedNodeID)
    else {
      return false
    }
    return node.isEvaluating && node.identity != identity
  }

  package func claimValueEntity(
    _ entity: EntityIdentity, at path: StructuralPath, slot: Identity
  ) -> EntityIdentity {
    // A selective pass can visit a mounted duplicate ahead of its siblings.
    // Keep its occurrence unless the primary is gone or the structural
    // diff removed it before layout and no one has claimed it again.
    var candidate = entity
    let occupant = nodeIfExists(for: slot).flatMap { entityOccupant(of: $0) }
    if let occupant, occupant.value == entity.value, occupant.occurrence > 0,
      let primary = nodeForEntityIdentity(entity),
      primary.visitedThisFrame(currentFrameID)
        || !teardownBarrierWork.reasons(for: primary.viewNodeID).contains(.entityRoutedRemoval)
    {
      candidate = occupant
    }
    // A finished claim at another slot is a duplicate. After a move, the
    // node's immutable identity still names its original slot. Use the paths
    // it committed this frame so that slot cannot reclaim the moved node
    // when layout realizes it later.
    while let routed = nodeForEntityIdentity(candidate),
      !routed.isEvaluating, routed.visitedThisFrame(currentFrameID),
      routed.committed.structuralPath != path, routed.committed.entityStructuralPath != path
    {
      candidate = candidate.withOccurrence(candidate.occurrence + 1)
    }
    return candidate
  }

  /// The entity currently claiming `node`: its committed value's attached
  /// entity, or the routing table's binding for it — the same derivation
  /// `prepareEntityRoutedOwner` uses to detect a foreign occupant. The
  /// explicit-identity modifier reads this to detect co-residency (an
  /// enclosing identity modifier's entity already on the slot node this
  /// chain would otherwise collapse onto).
  package func entityOccupant(of node: ViewNode) -> EntityIdentity? {
    node.committed.entityIdentity
      ?? entityRoutingTable.entityByNodeID[node.viewNodeID]
  }

  package func prepareEntityRoutedOwner(
    _ entityIdentity: EntityIdentity,
    for node: ViewNode?
  ) {
    guard let node else {
      return
    }
    // The outermost same-frame claim owns the entity. This runs at the
    // innermost chain level (where the `.id` modifier resolves); when an
    // enclosing wrapper level already claimed the entity this frame — its
    // node is mid-evaluation on the stack, or already visited — re-binding
    // here would hand the entity to the innermost wrapper node and invert
    // next frame's adoption direction (the outer level would cross-identity
    // steal the inner node, aliasing the parent's committed child pairing).
    if let boundNodeID = entityRoutingTable.route(entityIdentity),
      boundNodeID != node.viewNodeID,
      let bound = nodeIfExists(for: boundNodeID),
      bound.isEvaluating
    {
      return
    }
    // `lastHomedEntityIdentity` is the lowest-priority occupant signal: a
    // released former occupant. The frame barrier releases an unmounted
    // chain's entity from the routing table, and the empty-branch recommit
    // drops it from the committed value — but the surviving branch-host node
    // keeps the collapsed chain's state slots. Without the breadcrumb, the
    // next `.id` generation's claim sees no occupant, skips the reset, and
    // reads the departed content's final `@State` values (the counter-ripple
    // wedge: the second ripple mounts with `progress == 1.0`, its
    // `withAnimation` write is a no-op, and the empty batch's completion
    // never fires). Same-entity re-claims still keep their slots — the
    // deliberate transparent-chain continuity.
    let existingEntityIdentity =
      node.committed.entityIdentity
      ?? entityRoutingTable.entityByNodeID[node.viewNodeID]
      ?? node.lastHomedEntityIdentity
    if let existingEntityIdentity,
      existingEntityIdentity != entityIdentity
    {
      node.resetStateSlotsSparingReadThisFrame()
    }
    bindEntityRoute(entityIdentity, to: node.viewNodeID)
  }

  @discardableResult
  package func finishEvaluation(
    _ node: ViewNode,
    resolved: ResolvedNode,
    accessedStateSlots: Int
  ) -> ResolvedNode? {
    let previousDependencies = node.dependencies
    let previousResolvedIdentity = node.resolvedIdentity
    guard node.sealDependencies(accessedStateSlots: accessedStateSlots) else {
      return nil
    }

    #if DEBUG
      if let bodies = debugBodyChanges.finishOwner(node.viewNodeID) {
        NodeBodiesTrace.report(
          bodies, on: node, graph: stateGraphScopeID.rawValue, tracker: debugBodyChanges)
      }
    #endif
    let resolved = resolvedPreservingLayoutRealizedChildren(
      resolved,
      for: node
    )
    pruneDetachedResolvedRootIfNeeded(
      previousResolvedIdentity: previousResolvedIdentity.rawValue,
      replacedBy: resolved.identity,
      for: node
    )
    let childNodes = resolved.children.map(nodeForResolvedNode)
    recordValueOnlyChildInteriorAnchors(
      resolved.children,
      hostedBy: node
    )
    applyStructuralChildDiff(
      for: node,
      resolved: resolved
    )
    // What the node committed before this evaluation: on an earlier frame,
    // or earlier on this one when the frame head is evaluating it again.
    let previousPreferences =
      node.wasPresentAtFrameStart || reevaluationBaseline()?.contains(node.viewNodeID) == true
      ? node.committed.preferenceValues : nil
    applyResolvedNode(
      node,
      resolved: resolved,
      children: childNodes
    )
    if let previousPreferences,
      previousPreferences != node.committed.preferenceValues
    {
      notePreferenceOutputChanged(for: node)
    }
    replaceCommittedValueAnchors(in: node.committed)
    reindexDependencies(
      for: node,
      previous: previousDependencies
    )

    let emitsOwnLifecycleEvents = nodeEmitsOwnLifecycleEvents(node)
    let didChangeResolvedIdentity = previousResolvedIdentity != node.resolvedIdentity

    if node.wasPresentAtFrameStart {
      if emitsOwnLifecycleEvents {
        appendStableTaskLifecycleEvents(
          for: node,
          previousResolvedIdentity: previousResolvedIdentity,
          didChangeResolvedIdentity: didChangeResolvedIdentity
        )
      }
      node.setLifecycleState(.alive)
    } else {
      if emitsOwnLifecycleEvents,
        !node.lifecycleMetadata.appearIDs.isEmpty
      {
        appendStructuralAppearEvent(
          identity: node.identity,
          handlerIDs: node.lifecycleMetadata.appearIDs
        )
      }
      if emitsOwnLifecycleEvents {
        for task in node.lifecycleMetadata.tasks {
          appendTaskStartEvent(
            identity: node.resolvedIdentity.rawValue,
            task: task
          )
        }
      }
      node.setLifecycleState(.appearing)
    }
    pruneLifecycleEvaluationOwners(ownedBy: node.identity)
    return node.committed
  }

  /// A value-only child (a styling-wrapper ResolvedNode with no view node —
  /// button/text-field chrome resolved without its own `resolveNode`) maps to
  /// a placeholder ViewNode that is never evaluated: its children array stays
  /// permanently empty, so the evaluated interior nodes beneath it
  /// (`…/ButtonBody/false/base`, `/overlay`, `/background`) are reachable only
  /// through weak `evaluationHost` links. Anchor them with hosted-detached
  /// edges from the EVALUATED parent (not the per-generation placeholder,
  /// which is re-minted and discarded on every re-resolve): the parent's
  /// teardown then reclaims the interiors, and the reachability census keeps
  /// them absorbed while the parent lives — otherwise a departing host
  /// generation (a dismissed presentation-overlay entry) strands one interior
  /// generation per entry, the F04 leak-census residual. The style-seam root
  /// fix (resolving style bodies through their own view node) supersedes this
  /// once landed.
  private func recordValueOnlyChildInteriorAnchors(
    _ resolvedChildren: [ResolvedNode],
    hostedBy node: ViewNode
  ) {
    for resolvedChild in resolvedChildren {
      guard resolvedChild.viewNodeID == nil,
        !resolvedChild.children.isEmpty
      else {
        continue
      }
      recordInteriorAnchors(
        under: resolvedChild,
        hostedByNodeID: node.viewNodeID
      )
    }
  }

  /// Records a hosted-detached edge from the placeholder to each nearest
  /// evaluated interior under a value-only resolved layer. Evaluated interiors
  /// wire their own children through `finishEvaluation`, so the walk stops at
  /// the first stamped node and recurses only through deeper value-only
  /// layers.
  private func recordInteriorAnchors(
    under resolved: ResolvedNode,
    hostedByNodeID hostID: ViewNodeID
  ) {
    for child in resolved.children {
      if let interiorID = child.viewNodeID,
        interiorID != hostID,
        nodeIfExists(for: interiorID) != nil
      {
        recordDetachedHostedNode(interiorID, hostedByNodeID: hostID)
      } else {
        recordInteriorAnchors(under: child, hostedByNodeID: hostID)
      }
    }
  }

  /// Records the content-subtree node IDs of the pushed-destination surfaces a
  /// `NavigationStack` resolved this frame, keyed by the resolving host node,
  /// and queues any content node that departed the host's active set since last
  /// frame for a dedicated teardown at the finalize barrier.
  ///
  /// A `NavigationStack` mints each active destination surface out of band
  /// (`NavigationDestinationSurface(instance).resolve(...)`), and when the
  /// source's declaration root churns per generation (a `.id("…-\(gen)")`
  /// folded onto the stack node), each generation mints a NEW surface while the
  /// DEPARTED one is reachable through neither a committed child (its content
  /// node ends up parent-detached under the fold's chain collapse) nor a
  /// detached-hosted edge — so neither the structural child diff nor the RC-3
  /// stale sweep ever retires it, and its registrations leak. Diffing the
  /// host's active content-node set frame-over-frame finds exactly those
  /// departed nodes; `tearDownDepartedNavigationSurfaces` retires each at the
  /// barrier. Keyed by the host's stable `ViewNodeID` (not identity, which
  /// churns with the folded `.id`), so the previous-frame set survives the
  /// churn.
  package func recordActiveNavigationSurfaces(
    hostNodeID: ViewNodeID,
    contentNodeIDs: Set<ViewNodeID>
  ) {
    let departed = lifetimeAnchors.replaceNavigationSurfaces(
      hostedBy: hostNodeID,
      with: contentNodeIDs
    )
    for nodeID in departed {
      enqueueTeardownWork(.departedNavigationSurface, for: nodeID)
    }
  }

  func recordDetachedHostedNode(
    _ rootNodeID: ViewNodeID,
    hostedByNodeID hostID: ViewNodeID
  ) {
    // Mark the root as (re-)recorded this frame so the finalize-barrier stale
    // sweep spares it. "Recorded this frame" is a liveness signal, not a
    // mutation signal.
    detachedHostedRootsRecordedThisFrame.insert(rootNodeID)
    if nodeIfExists(for: rootNodeID) != nil,
      nodeIfExists(for: hostID) != nil
    {
      lifetimeAnchors.rehomeDetachedRoot(rootNodeID, to: hostID)
    } else {
      lifetimeAnchors.replaceAnchors(
        ofKind: .hostedDetached,
        for: rootNodeID,
        with: []
      )
    }
  }

  private func resolvedPreservingLayoutRealizedChildren(
    _ resolved: ResolvedNode,
    for node: ViewNode
  ) -> ResolvedNode {
    guard resolved.customLayoutFallbackSummary.layoutRealizedContentCount > 0 else {
      return resolved
    }

    if resolved.layoutRealizedContent != nil, resolved.children.isEmpty, !node.liveChildren.isEmpty
    {
      var preserved = resolved
      preserved.children = node.liveChildren.map { $0.snapshot() }
      return preserved
    }

    // A later sibling can move a keyed node out of the previous realization
    // that an earlier child carried forward. The move invalidates the live
    // ancestors, but the child value already handed to this parent still has
    // the old stamps. Refresh it before the structural diff takes a snapshot
    // of the parent. An unstamped wrapper has no graph snapshot to substitute.
    var children = resolved.children
    var changed = false
    for index in children.indices
    where children[index].customLayoutFallbackSummary.layoutRealizedContentCount > 0 {
      guard let id = children[index].viewNodeID, id != node.viewNodeID,
        let child = nodeIfExists(for: id), !child.hasCachedSnapshot,
        child.committed.viewNodeID == id
      else { continue }
      children[index] = child.snapshot()
      changed = true
    }
    guard changed else { return resolved }
    var refreshed = resolved
    refreshed.replaceSnapshotChildren(with: children)
    // The body can transform or consume the preferences its children emit.
    refreshed.preferenceValues = resolved.preferenceValues
    return refreshed
  }

  private func pruneDetachedResolvedRootIfNeeded(
    previousResolvedIdentity: Identity,
    replacedBy currentResolvedIdentity: Identity,
    for node: ViewNode
  ) {
    guard previousResolvedIdentity != currentResolvedIdentity else {
      return
    }
    guard previousResolvedIdentity != node.identity else {
      return
    }
    guard let previousResolvedRoot = nodeIfExists(for: previousResolvedIdentity) else {
      return
    }
    guard previousResolvedRoot.parent == nil else {
      return
    }
    guard !previousResolvedRoot.visitedThisFrame(currentFrameID) else {
      return
    }
    removeSubtree(rootedAt: previousResolvedRoot)
  }

  private func pruneLifecycleEvaluationOwners(
    ownedBy ownerIdentity: Identity
  ) {
    guard let ownerNodeID = viewNodeID(for: ownerIdentity) else {
      return
    }
    guard
      let recordedTargets = lifecycleEvaluationTargetsRecordedByOwner.removeValue(
        forKey: ownerNodeID
      )
    else {
      return
    }
    guard let targets = lifecycleEvaluationTargetsByOwner[ownerNodeID] else {
      return
    }
    let staleTargets = targets.subtracting(recordedTargets)
    for target in staleTargets {
      lifecycleEvaluationOwnersByNodeID.removeValue(forKey: target)
    }
    if recordedTargets.isEmpty {
      lifecycleEvaluationTargetsByOwner.removeValue(forKey: ownerNodeID)
    } else {
      lifecycleEvaluationTargetsByOwner[ownerNodeID] = recordedTargets
    }
  }
}
