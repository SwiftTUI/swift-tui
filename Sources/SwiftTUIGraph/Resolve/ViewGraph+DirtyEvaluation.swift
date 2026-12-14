// The evaluation of dirty nodes: the root evaluator, the selective plan, and its
// diagnostics.

extension ViewGraph {
  package func setRootEvaluator(
    rootIdentity: Identity,
    _ evaluate: @escaping @MainActor () -> Void
  ) {
    // A new root has no surviving parent to diff the old root out. Retire its
    // subtree in the frame draft before the new evaluator adopts any identities.
    if let root, root.identity != rootIdentity {
      // Entity homes belong to the departing root. Release them first so
      // the removal walk retires those nodes along with their parents.
      releaseInactiveEntityRoutes(activeEntities: [])
      removeSubtree(rootedAt: root)
      self.root = nil
    }
    evaluationRootIdentity = rootIdentity
    rootEvaluator = evaluate
  }

  package func setEvaluator(
    for identity: Identity,
    _ evaluate: @escaping @MainActor () -> Void
  ) {
    findOrCreateNode(for: identity).setEvaluator(evaluate)
  }

  package func selectiveDirtyEvaluationPlan() -> DirtyEvaluationPlan? {
    selectiveDirtyEvaluationPlanWithDiagnostics(invalidatedIdentities: []).plan
  }

  package func selectiveDirtyEvaluationPlanWithDiagnostics(
    invalidatedIdentities: Set<Identity>,
    selectiveEvaluationDisabledReasons: [String] = []
  ) -> (plan: DirtyEvaluationPlan?, diagnostics: DirtyEvaluationPlanDiagnostics) {
    let unmappedIdentities = unmappedInvalidatedIdentities(invalidatedIdentities)
    let baseDiagnostics = dirtyPlanBaseDiagnostics(
      invalidatedIdentities: invalidatedIdentities,
      unmappedIdentities: unmappedIdentities,
      selectiveEvaluationDisabledReasons: selectiveEvaluationDisabledReasons
    )
    guard root != nil else {
      return (nil, baseDiagnostics("nil_missing_root", 0))
    }
    guard !dirtyLedger.isEmpty else {
      return (nil, baseDiagnostics("nil_no_dirty_work", 0))
    }

    let planning = ViewGraphDirtyEvaluationPlanner.targetPlan(
      input: ViewGraphDirtyEvaluationPlanningInput(
        hasRoot: root != nil,
        scheduledNodeIDs: dirtyLedger.nodeIDs,
        nodesByNodeID: nodesByNodeID,
        lifecycleEvaluationOwnersByNodeID: lifecycleEvaluationOwnersByNodeID,
        flattenedAuthoredOwnerNodeIDByIdentity: flattenedAuthoredOwnerNodeIDByIdentity
      )
    )
    guard planning.droppedTargetlessNodeCount == 0 else {
      // A target-less dirty node means the plan cannot cover every scheduled
      // node — escalate to a full root evaluation instead of losing
      // the dropped node's re-evaluation (F160; the planner recorded the
      // probe signal at the drop site).
      return (
        nil,
        baseDiagnostics("nil_targetless_frontier", planning.droppedTargetlessNodeCount)
      )
    }
    guard let targetPlan = planning.plan else {
      return (nil, baseDiagnostics("nil_no_frontier", 0))
    }

    for target in targetPlan.targetNodes {
      target.markDirty()
    }

    guard !targetPlan.targetNodes.isEmpty,
      targetPlan.targetNodes.allSatisfy(\.hasEvaluator)
    else {
      return (nil, baseDiagnostics("nil_missing_evaluator", targetPlan.targetNodes.count))
    }

    let plan = DirtyEvaluationPlan(
      frontierNodeIDs: targetPlan.targetNodes.map(\.viewNodeID),
      frontierIdentities: targetPlan.targetNodes.map(\.identity)
    )
    return (plan, baseDiagnostics("formed", plan.frontierIdentities.count))
  }

  package func noDirtyWorkPlanDiagnostics(
    invalidatedIdentities: Set<Identity>
  ) -> DirtyEvaluationPlanDiagnostics {
    let unmappedIdentities = unmappedInvalidatedIdentities(invalidatedIdentities)
    return dirtyPlanBaseDiagnostics(
      invalidatedIdentities: invalidatedIdentities,
      unmappedIdentities: unmappedIdentities
    )("unchanged_no_dirty_work", 0)
  }

  /// Whether any identities are dirty and need evaluation this frame.
  package var hasDirtyWork: Bool {
    !dirtyLedger.isEmpty
  }

  /// Run the root evaluator even if another node has scheduled work since
  /// the last selective pass.
  package func evaluateFromRoot() {
    rootEvaluator?()
    if let evaluationRootIdentity {
      root = nodeIfExists(for: evaluationRootIdentity)
    }
  }

  /// With no plan, try to form one from the current dirty ledger.
  /// Returns true when a selective plan ran.
  package func evaluateDirtyNodes(
    usingOrPlanningIfNil plan: DirtyEvaluationPlan? = nil
  ) -> Bool {
    guard let plan = plan ?? selectiveDirtyEvaluationPlan() else {
      evaluateFromRoot()
      return false
    }

    if ReuseDenialTrace.isEnabled {
      ReuseDenialTrace.recordPlanTargets(
        plan.frontierNodeIDs.compactMap { nodesByNodeID[$0]?.identity.path }
      )
    }
    for viewNodeID in plan.frontierNodeIDs {
      nodesByNodeID[viewNodeID]?.evaluate()
    }
    if let evaluationRootIdentity {
      root = nodeIfExists(for: evaluationRootIdentity)
    }
    return true
  }

  private func unmappedInvalidatedIdentities(
    _ invalidatedIdentities: Set<Identity>
  ) -> [Identity] {
    invalidatedIdentities
      .filter { viewNodeID(for: $0) == nil }
      .sorted()
  }

  private func dirtyPlanBaseDiagnostics(
    invalidatedIdentities: Set<Identity>,
    unmappedIdentities: [Identity],
    selectiveEvaluationDisabledReasons: [String] = []
  ) -> (_ result: String, _ frontierRootCount: Int) -> DirtyEvaluationPlanDiagnostics {
    let remappedCount = unmappedIdentities.filter {
      nearestLiveAncestorNodeID(for: $0) != nil
    }.count
    return { result, frontierRootCount in
      DirtyEvaluationPlanDiagnostics(
        result: result,
        frontierRootCount: frontierRootCount,
        invalidatedIdentityCount: invalidatedIdentities.count,
        unmappedInvalidatedIdentityCount: unmappedIdentities.count,
        unmappedInvalidatedIdentitySample: Array(unmappedIdentities.prefix(5)),
        remappedInvalidatedIdentityCount: remappedCount,
        droppedInvalidatedIdentityCount: unmappedIdentities.count - remappedCount,
        selectiveEvaluationDisabledReasons: selectiveEvaluationDisabledReasons
      )
    }
  }
}
