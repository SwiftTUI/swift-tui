// The teardown barrier and `finalizeFrame`: the stages that remove departed
// nodes, run to a fixed point, and the commit of the frame.

extension ViewGraph {
  /// Finalize-barrier teardown of pushed-destination surface content subtrees
  /// that departed a `NavigationStack` host's active set this frame (see
  /// `recordActiveNavigationSurfaces`). Runs the SAME `removeSubtree` cascade a
  /// host departure uses (`.sparingVisitedDescendants`), so a live descendant
  /// the arriving generation re-adopted at a re-rooted identity is spared while
  /// the departed content root and its detached-hosted Button base/overlay are
  /// retired. Self-consuming: the queue is drained here, and a re-run in the
  /// same barrier (the preview/finalize pair) is a no-op.
  ///
  /// A departed content node is skipped when it is visited this frame — a node
  /// re-entered some host's active set is live, never a leak. Departed content
  /// nodes are, by construction, not visited: their host reminted a fresh
  /// surface whose content is a distinct node.
  private func tearDownDepartedNavigationSurfaces() {
    let departed = teardownBarrierWork.nodeIDs(for: .departedNavigationSurface)
    guard !departed.isEmpty else {
      return
    }
    consumeTeardownWork(.departedNavigationSurface, for: departed)
    for nodeID in departed {
      guard let node = nodeIfExists(for: nodeID) else {
        continue
      }
      if node.visitedThisFrame(currentFrameID) {
        continue
      }
      removeSubtree(rootedAt: node, policy: .sparingVisitedDescendants)
    }
  }

  /// RC-3 finalize-barrier sweep of stale detached-hosted roots. The lifetime
  /// relation (automatic resolve scopes and value-only interior anchors) keeps
  /// a resolved-but-uncommitted subtree alive until its HOST departs, because
  /// resolution is that subtree's only lifetime anchor. When source-cardinality
  /// churn re-records a NEW detached-hosted root under a still-live host, the
  /// SUPERSEDED prior root is reachable through neither committed children nor
  /// the arriving resolution, yet it lingers in `visitedNodeIDs` (a union that
  /// only shrinks through `removeSubtree`) and keeps republishing its runtime
  /// registrations every frame — the host never departs, so the relation's own
  /// host-departure teardown never fires. (Its identity-keyed registration is
  /// masked whenever a live twin under the same identity coexists, and exposed —
  /// a stray action — whenever it does not: the FrameworkStress-007 3/4 flip.)
  ///
  /// This sweep retires such roots at the frame barrier through the SAME
  /// `removeSubtree` cascade the host-departure descent uses, but only when the
  /// root is unambiguously superseded, gated on four conditions that ALL hold:
  ///
  ///   1. not (re-)recorded this frame — the host's resolution did not re-declare
  ///      it as detached content;
  ///   2. not visited this frame — neither re-evaluated NOR reused into a live
  ///      position (`pushEvaluationDepth`/`beginReuse` both stamp the visit), so it
  ///      is absent from the frame's live tree;
  ///   3. not an entity's routed home — an entity may re-home it elsewhere, which
  ///      the frame barrier's `prunePendingEntityRoutedRemovals` owns;
  ///   4. its HOST was EVALUATED this frame (`evaluatedNodeIDsThisFrame`).
  ///
  /// Condition 4 is the load-bearing discriminator and replaces the tempting
  /// parent/evaluation-host anchor-survival check (which is UNSOUND here: a
  /// superseded root retains a weak back-reference to a live ancestor — the
  /// teardown-coherence oracle even counts it "anchored" — so an anchor test can
  /// never fire on the leak). Both recording sites run only inside a host's body
  /// evaluation, so a host that evaluated this frame necessarily re-declared its
  /// CURRENT detached content; any related root under it left un-re-recorded is
  /// therefore genuinely superseded. Conversely an idle-but-live active nav root
  /// (host not re-evaluated this frame) is spared because its host is absent from
  /// `evaluatedNodeIDsThisFrame` — the case the anchor check was meant to protect,
  /// covered precisely. Descent spares visited nodes so a live descendant the
  /// arriving tree re-adopted is never torn down.
  ///
  /// This is also how a row leaves a lazy collection that scrolled. The host
  /// keeps the state of a row whose element is still in the data
  /// (``DormantRowStates``).
  private func sweepStaleDetachedHostedRoots(
    activeEntities: Set<EntityIdentity>
  ) {
    let candidates = lifetimeAnchors.anchorsByNodeID.flatMap { root, anchors in
      anchors.compactMap { anchor -> (ViewNodeID, ViewNodeID)? in
        guard case .hostedDetached(let host) = anchor else {
          return nil
        }
        return (root, host)
      }
    }
    guard !candidates.isEmpty else {
      return
    }
    var rowHosts: Set<ViewNodeID> = []
    defer {
      for host in rowHosts {
        nodeIfExists(for: host).map(forgetUndeclaredRowStates(hostedBy:))
      }
    }
    for (root, host) in candidates {
      // A departed host already owns its hosted subtree's teardown.
      guard let hostNode = nodeIfExists(for: host) else {
        continue
      }
      // A prior candidate's cascade may already have removed this root.
      guard let rootNode = nodeIfExists(for: root) else {
        continue
      }
      if detachedHostedRootsRecordedThisFrame.contains(root) {
        continue
      }
      if rootNode.visitedThisFrame(currentFrameID) {
        continue
      }
      if let context = lifetimeReachabilityContext(activeEntities: activeEntities),
        lifetimeAnchors.keepDecision(
          for: root,
          removalCascade: [host],
          context: context
        ).shouldKeep
      {
        continue
      }
      guard evaluatedNodeIDsThisFrame.contains(host) else {
        continue
      }
      if rootNode.hostedRow != nil {
        keepRowState(rootedAt: rootNode, hostedBy: hostNode)
        rowHosts.insert(host)
      }
      removeSubtree(rootedAt: rootNode, policy: .sparingVisitedDescendants)
    }
  }

  /// Runs a whole frame that takes `resolved` as its result: it begins the
  /// frame, records the tree as a reused subtree, and finalizes the frame.
  /// Tests and snapshot hosting use it. Production resolve does not.
  @discardableResult
  package func runFrame(
    applying resolved: ResolvedNode,
    placed: ViewportVisibilitySummary? = nil,
    invalidator: (any Invalidating)? = nil
  ) -> [LifecycleCommitEntry] {
    beginFrame()
    recordReusedSubtree(
      resolved,
      invalidator: invalidator
    )
    return finalizeFrame(
      resolved: resolved,
      placed: placed
    )
  }

  package func finalizeFrame(
    rootIdentity: Identity
  ) -> [LifecycleCommitEntry] {
    guard let root else {
      self.root = nodeIfExists(for: rootIdentity)
      return []
    }
    return finalizeFrame(
      resolved: root.snapshot(),
      placed: nil
    )
  }

  package func finalizeFrame(
    resolved: ResolvedNode,
    placed: ViewportVisibilitySummary?
  ) -> [LifecycleCommitEntry] {
    return finalizeFrame(
      rootIdentity: resolved.identity,
      resolved: resolved,
      placed: placed
    )
  }

  func teardownWorkSnapshot() -> TeardownWorkSnapshot {
    TeardownWorkSnapshot(
      resolveScopeScratchNodeIDs: teardownBarrierWork.nodeIDs(
        for: .resolveScopeScratch
      ),
      entityRoutedRemovalNodeIDs: teardownBarrierWork.nodeIDs(
        for: .entityRoutedRemoval
      ),
      absorbedShadowNodeIDs: teardownBarrierWork.nodeIDs(
        for: .absorbedShadow
      ),
      departedNavigationSurfaceNodeIDs: teardownBarrierWork.nodeIDs(
        for: .departedNavigationSurface
      ),
      dormantRestorePlaceholderNodeIDs: teardownBarrierWork.nodeIDs(
        for: .dormantRestorePlaceholder
      ),
      sparedVisitedDescentNodeIDs: teardownBarrierWork.nodeIDs(
        for: .sparedVisitedDescent
      )
    )
  }

  private func runTeardownStage(
    _ stage: TeardownBarrierStage,
    iteration: Int,
    trace: TeardownBarrierTraceRecorder?,
    _ body: () -> Void
  ) {
    guard let trace else {
      body()
      return
    }
    let nodesBefore = Set(nodesByNodeID.keys)
    let workBefore = teardownWorkSnapshot()
    body()
    trace.record(
      iteration: iteration,
      stage: stage,
      nodesBefore: nodesBefore,
      nodesAfter: Set(nodesByNodeID.keys),
      workBefore: workBefore,
      workAfter: teardownWorkSnapshot()
    )
  }

  package func debugEnqueueTeardownWork(
    _ reason: TeardownDebugWorkReason,
    nodeID: ViewNodeID
  ) {
    switch reason {
    case .resolveScopeScratch:
      enqueueTeardownWork(.resolveScopeScratch, for: nodeID)
    case .entityRoutedRemoval:
      enqueueTeardownWork(.entityRoutedRemoval, for: nodeID)
    case .absorbedShadow:
      enqueueTeardownWork(.absorbedShadow, for: nodeID)
    case .departedNavigationSurface:
      enqueueTeardownWork(.departedNavigationSurface, for: nodeID)
    }
  }

  private func pruneResolveScopeScratch() {
    let candidates = teardownBarrierWork.nodeIDs(for: .resolveScopeScratch)
    guard !candidates.isEmpty else {
      return
    }
    consumeTeardownWork(.resolveScopeScratch, for: candidates)
    for nodeID in candidates.sorted() {
      guard let node = nodeIfExists(for: nodeID),
        nodeID != root?.viewNodeID
      else {
        continue
      }
      removeSubtree(
        rootedAt: node,
        policy: .absorbingIntoCollapse
      )
    }
  }

  /// Barrier verdict for nodes a departing-subtree descent spared on the
  /// visited-this-frame keep-guard (`.sparedVisitedDescent`). The spare
  /// protects genuine mid-frame re-adoptions, but "visited" also holds for a
  /// node a SUPERSEDED same-frame pass resolved and the committed pass
  /// dropped — the toolbar capture-host strand: the departing wrapper's
  /// teardown already cleared every edge naming the spared node, so nothing
  /// ever reclaims it and the F91 census flags it stored-but-unreachable. At
  /// the barrier all applies have settled, so the census's own reachability
  /// walk is the verdict: a spare reachable from the committed root (or
  /// holding a qualified entity home) is kept; an unreachable spare is
  /// exactly the node the leak census would flag and is removed.
  /// Descendants spared by the reclaim's own descent re-enqueue through the
  /// same reason, so the fixed-point iteration drains the whole island.
  ///
  /// The parent-detached keep-guard in ``removeSubtree(rootedAt:committedSnapshot:policy:isSubtreeDescent:walk:)``
  /// is the second producer of this reason, for the same reason: it keeps a
  /// node on a LIVENESS PROXY (identity-index ownership, an entity route)
  /// rather than a lifetime anchor, and the rest of the cascade goes on
  /// severing edges that name it without re-examining a node already in the
  /// walk's entered set.
  /// Pending entity removals also use this verdict when a superseded pass
  /// visited a row before the accepted pass removed it. Consuming that debt
  /// merely because the row was visited would leave it beyond later diffs.
  private func pruneSparedVisitedDescentStrands(
    candidateRootID: ViewNodeID,
    activeEntities: Set<EntityIdentity>
  ) {
    pruneUnreachableBarrierCandidates(
      .sparedVisitedDescent,
      candidateRootID: candidateRootID,
      activeEntities: activeEntities
    )
  }

  /// Barrier verdict for dormant-archive restore placeholders
  /// (`.dormantRestorePlaceholder`). Restore seeds one placeholder per
  /// archived record before the returning payload resolves; the payload
  /// adopts every record it still declares. A record it no longer claims (a
  /// child removed while its tab was dormant, a surface re-keyed since) is a
  /// parentless, unanchored, never-visited node that no other teardown path
  /// reaches: it stayed stored forever, counted by the census, and a later
  /// resolve at its identity adopted it with stale state. The census
  /// reachability walk decides, as for spared-descent strands.
  private func pruneUnclaimedDormantRestorePlaceholders(
    candidateRootID: ViewNodeID,
    activeEntities: Set<EntityIdentity>
  ) {
    pruneUnreachableBarrierCandidates(
      .dormantRestorePlaceholder,
      candidateRootID: candidateRootID,
      activeEntities: activeEntities
    )
  }

  /// Consumes `reason`'s work and removes each candidate the lifetime
  /// reachability walk from the committed root cannot reach.
  private func pruneUnreachableBarrierCandidates(
    _ reason: TeardownWorkReason,
    candidateRootID: ViewNodeID,
    activeEntities: Set<EntityIdentity>
  ) {
    let candidates = teardownBarrierWork.nodeIDs(for: reason)
    guard !candidates.isEmpty else {
      return
    }
    consumeTeardownWork(reason, for: candidates)
    let stored = candidates.filter { nodeID in
      nodeIfExists(for: nodeID) != nil
        && nodeID != candidateRootID
        && nodeID != root?.viewNodeID
    }
    guard !stored.isEmpty,
      let context = lifetimeReachabilityContext(
        candidateRootID: candidateRootID,
        activeEntities: activeEntities
      )
    else {
      return
    }
    let reachableNodeIDs = lifetimeAnchors.reachableNodeIDs(context: context).nodeIDs
    for nodeID in stored.sorted() where !reachableNodeIDs.contains(nodeID) {
      guard let node = nodeIfExists(for: nodeID) else {
        continue
      }
      removeSubtree(
        rootedAt: node,
        policy: .barrierAdjudicated
      )
    }
  }

  @discardableResult
  private func settleTeardownBarrier(
    candidateRootID: ViewNodeID,
    activeEntities: Set<EntityIdentity>,
    trace: TeardownBarrierTraceRecorder?,
    afterStage: ((TeardownBarrierStage, Int) -> Void)? = nil
  ) -> TeardownBarrierResult {
    precondition(
      nodeIfExists(for: candidateRootID) != nil,
      "teardown barrier candidate root must remain stored"
    )
    let iterationBound = max(
      2,
      2
        * (nodesByNodeID.count
          + lifetimeAnchors.edgeCount
          + teardownBarrierWork.reasonCount
          + 1)
    )

    for iteration in 0..<iterationBound {
      let nodesBefore = Set(nodesByNodeID.keys)
      let anchorsBefore = lifetimeAnchors
      let workBefore = teardownBarrierWork

      runTeardownStage(.resolveScopeScratch, iteration: iteration, trace: trace) {
        pruneResolveScopeScratch()
      }
      afterStage?(.resolveScopeScratch, iteration)
      runTeardownStage(.entityRoutedRemoval, iteration: iteration, trace: trace) {
        prunePendingEntityRoutedRemovals(activeEntities: activeEntities)
      }
      afterStage?(.entityRoutedRemoval, iteration)
      runTeardownStage(.absorbedShadow, iteration: iteration, trace: trace) {
        pruneAbsorbedShadowedNodes(activeEntities: activeEntities)
      }
      afterStage?(.absorbedShadow, iteration)
      runTeardownStage(
        .staleDetachedHostedRoot,
        iteration: iteration,
        trace: trace
      ) {
        sweepStaleDetachedHostedRoots(activeEntities: activeEntities)
      }
      afterStage?(.staleDetachedHostedRoot, iteration)
      runTeardownStage(
        .departedNavigationSurface,
        iteration: iteration,
        trace: trace
      ) {
        tearDownDepartedNavigationSurfaces()
      }
      afterStage?(.departedNavigationSurface, iteration)
      runTeardownStage(
        .dormantRestorePlaceholder,
        iteration: iteration,
        trace: trace
      ) {
        pruneUnclaimedDormantRestorePlaceholders(
          candidateRootID: candidateRootID,
          activeEntities: activeEntities
        )
      }
      afterStage?(.dormantRestorePlaceholder, iteration)
      runTeardownStage(
        .sparedVisitedDescent,
        iteration: iteration,
        trace: trace
      ) {
        pruneSparedVisitedDescentStrands(
          candidateRootID: candidateRootID,
          activeEntities: activeEntities
        )
      }
      afterStage?(.sparedVisitedDescent, iteration)

      let madeProgress =
        nodesBefore != Set(nodesByNodeID.keys)
        || anchorsBefore != lifetimeAnchors
        || workBefore != teardownBarrierWork
      if !madeProgress {
        trace?.finish(endingWork: teardownWorkSnapshot())
        guard teardownBarrierWork.isEmpty else {
          SoundnessProbeConfiguration.recordBarrierNonConvergence(
            "teardown barrier made no progress with work=\(teardownBarrierWork)"
          )
          return TeardownBarrierResult(
            didConverge: false,
            iterationCount: iteration + 1,
            iterationBound: iterationBound
          )
        }
        assert(teardownWorkSnapshot().totalCount == 0)
        return TeardownBarrierResult(
          didConverge: true,
          iterationCount: iteration + 1,
          iterationBound: iterationBound
        )
      }
    }

    trace?.finish(endingWork: teardownWorkSnapshot())
    SoundnessProbeConfiguration.recordBarrierNonConvergence(
      "teardown barrier exceeded derived bound \(iterationBound) work=\(teardownBarrierWork)"
    )
    return TeardownBarrierResult(
      didConverge: false,
      iterationCount: iterationBound,
      iterationBound: iterationBound
    )
  }

  package func debugSettleTeardownBarrier(
    resolved: ResolvedNode,
    trace: TeardownBarrierTraceRecorder? = nil,
    afterStage: ((TeardownBarrierStage, Int) -> Void)? = nil
  ) -> TeardownBarrierResult {
    guard let candidateRootID = nodeIfExists(for: resolved.identity)?.viewNodeID else {
      preconditionFailure("debug teardown barrier requires a stored candidate root")
    }
    return settleTeardownBarrier(
      candidateRootID: candidateRootID,
      activeEntities: entityIdentities(in: resolved),
      trace: trace,
      afterStage: afterStage
    )
  }

  package func previewLifecycleEventPlan(
    rootIdentity: Identity,
    resolved: ResolvedNode,
    placed: ViewportVisibilitySummary?,
    debugTeardownTrace: TeardownBarrierTraceRecorder? = nil
  ) -> ViewGraphFrameLifecycleEventPlan {
    // The finalize-frame teardown barrier emits the departed subtrees'
    // cancel/disappear events (an entity-routed removal deferred out of the
    // structural diff resolves here, once the full old-vs-new entity set is
    // known). Run it for the preview too, so the previewed plan matches the
    // committed one. Both prunes are self-consuming — the later
    // `finalizeFrame` re-run is a no-op — and an aborted candidate rolls the
    // mutations back with the rest of the prepared frame state.
    guard let candidateRootID = nodeIfExists(for: rootIdentity)?.viewNodeID else {
      preconditionFailure("lifecycle preview requires a stored candidate root")
    }
    let barrierResult = settleTeardownBarrier(
      candidateRootID: candidateRootID,
      activeEntities: entityIdentities(in: resolved),
      trace: debugTeardownTrace
    )
    precondition(
      barrierResult.didConverge,
      "lifecycle preview teardown barrier did not converge"
    )
    return frameLifecycleEventPlan(
      resolved: resolved,
      placed: placed
    )
  }

  package func finalizeFrame(
    rootIdentity: Identity,
    resolved: ResolvedNode,
    placed: ViewportVisibilitySummary?,
    previewedPlan: ViewGraphFrameLifecycleEventPlan? = nil
  ) -> [LifecycleCommitEntry] {
    finalizeFrame(
      rootIdentity: rootIdentity,
      resolved: resolved,
      placed: placed,
      previewedPlan: previewedPlan,
      debugTeardownTrace: nil
    )
  }

  package func finalizeFrame(
    rootIdentity: Identity,
    resolved: ResolvedNode,
    placed: ViewportVisibilitySummary?,
    previewedPlan: ViewGraphFrameLifecycleEventPlan? = nil,
    debugTeardownTrace: TeardownBarrierTraceRecorder?
  ) -> [LifecycleCommitEntry] {
    root = nodeIfExists(for: rootIdentity)
    guard let candidateRootID = root?.viewNodeID else {
      preconditionFailure("frame finalization requires a stored candidate root")
    }
    let activeEntities = entityIdentities(in: resolved)
    let barrierResult = settleTeardownBarrier(
      candidateRootID: candidateRootID,
      activeEntities: activeEntities,
      trace: debugTeardownTrace
    )
    precondition(
      barrierResult.didConverge,
      "frame finalization teardown barrier did not converge"
    )
    for viewNodeID in frameOrder {
      guard let node = nodesByNodeID[viewNodeID] else {
        continue
      }
      node.setCommittedPresence(true)
      guard !node.wasPresentAtFrameStart else {
        continue
      }
      node.setLifecycleState(.alive)
    }

    // The async ordered-commit path already planned this frame's lifecycle
    // events for its drop-eligibility preview; nothing runs between the
    // preview and this finalize on the main actor, so the plan is reused
    // instead of recomputed (F61). The DEBUG recompute pins that premise: a
    // divergence means some state feeding the planner changed between
    // preview and commit, which would have shipped as a silently different
    // committed plan.
    let lifecyclePlan: ViewGraphFrameLifecycleEventPlan
    if let previewedPlan {
      #if DEBUG
        let recomputed = frameLifecycleEventPlan(
          resolved: resolved,
          placed: placed
        )
        assert(
          recomputed.events == previewedPlan.events,
          "previewed lifecycle events diverged from the committed frame's plan"
        )
        assert(
          recomputed.viewportLifecycleOrder == previewedPlan.viewportLifecycleOrder,
          "previewed viewport-lifecycle order diverged from the committed frame's plan"
        )
      #endif
      lifecyclePlan = previewedPlan
    } else {
      lifecyclePlan = frameLifecycleEventPlan(
        resolved: resolved,
        placed: placed
      )
    }
    latestLifecycleEvents = lifecyclePlan.events
    viewportLifecycleNodesByKey = lifecyclePlan.viewportLifecycleNodesByKey
    viewportLifecycleOrder = lifecyclePlan.viewportLifecycleOrder

    // A node visited this frame can be gone by commit (a mid-resolve
    // displacement eviction of an already-visited occupant, a reclaimed
    // shadowed mint) — carrying its ID into `visitedNodeIDs` would strand a dead
    // entry there forever.
    visitedNodeIDs.formUnion(frameOrder.filter { nodesByNodeID[$0] != nil })
    if frameSampling.soundnessOracles {
      // Teardown can intentionally leave inert child value copies in an
      // ancestor's committed tree until that ancestor next applies. Refresh
      // the derived handler currency after the accepted frame's live set has
      // settled: an exact stored/live owner contributes its current committed
      // projection, while a departed stamp clears only the stale bookkeeping.
      // The strict committed-vs-live oracle then reads a
      // canonical committed artifact without treating lazy structural
      // rewiring as a handler-loss defect.
      let canonicalRootNodeID = root?.viewNodeID
      let canonicalRootInventory = root?.committed.handlerInventory
      let committedVisitedNodeIDs = visitedNodeIDs
      let committedNodesByNodeID = nodesByNodeID
      root?.reconcileCommittedHandlerInventory { viewNodeID in
        guard committedVisitedNodeIDs.contains(viewNodeID) else {
          return nil
        }
        if viewNodeID == canonicalRootNodeID {
          return canonicalRootInventory
        }
        guard
          let node = committedNodesByNodeID[viewNodeID],
          node.committed.viewNodeID == viewNodeID
        else {
          return nil
        }
        // The committed projection is the artifact under test. Rebuilding
        // from closure-bearing source records here would silently repair the
        // same stamping/publication defect the strict oracle must expose.
        return node.committed.handlerInventory
      }
    }
    releaseInactiveEntityRoutes(
      activeEntities: activeEntities
    )
    pruneDepartedChangeObservationValues()
    dirtyLedger.removeAll()
    stateMutationKeys.removeAll(keepingCapacity: true)
    stateMutationOwnersByKey.removeAll(keepingCapacity: true)
    if frameSampling.soundnessOracles,
      let violation = teardownCoherenceViolation()
    {
      if violation.isOverRemoval {
        SoundnessProbeConfiguration.recordTeardownCoherenceViolation(violation.detail)
      } else {
        // The leak direction stays assert-free until its measured residual
        // class (F91: lazy/List content strands under flipped branches —
        // see the leak-census ratchet in `FrameworkStressTests`) is burned
        // down; `teardownCoherenceLeakCount` watches it independently so
        // the class cannot grow silently.
        SoundnessProbeConfiguration.recordTeardownCoherenceLeak(
          violation.detail,
          unreachableCount: violation.unreachableCount
        )
      }
      #if DEBUG
        // The stale-alias direction measured zero across the stress suite
        // when introduced, so any hit is a regression of the deleted sweep's
        // failure mode.
        if violation.isOverRemoval {
          assertionFailure(violation.detail)
        }
      #endif
    }
    if frameSampling.soundnessOracles {
      for violation in strandedFreshServableViolations() {
        SoundnessProbeConfiguration.recordStrandedListingViolation(violation)
        #if DEBUG
          // Measured zero across the whole suite when introduced (4768 tests),
          // and neutering `noteChildReseatedAway` produces exactly one report —
          // the Tab-wrap strand — so a hit is a regression of that fix, not a
          // legitimate shape the sweep never saw.
          assertionFailure(violation)
        #endif
      }
    }
    return latestLifecycleEvents
  }
}
