// State slots: the storage of a view's dynamic properties on its node, the claim
// of a slot by its wrapper, and the invalidation that a write requests.

extension ViewNode {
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
    let readKey = GraphStateSlotKey(owner: viewNodeID, slot: identifier)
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
      evaluatingNode: evaluatingNode.viewNodeID,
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
        code: .State.duplicateSlotClaim, origin: .app,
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
      let key = GraphStateSlotKey(owner: viewNodeID, slot: identifier)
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

  /// Stores a slot value without an invalidation. The graph records the
  /// mutation, so a checkpoint restore keeps it, but nothing is scheduled.
  ///
  /// There are two callers. The focus synchronization of the runtime
  /// (`FocusState`) decides itself what to invalidate when the value changed. A
  /// `State` write while a view is evaluated invalidates nothing on purpose:
  /// the author gets a runtime issue, which says to move the write.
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
        GraphStateSlotKey(owner: viewNodeID, slot: identifier)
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
  /// This narrows a self-read chrome slot whose reading owner is a
  /// near-root container — reader attribution would conflict-deny the
  /// owner's whole descendant cone — down to the chrome the write actually
  /// changes (`TabView`'s stored strip-focus index). It applies only when
  /// every certified identity reaches live graph work at or below itself; a
  /// tree that never materialized them (a custom style that does not stamp
  /// the route identities) keeps the reader-attributed broad cone, because
  /// certified identities with no live subtree would deny no reuse while
  /// `ViewGraph.nodeIDsForInvalidation` remapped them onto an ancestor.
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
        .filter { $0.owner == self.viewNodeID }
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
    let key = GraphStateSlotKey(owner: viewNodeID, slot: identifier)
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
  package var evaluatingNode: ViewNodeID
  package var evaluatingNodeWindow: UInt64
  /// The owning node's evaluation window, when the claim was made while the
  /// owner's own body evaluation was under way; `nil` when the owner was
  /// idle. For a claim the owner makes in its own body it equals
  /// `evaluatingNodeWindow`.
  package var ownerWindow: UInt64?

  package init(
    claimant: ObjectIdentifier,
    wrapperDescription: String,
    evaluatingNode: ViewNodeID,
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
