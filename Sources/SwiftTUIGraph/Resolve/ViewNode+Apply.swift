// Apply: commits a resolved value and its child nodes to this node, and keeps the
// parent links and the node IDs in the value in agreement.

extension ViewNode {
  /// Withdraws the committed subtree's runtime-ID stamp claim so the next
  /// apply takes the slow restamping path. Entity routing calls this when it
  /// adopts this node across identities: the committed value's positional
  /// stamp pairing is no longer verified against the node's next live
  /// children.
  package func withdrawCommittedStampClaim() {
    committed.markSubtreeRuntimeNodeIDsUnstamped()
  }

  package func apply(
    resolved: ResolvedNode,
    children: [ViewNode]
  ) {
    var resolved = resolved
    var children = children
    // Check changed parent links before stamping either representation.
    // Both the full apply and the same-children reclaim below can reparent.
    // A self-pair is a transparent-chain collapse and never sets a parent.
    if parent != nil {
      for index in children.indices.reversed() {
        let child = children[index]
        guard child !== self, child.parent !== self,
          !structuralAncestorsSatisfy({ $0 !== child })
        else { continue }
        recordParentCycle("Refused to adopt ancestor \(child.viewNodeID) as a child.")
        children.remove(at: index)
        resolved.children.remove(at: index)
      }
    }
    refreshChildResolvedMetadata(
      from: resolved.children,
      children: children
    )
    resolved = resolvedWithRuntimeNodeIDs(
      resolved,
      children: children
    )
    // `NodeHandlers` remains the closure-bearing source of truth. Finalize its
    // identity-only projection after this evaluation's registration-producing
    // resolve work; retained-snapshot adoption deliberately bypasses this
    // overwrite so a reused artifact keeps the inventory it was authored with.
    resolved.handlerInventory = registeredHandlers.committedHandlerInventory
    // Reuse fast path: an unchanged reused subtree hands back exactly the nodes
    // already attached, in the same order (recordReusedSubtree resolves each child
    // via findOrCreateNode). The detach and re-parent loops below are then no-ops
    // and the identity Set is pure O(children) overhead, so refresh the committed
    // snapshot and bail. Structural changes (reorder/add/remove) fail the check and
    // take the full reconciliation path.
    if childrenReferToSameNodes(as: children) {
      // Same nodes, same order — but a competing apply may have re-seated a
      // child's `parent` since this node last committed. Reclaim before
      // asserting freshness: a foreign-parented child routes its future
      // staleness walks up the OTHER spine, which would leave the freshness
      // claim set below unrevokable (the strip-click stamp-coherence crash
      // class).
      reclaimForeignParentedChildren(children)
      committed = resolved
      reuseState.freshness.commitApplied()
      invalidateAncestorCachedSnapshots()
      return
    }

    let newChildrenByIdentity = Set(children.map(\.identity))
    for child in liveChildren
    where !newChildrenByIdentity.contains(child.identity) && child.parent === self {
      child.parent = nil
    }

    committed = resolved
    liveChildren = children
    for child in children {
      guard child !== self else {
        continue
      }
      if let abandoned = child.parent, abandoned !== self {
        abandoned.noteChildReseatedAway()
      }
      child.parent = self
    }
    // Every listed child is seated to this node now; the stamps
    // re-adjudicate as one transition. Nothing between the `committed`
    // assignment above and here reads this node's own stamps (the re-seat
    // loop only notifies OTHER abandoned parents), so collapsing the
    // previously split writes is order-equivalent.
    reuseState.freshness.commitApplied()
    ownerGraph?.replaceParentTargets(
      of: viewNodeID,
      with: children.filter { $0 !== self }
    )
    invalidateAncestorCachedSnapshots()
  }

  /// Re-adopts children whose `parent` link was stolen by a competing apply,
  /// notifying the loser. Only contested children pay; the common all-owned
  /// case is a pointer-compare scan.
  private func reclaimForeignParentedChildren(_ children: [ViewNode]) {
    for child in children {
      guard child !== self else {
        continue
      }
      if child.parent !== self {
        child.parent?.noteChildReseatedAway()
        // Teardown can detach a still-listed child. The same-children apply
        // must seat it again before claiming ownership; otherwise its next
        // adopter has no old parent to notify, leaving this listing fresh.
        child.parent = self
      }
    }
  }

  /// A child this node still lists was adopted under a different live parent.
  /// Marks the sticky foreign-parented flag (see `hasForeignParentedChild`) so
  /// value-blind retained reuse stops serving this node's committed
  /// snapshot by identity; the node's own next apply re-owns its children and
  /// clears the flag.
  package func noteChildReseatedAway() {
    reuseState.freshness.markChildReseated()
  }

  package func applyRetainedSnapshot(
    _ snapshot: ResolvedNode,
    viaMemoExemption: Bool = false
  ) {
    // The reuse gate cleared all three freshness verdicts earlier this frame;
    // the refresh below restores only the first. If either of the other two
    // flipped in between, this write-back would leave a node stamped fresh
    // while still carrying a denial — no wrong serve, since the queries AND
    // the stamps, but a state reachable only by that interleaving. A serve
    // through the memoized gate checks the memo variant instead: its
    // foreign-parented exemption is a designed serve, not an interleaving.
    #if DEBUG
      assert(
        viaMemoExemption
          ? reuseState.freshness.admitsMemoWriteBack
          : reuseState.freshness.admitsRetainedWriteBack,
        """
        retained write-back onto a node whose freshness verdict flipped since \
        the gate: \(reuseState.freshness.retainedWriteBackDenialReason?.rawValue ?? "-") \
        node=\(viewNodeID) identity=\(identity.path)
        """
      )
    #else
      // Release: the same read-only check, only on the frames this node's
      // graph samples. On every other frame it costs one weak load.
      if ownerGraph?.frameSampling.soundnessOracles == true,
        let denial = viaMemoExemption
          ? reuseState.freshness.memoWriteBackDenialReason
          : reuseState.freshness.retainedWriteBackDenialReason
      {
        SoundnessProbeConfiguration.recordStampCoherenceViolation(
          "retained write-back with \(denial.rawValue) node=\(viewNodeID) identity=\(identity.path)"
        )
      }
    #endif
    var snapshot = snapshot
    snapshot.viewNodeID = viewNodeID
    snapshot.recomputeSubtreeRuntimeNodeIDsStamped()
    committed = snapshot
    reuseState.freshness.snapshotRefreshed()
    invalidateAncestorCachedSnapshots()
  }

  private func refreshChildResolvedMetadata(
    from resolvedChildren: [ResolvedNode],
    children: [ViewNode]
  ) {
    guard resolvedChildren.count == children.count else {
      return
    }

    for (resolvedChild, child) in zip(resolvedChildren, children) {
      child.refreshResolvedMetadata(from: resolvedChild)
    }
  }

  package func refreshResolvedMetadata(
    from resolved: ResolvedNode
  ) {
    committed.structuralPath = resolved.structuralPath
    committed.structuralEdgeRole = resolved.structuralEdgeRole
    committed.entityIdentity = resolved.entityIdentity
    committed.entityStructuralPath = resolved.entityStructuralPath
    committed.declarationOwnerEdge = resolved.declarationOwnerEdge
    committed.typeDiscriminator = resolved.typeDiscriminator
  }

  private func childrenReferToSameNodes(
    as candidate: [ViewNode]
  ) -> Bool {
    guard candidate.count == liveChildren.count else {
      return false
    }
    for index in candidate.indices where candidate[index] !== liveChildren[index] {
      return false
    }
    return true
  }

  private func resolvedWithRuntimeNodeIDs(
    _ resolved: ResolvedNode,
    children: [ViewNode]
  ) -> ResolvedNode {
    // Fast path: a subtree value whose stamps are already complete and whose
    // root carries this node's ID was produced from committed snapshots
    // (retained reuse hands back `node.snapshot()`, child evaluations return
    // their freshly committed roots), so every descendant stamp is already
    // the one this walk would write.  Skipping the recursion keeps a fresh
    // ancestor's apply O(direct children) instead of O(subtree) struct
    // copies over large reused regions.  The flag is trustworthy because the
    // count-guard-unmet branch below withdraws it whenever child stamps were
    // spliced in unverified (Group splices, capture-host injections).  The
    // remaining seam where a stale interior could hide under a matching root
    // is the known divergent-resolvedIdentity capture-host orphaning bug
    // (reuse-host guard work tracks it); the debug assertion below trips
    // loudly if any such value reaches a skip.
    if resolved.subtreeRuntimeNodeIDsStamped, resolved.viewNodeID == viewNodeID {
      #if DEBUG
        assertResolvedStampsCoherent(resolved, children: children)
      #else
        // Release: run the same read-only oracle only on the frames this
        // node's graph samples. On every other frame it costs one weak load.
        if ownerGraph?.frameSampling.soundnessOracles == true,
          let violation = resolvedStampsCoherenceViolation(resolved, children: children)
        {
          SoundnessProbeConfiguration.recordStampCoherenceViolation(violation)
        }
      #endif
      return resolved
    }
    var resolved = resolved
    resolved.viewNodeID = viewNodeID
    if resolved.children.count == children.count {
      let stampedChildren = zip(resolved.children, children).map { childResolved, childNode in
        // Transparent-chain fixed point: this node absorbed a node-less chain
        // level (`.frame` wrapper -> `.id` -> primitive), so the positional
        // pairing lands back on the absorber itself. The absorbed level's
        // value takes the absorber's stamp, but the values BELOW it belong to
        // the chain's interior nodes and arrived stamped by those nodes' own
        // applies. Recursing the self-pairing would clobber every deeper
        // stamp with the absorber's ID — the committed value tree would then
        // claim the interior head is the absorber, and teardown's value
        // descent could never reach the interior node again (it re-enters the
        // absorber and strands the head as a churn orphan).
        if childNode === self {
          var absorbed = childResolved
          absorbed.viewNodeID = viewNodeID
          absorbed.recomputeSubtreeRuntimeNodeIDsStamped()
          return absorbed
        }
        return childNode.resolvedWithRuntimeNodeIDs(
          childResolved,
          children: childNode.liveChildren
        )
      }
      resolved.setChildrenPreservingDerivedState(stampedChildren)
      resolved.recomputeSubtreeRuntimeNodeIDsStamped()
    } else {
      // Count guard unmet (Group splices, passthrough bodies, capture-host
      // injections like the toolbar reconcile): the walk could not pair this
      // value's children with this node's live children, so the child stamps
      // are unverified and may belong to other live nodes.  Claiming subtree
      // completeness here let a later apply fast-path over foreign stamps
      // (the gallery tab-switch stamp-coherence crash), so withdraw the
      // claim and leave this subtree to the slow restamping path.
      resolved.markSubtreeRuntimeNodeIDsUnstamped()
    }
    return resolved
  }

  /// Debug-only coherence check for the stamping fast path: every value
  /// stamp in the skipped subtree must equal the positionally paired live
  /// node's ID wherever the pairing is defined (count-aligned levels), i.e.
  /// exactly what the full walk would have written.
  private func assertResolvedStampsCoherent(
    _ resolved: ResolvedNode,
    children: [ViewNode]
  ) {
    #if DEBUG
      if let violation = resolvedStampsCoherenceViolation(resolved, children: children) {
        assertionFailure(violation)
      }
    #endif
  }

  /// Read-only stamp-coherence check shared by the DEBUG assertion and the
  /// release-sampled soundness probe (``SoundnessProbeConfiguration``). Returns
  /// a divergence description, or `nil` when the skipped subtree's stamps match
  /// what the full restamping walk would write. Tolerates count mismatch (Group
  /// splices / capture-host injections) by stopping descent — exactly like the
  /// full walk withdraws its completeness claim — so it never false-positives on
  /// an intentionally unverified seam.
  package func resolvedStampsCoherenceViolation(
    _ resolved: ResolvedNode,
    children: [ViewNode]
  ) -> String? {
    guard resolved.viewNodeID == viewNodeID else {
      return
        "stamp skip: value stamp \(String(describing: resolved.viewNodeID)) "
        + "diverges from live node \(viewNodeID) at \(identity)"
    }
    guard resolved.children.count == children.count else {
      return nil
    }
    for (childResolved, childNode) in zip(resolved.children, children) {
      // Mirror the stamping walk's transparent-chain fixed point: a
      // self-paired child value carries the absorber's stamp, and the values
      // below it belong to the chain's interior nodes — the full walk does
      // not restamp past the self-pairing, so the checker must not demand
      // absorber stamps there either.
      if childNode === self {
        if childResolved.viewNodeID != viewNodeID {
          return
            "stamp skip: absorbed chain value stamp "
            + "\(String(describing: childResolved.viewNodeID)) diverges from absorber "
            + "\(viewNodeID) at \(identity)"
        }
        continue
      }
      if let violation = childNode.resolvedStampsCoherenceViolation(
        childResolved,
        children: childNode.liveChildren
      ) {
        return violation
      }
    }
    return nil
  }

  package var participatesInStructuralLifecycle: Bool {
    !suppressesStructuralLifecycle
      && structuralAncestorsSatisfy { $0.committed.indexedChildSource == nil }
  }

  private func structuralAncestorsSatisfy(_ predicate: (ViewNode) -> Bool) -> Bool {
    var ancestor = parent
    var visited: Set<ObjectIdentifier> = []
    while let current = ancestor {
      guard visited.insert(ObjectIdentifier(current)).inserted else {
        recordParentCycle("Encountered a repeated parent \(current.viewNodeID).")
        return false
      }
      guard predicate(current) else { return false }
      ancestor = current.parent
    }
    return true
  }

  private func recordParentCycle(_ message: String) {
    ownerGraph?.recordFrameRuntimeIssue(
      RuntimeIssue(
        severity: .error, code: .Structure.parentCycle, origin: .framework, message: message,
        identity: identity)
    )
  }
}
