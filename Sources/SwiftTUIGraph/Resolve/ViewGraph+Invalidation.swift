// Invalidation: which nodes an invalidated identity, a state change or an
// observation change schedules, and whether a subtree holds an invalidated node.

extension ViewGraph {
  /// Resolves invalidated identities onto evaluation targets. An identity
  /// that no longer maps to a live node is remapped onto its nearest live
  /// ancestor (`nearestLiveAncestorNodeID`); an identity with no live
  /// ancestor at all is dropped. Neither case escalates to root evaluation
  /// anymore — the plan diagnostics carry the remapped/dropped counts so a
  /// census can still see both cases (F10 slice 1). The per-identity
  /// resolution also retires the old `count`-mismatch heuristic, which
  /// false-escalated when two identities mapped to the same node.
  private func nodeIDsForInvalidation(
    _ identities: Set<Identity>
  ) -> Set<ViewNodeID> {
    var viewNodeIDs = Set<ViewNodeID>()
    viewNodeIDs.reserveCapacity(identities.count)
    for identity in identities {
      if let viewNodeID = viewNodeID(for: identity) {
        viewNodeIDs.insert(viewNodeID)
      } else if let ancestorNodeID = nearestLiveAncestorNodeID(for: identity) {
        viewNodeIDs.insert(ancestorNodeID)
      }
    }
    return viewNodeIDs
  }

  /// Schedules exact nodes for evaluation, without the aliases that an
  /// identity can have. An ID with no live node is ignored: no evaluator can
  /// serve it.
  package func scheduleEvaluation(ofNodes viewNodeIDs: Set<ViewNodeID>) {
    for viewNodeID in viewNodeIDs {
      if let node = nodesByNodeID[viewNodeID] {
        dirtyLedger.record(node)
      }
    }
  }

  /// Schedules the nodes at `identities` for evaluation: the next dirty
  /// evaluation plan covers each of them. An identity with no live node
  /// schedules its nearest live ancestor instead.
  package func scheduleEvaluation(of identities: Set<Identity>) {
    scheduleEvaluation(ofNodes: nodeIDsForInvalidation(identities))
  }

  /// Names the frame's invalidation as a cause of the body changes at
  /// `identities`. A frame that evaluates from the root reports it, because
  /// no other cause explains a body that runs only because of that. Does
  /// nothing in a release build.
  package func noteExplicitInvalidation(of identities: Set<Identity>) {
    #if DEBUG
      for viewNodeID in nodeIDsForInvalidation(identities)
      where nodesByNodeID[viewNodeID] != nil {
        debugBodyChanges.note(.explicit, owner: viewNodeID)
      }
    #endif
  }

  /// Whether the node at `identity` is scheduled for evaluation, or sits
  /// below a scheduled dirty ancestor whose re-resolve reaches it (same
  /// ancestry walk as the dirty-frontier planner, crossing
  /// capture-hosted island seams via `evaluationHost`). The frame head uses
  /// this to predict — before planning — that a presentation emitter will
  /// re-resolve this frame and escalate the plan to the portal root, so the
  /// narrow plan the escalation would re-do is skipped entirely.
  package func hasScheduledEvaluationPath(
    to identity: Identity
  ) -> Bool {
    guard let node = nodeIfExists(for: identity) else {
      return false
    }
    var current: ViewNode? = node
    var visited: Set<ObjectIdentifier> = []
    while let candidate = current {
      guard visited.insert(ObjectIdentifier(candidate)).inserted else {
        return false
      }
      if candidate.isDirty, dirtyLedger.contains(candidate.viewNodeID) {
        return true
      }
      current = candidate.parent ?? candidate.evaluationHost
    }
    return false
  }

  /// Schedules the live nodes at or below `identities` for evaluation. An
  /// identity with no live node at or below it schedules nothing.
  ///
  /// Finite retained-reuse suppression scopes often name an authored identity
  /// whose concrete reader node is a descendant. Root forcing used to make that
  /// descendant reachable. The dirty-frontier path instead schedules the
  /// existing exact/descendant nodes and lets evaluator-target planning choose
  /// the nearest reachable roots.
  package func scheduleEvaluationOfDescendants(
    of identities: Set<Identity>,
    focusIndicatorMembers: Set<Identity> = []
  ) {
    let viewNodeIDs = Set(
      identityByNodeID.compactMap { viewNodeID, resolvedIdentity -> ViewNodeID? in
        let identity = resolvedIdentity.rawValue
        if identities.contains(where: { target in
          identity == target || identity.isDescendant(of: target)
        }) {
          return viewNodeID
        }
        // Focus/press members honor focus-indicator slot declarations: a
        // descendant below an inert OR value-verified slot the member itself
        // declared needs no queueing (see
        // `focusIndicatorInertSlotExempts(member:identity:)` /
        // `focusIndicatorValueVerifiedSlotExempts(member:identity:)`; the
        // value-verified kind still denies value-blind retained reuse — the
        // member's own body re-run re-presents its values, and the memo
        // compare decides recompute-vs-reuse per slot). One non-exempting
        // matching member keeps the node scheduled.
        let matchingMembers = focusIndicatorMembers.filter { member in
          identity == member || identity.isDescendant(of: member)
        }
        guard !matchingMembers.isEmpty else {
          return nil
        }
        return matchingMembers.contains { member in
          !focusIndicatorInertSlotExempts(member: member, identity: identity)
            && !focusIndicatorValueVerifiedSlotExempts(member: member, identity: identity)
        } ? viewNodeID : nil
      }
    )
    if ReuseDenialTrace.isEnabled {
      for member in focusIndicatorMembers {
        let slots =
          nodeIfExists(for: member)?
          .focusIndicatorInertSlotIdentities ?? []
        let valueVerifiedSlots =
          nodeIfExists(for: member)?
          .focusIndicatorValueVerifiedSlotIdentities ?? []
        ReuseDenialTrace.recordSuppressionScopeDescription(
          "member-slots(\(member.path))=\(slots.count)+vv\(valueVerifiedSlots.count)"
        )
      }
    }
    scheduleEvaluation(ofNodes: viewNodeIDs)
  }

  /// Schedules the readers of a written state slot for evaluation.
  package func scheduleEvaluationForStateChange(
    _ key: GraphStateSlotKey
  ) {
    recordStateMutation(key)
    scheduleEvaluation(
      ofNodes: ViewGraphInvalidationPlanner.stateChangeDirtyNodeIDs(
        for: key,
        stateSlotDependents: stateSlotDependents
      )
    )
  }

  /// Schedules the node whose observation tracking fired for evaluation.
  package func scheduleEvaluationForObservationChange(
    observedBy identity: Identity
  ) {
    guard let viewNodeID = viewNodeID(for: identity) else {
      return
    }
    #if DEBUG
      if nodesByNodeID[viewNodeID] != nil {
        debugBodyChanges.note(.observation, owner: viewNodeID)
      }
    #endif
    scheduleEvaluation(
      ofNodes: ViewGraphInvalidationPlanner.observationChangeDirtyNodeIDs(
        observedBy: viewNodeID
      )
    )
  }

  /// Resolve wide sets once. Watch the exact lexical mappings and graph links
  /// used to build the index, including misses before a nearest-live remap.
  func wideInvalidationAncestry(for identities: Set<Identity>) -> InvalidationAncestry? {
    guard identities.count > 4 else { return nil }
    if let cached = dirtyState.invalidationAncestry,
      cached.summary.directlyInvalidated == identities
    {
      return cached
    }
    var result = InvalidationAncestry(summary: .init(invalidatedIdentities: identities))
    for identity in identities {
      var lookup: Identity? = identity
      var target: ViewNode?
      while let candidate = lookup {
        result.watchedIdentities.insert(candidate)
        if let node = nodeIfExists(for: candidate) {
          target = node
          break
        }
        lookup = invalidationParents.parent(of: candidate)
      }
      guard let target else {
        result.unanchored = true
        continue
      }
      result.targets.insert(target.viewNodeID)
      var next: ViewNode? = target
      while let ancestor = next, result.ancestors.insert(ancestor.viewNodeID).inserted {
        next = ancestor.parent ?? ancestor.evaluationHost
      }
    }
    dirtyState.invalidationAncestry = result
    return result
  }

  func invalidateAncestry(of node: ViewNodeID) {
    if dirtyState.invalidationAncestry?.ancestors.contains(node) == true {
      dirtyState.invalidationAncestry = nil
    }
  }

  /// Descendant-only sibling of ``structuralInvalidationIntersects`` for the
  /// memo reuse: reports an invalidation at or structurally *below* the
  /// candidate (bridging island seams), while deliberately ignoring the
  /// ancestor direction the memo exemption is for. Unmappable invalidated
  /// identities remap to their nearest live ancestor; one landing at or below
  /// the candidate — or with no live ancestor at all, leaving the changed
  /// region unbounded — denies (mirrors retained reuse's 8ace32a5 stance).
  package func memoSubtreeHasInvalidation(
    _ node: ViewNode, identity: Identity, invalidatedIdentities: Set<Identity>
  ) -> Bool {
    let resolvedIdentity = node.resolvedIdentity.rawValue
    if let ancestry = wideInvalidationAncestry(for: invalidatedIdentities) {
      return ancestry.summary.isDirectlyInvalidated(identity)
        || ancestry.summary.containsInvalidatedDescendant(of: identity)
        || ancestry.summary.isDirectlyInvalidated(resolvedIdentity)
        || ancestry.summary.containsInvalidatedDescendant(of: resolvedIdentity)
        || ancestry.unanchored || ancestry.ancestors.contains(node.viewNodeID)
    }
    return invalidatedIdentities.contains { invalidated in
      invalidated.isDescendant(of: identity)
        || (resolvedIdentity != identity && invalidated.isDescendant(of: resolvedIdentity))
    } || memoSubtreeInvalidationIntersects(node, invalidatedIdentities: invalidatedIdentities)
  }

  private func memoSubtreeInvalidationIntersects(
    _ node: ViewNode,
    invalidatedIdentities: Set<Identity>
  ) -> Bool {
    for invalidatedIdentity in invalidatedIdentities {
      guard let invalidatedNode = nodeIfExists(for: invalidatedIdentity) else {
        guard
          let ancestorNodeID = nearestLiveAncestorNodeID(for: invalidatedIdentity),
          let ancestorNode = nodesByNodeID[ancestorNodeID]
        else {
          return true
        }
        if ancestorNode === node
          || ancestorNode.isDescendantBridgingIslandSeams(of: node)
        {
          return true
        }
        continue
      }
      if invalidatedNode === node
        || invalidatedNode.isDescendantBridgingIslandSeams(of: node)
      {
        return true
      }
    }
    return false
  }

  func structuralInvalidationIntersects(
    _ node: ViewNode,
    invalidatedIdentities: Set<Identity>
  ) -> Bool {
    if let ancestry = wideInvalidationAncestry(for: invalidatedIdentities) {
      if ancestry.unanchored || ancestry.ancestors.contains(node.viewNodeID) { return true }
      var next = node.parent ?? node.evaluationHost
      var seen: Set<ViewNodeID> = []
      while let ancestor = next, seen.insert(ancestor.viewNodeID).inserted {
        if ancestry.targets.contains(ancestor.viewNodeID) { return true }
        next = ancestor.parent ?? ancestor.evaluationHost
      }
      return false
    }
    for invalidatedIdentity in invalidatedIdentities {
      guard let invalidatedNode = nodeIfExists(for: invalidatedIdentity) else {
        // An invalidated identity with no live node names rerooted or
        // departed content. Remap it to the nearest live ancestor — the node
        // that owns the changed region — and test against that. With no live
        // ancestor either, deny: granting reuse on an unconnectable
        // invalidation is how a stale style-hosted subtree survived an
        // explicit-identity state write (the 8ace32a5 wedge). The deny is
        // deliberately frame-wide (every candidate sees the same set): an
        // unanchored identity means the graph cannot bound the changed
        // region, so this frame recomputes — the narrow equivalent of the
        // full-root escalation `nearestLiveAncestorNodeID`'s caller replaced.
        // Such identities require a live invalidator on an unmapped owner
        // (rerooted `.id` content mid-transition). Wide invalidation sets
        // record this case once in the ancestry index.
        guard
          let ancestorNodeID = nearestLiveAncestorNodeID(for: invalidatedIdentity),
          let ancestorNode = nodesByNodeID[ancestorNodeID]
        else {
          return true
        }
        if ancestorNode === node
          || ancestorNode.isDescendantBridgingIslandSeams(of: node)
          || node.isDescendantBridgingIslandSeams(of: ancestorNode)
        {
          return true
        }
        continue
      }
      // Seam-bridging descent: an invalidated node living on a capture-hosted
      // island (a node-backed style body's interior) must still deny reuse of
      // the ancestors above the seam — the strict-parent walk cannot see it,
      // which let retained reuse serve a stale style-hosted subtree
      // after an explicit-identity state write (the 8ace32a5 wedge).
      if invalidatedNode === node
        || invalidatedNode.isDescendantBridgingIslandSeams(of: node)
        || node.isDescendantBridgingIslandSeams(of: invalidatedNode)
      {
        return true
      }
    }
    return false
  }

  /// Resolves an invalidated identity that no longer maps to a live node onto
  /// its nearest live ancestor. A departed identity names torn-down content
  /// (a focused control the previous frame removed, a churned subtree); the
  /// closest ancestor that still exists owns the region the departure
  /// changed, and the identity-axis reuse-conflict scan already denies
  /// retained reuse along that live ancestor chain, so evaluating the
  /// ancestor is the narrow equivalent of the full-root escalation this
  /// replaces. Returns nil for an identity space with no live ancestor at
  /// all (an `.id`-rebased subtree that departed wholesale) — there is no
  /// node an evaluation could target, and the caller drops the identity.
  func nearestLiveAncestorNodeID(for identity: Identity) -> ViewNodeID? {
    var child = identity
    while let parent = invalidationParents.parent(of: child) {
      if let viewNodeID = viewNodeID(for: parent) {
        return viewNodeID
      }
      child = parent
    }
    return nil
  }

  /// Whether the identity still resolves to evaluation work: it maps to a
  /// live node, or the queue boundary can remap it onto a nearest live
  /// ancestor. Used by the rerender pass's target filter so a departed
  /// identity with a live ancestor is carried (and remapped at queue time)
  /// instead of dropped.
  package func hasLiveInvalidationTarget(for identity: Identity) -> Bool {
    viewNodeID(for: identity) != nil || nearestLiveAncestorNodeID(for: identity) != nil
  }

  /// Whether every identity reaches live graph work at or below itself —
  /// WITHOUT the nearest-live-ancestor remap `nodeIDsForInvalidation`
  /// applies. A certified state-write invalidation
  /// (`ViewNode.setStateSlot(ordinal:value:certifiedInvalidationIdentities:)`)
  /// relies on reuse-conflict denial reaching the certified subtrees; an
  /// identity with no node at or below it would deny nothing while its queue
  /// remap re-broadened onto the ancestor, so the caller must fall back to
  /// reader attribution instead.
  package func allIdentitiesReachLiveSubtrees(
    _ identities: Set<Identity>
  ) -> Bool {
    let unmatched = identities.filter { viewNodeID(for: $0) == nil }
    guard !unmatched.isEmpty else {
      return true
    }
    var remaining = unmatched
    for identity in nodeIDByIdentity.keys {
      remaining = remaining.filter { !identity.isDescendant(of: $0) }
      if remaining.isEmpty {
        return true
      }
    }
    return false
  }
}

/// A departed invalidation can be checked against many candidate subtrees in one
/// frame. Reuse the lexical parent values whose construction copies and hashes
/// every component. The graph still checks current membership at every step.
struct InvalidationIdentityParents {
  private(set) var parents: [Identity: Identity] = [:]
  private var remainingComponents: Int

  init(componentBudget: Int = 16_384) {
    remainingComponents = componentBudget
  }

  mutating func parent(of child: Identity) -> Identity? {
    if let cached = parents[child] { return cached }
    guard let parent = child.parent else { return nil }

    // Charge for both arrays. Bounding component slots also bounds retention
    // for unusually deep identities, where an entry count alone would not.
    let depth = child.typedComponents.count
    if depth <= remainingComponents / 2 {
      parents[child] = parent
      remainingComponents -= 2 * depth
    }
    return parent
  }
}

/// Inclusive graph ancestry and the identity lookups used to locate its roots.
package struct InvalidationAncestry: Equatable {
  let summary: InvalidationSummary
  var watchedIdentities: Set<Identity> = []
  var targets: Set<ViewNodeID> = []
  var ancestors: Set<ViewNodeID> = []
  var unanchored = false
}
