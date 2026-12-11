extension ViewGraph {
  package func makeCheckpoint() -> Checkpoint {
    var checkpoint = GraphCheckpointStore.makeCheckpoint(
      root: root,
      index: index,
      rootEvaluation: rootEvaluation,
      viewportLifecycle: viewportLifecycle,
      eventBuffers: eventBuffers,
      dirtyState: dirtyState,
      lifecycleEvaluation: lifecycleEvaluation,
      taskDescriptors: taskDescriptors,
      dependencyIndex: dependencyIndex,
      frameCommit: frameCommit,
      nodeCheckpoints: nodeCheckpointImageStore.currentImages(of: nodesByNodeID)
    )
    #if DEBUG
      checkpoint.debugBodyChanges = debugBodyChanges.storage
    #endif
    // Verify the store-built checkpoint on sampled frames when the soundness
    // probe is opted in. Off-sample captures keep the fast path: no restore,
    // no snapshots.
    //
    // One arm rather than a DEBUG special case. `sampleEveryNFrames` defaults
    // to 1 under DEBUG, so the debug default is unchanged — but the DEBUG arm
    // used to read `isEnabled`, which meant `SWIFTTUI_SOUNDNESS_PROBE_SAMPLE`
    // silently did not reach this oracle or its restore-side twin, the two
    // most expensive in the system. SOUNDNESS-ORACLES.md already describes
    // both rows as running on a "sampled checkpoint path"; this makes that
    // true. It matters to consumers: a debug test suite pays two whole-graph
    // snapshots plus an ungated restore plus a deep tree compare on every
    // frame of every animation, measured at ~25% of the gallery example
    // suite's CPU.
    if frameSampling.soundnessOracles {
      verifyCheckpointIsRestoreNoOp(checkpoint)
    }
    return checkpoint
  }

  /// F29 create-side oracle: restoring a just-created checkpoint must be a
  /// state no-op. A stale store image (a mutation the generation tracking
  /// missed), membership drift, or graph-field skew all surface here as a
  /// before/after debug-snapshot mismatch. It also covers the one recording
  /// seam property observation cannot see — `DependencyTracker` state is part
  /// of the node debug snapshot.
  ///
  /// Must use the UNGATED restore: a stale image is precisely a node whose
  /// generation matches while its state does not, and the generation-gated
  /// production restore would skip exactly those nodes, making the check
  /// vacuous.
  ///
  /// It is sound to leave the restore applied: on a match the restore changed
  /// nothing, and on a mismatch the graph now equals the checkpoint callers
  /// were about to trust anyway — consistent-but-flagged, mirroring the
  /// restore oracle's mutate-then-report contract.
  private func verifyCheckpointIsRestoreNoOp(_ checkpoint: Checkpoint) {
    let before = debugTotalStateSnapshot()
    restoreCheckpointUngated(checkpoint)
    if before != debugTotalStateSnapshot() {
      SoundnessProbeConfiguration.recordCheckpointStoreViolation(
        "checkpoint store: restoring a just-created checkpoint changed graph state"
      )
    }
  }

  /// Restores the checkpoint, rewriting only nodes whose live generation
  /// differs from the image's captured generation — sound unconditionally
  /// under monotonic generations (every mutation and every restore bumps a
  /// node's generation, nothing rewinds, so an equal generation proves equal
  /// state). Node *membership* always rides the whole-group `index` restore,
  /// which is what makes created/removed nodes correct without per-node
  /// images. Returns the number of nodes rewritten.
  ///
  /// Carries its own gated-vs-ungated soundness oracle (every restore in
  /// DEBUG, sampled frames in release): after the gated restore, an ungated
  /// rewrite of the same images must not change graph state.
  @discardableResult
  package func restoreCheckpoint(_ checkpoint: Checkpoint) -> Int {
    restoreCheckpointGraphFields(checkpoint)

    let restoredNodeCount = ViewGraphNodeCheckpointing.restoreNodeCheckpoints(
      checkpoint.nodeCheckpoints,
      nodesByNodeID: checkpoint.index.nodesByNodeID
    )
    // Restoring node images replays their parent-link observers. The saved
    // index agrees with the links once all images are in place.
    dirtyState.invalidationAncestry = checkpoint.dirtyState.invalidationAncestry
    nodeCheckpointImageStore.adopt(
      images: checkpoint.nodeCheckpoints,
      nodesByNodeID: checkpoint.index.nodesByNodeID
    )
    // Sampled in every configuration; see `makeCheckpoint()`.
    if frameSampling.soundnessOracles {
      verifyGatedRestoreMatchesUngated(checkpoint)
    }
    return restoredNodeCount
  }

  /// Successor of the Stage-2B delta-restore oracle: the generation-gated
  /// restore must leave the graph byte-equal to an unconditional rewrite of
  /// every image. A divergence means a node was skipped whose generation
  /// matched while its state did not — the same unsoundness class the create
  /// oracle hunts, caught at the restore seam. Reuses the delta-checkpoint
  /// violation counter (same contract: a scoped restore diverged from the
  /// full one). Sound to leave the ungated result applied: on a match the two
  /// are equal, on a mismatch the ungated rewrite is the correct state.
  private func verifyGatedRestoreMatchesUngated(_ checkpoint: Checkpoint) {
    let gated = debugTotalStateSnapshot()
    restoreCheckpointUngated(checkpoint)
    if gated != debugTotalStateSnapshot() {
      SoundnessProbeConfiguration.recordDeltaCheckpointViolation(
        "gen-gated restore diverged from ungated restore"
      )
    }
  }

  /// The ungated ground truth used by the two oracles above: rewrites every
  /// node from its image regardless of generations, then re-adopts the store.
  private func restoreCheckpointUngated(_ checkpoint: Checkpoint) {
    restoreCheckpointGraphFields(checkpoint)
    ViewGraphNodeCheckpointing.restoreNodeCheckpointsUngated(
      checkpoint.nodeCheckpoints,
      nodesByNodeID: checkpoint.index.nodesByNodeID
    )
    // Restoring node images replays their parent-link observers. The saved
    // index agrees with the links once all images are in place.
    dirtyState.invalidationAncestry = checkpoint.dirtyState.invalidationAncestry
    nodeCheckpointImageStore.adopt(
      images: checkpoint.nodeCheckpoints,
      nodesByNodeID: checkpoint.index.nodesByNodeID
    )
  }

  private func restoreCheckpointGraphFields(_ checkpoint: Checkpoint) {
    #if DEBUG
      debugBodyChanges.storage = checkpoint.debugBodyChanges
    #endif
    root = checkpoint.root
    index = checkpoint.index
    rootEvaluation = checkpoint.rootEvaluation
    viewportLifecycle = checkpoint.viewportLifecycle
    eventBuffers = checkpoint.eventBuffers
    dirtyState = checkpoint.dirtyState
    lifecycleEvaluation = checkpoint.lifecycleEvaluation
    taskDescriptors = checkpoint.taskDescriptors
    dependencyIndex = checkpoint.dependencyIndex
    frameCommit = checkpoint.frameCommit
  }
}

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

@MainActor
package final class ViewGraph {
  // CHECKPOINT TOTALITY CONTRACT (audit finding F4):
  // The mutable graph state is grouped into the value-typed field groups in
  // ViewGraphFieldGroups.swift. Every field of every group MUST appear in
  // ViewGraph.Checkpoint and DebugTotalStateSnapshot. The source-level
  // ViewGraphCheckpointTotalityTests guard fails when a new field escapes
  // checkpoint coverage. makeCheckpoint/restoreCheckpoint move whole groups,
  // so the groups carry the totality contract by construction.
  package private(set) var root: ViewNode?
  /// Immutable graph-lifetime identity used by callback-facing state handles.
  /// Issued globally and deliberately excluded from checkpoint restore.
  package let stateGraphScopeID: StateGraphScopeID

  /// Per-frame diagnostics tallies (anchor-projection walk counters).
  /// Deliberately outside the checkpointed field groups: diagnostics, not
  /// graph state — a checkpoint restore must not rewind them.
  package let resolveDiagnostics = ViewGraphResolveDiagnostics()

  #if DEBUG
    /// Separate diagnostic history; checkpointed without changing production dependencies.
    package let debugBodyChanges = BodyChangeTracker()

    /// Test-only observability for reachability-context construction cost.
    ///
    /// This is diagnostic instrumentation rather than graph state: checkpoint
    /// restore deliberately does not rewind it.
    package private(set) var debugReachabilityContextBuildCount = 0

    /// Test-only observability for signature-cache filtering.
    ///
    /// A removal cascade must filter the cache at most once, after all related
    /// nodes have contributed their eviction roots. Like the reachability
    /// counter, this is diagnostic instrumentation rather than graph state.
    package private(set) var debugSignatureCacheEvictionFlushCount = 0

    package func noteReachabilityContextBuild() {
      debugReachabilityContextBuildCount += 1
    }

    package func noteSignatureCacheEvictionFlush() {
      debugSignatureCacheEvictionFlushCount += 1
    }
  #endif

  // Cohesive field groups (see ViewGraphFieldGroups.swift). Every original field
  // is forwarded by a private computed accessor below, so reconciliation logic
  // is unchanged while makeCheckpoint/restoreCheckpoint move whole groups.
  // Unlike ViewNode's groups these carry no mutation observers: graph fields
  // are restored unconditionally (whole-group COW assignments, measured ~free),
  // so nothing consumes a graph-side mutation signal — per-node staleness is
  // what the generation counters track.
  private var index: GraphIndex
  private var rootEvaluation: RootEvaluation
  private var viewportLifecycle: ViewportLifecycleState
  private var eventBuffers: LifecycleEventBuffers
  private var dirtyState: DirtyState
  private var lifecycleEvaluation: LifecycleEvaluationOwnership
  private var taskDescriptors: TaskDescriptorState
  private var dependencyIndex: DependencyIndex
  private var frameCommit: FrameCommitState

  package var tracksHotReloadDeclarations: Bool {
    get { frameCommit.tracksHotReloadDeclarations }
    set { frameCommit.tracksHotReloadDeclarations = newValue }
  }

  package var hotReloadReplay: HotReloadReplay? {
    get { frameCommit.hotReloadReplay }
    set { frameCommit.hotReloadReplay = newValue }
    _modify { yield &frameCommit.hotReloadReplay }
  }

  /// Persistent configuration for the mounted reload session, including frames
  /// after its one-shot replay has finished. Ordinary graphs keep this empty.
  package var hotReloadTypeAliases: [String: String] {
    get { frameCommit.hotReloadTypeAliases }
    set { frameCommit.hotReloadTypeAliases = newValue }
  }

  /// Graph-local monotonic owner-lifetime allocator. Deliberately outside
  /// `GraphIndex`: checkpoint restore may rewind raw `ViewNodeID` allocation,
  /// but can never make a distinct owner reuse a lifetime token.
  private var nextNodeOwnerLifetimeRawValue: UInt64 = 0

  /// Monotonic allocator for graph animation-input tokens. Deliberately not
  /// checkpointed: restoring an older graph state restores its content token,
  /// while the allocator continues forward so divergent drafts cannot reuse a
  /// token for different canonical content.
  private var nextAnimationInputMutationToken: UInt64 = 0

  /// Monotonic allocator for frame IDs. Deliberately not checkpointed:
  /// restoring an older graph state restores `currentFrameID`, the ID of the
  /// frame that state belongs to, while the allocator continues forward. The
  /// ID of a discarded frame is therefore never issued again, and a stamp
  /// that a discarded frame left behind cannot match a later frame.
  private var nextFrameID: UInt64 = 0

  func issueNodeOwnerLifetimeID() -> NodeOwnerLifetimeID {
    precondition(nextNodeOwnerLifetimeRawValue < .max, "NodeOwnerLifetimeID exhausted")
    nextNodeOwnerLifetimeRawValue += 1
    return NodeOwnerLifetimeID(rawValue: nextNodeOwnerLifetimeRawValue)
  }

  var nodesByNodeID: [ViewNodeID: ViewNode] {
    get { index.nodesByNodeID }
    set { index.nodesByNodeID = newValue }
    _modify { yield &index.nodesByNodeID }
  }
  var nodesByOwnerLifetimeID: [NodeOwnerLifetimeID: ViewNode] {
    get { index.nodesByOwnerLifetimeID }
    set { index.nodesByOwnerLifetimeID = newValue }
    _modify { yield &index.nodesByOwnerLifetimeID }
  }
  var nodeIDByIdentity: [Identity: ViewNodeID] {
    index.nodeIDByIdentity
  }
  var identityByNodeID: [ViewNodeID: ResolvedIdentity] {
    get { index.identityByNodeID }
    set { index.identityByNodeID = newValue }
    _modify { yield &index.identityByNodeID }
  }
  var nodeIDsByStructuralPath: [StructuralPath: Set<ViewNodeID>] {
    get { index.nodeIDsByStructuralPath }
    set { index.nodeIDsByStructuralPath = newValue }
    _modify { yield &index.nodeIDsByStructuralPath }
  }
  var entityRoutingTable: EntityRoutingTable {
    get { index.entityRoutingTable }
    set { index.entityRoutingTable = newValue }
    _modify { yield &index.entityRoutingTable }
  }
  package var lifetimeAnchors: LifetimeAnchorIndex {
    get { index.lifetimeAnchors }
    set { index.lifetimeAnchors = newValue }
    _modify { yield &index.lifetimeAnchors }
  }
  var nextViewNodeIDRawValue: UInt64 {
    get { index.nextViewNodeIDRawValue }
    set { index.nextViewNodeIDRawValue = newValue }
    _modify { yield &index.nextViewNodeIDRawValue }
  }
  var flattenedAuthoredOwnerNodeIDByIdentity: [Identity: ViewNodeID] {
    get { index.flattenedAuthoredOwnerNodeIDByIdentity }
    set { index.flattenedAuthoredOwnerNodeIDByIdentity = newValue }
    _modify { yield &index.flattenedAuthoredOwnerNodeIDByIdentity }
  }
  var effectRegistrationOwnerNodeIDs: Set<ViewNodeID> {
    get { index.effectRegistrationOwnerNodeIDs }
    set { index.effectRegistrationOwnerNodeIDs = newValue }
    _modify { yield &index.effectRegistrationOwnerNodeIDs }
  }
  private var rootEvaluator: (@MainActor () -> Void)? {
    get { rootEvaluation.rootEvaluator }
    set { rootEvaluation.rootEvaluator = newValue }
    _modify { yield &rootEvaluation.rootEvaluator }
  }
  private var evaluationRootIdentity: Identity? {
    get { rootEvaluation.evaluationRootIdentity }
    set { rootEvaluation.evaluationRootIdentity = newValue }
    _modify { yield &rootEvaluation.evaluationRootIdentity }
  }
  private var viewportLifecycleNodesByKey: [ViewportLifecycleKey: LifecycleStateNode] {
    get { viewportLifecycle.viewportLifecycleNodesByKey }
    set { viewportLifecycle.viewportLifecycleNodesByKey = newValue }
    _modify { yield &viewportLifecycle.viewportLifecycleNodesByKey }
  }
  private var viewportLifecycleOrder: [ViewportLifecycleKey] {
    get { viewportLifecycle.viewportLifecycleOrder }
    set { viewportLifecycle.viewportLifecycleOrder = newValue }
    _modify { yield &viewportLifecycle.viewportLifecycleOrder }
  }
  private var frameOrder: [ViewNodeID] {
    get { eventBuffers.frameOrder }
    set { eventBuffers.frameOrder = newValue }
    _modify { yield &eventBuffers.frameOrder }
  }
  /// ViewNodeIDs freshly evaluated (not reused) this frame. Read by the
  /// renderer's transition-collection window to prune registrations for nodes
  /// that were re-evaluated but dropped their `.transition()` declaration,
  /// without disturbing registrations on reused subtrees.
  package var evaluatedNodeIDsThisFrame: Set<ViewNodeID> {
    get { eventBuffers.evaluatedNodeIDsThisFrame }
    set { eventBuffers.evaluatedNodeIDsThisFrame = newValue }
    _modify { yield &eventBuffers.evaluatedNodeIDsThisFrame }
  }
  private var stableTaskCancelEvents: [LifecycleCommitEntry] {
    get { eventBuffers.stableTaskCancelEvents }
    set { eventBuffers.stableTaskCancelEvents = newValue }
    _modify { yield &eventBuffers.stableTaskCancelEvents }
  }
  private var stableTaskStartEvents: [LifecycleCommitEntry] {
    get { eventBuffers.stableTaskStartEvents }
    set { eventBuffers.stableTaskStartEvents = newValue }
    _modify { yield &eventBuffers.stableTaskStartEvents }
  }
  private var structuralAppearEvents: [LifecycleCommitEntry] {
    get { eventBuffers.structuralAppearEvents }
    set { eventBuffers.structuralAppearEvents = newValue }
    _modify { yield &eventBuffers.structuralAppearEvents }
  }
  private var structuralTaskCancelEvents: [LifecycleCommitEntry] {
    get { eventBuffers.structuralTaskCancelEvents }
    set { eventBuffers.structuralTaskCancelEvents = newValue }
    _modify { yield &eventBuffers.structuralTaskCancelEvents }
  }
  var structuralDisappearEvents: [LifecycleCommitEntry] {
    get { eventBuffers.structuralDisappearEvents }
    set { eventBuffers.structuralDisappearEvents = newValue }
    _modify { yield &eventBuffers.structuralDisappearEvents }
  }
  package var teardownBarrierWork: TeardownBarrierWork {
    get { eventBuffers.teardownBarrierWork }
    set { eventBuffers.teardownBarrierWork = newValue }
    _modify { yield &eventBuffers.teardownBarrierWork }
  }
  private var latestLifecycleEvents: [LifecycleCommitEntry] {
    get { eventBuffers.latestLifecycleEvents }
    set { eventBuffers.latestLifecycleEvents = newValue }
    _modify { yield &eventBuffers.latestLifecycleEvents }
  }
  var invalidatedNodeIDs: Set<ViewNodeID> {
    get { dirtyState.invalidatedNodeIDs }
    set { dirtyState.invalidatedNodeIDs = newValue }
    _modify { yield &dirtyState.invalidatedNodeIDs }
  }
  var graphLocalDirtyNodeIDs: Set<ViewNodeID> {
    get { dirtyState.graphLocalDirtyNodeIDs }
    set { dirtyState.graphLocalDirtyNodeIDs = newValue }
    _modify { yield &dirtyState.graphLocalDirtyNodeIDs }
  }
  var stateMutationKeys: Set<GraphStateSlotKey> {
    get { dirtyState.stateMutationKeys }
    set { dirtyState.stateMutationKeys = newValue }
    _modify { yield &dirtyState.stateMutationKeys }
  }
  var stateMutationOwnerLifetimeIDsByKey: [GraphStateSlotKey: Set<NodeOwnerLifetimeID>] {
    get { dirtyState.stateMutationOwnerLifetimeIDsByKey }
    set { dirtyState.stateMutationOwnerLifetimeIDsByKey = newValue }
    _modify { yield &dirtyState.stateMutationOwnerLifetimeIDsByKey }
  }
  var lifecycleEvaluationOwnersByNodeID: [ViewNodeID: ViewNodeID] {
    get { lifecycleEvaluation.lifecycleEvaluationOwnersByNodeID }
    set { lifecycleEvaluation.lifecycleEvaluationOwnersByNodeID = newValue }
    _modify { yield &lifecycleEvaluation.lifecycleEvaluationOwnersByNodeID }
  }
  var lifecycleEvaluationTargetsByOwner: [ViewNodeID: Set<ViewNodeID>] {
    get { lifecycleEvaluation.lifecycleEvaluationTargetsByOwner }
    set { lifecycleEvaluation.lifecycleEvaluationTargetsByOwner = newValue }
    _modify { yield &lifecycleEvaluation.lifecycleEvaluationTargetsByOwner }
  }
  var lifecycleEvaluationTargetsRecordedByOwner: [ViewNodeID: Set<ViewNodeID>] {
    get { lifecycleEvaluation.lifecycleEvaluationTargetsRecordedByOwner }
    set { lifecycleEvaluation.lifecycleEvaluationTargetsRecordedByOwner = newValue }
    _modify { yield &lifecycleEvaluation.lifecycleEvaluationTargetsRecordedByOwner }
  }
  func taskDescriptorSlot(
    for key: TaskDescriptorSlotKey
  ) -> TaskDescriptorIdentitySlot? {
    taskDescriptors.slotsByNode[key.node]?[key.ordinal]
  }
  func setTaskDescriptorSlot(
    _ slot: TaskDescriptorIdentitySlot,
    for key: TaskDescriptorSlotKey
  ) {
    taskDescriptors.slotsByNode[key.node, default: [:]][key.ordinal] = slot
  }
  func removeTaskDescriptorSlots(ownedBy nodeID: ViewNodeID) {
    taskDescriptors.slotsByNode.removeValue(forKey: nodeID)
  }
  func taskDescriptorSlots(
    ownedBy nodeID: ViewNodeID
  ) -> [Int: TaskDescriptorIdentitySlot] {
    taskDescriptors.slotsByNode[nodeID] ?? [:]
  }
  private var nextTaskDescriptorIdentityToken: UInt64 {
    get { taskDescriptors.nextTaskDescriptorIdentityToken }
    set { taskDescriptors.nextTaskDescriptorIdentityToken = newValue }
    _modify { yield &taskDescriptors.nextTaskDescriptorIdentityToken }
  }
  private var stateSlotDependents: [GraphStateSlotKey: Set<NodeOwnerLifetimeID>] {
    get { dependencyIndex.stateSlotDependents }
    set { dependencyIndex.stateSlotDependents = newValue }
    _modify { yield &dependencyIndex.stateSlotDependents }
  }
  // Reader/writer edges are internal rather than file-private: the
  // reader-scoped environment toleration reads both from
  // `ViewGraphEnvironmentToleration.swift`.
  var environmentDependents: [ObjectIdentifier: Set<ViewNodeID>] {
    get { dependencyIndex.environmentDependents }
    set { dependencyIndex.environmentDependents = newValue }
    _modify { yield &dependencyIndex.environmentDependents }
  }
  private var observableDependents: [ObjectIdentifier: Set<ViewNodeID>] {
    get { dependencyIndex.observableDependents }
    set { dependencyIndex.observableDependents = newValue }
    _modify { yield &dependencyIndex.observableDependents }
  }
  var environmentKeyWriters: [ObjectIdentifier: Set<ViewNodeID>] {
    get { dependencyIndex.environmentKeyWriters }
    set { dependencyIndex.environmentKeyWriters = newValue }
    _modify { yield &dependencyIndex.environmentKeyWriters }
  }

  var currentFrameID: UInt64 {
    get { frameCommit.currentFrameID }
    set { frameCommit.currentFrameID = newValue }
    _modify { yield &frameCommit.currentFrameID }
  }
  /// Identifies the current frame's resolve pass: every resolve in one frame,
  /// including a same-pass re-resolve, reads the same value. Value-gated
  /// modifiers key a pass-stable baseline on it, as `onChange` does with
  /// ``changeObservationValue(entityIdentity:identity:ordinal:as:)``.
  package var resolvePassID: UInt64 { currentFrameID }
  package var animationInputMutationToken: UInt64 {
    frameCommit.animationInputMutationToken
  }
  var visitedNodeIDs: Set<ViewNodeID> {
    get { frameCommit.visitedNodeIDs }
    set { frameCommit.visitedNodeIDs = newValue }
    _modify { yield &frameCommit.visitedNodeIDs }
  }
  var signatureCache: [SignatureCacheKey: SignatureCacheEntry] {
    get { frameCommit.signatureCache }
    set { frameCommit.signatureCache = newValue }
    _modify { yield &frameCommit.signatureCache }
  }
  private var changeObservationValues: [ChangeObservationValueKey: ChangeObservationSlot] {
    get { frameCommit.changeObservationValues }
    set { frameCommit.changeObservationValues = newValue }
    _modify { yield &frameCommit.changeObservationValues }
  }
  private var committedRuntimeRegistrationFingerprint: RuntimeRegistrationGraphFingerprint? {
    get { frameCommit.committedRuntimeRegistrationFingerprint }
    set { frameCommit.committedRuntimeRegistrationFingerprint = newValue }
    _modify { yield &frameCommit.committedRuntimeRegistrationFingerprint }
  }
  private var committedRuntimeRegistrationTargetIdentity: RuntimeRegistrationTargetIdentity? {
    get { frameCommit.committedRuntimeRegistrationTargetIdentity }
    set { frameCommit.committedRuntimeRegistrationTargetIdentity = newValue }
    _modify { yield &frameCommit.committedRuntimeRegistrationTargetIdentity }
  }
  private var pendingRuntimeRegistrationRefreshRoots: Set<Identity> {
    get { frameCommit.pendingRuntimeRegistrationRefreshRoots }
    set { frameCommit.pendingRuntimeRegistrationRefreshRoots = newValue }
    _modify { yield &frameCommit.pendingRuntimeRegistrationRefreshRoots }
  }
  // Internal rather than file-private: the reader-scoped environment
  // toleration owns this map from ViewGraphEnvironmentToleration.swift.
  var environmentDriftByBoundary: [ViewNodeID: [ObjectIdentifier: EnvironmentSnapshotValue]] {
    get { frameCommit.environmentDriftByBoundary }
    set { frameCommit.environmentDriftByBoundary = newValue }
    _modify { yield &frameCommit.environmentDriftByBoundary }
  }
  /// F29: derived cache behind ``makeCheckpoint()`` — one live image per node,
  /// refreshed by generation compare, handed out as an O(1) COW copy. Meta-state
  /// outside the checkpointed field groups: it is never part of a checkpoint,
  /// and every `restoreCheckpoint` resets it wholesale from the restore target.
  /// Coherence is enforced by the restore-no-op oracle in `makeCheckpoint()`.
  private var nodeCheckpointImageStore = NodeCheckpointImageStore()

  /// Detached-hosted roots freshly (re-)recorded THIS frame (RC-3). Transient
  /// per-frame state, cleared in ``beginFrame()`` and consumed by
  /// ``sweepStaleDetachedHostedRoots()`` at the finalize barrier. Deliberately
  /// NOT a checkpointed field group and NOT mirrored in the debug snapshot: it
  /// carries no state across frames (a stale value can only fail to spare a
  /// re-record, and the next `beginFrame` clears it before any new record), so
  /// keeping it out of the checkpoint totality contract is sound. The
  /// `ViewGraphCheckpointTotalityTests` ViewGraph-stored-var guard lists this
  /// name alongside `nodeCheckpointImageStore` as the sanctioned non-group
  /// meta-state.
  private var detachedHostedRootsRecordedThisFrame: Set<ViewNodeID> = []

  /// Whether the soundness oracles run on this graph's current frame: the
  /// answers of the two ``OracleFrameSampler`` configurations, latched by
  /// ``beginFrame()``. Before the first `beginFrame` it holds
  /// ``OracleFrameSampling/beforeFirstFrame()``.
  ///
  /// NOT a checkpointed field group and NOT mirrored in the debug snapshot: it
  /// is a decision about which checks run, not graph state. A restore leaves
  /// it standing, so the frame that restores keeps the decision it began with.
  package var frameSampling: OracleFrameSampling

  /// Whether a previous `onChange` value has been recorded for this lifecycle
  /// owner and modifier ordinal — i.e. "this is not the first observation."
  ///
  /// Reads are pass-stable: within the pass that wrote the entry, the answer
  /// reflects the pass's *baseline* (the state its first resolve saw), so a
  /// same-pass re-resolve reproduces the first resolve's trigger decision and
  /// therefore its handler registration (see `FrameCommitState
  /// .changeObservationValues`).
  package func hasChangeObservationValue(
    entityIdentity: EntityIdentity? = nil,
    identity: Identity,
    ordinal: Int
  ) -> Bool {
    let key = ChangeObservationValueKey(
      entityIdentity: entityIdentity,
      identity: identity,
      ordinal: ordinal
    )
    guard let slot = changeObservationValues[key] else {
      return false
    }
    return slot.passID == currentFrameID ? slot.baseline != nil : true
  }

  /// The previously-observed `onChange` value for this `(identity, ordinal)`, or
  /// `nil` if none is recorded (or a stored value of a different type). Reads
  /// are pass-stable — see
  /// ``hasChangeObservationValue(entityIdentity:identity:ordinal:)``.
  package func changeObservationValue<Value>(
    entityIdentity: EntityIdentity? = nil,
    identity: Identity,
    ordinal: Int,
    as type: Value.Type
  ) -> Value? {
    let key = ChangeObservationValueKey(
      entityIdentity: entityIdentity,
      identity: identity,
      ordinal: ordinal
    )
    guard let slot = changeObservationValues[key] else {
      return nil
    }
    let stored = slot.passID == currentFrameID ? slot.baseline : slot.current
    guard let stored, stored.stores(Value.self) else {
      return nil
    }
    return stored.value(as: Value.self)
  }

  /// Records the latest observed `onChange` value for this owner and ordinal so
  /// the next resolve can detect a transition. Persists across frames; pruned
  /// by `finalizeFrame` once the identity or scoped exact entity no longer has
  /// a live node. The first write of a pass shifts the previous `current` into
  /// the pass baseline; later same-pass writes update `current` only, so
  /// same-pass readers keep seeing the baseline.
  package func recordChangeObservationValue<Value>(
    _ value: Value,
    entityIdentity: EntityIdentity? = nil,
    identity: Identity,
    ordinal: Int
  ) {
    let key = ChangeObservationValueKey(
      entityIdentity: entityIdentity,
      identity: identity,
      ordinal: ordinal
    )
    if var slot = changeObservationValues[key] {
      if slot.passID != currentFrameID {
        slot.baseline = slot.current
        slot.passID = currentFrameID
      }
      slot.current = AnyStateSlot(value)
      changeObservationValues[key] = slot
    } else {
      changeObservationValues[key] = ChangeObservationSlot(
        baseline: nil,
        current: AnyStateSlot(value),
        passID: currentFrameID
      )
    }
  }

  /// Drops `onChange` previous-value entries whose lifecycle owner no longer
  /// has a live node. Scoped exact-entity keys make ancestor replacement a
  /// fresh lifetime even when the descendant resolves to the same exact
  /// `Identity`; ordinary identities retain the established behavior.
  private func pruneDepartedChangeObservationValues() {
    guard !changeObservationValues.isEmpty else {
      return
    }
    changeObservationValues = changeObservationValues.filter { key, _ in
      switch key.owner {
      case .scopedExactEntity(let entityIdentity):
        return entityRoutingTable.route(entityIdentity) != nil
      case .identity(let identity):
        return nodeIDByIdentity[identity] != nil
      }
    }
  }

  func nodeIfExists(
    for identity: Identity
  ) -> ViewNode? {
    GraphNodeIndexQuery.node(for: identity, in: index)
  }

  func nodeIfExists(
    for viewNodeID: ViewNodeID
  ) -> ViewNode? {
    GraphNodeIndexQuery.node(for: viewNodeID, in: index)
  }

  private func nodeForResolvedNode(
    _ resolved: ResolvedNode
  ) -> ViewNode {
    if let viewNodeID = resolved.viewNodeID,
      let node = nodeIfExists(for: viewNodeID)
    {
      return node
    }
    return findOrCreateNode(for: resolved.identity)
  }

  func nodeIDsForResolvedNode(
    _ resolved: ResolvedNode
  ) -> Set<ViewNodeID> {
    GraphNodeIndexQuery.nodeIDs(forResolvedNode: resolved, in: index)
  }

  private func viewNodeID(
    for identity: Identity
  ) -> ViewNodeID? {
    GraphNodeIndexQuery.viewNodeID(for: identity, in: index)
  }

  private func identities(
    for viewNodeIDs: Set<ViewNodeID>
  ) -> Set<Identity> {
    GraphNodeIndexQuery.identities(for: viewNodeIDs, in: index)
  }

  private func applyResolvedNode(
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

  private func advanceAnimationInputMutationToken() {
    nextAnimationInputMutationToken &+= 1
    frameCommit.animationInputMutationToken = nextAnimationInputMutationToken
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

  /// Resolves invalidated identities onto evaluation targets. An identity
  /// that no longer maps to a live node is remapped onto its nearest live
  /// ancestor (`nearestLiveAncestorNodeID`); an identity with no live
  /// ancestor at all is dropped. Neither case escalates to root evaluation
  /// anymore — the plan diagnostics carry the remapped/dropped counts so a
  /// census can still surface rail drift (F10 slice 1). The per-identity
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

  /// Occupancy reading for the profiling memory signal. Computed, so it stays
  /// outside the checkpoint totality contract above.
  package var memoryMetricSnapshot: MemoryMetricSnapshot {
    MemoryMetricSnapshot(
      name: "ViewGraph.nodesByIdentity",
      count: nodesByNodeID.count,
      detail: [
        "liveNodeIDs": visitedNodeIDs.count,
        "invalidatedNodeIDs": invalidatedNodeIDs.count,
      ]
    )
  }

  package init() {
    stateGraphScopeID = StateGraphScopeID.issue()
    index = GraphIndex()
    rootEvaluation = RootEvaluation()
    viewportLifecycle = ViewportLifecycleState()
    eventBuffers = LifecycleEventBuffers()
    dirtyState = DirtyState()
    lifecycleEvaluation = LifecycleEvaluationOwnership()
    taskDescriptors = TaskDescriptorState()
    dependencyIndex = DependencyIndex()
    frameCommit = FrameCommitState()
    frameSampling = OracleFrameSampling.beforeFirstFrame()
    // Make this graph recoverable from its scope identity so `@State` reads and
    // writes that fire outside a resolve pass (tasks, gestures, imperative
    // actions) can reach the live owner node — see `LiveViewGraphRegistry`.
    LiveViewGraphRegistry.register(self)
  }

  package func debugTotalStateSnapshot() -> DebugTotalStateSnapshot {
    DebugTotalStateSnapshot(
      tracksHotReloadDeclarations: tracksHotReloadDeclarations,
      hotReloadReplay: hotReloadReplay,
      hotReloadTypeAliases: hotReloadTypeAliases,
      root: root?.identity,
      nodesByNodeID: nodesByNodeID.mapValues { node in
        node.debugTotalStateSnapshot()
      },
      nodesByOwnerLifetimeID: nodesByOwnerLifetimeID.mapValues(\.viewNodeID),
      nodeIDByIdentity: nodeIDByIdentity,
      identityByNodeID: identityByNodeID,
      nodeIDsByStructuralPath: nodeIDsByStructuralPath,
      entityRoutingTable: entityRoutingTable,
      lifetimeAnchors: lifetimeAnchors,
      nextViewNodeIDRawValue: nextViewNodeIDRawValue,
      flattenedAuthoredOwnerNodeIDByIdentity: flattenedAuthoredOwnerNodeIDByIdentity,
      effectRegistrationOwnerNodeIDs: effectRegistrationOwnerNodeIDs,
      rootEvaluator: rootEvaluator != nil,
      evaluationRootIdentity: evaluationRootIdentity,
      viewportLifecycleNodesByKey: viewportLifecycleNodesByKey,
      viewportLifecycleOrder: viewportLifecycleOrder,
      frameOrder: frameOrder,
      evaluatedNodeIDsThisFrame: evaluatedNodeIDsThisFrame,
      stableTaskCancelEvents: stableTaskCancelEvents,
      stableTaskStartEvents: stableTaskStartEvents,
      structuralAppearEvents: structuralAppearEvents,
      structuralTaskCancelEvents: structuralTaskCancelEvents,
      structuralDisappearEvents: structuralDisappearEvents,
      teardownBarrierWork: teardownBarrierWork,
      invalidationAncestry: dirtyState.invalidationAncestry,
      invalidatedNodeIDs: invalidatedNodeIDs,
      graphLocalDirtyNodeIDs: graphLocalDirtyNodeIDs,
      latestLifecycleEvents: latestLifecycleEvents,
      stateMutationKeys: stateMutationKeys,
      stateMutationOwnerLifetimeIDsByKey: stateMutationOwnerLifetimeIDsByKey,
      lifecycleEvaluationOwnersByNodeID: lifecycleEvaluationOwnersByNodeID,
      lifecycleEvaluationTargetsByOwner: lifecycleEvaluationTargetsByOwner,
      lifecycleEvaluationTargetsRecordedByOwner: lifecycleEvaluationTargetsRecordedByOwner,
      taskDescriptorNodeSlots: Dictionary(
        uniqueKeysWithValues: taskDescriptors.slotsByNode.flatMap { nodeID, slots in
          slots.map { ordinal, slot in
            ("\(nodeID.rawValue)#\(ordinal)", "id:\(slot.token)")
          }
        }
      ),
      nextTaskDescriptorIdentityToken: nextTaskDescriptorIdentityToken,
      stateSlotDependents: stateSlotDependents.mapValues { ownerLifetimeIDs in
        Set(
          ownerLifetimeIDs.compactMap {
            nodesByOwnerLifetimeID[$0]?.viewNodeID
          }
        )
      },
      environmentDependents: debugObjectDependencySnapshot(environmentDependents),
      observableDependents: debugObjectDependencySnapshot(observableDependents),
      environmentKeyWriters: debugObjectDependencySnapshot(environmentKeyWriters),
      currentFrameID: currentFrameID,
      animationInputMutationToken: animationInputMutationToken,
      visitedNodeIDs: visitedNodeIDs,
      signatureCache: signatureCache,
      changeObservationValues: changeObservationValues.mapValues {
        $0.current.storedTypeDescription
      },
      committedRuntimeRegistrationFingerprint: committedRuntimeRegistrationFingerprint,
      committedRuntimeRegistrationTargetIdentity:
        committedRuntimeRegistrationTargetIdentity,
      pendingRuntimeRegistrationRefreshRoots: pendingRuntimeRegistrationRefreshRoots,
      environmentDriftByBoundary: environmentDriftByBoundary.mapValues { drift in
        drift.values.map(\.keyDebugName).sorted()
      }
    )
  }

  /// Serves a resolved subtree from the signature cache: the third reuse
  /// mechanism, beside retained reuse and memo reuse. A caller outside the
  /// invalidation tracker's reach (today the toolbar strip) stores a subtree
  /// under a namespace, an owner and a signature it computes itself; the
  /// entry is served only while the signature, the environment and the
  /// transaction still match and the cached node passes `canReuse`.
  package func signatureCachedResolvedNode(
    namespace: SignatureCacheNamespace,
    owner: Identity,
    signature: AnyID,
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot
  ) -> ResolvedNode? {
    // Every denial branch records a `cache-*` reason (F94) so this path is
    // diagnosable through the same `[REUSE-TRACE]` histogram as its
    // `reusableSnapshot` siblings; `record` self-guards on `isEnabled`.
    let key = SignatureCacheKey(namespace: namespace, owner: owner)
    guard var entry = signatureCache[key] else {
      ReuseDenialTrace.record(.cacheMiss)
      return nil
    }
    guard entry.signature == signature else {
      ReuseDenialTrace.record(.cacheStaleSignature)
      return nil
    }

    let cachedNode =
      entry.node.viewNodeID.flatMap { nodeIfExists(for: $0) }
      ?? nodeIfExists(for: entry.node.identity)
    guard let node = cachedNode else {
      signatureCache.removeValue(forKey: key)
      ReuseDenialTrace.record(.cacheNodeDeparted)
      return nil
    }

    guard entry.node.environmentSnapshot == environment else {
      ReuseDenialTrace.record(.cacheEnvironmentMismatch)
      return nil
    }
    guard entry.node.transactionSnapshot.isReuseEquivalent(to: transaction) else {
      ReuseDenialTrace.record(.cacheTransactionMismatch)
      return nil
    }

    if entry.frameID == currentFrameID {
      return entry.node
    }

    guard
      node.canReuse(
        frameID: currentFrameID,
        environment: environment,
        transaction: transaction
      )
    else {
      if ReuseDenialTrace.isEnabled {
        // Trace-only second evaluation: the production guard stays the
        // boolean fast path; the reason lookup runs only when tracing.
        let reason =
          node.canReuseDenialReason(
            frameID: currentFrameID,
            environment: environment,
            transaction: transaction
          ) ?? .canReuseDenied
        ReuseDenialTrace.record(reason.cached)
      }
      return nil
    }

    entry.node = node.snapshot()
    entry.frameID = currentFrameID
    signatureCache[key] = entry
    return entry.node
  }

  /// The signature the signature cache last stored for `owner` in `namespace`,
  /// independent of whether that entry would currently be served (its
  /// environment or transaction may have moved on). Lets a late-preference
  /// consumer tell "the item set changed" apart from "the cache merely
  /// missed" — a focus move inside a text field changes the environment
  /// every frame, and treating that miss as a content change re-arms the
  /// toolbar host's follow-up frame forever.
  package func signatureCacheStoredSignature(
    namespace: SignatureCacheNamespace,
    owner: Identity
  ) -> AnyID? {
    signatureCache[SignatureCacheKey(namespace: namespace, owner: owner)]?
      .signature
  }

  package func storeInSignatureCache(
    namespace: SignatureCacheNamespace,
    owner: Identity,
    signature: AnyID,
    node: ResolvedNode
  ) {
    let key = SignatureCacheKey(namespace: namespace, owner: owner)
    signatureCache[key] = SignatureCacheEntry(
      signature: signature,
      node: node,
      frameID: currentFrameID
    )
  }

  package func refreshActionRegistration(
    identity: Identity,
    handler: @escaping LocalActionRegistry.Handler,
    followUpInvalidationIdentity: Identity?,
    in actionRegistry: LocalActionRegistry?
  ) {
    let registration = LocalActionRegistry.Registration(
      handler: handler,
      followUpInvalidationIdentity: followUpInvalidationIdentity
    )
    guard let node = nodeIfExists(for: identity) else {
      actionRegistry?.restore([identity: registration])
      return
    }
    let owner = RuntimeRegistrationOwnerKey(
      viewNodeID: node.viewNodeID,
      identity: identity
    )
    actionRegistry?.restore(
      [identity: registration],
      ownersByIdentity: [identity: owner]
    )
    node.recordActionRegistration(
      identity: identity,
      handler: handler,
      followUpInvalidationIdentity: followUpInvalidationIdentity,
      owner: owner
    )
    // The registry restored above is frame-scoped (resolve-context) state, not
    // the persistent live registry — the refreshed handler reaches the live
    // registry only through the node record via the commit publication. Queue
    // the identity as a publication root so the committing draft escalates an
    // `.unchanged` publication to cover it: without this, a frame that formed
    // no dirty plan commits `.unchanged` while this node's registration
    // mutated — the stale live handler survives and the F63 `.unchanged`
    // fingerprint oracle traps (the gallery todo-delete crash).
    pendingRuntimeRegistrationRefreshRoots.insert(identity)
  }

  /// Drains the identities whose registrations were refreshed in place since
  /// the last commit (`refreshActionRegistration`,
  /// `installLayoutRealizedChildren`). The committing frame draft merges
  /// these into its publication so the refreshed records reach the live
  /// registry even on frames that formed no dirty plan.
  package func takePendingRuntimeRegistrationRefreshRoots() -> [Identity] {
    guard !pendingRuntimeRegistrationRefreshRoots.isEmpty else {
      return []
    }
    let roots = pendingRuntimeRegistrationRefreshRoots.sorted()
    pendingRuntimeRegistrationRefreshRoots.removeAll()
    return roots
  }

  package func invalidate(_ identities: Set<Identity>) {
    #if DEBUG
      for id in nodeIDsForInvalidation(identities) {
        if let owner = nodesByNodeID[id]?.ownerLifetimeID {
          debugBodyChanges.note(.explicit, owner: owner)
        }
      }
    #endif
    ViewGraphInvalidationPlanner.invalidate(
      nodeIDsForInvalidation(identities),
      invalidatedNodeIDs: &invalidatedNodeIDs,
      nodesByNodeID: nodesByNodeID
    )
  }

  /// Returns the graph node for the given identity, if any. This is a lookup:
  /// it never creates a node. `findOrCreateNode(for:entityIdentity:)` creates.
  ///
  /// Used by view modifiers such as ``ValueAnimationModifier`` that need
  /// to reach into per-node state slot storage without triggering
  /// invalidation.
  package func node(at identity: Identity) -> ViewNode? {
    nodeIfExists(for: identity)
  }

  package func nodeForViewNodeID(_ viewNodeID: ViewNodeID) -> ViewNode? {
    nodeIfExists(for: viewNodeID)
  }

  /// The node currently serving an immutable authored-owner lifetime.
  /// Checkpoint restore swaps this index atomically with the raw-node and
  /// identity indices, so inactive checkpoint nodes never resolve here.
  package func nodeForOwnerLifetimeID(
    _ ownerLifetimeID: NodeOwnerLifetimeID
  ) -> ViewNode? {
    nodesByOwnerLifetimeID[ownerLifetimeID]
  }

  package func nodeForEntityIdentity(_ entityIdentity: EntityIdentity) -> ViewNode? {
    guard let viewNodeID = entityRoutingTable.route(entityIdentity) else {
      return nil
    }
    return nodeIfExists(for: viewNodeID)
  }

  /// The action registration recorded on the exact node that produced a hit
  /// region. Duplicate explicit IDs collapse to a single `Identity` in the
  /// last-write-wins action registry, but every occurrence keeps its own
  /// node record — dispatching through the hit region's owner node runs the
  /// clicked occurrence's closure instead of the last-registered duplicate's.
  package func occurrenceActionRegistration(
    ownerNodeID: ViewNodeID,
    identity: Identity
  ) -> LocalActionRegistry.Registration? {
    nodeIfExists(for: ownerNodeID)?.registeredHandlers.action.registrations[identity]
  }

  /// Identities along the hosting chain from `identity` outward,
  /// nearest-first. `parent` links stop at
  /// island seams (`.id`-rerooted subtrees, capture-hosted content), so the
  /// walk bridges them with `evaluationHost`, mirroring the upward
  /// invalidation walks. Handlers registered above such a seam are
  /// otherwise unreachable from the focused identity: a rerooted focus
  /// identity is never a path-descendant of the handler's structural
  /// identity, so no identity-string walk can connect them.
  /// Synthetic targets start at their producing node. An explicit owner that
  /// has retired must not fall back to a different occurrence of the identity.
  package func keyEventHostingPath(
    from identity: Identity,
    ownerNodeID: ViewNodeID? = nil,
    ownerIdentity: Identity? = nil,
    stoppingAt boundaryIdentity: Identity? = nil,
    limit: Int = 64
  ) -> [Identity] {
    var path = [identity]
    var visited: Set<Identity> = [identity]
    var visitedNodes: Set<ViewNodeID> = []
    var node: ViewNode? =
      if let ownerNodeID { nodeIfExists(for: ownerNodeID) } else { nodeIfExists(for: identity) }
    if ownerNodeID != nil, node == nil { return [] }
    if let ownerIdentity, visited.insert(ownerIdentity).inserted {
      path.append(ownerIdentity)
    }
    while let current = node, path.count < limit,
      visitedNodes.insert(current.viewNodeID).inserted
    {
      if visited.insert(current.resolvedIdentity.rawValue).inserted {
        path.append(current.resolvedIdentity.rawValue)
      }
      if visited.insert(current.identity).inserted {
        path.append(current.identity)
      }
      if let boundaryIdentity,
        current.identity == boundaryIdentity
          || current.resolvedIdentity.rawValue == boundaryIdentity
          || current.committed.semanticMetadata.focusScopeIdentity == boundaryIdentity
      {
        break
      }
      node = current.parent ?? current.evaluationHost
    }
    return path
  }

  package func containsNode(
    for identity: Identity
  ) -> Bool {
    nodeIfExists(for: identity) != nil
  }

  /// Whether the node at `identity` is queued dirty work for the next
  /// selective plan, or sits below a queued dirty ancestor whose re-resolve
  /// reaches it (same ancestry walk as the dirty-frontier planner, crossing
  /// capture-hosted island seams via `evaluationHost`). The frame head uses
  /// this to predict — before planning — that a presentation emitter will
  /// re-resolve this frame and escalate the plan to the portal root, so the
  /// narrow plan the escalation would re-do is skipped entirely.
  package func hasQueuedDirtyEvaluationPath(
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
      if candidate.isDirty, graphLocalDirtyNodeIDs.contains(candidate.viewNodeID) {
        return true
      }
      current = candidate.parent ?? candidate.evaluationHost
    }
    return false
  }

  /// Whether the live node at `identity` is a childless leaf of `kind`.
  /// Used by the run loop's focus-sync rerender to recognize re-carried
  /// invalidation identities whose re-resolve cannot host relocated content
  /// (the zero-size presentation trigger leaf) — see
  /// `RunLoop.rerenderScheduledFrame(from:convergence:)`. A missing node
  /// returns `false` so departed identities keep their re-carry semantics.
  package func isChildlessLeaf(
    _ identity: Identity,
    kind: NodeKind
  ) -> Bool {
    guard let node = nodeIfExists(for: identity) else {
      return false
    }
    return node.liveChildren.isEmpty && node.committed.kind == kind
  }

  package func translatePresentationPortalInvalidations(
    _ identities: Set<Identity>,
    portalRootIdentity: Identity,
    activeOverlayEntryIdentities: Set<Identity> = []
  ) -> Set<Identity> {
    // The live-entry census scans every graph identity; mapped identities
    // never consult it, so defer the union until the FIRST unmapped
    // identity actually needs a translation target (F168).
    var activeEntryIdentities = activeOverlayEntryIdentities
    var censusComputed = false
    return Set(
      identities.map { identity in
        guard nodeIfExists(for: identity) == nil else {
          return identity
        }
        if !censusComputed {
          censusComputed = true
          activeEntryIdentities.formUnion(
            presentationOverlayEntryIdentities(portalRootIdentity: portalRootIdentity)
          )
        }
        return presentationPortalInvalidationTarget(
          for: identity,
          portalRootIdentity: portalRootIdentity,
          activeOverlayEntryIdentities: activeEntryIdentities
        ) ?? identity
      }
    )
  }

  private func presentationPortalInvalidationTarget(
    for identity: Identity,
    portalRootIdentity: Identity,
    activeOverlayEntryIdentities: Set<Identity>
  ) -> Identity? {
    if isPresentationOverlayEntryIdentity(
      identity,
      portalRootIdentity: portalRootIdentity
    ) {
      var candidate = identity.parent
      while let current = candidate {
        guard
          isPresentationOverlayEntryIdentity(
            current,
            portalRootIdentity: portalRootIdentity
          )
        else {
          break
        }
        if nodeIfExists(for: current) != nil {
          return current
        }
        candidate = current.parent
      }
    }

    let overlayHostIdentity = presentationOverlayHostIdentity(
      portalRootIdentity: portalRootIdentity
    )
    // Older invalidation producers split the entry component itself at slashes.
    // Match a complete active entry below the same host. Prefer the structural
    // form, then the longest matching legacy entry when owners share a prefix.
    let entries = activeOverlayEntryIdentities.sorted()
    let matchedEntry =
      entries.first { $0.isAncestor(of: identity) }
      ?? {
        guard overlayHostIdentity.isAncestor(of: identity) else { return nil }
        let suffix = identity.typedComponents.dropFirst(overlayHostIdentity.typedComponents.count)
        return entries.filter { entry in
          guard let key = entry.lastComponent?.rawValue, key.contains("/") else { return false }
          let legacy = key.split(separator: "/")
          return suffix.lazy.map(\.rawValue).starts(with: legacy, by: { $0 == $1 })
        }.max { ($0.lastComponent?.rawValue.count ?? 0) < ($1.lastComponent?.rawValue.count ?? 0) }
      }()
    if let entryIdentity = matchedEntry {
      for target in [
        entryIdentity.child(.named("body")),
        entryIdentity,
        overlayHostIdentity,
      ] {
        if nodeIfExists(for: target) != nil {
          return target
        }
      }
    }
    if isPresentationOverlayEntryIdentity(identity, portalRootIdentity: portalRootIdentity),
      nodeIfExists(for: overlayHostIdentity) != nil
    {
      return overlayHostIdentity
    }
    // Do NOT fall back to the portal root for an unmapped overlay-entry
    // identity. The portal root is the graph root and an ancestor of the
    // content, so mapping an overlay-entry invalidation onto it sweeps the
    // entire disjoint background into the reuse-conflict cone — the dominant
    // sheet open/close-settle residual. Leaving it unmapped keeps the
    // identity disjoint from the background. Queueing a missing overlay entry
    // targets its nearest live ancestor, which can be the portal root.
    return nil
  }

  private func isPresentationOverlayEntryIdentity(
    _ identity: Identity,
    portalRootIdentity: Identity
  ) -> Bool {
    PresentationOverlayEntryIdentityScheme.isEntryIdentity(
      identity,
      portalRootIdentity: portalRootIdentity,
      entryRootOnly: false
    )
  }

  private func presentationOverlayHostIdentity(
    portalRootIdentity: Identity
  ) -> Identity {
    PresentationOverlayEntryIdentityScheme.hostIdentity(
      portalRootIdentity: portalRootIdentity
    )
  }

  private func presentationOverlayEntryIdentities(
    portalRootIdentity: Identity
  ) -> Set<Identity> {
    Set(
      nodeIDByIdentity.keys.filter {
        isPresentationOverlayEntryRootIdentity(
          $0,
          portalRootIdentity: portalRootIdentity
        )
      }
    )
  }

  private func isPresentationOverlayEntryRootIdentity(
    _ identity: Identity,
    portalRootIdentity: Identity
  ) -> Bool {
    PresentationOverlayEntryIdentityScheme.isEntryIdentity(
      identity,
      portalRootIdentity: portalRootIdentity,
      entryRootOnly: true
    )
  }

  /// Invalidates identities AND queues them as graph-local dirty so that
  /// `selectiveDirtyEvaluationPlan()` can include them in the dirty frontier
  /// instead of falling back to full root re-evaluation.  Only identities
  /// with existing graph nodes are queued.
  package func invalidateAndQueueDirty(_ identities: Set<Identity>) {
    ViewGraphInvalidationPlanner.invalidateAndQueueDirty(
      nodeIDsForInvalidation(identities),
      dirtyState: &dirtyState,
      nodesByNodeID: nodesByNodeID
    )
  }

  /// Invalidates existing graph nodes at or below `identities` and queues them
  /// as graph-local dirty work without treating a missing authored identity as
  /// a root-evaluation requirement.
  ///
  /// Finite retained-reuse suppression scopes often name an authored identity
  /// whose concrete reader node is a descendant. Root forcing used to make that
  /// descendant reachable. The dirty-frontier path instead queues the existing
  /// exact/descendant nodes and lets evaluator-target planning choose the
  /// nearest reachable roots.
  package func invalidateAndQueueDirtyDescendants(
    of identities: Set<Identity>,
    focusPresentationMembers: Set<Identity> = []
  ) {
    let viewNodeIDs = Set(
      identityByNodeID.compactMap { viewNodeID, resolvedIdentity -> ViewNodeID? in
        let identity = resolvedIdentity.rawValue
        if identities.contains(where: { target in
          identity == target || identity.isDescendant(of: target)
        }) {
          return viewNodeID
        }
        // Focus/press members honor focus-presentation slot declarations: a
        // descendant below an inert OR value-verified slot the member itself
        // declared needs no queueing (see
        // `focusPresentationInertSlotExempts(member:identity:)` /
        // `focusPresentationValueVerifiedSlotExempts(member:identity:)`; the
        // value-verified kind still denies value-blind retained reuse — the
        // member's own body re-run re-presents its values, and the memo
        // compare decides recompute-vs-reuse per slot). One non-exempting
        // matching member keeps the node queued.
        let matchingMembers = focusPresentationMembers.filter { member in
          identity == member || identity.isDescendant(of: member)
        }
        guard !matchingMembers.isEmpty else {
          return nil
        }
        return matchingMembers.contains { member in
          !focusPresentationInertSlotExempts(member: member, identity: identity)
            && !focusPresentationValueVerifiedSlotExempts(member: member, identity: identity)
        } ? viewNodeID : nil
      }
    )
    if ReuseDenialTrace.isEnabled {
      for member in focusPresentationMembers {
        let slots =
          nodeIfExists(for: member)?
          .focusPresentationInertSlotIdentities ?? []
        let valueVerifiedSlots =
          nodeIfExists(for: member)?
          .focusPresentationValueVerifiedSlotIdentities ?? []
        ReuseDenialTrace.recordSuppressionScopeDescription(
          "member-slots(\(member.path))=\(slots.count)+vv\(valueVerifiedSlots.count)"
        )
      }
    }
    guard !viewNodeIDs.isEmpty else {
      return
    }
    ViewGraphInvalidationPlanner.invalidateAndQueueDirty(
      viewNodeIDs,
      dirtyState: &dirtyState,
      nodesByNodeID: nodesByNodeID
    )
  }

  /// Records a focus-presentation-inert slot declaration on the declaring
  /// control's node — see `ViewNode.declareFocusPresentationInertSlot(_:)`.
  /// No-op when the control has no graph node yet (a declaration always runs
  /// inside the control's own resolve, so the node exists on live paths).
  package func declareFocusPresentationInertSlot(
    _ slotIdentity: Identity,
    forControl controlIdentity: Identity
  ) {
    guard let node = nodeIfExists(for: controlIdentity) else {
      if ReuseDenialTrace.isEnabled {
        ReuseDenialTrace.recordSuppressionScopeDescription(
          "inert-slot-NO-NODE(control=\(controlIdentity.path))"
        )
      }
      return
    }
    if ReuseDenialTrace.isEnabled,
      !node.focusPresentationInertSlotIdentities.contains(slotIdentity)
    {
      ReuseDenialTrace.recordSuppressionScopeDescription(
        "inert-slot(control=\(controlIdentity.path),slot=\(slotIdentity.path))"
      )
    }
    node.declareFocusPresentationInertSlot(slotIdentity)
  }

  /// Whether `identity` sits at or below a focus-presentation-inert slot that
  /// `member` (a focus/press suppression-scope member) itself declared, which
  /// exempts it from the member's descendant suppression cone. The slot node
  /// itself is included: its handed-down value is covered by the same promise.
  package func focusPresentationInertSlotExempts(
    member: Identity,
    identity: Identity
  ) -> Bool {
    guard let node = nodeIfExists(for: member) else {
      return false
    }
    return node.focusPresentationInertSlotIdentities.contains { slot in
      identity.isDescendant(of: slot)
    }
  }

  /// Whether the control at `identity` has declared any
  /// focus-presentation-inert slots. The run loop uses this to decide whether
  /// a focus/press move's tracker invalidation of that identity can ride the
  /// suppression scope instead of the frame's invalidation set — for a
  /// declaring control the invalidation's blanket descendant cone would
  /// conflict-deny exactly the content the slot declaration exempts.
  package func hasFocusPresentationInertSlots(for identity: Identity) -> Bool {
    nodeIfExists(for: identity)?
      .focusPresentationInertSlotIdentities.isEmpty == false
  }

  /// Records a focus-presentation value-verified slot declaration on the
  /// declaring control's node — see
  /// `ViewNode.declareFocusPresentationValueVerifiedSlot(_:)`. No-op when the
  /// control has no graph node yet (a declaration always runs inside the
  /// control's own resolve, so the node exists on live paths).
  package func declareFocusPresentationValueVerifiedSlot(
    _ slotIdentity: Identity,
    forControl controlIdentity: Identity
  ) {
    guard let node = nodeIfExists(for: controlIdentity) else {
      if ReuseDenialTrace.isEnabled {
        ReuseDenialTrace.recordSuppressionScopeDescription(
          "vv-slot-NO-NODE(control=\(controlIdentity.path))"
        )
      }
      return
    }
    if ReuseDenialTrace.isEnabled,
      !node.focusPresentationValueVerifiedSlotIdentities.contains(slotIdentity)
    {
      ReuseDenialTrace.recordSuppressionScopeDescription(
        "vv-slot(control=\(controlIdentity.path),slot=\(slotIdentity.path))"
      )
    }
    node.declareFocusPresentationValueVerifiedSlot(slotIdentity)
  }

  /// Whether `identity` sits at or below a focus-presentation value-verified
  /// slot that `member` (a focus/press suppression-scope member) itself
  /// declared. Such a descendant is exempt from the member's dirty-queue walk
  /// and from *memoized* (value-verified) reuse denial — but never from
  /// value-blind retained-reuse denial: the slot's handed-down value may flip with
  /// the member's focus presentation, and only an `Equatable`-equal value
  /// proves the subtree unchanged.
  package func focusPresentationValueVerifiedSlotExempts(
    member: Identity,
    identity: Identity
  ) -> Bool {
    guard let node = nodeIfExists(for: member) else {
      return false
    }
    return node.focusPresentationValueVerifiedSlotIdentities.contains { slot in
      identity.isDescendant(of: slot)
    }
  }

  package func queueDirty(
    _ identities: Set<Identity>
  ) {
    ViewGraphInvalidationPlanner.queueDirty(
      nodeIDsForInvalidation(identities),
      graphLocalDirtyNodeIDs: &graphLocalDirtyNodeIDs,
      nodesByNodeID: nodesByNodeID
    )
  }

  package func queueDirtyForStateChange(
    _ key: GraphStateSlotKey
  ) {
    recordStateMutation(key)
    let dirtyNodeIDs = Set(
      ViewGraphInvalidationPlanner.stateChangeDirtyOwnerLifetimeIDs(
        for: key,
        stateSlotDependents: stateSlotDependents
      ).compactMap { nodesByOwnerLifetimeID[$0]?.viewNodeID }
    )
    ViewGraphInvalidationPlanner.queueDirty(
      dirtyNodeIDs,
      graphLocalDirtyNodeIDs: &graphLocalDirtyNodeIDs,
      nodesByNodeID: nodesByNodeID
    )
  }

  /// Queues exact live evaluation owners without consulting value-identity
  /// aliases, which may refer to a flattening absorber instead.
  package func queueDirtyEvaluationOwners(_ owners: Set<NodeOwnerLifetimeID>) {
    ViewGraphInvalidationPlanner.queueDirty(
      Set(owners.compactMap { nodesByOwnerLifetimeID[$0]?.viewNodeID }),
      graphLocalDirtyNodeIDs: &graphLocalDirtyNodeIDs,
      nodesByNodeID: nodesByNodeID
    )
  }

  /// Records state-slot mutation currency for checkpoint overlays without
  /// scheduling any reader. Runtime synchronization paths use this when their
  /// own value-level policy decides whether and where to invalidate.
  package func recordStateMutation(
    _ key: GraphStateSlotKey
  ) {
    #if DEBUG
      for owner in (stateSlotDependents[key] ?? []).union([key.owner]) {
        debugBodyChanges.note(.state(key), owner: owner)
      }
    #endif
    stateMutationKeys.insert(key)
    stateMutationOwnerLifetimeIDsByKey[key, default: []].insert(key.owner)
  }

  package func stateMutationOverlay(
    restorableInto checkpoint: Checkpoint
  ) -> StateMutationOverlay {
    // Only writes whose owner exists in the restore target can be re-applied
    // after the restore. Input events dispatch against committed trees, so a
    // write into a node minted by the pending draft can only be a
    // resolve-time lazy initialization (e.g. `@Namespace` allocation): it
    // dies with the draft by design and the replayed resolve regenerates it.
    // Carrying it only trips the vanished-owner drop alarm (F93) on a write
    // that was never preservable, drowning the alarm's real signal — a
    // baseline-present owner vanishing across a restore.
    let baselineNodes = checkpoint.index.nodesByOwnerLifetimeID
    let preservableMutationKeys = stateMutationKeys.filter {
      baselineNodes[$0.owner] != nil
    }
    var stateSlots: [StateMutationSlotKey: AnyStateSlot] = [:]
    for key in preservableMutationKeys {
      guard
        let slot = nodeForOwnerLifetimeID(key.owner)?.stateSlotStorage(
          key.slot
        )
      else {
        continue
      }
      stateSlots[
        StateMutationSlotKey(
          key: key
        )
      ] = slot
    }
    let invalidatedOwnerLifetimeIDs = Set(
      invalidatedNodeIDs.compactMap {
        nodesByNodeID[$0]?.ownerLifetimeID
      }.filter { baselineNodes[$0] != nil }
    )
    let graphLocalDirtyOwnerLifetimeIDs = Set(
      graphLocalDirtyNodeIDs.compactMap {
        nodesByNodeID[$0]?.ownerLifetimeID
      }.filter { baselineNodes[$0] != nil }
    )
    let mutationOwnersByKey = stateMutationOwnerLifetimeIDsByKey.reduce(
      into: [GraphStateSlotKey: Set<NodeOwnerLifetimeID>]()
    ) { result, entry in
      guard preservableMutationKeys.contains(entry.key) else {
        return
      }
      let owners = entry.value.filter { baselineNodes[$0] != nil }
      if !owners.isEmpty {
        result[entry.key] = owners
      }
    }
    return StateMutationOverlay(
      stateSlots: stateSlots,
      invalidatedOwnerLifetimeIDs: invalidatedOwnerLifetimeIDs,
      graphLocalDirtyOwnerLifetimeIDs: graphLocalDirtyOwnerLifetimeIDs,
      stateMutationKeys: Set(preservableMutationKeys),
      stateMutationOwnerLifetimeIDsByKey: mutationOwnersByKey
    )
  }

  package func applyStateMutationOverlay(
    _ overlay: StateMutationOverlay
  ) {
    guard !overlay.isEmpty else {
      return
    }
    for (key, slot) in overlay.stateSlots {
      let node = nodeForOwnerLifetimeID(key.key.owner)
      guard let node else {
        // The overlay exists to carry in-flight state writes across a
        // discarded async frame draft; a vanished owner means the write is
        // dropped here — the F63/F43 lost-write class. Counted (F93) so a
        // lost-write report starts from the alarm, not from adding logging.
        SoundnessProbeConfiguration.recordStateSlotRestorationDrop(
          "state-slot restoration dropped: owner \(key.key.owner) slot \(key.key.slot) no longer exists"
        )
        continue
      }
      node.restoreStateSlot(key.key.slot, slot: slot)
      node.markDirty()
    }
    let overlayInvalidatedNodeIDs = Set(
      overlay.invalidatedOwnerLifetimeIDs.compactMap {
        nodesByOwnerLifetimeID[$0]?.viewNodeID
      }
    )
    let overlayGraphLocalDirtyNodeIDs = Set(
      overlay.graphLocalDirtyOwnerLifetimeIDs.compactMap {
        nodesByOwnerLifetimeID[$0]?.viewNodeID
      }
    )
    ViewGraphInvalidationPlanner.invalidate(
      overlayInvalidatedNodeIDs,
      invalidatedNodeIDs: &invalidatedNodeIDs,
      nodesByNodeID: nodesByNodeID
    )
    ViewGraphInvalidationPlanner.queueDirty(
      overlayGraphLocalDirtyNodeIDs,
      graphLocalDirtyNodeIDs: &graphLocalDirtyNodeIDs,
      nodesByNodeID: nodesByNodeID
    )
    #if DEBUG
      for key in overlay.stateMutationKeys {
        for owner in (stateSlotDependents[key] ?? []).union([key.owner]) {
          debugBodyChanges.note(.state(key), owner: owner)
        }
      }
    #endif
    stateMutationKeys.formUnion(overlay.stateMutationKeys)
    for (key, ownerLifetimeIDs) in overlay.stateMutationOwnerLifetimeIDsByKey {
      stateMutationOwnerLifetimeIDsByKey[key, default: []].formUnion(ownerLifetimeIDs)
    }
  }

  package func queueDirtyForObservationChange(
    observedBy identity: Identity
  ) {
    guard let viewNodeID = viewNodeID(for: identity) else {
      return
    }
    #if DEBUG
      if let owner = nodesByNodeID[viewNodeID]?.ownerLifetimeID {
        debugBodyChanges.note(.observation, owner: owner)
      }
    #endif
    ViewGraphInvalidationPlanner.queueDirty(
      ViewGraphInvalidationPlanner.observationChangeDirtyNodeIDs(
        observedBy: viewNodeID
      ),
      graphLocalDirtyNodeIDs: &graphLocalDirtyNodeIDs,
      nodesByNodeID: nodesByNodeID
    )
  }

  package func environmentDependentIdentities(
    for changedKeys: Set<ObjectIdentifier>
  ) -> Set<Identity> {
    changedKeys.reduce(into: Set<Identity>()) { partial, key in
      partial.formUnion(identities(for: environmentDependents[key] ?? []))
    }
  }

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

  package func recordLifecycleEvaluationOwner(
    target targetIdentity: Identity,
    owner ownerIdentity: Identity
  ) {
    guard
      let targetNodeID = viewNodeID(for: targetIdentity),
      let authoredOwnerNodeID = viewNodeID(for: ownerIdentity)
    else {
      return
    }
    // A modifier can reuse its content after an outer view has absorbed the
    // content's resolved identity. Its finished interior still has an authored
    // node, but only the indexed absorber carries the modifier's lifecycle
    // metadata. Delegating back to that interior suppresses the absorber's
    // task cancellation on a later environment change or removal (STUI-1081).
    // An owner still evaluating has not published its result yet and remains
    // authoritative for the ordinary child-to-enclosing-owner case.
    let ownerNodeID: ViewNodeID
    if authoredOwnerNodeID != targetNodeID,
      let authoredOwner = nodesByNodeID[authoredOwnerNodeID],
      !authoredOwner.isEvaluating,
      authoredOwner.resolvedIdentity.rawValue == targetIdentity
    {
      ownerNodeID = targetNodeID
    } else {
      ownerNodeID = authoredOwnerNodeID
    }
    if let previousOwner = lifecycleEvaluationOwnersByNodeID[targetNodeID],
      previousOwner != ownerNodeID
    {
      lifecycleEvaluationTargetsByOwner[previousOwner]?.remove(targetNodeID)
      if lifecycleEvaluationTargetsByOwner[previousOwner]?.isEmpty == true {
        lifecycleEvaluationTargetsByOwner.removeValue(forKey: previousOwner)
      }
    }

    lifecycleEvaluationOwnersByNodeID[targetNodeID] = ownerNodeID
    lifecycleEvaluationTargetsByOwner[ownerNodeID, default: []].insert(targetNodeID)
    if lifecycleEvaluationTargetsRecordedByOwner[ownerNodeID] != nil {
      lifecycleEvaluationTargetsRecordedByOwner[ownerNodeID, default: []].insert(targetNodeID)
    }
  }

  package func taskDescriptorIdentityToken<ID: Equatable>(
    for identity: Identity,
    ordinal: Int,
    value: ID
  ) -> UInt64 {
    let viewNodeID = findOrCreateNode(for: identity).viewNodeID
    return taskDescriptorIdentityToken(
      for: viewNodeID,
      ordinal: ordinal,
      value: value
    )
  }

  package func taskDescriptorIdentityToken<ID: Equatable>(
    for viewNodeID: ViewNodeID,
    ordinal: Int,
    value: ID
  ) -> UInt64 {
    let key = TaskDescriptorSlotKey(node: viewNodeID, ordinal: ordinal)
    if let slot = taskDescriptorSlot(for: key),
      slot.matches(value)
    {
      return slot.token
    }

    // 64-bit wraparound is deliberately unguarded (F122): unreachable in practice, and the generation-equality oracles assume no value reuse — do not narrow the width.
    nextTaskDescriptorIdentityToken &+= 1
    let token = nextTaskDescriptorIdentityToken
    setTaskDescriptorSlot(
      TaskDescriptorIdentitySlot(
        token: token,
        value: value
      ),
      for: key
    )
    return token
  }

  package func selectiveDirtyEvaluationPlan() -> DirtyEvaluationPlan? {
    selectiveDirtyEvaluationPlanWithDiagnostics(invalidatedIdentities: []).plan
  }

  package func selectiveDirtyEvaluationPlanWithDiagnostics(
    invalidatedIdentities: Set<Identity>
  ) -> (plan: DirtyEvaluationPlan?, diagnostics: DirtyEvaluationPlanDiagnostics) {
    let unmappedIdentities = unmappedInvalidatedIdentities(invalidatedIdentities)
    let baseDiagnostics = dirtyPlanBaseDiagnostics(
      invalidatedIdentities: invalidatedIdentities,
      unmappedIdentities: unmappedIdentities
    )
    guard root != nil else {
      return (nil, baseDiagnostics("nil_missing_root", 0))
    }
    guard !invalidatedNodeIDs.isEmpty || !graphLocalDirtyNodeIDs.isEmpty else {
      return (nil, baseDiagnostics("nil_no_dirty_work", 0))
    }
    guard !graphLocalDirtyNodeIDs.isEmpty else {
      return (nil, baseDiagnostics("nil_no_graph_local_dirty_nodes", 0))
    }

    // Inter-rail reconciliation (F10 slice 2): a live invalidated node
    // missing from the graph-local dirty set is unioned in instead of
    // nil-ing the plan (the retired
    // `nil_invalidated_nodes_not_graph_local_dirty` escalation into a full
    // root evaluation). Zero on healthy selective frames by construction;
    // routine on non-selective frames, where `invalidate()` fills only the
    // invalidated rail and the force-queued portal root dominates the
    // union, so the reconciled frontier still resolves from the root as
    // those frames intend. The count is census-visible on the plan
    // diagnostics.
    let unqueuedInvalidated =
      invalidatedNodeIDs
      .filter { nodesByNodeID[$0] != nil }
      .subtracting(graphLocalDirtyNodeIDs)
    if !unqueuedInvalidated.isEmpty {
      ViewGraphInvalidationPlanner.queueDirty(
        unqueuedInvalidated,
        graphLocalDirtyNodeIDs: &graphLocalDirtyNodeIDs,
        nodesByNodeID: nodesByNodeID
      )
    }

    let planning = ViewGraphDirtyEvaluationPlanner.targetPlan(
      input: ViewGraphDirtyEvaluationPlanningInput(
        hasRoot: root != nil,
        graphLocalDirtyNodeIDs: graphLocalDirtyNodeIDs,
        nodesByNodeID: nodesByNodeID,
        lifecycleEvaluationOwnersByNodeID: lifecycleEvaluationOwnersByNodeID,
        flattenedAuthoredOwnerNodeIDByIdentity: flattenedAuthoredOwnerNodeIDByIdentity
      )
    )
    guard planning.droppedTargetlessNodeCount == 0 else {
      // A target-less dirty node means the plan cannot cover all queued
      // dirty work — escalate to a full root evaluation instead of losing
      // the dropped node's re-evaluation (F160; the planner recorded the
      // probe signal at the drop site).
      var diagnostics = baseDiagnostics(
        "nil_targetless_frontier", planning.droppedTargetlessNodeCount
      )
      diagnostics.reconciledInvalidatedNodeCount = unqueuedInvalidated.count
      return (nil, diagnostics)
    }
    guard let targetPlan = planning.plan else {
      var diagnostics = baseDiagnostics("nil_no_frontier", 0)
      diagnostics.reconciledInvalidatedNodeCount = unqueuedInvalidated.count
      return (nil, diagnostics)
    }

    for target in targetPlan.targetNodes {
      target.markDirty()
    }

    guard !targetPlan.targetNodes.isEmpty,
      targetPlan.targetNodes.allSatisfy(\.hasEvaluator)
    else {
      var diagnostics = baseDiagnostics("nil_missing_evaluator", targetPlan.targetNodes.count)
      diagnostics.reconciledInvalidatedNodeCount = unqueuedInvalidated.count
      return (nil, diagnostics)
    }

    let plan = DirtyEvaluationPlan(
      frontierNodeIDs: targetPlan.targetNodes.map(\.viewNodeID),
      frontierIdentities: targetPlan.targetNodes.map(\.identity)
    )
    var diagnostics = baseDiagnostics("formed", plan.frontierIdentities.count)
    diagnostics.reconciledInvalidatedNodeCount = unqueuedInvalidated.count
    return (plan, diagnostics)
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

  package func disabledSelectiveEvaluationPlanDiagnostics(
    invalidatedIdentities: Set<Identity>,
    selectiveEvaluationDisabledReasons: [String] = []
  ) -> DirtyEvaluationPlanDiagnostics {
    let unmappedIdentities = unmappedInvalidatedIdentities(invalidatedIdentities)
    let remappedCount = unmappedIdentities.filter {
      nearestLiveAncestorNodeID(for: $0) != nil
    }.count
    return DirtyEvaluationPlanDiagnostics(
      result: "nil_selective_evaluation_disabled",
      invalidatedIdentityCount: invalidatedIdentities.count,
      unmappedInvalidatedIdentityCount: unmappedIdentities.count,
      unmappedInvalidatedIdentitySample: Array(unmappedIdentities.prefix(5)),
      remappedInvalidatedIdentityCount: remappedCount,
      droppedInvalidatedIdentityCount: unmappedIdentities.count - remappedCount,
      selectiveEvaluationDisabledReasons: selectiveEvaluationDisabledReasons
    )
  }

  /// Whether any identities are dirty and need evaluation this frame.
  package var hasDirtyWork: Bool {
    !invalidatedNodeIDs.isEmpty || !graphLocalDirtyNodeIDs.isEmpty
  }

  package func evaluateDirtyNodes(
    using plan: DirtyEvaluationPlan? = nil
  ) -> Bool {
    guard let plan = plan ?? selectiveDirtyEvaluationPlan() else {
      rootEvaluator?()
      if let evaluationRootIdentity {
        root = nodeIfExists(for: evaluationRootIdentity)
      }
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

  /// Resolve-authored runtime issues recorded against the current frame by
  /// graph-side machinery that has no resolved node to attach a preference
  /// to (the duplicate-slot-claim warning). Drained into the frame's
  /// diagnostics alongside the preference-collected issues; reset at
  /// `beginFrame`.
  package private(set) var frameRuntimeIssues: [RuntimeIssue] = []

  package func recordFrameRuntimeIssue(_ issue: RuntimeIssue) {
    guard !frameRuntimeIssues.contains(issue) else {
      return
    }
    frameRuntimeIssues.append(issue)
  }

  package func beginFrame() {
    // Diagnostic: flush the just-finished frame's reuse-denial histogram before
    // starting the next one (inert unless SWIFTTUI_REUSE_TRACE is set).
    ReuseDenialTrace.dumpAndReset(frameID: currentFrameID)
    // Diagnostic: flush the just-finished frame's memoization histogram, if
    // that frame was an observed one.
    MemoSkipTrace.dumpAndReset(
      frameID: currentFrameID,
      observed: frameSampling.memoShadowOracle
    )
    #if DEBUG
      // Diagnostic: cumulative environment-toleration census (inert unless
      // SWIFTTUI_ENV_TOLERATION_CENSUS is set). Counters do not reset, so the
      // last line of a run is the run total.
      if let census = EnvironmentTolerationCensus.summary {
        print(census)
      }
    #endif
    // 64-bit wraparound is deliberately unguarded (F122): unreachable in practice, and the generation-equality oracles assume no value reuse — do not narrow the width.
    // The ID comes from the allocator, not from `currentFrameID + 1`: a
    // checkpoint restore rewinds `currentFrameID`, and the next frame must not
    // get the ID of the frame that the restore discarded.
    nextFrameID &+= 1
    currentFrameID = nextFrameID
    // Latch this graph's sampling decisions for the frame from its monotonic
    // frame counter (no clock/RNG). This is the only latch point, and the
    // decisions live on this graph, so another graph's frames cannot change
    // them.
    frameSampling = OracleFrameSampling.latched(frameID: currentFrameID)
    dirtyState.invalidationAncestry = nil
    invalidationParents = InvalidationIdentityParents()
    frameRuntimeIssues.removeAll(keepingCapacity: true)
    frameOrder.removeAll(keepingCapacity: true)
    evaluatedNodeIDsThisFrame.removeAll(keepingCapacity: true)
    stableTaskCancelEvents.removeAll(keepingCapacity: true)
    stableTaskStartEvents.removeAll(keepingCapacity: true)
    structuralAppearEvents.removeAll(keepingCapacity: true)
    structuralTaskCancelEvents.removeAll(keepingCapacity: true)
    structuralDisappearEvents.removeAll(keepingCapacity: true)
    teardownBarrierWork = .init()
    latestLifecycleEvents.removeAll(keepingCapacity: true)
    detachedHostedRootsRecordedThisFrame.removeAll(keepingCapacity: true)
    preferenceDeltaEscalationRequested = false
    preferenceDeltaNotesThisFrame.removeAll(keepingCapacity: true)
    declaredChildRecompositionOwners.removeAll(keepingCapacity: true)
  }

  /// Resolve-local requests, drained by the frame head before publication.
  /// A discarded head cannot carry them into another attempt: beginFrame
  /// clears them before any evaluator runs.
  private var declaredChildRecompositionOwners: Set<NodeOwnerLifetimeID> = []

  package func requestDeclaredChildRecomposition(owner: NodeOwnerLifetimeID) {
    guard let node = nodesByOwnerLifetimeID[owner], !node.isEvaluating else {
      return
    }
    declaredChildRecompositionOwners.insert(owner)
  }

  package func takeDeclaredChildRecompositionRequests() -> Set<NodeOwnerLifetimeID> {
    defer { declaredChildRecompositionOwners.removeAll(keepingCapacity: true) }
    return declaredChildRecompositionOwners.filter { nodesByOwnerLifetimeID[$0] != nil }
  }

  // MARK: - Preference delta escalation (selective frames)

  /// Set when a node evaluated as a dirty-frontier root committed a
  /// preference output that differs from its previous commit while an
  /// ancestor above it was served from its committed snapshot. Transient
  /// within one frame, like the deferred-resolve driver's queue: reset at
  /// `beginFrame`, consumed by the frame head. Diagnostic notes record every
  /// changed node and the decision taken for it.
  private var preferenceDeltaEscalationRequested = false
  package private(set) var preferenceDeltaNotesThisFrame: [String] = []

  /// Only lexical identity components, independent of graph topology. A restore
  /// within the frame can keep these while every ancestor lookup rechecks the index.
  private var invalidationParents = InvalidationIdentityParents()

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
          debugBodyChanges.storage.pending[node.ownerLifetimeID] == nil
        {
          debugBodyChanges.note(.ancestor, owner: node.ownerLifetimeID)
        }
        debugBodyChanges.beginOwner(node.ownerLifetimeID, initial: !node.wasPresentAtFrameStart)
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
    let occupant = nodeIfExists(for: slot).flatMap { entityOccupant(of: $0) }
    if let occupant, occupant.value == entity.value, occupant.occurrence > 0 {
      return occupant
    }
    // A finished claim at another slot is a duplicate. Reentrant modifier
    // resolution and reparenting from an earlier frame share the routed node.
    var candidate = entity
    while let routed = nodeForEntityIdentity(candidate),
      !routed.isEvaluating, routed.visitedThisFrame(currentFrameID),
      routed.identity != slot, routed.committed.entityStructuralPath != path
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
      if let bodies = debugBodyChanges.finishOwner(node.ownerLifetimeID) {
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

  /// Publishes a node's appear handlers at most once per frame, keyed by the
  /// handler IDs themselves rather than by the emitting node's identity. A
  /// single-child flattening absorber commits a lone
  /// `ForEach` element's resolved node — `lifecycleMetadata` included — as its
  /// own value, so the container and the element's own node both arrive
  /// carrying the element's IDs under different identities (org task T171:
  /// `.onAppear` fired twice for a lone element resolved directly as modifier
  /// content). A handler ID names one registration, so a second event for it
  /// is always the same handler and never a second appearance.
  private func appendStructuralAppearEvent(
    identity: Identity,
    handlerIDs: [LifecycleHandlerID]
  ) {
    let operation = LifecycleCommitOperation.appear(handlerIDs: handlerIDs)
    guard !structuralAppearEvents.contains(where: { $0.operation == operation }) else {
      return
    }
    structuralAppearEvents.append(
      LifecycleCommitEntry(identity: identity, operation: operation)
    )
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

  /// Finalize-barrier teardown of pushed-destination surface content subtrees
  /// that departed a `NavigationStack` host's active set this frame (see
  /// `recordActiveNavigationSurfaces`). Runs the SAME `removeSubtree` cascade a
  /// host departure uses (`sparingVisitedNodes: true`), so a live descendant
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
    for (root, host) in candidates {
      // A departed host already owns its hosted subtree's teardown.
      guard nodeIfExists(for: host) != nil else {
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
      removeSubtree(rootedAt: rootNode, policy: .sparingVisitedDescendants)
    }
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

  /// Installs parent-authored presentation layers around an already resolved
  /// child. Keep the live child topology aligned with the returned value: a
  /// later positional stamp/rebuild must not pair a new wrapper with the
  /// original control's style-body node. Existing evaluated interiors retain
  /// their nodes, registrations and declared-child replay boundaries.
  package func installResolvedPresentation(_ resolved: ResolvedNode) -> ResolvedNode {
    var resolved = resolved
    resolved.children = resolved.children.map { child in
      child.viewNodeID == nil ? installResolvedPresentation(child) : child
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

  private func resolvedPreservingLayoutRealizedChildren(
    _ resolved: ResolvedNode,
    for node: ViewNode
  ) -> ResolvedNode {
    guard resolved.layoutRealizedContent != nil,
      resolved.children.isEmpty,
      !node.liveChildren.isEmpty
    else {
      return resolved
    }

    var preserved = resolved
    preserved.children = node.liveChildren.map { $0.snapshot() }
    return preserved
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

  package func recordReusedSubtree(
    _ subtree: ResolvedNode,
    invalidator: (any Invalidating)?,
    retained: Bool = false,
    memoExemption: Bool = false
  ) {
    let node = nodeForResolvedNode(subtree)
    #if DEBUG
      // Only inspect pending diagnostic owners, never walk a retained subtree.
      for owner in debugBodyChanges.storage.pending.keys {
        if let pendingNode = nodesByOwnerLifetimeID[owner],
          pendingNode.identity == node.identity
            || pendingNode.identity.isDescendant(of: node.identity)
        {
          debugBodyChanges.reused(owner)
        }
      }
    #endif
    node.prepareForFrame(currentFrameID)

    if node.wasVisitedThisFrame {
      return
    }
    frameOrder.append(node.viewNodeID)
    node.beginReuse(
      frameID: currentFrameID,
      invalidator: invalidator
    )
    let previousResolvedIdentity = node.resolvedIdentity
    if retained {
      // Retained subtree: this root passed reusableSnapshot's full disjointness
      // check (no identity or structural intersection with the frame's
      // invalidation), so every descendant is unchanged. Its committed snapshot
      // carries the whole subtree by value, and descendant presence
      // (`hasCommittedPresence`) and liveness (`liveIdentities`) both persist
      // across `beginFrame` — so we skip the O(subtree) descendant recursion and
      // refresh only this root. The root's children are unchanged, so
      // A retained snapshot already carries the unchanged descendants' runtime
      // node IDs. Commit it directly so runtime-ID stamping stays O(1) at the
      // retained root instead of walking the whole subtree again.
      node.applyRetainedSnapshot(subtree, viaMemoExemption: memoExemption)
      replaceCommittedValueAnchors(in: node.committed)
    } else {
      // Non-retained recursion: production resolve never reaches this branch
      // (both `reusableSnapshot` returns pass `retained: true`); the only
      // entry is `runFrame(applying:)`, used by tests and snapshot hosting.  The
      // runtime-ID stamping fast path relies on that reachability fact: a
      // previously stamped tree re-applied here after descendant pruning
      // would keep its dead stamps past the `nodeForResolvedNode` identity
      // fallback (the debug stamp-coherence assertion trips on that case).
      let childNodes = subtree.children.map { child -> ViewNode in
        recordReusedSubtree(
          child,
          invalidator: invalidator
        )
        return nodeForResolvedNode(child)
      }
      applyStructuralChildDiff(
        for: node,
        resolved: subtree
      )
      applyResolvedNode(
        node,
        resolved: subtree,
        children: childNodes
      )
    }
    let emitsOwnLifecycleEvents = nodeEmitsOwnLifecycleEvents(node)
    let didChangeResolvedIdentity = previousResolvedIdentity != node.resolvedIdentity

    if !node.wasPresentAtFrameStart {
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
    } else {
      if emitsOwnLifecycleEvents {
        appendStableTaskLifecycleEvents(
          for: node,
          previousResolvedIdentity: previousResolvedIdentity,
          didChangeResolvedIdentity: didChangeResolvedIdentity
        )
      }
      node.setLifecycleState(.alive)
    }
  }

  /// Emits the stable-arm task lifecycle events for a present node by applying
  /// the shared ``TaskLifecycleDiff`` policy to its previous vs current task
  /// descriptors. Shared by the recompute (`finishEvaluation`) and reuse
  /// (`recordReusedSubtree`) paths, which previously mirrored this policy
  /// inline.
  private func appendStableTaskLifecycleEvents(
    for node: ViewNode,
    previousResolvedIdentity: ResolvedIdentity,
    didChangeResolvedIdentity: Bool
  ) {
    let diff = TaskLifecycleDiff.between(
      previous: node.previousLifecycleMetadata.tasks,
      current: node.lifecycleMetadata.tasks,
      identityChanged: didChangeResolvedIdentity
    )
    for task in diff.cancels {
      appendTaskCancelEvent(
        viewNodeID: node.viewNodeID,
        identity: (diff.cancelsKeyToCurrentIdentity
          ? node.resolvedIdentity : previousResolvedIdentity).rawValue,
        task: task,
        isStructural: false
      )
    }
    for task in diff.starts {
      appendTaskStartEvent(
        identity: node.resolvedIdentity.rawValue,
        task: task
      )
    }
  }

  /// Diagnostic-only: records WHY retained reuse was denied for `identity` this
  /// frame, categorizing into suppressed / no-node / invalidated-empty / a
  /// `canReuse` sub-reason / invalidation-conflict. Inert unless the trace is on.
  /// Called from `resolveNode` on the recompute path.
  @MainActor
  package func recordReuseDenialIfTracing(
    for identity: Identity,
    suppressed: Bool,
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot,
    invalidatedIdentities: Set<Identity>
  ) {
    guard ReuseDenialTrace.isEnabled else {
      return
    }
    if suppressed {
      ReuseDenialTrace.record(.suppressed)
      ReuseDenialTrace.recordSuppressedIdentity(identity.path)
      return
    }
    guard let node = nodeIfExists(for: identity) else {
      ReuseDenialTrace.record(.noNode)
      ReuseDenialTrace.recordNoNodeIdentity(identity.path)
      return
    }
    if invalidatedIdentities.isEmpty {
      ReuseDenialTrace.record(.invalidatedEmpty)
      return
    }
    if let reason = node.canReuseDenialReason(
      frameID: currentFrameID,
      environment: environment,
      transaction: transaction
    ) {
      ReuseDenialTrace.record(reason)
      return
    }
    // canReuse would succeed, so the only remaining denial is an identity /
    // structural intersection with the invalidation set. Capture the invalidated
    // identities so the dirty ancestor blocking the background is visible.
    ReuseDenialTrace.record(.invalidationConflict)
    ReuseDenialTrace.recordConflictIdentity(identity.path)
    for invalidated in invalidatedIdentities {
      ReuseDenialTrace.recordInvalidatedIdentity(invalidated.path)
    }
  }

  package func reusableSnapshot(
    for identity: Identity,
    invalidatedIdentities: Set<Identity>,
    invalidationSummary: InvalidationSummary? = nil,
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot,
    allowsEmptyInvalidation: Bool = false,
    invalidator: (any Invalidating)?
  ) -> ResolvedNode? {
    guard let node = nodeIfExists(for: identity) else {
      return nil
    }
    // An empty invalidation set on a frame that still resolves means the
    // frame was forced for a reason OUTSIDE invalidation tracking, so
    // disjointness from the (empty) set proves nothing — deny reuse — UNLESS
    // the caller certifies that reason is fully named by a finite
    // retained-reuse suppression scope (focus/press runtime readers and the
    // old/new focus or press identities). The caller rejects suppressed identities before
    // consulting this gate, so a node reaching it with
    // `allowsEmptyInvalidation` is outside every named recompute cone and
    // the environment/transaction equality checks below are the remaining
    // (sufficient) freshness proof.
    guard !invalidatedIdentities.isEmpty || allowsEmptyInvalidation else {
      return nil
    }

    node.prepareForFrame(currentFrameID)

    guard
      node.canReuse(
        frameID: currentFrameID,
        environment: environment,
        transaction: transaction
      )
    else {
      return nil
    }

    let summary =
      invalidationSummary
      ?? wideInvalidationAncestry(for: invalidatedIdentities)?.summary
      ?? InvalidationSummary(invalidatedIdentities: invalidatedIdentities)
    let resolvedIdentity = node.resolvedIdentity.rawValue
    func intersects(_ summary: InvalidationSummary) -> Bool {
      summary.intersectsSubtree(at: identity)
        || (resolvedIdentity != identity && summary.intersectsSubtree(at: resolvedIdentity))
    }
    guard !structuralInvalidationIntersects(node, invalidatedIdentities: invalidatedIdentities)
    else { return nil }
    if intersects(summary) {
      // A caller may supply a conservative structural projection. Check exact
      // identity prefixes before denying a structurally disjoint candidate.
      if summary.directlyInvalidated == invalidatedIdentities { return nil }
      let exact =
        wideInvalidationAncestry(for: invalidatedIdentities)?.summary
        ?? InvalidationSummary(invalidatedIdentities: invalidatedIdentities)
      if intersects(exact) { return nil }
    }
    let snapshot = node.snapshot()
    recordReusedSubtree(
      snapshot,
      invalidator: invalidator,
      retained: true
    )
    return snapshot
  }

  /// Memoized-body reuse: the accept-branch the design centers on. Fires for a
  /// node that ``reusableSnapshot`` rejected *only* because it is a structural
  /// descendant of an invalidated ancestor (its own content is fresh) — when its
  /// freshly-presented view value is structurally equal to the value it was last
  /// resolved with, its read certificates cover its dependencies and are current,
  /// and it passes every non-dirty retained-reuse guard. Routes through
  /// the identical `snapshot()` + `recordReusedSubtree(retained:)` acceptance
  /// path as ``reusableSnapshot``, so all registration/lifecycle/island plumbing
  /// is preserved. Gated by the `Equatable`-only view-value capture — a node
  /// without a stashed ``ViewNode/memoViewValue`` has nothing to compare and
  /// bails at the first guard; the caller also gates on
  /// the focus/press retained-reuse suppression scope (as for ``reusableSnapshot``).
  package func memoizedReusableSnapshot(
    for identity: Identity,
    viewValue: Any,
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot,
    invalidatedIdentities: Set<Identity>,
    allowsEmptyInvalidation: Bool = false,
    uncoveredEnvironmentKeys: Set<ObjectIdentifier>,
    invalidator: (any Invalidating)?
  ) -> ResolvedNode? {
    guard let node = nodeIfExists(for: identity) else {
      return nil
    }
    // An empty invalidation set on a frame that still resolves means the
    // recompute was forced for a reason OUTSIDE invalidation tracking (a bare
    // re-render). A value-witnessing comparison still serves there — equality
    // of the actual input bytes proves the body's output unchanged (the
    // historical `Equatable`-tier behavior). A reference-identity plan does
    // NOT: it witnesses only the reference, and the referenced contents are
    // exactly the out-of-band channel a forced re-render exists to refresh —
    // deny those, unless the caller certifies the recompute reason is fully
    // named by a finite suppression scope.
    guard
      !invalidatedIdentities.isEmpty || allowsEmptyInvalidation
        || MemoComparisonPlanCache.mayServeUnderUncertifiedEmptyInvalidation(
          type(of: viewValue)
        )
    else {
      return nil
    }
    // No prior view value (first resolve, or feature was off last frame) ⇒
    // nothing to compare against.
    guard let priorViewValue = node.memoViewValue else {
      return nil
    }
    node.prepareForFrame(currentFrameID)
    guard
      !node.isDirty,
      !node.wasVisitedThisFrame,
      // A self-invalidated node must re-run; only nodes reached under a re-run
      // ancestor are memoization candidates.
      !invalidatedIdentities.contains(identity),
      // Environment is deliberately absent here and settled last, by
      // `environmentReuseVerdict` below: whole-snapshot equality is only one
      // of its outcomes.
      node.canMemoReuse(transaction: transaction),
      // Reads require current state/observation certificates, and no
      // environment read of a key excluded from the snapshot (focus/press).
      // Snapshot-covered environment reads are verified by the environment
      // verdict — either the whole snapshot compares equal, or every key that
      // differs is one no node in this subtree (this node included) reads —
      // so layout containers qualify: the boundaries where whole-subtree reuse
      // pays. Descendant read certificates are checked after view equality.
      node.hasNoMemoUncoveredDependencies(uncoveredEnvironmentKeys: uncoveredEnvironmentKeys)
    else {
      return nil
    }
    // Memo reuse exists precisely for nodes whose invalidated ANCESTOR
    // re-ran, so an ancestor-side invalidation match is expected and exempt —
    // but an invalidation INSIDE the served subtree is not: a descendant
    // reader re-runs through its own identity (`@Observable` mutation, focus
    // flip, `@State` write), and serving its ancestor wholesale would replay
    // the stale committed child. This is the descendant arm of retained
    // reuse's conflict scan; the `Equatable`-only gate rode without it because
    // opt-in boundaries are author-audited read-free, and the plan-widened
    // capture is not.
    guard
      !memoSubtreeHasInvalidation(
        node, identity: identity,
        invalidatedIdentities: invalidatedIdentities)
    else { return nil }
    // Plan-dispatched value compare: `Equatable` values keep their own `==`,
    // planned types (POD / field plans, built once per type at capture time)
    // compare without reflection, and an unplannable value is skipped rather
    // than reflected over — the reflective path costs more than the body
    // re-run it saves (the 06-17 A/B), so it stays diagnostic-only.
    let inputComparison = MemoValueComparator.compareForReuse(priorViewValue, viewValue)
    guard inputComparison == .equal else {
      #if DEBUG
        // Reuse's existing Equatable witness is evidence; byte inequality and
        // opaque/blocked comparisons are not. Never invoke equality again.
        if inputComparison == .changed, type(of: priorViewValue) == type(of: viewValue),
          priorViewValue is any Equatable
        {
          debugBodyChanges.note(
            .input(ObjectIdentifier(type(of: viewValue))), owner: node.ownerLifetimeID)
        }
      #endif
      return nil
    }
    guard memoSubtreeHasCurrentReadCertificates(node) else { return nil }
    // Environment settles last. Every conjunct above is a field test or a
    // bounded identity scan; the toleration's reader/writer scans walk index
    // entries, so deferring them to here means they run only for a node that
    // is otherwise ready to serve — and only when whole-snapshot equality has
    // already failed, which is exactly the population this narrowing exists
    // to rescue.
    switch environmentReuseVerdict(node: node, environment: environment) {
    case .denied:
      return nil
    case .equal:
      break
    case .tolerated(let changedKeys):
      // The serve is about to strand this subtree's captured evaluator
      // contexts on the prior values. Record what it owes before handing the
      // snapshot back.
      recordEnvironmentDrift(at: node, keys: changedKeys, from: environment)
    }
    let snapshot = node.snapshot()
    recordReusedSubtree(
      snapshot,
      invalidator: invalidator,
      retained: true,
      memoExemption: true
    )
    return snapshot
  }

  #if DEBUG
    /// Value-verified-slot soundness oracle: when memo reuse serves a
    /// subtree that value-blind retained-reuse suppression would have denied (a
    /// focus/press move's member cone, exempted through a value-verified
    /// slot), no node in that subtree may carry a recorded *wholesale*
    /// runtime-focus dependency (`focusedIdentity`/`pressedIdentity`
    /// environment keys): such a reader is unioned into every focus move's
    /// scope as a full member, which makes the reused root an
    /// ancestor-of-member — an unexemptable match that blocks the memo gate.
    /// Reaching this assert with such a dependency means the member union
    /// and the memo exemption disagree. Side-field sentinel reads are legal
    /// here: their output can only change when the moved identity is at or
    /// below the reader, and the moved identities' own cones are never
    /// exempted.
    package func debugAssertMemoReuseSubtreeFreeOfRuntimeFocusDependencies(
      _ resolved: ResolvedNode,
      uncoveredEnvironmentKeys: Set<ObjectIdentifier>
    ) {
      var stack = [resolved]
      while let next = stack.popLast() {
        if let node = nodeIfExists(for: next.identity) {
          assert(
            node.dependencies.environmentReads.isDisjoint(
              with: uncoveredEnvironmentKeys
            ),
            """
            memoized reuse under a focus/press suppression scope served a \
            subtree containing a wholesale runtime-focus reader at \
            \(next.identity.path); the reader should have been a scope member \
            blocking this reuse
            """
          )
        }
        stack.append(contentsOf: next.children)
      }
    }
  #endif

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
    invalidatedNodeIDs.removeAll(keepingCapacity: true)
    graphLocalDirtyNodeIDs.removeAll(keepingCapacity: true)
    stateMutationKeys.removeAll(keepingCapacity: true)
    stateMutationOwnerLifetimeIDsByKey.removeAll(keepingCapacity: true)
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

  /// F04 teardown-coherence oracle. Runs at the end of ``finalizeFrame`` —
  /// the single point where the committed root and the teardown barriers are
  /// all settled for the frame — on sampled probe frames. Checks both
  /// subtractive failure directions the frame pipeline previously never
  /// observed:
  ///
  /// 1. **Over-removal (stale alias):** any node the committed structure
  ///    walks whose ID the store maps to a DIFFERENT object. Removing a live
  ///    re-adopted node (the deleted churn sweep's demonstrated failure mode)
  ///    surfaces this way. Child entries whose ID left the store entirely are
  ///    expected — children arrays rewire lazily on the parent's next apply.
  /// 2. **Under-removal (leak):** every stored node must be anchored to the
  ///    committed root. An orphan strand that event-driven teardown missed
  ///    trips this — the invariant the F02 root fixes established when the
  ///    identity-space sweep was deleted.
  ///
  /// Anchoring is wider than children arrays: capture-hosted islands (scoped
  /// content payloads, portal attachments, lazy tab bodies, lazy viewport
  /// entries) are deliberately reachable from their host only through body
  /// resolution, so automatic resolve scopes record durable lifetime-relation
  /// edges instead of requiring a children slot. `visitedNodeIDs` is deliberately not
  /// consulted — it records frame-visitation for the registration
  /// fingerprint, not liveness (deferred hosts are stored and referenced
  /// without ever entering a finalized frame's order).
  ///
  /// The residual known at introduction (2026-07-02) — button styling-wrapper
  /// interiors (`ButtonBody/…/base`, `/overlay`, `/background`) stranded
  /// inside dismissed presentation-portal overlay entries — is CLOSED: the
  /// interiors under a value-only styling child are anchored to their
  /// evaluated parent with hosted-detached edges
  /// (`recordValueOnlyChildInteriorAnchors`), and the hosted-root teardown
  /// spares a visited root only while an anchor outside the removal cascade
  /// survives. `FrameworkStressTests` pins the zero-count
  /// ("portal overlay button chrome leaves no teardown-coherence orphans").
  private func teardownCoherenceViolation()
    -> (isOverRemoval: Bool, detail: String, unreachableCount: Int)?
  {
    guard let snapshot = lifetimeReachabilitySnapshot() else {
      return nil
    }
    if let staleAliasDetail = snapshot.staleAliasDetail {
      return (isOverRemoval: true, detail: staleAliasDetail, unreachableCount: 0)
    }

    let unreachableIDs = nodesByNodeID.keys.filter {
      snapshot.unreachableNodeIDs.contains($0)
    }
    guard unreachableIDs.isEmpty else {
      let samples = unreachableIDs.prefix(4).map { nodeID in
        let path = nodesByNodeID[nodeID]?.identity.path ?? "?"
        let forensics = teardownCoherenceAnchorForensics(for: nodeID)
        return "\(nodeID) at \(path) [\(forensics)]"
      }
      return (
        isOverRemoval: false,
        detail: """
        teardown coherence: \(unreachableIDs.count) stored node(s) \
        unreachable from the committed root: \(samples.joined(separator: ", "))
        """,
        unreachableCount: unreachableIDs.count
      )
    }
    return nil
  }

  /// Instance-scoped census read for tests: the process-global probe
  /// counters (`SoundnessProbeConfiguration`) interleave across parallel
  /// test suites, so a per-graph zero-strand assertion must run the census
  /// against THIS graph directly instead of diffing the globals.
  package func debugLifetimeReachabilitySnapshot()
    -> LifetimeReachabilitySnapshot?
  {
    lifetimeReachabilitySnapshot()
  }

  package func debugTeardownCoherenceViolation()
    -> (isOverRemoval: Bool, detail: String, unreachableCount: Int)?
  {
    teardownCoherenceViolation()
  }

  /// Anchor forensics for one census orphan: which lifetime anchor broke.
  /// Cheap to build and only reached on a violation, where the detail is the
  /// entire diagnostic surface.
  private func teardownCoherenceAnchorForensics(for nodeID: ViewNodeID) -> String {
    guard let node = nodesByNodeID[nodeID] else {
      return "gone"
    }
    var parts: [String] = []
    parts.append("anchors=\(lifetimeAnchors.anchors(for: nodeID))")
    if var context = lifetimeReachabilityContext() {
      context.liveEntityHomeByIdentity = [:]
      parts.append(
        "chain=\(String(describing: lifetimeAnchors.anchorChain(to: nodeID, context: context)))"
      )
    }
    if let parent = node.parent {
      let stored = nodesByNodeID[parent.viewNodeID]
      parts.append(
        "parent=\(parent.viewNodeID)/\(stored == nil ? "unstored" : (stored === parent ? "stored" : "aliased"))"
      )
    } else {
      parts.append("parent=nil")
    }
    if let host = node.evaluationHost {
      let stored = nodesByNodeID[host.viewNodeID]
      parts.append(
        "evalHost=\(host.viewNodeID)/\(stored == nil ? "unstored" : (stored === host ? "stored" : "aliased"))"
      )
    } else {
      parts.append("evalHost=nil")
    }
    let hostingAnchors = lifetimeAnchors.anchors(for: nodeID).compactMap { anchor -> ViewNodeID? in
      guard case .hostedDetached(let hostID) = anchor else {
        return nil
      }
      return hostID
    }
    if hostingAnchors.isEmpty {
      parts.append("hosted=none")
    } else {
      let hosts = hostingAnchors.map { hostID in
        "\(hostID)/\(nodesByNodeID[hostID] == nil ? "unstored" : "stored")"
      }
      parts.append("hosted=\(hosts.joined(separator: "+"))")
    }
    parts.append("lifecycle=\(node.lifecycleState)")
    return parts.joined(separator: " ")
  }

  /// The resolved tree of the root: the tree that the render engine consumes.
  /// A fresh committed subtree is served as it is, and a stale ancestor is
  /// rebuilt from its children.
  package func resolvedTree() -> ResolvedNode {
    guard let root else {
      fatalError("View graph has no root snapshot.")
    }
    return root.snapshot()
  }

  /// The root's committed value as-is (no rebuild), for read-only oracles
  /// that must observe exactly what the frame committed. `nil` before the
  /// first frame resolves a root.
  package func committedRootSnapshotIfAvailable() -> ResolvedNode? {
    root?.committed
  }

  /// Makes the node at `rootIdentity` the root, then returns its resolved tree.
  package func resolvedTree(
    rootIdentity: Identity
  ) -> ResolvedNode {
    guard let root = nodeIfExists(for: rootIdentity) else {
      fatalError("View graph has no node for root identity \(rootIdentity).")
    }
    self.root = root
    return root.snapshot()
  }

  package func dependencies(
    for identity: Identity
  ) -> DependencySet? {
    nodeIfExists(for: identity)?.dependencies
  }

  package func stateDependentIdentities(
    for key: GraphStateSlotKey
  ) -> Set<Identity> {
    Set(
      (stateSlotDependents[key] ?? []).compactMap { ownerLifetimeID in
        guard let node = nodesByOwnerLifetimeID[ownerLifetimeID] else {
          return nil
        }
        return stateReaderIdentity(of: node)
      }
    )
  }

  /// The identity a state write names for `node` as a reader: the identity
  /// the node is indexed at, which a flattening commit re-keys to the node's
  /// output (a body-root conditional's branch).
  package func stateReaderIdentity(of node: ViewNode) -> Identity {
    (identityByNodeID[node.viewNodeID] ?? node.resolvedIdentity).rawValue
  }

  package func environmentDependentIdentities(
    for key: ObjectIdentifier
  ) -> Set<Identity> {
    identities(for: environmentDependents[key] ?? [])
  }

  package func observableDependentIdentities(
    for key: ObjectIdentifier
  ) -> Set<Identity> {
    identities(for: observableDependents[key] ?? [])
  }

  package func visitedIdentitySnapshot() -> Set<Identity> {
    identities(for: visitedNodeIDs)
  }

  package func visitedNodeIDSnapshot() -> Set<ViewNodeID> {
    visitedNodeIDs
  }

  package func restoreRuntimeRegistrations(
    for resolved: ResolvedNode,
    into registrations: RuntimeRegistrationSet
  ) {
    ViewGraphRuntimeRegistrationRestorer.restoreResolvedSubtree(
      resolved,
      into: registrations,
      nodesByNodeID: nodesByNodeID,
      nodeIDsByStructuralPath: nodeIDsByStructuralPath
    )
  }

  /// See ``ViewGraphRuntimeRegistrationRestorer/actionRegistrationIdentities(in:nodesByNodeID:nodeIDsByStructuralPath:)``.
  package func actionRegistrationIdentities(
    inReusedSubtree resolved: ResolvedNode
  ) -> [Identity] {
    ViewGraphRuntimeRegistrationRestorer.actionRegistrationIdentities(
      in: resolved,
      nodesByNodeID: nodesByNodeID,
      nodeIDsByStructuralPath: nodeIDsByStructuralPath
    )
  }

  /// Runs the publication path's node-axis teardown against this graph's
  /// records — see
  /// ``RuntimeRegistrationSet/removeUnjustifiedRegistrations(_:)``. A node
  /// that has left the graph resolves to nil, which withdraws everything it
  /// owned.
  package func removeUnjustifiedRuntimeRegistrations(
    from registrations: RuntimeRegistrationSet
  ) {
    registrations.removeUnjustifiedRegistrations { viewNodeID in
      guard visitedNodeIDs.contains(viewNodeID) else {
        return nil
      }
      return nodesByNodeID[viewNodeID]?.registeredHandlers
    }
  }

  package func restoreCurrentFrameRuntimeRegistrations(
    into registrations: RuntimeRegistrationSet
  ) {
    ViewGraphRuntimeRegistrationRestorer.restoreLiveIdentities(
      visitedNodeIDs,
      into: registrations,
      nodesByNodeID: nodesByNodeID
    )
  }

  package var runtimeRegistrationVisitedNodeCount: Int {
    visitedNodeIDs.count
  }

  package func runtimeRegistrationPublicationDeltaForCurrentFrame()
    -> (delta: RuntimeRegistrationPublicationDelta, current: RuntimeRegistrationGraphFingerprint)?
  {
    let current = currentRuntimeRegistrationFingerprint()
    guard let committedRuntimeRegistrationFingerprint else {
      return nil
    }
    return (committedRuntimeRegistrationFingerprint.publicationDelta(to: current), current)
  }

  package func runtimeRegistrationTargetMatches(
    _ targetIdentity: RuntimeRegistrationTargetIdentity
  ) -> Bool {
    committedRuntimeRegistrationTargetIdentity == targetIdentity
  }

  package func recordCommittedRuntimeRegistrationTarget(
    _ targetIdentity: RuntimeRegistrationTargetIdentity
  ) {
    committedRuntimeRegistrationTargetIdentity = targetIdentity
  }

  /// Records the committed fingerprint. The `.all` commit branch already builds
  /// the current fingerprint to compute its publication delta; pass it back here
  /// to avoid rebuilding the full O(visitedNodeIDs) fingerprint a second time on the
  /// same frame. The `.all` ops between delta and record mutate only the live
  /// registration set, never the fingerprint's node sources, so the precomputed
  /// value is byte-identical to a rebuild. Other branches pass `nil` and rebuild.
  package func recordCommittedRuntimeRegistrationFingerprint(
    _ precomputed: RuntimeRegistrationGraphFingerprint? = nil
  ) {
    committedRuntimeRegistrationFingerprint = precomputed ?? currentRuntimeRegistrationFingerprint()
  }

  /// The `.unchanged`-publication commit record: nothing was re-evaluated
  /// this frame, so no node's registrations mutated and no node entered or
  /// left the live set — the previously committed fingerprint is still
  /// byte-accurate. Keeping it skips the full O(visitedNodeIDs) rebuild that
  /// `.unchanged` commits used to pay every frame (F63). The DEBUG recompute
  /// pins that premise; the first frame (no committed fingerprint yet) still
  /// rebuilds.
  package func recordCommittedRuntimeRegistrationFingerprintForUnchangedFrame() {
    guard committedRuntimeRegistrationFingerprint != nil else {
      recordCommittedRuntimeRegistrationFingerprint()
      return
    }
    #if DEBUG
      assert(
        committedRuntimeRegistrationFingerprint == currentRuntimeRegistrationFingerprint(),
        """
        an .unchanged-publication frame changed the runtime-registration \
        fingerprint — a registration mutated or a node entered/left the live \
        set without recording a publication
        """
      )
    #endif
  }

  package func runtimeRegistrationDeltaRequiresFullPublication(
    _ delta: RuntimeRegistrationPublicationDelta
  ) -> Bool {
    runtimeRegistrationRootsRequireFullPublication(delta.removalRoots)
  }

  /// A publication rooted at the graph root (the portal host — an
  /// invalidation frame whose frontier collapses to the root publishes
  /// `.subtrees([portalRoot])`) covers every live node STRUCTURALLY, but the
  /// scoped reset/restore machinery matches IDENTITY prefixes — and
  /// capture-hosted island identities (a lazy tab payload's interiors) live
  /// in the authored identity space, which does not descend from the
  /// portal-host identity. A root-rooted scoped publication therefore both
  /// dropped island registrations an earlier narrow frame's reset had removed
  /// (dead controls: live=0/rebuilt=1) and failed to clear stale
  /// identity-space entries (live=1/rebuilt=0). Such roots must not take the
  /// identity-prefix scoped restore: `.subtrees` commits route them onto the
  /// fingerprint-delta body (whose roots are per-entry identities and thus
  /// island-safe), and a *delta* containing such roots takes the full
  /// reset-and-rebuild publication.
  package func runtimeRegistrationRootsRequireFullPublication(
    _ roots: [Identity]
  ) -> Bool {
    guard let root else {
      return true
    }
    return roots.contains { changedRoot in
      changedRoot == root.identity || changedRoot == root.resolvedIdentity.rawValue
    }
  }

  private func currentRuntimeRegistrationFingerprint()
    -> RuntimeRegistrationGraphFingerprint
  {
    RuntimeRegistrationGraphFingerprint(
      entriesByNodeID: Dictionary(
        uniqueKeysWithValues: visitedNodeIDs.compactMap { viewNodeID in
          guard
            let entry = nodesByNodeID[viewNodeID]?
              .runtimeRegistrationFingerprintEntry()
          else {
            return nil
          }
          return (viewNodeID, entry)
        }
      )
    )
  }

  /// Scoped counterpart to ``restoreCurrentFrameRuntimeRegistrations``: restores
  /// runtime registrations for ONLY the live subtrees rooted at `roots`. Used on
  /// `.subtrees` (and scoped `.all`) publication frames, where the preceding
  /// `removeSubtrees(rootedAt:)` cleared exactly these subtrees and untouched
  /// subtrees' registrations remain valid in place — so re-publishing the whole
  /// tree (the former behavior) is redundant O(tree) work.
  ///
  /// The restore is a **union** of three coverages:
  ///
  /// 1. Each root's live ViewNode subtree (the original behavior). This reaches
  ///    nodes through the live tree — including registrations whose effective
  ///    scope identity was re-rooted away from `roots` (e.g. `.keyCommand`
  ///    scopes) — and keeps the scoped restore byte-identical to a full rebuild
  ///    when no seam is present.
  /// 2. Plus live nodes selected by **identity prefix** that the ViewNode walk
  ///    cannot reach across capture-host island seams (lazy tab bodies,
  ///    presentation-portal attachments, `.id`-re-rooted subtrees, lazy viewport
  ///    entries). `removeSubtrees(rootedAt:)` clears those by identity prefix,
  ///    so without this a seam-hosted node's registrations — e.g. a lazy tab's
  ///    button action handler — were removed but never restored, leaving the
  ///    control dead until the next full publication.
  /// 3. Plus the recording owners of pointer/hover routes selected by those
  ///    prefixes. A style wrapper's synthetic resolved identity can select a
  ///    route recorded by an ancestor outside the wrapper's subtree.
  package func restoreRuntimeRegistrationSubtrees(
    rootedAt roots: [Identity],
    into registrations: RuntimeRegistrationSet
  ) {
    guard !roots.isEmpty else {
      return
    }
    ViewGraphRuntimeRegistrationRestorer.restoreLiveIdentities(
      runtimeRegistrationSubtreeNodeIDs(rootedAt: roots),
      into: registrations,
      nodesByNodeID: nodesByNodeID
    )
  }

  /// The live nodes a scoped publication covers for `roots`: each root's
  /// ViewNode subtree, plus every live node selected by identity or pointer
  /// owner prefix that the walk cannot reach. Shared by reset-root computation
  /// and restoration so both select the same node set by construction.
  private func runtimeRegistrationSubtreeNodeIDs(
    rootedAt roots: [Identity]
  ) -> Set<ViewNodeID> {
    var nodeIDs: Set<ViewNodeID> = []
    for root in roots {
      guard let node = nodeIfExists(for: root) else {
        continue
      }
      collectRuntimeRegistrationSubtreeNodeIDs(node, into: &nodeIDs)
    }
    for nodeID in visitedNodeIDs where !nodeIDs.contains(nodeID) {
      guard let node = nodesByNodeID[nodeID] else {
        continue
      }
      // Match the node's resolved identity as well as its structural identity:
      // stacked modifier levels at one `.id`-replaced identity keep their
      // registrations on sibling evaluation nodes whose STRUCTURAL identities
      // sit outside the frontier root even when the root covers the resolved
      // identity they registered under. The scoped reset removed those
      // registrations by identity prefix, so missing such a sibling here would
      // drop its stacked handler until the next full publication.
      let identity = node.identity
      let resolvedIdentity = node.resolvedIdentity.rawValue
      if roots.contains(where: { root in
        identity == root || identity.isDescendant(of: root)
          || resolvedIdentity == root || resolvedIdentity.isDescendant(of: root)
      })
        || node.hasPointerRegistrationOwner(matchingAnySubtreeRoot: roots)
      {
        // A style route wrapper resolves to a synthetic pointer identity
        // whose handlers belong to an ancestor control. Reset-root expansion
        // includes that route, so restoration must include its recording
        // owner too. The fixed-point reset then covers the owner's other
        // registrations before they are restored together.
        nodeIDs.insert(nodeID)
      }
    }
    return nodeIDs
  }

  /// The identity prefixes a scoped `.subtrees` reset must clear so that it
  /// covers exactly the nodes the paired restore
  /// (`restoreRuntimeRegistrationSubtrees`) republishes.
  ///
  /// The restore walks each root's ViewNode subtree, but the reset selects
  /// registration KEYS by identity prefix — and beneath an exact-`.id` host
  /// the two identity spaces part ways: the host's structural identity is the
  /// frontier root while its descendants extend its RESOLVED identity (the
  /// `.id` value), which is the prefix every registration they record is
  /// keyed under. A reset by the structural prefix alone cleared nothing
  /// there, so the restore republished the surviving entries on top of
  /// themselves: a `prefersDefaultFocus` candidate under a replaced `.id`
  /// owner was published twice on every selective frame rooted at the owner
  /// (org task T173). Collect every re-root boundary in the cover so the reset
  /// and the restore agree on the same node set.
  ///
  /// The cover is the restore's own selection
  /// (`runtimeRegistrationSubtreeNodeIDs`): the ViewNode walk PLUS the live
  /// nodes selected by identity prefix, which the walk cannot reach across a
  /// capture-host seam. A cover taken from the walk alone missed exactly those
  /// nodes — an `AnyView` payload's exact-`.id` control is hosted out-of-band,
  /// so its re-rooted identity never joined the reset roots while the restore
  /// still selected it by structural prefix, and every key beneath the control
  /// (its own pointer handler, a `Stepper`'s buttons, a `Slider`'s track, a
  /// `Picker`'s options) survived the reset to be published a second time on
  /// every selective key-press frame (org task T173). Each re-root boundary
  /// added can select further nodes by prefix, so iterate to the fixed point.
  package func runtimeRegistrationResetRoots(
    for roots: [Identity]
  ) -> [Identity] {
    var resetRoots = roots
    var coveredNodeIDs: Set<ViewNodeID> = []
    while true {
      let added = runtimeRegistrationSubtreeNodeIDs(rootedAt: resetRoots)
        .subtracting(coveredNodeIDs)
      guard !added.isEmpty else {
        return resetRoots
      }
      coveredNodeIDs.formUnion(added)
      for nodeID in added.sorted() {
        guard let node = nodesByNodeID[nodeID] else {
          continue
        }
        for identity in [node.identity, node.resolvedIdentity.rawValue]
        where !resetRoots.contains(where: { identity == $0 || identity.isDescendant(of: $0) }) {
          resetRoots.append(identity)
        }
      }
    }
  }

  private func collectRuntimeRegistrationSubtreeNodeIDs(
    _ node: ViewNode,
    into nodeIDs: inout Set<ViewNodeID>
  ) {
    guard nodeIDs.insert(node.viewNodeID).inserted else {
      return
    }
    for child in node.liveChildren {
      collectRuntimeRegistrationSubtreeNodeIDs(child, into: &nodeIDs)
    }
  }

  package func runtimeRegistrationSubtreeNodeCount(
    rootedAt roots: [Identity]
  ) -> Int {
    var traversedNodes: Set<ObjectIdentifier> = []
    var count = 0
    for root in roots {
      guard let node = nodeIfExists(for: root) else {
        continue
      }
      count += runtimeRegistrationSubtreeNodeCount(
        node,
        traversedNodes: &traversedNodes
      )
    }
    return count
  }

  /// Returns whether the ViewNode cover rooted at `roots` reaches at least
  /// `threshold` nodes. Stops walking as soon as the threshold is met, so a
  /// narrow cover costs O(cover) and a wide cover costs O(threshold).
  package func runtimeRegistrationSubtreeCoverReaches(
    _ threshold: Int,
    rootedAt roots: [Identity]
  ) -> Bool {
    guard threshold > 0 else {
      return true
    }
    var traversedNodes: Set<ObjectIdentifier> = []
    var remaining = threshold
    for root in roots {
      guard let node = nodeIfExists(for: root) else {
        continue
      }
      if runtimeRegistrationSubtreeCoverConsumes(
        node,
        remaining: &remaining,
        traversedNodes: &traversedNodes
      ) {
        return true
      }
    }
    return false
  }

  private func runtimeRegistrationSubtreeCoverConsumes(
    _ node: ViewNode,
    remaining: inout Int,
    traversedNodes: inout Set<ObjectIdentifier>
  ) -> Bool {
    guard traversedNodes.insert(ObjectIdentifier(node)).inserted else {
      return false
    }
    remaining -= 1
    if remaining <= 0 {
      return true
    }
    for child in node.liveChildren {
      if runtimeRegistrationSubtreeCoverConsumes(
        child,
        remaining: &remaining,
        traversedNodes: &traversedNodes
      ) {
        return true
      }
    }
    return false
  }

  /// Republishes low-volume effect registries from every live effect-owning
  /// node, regardless of the frame's runtime-registration publication scope.
  /// Scoped (`.subtrees`) publication restores registrations by walking each
  /// frontier root's ViewNode subtree, which cannot cross capture-host island
  /// seams (scoped content payloads, presentation-portal attachments,
  /// `.id`-re-rooted subtrees, lazy viewport entries) or intentionally reused
  /// stable subtrees. Lifecycle, task, and preference-observation effects for
  /// such nodes would otherwise reach the runtime without matching live
  /// registrations.
  ///
  /// The walk iterates `effectRegistrationOwnerNodeIDs` — a maintained
  /// superset of the nodes whose handlers hold an effect family — instead of
  /// every live node (F148): effect owners are a handful while live trees are
  /// hundreds of nodes. The live-set membership gate and the per-node
  /// `hasEffectRegistrations` guard inside `restoreOwnEffectRegistrations`
  /// keep the restored content identical to the historical every-live-node
  /// walk by construction (superset entries restore nothing).
  package func republishAllEffectRegistrations(
    into registrations: RuntimeRegistrationSet
  ) {
    registrations.lifecycleRegistry?.reset()
    registrations.taskRegistry?.reset()
    registrations.preferenceObservationRegistry?.reset()
    for nodeID in effectRegistrationOwnerNodeIDs where visitedNodeIDs.contains(nodeID) {
      nodesByNodeID[nodeID]?.restoreOwnEffectRegistrations(into: registrations)
    }
  }

  /// Records that `viewNodeID`'s node holds (or just adopted) an
  /// effect-family registration. Called from every `ViewNode` effect record
  /// path and from registration adoption; entries leave the set only when the
  /// node leaves `nodesByNodeID`, so the set stays a superset of the true
  /// effect owners across capture-session resets and checkpoint rollbacks.
  package func noteEffectRegistrationOwner(_ viewNodeID: ViewNodeID) {
    effectRegistrationOwnerNodeIDs.insert(viewNodeID)
  }

  private func runtimeRegistrationSubtreeNodeCount(
    _ node: ViewNode,
    traversedNodes: inout Set<ObjectIdentifier>
  ) -> Int {
    guard traversedNodes.insert(ObjectIdentifier(node)).inserted else {
      return 0
    }
    var count = 1
    for child in node.liveChildren {
      count += runtimeRegistrationSubtreeNodeCount(child, traversedNodes: &traversedNodes)
    }
    return count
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

  private func nodeEmitsOwnLifecycleEvents(
    _ node: ViewNode
  ) -> Bool {
    let ownerNodeID = lifecycleEvaluationOwnersByNodeID[node.viewNodeID]
    return ViewGraphLifecycleEventCollector.nodeEmitsOwnLifecycleEvents(
      node,
      ownerNodeID: ownerNodeID,
      ownerExists: ownerNodeID.map { nodesByNodeID[$0] != nil } ?? false
    )
  }

  func appendTaskCancelEvent(
    viewNodeID: ViewNodeID,
    identity: Identity,
    task: TaskDescriptor,
    isStructural: Bool
  ) {
    ViewGraphLifecycleEventCollector.appendTaskCancelEvent(
      viewNodeID: viewNodeID,
      identity: identity,
      task: task,
      isStructural: isStructural,
      buffers: &eventBuffers
    )
  }

  private func appendTaskStartEvent(
    identity: Identity,
    task: TaskDescriptor
  ) {
    ViewGraphLifecycleEventCollector.appendTaskStartEvent(
      viewNodeID: viewNodeID(for: identity),
      identity: identity,
      task: task,
      stableTaskStartEvents: &stableTaskStartEvents
    )
  }

  /// Resolve wide sets once. Watch the exact lexical mappings and graph links
  /// used to build the index, including misses before a nearest-live remap.
  private func wideInvalidationAncestry(for identities: Set<Identity>) -> InvalidationAncestry? {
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

  func setIndexedNode(_ nodeID: ViewNodeID?, for identity: Identity) {
    if dirtyState.invalidationAncestry?.watchedIdentities.contains(identity) == true,
      nodeIDByIdentity[identity] != nodeID
    {
      dirtyState.invalidationAncestry = nil
    }
    index.nodeIDByIdentity[identity] = nodeID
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

  package func memoSubtreeHasCurrentReadCertificates(_ root: ViewNode) -> Bool {
    var pending = [root]
    var values = [root.committed]
    var visited: Set<ViewNodeID> = []
    // Committed-value islands need not be ordinary graph children.
    while let value = values.popLast() {
      if let id = value.viewNodeID, let node = nodesByNodeID[id] { pending.append(node) }
      values.append(contentsOf: value.children)
    }
    while let node = pending.popLast() {
      guard visited.insert(node.viewNodeID).inserted else { continue }
      guard node.hasCurrentMemoReadCertificates else { return false }
      pending.append(contentsOf: node.liveChildren)
    }
    return true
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

  private func unmappedInvalidatedIdentities(
    _ invalidatedIdentities: Set<Identity>
  ) -> [Identity] {
    invalidatedIdentities
      .filter { viewNodeID(for: $0) == nil }
      .sorted()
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
  private func nearestLiveAncestorNodeID(for identity: Identity) -> ViewNodeID? {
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

  /// Whether a runtime-focus side-field reader on the root path TO
  /// `identity` (self-inclusive) is AFFECTED by a focus/press move onto or
  /// off `identity`. The run loop's focus/press scope legs and the tracker's
  /// move-notification filter use this: framework controls compare the
  /// side-fields against identities at or below themselves, so a focus move
  /// onto `identity` can only change the output of readers on its root path
  /// — an identity whose path carries no affected reader needs no recompute
  /// cone at all (a chrome-only member).
  ///
  /// Two reader classes, distinguished by sentinel key:
  /// - `broadKey` readers recorded a plain side-field read; any move on
  ///   their path affects them.
  /// - `targetScopedKey` readers declared the exact identities they compare
  ///   against (`DependencySet.focusComparisonTargets`); they are affected
  ///   only when the moved identity is among their targets — a sheet's
  ///   `ScrollView` compares exclusively against itself and its synthetic
  ///   indicator identities, so a move onto an unrelated content descendant
  ///   leaves its output byte-identical and must not block that
  ///   descendant's demotion.
  ///
  /// Containment-bake and wrapper readers are outside this reasoning by
  /// construction: they record the wholesale-union `FocusedIdentityKey`
  /// dependency instead.
  package func hasRuntimeFocusReaderOnPath(
    affecting identity: Identity,
    broadKey: ObjectIdentifier,
    targetScopedKey: ObjectIdentifier
  ) -> Bool {
    let broadDependents = environmentDependents[broadKey] ?? []
    let targetScopedDependents = environmentDependents[targetScopedKey] ?? []
    guard !broadDependents.isEmpty || !targetScopedDependents.isEmpty else {
      return false
    }
    var current: Identity? = identity
    while let prefix = current {
      if let viewNodeID = viewNodeID(for: prefix) {
        if broadDependents.contains(viewNodeID) {
          if ReuseDenialTrace.isEnabled {
            ReuseDenialTrace.recordSuppressionScopeDescription(
              "focus-reader-path(reader=\(prefix.path))"
            )
          }
          return true
        }
        if targetScopedDependents.contains(viewNodeID),
          let node = nodeIfExists(for: prefix),
          node.dependencies.focusComparisonTargets.contains(identity)
        {
          if ReuseDenialTrace.isEnabled {
            ReuseDenialTrace.recordSuppressionScopeDescription(
              "focus-reader-path(target-reader=\(prefix.path))"
            )
          }
          return true
        }
      }
      current = prefix.parent
    }
    return false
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

  private func dirtyPlanBaseDiagnostics(
    invalidatedIdentities: Set<Identity>,
    unmappedIdentities: [Identity]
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
        droppedInvalidatedIdentityCount: unmappedIdentities.count - remappedCount
      )
    }
  }

  private func applyStructuralChildDiff(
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
      // Parent-authored presentation can move an immediate child below a new
      // wrapper. Preserve every live owner reachable through the arriving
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

  private func reindexDependencies(
    for node: ViewNode,
    previous: DependencySet
  ) {
    ViewGraphDependencyIndex.reindex(
      viewNodeID: node.viewNodeID,
      ownerLifetimeID: node.ownerLifetimeID,
      previous: previous,
      current: node.dependencies,
      index: &dependencyIndex
    )
  }

  func removeDependencyEdges(
    for node: ViewNode
  ) {
    ViewGraphDependencyIndex.remove(
      viewNodeID: node.viewNodeID,
      ownerLifetimeID: node.ownerLifetimeID,
      dependencies: node.dependencies,
      index: &dependencyIndex
    )
  }

  private func frameLifecycleEventPlan(
    resolved: ResolvedNode,
    placed: ViewportVisibilitySummary?
  ) -> ViewGraphFrameLifecycleEventPlan {
    ViewGraphLifecycleEventCollector.frameLifecycleEventPlan(
      resolved: resolved,
      placed: placed,
      nodesByNodeID: nodesByNodeID,
      nodeIDByIdentity: nodeIDByIdentity,
      frameOrder: frameOrder,
      viewportLifecycleNodesByKey: viewportLifecycleNodesByKey,
      viewportLifecycleOrder: viewportLifecycleOrder,
      stableTaskCancelEvents: stableTaskCancelEvents,
      stableTaskStartEvents: stableTaskStartEvents,
      structuralAppearEvents: structuralAppearEvents,
      structuralTaskCancelEvents: structuralTaskCancelEvents,
      structuralDisappearEvents: structuralDisappearEvents
    )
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
