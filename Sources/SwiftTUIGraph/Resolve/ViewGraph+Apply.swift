// Apply: commits a resolved value to its node, indexes the node, and applies the
// structural difference between the old and the new children.

extension ViewGraph {
  func applyResolvedNode(
    _ node: ViewNode,
    resolved: ResolvedNode,
    children: [ViewNode]
  ) {
    if animationProcessInputsDiffer(
      previous: node.committed,
      previousChildren: node.liveChildren,
      next: resolved,
      nextChildren: children
    ) {
      advanceAnimationInputMutationToken()
    }
    let previousStructuralPath = node.committed.structuralPath
    let previousResolvedIdentity = node.resolvedIdentity
    node.apply(
      resolved: resolved,
      children: children
    )
    bindEntityIdentity(from: resolved, to: node.viewNodeID)
    reindexIdentity(
      for: node,
      previousResolvedIdentity: previousResolvedIdentity
    )
    reindexStructuralPath(
      for: node,
      previous: previousStructuralPath
    )
  }

  /// Direct-node animation-process equivalence. Every graph apply already owns
  /// an O(direct-children) reconciliation; this adds no tree walk. The broad
  /// direct visual/layout comparison is intentionally conservative: a false
  /// positive merely processes a genuinely written node, while a false
  /// negative could let a tail graph write hide behind a zero-work frame.
  private func animationProcessInputsDiffer(
    previous: ResolvedNode,
    previousChildren: [ViewNode],
    next: ResolvedNode,
    nextChildren: [ViewNode]
  ) -> Bool {
    if (next.viewNodeID != nil && previous.viewNodeID != next.viewNodeID)
      || previous.identity != next.identity
      || previous.layoutBehavior != next.layoutBehavior
      || previous.drawMetadata != next.drawMetadata
      || previous.drawPayload != next.drawPayload
      || previous.environmentSnapshot.style != next.environmentSnapshot.style
      || previous.matchedGeometry != next.matchedGeometry
      || previousChildren.count != nextChildren.count
    {
      return true
    }
    for (oldChild, newChild) in zip(previousChildren, nextChildren)
    where oldChild !== newChild {
      return true
    }
    return false
  }

  private func reindexIdentity(
    for node: ViewNode,
    previousResolvedIdentity: ResolvedIdentity
  ) {
    if previousResolvedIdentity.rawValue != node.identity,
      previousResolvedIdentity != node.resolvedIdentity,
      nodeIDByIdentity[previousResolvedIdentity.rawValue] == node.viewNodeID
    {
      setIndexedNode(nil, for: previousResolvedIdentity.rawValue)
    }
    setIndexedNode(node.viewNodeID, for: node.identity)
    // A re-rooted resolved identity that overwrites another node's index entry
    // shadows that node: if it stays parentless and un-routed through this
    // frame's walk, nothing can ever reach it again (a chain collapse absorbed
    // its output — see `pruneAbsorbedShadowedNodes`). Record the candidate;
    // the finalize barrier decides.
    if node.resolvedIdentity.rawValue != node.identity,
      let shadowedNodeID = nodeIDByIdentity[node.resolvedIdentity.rawValue],
      shadowedNodeID != node.viewNodeID
    {
      enqueueTeardownWork(.absorbedShadow, for: shadowedNodeID)
      // The shadowed node shares this node's re-rooted resolved identity — a
      // chain collapse absorbed its output into this node (the interior mint
      // of a collapsed `.id` chain). While warm, the interior stays alive
      // through re-evaluation, but it lives in NO committed value tree and
      // owns only its per-generation allocation identity, so this node's
      // teardown could never reach it. Anchor its lifetime here with a
      // hosted-detached edge; the teardown descent's visited/entity guards
      // keep it whenever it is genuinely live (steady frames, G13 siblings,
      // re-homed controls).
      recordDetachedHostedNode(shadowedNodeID, hostedByNodeID: node.viewNodeID)
      // A shadowed node AUTHORED at the claimed identity that hosts state
      // slots or reads reactive inputs is a single-child flattening's authored
      // owner, not a chain interior: the child resolved onto its own node, then this wrapper's
      // one-element body normalized to that child element and claimed its
      // identity. Register the authored node so authoring-host resolution
      // keeps hosting the child's `@State`/`@FocusState` there instead of
      // re-seeding fresh slots on this absorber every later pass.
      //
      // "Hosts" means claimed OR materialized (`hostsAuthoredStateSlots`):
      // the update pass claims every wrapper before the body runs, while a
      // slot materializes only on the first graph read. A body whose only
      // reads are deferred — a `GeometryReader` closure realized in the
      // frame tail, an `.onChange` write — has claims but no slots at this
      // reindex. Gating on materialized slots alone reclaimed such a node
      // at the finalize barrier AFTER the tail had bound a `ScrollView`
      // position binding to it and materialized the slot there: the
      // registered closure then read a dead owner (the
      // `state.imperativeSeedFallback` warning at present time) and the
      // re-hosted slot re-seeded from the authored default.
      // Observation subscriptions and other read dependencies likewise belong
      // to the authored evaluator, not merely its flattened output. Retaining
      // that owner preserves subscription currency, re-arming, and teardown.
      if let shadowed = nodesByNodeID[shadowedNodeID],
        shadowed.identity == node.resolvedIdentity.rawValue,
        shadowed.hostsAuthoredStateSlots || shadowed.hasAuthoredDependencies
      {
        flattenedAuthoredOwnerNodeIDByIdentity[node.resolvedIdentity.rawValue] = shadowedNodeID
      }
    }
    setIndexedNode(node.viewNodeID, for: node.resolvedIdentity.rawValue)
    identityByNodeID[node.viewNodeID] = node.resolvedIdentity
  }

  private func reindexStructuralPath(
    for node: ViewNode,
    previous: StructuralPath
  ) {
    if previous != node.committed.structuralPath {
      nodeIDsByStructuralPath[previous]?.remove(node.viewNodeID)
      if nodeIDsByStructuralPath[previous]?.isEmpty == true {
        nodeIDsByStructuralPath.removeValue(forKey: previous)
      }
    }
    nodeIDsByStructuralPath[node.committed.structuralPath, default: []].insert(
      node.viewNodeID
    )
  }

  package func installLayoutRealizedChildren(
    for identity: Identity,
    children: [ResolvedNode]
  ) {
    // A layout-dependent realization (a GeometryReader body) re-resolves its
    // content during the frame tail's layout pass — outside any dirty plan.
    // That resolve re-records the content's runtime registrations (bumping
    // node mutation generations) and this install can move nodes in or out of
    // the live set. On a frame that formed no dirty plan (a terminal-resize
    // frame: no state is dirty, but the new proposal re-realizes every
    // boundary) the publication would stay `.unchanged`, the refreshed
    // records would never reach the live registry, and the F63 DEBUG
    // fingerprint oracle would trap (the gallery Life-tab resize crash).
    // Queue the boundary as a publication root so the committing draft
    // escalates to a `.subtrees` publication covering the realized content —
    // the same escalation as `refreshActionRegistration`. Realized content
    // resolves under the boundary's identity, so a boundary-rooted subtree
    // covers it. Queued before the node guard: the realize resolve has
    // already evaluated content nodes even when the boundary itself is gone.
    pendingRuntimeRegistrationRefreshRoots.insert(identity)
    guard let node = nodeIfExists(for: identity) else {
      return
    }

    var resolved = node.snapshot()
    resolved.children = children
    let childNodes = children.map(nodeForResolvedNode)
    applyStructuralChildDiff(
      for: node,
      resolved: resolved
    )
    applyResolvedNode(
      node,
      resolved: resolved,
      children: childNodes
    )
  }

  package func prepareStructuralChildren(
    for identity: Identity,
    children: [ResolvedNode]
  ) {
    guard let node = nodeIfExists(for: identity) else {
      return
    }

    var resolved = node.snapshot()
    resolved.children = children
    applyStructuralChildDiff(
      for: node,
      resolved: resolved
    )
  }

  /// Installs the wrapper nodes that a parent puts around an already resolved
  /// child, such as the row and the cells of a hosted table. Keep the live child topology aligned with the returned value: a
  /// later positional stamp/rebuild must not pair a new wrapper with the
  /// original control's style-body node. Existing evaluated interiors retain
  /// their nodes, registrations and declared-child replay boundaries.
  package func installWrapperNodes(_ resolved: ResolvedNode) -> ResolvedNode {
    var resolved = resolved
    resolved.children = resolved.children.map { child in
      child.viewNodeID == nil ? installWrapperNodes(child) : child
    }
    let node = nodeForResolvedNode(resolved)
    let children = resolved.children.map(nodeForResolvedNode)
    applyStructuralChildDiff(for: node, resolved: resolved)
    applyResolvedNode(node, resolved: resolved, children: children)
    return node.committed
  }

  package func refreshResolvedMetadata(
    for resolved: ResolvedNode
  ) {
    let node: ViewNode?
    if let viewNodeID = resolved.viewNodeID {
      node = nodeIfExists(for: viewNodeID)
    } else {
      node = nodeIfExists(for: resolved.identity)
    }
    if let node {
      node.refreshResolvedMetadata(from: resolved)
    }
  }

  func applyStructuralChildDiff(
    for node: ViewNode,
    resolved: ResolvedNode
  ) {
    let previousSnapshot = node.snapshot()
    var retainedChildNodeIDs = Set(resolved.children.compactMap(\.viewNodeID))
    let plan = ViewGraphStructuralReconciler.removalPlan(
      oldChildDescriptors: previousSnapshot.children.map(ChildDescriptor.init),
      currentChildCount: node.liveChildren.count,
      committedChildren: previousSnapshot.children,
      newChildren: resolved.children
    )

    if !plan.removedChildren.isEmpty {
      // A parent can move an immediate child below a new wrapper node. Preserve every live owner reachable through the arriving
      // structure, not only owners still at the same depth. The unchanged
      // topology fast path does not walk descendants.
      var work = resolved.children
      while let child = work.popLast() {
        if let id = child.viewNodeID { retainedChildNodeIDs.insert(id) }
        work.append(contentsOf: child.children)
      }
    }
    for removal in plan.removedChildren {
      guard node.liveChildren.indices.contains(removal.oldIndex)
      else {
        continue
      }
      let removedNode = node.liveChildren[removal.oldIndex]
      guard !retainedChildNodeIDs.contains(removedNode.viewNodeID) else {
        continue
      }
      // A removed child that resolution VISITED this frame and that carries a
      // live hosted-detached relation anchor is departing the committed
      // children but not the graph (a navigation stack's root page in the
      // frame that presents a destination): its resolution re-declared
      // detached ownership this frame, so the relation edge — not this diff —
      // owns its teardown from here. Removing it would decapitate the
      // subtree: the explicit removal root dies while its visited
      // descendants are spared, stranding them beyond every teardown path —
      // and beyond the automatic scope's stored-node guard, so the anchor
      // could never re-form. A genuinely departing anchored mint (a
      // list row whose item left the data, an evicted lazy element) is not
      // re-resolved in its departure frame, so the visited stamp keeps this
      // spare from reaching it.
      if removedNode.visitedThisFrame(currentFrameID),
        lifetimeAnchors.anchors(for: removedNode.viewNodeID).contains(where: { anchor in
          guard case .hostedDetached(let hostID) = anchor else {
            return false
          }
          return nodeIfExists(for: hostID) != nil
        })
      {
        continue
      }
      if shouldDeferEntityRoutedRemoval(of: removedNode) {
        enqueueTeardownWork(.entityRoutedRemoval, for: removedNode.viewNodeID)
        continue
      }

      // The removed child itself is authoritatively departed (positionally
      // diffed out and not retained), but its committed snapshot may descend —
      // via identity and node lookups — into nodes the arriving tree already
      // re-adopted this frame (a stable-`.id` control re-rooted out of a
      // churned `AnyView` payload resolves to the SAME identities as the
      // departing generation's committed children). Spare visited nodes in the
      // descent so tearing down the departed child cannot dismantle the live
      // replacement's subtree and drop its runtime registrations.
      removeSubtree(
        rootedAt: removedNode,
        committedSnapshot: removal.committedSnapshot,
        policy: .sparingVisitedDescendants
      )
    }
  }
}
