// The stored state of `ViewNode`, its evaluation and its checkpoint. Each other
// part is an extension in a file of its own. In reading order, the files named
// `ViewNode+<part>.swift` are StateSlots, DependencyRecording, Apply, Reuse,
// RuntimeRegistrations and Snapshot.

@MainActor
package final class ViewNode {
  /// The node's ID, constant for the life of the node. The graph issues it once
  /// (`ViewNodeID`), so it also names the node as an owner of state after the
  /// frame that created it.
  package let viewNodeID: ViewNodeID
  package let identity: Identity
  package weak var invalidator: (any Invalidating)? {
    didSet { recordCheckpointMutation() }
  }
  package weak var ownerGraph: ViewGraph? {
    didSet { recordCheckpointMutation() }
  }
  package weak var parent: ViewNode? {
    didSet {
      if oldValue !== parent { ownerGraph?.invalidateAncestry(of: viewNodeID) }
      recordCheckpointMutation()
    }
  }
  /// The node whose body resolution evaluated this node, captured at
  /// outermost `pushEvaluationDepth`. Bridges island seams in the upward
  /// invalidation walks: capture-hosted content (scoped content payloads, AnyView
  /// shells, `.id`-re-rooted subtrees) is reachable from its host only
  /// through body resolution, not `parent` links, so a dirty island could
  /// not reach its host spine and the spine was wrongly retained-reused
  /// over it (the divergent-identity orphaning bug). Past the seam the walk
  /// sets `hasStaleIslandDescendant` (reuse denial) rather than clearing
  /// snapshot freshness — see `invalidateCachedSnapshots(startingAt:)`.
  /// Never cleared when a frontier evaluator re-runs outside an enclosing
  /// resolution (`ViewNodeContext.current == nil` there); weak, so a
  /// vanished host degrades to the old walk-stops-here behavior.
  package private(set) weak var evaluationHost: ViewNode? {
    didSet {
      if oldValue !== evaluationHost { ownerGraph?.invalidateAncestry(of: viewNodeID) }
      recordCheckpointMutation()
    }
  }

  /// Reuse/freshness gating, grouped so checkpoint/restore move it as a unit
  /// (see ``ReuseState`` in ViewNode+FieldGroups.swift). The freshness stamps
  /// live in ``CommittedFreshness`` and mutate only through its named
  /// transitions; the read-only forwarders below preserve the stamp names.
  var reuseState = ReuseState() {
    didSet { recordCheckpointMutation() }
  }

  /// Read-only mirror of
  /// ``CommittedFreshness/claimsOwnershipOfListedChildren``; the
  /// stranded-listing sweep's population predicate.
  package var claimsOwnershipOfListedChildren: Bool {
    reuseState.freshness.claimsOwnershipOfListedChildren
  }

  /// The most-recently-committed `ResolvedNode` for this node.
  ///
  /// This is the single source of truth for the per-node render-tree
  /// state that used to live in ~14 scattered mirror fields (`kind`,
  /// `layoutBehavior`, `drawMetadata`, and so on).  Those accessors still
  /// exist as computed properties that forward to `committed`, so
  /// external readers see the same API they did before Item 6.
  ///
  /// Two invariants to be aware of:
  ///
  /// 1. `committed.children` holds the child `ResolvedNode`s passed to
  ///    the most recent `apply(resolved:children:)`.  It may go stale
  ///    between commits — if a descendant is re-applied, the parent's
  ///    `committed.children` is not automatically updated.
  ///    `isCommittedSnapshotFresh` tracks that.
  /// 2. `committed.identity` plays the role of the old
  ///    `resolvedIdentity` field: it's the identity the resolved tree
  ///    was built with, which may differ from `self.identity` when a
  ///    registration alias remaps identity during resolve.
  package internal(set) var committed: ResolvedNode {
    didSet { recordCheckpointMutation() }
  }

  /// The child nodes that the most recent `apply(resolved:children:)` gave to
  /// this node.
  ///
  /// `committed.children` holds the child values of the committed
  /// `ResolvedNode`. The two lists can differ in count: a `Group` splice, a
  /// pass-through body and a capture host each give a value more or fewer
  /// children than its node has. Compare the counts before you pair the two
  /// lists by position.
  package internal(set) var liveChildren: [ViewNode] {
    didSet { recordCheckpointMutation() }
  }

  /// Retained per-node state, grouped so checkpoint/restore move it as a unit
  /// (see ``PersistentState`` in ViewNode+FieldGroups.swift). The computed
  /// properties below forward to its fields.
  var persistentState = PersistentState() {
    didSet { recordCheckpointMutation() }
  }

  package var hotReloadDeclarationNames: [StateSlotIdentifier: [String]] {
    get { persistentState.hotReloadDeclarationNames }
    set { persistentState.hotReloadDeclarationNames = newValue }
  }

  package internal(set) var stateSlots: [StateSlotIdentifier: AnyStateSlot] {
    get { persistentState.stateSlots }
    set { persistentState.stateSlots = newValue }
  }
  package private(set) var dependencies: DependencySet {
    get { persistentState.dependencies }
    set { persistentState.dependencies = newValue }
  }
  package private(set) var lifecycleState: NodeLifecycleState {
    get { persistentState.lifecycleState }
    set { persistentState.lifecycleState = newValue }
  }
  package internal(set) var registeredHandlers: NodeHandlers {
    get { persistentState.registeredHandlers }
    set { persistentState.registeredHandlers = newValue }
  }
  package private(set) var lastHomedEntityIdentity: EntityIdentity? {
    get { persistentState.lastHomedEntityIdentity }
    set { persistentState.lastHomedEntityIdentity = newValue }
  }

  /// Records the entity this node currently homes — see
  /// ``PersistentState/lastHomedEntityIdentity`` for why the record outlives
  /// the route's release.
  package func noteHomedEntityIdentity(_ entity: EntityIdentity) {
    guard lastHomedEntityIdentity != entity else {
      return
    }
    lastHomedEntityIdentity = entity
  }

  package var isDirty: Bool {
    get { reuseState.isDirty }
    set { reuseState.isDirty = newValue }
  }

  /// Per-frame working set, grouped into a value sub-struct so checkpoint and
  /// restore move it as a unit (see ``FrameState`` in ViewNode+FieldGroups.swift).
  /// The computed properties below forward to its fields.
  private var frameState = FrameState() {
    didSet { recordCheckpointMutation() }
  }

  package var wasPresentAtFrameStart: Bool {
    get { frameState.wasPresentAtFrameStart }
    set { frameState.wasPresentAtFrameStart = newValue }
  }

  /// Whether this node is currently inside a `pushEvaluationDepth` /
  /// `sealDependencies` pair (its body resolution is on the stack).
  package var isEvaluating: Bool {
    evaluationDepth > 0
  }
  package var wasVisitedThisFrame: Bool {
    get { frameState.wasVisitedThisFrame }
    set { frameState.wasVisitedThisFrame = newValue }
  }
  package var previousChildrenIdentities: [Identity] {
    get { frameState.previousChildrenIdentities }
    set { frameState.previousChildrenIdentities = newValue }
  }
  package var previousLifecycleMetadata: LifecycleMetadata {
    get { frameState.previousLifecycleMetadata }
    set { frameState.previousLifecycleMetadata = newValue }
  }
  package var bodyStateSlotCount: Int? {
    get { frameState.bodyStateSlotCount }
    set { frameState.bodyStateSlotCount = newValue }
  }
  package var currentBodyStateSlotCount: Int {
    get { frameState.currentBodyStateSlotCount }
    set { frameState.currentBodyStateSlotCount = newValue }
  }
  package private(set) var pendingChangeHandlerIDs: [LifecycleHandlerID] {
    get { persistentState.pendingChangeHandlerIDs }
    set { persistentState.pendingChangeHandlerIDs = newValue }
  }

  package func registerDynamicPropertyLease(
    _ key: DynamicPropertyLeaseRegistrationKey,
    token: UInt64
  ) {
    persistentState.dynamicPropertyLeaseTokens[key] = token
    frameState.dynamicPropertyLeaseKeysSeenThisUpdate.insert(key)
  }

  package func claimDynamicPropertyLeaseOccurrenceOrdinal() -> Int {
    let ordinal = frameState.nextDynamicPropertyLeaseOccurrenceOrdinal
    frameState.nextDynamicPropertyLeaseOccurrenceOrdinal += 1
    return ordinal
  }

  package func beginDynamicPropertyUpdate() {
    // A modifier-content resolve may enter the same node recursively. Its
    // direct properties belong to the outer evaluation's lease census; only a
    // new outer update replaces the prior successful evaluation's set.
    guard evaluationDepth == 0 else {
      return
    }
    // Storage sources are collected by the property pass, before the body
    // registration capture. Replace them with this update's census; body
    // handlers have a separate capture lifetime (`beginRegistrationCapture`).
    if !registeredHandlers.focusBinding.sources.isEmpty {
      registeredHandlers.focusBinding.sources.removeAll(keepingCapacity: true)
      recordRuntimeRegistrationMutation()
    }
    frameState.dynamicPropertyLeaseKeysSeenThisUpdate.removeAll(keepingCapacity: true)
    frameState.nextDynamicPropertyLeaseOccurrenceOrdinal = 0
    // The duplicate-slot-claim window opens HERE, not only at
    // `pushEvaluationDepth`: the update pass records this container's claims
    // before the reuse door, and a reuse-served resolve never reaches
    // `pushEvaluationDepth`'s reset. Left in place, the claim a served update
    // pass made collides with the next evaluation's (legitimately new) box —
    // one container per evaluation, reported as two wrappers sharing a slot.
    stateSlotClaimantsThisEvaluation.removeAll(keepingCapacity: true)
    stateSlotClaimWindow &+= 1
  }

  private func reconcileDynamicPropertyLeases() {
    persistentState.dynamicPropertyLeaseTokens =
      persistentState.dynamicPropertyLeaseTokens.filter {
        frameState.dynamicPropertyLeaseKeysSeenThisUpdate.contains($0.key)
      }
  }

  package func isDynamicPropertyLeaseCurrent(
    _ key: DynamicPropertyLeaseRegistrationKey,
    token: UInt64
  ) -> Bool {
    persistentState.dynamicPropertyLeaseTokens[key] == token
  }

  let dependencyTracker: DependencyTracker
  /// Cross-frame internal bookkeeping, grouped so checkpoint/restore move it as
  /// a unit (see ``EvaluationState`` in ViewNode+FieldGroups.swift). The computed
  /// properties below forward to its fields.
  private var evaluationState = EvaluationState() {
    didSet { recordCheckpointMutation() }
  }

  var registrationCaptureDepth: Int {
    get { evaluationState.registrationCaptureDepth }
    set { evaluationState.registrationCaptureDepth = newValue }
  }
  private(set) var runtimeRegistrationMutationGeneration: UInt64 {
    get { evaluationState.runtimeRegistrationMutationGeneration }
    set { evaluationState.runtimeRegistrationMutationGeneration = newValue }
  }
  private(set) var evaluationDepth: Int {
    get { evaluationState.evaluationDepth }
    set { evaluationState.evaluationDepth = newValue }
  }
  private var hasCommittedPresence: Bool {
    get { evaluationState.hasCommittedPresence }
    set { evaluationState.hasCommittedPresence = newValue }
  }
  private(set) var suppressesStructuralLifecycle: Bool {
    get { evaluationState.suppressesStructuralLifecycle }
    set { evaluationState.suppressesStructuralLifecycle = newValue }
  }
  /// The innermost application body of this node's current or last evaluation,
  /// or `nil` when only the framework's bodies ran here. Runtime issues read it.
  package var authoredBodyType: AuthoredBodyType? {
    get { evaluationState.authoredBodyType }
    set { evaluationState.authoredBodyType = newValue }
  }
  package var focusIndicatorInertSlotIdentities: Set<Identity> {
    evaluationState.focusIndicatorInertSlotIdentities
  }
  package var focusIndicatorValueVerifiedSlotIdentities: Set<Identity> {
    evaluationState.focusIndicatorValueVerifiedSlotIdentities
  }
  private var nextNavigationDestinationModifierOrdinal: Int {
    get { frameState.nextNavigationDestinationModifierOrdinal }
    set { frameState.nextNavigationDestinationModifierOrdinal = newValue }
  }
  private var nextTaskModifierOrdinal: Int {
    get { frameState.nextTaskModifierOrdinal }
    set { frameState.nextTaskModifierOrdinal = newValue }
  }
  private var nextValueAnimationModifierOrdinal: Int {
    get { frameState.nextValueAnimationModifierOrdinal }
    set { frameState.nextValueAnimationModifierOrdinal = newValue }
  }
  private var preparedFrameID: UInt64 {
    get { frameState.preparedFrameID }
    set { frameState.preparedFrameID = newValue }
  }
  private(set) var visitedFrameID: UInt64 {
    get { frameState.visitedFrameID }
    set { frameState.visitedFrameID = newValue }
  }
  private var evaluator: (@MainActor () -> Void)? {
    didSet { recordCheckpointMutation() }
  }

  /// Checkpoint-mutation tracker metadata, deliberately a plain stored property
  /// outside every observed field group: the `didSet` observers above bump it,
  /// so placing it inside an observed group would recurse, and it must stay
  /// monotonic — ``restoreCheckpoint(_:)`` never writes it back (the group
  /// assignments a restore performs bump it instead). Monotonicity is what
  /// makes "generation equal ⇒ state equal" hold across any window, which the
  /// delta-checkpoint machinery (and the F29 checkpoint store) relies on.
  private var checkpointMutationGeneration: UInt64 = 0

  /// Nodes inserted into a `ViewGraph` must use an ID that the graph issued.
  /// `ViewGraph.mintFreshNode` supplies it.
  package init(
    viewNodeID: ViewNodeID,
    identity: Identity
  ) {
    self.viewNodeID = viewNodeID
    self.identity = identity
    committed = ResolvedNode(
      identity: identity,
      kind: .view(.emptyView)
    )
    liveChildren = []
    // PersistentState() defaults stateSlots=[:], dependencies=.init(),
    // lifecycleState=.alive, registeredHandlers=.init(),
    // pendingChangeHandlerIDs=[]; ReuseState() defaults isDirty=true (freshness
    // flags false); FrameState() defaults the per-frame working set to its
    // empty/zero values.
    dependencyTracker = .init()
    // registrationCaptureDepth/runtimeRegistrationMutationGeneration/
    // evaluationDepth default to 0 and hasCommittedPresence/
    // suppressesStructuralLifecycle to false via EvaluationState()'s defaults.
    evaluator = nil
  }

  /// Bumps the checkpoint-mutation generation. Recording is structural: the
  /// `didSet` observers on every stored mutable property call this, so a field
  /// write cannot forget to record. The only remaining explicit calls cover
  /// mutations of the reference-typed `dependencyTracker`, which property
  /// observation cannot see (`recordStateReadDependency`,
  /// `recordEnvironmentRead`, `recordObservableRead`,
  /// `recordFocusComparisonTargets`).
  private func recordCheckpointMutation() {
    checkpointMutationGeneration &+= 1
  }

  /// The explicit recording seam for mutations of the reference-typed
  /// `dependencyTracker`: it is the one mutable member property observation
  /// cannot see (a `let` class), so its mutation entry points
  /// (`recordStateReadDependency`, `recordEnvironmentRead`,
  /// `recordObservableRead`, `recordFocusComparisonTargets`) call this by
  /// hand. Every other checkpoint-covered mutation records structurally via
  /// the stored-property `didSet` observers.
  func recordDependencyTrackerMutation() {
    checkpointMutationGeneration &+= 1
  }

  package var currentCheckpointMutationGeneration: UInt64 {
    checkpointMutationGeneration
  }

  package convenience init(
    identity: Identity
  ) {
    self.init(
      viewNodeID: ViewNodeID(rawValue: 0),
      identity: identity
    )
  }

  /// Callback-facing handle for this node while it belongs to a graph.
  package var stateOwnerHandle: StateOwnerHandle? {
    guard let ownerGraph,
      ownerGraph.nodeForViewNodeID(viewNodeID) === self
    else {
      return nil
    }
    return StateOwnerHandle(
      graphScope: ownerGraph.stateGraphScopeID,
      ownerNodeID: viewNodeID
    )
  }

  package func prepareForFrame(
    _ frameID: UInt64
  ) {
    guard preparedFrameID != frameID else {
      return
    }
    // Dynamic-property updates run after this frame preparation but before
    // the reuse door. Start their dependency intake here so a subsequent
    // fresh evaluation can retain those reads instead of clearing them.
    _ = dependencyTracker.reset()
    wasPresentAtFrameStart = hasCommittedPresence
    wasVisitedThisFrame = false
    previousChildrenIdentities = liveChildren.map(\.identity)
    previousLifecycleMetadata = lifecycleMetadata
    currentBodyStateSlotCount = 0
    pendingChangeHandlerIDs.removeAll(keepingCapacity: true)
    nextNavigationDestinationModifierOrdinal = 0
    nextTaskModifierOrdinal = 0
    nextValueAnimationModifierOrdinal = 0
    preparedFrameID = frameID
  }

  /// Enters one level of this node's evaluation. The outermost entry also
  /// marks the node visited, clears its dirty flag and resets the state that
  /// one body evaluation owns. ``sealDependencies(accessedStateSlots:)`` leaves
  /// the level. `ViewGraph.beginEvaluation` calls this after it finds or
  /// creates the node.
  package func pushEvaluationDepth(
    frameID: UInt64,
    invalidator: (any Invalidating)?,
    suppressesStructuralLifecycle: Bool = false
  ) {
    prepareForFrame(frameID)
    self.suppressesStructuralLifecycle = suppressesStructuralLifecycle
    if evaluationDepth == 0 {
      self.invalidator = invalidator
      if let host = ViewNodeContext.current, host !== self {
        evaluationHost = host
      }
      wasVisitedThisFrame = true
      visitedFrameID = frameID
      isDirty = false
      currentBodyStateSlotCount = 0
      nextNavigationDestinationModifierOrdinal = 0
      nextTaskModifierOrdinal = 0
      nextValueAnimationModifierOrdinal = 0
      stateSlotClaimantsThisEvaluation.removeAll(keepingCapacity: true)
      stateSlotClaimWindow &+= 1
      authoredBodyType = nil
    }
    evaluationDepth += 1
  }

  /// Per-frame tally of exact-identity entity claims, so duplicate
  /// `.id(exact)` SIBLINGS resolved under one body claim DISTINCT occurrence
  /// lifetimes at resolve time — the post-resolution occurrence stamp
  /// (`assignEntityIdentityOccurrences`) is too late for the runtime node
  /// claims, and two occurrence-0 claims of one entity thrash the shared
  /// home (re-minted every frame; both rows report one `viewNodeID`).
  /// Keyed by the claiming chain's structural position and reset per frame:
  /// deferred chain realizations re-enter evaluation per sibling, and a
  /// second resolve pass re-claims the same positions — both must see the
  /// same occurrence, so the binding is idempotent within the frame.
  /// Assignment is first-claim order, matching the post-pass sibling order.
  private var exactIdentityOccurrenceTally: [Identity: [StructuralPath: Int]] = [:]
  private var exactIdentityOccurrenceTallyFrameID: UInt64 = 0

  /// Identity artifacts retained across resolves of the lazy indexed-child
  /// containers this node hosts, keyed by each container's child-context
  /// identity (F145). Pure derived memoization: the adopting source
  /// content-verifies an entry (element ids + identity root + entity scope)
  /// before use, so a stale entry — including one restored from an older
  /// checkpoint image — can only miss, never corrupt.
  private var retainedIndexedChildSourceArtifactsByRoot:
    [Identity: any RetainedIndexedChildSourceArtifacts] = [:]
  {
    didSet { recordCheckpointMutation() }
  }

  package func retainedIndexedChildSourceArtifacts(
    forIdentityRoot identityRoot: Identity
  ) -> (any RetainedIndexedChildSourceArtifacts)? {
    retainedIndexedChildSourceArtifactsByRoot[identityRoot]
  }

  package func retainIndexedChildSourceArtifacts(
    _ artifacts: any RetainedIndexedChildSourceArtifacts,
    forIdentityRoot identityRoot: Identity
  ) {
    retainedIndexedChildSourceArtifactsByRoot[identityRoot] = artifacts
  }

  /// The element this node is the root of, when it is the realized row of a
  /// lazy collection. It names the row for ``DormantRowStates``.
  package var hostedRow: HostedRow? {
    didSet { recordCheckpointMutation() }
  }

  package func claimExactIdentityOccurrence(
    for identity: Identity,
    at structuralPath: StructuralPath
  ) -> Int {
    if exactIdentityOccurrenceTallyFrameID != preparedFrameID {
      exactIdentityOccurrenceTally.removeAll(keepingCapacity: true)
      exactIdentityOccurrenceTallyFrameID = preparedFrameID
    }
    if let bound = exactIdentityOccurrenceTally[identity]?[structuralPath] {
      return bound
    }
    let occurrence = exactIdentityOccurrenceTally[identity]?.count ?? 0
    exactIdentityOccurrenceTally[identity, default: [:]][structuralPath] = occurrence
    return occurrence
  }

  /// Returns the registrations made in the update pass for the graph to index.
  package func beginReuse(
    frameID: UInt64,
    invalidator: (any Invalidating)?
  ) -> DependencySet {
    prepareForFrame(frameID)
    self.invalidator = invalidator
    // Re-bind to the host evaluating this reuse, exactly as `pushEvaluationDepth`
    // does for a recompute. A subtree reused across a capture-host re-resolve
    // otherwise keeps a stale `evaluationHost` — possibly a retired node —
    // orphaning the island-invalidation walk that reaches capture-hosted
    // content only through this link.
    if let host = ViewNodeContext.current, host !== self {
      evaluationHost = host
    }
    wasVisitedThisFrame = true
    visitedFrameID = frameID
    isDirty = false
    // A certified update may have refreshed direct dependencies before the
    // reuse door. Preserve the committed body dependencies and add those
    // registrations; the union is conservative when a body did not re-run.
    let registrations = dependencyTracker.reset()
    dependencies.formUnion(registrations)
    reconcileDynamicPropertyLeases()
    return registrations
  }

  /// Leaves one level of this node's evaluation. At the outermost level it
  /// reconciles the dynamic-property leases and replaces `dependencies` with
  /// what the evaluation read, and returns `true`. At an inner level it
  /// returns `false`. `ViewGraph.finishEvaluation` calls this before it applies
  /// the resolved node.
  package func sealDependencies(
    accessedStateSlots: Int
  ) -> Bool {
    bodyStateSlotCount = max(bodyStateSlotCount ?? 0, accessedStateSlots)
    evaluationDepth = max(0, evaluationDepth - 1)
    guard evaluationDepth == 0 else {
      return false
    }

    reconcileDynamicPropertyLeases()
    dependencies = dependencyTracker.reset()
    return true
  }

  /// Per-evaluation record of which storage box claimed each slot identity,
  /// so a second distinct box claiming an already-claimed slot in one
  /// evaluation — the silent-sharing signature of composed wrappers that
  /// bypass the discovery pass — reports a ``RuntimeIssue`` instead of
  /// nothing. Same-box re-claims (every re-access re-makes the location)
  /// are the normal path and stay silent.
  ///
  /// Each record names the evaluation that made it
  /// (``StateSlotClaimRecord``), and a claim is compared only with a record
  /// of its own evaluation. The resets at this node's own window openings
  /// keep the table small; they are not what makes a record stale. A claim
  /// can reach this table from another node's evaluation, which opens no
  /// window here: a body-time claim made under an enclosing scope, from a
  /// row, a style body or a layout-realized closure.
  var stateSlotClaimantsThisEvaluation: [StateSlotIdentifier: StateSlotClaimRecord] =
    [:]

  /// Counts this node's evaluation windows: one for each dynamic-property
  /// update pass, each outermost body evaluation, and each time the node is
  /// installed as the current node while it is idle (a layout-realized
  /// closure, a producer replay). It only grows. A checkpoint carries the
  /// value but restoring one never writes it back, so for one node lifetime
  /// two equal values always name one window.
  private(set) var stateSlotClaimWindow: UInt64 = 0

  /// Opens a claim window for work that runs on this node outside its update
  /// pass and its body evaluation. ``ViewNodeContext`` calls this for every
  /// installation, so any scope in which a wrapper can claim a slot has
  /// opened a window first.
  package func openStateSlotClaimWindowIfIdle() {
    if evaluationDepth == 0 {
      stateSlotClaimWindow &+= 1
    }
  }

  package func setEvaluator(
    _ evaluator: @escaping @MainActor () -> Void
  ) {
    self.evaluator = evaluator
  }

  package func evaluate() {
    evaluator?()
  }

  package var hasEvaluator: Bool {
    evaluator != nil
  }

  package var isAtOutermostEvaluationDepth: Bool {
    evaluationDepth == 1
  }

  package func requestInvalidation() {
    InvalidationSourceTrace.note("node-request", [identity])
    ownerGraph?.scheduleEvaluation(of: [identity])
    invalidator?.requestInvalidation(of: [identity])
  }

  package func setLifecycleState(
    _ lifecycleState: NodeLifecycleState
  ) {
    self.lifecycleState = lifecycleState
  }

  package func claimNavigationDestinationModifierOrdinal() -> Int {
    defer {
      nextNavigationDestinationModifierOrdinal += 1
    }
    return nextNavigationDestinationModifierOrdinal
  }

  package func claimTaskModifierOrdinal() -> Int {
    defer {
      nextTaskModifierOrdinal += 1
    }
    return nextTaskModifierOrdinal
  }

  package func queueChangeHandler(
    _ handlerID: LifecycleHandlerID
  ) {
    guard !pendingChangeHandlerIDs.contains(handlerID) else {
      return
    }
    pendingChangeHandlerIDs.append(handlerID)
  }

  /// Takes over the change events a reclaimed chain-collapse interior queued
  /// for the element this node absorbed (see
  /// `ViewGraph.adoptAbsorbedPendingChangeHandlers`). The interior's events
  /// were queued while its own content resolved, before this absorber's outer
  /// modifiers, so they go first; duplicates keep their earlier position.
  package func adoptPendingChangeHandlers(from departing: ViewNode) {
    var adopted = departing.pendingChangeHandlerIDs
    for handlerID in pendingChangeHandlerIDs where !adopted.contains(handlerID) {
      adopted.append(handlerID)
    }
    pendingChangeHandlerIDs = adopted
  }

  /// The view value this node was last resolved with, kept to compare against
  /// the next frame's value via ``MemoValueComparator`` for memoized-body reuse.
  /// Captured for view types with a comparison plan and for all values on
  /// frames observed by ``MemoSkipTrace``. Checkpointed so an aborted
  /// frame does not leave a stale value that would mis-compare on the next frame.
  package var memoViewValue: Any? {
    didSet { recordCheckpointMutation() }
  }

  /// Output paired with `memoViewValue` on sampled diagnostic frames, before
  /// any parent decorates it. The production reuse path uses `committed`.
  package var memoObservedOutput: ResolvedNode? {
    didSet { recordCheckpointMutation() }
  }

  func recordRuntimeRegistrationMutation() {
    // 64-bit wraparound is deliberately unguarded (F122): unreachable in practice, and the generation-equality oracles assume no value reuse — do not narrow the width.
    runtimeRegistrationMutationGeneration &+= 1
  }

  package func isPrepared(
    for frameID: UInt64
  ) -> Bool {
    preparedFrameID == frameID
  }

  package func visitedThisFrame(
    _ frameID: UInt64
  ) -> Bool {
    prepareForFrame(frameID)
    return visitedFrameID == frameID
  }

  /// The visited-frame stamp used as a registration's recency: the hover
  /// registry uses it to let a re-captured handler evict a never-re-visited
  /// node's stale, shadowed copy of the same owner-agnostic route. See
  /// `restoreOwnRuntimeRegistrations`.
  package var runtimeRegistrationRecency: UInt64 {
    visitedFrameID
  }

  package func setCommittedPresence(
    _ hasCommittedPresence: Bool
  ) {
    self.hasCommittedPresence = hasCommittedPresence
  }

  package func setSuppressesStructuralLifecycle(
    _ suppressesStructuralLifecycle: Bool
  ) {
    self.suppressesStructuralLifecycle = suppressesStructuralLifecycle
  }

  /// Declares one focus-indicator-inert child slot on this control's node —
  /// see ``EvaluationState/focusIndicatorInertSlotIdentities`` for the
  /// promise this records. Idempotent; the equal-value guard keeps repeated
  /// per-resolve declarations from bumping the checkpoint generation.
  package func declareFocusIndicatorInertSlot(_ slotIdentity: Identity) {
    guard
      !evaluationState.focusIndicatorInertSlotIdentities.contains(slotIdentity)
    else {
      return
    }
    evaluationState.focusIndicatorInertSlotIdentities.insert(slotIdentity)
  }

  /// Declares one focus-indicator value-verified child slot on this
  /// control's node — see
  /// ``EvaluationState/focusIndicatorValueVerifiedSlotIdentities`` for the
  /// promise this records. Idempotent; the equal-value guard keeps repeated
  /// per-resolve declarations from bumping the checkpoint generation.
  package func declareFocusIndicatorValueVerifiedSlot(_ slotIdentity: Identity) {
    guard
      !evaluationState.focusIndicatorValueVerifiedSlotIdentities.contains(slotIdentity)
    else {
      return
    }
    evaluationState.focusIndicatorValueVerifiedSlotIdentities.insert(slotIdentity)
  }
}

extension ViewNode {
  package struct Checkpoint {
    package var viewNodeID: ViewNodeID
    // The four upward references mirror the live properties' `weak` storage.
    // This matters once images persist in the F29 ``NodeCheckpointImageStore``:
    // a strong `ownerGraph`/`invalidator` here would form a permanent retain
    // cycle (graph → store → image → graph / run loop), where the live graph's
    // ownership shape has strong edges pointing downward only. Weak images
    // also restore what the live weak property would actually hold — a
    // referent that died since capture reads nil either way.
    package weak var invalidator: (any Invalidating)?
    package weak var ownerGraph: ViewGraph?
    package weak var parent: ViewNode?
    package weak var evaluationHost: ViewNode?
    package var committed: ResolvedNode
    package var reuseState: ReuseState
    package var liveChildren: [ViewNode]
    package var persistentState: PersistentState
    package var frameState: FrameState
    package var dependencyTracker: DependencyTracker.Checkpoint
    package var evaluationState: EvaluationState
    package var evaluator: (@MainActor () -> Void)?
    package var memoViewValue: Any?
    package var memoObservedOutput: ResolvedNode?
    /// Frame-scoped duplicate-`.id` claim scratch. Restoring a stale image is
    /// self-healing (the frame-ID guard resets the tally on the next claim in
    /// a newer frame) and same-frame re-claims are position-idempotent.
    package var exactIdentityOccurrenceTally: [Identity: [StructuralPath: Int]]
    package var exactIdentityOccurrenceTallyFrameID: UInt64
    /// Evaluation-scoped duplicate-slot-claim scratch. Restoring a stale image
    /// is harmless: each record names its evaluation window, and a claim made
    /// after the restore belongs to a later window, which no record carries.
    package var stateSlotClaimantsThisEvaluation: [StateSlotIdentifier: StateSlotClaimRecord]
    /// Capture metadata, not restored state: the node's evaluation-window
    /// count when this image was taken. ``restoreCheckpoint(_:)`` never
    /// writes it back. The live count only grows, which is what keeps a
    /// record's window from ever naming a later evaluation.
    package var stateSlotClaimWindow: UInt64
    /// Derived memoization (see the live property): entries are
    /// content-verified at adoption, so restoring an older image is safe —
    /// a mismatched entry misses and re-mints.
    package var retainedIndexedChildSourceArtifactsByRoot:
      [Identity: any RetainedIndexedChildSourceArtifacts]
    package var hostedRow: HostedRow?
    /// Capture metadata, not restored state: the node's checkpoint-mutation
    /// generation at the moment this image was taken. ``restoreCheckpoint(_:)``
    /// never writes it back — live generations are monotonic (every restore
    /// bumps them via the stored-property observers), which is what keeps
    /// "generation equal ⇒ state equal" sound across restore cycles.
    package var checkpointMutationGeneration: UInt64
  }

  /// One node's checkpoint, shared by reference.
  ///
  /// A graph checkpoint holds an image of every live node, and the frame
  /// protocol copies, looks up and iterates those images several times per
  /// frame: the persistent image store duplicates its dictionary whenever one
  /// entry is refreshed, each restore reads every entry to compare generations,
  /// and each discarded draft destroys its dictionaries. A ``Checkpoint`` is a
  /// large value with dozens of reference-counted fields and four weak
  /// references, so holding it inline made each of those steps cost that much
  /// per node, changed or not. An image is immutable once captured; sharing it
  /// reduces every one of those steps to a single retain or release.
  package final class CheckpointImage {
    package let checkpoint: Checkpoint

    package init(_ checkpoint: Checkpoint) {
      self.checkpoint = checkpoint
    }

    package var viewNodeID: ViewNodeID {
      checkpoint.viewNodeID
    }

    /// The node's checkpoint-mutation generation when the image was captured.
    package var checkpointMutationGeneration: UInt64 {
      checkpoint.checkpointMutationGeneration
    }
  }

  package func makeCheckpointImage() -> CheckpointImage {
    CheckpointImage(makeCheckpoint())
  }

  package func makeCheckpoint() -> Checkpoint {
    Checkpoint(
      viewNodeID: viewNodeID,
      invalidator: invalidator,
      ownerGraph: ownerGraph,
      parent: parent,
      evaluationHost: evaluationHost,
      committed: committed,
      reuseState: reuseState,
      liveChildren: liveChildren,
      persistentState: persistentState,
      frameState: frameState,
      dependencyTracker: dependencyTracker.makeCheckpoint(),
      evaluationState: evaluationState,
      evaluator: evaluator,
      memoViewValue: memoViewValue,
      memoObservedOutput: memoObservedOutput,
      exactIdentityOccurrenceTally: exactIdentityOccurrenceTally,
      exactIdentityOccurrenceTallyFrameID: exactIdentityOccurrenceTallyFrameID,
      stateSlotClaimantsThisEvaluation: stateSlotClaimantsThisEvaluation,
      stateSlotClaimWindow: stateSlotClaimWindow,
      retainedIndexedChildSourceArtifactsByRoot: retainedIndexedChildSourceArtifactsByRoot,
      hostedRow: hostedRow,
      checkpointMutationGeneration: checkpointMutationGeneration
    )
  }

  package func restoreCheckpoint(_ checkpoint: Checkpoint) {
    precondition(
      checkpoint.viewNodeID == viewNodeID,
      "Cannot restore checkpoint for \(checkpoint.viewNodeID) onto \(viewNodeID)."
    )
    invalidator = checkpoint.invalidator
    ownerGraph = checkpoint.ownerGraph
    parent = checkpoint.parent
    evaluationHost = checkpoint.evaluationHost
    committed = checkpoint.committed
    reuseState = checkpoint.reuseState
    liveChildren = checkpoint.liveChildren
    persistentState = checkpoint.persistentState
    frameState = checkpoint.frameState
    dependencyTracker.restoreCheckpoint(checkpoint.dependencyTracker)
    evaluationState = checkpoint.evaluationState
    evaluator = checkpoint.evaluator
    memoViewValue = checkpoint.memoViewValue
    memoObservedOutput = checkpoint.memoObservedOutput
    exactIdentityOccurrenceTally = checkpoint.exactIdentityOccurrenceTally
    exactIdentityOccurrenceTallyFrameID = checkpoint.exactIdentityOccurrenceTallyFrameID
    stateSlotClaimantsThisEvaluation = checkpoint.stateSlotClaimantsThisEvaluation
    retainedIndexedChildSourceArtifactsByRoot =
      checkpoint.retainedIndexedChildSourceArtifactsByRoot
    if hostedRow != checkpoint.hostedRow { hostedRow = checkpoint.hostedRow }
  }
}

extension ViewNode {
  package func debugTotalStateSnapshot() -> DebugTotalStateSnapshot {
    DebugTotalStateSnapshot(
      viewNodeID: viewNodeID,
      invalidatorInstalled: invalidator != nil,
      ownerGraphInstalled: ownerGraph != nil,
      parentIdentity: parent?.identity,
      committed: committed,
      isCommittedSnapshotFresh: reuseState.freshness.isCommittedSnapshotFresh,
      hasStaleIslandDescendant: reuseState.freshness.hasStaleIslandDescendant,
      hasForeignParentedChild: reuseState.freshness.hasForeignParentedChild,
      liveChildren: liveChildren.map(\.identity),
      hotReloadDeclarationNames: hotReloadDeclarationNames,
      stateSlots: stateSlots.map { identifier, slot in
        DebugTotalStateSnapshot.StateSlotSnapshot(
          slot: identifier,
          storedTypeDescription: slot.storedTypeDescription
        )
      }.sorted { lhs, rhs in
        (lhs.slot.ordinal, lhs.slot.path.description)
          < (rhs.slot.ordinal, rhs.slot.path.description)
      },
      dependencies: dependencies,
      lifecycleState: lifecycleState,
      registeredHandlers: registeredHandlers.debugTotalStateSnapshot(),
      lastHomedEntityIdentity: lastHomedEntityIdentity,
      isDirty: isDirty,
      wasPresentAtFrameStart: wasPresentAtFrameStart,
      wasVisitedThisFrame: wasVisitedThisFrame,
      previousChildrenIdentities: previousChildrenIdentities,
      previousLifecycleMetadata: previousLifecycleMetadata,
      bodyStateSlotCount: bodyStateSlotCount,
      currentBodyStateSlotCount: currentBodyStateSlotCount,
      pendingChangeHandlerIDs: pendingChangeHandlerIDs,
      dynamicPropertyLeaseKeysSeenThisUpdate: frameState.dynamicPropertyLeaseKeysSeenThisUpdate,
      nextDynamicPropertyLeaseOccurrenceOrdinal:
        frameState.nextDynamicPropertyLeaseOccurrenceOrdinal,
      dynamicPropertyLeaseTokens: persistentState.dynamicPropertyLeaseTokens,
      hostsAuthoredStateClaims: persistentState.hostsAuthoredStateClaims,
      dependencyTracker: dependencyTracker.currentDependencies,
      registrationCaptureDepth: registrationCaptureDepth,
      runtimeRegistrationMutationGeneration: runtimeRegistrationMutationGeneration,
      evaluationDepth: evaluationDepth,
      hasCommittedPresence: hasCommittedPresence,
      suppressesStructuralLifecycle: suppressesStructuralLifecycle,
      authoredBodyType: authoredBodyType,
      focusIndicatorInertSlotIdentities: focusIndicatorInertSlotIdentities,
      focusIndicatorValueVerifiedSlotIdentities: focusIndicatorValueVerifiedSlotIdentities,
      nextNavigationDestinationModifierOrdinal: nextNavigationDestinationModifierOrdinal,
      // nextTaskModifierOrdinal was checkpointed but historically omitted from
      // this debug mirror; grouping it into FrameState surfaced the gap and the
      // totality guard now requires it here.
      nextTaskModifierOrdinal: nextTaskModifierOrdinal,
      nextValueAnimationModifierOrdinal: nextValueAnimationModifierOrdinal,
      preparedFrameID: preparedFrameID,
      visitedFrameID: visitedFrameID,
      evaluatorInstalled: evaluator != nil
    )
  }
}
