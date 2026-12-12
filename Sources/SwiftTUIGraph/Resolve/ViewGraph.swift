// The checkpoints and the stored state of `ViewGraph`, and the start of a frame.
// Each other part is an extension in a file of its own. In reading order, the
// files named `ViewGraph+<part>.swift` are NodeLookup, Apply, Dependencies,
// ChangeObservation, SignatureCache, Invalidation,
// PresentationPortalInvalidation, FocusIndicatorSlots, StateMutations,
// DirtyEvaluation, Evaluation, Reuse, LifecycleEvents, FinalizeFrame,
// TeardownCoherence and RuntimeRegistrations.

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

@MainActor
package final class ViewGraph {
  // CHECKPOINT TOTALITY CONTRACT (audit finding F4):
  // The mutable graph state is grouped into the value-typed field groups in
  // ViewGraph+FieldGroups.swift. Every field of every group MUST appear in
  // ViewGraph.Checkpoint and DebugTotalStateSnapshot. The source-level
  // ViewGraphCheckpointTotalityTests guard fails when a new field escapes
  // checkpoint coverage. makeCheckpoint/restoreCheckpoint move whole groups,
  // so the groups carry the totality contract by construction.
  package internal(set) var root: ViewNode?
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

  // Cohesive field groups (see ViewGraph+FieldGroups.swift). Every original field
  // is forwarded by a computed accessor below, so reconciliation logic
  // is unchanged while makeCheckpoint/restoreCheckpoint move whole groups.
  // Unlike ViewNode's groups these carry no mutation observers: graph fields
  // are restored unconditionally (whole-group COW assignments, measured ~free),
  // so nothing consumes a graph-side mutation signal — per-node staleness is
  // what the generation counters track.
  private(set) var index: GraphIndex
  private var rootEvaluation: RootEvaluation
  private var viewportLifecycle: ViewportLifecycleState
  var eventBuffers: LifecycleEventBuffers
  var dirtyState: DirtyState
  private var lifecycleEvaluation: LifecycleEvaluationOwnership
  private var taskDescriptors: TaskDescriptorState
  var dependencyIndex: DependencyIndex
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

  /// Monotonic allocator for node IDs. Deliberately not checkpointed:
  /// restoring an older graph state restores that state's nodes with the IDs
  /// they have, while the allocator continues forward. The ID of a discarded
  /// node is therefore never issued again, and an ID that outlives its node
  /// finds no node rather than another one.
  private var nextViewNodeIDRawValue: UInt64 = 0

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

  func issueViewNodeID() -> ViewNodeID {
    precondition(nextViewNodeIDRawValue < .max, "ViewNodeID exhausted")
    nextViewNodeIDRawValue += 1
    return ViewNodeID(rawValue: nextViewNodeIDRawValue)
  }

  var nodesByNodeID: [ViewNodeID: ViewNode] {
    get { index.nodesByNodeID }
    set { index.nodesByNodeID = newValue }
    _modify { yield &index.nodesByNodeID }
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
  var rootEvaluator: (@MainActor () -> Void)? {
    get { rootEvaluation.rootEvaluator }
    set { rootEvaluation.rootEvaluator = newValue }
    _modify { yield &rootEvaluation.rootEvaluator }
  }
  var evaluationRootIdentity: Identity? {
    get { rootEvaluation.evaluationRootIdentity }
    set { rootEvaluation.evaluationRootIdentity = newValue }
    _modify { yield &rootEvaluation.evaluationRootIdentity }
  }
  var viewportLifecycleNodesByKey: [ViewportLifecycleKey: LifecycleStateNode] {
    get { viewportLifecycle.viewportLifecycleNodesByKey }
    set { viewportLifecycle.viewportLifecycleNodesByKey = newValue }
    _modify { yield &viewportLifecycle.viewportLifecycleNodesByKey }
  }
  var viewportLifecycleOrder: [ViewportLifecycleKey] {
    get { viewportLifecycle.viewportLifecycleOrder }
    set { viewportLifecycle.viewportLifecycleOrder = newValue }
    _modify { yield &viewportLifecycle.viewportLifecycleOrder }
  }
  var frameOrder: [ViewNodeID] {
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
  private(set) var stableTaskCancelEvents: [LifecycleCommitEntry] {
    get { eventBuffers.stableTaskCancelEvents }
    set { eventBuffers.stableTaskCancelEvents = newValue }
    _modify { yield &eventBuffers.stableTaskCancelEvents }
  }
  var stableTaskStartEvents: [LifecycleCommitEntry] {
    get { eventBuffers.stableTaskStartEvents }
    set { eventBuffers.stableTaskStartEvents = newValue }
    _modify { yield &eventBuffers.stableTaskStartEvents }
  }
  var structuralAppearEvents: [LifecycleCommitEntry] {
    get { eventBuffers.structuralAppearEvents }
    set { eventBuffers.structuralAppearEvents = newValue }
    _modify { yield &eventBuffers.structuralAppearEvents }
  }
  private(set) var structuralTaskCancelEvents: [LifecycleCommitEntry] {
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
  var latestLifecycleEvents: [LifecycleCommitEntry] {
    get { eventBuffers.latestLifecycleEvents }
    set { eventBuffers.latestLifecycleEvents = newValue }
    _modify { yield &eventBuffers.latestLifecycleEvents }
  }
  var dirtyLedger: DirtyLedger {
    get { dirtyState.dirtyLedger }
    set { dirtyState.dirtyLedger = newValue }
    _modify { yield &dirtyState.dirtyLedger }
  }
  var stateMutationKeys: Set<GraphStateSlotKey> {
    get { dirtyState.stateMutationKeys }
    set { dirtyState.stateMutationKeys = newValue }
    _modify { yield &dirtyState.stateMutationKeys }
  }
  var stateMutationOwnersByKey: [GraphStateSlotKey: Set<ViewNodeID>] {
    get { dirtyState.stateMutationOwnersByKey }
    set { dirtyState.stateMutationOwnersByKey = newValue }
    _modify { yield &dirtyState.stateMutationOwnersByKey }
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
  var nextTaskDescriptorIdentityToken: UInt64 {
    get { taskDescriptors.nextTaskDescriptorIdentityToken }
    set { taskDescriptors.nextTaskDescriptorIdentityToken = newValue }
    _modify { yield &taskDescriptors.nextTaskDescriptorIdentityToken }
  }
  private(set) var stateSlotDependents: [GraphStateSlotKey: Set<ViewNodeID>] {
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
  private(set) var observableDependents: [ObjectIdentifier: Set<ViewNodeID>] {
    get { dependencyIndex.observableDependents }
    set { dependencyIndex.observableDependents = newValue }
    _modify { yield &dependencyIndex.observableDependents }
  }
  var environmentKeyWriters: [ObjectIdentifier: Set<ViewNodeID>] {
    get { dependencyIndex.environmentKeyWriters }
    set { dependencyIndex.environmentKeyWriters = newValue }
    _modify { yield &dependencyIndex.environmentKeyWriters }
  }

  package internal(set) var currentFrameID: UInt64 {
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
  var changeObservationValues: [ChangeObservationValueKey: ChangeObservationSlot] {
    get { frameCommit.changeObservationValues }
    set { frameCommit.changeObservationValues = newValue }
    _modify { yield &frameCommit.changeObservationValues }
  }
  var committedRuntimeRegistrationFingerprint: RuntimeRegistrationGraphFingerprint? {
    get { frameCommit.committedRuntimeRegistrationFingerprint }
    set { frameCommit.committedRuntimeRegistrationFingerprint = newValue }
    _modify { yield &frameCommit.committedRuntimeRegistrationFingerprint }
  }
  var committedRuntimeRegistrationTargetIdentity: RuntimeRegistrationTargetIdentity? {
    get { frameCommit.committedRuntimeRegistrationTargetIdentity }
    set { frameCommit.committedRuntimeRegistrationTargetIdentity = newValue }
    _modify { yield &frameCommit.committedRuntimeRegistrationTargetIdentity }
  }
  var pendingRuntimeRegistrationRefreshRoots: Set<Identity> {
    get { frameCommit.pendingRuntimeRegistrationRefreshRoots }
    set { frameCommit.pendingRuntimeRegistrationRefreshRoots = newValue }
    _modify { yield &frameCommit.pendingRuntimeRegistrationRefreshRoots }
  }
  /// The width that each multiline text input wraps its text at in the last
  /// committed frame, by the identity of the input.
  package var committedTextInputContentWidths: [Identity: Int] {
    get { frameCommit.committedTextInputContentWidths }
    set { frameCommit.committedTextInputContentWidths = newValue }
    _modify { yield &frameCommit.committedTextInputContentWidths }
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
  var detachedHostedRootsRecordedThisFrame: Set<ViewNodeID> = []

  /// Whether the soundness oracles run on this graph's current frame: the
  /// answers of the two ``OracleFrameSampler`` configurations, latched by
  /// ``beginFrame()``. Before the first `beginFrame` it holds
  /// ``OracleFrameSampling/beforeFirstFrame()``.
  ///
  /// NOT a checkpointed field group and NOT mirrored in the debug snapshot: it
  /// is a decision about which checks run, not graph state. A restore leaves
  /// it standing, so the frame that restores keeps the decision it began with.
  package var frameSampling: OracleFrameSampling

  func advanceAnimationInputMutationToken() {
    nextAnimationInputMutationToken &+= 1
    frameCommit.animationInputMutationToken = nextAnimationInputMutationToken
  }

  /// Occupancy reading for the profiling memory signal. Computed, so it stays
  /// outside the checkpoint totality contract above.
  package var memoryMetricSnapshot: MemoryMetricSnapshot {
    MemoryMetricSnapshot(
      name: "ViewGraph.nodesByIdentity",
      count: nodesByNodeID.count,
      detail: [
        "liveNodeIDs": visitedNodeIDs.count,
        "invalidatedNodeIDs": dirtyLedger.nodeIDs.count,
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
      nodeIDByIdentity: nodeIDByIdentity,
      identityByNodeID: identityByNodeID,
      nodeIDsByStructuralPath: nodeIDsByStructuralPath,
      entityRoutingTable: entityRoutingTable,
      lifetimeAnchors: lifetimeAnchors,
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
      dirtyLedger: dirtyLedger,
      latestLifecycleEvents: latestLifecycleEvents,
      stateMutationKeys: stateMutationKeys,
      stateMutationOwnersByKey: stateMutationOwnersByKey,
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
      stateSlotDependents: stateSlotDependents.mapValues { nodeIDs in
        nodeIDs.filter { nodesByNodeID[$0] != nil }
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
      committedTextInputContentWidths: committedTextInputContentWidths,
      environmentDriftByBoundary: environmentDriftByBoundary.mapValues { drift in
        drift.values.map(\.keyDebugName).sorted()
      }
    )
  }

  /// Resolve-authored runtime issues recorded against the current frame by
  /// graph-side machinery that has no resolved node to attach a preference
  /// to (the duplicate-slot-claim warning). Drained into the frame's
  /// diagnostics alongside the preference-collected issues; reset at
  /// `beginFrame`.
  package private(set) var frameRuntimeIssues: [RuntimeIssue] = []

  package func recordFrameRuntimeIssue(_ issue: RuntimeIssue) {
    let issue = namingAuthor(of: issue)
    RuntimeIssueTrap.check(issue)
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
        DebugLogRouter.emitTrace(census + "\n", fileName: "environment-toleration.log")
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
  var declaredChildRecompositionOwners: Set<ViewNodeID> = []

  // MARK: - Preference delta escalation (selective frames)

  /// Set when a node evaluated as a dirty-frontier root committed a
  /// preference output that differs from its previous commit while an
  /// ancestor above it was served from its committed snapshot. Transient
  /// within one frame: reset at `beginFrame`, consumed by the frame head.
  /// Diagnostic notes record every
  /// changed node and the decision taken for it.
  var preferenceDeltaEscalationRequested = false
  package internal(set) var preferenceDeltaNotesThisFrame: [String] = []

  /// Only lexical identity components, independent of graph topology. A restore
  /// within the frame can keep these while every ancestor lookup rechecks the index.
  var invalidationParents = InvalidationIdentityParents()

  func setIndexedNode(_ nodeID: ViewNodeID?, for identity: Identity) {
    if dirtyState.invalidationAncestry?.watchedIdentities.contains(identity) == true,
      nodeIDByIdentity[identity] != nodeID
    {
      dirtyState.invalidationAncestry = nil
    }
    index.nodeIDByIdentity[identity] = nodeID
  }
}
