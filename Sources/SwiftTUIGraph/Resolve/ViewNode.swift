@MainActor
package final class ViewNode {
  package let viewNodeID: ViewNodeID
  /// Immutable authored-owner lifetime. Fresh graph allocations receive a
  /// new token even when checkpoint rollback reuses `viewNodeID`.
  package let ownerLifetimeID: NodeOwnerLifetimeID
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
  /// (see ``ReuseState`` in ViewNodeFieldGroups.swift). The freshness stamps
  /// live in ``CommittedFreshness`` and mutate only through its named
  /// transitions; the read-only forwarders below preserve the stamp names.
  private var reuseState = ReuseState() {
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
  package private(set) var committed: ResolvedNode {
    didSet { recordCheckpointMutation() }
  }

  /// Whether `committed.children` still reflects the current state of
  /// descendant `ViewNode`s.
  ///
  /// Flipped `false` when any descendant is dirtied or re-applied (via
  /// `invalidateCachedSnapshotUpward` / `invalidateAncestorCachedSnapshots`).
  /// Flipped `true` by `apply(resolved:children:)` and by successful
  /// `snapshot()` rebuilds.
  ///
  /// Also doubles as the "have I been committed at least once" flag —
  /// `init` leaves it `false` until the first `apply`, so `canReuse`
  /// correctly refuses to reuse an untouched node.
  private var isCommittedSnapshotFresh: Bool {
    reuseState.freshness.isCommittedSnapshotFresh
  }

  /// The child nodes that the most recent `apply(resolved:children:)` gave to
  /// this node.
  ///
  /// `committed.children` holds the child values of the committed
  /// `ResolvedNode`. The two lists can differ in count: a `Group` splice, a
  /// pass-through body and a capture host each give a value more or fewer
  /// children than its node has. Compare the counts before you pair the two
  /// lists by position.
  package private(set) var liveChildren: [ViewNode] {
    didSet { recordCheckpointMutation() }
  }

  /// Retained per-node state, grouped so checkpoint/restore move it as a unit
  /// (see ``PersistentState`` in ViewNodeFieldGroups.swift). The six fields are
  /// computed forwarders preserving their names and `package private(set)`.
  private var persistentState = PersistentState() {
    didSet { recordCheckpointMutation() }
  }

  package var hotReloadDeclarationNames: [StateSlotIdentifier: [String]] {
    get { persistentState.hotReloadDeclarationNames }
    set { persistentState.hotReloadDeclarationNames = newValue }
  }

  package private(set) var stateSlots: [StateSlotIdentifier: AnyStateSlot] {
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
  package private(set) var registeredHandlers: NodeHandlers {
    get { persistentState.registeredHandlers }
    set { persistentState.registeredHandlers = newValue }
  }
  package private(set) var lastHomedEntityIdentity: EntityIdentity? {
    get { persistentState.lastHomedEntityIdentity }
    set { persistentState.lastHomedEntityIdentity = newValue }
  }

  /// Whether this node has recorded any runtime registration.
  ///
  /// Reads the record where it is stored. `registeredHandlers` hands out a
  /// copy of every family's storage, and the publication walks ask this of
  /// every live node on every commit.
  package var hasRuntimeRegistrations: Bool {
    persistentState.registeredHandlers.hasRuntimeRegistrations
  }

  /// Whether this node has recorded an effect registration; read in place
  /// like ``hasRuntimeRegistrations``.
  package var hasEffectRegistrations: Bool {
    persistentState.registeredHandlers.hasEffectRegistrations
  }

  /// Whether an owner of any pointer, hover or wheel handler this node
  /// recorded lies under one of `roots`; read in place like
  /// ``hasRuntimeRegistrations``.
  package func hasPointerRegistrationOwner(
    matchingAnySubtreeRoot roots: [Identity]
  ) -> Bool {
    persistentState.registeredHandlers.pointer.handlerOwners.values.contains(where: {
      $0.matchesAnySubtreeRoot(roots)
    })
      || persistentState.registeredHandlers.pointer.hoverOwners.values.contains(where: {
        $0.matchesAnySubtreeRoot(roots)
      })
      || persistentState.registeredHandlers.pointer.wheelOwners.values.contains(where: {
        $0.matchesAnySubtreeRoot(roots)
      })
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
  /// restore move it as a unit (see ``FrameState`` in ViewNodeFieldGroups.swift).
  /// The eight fields below are computed forwarders preserving their original
  /// names and visibility; the reconciler is unchanged.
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
    // handlers have a separate capture lifetime below.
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

  private let dependencyTracker: DependencyTracker
  /// Cross-frame internal bookkeeping, grouped so checkpoint/restore move it as
  /// a unit (see ``EvaluationState`` in ViewNodeFieldGroups.swift). The five
  /// fields below are computed forwarders preserving their original names.
  private var evaluationState = EvaluationState() {
    didSet { recordCheckpointMutation() }
  }

  private var registrationCaptureDepth: Int {
    get { evaluationState.registrationCaptureDepth }
    set { evaluationState.registrationCaptureDepth = newValue }
  }
  private var runtimeRegistrationMutationGeneration: UInt64 {
    get { evaluationState.runtimeRegistrationMutationGeneration }
    set { evaluationState.runtimeRegistrationMutationGeneration = newValue }
  }
  private var evaluationDepth: Int {
    get { evaluationState.evaluationDepth }
    set { evaluationState.evaluationDepth = newValue }
  }
  private var hasCommittedPresence: Bool {
    get { evaluationState.hasCommittedPresence }
    set { evaluationState.hasCommittedPresence = newValue }
  }
  private var suppressesStructuralLifecycle: Bool {
    get { evaluationState.suppressesStructuralLifecycle }
    set { evaluationState.suppressesStructuralLifecycle = newValue }
  }
  package var focusPresentationInertSlotIdentities: Set<Identity> {
    evaluationState.focusPresentationInertSlotIdentities
  }
  package var focusPresentationValueVerifiedSlotIdentities: Set<Identity> {
    evaluationState.focusPresentationValueVerifiedSlotIdentities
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
  private var visitedFrameID: UInt64 {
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

  package init(
    viewNodeID: ViewNodeID,
    identity: Identity,
    ownerLifetimeID: NodeOwnerLifetimeID
  ) {
    self.viewNodeID = viewNodeID
    self.ownerLifetimeID = ownerLifetimeID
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

  /// Standalone-node fixture initializer. Nodes inserted into a `ViewGraph`
  /// must use the graph-issued owner lifetime that `mintFreshNode` supplies.
  package convenience init(
    viewNodeID: ViewNodeID,
    identity: Identity
  ) {
    self.init(
      viewNodeID: viewNodeID,
      identity: identity,
      ownerLifetimeID: NodeOwnerLifetimeID(rawValue: viewNodeID.rawValue)
    )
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
  private func recordDependencyTrackerMutation() {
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
      ownerGraph.nodeForOwnerLifetimeID(ownerLifetimeID) === self
    else {
      return nil
    }
    return StateOwnerHandle(
      graphScope: ownerGraph.stateGraphScopeID,
      ownerLifetime: ownerLifetimeID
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

  package func beginReuse(
    frameID: UInt64,
    invalidator: (any Invalidating)?
  ) {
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
    dependencies.formUnion(dependencyTracker.reset())
    reconcileDynamicPropertyLeases()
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

  package func hasStateSlot(
    ordinal: Int
  ) -> Bool {
    hasStateSlot(StateSlotIdentifier(ordinal: ordinal))
  }

  package func hasStateSlot(
    _ identifier: StateSlotIdentifier
  ) -> Bool {
    stateSlots[identifier] != nil
  }

  package func stateSlot<Value>(
    ordinal: Int,
    seed: @autoclosure () -> Value
  ) -> Value {
    stateSlot(StateSlotIdentifier(ordinal: ordinal), seed: seed())
  }

  package func stateSlot<Value>(
    _ identifier: StateSlotIdentifier,
    seed: @autoclosure () -> Value
  ) -> Value {
    let readKey = GraphStateSlotKey(owner: ownerLifetimeID, slot: identifier)
    let value = primedStateSlot(identifier, seed: seed())
    let version = stateSlots[identifier]?.memoReadVersion
    if let reader = ViewNodeContext.current {
      // Reader-attributed: the dependency belongs to the node actually
      // evaluating this read (which may be a descendant consuming a projected
      // binding), not the slot owner. A genuine self-read records on self
      // (reader == self == owner), exactly as before.
      reader.recordStateReadDependency(readKey, version: version)
    } else {
      // No evaluating reader in scope (a read outside resolve): record on self.
      dependencyTracker.recordStateRead(readKey, version: version)
    }

    return value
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
  private var stateSlotClaimantsThisEvaluation: [StateSlotIdentifier: StateSlotClaimRecord] =
    [:]

  /// Counts this node's evaluation windows: one for each dynamic-property
  /// update pass, each outermost body evaluation, and each time the node is
  /// installed as the current node while it is idle (a layout-realized
  /// closure, a producer replay). It only grows. A checkpoint carries the
  /// value but restoring one never writes it back, so for one node lifetime
  /// two equal values always name one window.
  private var stateSlotClaimWindow: UInt64 = 0

  /// Opens a claim window for work that runs on this node outside its update
  /// pass and its body evaluation. ``ViewNodeContext`` calls this for every
  /// installation, so any scope in which a wrapper can claim a slot has
  /// opened a window first.
  package func openStateSlotClaimWindowIfIdle() {
    if evaluationDepth == 0 {
      stateSlotClaimWindow &+= 1
    }
  }

  /// Whether this node hosts authored dynamic-property state: a materialized
  /// slot, or a slot claim any update pass has recorded on it. The update
  /// pass claims every discovered `@State`/`@FocusState`/`@GestureState`
  /// before the body runs, so a claim proves authored state even when no
  /// body read has materialized the slot yet — a body whose only reads sit
  /// in a layout-realized closure (`GeometryReader` content) or an action
  /// (`.onChange`) materializes nothing until the frame tail. Consumers that
  /// decide whether a node is an authored state owner (the single-child
  /// flattening tiebreak in `ViewGraph.reindexIdentity`) must read this, not
  /// `stateSlots.isEmpty`: the materialization proxy misclassified such a
  /// node as a stranded chain interior and reclaimed it at the finalize
  /// barrier after the tail had already bound bindings and materialized the
  /// slot on it. Backed by the persistent `hostsAuthoredStateClaims` latch,
  /// not the per-evaluation claim table: `pushEvaluationDepth` clears that table
  /// after the update pass, before the body, so it is empty by reindex time.
  package var hostsAuthoredStateSlots: Bool {
    !stateSlots.isEmpty || persistentState.hostsAuthoredStateClaims
  }

  /// Records that `claimant` bound `identifier` on this node.
  ///
  /// The claim belongs to the evaluation that makes it. `evaluatingNode` is
  /// the node installed as current: this owner, unless the wrapper was read
  /// under an enclosing scope from another node's evaluation.
  package func recordStateSlotClaim(
    _ identifier: StateSlotIdentifier,
    claimant: ObjectIdentifier,
    wrapperDescription: String,
    evaluatingNode: ViewNode
  ) {
    if !persistentState.hostsAuthoredStateClaims {
      persistentState.hostsAuthoredStateClaims = true
    }
    let claim = StateSlotClaimRecord(
      claimant: claimant,
      wrapperDescription: wrapperDescription,
      evaluatingNode: evaluatingNode.ownerLifetimeID,
      evaluatingNodeWindow: evaluatingNode.stateSlotClaimWindow,
      ownerWindow: isEvaluating ? stateSlotClaimWindow : nil
    )
    guard let existing = stateSlotClaimantsThisEvaluation[identifier],
      existing.claimant != claimant,
      claim.sharesEvaluation(with: existing)
    else {
      // No earlier claim, the same wrapper again, or a record an earlier
      // evaluation left behind: this claim is the current one.
      stateSlotClaimantsThisEvaluation[identifier] = claim
      return
    }
    // The wrapper descriptions classify the collision at a glance: two
    // app-authored composed wrappers point at the DynamicProperty guidance,
    // while two framework-primitive claimants (e.g. a ScrollView's own
    // @State) indicate the framework routed two distinct containers through
    // one node — an identity-aliasing defect to report, not an app-side fix.
    ownerGraph?.recordFrameRuntimeIssue(
      RuntimeIssue(
        severity: .warning,
        code: .State.duplicateSlotClaim,
        message:
          "Two wrapper instances (\(existing.wrapperDescription) and "
          + "\(wrapperDescription)) claimed one state slot \(identifier) on "
          + "\(identity.path.isEmpty ? "$root" : identity.path) "
          + "(node \(ObjectIdentifier(self)), evaluation depth \(evaluationDepth)) "
          + "in a single evaluation; they silently share storage. For a composed "
          + "app wrapper, conform it to DynamicProperty so each instance gets "
          + "path-qualified storage. If both claimants are framework-declared "
          + "state, two containers were routed through one node — please report "
          + "this to SwiftTUI.",
        identity: identity
      )
    )
  }

  /// Slot access without read attribution. Runtime plumbing that must reach
  /// the storage without becoming a recorded reader uses this — the
  /// `@FocusState` location's storage resolution and its prime touch: a body
  /// that merely *projects* a binding hosts the slot but presents nothing
  /// derived from it, and attributing that touch as a read would put the
  /// owner in every runtime flip's invalidation set, re-broadening the
  /// reader-attributed cone to the owner's whole subtree.
  package func primedStateSlot<Value>(
    ordinal: Int,
    seed: @autoclosure () -> Value
  ) -> Value {
    primedStateSlot(StateSlotIdentifier(ordinal: ordinal), seed: seed())
  }

  package func primedStateSlot<Value>(
    _ identifier: StateSlotIdentifier,
    seed: @autoclosure () -> Value
  ) -> Value {
    if DormantStateSlotPolicyScope.current.survivesDormancy {
      HotReloadSchemaCapture.current?.record(self, slot: identifier, type: Value.self)
    }
    var slot = stateSlots[identifier] ?? .init()
    if !slot.isInitialized,
      let replayed: Value = ownerGraph?.restoredHotReloadValue(for: identity, slot: identifier)
    {
      slot.initializeIfNeeded(with: replayed)
    } else {
      slot.initializeIfNeeded(with: seed())
    }
    stateSlots[identifier] = slot

    guard slot.stores(Value.self) else {
      let slotTypes = stateSlots.keys
        .sorted { ($0.ordinal, $0.path.description) < ($1.ordinal, $1.path.description) }
        .map { key in
          "\(key):\(stateSlots[key]?.storedTypeDescription ?? "missing")"
        }.joined(separator: ", ")
      fatalError(
        """
        State slot type mismatch on node \(identity) slot \(identifier). \
        Expected \(Value.self), found \(slot.storedTypeDescription). \
        Two wrappers with distinct value types are claiming one slot — for a \
        wrapper composed inside a helper type, conform the helper to \
        DynamicProperty so each instance gets path-qualified storage. \
        Slots: [\(slotTypes)]
        """
      )
    }

    return slot.value(as: Value.self)
  }

  /// Records a state-read dependency on *this* node's tracker. The reader evaluating
  /// the body records the dependency even when another node owns the slot.
  package func recordStateReadDependency(
    _ key: GraphStateSlotKey, version: StateValueIdentity? = nil
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordStateRead(key, version: version)
    #if DEBUG
      if BodyChangeScope.current?.tracker === ownerGraph?.debugBodyChanges {
        BodyChangeScope.current?.stateRead(key)
      }
    #endif
  }

  package func recordObservationCertificate(_ certificate: MemoObservationCertificate) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordObservationCertificate(certificate)
  }

  package func setStateSlot<Value>(
    ordinal: Int,
    value: Value,
    invalidationIdentity: Identity? = nil,
    certifiedInvalidationIdentities: Set<Identity>? = nil
  ) {
    setStateSlot(
      StateSlotIdentifier(ordinal: ordinal),
      value: value,
      invalidationIdentity: invalidationIdentity,
      certifiedInvalidationIdentities: certifiedInvalidationIdentities
    )
  }

  package func setStateSlot<Value>(
    _ identifier: StateSlotIdentifier,
    value: Value,
    invalidationIdentity: Identity? = nil,
    certifiedInvalidationIdentities: Set<Identity>? = nil
  ) {
    var slot = stateSlots[identifier] ?? .init()
    let didChange = slot.set(value)
    stateSlots[identifier] = slot
    if didChange {
      let key = GraphStateSlotKey(owner: ownerLifetimeID, slot: identifier)
      ownerGraph?.scheduleEvaluationForStateChange(key)
      let invalidationIdentities = stateChangeInvalidationIdentities(
        for: key,
        explicit: invalidationIdentity,
        certified: certifiedInvalidationIdentities
      )
      InvalidationSourceTrace.note("state-write", invalidationIdentities)
      let animationRequest = AnimationContextStorage.currentRequest
      let batchID = AnimationContextStorage.currentBatchID
      let tracksVelocity = AnimationContextStorage.currentTracksVelocity
      if animationRequest != .inherit || batchID != nil || tracksVelocity,
        let animationAware = invalidator as? any AnimationAwareInvalidating
      {
        AnimationContextStorage.currentCompletionScope?.didSubmitInvalidation = true
        animationAware.requestInvalidation(
          of: invalidationIdentities,
          animation: animationRequest,
          batchID: batchID,
          isContinuous: AnimationContextStorage.currentIsContinuous,
          customValues: AnimationContextStorage.currentCustomValues,
          tracksVelocity: tracksVelocity
        )
      } else {
        // A continuity-only scope takes this branch on purpose: with no
        // animation intent the segment would be non-explicit and dropped
        // at append, so there is nothing for the flag to ride.
        invalidator?.requestInvalidation(of: invalidationIdentities)
      }
    }
  }

  /// Stores runtime-synchronized slot bookkeeping without issuing the generic
  /// state-write invalidation. The mutation still enters graph dirty/checkpoint
  /// currency; the caller is responsible for issuing its own scoped external
  /// invalidation when the runtime-visible value changed.
  @discardableResult
  package func setStateSlotRecordingMutationWithoutGenericInvalidation<Value>(
    _ identifier: StateSlotIdentifier,
    value: Value
  ) -> Bool {
    var slot = stateSlots[identifier] ?? .init()
    let didChange = slot.set(value)
    stateSlots[identifier] = slot
    if didChange {
      ownerGraph?.recordStateMutation(
        GraphStateSlotKey(owner: ownerLifetimeID, slot: identifier)
      )
    }
    return didChange
  }

  /// The identities to invalidate for a state-slot write: the genuine readers
  /// recorded for this slot, so a disjoint subtree (such as a sheet/palette
  /// background that only *projects* the binding) is spared — completing the
  /// read-side attribution in ``stateSlot(ordinal:seed:)``. Without this, the
  /// owner identity would be invalidated and `conflictsWithInvalidation` would
  /// block the whole background as an ancestor, defeating reader attribution on
  /// open. Falls back to the owner identity when no readers were recorded
  /// (deferred / conditional reads, or no owning graph) so a change is never
  /// dropped.
  ///
  /// `certified`, when provided, replaces reader attribution entirely: the
  /// caller certifies that these identities cover every subtree whose
  /// resolved output can differ because of this write, *beyond the owner's
  /// own re-evaluation* (which rides `scheduleEvaluationForStateChange` regardless).
  /// This narrows a self-read presentation slot whose reading owner is a
  /// near-root container — reader attribution would conflict-deny the
  /// owner's whole descendant cone — down to the chrome the write actually
  /// changes (`TabView`'s stored strip-focus index). It applies only when
  /// every certified identity reaches live graph work at or below itself; a
  /// tree that never materialized them (a custom style that does not stamp
  /// the route identities) keeps the reader-attributed broad cone, because
  /// certified identities with no live subtree would deny no reuse while the
  /// queue boundary remapped them onto an ancestor.
  private func stateChangeInvalidationIdentities(
    for key: GraphStateSlotKey,
    explicit: Identity?,
    certified: Set<Identity>? = nil
  ) -> Set<Identity> {
    let ownerIdentity = explicit ?? identity
    guard let ownerGraph else {
      return [ownerIdentity]
    }
    let readers = ownerGraph.stateDependentIdentities(for: key)
    if let certified, !certified.isEmpty,
      // Certification covers subtrees beyond the owner's own re-run. A
      // reader on any OTHER node needs its own invalidation, which the
      // certified set cannot promise to include — interior-hosting seams can
      // store the slot on an ancestor evaluator's node while the control's
      // body records the read on its own node — so foreign readers keep
      // reader attribution.
      readers.subtracting([identity]).isEmpty,
      ownerGraph.allIdentitiesReachLiveSubtrees(certified)
    {
      return certified
    }
    return readers.isEmpty ? [ownerIdentity] : readers
  }

  /// Stores a value in a state slot without triggering invalidation or
  /// dirtying the graph.  Used by ``ValueAnimationModifier`` to remember
  /// the previous watched value during resolve without causing a
  /// re-resolve cycle.
  package func setStateSlotSilently<Value>(
    ordinal: Int,
    value: Value
  ) {
    var slot = stateSlots[StateSlotIdentifier(ordinal: ordinal)] ?? .init()
    _ = slot.set(value)
    stateSlots[StateSlotIdentifier(ordinal: ordinal)] = slot
  }

  package func stateSlotStorage(
    ordinal: Int
  ) -> AnyStateSlot? {
    stateSlotStorage(StateSlotIdentifier(ordinal: ordinal))
  }

  package func stateSlotStorage(
    _ identifier: StateSlotIdentifier
  ) -> AnyStateSlot? {
    stateSlots[identifier]
  }

  package func restoreStateSlot(
    ordinal: Int,
    slot: AnyStateSlot
  ) {
    stateSlots[StateSlotIdentifier(ordinal: ordinal)] = slot
  }

  package func restoreStateSlot(
    _ identifier: StateSlotIdentifier,
    slot: AnyStateSlot
  ) {
    stateSlots[identifier] = slot
  }

  package func resetStateSlots() {
    stateSlots.removeAll(keepingCapacity: false)
    hotReloadDeclarationNames.removeAll(keepingCapacity: false)
  }

  /// Like ``resetStateSlots()`` but preserves the slots this node has already
  /// *read* during the current frame's evaluation.
  ///
  /// Entity-routing's foreign-occupant reset
  /// (``ViewGraph/prepareEntityRoutedOwner(_:for:)``) fires mid-resolve when a
  /// collapsed `.id("owner-\(generation)")` chain fuses its churning entity
  /// onto the ENCLOSING view's own node — the node that also holds that view's
  /// authored `@State`. That authored state was read to build the `.id` value
  /// (and the rest of the body) *before* the `.id` modifier resolved, so it is
  /// present in `dependencyTracker.currentDependencies.stateSlotReads` keyed to
  /// this node; the re-identified content's own slots are read strictly *after*
  /// this runs (the content resolves in `content.resolveOwnedWork`, downstream of
  /// the reset). A full ``resetStateSlots()`` would wipe the enclosing state and
  /// oscillate it back to its seed every frame. Sparing the already-read,
  /// self-owned slots keeps the enclosing `@State` alive while still freshening
  /// the arriving content's slots. When no self-owned slot has been read yet
  /// (the churning entity folded onto a genuinely separate content node — the
  /// deliberate transparent-chain-collapse fold), this is a full reset.
  package func resetStateSlotsSparingReadThisFrame() {
    let readSlotsOwnedBySelf = Set(
      dependencyTracker.currentDependencies.stateSlotReads.lazy
        .filter { $0.owner == self.ownerLifetimeID }
        .map(\.slot)
    )
    guard !readSlotsOwnedBySelf.isEmpty else {
      resetStateSlots()
      return
    }
    stateSlots = stateSlots.filter { readSlotsOwnedBySelf.contains($0.key) }
    hotReloadDeclarationNames = hotReloadDeclarationNames.filter {
      readSlotsOwnedBySelf.contains($0.key)
    }
  }

  package func markDirty() {
    let wasDirty = isDirty
    isDirty = true
    if !wasDirty {
      invalidateCachedSnapshotUpward()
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

  /// Withdraws the committed subtree's runtime-ID stamp claim so the next
  /// apply takes the slow restamping path. Entity routing calls this when it
  /// adopts this node across identities: the committed value's positional
  /// stamp pairing is no longer verified against the node's next live
  /// children.
  package func withdrawCommittedStampClaim() {
    committed.markSubtreeRuntimeNodeIDsUnstamped()
  }

  package func recordEnvironmentRead(
    _ key: ObjectIdentifier
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordEnvironmentRead(key)
    #if DEBUG
      if BodyChangeScope.current?.tracker === ownerGraph?.debugBodyChanges {
        BodyChangeScope.current?.environmentRead(key)
      }
    #endif
  }

  package func recordEnvironmentWrite(
    _ key: ObjectIdentifier
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordEnvironmentWrite(key)
  }

  package func recordObservableRead(
    _ key: ObjectIdentifier
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordObservableRead(key)
  }

  package func recordFocusComparisonTargets(
    _ targets: Set<Identity>
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordFocusComparisonTargets(targets)
  }

  package func requestInvalidation() {
    InvalidationSourceTrace.note("node-request", [identity])
    ownerGraph?.scheduleEvaluation(of: [identity])
    invalidator?.requestInvalidation(of: [identity])
  }

  /// Test seam: counts reader-attributed runtime state-flip invalidations
  /// (``invalidateStateSlotReadersForRuntimeChange``) so tests can pin that a
  /// runtime-applied `@FocusState` value lands exactly once per genuine
  /// change — a re-fire means a re-hosted slot re-seeded from its authored
  /// default and treated the unchanged runtime value as a change.
  @MainActor
  package enum RuntimeStateFlipProbe {
    // Test instrumentation only (F118): the per-flip increment compiles out
    // of release, so the probe costs nothing where no test reads it.
    package private(set) static var count = 0
    package static func record() {
      #if DEBUG
        count += 1
      #endif
    }
    package static func reset() {
      #if DEBUG
        count = 0
      #endif
    }
  }

  /// Reader-attributed invalidation for a runtime-applied state-slot change
  /// (a `@FocusState` flip applied by focus-sync's binding re-derive). The
  /// invalidated set is the receiving `.focused()` registration identity
  /// (`registrationScope` — its re-resolve refreshes the registry's captured
  /// `isSelected`/`hasPendingRequest`, and the ancestor-chain conflict
  /// denial reaches the hosting node that re-runs it) plus the slot's
  /// recorded genuine value readers (a body that read the value recomputes).
  /// The owner's whole identity cone — which blanketed every sibling of the
  /// bound control — is used only as a fallback when neither exists, so a
  /// change is never dropped.
  package func invalidateStateSlotReadersForRuntimeChange(
    _ identifier: StateSlotIdentifier,
    registrationScope: Identity?
  ) {
    let key = GraphStateSlotKey(owner: ownerLifetimeID, slot: identifier)
    var invalidationIdentities =
      ownerGraph?.stateDependentIdentities(for: key) ?? []
    if let registrationScope {
      invalidationIdentities.insert(registrationScope)
    }
    if invalidationIdentities.isEmpty {
      invalidationIdentities = [identity]
    }
    RuntimeStateFlipProbe.record()
    InvalidationSourceTrace.note("runtime-state-flip", invalidationIdentities)
    ownerGraph?.scheduleEvaluation(of: invalidationIdentities)
    invalidator?.requestInvalidation(of: invalidationIdentities)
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

  /// The memo shadow oracle's stricter form of the memo gate's predicate:
  /// whether this node would pass the retained-reuse guards *except* for the
  /// dirty / invalidation-intersection veto (present, snapshot-fresh,
  /// island-fresh, reuse support, reuse-equivalent transaction) **and** its
  /// committed environment snapshot equals `environment` as a whole. The
  /// production gate does not call this: it settles the environment last, by a
  /// classified verdict.
  package func canMemoReuseWithEqualEnvironment(
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot
  ) -> Bool {
    canMemoReuse(transaction: transaction)
      && committed.environmentSnapshot == environment
  }

  /// The memo gate's predicate: whether this node would pass the
  /// retained-reuse guards *except* for the dirty / invalidation-intersection
  /// veto — the conjuncts that make a memoized skip safe (present,
  /// snapshot-fresh, island-fresh, reuse support, reuse-equivalent
  /// transaction). ANDed with view-value equality and a deps-clean check by
  /// the memo gate.
  ///
  /// Environment is deliberately absent: the gate replaces whole-snapshot
  /// equality with a *classified* verdict over the typed diff (the
  /// reader-scoped toleration), and must not pay for — or be vetoed by — the
  /// equality it is deliberately relaxing.
  /// ``canMemoReuseWithEqualEnvironment(environment:transaction:)`` adds that
  /// equality back for the shadow oracle.
  package func canMemoReuse(
    transaction: TransactionSnapshot
  ) -> Bool {
    wasPresentAtFrameStart
      && reuseState.freshness.canServeMemo
      && committed.supportsRetainedReuse
      && committed.transactionSnapshot.isReuseEquivalent(to: transaction)
  }

  /// Whether the node recorded no `@State`/`@Observable`/`@Environment` reads
  /// when it was last resolved — the strictest memo-reuse subset whose output is
  /// a pure function of its view value and environment.
  ///
  /// This indexes only *explicitly attributed* reads. An `@Observable` model read
  /// directly (not via a `Bindable` projection) is tracked by
  /// `withObservationTracking`, not recorded here — so it can report `true` while
  /// still depending on observable state. That case is covered by the `!isDirty`
  /// conjunct the memo gate ANDs alongside this one (an observable mutation dirties
  /// the node before the next frame). Any future memo path MUST keep that `!isDirty`
  /// co-guard; this property alone is not a complete dependency oracle.
  package var hasNoRecordedDependencies: Bool {
    dependencies.stateSlotReads.isEmpty
      && dependencies.observableReads.isEmpty
      && dependencies.environmentReads.isEmpty
  }

  /// A collapsed value does not subsume the evaluator that owns its reads.
  /// Retain that authored owner just as we retain an owner with state slots.
  package var hasAuthoredDependencies: Bool {
    !hasNoRecordedDependencies || !dependencies.observationCertificates.isEmpty
  }

  /// Whether the node's recorded dependencies are all *covered by the memo
  /// gate's other conjuncts* or current read certificates. State versions and
  /// observation registration currency must still match; environment reads
  /// must not name an uncovered key.
  ///
  /// `@Environment` reads of keys carried by `environmentSnapshot` ARE allowed:
  /// the gate's environment verdict either finds the whole snapshot equal or
  /// proves that every key that differs is one no node in the subtree reads,
  /// so those reads necessarily return the same value.
  /// This widens reuse to the layout containers (`VStack`/`HStack`/…) that read
  /// layout environment — exactly the boundaries where reusing a whole subtree
  /// pays.
  ///
  /// `uncoveredEnvironmentKeys` names the environment keys deliberately *excluded*
  /// from `environmentSnapshot` equality — the focus/press runtime side-fields
  /// (`focusedIdentity`/`pressedIdentity`), which change every focus move and
  /// would otherwise env-mismatch the whole tree. A read of one is NOT verified
  /// by the snapshot, so it disqualifies the node: focus/press correctness is
  /// enforced by the run loop's retained-reuse suppression scope, which the gate
  /// sits behind in the live path but which the one-shot renderer does not
  /// compute — so a focus reader must never be memo-reused on view-value +
  /// snapshot equality alone.
  ///
  /// State certificates name owner lifetimes and immutable scalar replacement
  /// tokens. Observation certificates require live, unfired registrations,
  /// including fires that have not yet reached the graph's dirty queue.
  package func hasNoMemoUncoveredDependencies(
    uncoveredEnvironmentKeys: Set<ObjectIdentifier>
  ) -> Bool {
    hasCurrentMemoReadCertificates
      && dependencies.environmentReads.isDisjoint(with: uncoveredEnvironmentKeys)
  }

  package var hasCurrentMemoReadCertificates: Bool {
    guard !dependencies.hasUncertifiedObservableReads,
      dependencies.observableReads.isEmpty || !dependencies.observationCertificates.isEmpty
    else { return false }
    guard dependencies.observationCertificates.allSatisfy(\.isCurrent) else {
      #if DEBUG
        // A fired certificate can deny reuse before mailbox delivery. The
        // certificate is lifetime-scoped; no property name is available.
        if dependencies.observationCertificates.contains(where: {
          $0.observedChangeWhileRegistered?() == true
        }) {
          ownerGraph?.debugBodyChanges.note(.observation, owner: ownerLifetimeID)
        }
      #endif
      return false
    }
    for key in dependencies.stateSlotReads {
      guard let version = dependencies.stateReadCertificates[key]?.version,
        let owner = ownerGraph?.nodeForOwnerLifetimeID(key.owner),
        owner.stateSlotStorage(key.slot)?.memoReadVersion === version
      else { return false }
    }
    return true
  }

  package func canReuse(
    frameID: UInt64,
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot
  ) -> Bool {
    prepareForFrame(frameID)
    return wasPresentAtFrameStart
      && !wasVisitedThisFrame
      && !isDirty
      && reuseState.freshness.canServeValueBlind
      && committed.supportsRetainedReuse
      && committed.environmentSnapshot == environment
      // Compare resolve-time transaction *intent* (animation request + batch),
      // not the full snapshot: the per-frame `debugSignature` (the frame's cause
      // summary) otherwise changes every frame and defeats retained reuse for
      // subtrees disjoint from the invalidation. See `TransactionSnapshot.isReuseEquivalent`.
      && committed.transactionSnapshot.isReuseEquivalent(to: transaction)
  }

  /// Diagnostic mirror of ``canReuse(frameID:environment:transaction:)``:
  /// returns the first failing condition as a label, or `nil` if `canReuse`
  /// would succeed (so the caller can attribute the denial to invalidation
  /// intersection instead). For `env-mismatch` it records the specific differing
  /// environment keys into ``ReuseDenialTrace``. Used only when the trace is on.
  package func canReuseDenialReason(
    frameID: UInt64,
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot
  ) -> ReuseDenialReason? {
    prepareForFrame(frameID)
    if !wasPresentAtFrameStart { return .notPresent }
    if wasVisitedThisFrame { return .visited }
    if isDirty { return .dirty }
    if let freshnessDenial = reuseState.freshness.valueBlindDenialReason {
      return freshnessDenial
    }
    if !committed.supportsRetainedReuse { return .noRetainedSupport }
    if committed.environmentSnapshot != environment {
      recordEnvironmentSnapshotDiff(committed.environmentSnapshot, environment)
      return .envMismatch
    }
    if !committed.transactionSnapshot.isReuseEquivalent(to: transaction) {
      return .transaction
    }
    return nil
  }

  private func recordEnvironmentSnapshotDiff(
    _ committed: EnvironmentSnapshot,
    _ current: EnvironmentSnapshot
  ) {
    guard ReuseDenialTrace.isEnabled else { return }
    if committed.debugSignature != current.debugSignature {
      ReuseDenialTrace.recordEnvironmentKeyDiff("debugSignature")
    }
    if committed.style != current.style {
      ReuseDenialTrace.recordEnvironmentKeyDiff("style")
    }
    for key in committed.differingValueDebugNames(from: current) {
      ReuseDenialTrace.recordEnvironmentKeyDiff("val:\(key)")
    }
  }

  package func beginRegistrationCapture() {
    if registrationCaptureDepth == 0 {
      let propertySources = registeredHandlers.focusBinding.sources
      registeredHandlers.reset()
      registeredHandlers.focusBinding.sources = propertySources
      recordRuntimeRegistrationMutation()
    }
    registrationCaptureDepth += 1
  }

  package func endRegistrationCapture() {
    guard registrationCaptureDepth > 0 else {
      return
    }
    registrationCaptureDepth -= 1
    if registrationCaptureDepth == 0 {
      // A capture that records no replacement handlers still changed the
      // closure-bearing source of truth when `beginRegistrationCapture`
      // reset it. Some transparent/group/capture-host evaluations splice
      // their resolved value into another node and never call `apply` on this
      // recording node, so close the zero-registration path here as well.
      refreshCommittedHandlerInventory()
    }
  }

  /// Raises the duplicate-registration soundness alarm (F104) when a
  /// single-slot family records `identity` twice within one **active**
  /// capture session — the only window where the record was provably reset,
  /// so an existing entry means two authored registrations collided and the
  /// second silently replaced the first. Out-of-session record writes (the
  /// F63 toolbar-refresh path writes into a dormant node's persistent
  /// record) see the *previous frame's* entry — designed refresh, not a
  /// collision — and are exempt.
  private func flagDuplicateRecordIfInCaptureSession(
    family: String,
    identity: Identity,
    hasExistingEntry: @autoclosure () -> Bool
  ) {
    guard registrationCaptureDepth > 0,
      ownerGraph?.frameSampling.soundnessOracles == true,
      hasExistingEntry()
    else { return }
    SoundnessProbeConfiguration.recordDuplicateRegistrationOverwrite(
      "\(family) for '\(identity.path)' recorded twice within one capture session; last write wins (F104)"
    )
  }

  /// A registration captured during this resolve, never a previous-frame chain.
  package func hasCurrentActionRegistration(identity: Identity) -> Bool {
    registrationCaptureDepth > 0 && registeredHandlers.action.registrations[identity] != nil
  }

  /// An explicitly composed action replaces the record with a closure that
  /// retains and delegates to the prior contribution. Ordinary duplicate
  /// primitive registrations still go through the F104 alarm below.
  package func recordComposedActionRegistration(
    identity: Identity, registration: LocalActionRegistry.Registration
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordAction(
      identity: identity, handler: registration.handler,
      accessibilityHandler: registration.accessibilityHandler,
      hasActivationHandler: registration.hasActivationHandler,
      followUpInvalidationIdentity: registration.followUpInvalidationIdentity)
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordActionRegistration(
    identity: Identity,
    handler: @escaping LocalActionRegistry.Handler,
    accessibilityHandler: LocalActionRegistry.AccessibilityHandler? = nil,
    followUpInvalidationIdentity: Identity?
  ) {
    flagDuplicateRecordIfInCaptureSession(
      family: "action handler",
      identity: identity,
      hasExistingEntry: registeredHandlers.action.registrations[identity] != nil
    )
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordAction(
      identity: identity,
      handler: handler,
      accessibilityHandler: accessibilityHandler,
      followUpInvalidationIdentity: followUpInvalidationIdentity
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordActionRegistration(
    identity: Identity,
    handler: @escaping LocalActionRegistry.Handler,
    accessibilityHandler: LocalActionRegistry.AccessibilityHandler? = nil,
    followUpInvalidationIdentity: Identity?,
    owner: RuntimeRegistrationOwnerKey
  ) {
    flagDuplicateRecordIfInCaptureSession(
      family: "action handler",
      identity: identity,
      hasExistingEntry: registeredHandlers.action.registrations[identity] != nil
    )
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordAction(
      identity: identity,
      handler: handler,
      accessibilityHandler: accessibilityHandler,
      followUpInvalidationIdentity: followUpInvalidationIdentity,
      owner: owner
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordKeyPressHandlerRegistration(
    identity: Identity,
    ordinal: UInt64,
    phase: LocalKeyHandlerRegistry.KeyPressPhase = .control,
    requiresFocusedTarget: Bool = false,
    handler: @escaping LocalKeyHandlerRegistry.KeyPressHandler
  ) {
    recordKeyPressHandlerRegistration(
      identity: identity, ordinal: ordinal,
      registration: .init(
        phase: phase, requiresFocusedTarget: requiresFocusedTarget, handler: handler)
    )
  }

  package func recordKeyPressHandlerRegistration(
    identity: Identity,
    ordinal: UInt64,
    registration: LocalKeyHandlerRegistry.KeyPressRegistration
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordKeyPressHandler(
      identity: identity,
      ordinal: ordinal,
      registration: registration
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordPasteHandlerRegistration(
    identity: Identity,
    ordinal: UInt64,
    handler: @escaping LocalKeyHandlerRegistry.PasteHandler
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordPasteHandler(
      identity: identity,
      ordinal: ordinal,
      handler: handler
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordTerminationHandlerRegistration(
    identity: Identity,
    handler: @escaping LocalTerminationRegistry.Handler
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordTerminationHandler(
      identity: identity,
      handler: handler
    )
  }

  package func recordPointerHandlerRegistration(
    routeID: RouteID,
    structuralKey: Identity? = nil,
    handler: @escaping LocalPointerHandlerRegistry.Handler
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordPointerHandler(
      routeID: routeID,
      structuralKey: structuralKey,
      handler: handler
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordPointerHoverHandlerRegistration(
    routeID: RouteID,
    structuralKey: Identity? = nil,
    handler: @escaping LocalPointerHandlerRegistry.HoverHandler
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordPointerHoverHandler(
      routeID: routeID,
      structuralKey: structuralKey,
      handler: handler
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordPointerWheelHandlerRegistration(
    routeID: RouteID,
    structuralKey: Identity? = nil,
    handler: @escaping LocalPointerHandlerRegistry.Handler
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordPointerWheelHandler(
      routeID: routeID,
      structuralKey: structuralKey,
      handler: handler
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordGestureRegistration(
    identity: Identity,
    structuralKey: Identity? = nil,
    recognizer: AnyGestureRecognizer
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordGesture(
      identity: identity,
      structuralKey: structuralKey,
      recognizer: recognizer
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func gestureRegistration(
    for identity: Identity
  ) -> AnyGestureRecognizer? {
    registeredHandlers.gesture.recognizers[identity]
  }

  package func recordGestureStateBinding(
    identity: Identity,
    binding: AnyGestureStateBinding
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordGestureStateBinding(
      identity: identity,
      binding: binding
    )
  }

  // The focus-family recorders stamp `ownerIdentity` with the recording
  // node's identity: focus snapshots can be published at identities DETACHED
  // from every structural root (an exact `.id(_:)`), and the commit's
  // `removeSubtrees` needs the owner to clear them before the scoped restore
  // re-appends this node's snapshots — identity-prefix matching alone leaves
  // detached entries stacking one copy per scoped commit (the F04
  // registration-publication oracle's live=3 vs rebuilt=1 finding).

  package func recordDefaultFocus(
    _ registration: DefaultFocusScopeRegistrationSnapshot
  ) {
    var registration = registration
    registration.ownerIdentity = registration.ownerIdentity ?? identity
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordDefaultFocus(registration)
  }

  package func recordDefaultFocus(
    _ registration: DefaultFocusCandidateRegistrationSnapshot
  ) {
    var registration = registration
    registration.ownerIdentity = registration.ownerIdentity ?? identity
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordDefaultFocus(registration)
  }

  package func recordFocusBindingRegistration(
    _ registration: FocusBindingRegistrationSnapshot
  ) {
    var registration = registration
    registration.ownerIdentity = registration.ownerIdentity ?? identity
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordFocusBinding(registration)
  }

  package func recordFocusBindingSource(_ source: FocusBindingSourceRegistration) {
    var source = source
    source.ownerIdentity = source.ownerIdentity ?? identity
    recordRuntimeRegistrationMutation()
    registeredHandlers.focusBinding.sources.append(source)
  }

  package func recordFocusedValuesRegistration(
    _ registration: FocusedValuesRegistrationSnapshot
  ) {
    var registration = registration
    registration.ownerIdentity = registration.ownerIdentity ?? identity
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordFocusedValues(registration)
  }

  package func recordScrollPositionRegistration(
    _ registration: ScrollPositionRegistrationSnapshot
  ) {
    var registration = registration
    registration.ownerViewNodeID = registration.ownerViewNodeID ?? viewNodeID
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordScrollPosition(registration)
  }

  package func recordLifecycleAppearRegistration(
    _ registration: LifecycleHandlerRegistration
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordLifecycleAppear(
      registration
    )
    noteEffectRegistrationOwnership()
  }

  package func recordLifecycleDisappearRegistration(
    _ registration: LifecycleHandlerRegistration
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordLifecycleDisappear(
      registration
    )
    noteEffectRegistrationOwnership()
  }

  package func recordLifecycleChangeRegistration(
    _ registration: LifecycleHandlerRegistration
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordLifecycleChange(
      registration
    )
    noteEffectRegistrationOwnership()
  }

  package func recordTaskRegistration(
    identity: Identity,
    registration: TaskRegistration
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordTask(
      identity: identity,
      registration: registration
    )
    noteEffectRegistrationOwnership()
  }

  package func recordPreferenceObservationRegistration(
    _ registration: PreferenceObservationRegistrationSnapshot
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordPreferenceObservation(registration)
    noteEffectRegistrationOwnership()
  }

  package func recordCommandRegistration(
    _ registration: CommandRegistrySnapshot
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordCommand(registration)
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordDropDestinationRegistration(
    _ registration: DropDestinationRegistrySnapshot
  ) {
    for identity in registration.handlersByScope.keys {
      flagDuplicateRecordIfInCaptureSession(
        family: "drop destination",
        identity: identity,
        hasExistingEntry: registeredHandlers.dropDestination.handlersByScope[identity] != nil
      )
    }
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordDropDestination(registration)
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  private func recordRuntimeRegistrationMutation() {
    // 64-bit wraparound is deliberately unguarded (F122): unreachable in practice, and the generation-equality oracles assume no value reuse — do not narrow the width.
    runtimeRegistrationMutationGeneration &+= 1
  }

  /// Resolve capture finalizes the inventory in `apply`/`endRegistrationCapture`.
  /// Toolbar action refresh and cross-node gesture aggregation can also write
  /// records outside that capture window, so keep an already-committed artifact
  /// exact at those unconditional registration seams.
  private func refreshCommittedHandlerInventoryOutsideCapture() {
    guard registrationCaptureDepth == 0 else {
      return
    }
    refreshCommittedHandlerInventory()
  }

  private func refreshCommittedHandlerInventory() {
    let inventory = registeredHandlers.committedHandlerInventory
    guard committed.handlerInventory != inventory else {
      return
    }
    committed.handlerInventory = inventory
    invalidateAncestorCachedSnapshots()
  }

  /// Repairs only the derived handler-bookkeeping projection in this node's
  /// committed value tree. Structural child values deliberately remain lazily
  /// rewired after teardown.
  package func reconcileCommittedHandlerInventory(
    inventoryForRuntimeNodeID: (ViewNodeID) -> CommittedHandlerInventory?
  ) {
    committed.reconcileCommittedHandlerInventory(
      inventoryForRuntimeNodeID: inventoryForRuntimeNodeID
    )
  }

  /// Enrolls this node in the graph's effect-owner index (F148) so the
  /// always-full effect republication finds it without walking every live
  /// node. Every path that can flip `hasEffectRegistrations` to `true` must
  /// call this: the lifecycle/task/preference-observation record methods
  /// above and `adoptRuntimeRegistrations`. Graph-less nodes (bare test
  /// fixtures) have no republication to enroll in.
  private func noteEffectRegistrationOwnership() {
    ownerGraph?.noteEffectRegistrationOwner(viewNodeID)
  }

  package func runtimeRegistrationFingerprintEntry()
    -> RuntimeRegistrationNodeFingerprint?
  {
    guard hasRuntimeRegistrations else {
      return nil
    }
    return RuntimeRegistrationNodeFingerprint(
      viewNodeID: viewNodeID,
      subtreeRoot: identity,
      resolvedIdentity: resolvedIdentity,
      mutationGeneration: runtimeRegistrationMutationGeneration
    )
  }

  package func restoreRuntimeRegistrations(
    into registrations: RuntimeRegistrationSet
  ) {
    // Explicit work list, never per-level recursion — this walk is subtree-
    // height deep and reachable from reuse paths that need their own bounded-stack traversal (see the mirrored note on
    // `ViewGraphRuntimeRegistrationRestorer.restoreResolvedSubtree`).
    // Children push reversed to preserve the recursive walk's pre-order.
    var traversedNodes: Set<ObjectIdentifier> = []
    var work: [ViewNode] = [self]
    while let current = work.popLast() {
      guard traversedNodes.insert(ObjectIdentifier(current)).inserted else {
        continue
      }
      current.restoreOwnRuntimeRegistrations(
        into: registrations
      )
      work.append(contentsOf: current.liveChildren.reversed())
    }
  }

  /// Adopts a departing node's recorded runtime registrations. Called when an
  /// absorbed shadowed interior mint is reclaimed while this node's committed
  /// value carries the interior's output (the chain-collapse stamp fixed
  /// point): registration bookkeeping must follow the value, or publication
  /// rebuilds drop the interior's handlers and its committed tasks never
  /// start ("no task registration at commit").
  package func adoptRuntimeRegistrations(from departing: ViewNode) {
    guard departing.hasRuntimeRegistrations else {
      return
    }
    recordRuntimeRegistrationMutation()
    registeredHandlers.absorbAdopted(departing.registeredHandlers)
    // Adoption transfers ownership, so the adopted records' owner keys must
    // stop naming the departing node. They are restored verbatim into the live
    // registries, whose owner-liveness legs (`prune(keeping:)`, and the
    // publication path's `removeUnjustifiedRegistrations`) prove departure
    // from the key's `viewNodeID` alone — an adopted registration keyed to the
    // absorbed node is torn down on the next pass even though a live node now
    // carries its record. This ran for the gesture family alone until the
    // sweep reached every owner-keyed family (F04).
    registeredHandlers.rehomeAdoptedOwners(
      from: departing.viewNodeID,
      to: viewNodeID
    )
    refreshCommittedHandlerInventory()
    if hasEffectRegistrations {
      noteEffectRegistrationOwnership()
    }
  }

  package func restoreOwnRuntimeRegistrations(
    into registrations: RuntimeRegistrationSet
  ) {
    // Handler-less nodes (the bulk of a reused layout/text subtree) restore
    // nothing, so skip the per-registry `restore(from:)` work — which allocates
    // a Set + a filtered pointer-handler copy and touches ~18 registries — when
    // there is provably nothing to restore. `hasRuntimeRegistrations` is the
    // exact disjunction of the families `restore(from:)` reads, so this is a
    // behavior-preserving no-op skip (mirrors the guard at
    // `runtimeRegistrationFingerprintEntry()`).
    guard hasRuntimeRegistrations else {
      return
    }
    // `visitedFrameID` is the restore's recency. Two live nodes can hold
    // captured hover registrations for the same owner-agnostic route when an
    // evaluation-topology change re-captures the handler on a different node:
    // the abandoned node keeps a shadowed copy but is never re-visited, so the
    // hover registry uses this stamp to let the fresher capture evict it.
    registrations.restore(from: registeredHandlers, recency: visitedFrameID)
  }

  package func restoreOwnEffectRegistrations(
    into registrations: RuntimeRegistrationSet
  ) {
    // Effect-less nodes (the bulk of the live tree) restore nothing; each
    // effect registry's `restore` is already a no-op for empty handlers, so
    // this skip is behavior-preserving (mirrors the guard in
    // `restoreOwnRuntimeRegistrations`).
    guard hasEffectRegistrations else {
      return
    }
    registrations.restoreEffectRegistrations(from: registeredHandlers)
  }

  package func rebuildRuntimeRegistrations(
    into registrations: RuntimeRegistrationSet
  ) {
    registrations.resetAll()

    restoreRuntimeRegistrations(
      into: registrations
    )
  }

  /// Whether this node has a cached resolved snapshot available for reuse.
  package var hasCachedSnapshot: Bool {
    isCommittedSnapshotFresh
  }

  package func snapshot() -> ResolvedNode {
    if isCommittedSnapshotFresh {
      return committed
    }
    var entered: Set<ObjectIdentifier> = []
    return snapshotRebuilding(entered: &entered)
  }

  /// Whether `apply`/`applyRetainedSnapshot` ever ran on this node. Every
  /// apply stamps `committed.viewNodeID` with this node's ID, so a nil stamp
  /// identifies a node whose committed value is still the hollow init value —
  /// a value-only placeholder (a styling-wrapper `ResolvedNode` minted by the
  /// graph's identity fallback and never evaluated: its live children stay
  /// permanently empty while its subtree lives only in the *parent's*
  /// committed value).
  private var hasEverApplied: Bool {
    committed.viewNodeID != nil
  }

  private func snapshotRebuilding(
    entered: inout Set<ObjectIdentifier>
  ) -> ResolvedNode {
    if isCommittedSnapshotFresh {
      return committed
    }
    // A never-applied node has nothing to rebuild from: its live children are
    // empty and its committed value is hollow. Serve the committed value
    // as-is WITHOUT laundering freshness — marking it fresh here would let
    // `canReuse` serve the hollow value as a retained subtree later.
    guard hasEverApplied else {
      return committed
    }
    // Rebuild the whole-subtree snapshot by recursively pulling each
    // child ViewNode's current snapshot.  The `didSet` on
    // `ResolvedNode.children` then recomputes preferenceValues,
    // subtreeNodeCount, and supportsRetainedReuse from the new children.
    // `apply` tolerates a node re-appearing inside its own `liveChildren`
    // (an entity-routed wrapper collapse leaves the slot node aliased into
    // its own resolved subtree; the parent pointer is never wired), so the
    // rebuild tracks entered nodes and hands back the committed value on
    // re-entry instead of recursing forever.
    guard entered.insert(ObjectIdentifier(self)).inserted else {
      return committed
    }
    var rebuilt = committed
    // Preferences are the body's OUTPUT, not a fold over children: a
    // `NavigationStack` clears the destination-declaration key and adds the
    // pop chain it computed, `transformPreference` rewrites a value, a
    // toolbar host absorbs its items. Re-assigning `children` below re-derives
    // `preferenceValues` as the plain child aggregate and would erase that
    // post-processing from a served ancestor — after any selective frame
    // beneath a stack its rebuilt snapshot carried no pop entries, so Escape
    // found nothing to pop (org task T173). Keep the committed output: a
    // child whose preference output changed escalates the frame to the root
    // evaluator (`ViewGraph.notePreferenceOutputChanged`), so a rebuilt
    // ancestor's committed preferences are current by construction.
    let bodyAuthoredPreferences = committed.preferenceValues
    if committed.children.count == liveChildren.count {
      // Positional pairing (the same pairing `apply` wrote both sides from).
      // A never-applied placeholder child must keep the PARENT's committed
      // slice: recursing into it would serve its hollow init value and erase
      // the interior island from the frame — the served tree then loses the
      // subtree's runtime stamps and content wholesale (the gallery
      // pointer-lab animation-skip SIGTRAP and the sheet change-handler-loss
      // producer, 2026-07-17 campaign §5). The placeholder can never refresh
      // itself — the only writer of its slice is the parent's apply — so the
      // parent's committed slice is always the freshest truth for it.
      rebuilt.replaceSnapshotChildren(
        with: zip(committed.children, liveChildren).map { valueChild, nodeChild in
          nodeChild.hasEverApplied ? nodeChild.snapshotRebuilding(entered: &entered) : valueChild
        })
    } else {
      rebuilt.replaceSnapshotChildren(
        with: liveChildren.map { $0.snapshotRebuilding(entered: &entered) })
    }
    rebuilt.preferenceValues = bodyAuthoredPreferences
    committed = rebuilt
    reuseState.freshness.snapshotRefreshed()
    return committed
  }

  private func invalidateCachedSnapshotUpward() {
    invalidateCachedSnapshots(startingAt: self)
  }

  private func invalidateAncestorCachedSnapshots() {
    if let parent {
      invalidateCachedSnapshots(startingAt: parent)
    } else if let evaluationHost {
      invalidateCachedSnapshots(startingAt: evaluationHost, crossedIslandSeam: true)
    }
  }

  /// Walks ancestors propagating "a descendant changed" with split signals.
  ///
  /// Along live `parent` links the walk clears `isCommittedSnapshotFresh`,
  /// whose `snapshot()` rebuild reconstructs the committed mirror from live
  /// children. The moment the walk crosses an island seam (a node reachable
  /// only via `evaluationHost` — capture-hosted content has no parent link to
  /// its host), it switches to setting `hasStaleIslandDescendant` instead and
  /// never touches freshness again: a host's live children do NOT mirror its
  /// committed value across the seam, so clearing its freshness would make
  /// `snapshot()`'s rebuild graft a structurally truncated tree (live
  /// children only) and launder it as fresh — erasing the island interior
  /// from the frame. Both `canReuse` and `canServeMemo` reject the host until
  /// its body recaptures the island by value and `apply` clears the flag.
  private func invalidateCachedSnapshots(
    startingAt start: ViewNode,
    crossedIslandSeam: Bool = false
  ) {
    var current: ViewNode? = start
    var crossedIslandSeam = crossedIslandSeam
    var visited: Set<ObjectIdentifier> = []

    while let node = current {
      let nodeID = ObjectIdentifier(node)
      guard visited.insert(nodeID).inserted else {
        return
      }
      node.reuseState.freshness.markDescendantChanged(
        crossingIslandSeam: crossedIslandSeam
      )
      if let parent = node.parent {
        current = parent
      } else {
        current = node.evaluationHost
        crossedIslandSeam = crossedIslandSeam || current != nil
      }
    }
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
        severity: .error, code: .Structure.parentCycle, message: message, identity: identity)
    )
  }

  /// Seam-bridging variant of `isDescendant(of:)` for reuse-denial checks:
  /// follows `parent ?? evaluationHost` so capture-hosted islands (node-backed
  /// style bodies, portal payloads) stay visible to the ancestors deciding
  /// retained reuse — the same bridge the event-bubble and dirty-plan walks
  /// use. The strict-parent variant stays correct for structural-lifecycle
  /// decisions, where an island must NOT count as a structural child.
  package func isDescendantBridgingIslandSeams(
    of ancestor: ViewNode
  ) -> Bool {
    var current = parent ?? evaluationHost
    var visited: Set<ObjectIdentifier> = []

    while let node = current {
      let nodeID = ObjectIdentifier(node)
      guard visited.insert(nodeID).inserted else {
        return false
      }
      if node === ancestor {
        return true
      }
      current = node.parent ?? node.evaluationHost
    }

    return false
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

  /// Declares one focus-presentation-inert child slot on this control's node —
  /// see ``EvaluationState/focusPresentationInertSlotIdentities`` for the
  /// promise this records. Idempotent; the equal-value guard keeps repeated
  /// per-resolve declarations from bumping the checkpoint generation.
  package func declareFocusPresentationInertSlot(_ slotIdentity: Identity) {
    guard
      !evaluationState.focusPresentationInertSlotIdentities.contains(slotIdentity)
    else {
      return
    }
    evaluationState.focusPresentationInertSlotIdentities.insert(slotIdentity)
  }

  /// Declares one focus-presentation value-verified child slot on this
  /// control's node — see
  /// ``EvaluationState/focusPresentationValueVerifiedSlotIdentities`` for the
  /// promise this records. Idempotent; the equal-value guard keeps repeated
  /// per-resolve declarations from bumping the checkpoint generation.
  package func declareFocusPresentationValueVerifiedSlot(_ slotIdentity: Identity) {
    guard
      !evaluationState.focusPresentationValueVerifiedSlotIdentities.contains(slotIdentity)
    else {
      return
    }
    evaluationState.focusPresentationValueVerifiedSlotIdentities.insert(slotIdentity)
  }
}

extension ViewNode {
  package struct Checkpoint {
    package var viewNodeID: ViewNodeID
    /// Immutable owner currency paired with `viewNodeID`. Generation equality
    /// is meaningful only after this token also matches.
    package var ownerLifetimeID: NodeOwnerLifetimeID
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

    package var ownerLifetimeID: NodeOwnerLifetimeID {
      checkpoint.ownerLifetimeID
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
      ownerLifetimeID: ownerLifetimeID,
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
      checkpointMutationGeneration: checkpointMutationGeneration
    )
  }

  package func restoreCheckpoint(_ checkpoint: Checkpoint) {
    precondition(
      checkpoint.viewNodeID == viewNodeID && checkpoint.ownerLifetimeID == ownerLifetimeID,
      "Cannot restore checkpoint for \(checkpoint.viewNodeID)/\(checkpoint.ownerLifetimeID) "
        + "onto \(viewNodeID)/\(ownerLifetimeID)."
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
  }
}

extension ViewNode {
  package func debugTotalStateSnapshot() -> DebugTotalStateSnapshot {
    DebugTotalStateSnapshot(
      viewNodeID: viewNodeID,
      ownerLifetimeID: ownerLifetimeID,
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
      focusPresentationInertSlotIdentities: focusPresentationInertSlotIdentities,
      focusPresentationValueVerifiedSlotIdentities: focusPresentationValueVerifiedSlotIdentities,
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

/// One recorded state-slot claim: the claiming box's identity plus a
/// human-readable wrapper description (property-wrapper kind and value type)
/// so the duplicate-claim diagnostic can name both parties — which is what
/// classifies a collision as an app-side composed wrapper versus two
/// framework primitives routed through one node.
///
/// The record also names the evaluation that made the claim. Two claims are
/// compared only when one evaluation made both, so a record left by an
/// earlier evaluation is replaced, never reported. That holds whichever
/// node the claim lands on, and does not depend on that node having reset
/// its table in between.
package struct StateSlotClaimRecord: Sendable, Equatable {
  package var claimant: ObjectIdentifier
  package var wrapperDescription: String
  /// The node whose evaluation made the claim, and that node's evaluation
  /// window at the time.
  package var evaluatingNode: NodeOwnerLifetimeID
  package var evaluatingNodeWindow: UInt64
  /// The owning node's evaluation window, when the claim was made while the
  /// owner's own body evaluation was under way; `nil` when the owner was
  /// idle. For a claim the owner makes in its own body it equals
  /// `evaluatingNodeWindow`.
  package var ownerWindow: UInt64?

  package init(
    claimant: ObjectIdentifier,
    wrapperDescription: String,
    evaluatingNode: NodeOwnerLifetimeID,
    evaluatingNodeWindow: UInt64,
    ownerWindow: UInt64?
  ) {
    self.claimant = claimant
    self.wrapperDescription = wrapperDescription
    self.evaluatingNode = evaluatingNode
    self.evaluatingNodeWindow = evaluatingNodeWindow
    self.ownerWindow = ownerWindow
  }

  /// Whether one evaluation made both this claim and `earlier`.
  ///
  /// One node's claims share an evaluation when they share its window. Two
  /// nodes' claims on one owner share an evaluation only inside a single
  /// body evaluation of that owner, which is what spans both: two containers
  /// the owner's body hosts. Outside it nothing ties the two together, and
  /// the earlier node may no longer be mounted.
  package func sharesEvaluation(with earlier: StateSlotClaimRecord) -> Bool {
    if evaluatingNode == earlier.evaluatingNode {
      return evaluatingNodeWindow == earlier.evaluatingNodeWindow
    }
    guard let ownerWindow, let earlierOwnerWindow = earlier.ownerWindow else {
      return false
    }
    return ownerWindow == earlierOwnerWindow
  }
}
