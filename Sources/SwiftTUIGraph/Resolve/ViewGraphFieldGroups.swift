// Cohesive value-typed field groups for ViewGraph's reconciliation state.
//
// Each group clusters a set of stored properties that share a purpose and a
// checkpoint lifetime. ViewGraph stores one instance of each group and exposes
// every original field as a private computed accessor that forwards into its
// group, so the reconciliation body reads and writes the fields by their
// original names while makeCheckpoint/restoreCheckpoint move whole groups.
//
// Adding a field to any group automatically extends the checkpoint and debug
// snapshot contracts; ViewGraphCheckpointTotalityTests fails until the new
// field appears in both.

extension ViewGraph {
  /// Node store plus the identity, structural-path, and entity-routing indices
  /// that map between identities, view-node IDs, and the live `ViewNode`s.
  package struct GraphIndex {
    package var nodesByNodeID: [ViewNodeID: ViewNode] = [:]
    /// O(1) authoritative route from a callback's immutable owner lifetime to
    /// the node currently serving that lifetime in this checkpoint image.
    package var nodesByOwnerLifetimeID: [NodeOwnerLifetimeID: ViewNode] = [:]
    package var nodeIDByIdentity: [Identity: ViewNodeID] = [:]
    /// Each node's name in the resolved tree. For a node that an entity route
    /// moves during a resolve, this is the identity that the node resolves at,
    /// until the apply records the identity of the committed value.
    package var identityByNodeID: [ViewNodeID: ResolvedIdentity] = [:]
    package var nodeIDsByStructuralPath: [StructuralPath: Set<ViewNodeID>] = [:]
    package var entityRoutingTable: EntityRoutingTable = .init()
    package var lifetimeAnchors: LifetimeAnchorIndex = .init()
    package var nextViewNodeIDRawValue: UInt64 = 0
    // Authored evaluation-owner nodes whose identity index entry a single-child
    // flattening absorber claimed: `normalizeResolvedElements(count == 1)`
    // lets a wrapper commit a snapshot whose root identity is its only
    // child's, so the wrapper owns `nodeIDByIdentity[childIdentity]` —
    // planning and invalidation must keep landing there (its evaluator
    // re-runs the collapsed chain and stitches the output). The authored
    // child node keeps the live `@State`/`@FocusState` slots, so identity →
    // node resolution for AUTHORING (`beginEvaluation`) prefers it through
    // this map — otherwise every post-commit
    // pass re-hosts the slots on the absorber, re-seeded from authored
    // defaults. Recorded by `reindexIdentity` when the shadowed occupant is
    // authored at the claimed identity and holds state slots or dependency
    // registrations; removed when
    // that node leaves the graph. See `pruneAbsorbedShadowedNodes` (the
    // owner's lifetime anchors to the absorber's hosted-detached edge).
    package var flattenedAuthoredOwnerNodeIDByIdentity: [Identity: ViewNodeID] = [:]
    // Node IDs that recorded (or adopted) an effect-family registration
    // (lifecycle/task/preference observation) at least once while resident in
    // `nodesByNodeID`. A SUPERSET of the current effect owners: capture
    // sessions that reset a node's handlers do not remove it, so membership
    // only decides which nodes the always-full effect republication LOOKS AT
    // (F148) — `NodeHandlers.hasEffectRegistrations` stays the authority on
    // what restores. Inserted by `noteEffectRegistrationOwner` from every
    // effect record path and registration adoption; removed exactly where the
    // node leaves `nodesByNodeID` (`removeSubtree`'s index cleanup), so a
    // stale ID cannot outlive its node. Checkpoint-covered with the node
    // store, so rollback restores both sides of the invariant together.
    package var effectRegistrationOwnerNodeIDs: Set<ViewNodeID> = []
  }

  /// The root evaluator closure and the identity it re-roots from.
  package struct RootEvaluation {
    package var rootEvaluator: (@MainActor () -> Void)?
    package var evaluationRootIdentity: Identity?
  }

  /// Viewport (lazy-container) lifecycle rows, kept from frame to frame.
  package struct ViewportLifecycleState {
    package var viewportLifecycleNodesByKey: [ViewportLifecycleKey: LifecycleStateNode] = [:]
    package var viewportLifecycleOrder: [ViewportLifecycleKey] = []
  }

  /// Per-frame ordering and lifecycle-event accumulation buffers. `beginFrame`
  /// clears these with `removeAll(keepingCapacity:)`; the latest committed
  /// lifecycle events persist until the next frame replaces them.
  package struct LifecycleEventBuffers {
    package var frameOrder: [ViewNodeID] = []
    // ViewNodeIDs whose view body was *freshly evaluated* this frame (a
    // `beginEvaluation` visit), as distinct from `frameOrder`, which also
    // includes reused subtree roots grafted by value (`recordReusedSubtree`).
    // The animation controller's transition-collection prune consults exactly
    // this set so a re-evaluated node that dropped its `.transition()` modifier
    // is unregistered, while a reused node's registration is preserved.
    package var evaluatedNodeIDsThisFrame: Set<ViewNodeID> = []
    package var stableTaskCancelEvents: [LifecycleCommitEntry] = []
    package var stableTaskStartEvents: [LifecycleCommitEntry] = []
    package var structuralAppearEvents: [LifecycleCommitEntry] = []
    package var structuralTaskCancelEvents: [LifecycleCommitEntry] = []
    package var structuralDisappearEvents: [LifecycleCommitEntry] = []
    // Nodes whose identity index entry was overwritten by another node's
    // re-rooted resolved identity this frame (a transparent chain collapse
    // absorbed their output). The finalize barrier reclaims the ones that end
    // the frame parentless and un-routed — nothing can reach them again. See
    // `pruneAbsorbedShadowedNodes`.
    package var teardownBarrierWork: TeardownBarrierWork = .init()
    package var latestLifecycleEvents: [LifecycleCommitEntry] = []
  }

  /// The dirty rails: what must be re-evaluated, and the state-mutation keys
  /// driving it. `finalizeFrame` clears these once the frame commits. The
  /// frontier is not here: it is the set of evaluator targets that the planner
  /// lifts from these rails (`DirtyEvaluationPlan`).
  package struct DirtyState {
    package var invalidationAncestry: InvalidationAncestry?
    package var invalidatedNodeIDs: Set<ViewNodeID> = []
    package var graphLocalDirtyNodeIDs: Set<ViewNodeID> = []
    package var stateMutationKeys: Set<GraphStateSlotKey> = []
    package var stateMutationOwnerLifetimeIDsByKey: [GraphStateSlotKey: Set<NodeOwnerLifetimeID>] =
      [:]
  }

  /// Lifecycle-evaluation ownership edges: which owner re-evaluates which
  /// targets, and which targets each owner recorded this frame.
  package struct LifecycleEvaluationOwnership {
    package var lifecycleEvaluationOwnersByNodeID: [ViewNodeID: ViewNodeID] = [:]
    package var lifecycleEvaluationTargetsByOwner: [ViewNodeID: Set<ViewNodeID>] = [:]
    package var lifecycleEvaluationTargetsRecordedByOwner: [ViewNodeID: Set<ViewNodeID>] = [:]
  }

  /// Stable `.task(id:)` identity slots and the monotonically increasing token
  /// that mints fresh labels.
  package struct TaskDescriptorState {
    package var slotsByNode: [ViewNodeID: [Int: TaskDescriptorIdentitySlot]] = [:]
    package var nextTaskDescriptorIdentityToken: UInt64 = 0
  }

  /// Reverse-dependency edges from state slots, environment keys, and
  /// observable objects to the view nodes that read them — plus the writer
  /// edges for reader-attributed-only environment keys (authored
  /// `.environment` sites), consumed by the reader-scoped reuse toleration.
  package struct DependencyIndex {
    package var stateSlotDependents: [GraphStateSlotKey: Set<NodeOwnerLifetimeID>] = [:]
    package var environmentDependents: [ObjectIdentifier: Set<ViewNodeID>] = [:]
    package var observableDependents: [ObjectIdentifier: Set<ViewNodeID>] = [:]
    package var environmentKeyWriters: [ObjectIdentifier: Set<ViewNodeID>] = [:]
  }

  /// Frame counter, the live-node working set, the signature cache,
  /// `onChange`'s cross-frame previous-value memory, and the committed
  /// runtime-registration fingerprint.
  ///
  /// The checkpoint mutation epoch deliberately lives *outside* this group (as
  /// a plain stored property on ``ViewGraph``): it is tracker metadata about
  /// mutations, not state — restores bump it rather than write it back, keeping
  /// it monotonic. See the matching per-node generation on ``ViewNode``.
  package struct FrameCommitState {
    package var hotReloadReplay: HotReloadReplay?
    package var tracksHotReloadDeclarations = false
    package var hotReloadTypeAliases: [String: String] = [:]
    /// The ID of the frame this graph state belongs to. Checkpoint restore
    /// carries it with the graph state; a separate monotonic allocator on
    /// `ViewGraph` mints the next ID, so a discarded frame's ID is not reused.
    package var currentFrameID: UInt64 = 0
    /// O(1) content token for canonical inputs consumed by the animation
    /// controller. Checkpoint restore carries the token with the graph state;
    /// a separate monotonic sequencer on `ViewGraph` mints ABA-safe successors.
    package var animationInputMutationToken: UInt64 = 0
    /// The stored nodes that a finalized frame visited. Each finalized frame
    /// adds its frame order, and only `removeSubtree` takes a node out. This
    /// is a record of visitation, not of liveness: a deferred host is stored
    /// and referenced and can stay out of every finalized frame's order.
    package var visitedNodeIDs: Set<ViewNodeID> = []
    package var signatureCache: [SignatureCacheKey: SignatureCacheEntry] = [:]
    // `onChange` previous-value memory, keyed by resolved identity for ordinary
    // paths and by the enclosing-lifetime-scoped entity for package-internal
    // exact IDs. Persists across frames (not cleared by `beginFrame`);
    // `finalizeFrame` prunes entries whose owner is no longer live. See
    // `ChangeLifecycleModifier`.
    //
    // Each entry keeps a per-pass baseline alongside the latest write: reads
    // during the pass that wrote `current` see `baseline`, so every resolve of
    // one `(identity, ordinal)` within a single pass computes the same
    // should-trigger decision against the same previous value. Without this, a
    // same-pass re-resolve (the presentation-portal reconcile re-resolves the
    // overlay subtree) reads the first session's own write, concludes "no
    // change", and skips the handler registration its begin-capture reset just
    // erased — the committed change entry then dispatches into hollow stores
    // (gallery fuzzer, 2026-07-17 §9.5: palette-sheet `onChange` skip).
    package var changeObservationValues: [ChangeObservationValueKey: ChangeObservationSlot] = [:]
    package var committedRuntimeRegistrationFingerprint: RuntimeRegistrationGraphFingerprint?
    // The concrete member-registry instances the committed fingerprint was
    // published into. A fresh ResolveContext can carry an empty set with the
    // same graph fingerprint; target mismatch forces a full publication.
    package var committedRuntimeRegistrationTargetIdentity: RuntimeRegistrationTargetIdentity?
    // Identities whose registrations were refreshed in place since the last
    // commit (`ViewGraph.refreshActionRegistration`), owed to the next
    // commit's publication. Checkpointed with the group: a discarded frame's
    // restore rolls the queued roots back alongside the node records they
    // describe.
    package var pendingRuntimeRegistrationRefreshRoots: Set<Identity> = []
    // Environment values owed to the subtrees that the reader-scoped
    // toleration served over a changed-but-unobservable key, keyed by the
    // boundary node that served them. Persists across frames (like
    // `changeObservationValues`) until a genuine re-resolve repays it, and is
    // checkpointed with the group so a discarded frame's tolerated serve does
    // not leave a repair pointing at a value that frame never committed.
    // See ViewGraphEnvironmentToleration.swift.
    package var environmentDriftByBoundary:
      [ViewNodeID: [ObjectIdentifier: EnvironmentSnapshotValue]] = [:]
  }

  /// One `onChange` previous-value entry: the latest written value, the pass
  /// that wrote it, and the value that pass started from.
  package struct ChangeObservationSlot {
    /// The value observed before `passID`'s first write; `nil` when that write
    /// was the first observation ever recorded for the key.
    package var baseline: AnyStateSlot?
    /// The latest written value.
    package var current: AnyStateSlot
    /// The `currentFrameID` of the pass that last wrote `current`.
    package var passID: UInt64

    package init(baseline: AnyStateSlot?, current: AnyStateSlot, passID: UInt64) {
      self.baseline = baseline
      self.current = current
      self.passID = passID
    }
  }
}
