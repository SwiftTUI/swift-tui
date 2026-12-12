// Cohesive value-typed field groups for ViewNode's reconciliation state.
//
// Each group clusters a set of stored properties that share a purpose and a
// checkpoint lifetime. ViewNode stores one instance of each group and exposes
// every original field as a computed accessor that forwards into its group, so
// the reconciliation body reads and writes the fields by their original names
// while makeCheckpoint/restoreCheckpoint move whole groups by value.
//
// Grouping collapses the four hand-maintained mirrors of each field (the stored
// declaration, ViewNode.Checkpoint, makeCheckpoint, restoreCheckpoint) into a
// single whole-struct copy: a field added to a group is checkpointed and
// restored automatically, so it cannot silently fall out of rollback.
// ViewGraphCheckpointTotalityTests keeps the group fields and the flat debug
// snapshot in lockstep.
//
// This mirrors the ViewGraph decomposition in ViewGraph+FieldGroups.swift and
// continues the consolidation begun in Item 6 (which folded ~14 scattered
// render mirrors into the single `committed: ResolvedNode`). Decomposition is
// staged one group per change; FrameState is the first.

extension ViewNode {
  /// Per-frame bookkeeping that `prepareForFrame` resets at the start of each
  /// frame and the reconciler updates as it visits the node: presence/visit
  /// flags, the previous frame's children identities and lifecycle metadata, the
  /// body state-slot counts, and the prepared/visited frame stamps. None of it
  /// is committed render state — it is the working set for one frame's pass.
  package struct FrameState {
    package var wasPresentAtFrameStart: Bool = false
    package var wasVisitedThisFrame: Bool = false
    package var previousChildrenIdentities: [Identity] = []
    package var previousLifecycleMetadata: LifecycleMetadata = .init()
    package var bodyStateSlotCount: Int? = nil
    package var currentBodyStateSlotCount: Int = 0
    package var preparedFrameID: UInt64 = 0
    package var visitedFrameID: UInt64 = 0
    // Modifier-ordinal minting for the current body pass; reset alongside the
    // counts above in prepareForFrame/pushEvaluationDepth, so same frame-local
    // lifecycle.
    package var nextNavigationDestinationModifierOrdinal: Int = 0
    package var nextTaskModifierOrdinal: Int = 0
    package var nextValueAnimationModifierOrdinal: Int = 0
    /// Dynamic-property lease registrations observed during the current
    /// direct update. A successful reuse or outermost fresh evaluation
    /// reconciles the retained token map to this set, revoking wrappers that
    /// disappeared even when one node evaluates more than once in a frame.
    package var dynamicPropertyLeaseKeysSeenThisUpdate: Set<DynamicPropertyLeaseRegistrationKey> =
      []
    /// Stable traversal occurrence within one direct-update census. This
    /// disambiguates repeated same-type wrappers collapsed onto one graph node
    /// (for example two transparent modifiers with the same stored field).
    package var nextDynamicPropertyLeaseOccurrenceOrdinal: Int = 0
  }

  /// Internal node bookkeeping that persists across frames (unlike
  /// ``FrameState``): the evaluation/registration nesting depths, the monotonic
  /// registration mutation-generation counter, the two lifecycle flags
  /// (has-this-node-ever-committed and suppress-structural-lifecycle), and the
  /// application body that a runtime issue names. None of it is render state.
  ///
  /// The checkpoint mutation generation deliberately lives *outside* this group
  /// (as a plain stored property on ``ViewNode``): it is tracker metadata about
  /// mutations, not state — restores bump it rather than write it back, keeping
  /// it monotonic so generation equality always implies state equality.
  package struct EvaluationState {
    package var registrationCaptureDepth: Int = 0
    package var runtimeRegistrationMutationGeneration: UInt64 = 0
    package var evaluationDepth: Int = 0
    package var hasCommittedPresence: Bool = false
    package var suppressesStructuralLifecycle: Bool = false
    /// See ``ViewNode/authoredBodyType``.
    package var authoredBodyType: AuthoredBodyType?
    /// Child slot identities this control declared focus-indicator-inert:
    /// a promise that the values the control hands each slot cannot vary with
    /// the control's own focus/press appearance (a `TabView`'s content slot
    /// derives from the authored tabs and the selection only). The run loop's
    /// focus/press retained-reuse suppression skips descendant matching below
    /// a declared slot — but only when the scope member is the declaring
    /// control itself: a cascade from any other ancestor may change the
    /// authored inputs the promise is conditioned on, so it keeps full-cone
    /// suppression. Insert-only per resolve; departs with the node.
    package var focusIndicatorInertSlotIdentities: Set<Identity> = []
    /// Child slot identities this control declared focus-indicator
    /// *value-verified*: unlike an inert slot, the values the control hands
    /// the slot MAY vary with its own focus/press appearance (a `TabView`'s
    /// strip items carry an `isFocused` flag) — but they carry every
    /// focus-derived input, so an `Equatable`-equal value proves the subtree's
    /// output is unchanged. Descendants below one are exempt from the
    /// focus-member dirty-ledger walk and from the *memoized* (value-verified)
    /// reuse denial only; value-blind retained reuse stays denied, so a slot
    /// whose value flipped fails the memo compare and recomputes fresh. The
    /// member==declarer pairing applies exactly as for inert slots.
    /// Insert-only per resolve; departs with the node.
    package var focusIndicatorValueVerifiedSlotIdentities: Set<Identity> = []
  }

  /// Reuse/freshness gating consumed by the reconciler's skip fast-paths:
  /// whether the node needs re-evaluation, plus the committed-snapshot
  /// freshness stamps (``CommittedFreshness``) — whether the committed
  /// snapshot still reflects the live descendants, whether an island-seam
  /// descendant was dirtied, and whether a listed child was adopted under a
  /// different live parent. The stamps are owned by `CommittedFreshness`,
  /// which exposes named transitions and the service queries the reuse gates
  /// consume; this group stores it whole so checkpoint/restore stay
  /// compiler-complete.
  package struct ReuseState {
    package var isDirty: Bool = true
    package var freshness: CommittedFreshness = .init()
  }

  /// The node's retained per-node state that survives across frames: its `@State`
  /// slots, recorded dependency edges, lifecycle phase, registered handlers, and
  /// the pending change-handler IDs awaiting dispatch. These are small per-node
  /// collections; like the analogous `ViewGraph` field groups they are reached
  /// through plain get/set forwarders, so an in-place mutation copies only the
  /// small per-node collection.
  ///
  /// `@MainActor`-isolated because `NodeHandlers` carries main-actor handler
  /// closures (matching the enclosing `ViewNode`); the other groups stay
  /// nonisolated.
  @MainActor
  package struct PersistentState {
    package var hotReloadDeclarationNames: [StateSlotIdentifier: [String]] = [:]
    package var stateSlots: [StateSlotIdentifier: AnyStateSlot] = [:]
    package var dependencies: DependencySet = .init()
    package var lifecycleState: NodeLifecycleState = .alive
    package var registeredHandlers: NodeHandlers = .init()
    package var pendingChangeHandlerIDs: [LifecycleHandlerID] = []
    /// The most recent entity this node homed (recorded by every
    /// `bindEntityRoute`), deliberately NOT cleared when the frame barrier
    /// releases an inactive route. A collapsed `.id` chain folds its state
    /// slots onto this node; when the chain unmounts, the barrier releases
    /// the entity but the node survives (it is the branch host, visited every
    /// frame), so the routing table and the committed value both forget the
    /// occupant while its slots remain. This breadcrumb lets the next claim
    /// (`prepareEntityRoutedOwner`) recognize that a *different* entity's
    /// state is still parked here and fire the foreign-occupant reset —
    /// without it, a remount under a new `.id` reads the departed content's
    /// final `@State` values (the 0.8.7 counter-ripple wedge).
    package var lastHomedEntityIdentity: EntityIdentity? = nil
    /// Current async invalidation token for each dynamic-property field. This
    /// lives in checkpointed node state so rollback restores the prior lease
    /// and leaves every token issued by an aborted draft inert.
    package var dynamicPropertyLeaseTokens: [DynamicPropertyLeaseRegistrationKey: UInt64] = [:]
    /// Latches once any `@State`/`@FocusState`/`@GestureState` wrapper claims
    /// a slot on this node (`recordStateSlotClaim`), which the update pass
    /// does before the body runs. Unlike `stateSlots`, which fills only on
    /// the first graph read, this proves the node is an authored state owner
    /// even when every read is deferred past resolve (a `GeometryReader`
    /// closure, an `.onChange` write) — the signal the single-child
    /// flattening tiebreak needs at reindex time. Never cleared: a node's
    /// authored container does not change across its lifetime.
    package var hostsAuthoredStateClaims: Bool = false
  }
}
