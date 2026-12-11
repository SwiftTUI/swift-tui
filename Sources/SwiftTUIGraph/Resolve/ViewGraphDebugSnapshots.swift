extension ViewGraph {
  package struct ObjectDependencySnapshot: Equatable {
    package var objectIdentifier: String
    package var dependents: Set<ViewNodeID>
  }

  package struct DebugTotalStateSnapshot: Equatable {
    package var tracksHotReloadDeclarations: Bool
    package var hotReloadReplay: HotReloadReplay?
    package var hotReloadTypeAliases: [String: String]
    package var root: Identity?
    package var nodesByNodeID: [ViewNodeID: ViewNode.DebugTotalStateSnapshot]
    package var nodesByOwnerLifetimeID: [NodeOwnerLifetimeID: ViewNodeID]
    package var nodeIDByIdentity: [Identity: ViewNodeID]
    package var identityByNodeID: [ViewNodeID: Identity]
    package var nodeIDsByStructuralPath: [StructuralPath: Set<ViewNodeID>]
    package var entityRoutingTable: EntityRoutingTable
    package var lifetimeAnchors: LifetimeAnchorIndex
    package var nextViewNodeIDRawValue: UInt64
    package var flattenedAuthoredOwnerNodeIDByIdentity: [Identity: ViewNodeID]
    package var effectRegistrationOwnerNodeIDs: Set<ViewNodeID>
    package var rootEvaluator: Bool
    package var evaluationRootIdentity: Identity?
    package var viewportLifecycleNodesByKey: [ViewportLifecycleKey: LifecycleStateNode]
    package var viewportLifecycleOrder: [ViewportLifecycleKey]
    package var frameOrder: [ViewNodeID]
    package var evaluatedNodeIDsThisFrame: Set<ViewNodeID>
    package var stableTaskCancelEvents: [LifecycleCommitEntry]
    package var stableTaskStartEvents: [LifecycleCommitEntry]
    package var structuralAppearEvents: [LifecycleCommitEntry]
    package var structuralTaskCancelEvents: [LifecycleCommitEntry]
    package var structuralDisappearEvents: [LifecycleCommitEntry]
    package var teardownBarrierWork: TeardownBarrierWork
    package var invalidationAncestry: InvalidationAncestry?
    package var invalidatedNodeIDs: Set<ViewNodeID>
    package var graphLocalDirtyNodeIDs: Set<ViewNodeID>
    package var latestLifecycleEvents: [LifecycleCommitEntry]
    package var stateMutationKeys: Set<GraphStateSlotKey>
    package var stateMutationOwnerLifetimeIDsByKey: [GraphStateSlotKey: Set<NodeOwnerLifetimeID>]
    package var lifecycleEvaluationOwnersByNodeID: [ViewNodeID: ViewNodeID]
    package var lifecycleEvaluationTargetsByOwner: [ViewNodeID: Set<ViewNodeID>]
    package var lifecycleEvaluationTargetsRecordedByOwner: [ViewNodeID: Set<ViewNodeID>]
    package var taskDescriptorNodeSlots: [String: String]
    package var nextTaskDescriptorIdentityToken: UInt64
    /// Debug-facing projection of lifetime-keyed dependency readers onto the
    /// raw node IDs in this same snapshot. The production index remains
    /// lifetime-keyed; this shape keeps diagnostics readable and comparable.
    package var stateSlotDependents: [GraphStateSlotKey: Set<ViewNodeID>]
    package var environmentDependents: [ObjectDependencySnapshot]
    package var observableDependents: [ObjectDependencySnapshot]
    package var environmentKeyWriters: [ObjectDependencySnapshot]
    package var currentFrameID: UInt64
    package var animationInputMutationToken: UInt64
    package var visitedNodeIDs: Set<ViewNodeID>
    package var resolvedNodeReuseCache: [ResolvedNodeReuseCacheKey: ResolvedNodeReuseCacheEntry]
    package var changeObservationValues: [ChangeObservationValueKey: String]
    package var committedRuntimeRegistrationFingerprint: RuntimeRegistrationGraphFingerprint?
    package var committedRuntimeRegistrationTargetIdentity: RuntimeRegistrationTargetIdentity?
    package var pendingRuntimeRegistrationRefreshRoots: Set<Identity>
    /// Reader-scoped environment drift, projected to comparable text: each
    /// owing boundary's node ID against the sorted reflected names of the keys
    /// it owes. `EnvironmentSnapshotValue` carries a type-erased comparator
    /// rather than `Equatable` conformance, so the flat snapshot mirrors the
    /// *shape* of the map — which is what a checkpoint round-trip must
    /// preserve — rather than the boxed values.
    package var environmentDriftByBoundary: [ViewNodeID: [String]]

    package var invalidatedIdentities: Set<Identity> {
      identities(for: invalidatedNodeIDs)
    }

    package var graphLocalDirtyIdentities: Set<Identity> {
      identities(for: graphLocalDirtyNodeIDs)
    }

    private func identities(
      for nodeIDs: Set<ViewNodeID>
    ) -> Set<Identity> {
      Set(nodeIDs.compactMap { identityByNodeID[$0] })
    }
  }
}

func debugObjectDependencySnapshot(
  _ dependencies: [ObjectIdentifier: Set<ViewNodeID>]
) -> [ViewGraph.ObjectDependencySnapshot] {
  dependencies.map { objectIdentifier, dependents in
    ViewGraph.ObjectDependencySnapshot(
      objectIdentifier: String(describing: objectIdentifier),
      dependents: dependents
    )
  }.sorted { lhs, rhs in
    lhs.objectIdentifier < rhs.objectIdentifier
  }
}
