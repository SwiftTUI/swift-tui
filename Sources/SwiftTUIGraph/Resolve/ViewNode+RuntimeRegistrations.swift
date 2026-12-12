// Runtime registrations: the capture of the handlers that a body records, and
// their restore into the registries.

extension ViewNode {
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
    identity: Identity, registration: ActionRegistry.Registration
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
    handler: @escaping ActionRegistry.Handler,
    accessibilityHandler: ActionRegistry.AccessibilityHandler? = nil,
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
    handler: @escaping ActionRegistry.Handler,
    accessibilityHandler: ActionRegistry.AccessibilityHandler? = nil,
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
    phase: KeyHandlerRegistry.KeyPressPhase = .control,
    requiresFocusedTarget: Bool = false,
    handler: @escaping KeyHandlerRegistry.KeyPressHandler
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
    registration: KeyHandlerRegistry.KeyPressRegistration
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
    handler: @escaping KeyHandlerRegistry.PasteHandler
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
    handler: @escaping TerminationRegistry.Handler
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordTerminationHandler(
      identity: identity,
      handler: handler
    )
  }

  package func recordPointerHandlerRegistration(
    route: OwnedRoute,
    structuralKey: Identity? = nil,
    handler: @escaping PointerHandlerRegistry.Handler
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordPointerHandler(
      route: route,
      structuralKey: structuralKey,
      handler: handler
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordPointerHoverHandlerRegistration(
    route: OwnedRoute,
    structuralKey: Identity? = nil,
    handler: @escaping PointerHandlerRegistry.HoverHandler
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordPointerHoverHandler(
      route: route,
      structuralKey: structuralKey,
      handler: handler
    )
    refreshCommittedHandlerInventoryOutsideCapture()
  }

  package func recordPointerWheelHandlerRegistration(
    route: OwnedRoute,
    structuralKey: Identity? = nil,
    handler: @escaping PointerHandlerRegistry.Handler
  ) {
    recordRuntimeRegistrationMutation()
    registeredHandlers.recordPointerWheelHandler(
      route: route,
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
    _ registration: ScrollPositionRegistration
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
}
