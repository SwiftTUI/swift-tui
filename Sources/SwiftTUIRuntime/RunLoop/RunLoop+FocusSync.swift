import SwiftTUICore
import SwiftTUIViews

extension RunLoop {
  package struct PendingKeyFocus {
    var identity: Identity
    var ownerNodeID: ViewNodeID
    var ownerIdentity: Identity?
  }

  package func requestKeyFocus(_ identity: Identity) {
    let ownerNodeID = pendingKeyFocus?.ownerNodeID ?? focusTracker.currentFocusOwnerNodeID
    let ownerIdentity = pendingKeyFocus?.ownerIdentity ?? focusTracker.currentFocusOwnerIdentity
    pendingKeyFocus = nil
    if focusTracker.focusRegions.contains(where: { $0.identity == identity }) {
      _ = focusTracker.setFocus(to: identity)
    } else if let ownerNodeID {
      pendingKeyFocus = .init(
        identity: identity, ownerNodeID: ownerNodeID, ownerIdentity: ownerIdentity)
    }
  }

  /// A keyboard focus traversal (Tab / Shift+Tab / arrow move) recorded when
  /// it lands, together with the region list it traversed. Held until the
  /// next input event so the runtime can recognize a landing region that
  /// vanishes as a consequence of the traversal itself and continue in the
  /// traversal direction. See ``RunLoop/pendingFocusTraversal``.
  package struct PendingFocusTraversal {
    /// Document-order direction of the traversal: `+1` forward, `-1` backward.
    var step: Int
    /// The focus region identity the traversal landed on.
    var landedIdentity: Identity
    /// The tracker's region list at the moment of the traversal — the only
    /// record of the vanished region's document-order neighbors.
    var regionsAtTraversal: [FocusRegion]
  }

  package struct PendingClickFocusRestore {
    /// The focus region identity the click-focus landed on.
    var landedIdentity: Identity
    /// The identity focused when the press began — the restore target if the
    /// landed region vanishes before any further input.
    var originIdentity: Identity
  }

  /// Runs `move` (a `FocusTracker` traversal) and records it as the pending
  /// focus traversal, replacing any previous record.
  package func performFocusTraversal(
    step: Int,
    _ move: () -> Identity?
  ) {
    // Only an actual traversal supersedes a collection's pending move.
    // An enclosing handler may consume Tab or an arrow before this point.
    pendingKeyFocus = nil
    let regionsAtTraversal = focusTracker.focusRegions
    let previousFocus = focusTracker.currentFocusIdentity
    guard let landedIdentity = move(), landedIdentity != previousFocus else {
      // A traversal that did not move focus needs no continuation record.
      pendingFocusTraversal = nil
      return
    }
    pendingFocusTraversal = PendingFocusTraversal(
      step: step,
      landedIdentity: landedIdentity,
      regionsAtTraversal: regionsAtTraversal
    )
  }

  /// Resolves where a traversal whose landing region vanished should continue:
  /// the first region after (or before, for a backward step) the vanished one
  /// in the traversed list's document order that still exists in `regions`.
  private func focusTraversalContinuationIdentity(
    for pending: PendingFocusTraversal,
    in regions: [FocusRegion]
  ) -> Identity? {
    let traversed = pending.regionsAtTraversal
    guard
      let vanishedIndex = traversed.firstIndex(where: {
        $0.identity == pending.landedIdentity
      })
    else {
      return nil
    }
    let count = traversed.count
    var candidate = vanishedIndex
    for _ in 1..<count {
      candidate = (candidate + pending.step + count) % count
      let identity = traversed[candidate].identity
      if regions.contains(where: { $0.identity == identity }) {
        return identity
      }
    }
    return nil
  }

  /// Accumulated focus/scroll convergence state threaded through single-pass
  /// focus-sync (the at-most-one eager re-render) and into the shared
  /// post-acquisition body.
  package struct FocusSyncConvergenceState {
    var rerenderedForFocusSync = false
    var focusGraphChanged = false
    var focusBindingChanged = false
    var focusedValuesChanged = false
    var scrollPositionChanged = false
    /// Whether the one deterministic eager re-render that applies a focus-location
    /// change to the committed frame has already run this frame. Caps eager
    /// location application at a single extra pass — focus location cannot
    /// oscillate, so one pass suffices; any residual change after it lags to the
    /// next frame. This single-pass cap is the convergence guarantee (there is no
    /// loop and no budget to exhaust).
    var didEagerFocusLocationRerender = false
    var lifecycleCarryForward: [LifecycleCommitEntry] = []
    /// The scheduler's pending invalidations snapshotted by the driver right
    /// before each render pass. The rerender branch diffs against this to
    /// name every identity invalidated since the pass began.
    var pendingInvalidationsAtPassStart: Set<Identity> = []
    /// Identities invalidated after the previous render pass started — by
    /// resolve-time side effects the pass could not see at its head
    /// (default-focus seeding through a `@FocusState` request) and by the
    /// relocation side effects of focus-sync processing (`@FocusState` flips
    /// applied by the binding sync, the focus tracker's old/new notification,
    /// scroll-reveal offset writes). The eager rerender folds them into its
    /// invalidation set: they are already queued as graph-local dirty work,
    /// but without an invalidation cone their structural descendants would
    /// take retained reuse of pre-relocation content.
    var midFrameRelocationInvalidations: Set<Identity> = []

    /// Focus-sync eager re-renders this frame (0 or 1). Surfaced as the
    /// `focusSyncRerenders` frame diagnostic.
    var rerenderCount: Int {
      didEagerFocusLocationRerender ? 1 : 0
    }
  }

  /// Result of processing one rendered tree in single-pass focus-sync: whether
  /// the runtime must run the one eager focus-location re-render, or (when it
  /// must not) commit the rendered tree as-is.
  package enum FocusSyncIterationOutcome {
    /// A focus-location change needs the single eager re-render to land on the
    /// committed frame.
    case rerender
    /// Nothing further to render this frame; commit it. (A pure focused-value
    /// change schedules precise reader invalidation for the next frame.)
    case converged
  }

  package func appendLifecycleCarryForward(
    _ lifecycle: [LifecycleCommitEntry],
    into carryForward: inout [LifecycleCommitEntry]
  ) {
    LifecycleCarryForward.append(lifecycle, to: &carryForward)
  }

  /// Folds a just-committed pass's lifecycle plan into the focus-sync
  /// carry-forward, cancelling the tasks it retired at once (see
  /// `LifecycleCoordinator.cancelRetiredTasks`).
  func carryCommittedLifecycleForward(
    _ lifecycle: [LifecycleCommitEntry],
    into carryForward: inout [LifecycleCommitEntry]
  ) {
    lifecycleCoordinator.cancelRetiredTasks(in: lifecycle)
    appendLifecycleCarryForward(lifecycle, into: &carryForward)
  }

  /// Defers the carried lifecycle of an acquisition that presented nothing
  /// (cancelled before start, dropped, or elided) to the next frame, after
  /// running its disappear, appear and change handlers while their owners
  /// are still live (see `LifecycleCoordinator.applyCarriedHandlers`).
  func deferCarriedLifecycle(_ carried: [LifecycleCommitEntry]) {
    defer {
      lifecycleCoordinator.pruneDepartedRegistrations(
        in: renderer.viewGraph, lifecycle: localLifecycleRegistry, tasks: localTaskRegistry,
        carrying: deferredLifecycleCarryForward)
    }
    guard !carried.isEmpty else {
      return
    }
    let carriedHandlers = lifecycleCoordinator.applyCarriedHandlers(
      carried,
      currentLifecycleRegistry: localLifecycleRegistry,
      currentTaskRegistry: localTaskRegistry
    )
    reportRuntimeIssues(carriedHandlers.issues)
    appendLifecycleCarryForward(
      carriedHandlers.remaining,
      into: &deferredLifecycleCarryForward
    )
  }

  /// The previous frame's semantics that focus sync compares the newly
  /// rendered frame against.
  private struct PreviousFrameSemantics {
    var modalFocusScopePath: [Identity]?
    var scrollRoutes: [ScrollRoute]
    var scrollTargets: [ScrollTarget]
  }

  /// The focus requests a rendered frame carries, read before any of them is
  /// applied.
  private struct FocusSyncRequests {
    /// The request of an authored `@FocusState` binding.
    var desired: FocusBindingRequest
    /// The request of a `.defaultFocus` namespace default.
    var defaultFocus: FocusBindingRequest
    var nextModalFocusScopePath: [Identity]?

    var isEmpty: Bool { desired == .none && defaultFocus == .none }
  }

  /// What one focus-sync pass changed.
  private struct FocusSyncChanges {
    /// The focus tracker's focused identity moved.
    var focusChanged = false
    var appliedFocusRequest = false
    var appliedDefaultFocusRequest = false
    var armedArrivalDefault = false
    var focusStateChanged = false
    var accessibilityFocusChanged = false
    var focusedValuesChanged = false
    var scrollPositionChanged = false
    /// Data collections whose registered interaction band no longer covers
    /// the rows this frame's layout shows.
    var staleCollectionBands: [Identity] = []

    var focusBindingChanged: Bool {
      appliedFocusRequest || appliedDefaultFocusRequest
        || armedArrivalDefault || focusStateChanged || accessibilityFocusChanged
    }

    /// Whether focus moved to another location, as opposed to the focused
    /// subtree republishing its values in place. A stale collection band rides
    /// the same single rerender.
    var focusLocationChanged: Bool {
      focusChanged || appliedFocusRequest
        || appliedDefaultFocusRequest || armedArrivalDefault || focusStateChanged
        || scrollPositionChanged || !staleCollectionBands.isEmpty
    }

    var isEmpty: Bool {
      !(focusLocationChanged || accessibilityFocusChanged || focusedValuesChanged)
    }
  }

  /// Shared body of single-pass focus-sync. Applies the side effects that must
  /// run for every rendered tree (snapshot publication, gesture pruning,
  /// pointer-hover mode, pointer-capture release, focus/scroll/focused-value
  /// sync) and folds the resulting change flags into `convergence`. Returns
  /// whether the runtime must run the one eager focus-location re-render.
  package func processFocusSyncIteration(
    _ renderedArtifacts: FrameArtifacts,
    convergence: inout FocusSyncConvergenceState
  ) throws -> FocusSyncIterationOutcome {
    let snapshot = renderedArtifacts.semanticSnapshot
    let previous = PreviousFrameSemantics(
      modalFocusScopePath: activeModalFocusScopePath(
        in: routingSemanticSnapshot.focusRegions),
      scrollRoutes: routingSemanticSnapshot.scrollRoutes,
      scrollTargets: routingSemanticSnapshot.scrollTargets
    )
    routingSemanticSnapshot = snapshot
    try reconcilePointerInteractionsWithRenderedTree()

    let requests = focusSyncRequests(
      in: snapshot, previousModalFocusScopePath: previous.modalFocusScopePath)
    // Recover a displaced visible target before replacing the old focus regions.
    // Authored focus requests and modal transitions retain priority.
    let canRecoverFocusedGeometry =
      !convergence.didEagerFocusLocationRerender && pendingKeyFocus == nil
      && hotReloadSession?.pendingFocus == nil && requests.isEmpty
      && requests.nextModalFocusScopePath == previous.modalFocusScopePath
    if canRecoverFocusedGeometry, revealFocusDisplacedByGeometry(in: snapshot, previous: previous) {
      convergence.scrollPositionChanged = true
      convergence.didEagerFocusLocationRerender = true
      convergence.rerenderedForFocusSync = true
      convergence.midFrameRelocationInvalidations.formUnion(
        schedulerPendingInvalidations().subtracting(convergence.pendingInvalidationsAtPassStart))
      carryCommittedLifecycleForward(
        renderedArtifacts.commitEffects.lifecycle, into: &convergence.lifecycleCarryForward)
      return .rerender
    }

    var changes = FocusSyncChanges()
    changes.focusChanged = relocateFocus(toRegionsOf: snapshot)
    applyFocusRequests(requests, changes: &changes)
    synchronizeFocusDependents(with: renderedArtifacts, changes: &changes)
    // A data collection registers row actions and pointer routes at resolve
    // for a band sized from the previous frame's layout. When this frame's
    // layout shows rows outside that band (a resize, a sibling's layout, an
    // enclosing scroll view's scroll), re-resolve the collection in the one
    // eager rerender so the committed frame routes every row it shows
    // (STUI-1315, STUI-1321). Once that rerender is spent nothing is
    // scheduled: the next frame's resolve reads this frame's layout.
    if !convergence.didEagerFocusLocationRerender {
      changes.staleCollectionBands = snapshot.scrollRoutes.compactMap { route in
        route.collectionInteractionBandIsStale ? route.identity : nil
      }
    }
    return settleFocusSync(changes, for: renderedArtifacts, convergence: &convergence)
  }

  // MARK: - Pointer interactions

  /// Releases or re-keys the pointer capture, hover and active gestures whose
  /// regions the rendered tree moved or dropped.
  ///
  /// Order is load-bearing (F101): gesture pruning first, then the pointer
  /// capture/hover paired-region pass below. The pointer registry does not
  /// participate in `prune(keeping:)` — this sequencing IS its node-liveness
  /// cleanup: a captured/hovered route whose region genuinely departed is
  /// released here, and a re-minted one is re-keyed. Reordering these (or
  /// pruning pointer state before the paired-region check) would release
  /// live captures that the re-key path exists to preserve.
  private func reconcilePointerInteractionsWithRenderedTree() throws {
    runtimeRegistrations.pruneOrphanedGestures(
      keeping: renderer.visitedNodeIDSnapshot()
    )
    try updateTerminalPointerHoverModeIfNeeded()
    rekeyOrReleasePointerCapture()
    rekeyOrEndPointerHover()
    // The paired re-key above tracks the hovered region by identity + kind
    // wherever it moved — including out from under a stationary pointer.
    // Re-hit-test the stored pointer location so a region that departed the
    // pointer's cell delivers its balanced `.exited`.
    reconcilePointerHover()
    releaseDepartedActiveGestures()
  }

  /// Release pointer capture only if the captured control genuinely left the
  /// rendered tree (e.g. a view with an active gesture was removed
  /// mid-interaction). A churn frame that merely re-minted the control's
  /// chrome keeps a region at the same identity + kind under a fresh
  /// `ownerNodeID` — re-key the capture to it instead of force-releasing a
  /// live gesture.
  private func rekeyOrReleasePointerCapture() {
    guard let capturedID = pointerInteraction.capturedRouteID else { return }
    if let paired = pairedInteractionRegion(for: capturedID) {
      if paired.routeID != capturedID {
        pointerInteraction.rekeyCapturedRoute(to: paired.routeID)
      }
    } else {
      pointerInteraction.clearRouting()
    }
  }

  /// Same re-mint tolerance for hover continuity: only a genuinely departed
  /// region ends the hover; a re-minted one re-keys so the next move stays a
  /// `.moved`, not a spurious exit/enter pair.
  private func rekeyOrEndPointerHover() {
    guard let hoveredPointerRouteID else { return }
    if let paired = pairedInteractionRegion(for: hoveredPointerRouteID) {
      if paired.routeID != hoveredPointerRouteID {
        self.hoveredPointerRouteID = paired.routeID
      }
    } else {
      clearPointerHover()
    }
  }

  /// Gesture-family twin of the capture-release policy: every structural
  /// teardown layer spares ACTIVE recognizers (a mid-interaction re-mint must
  /// not cancel a live gesture), and the recognizer's owner key can be a live
  /// ancestor (the registering body's node), so `pruneOrphanedGestures` cannot
  /// see a branch-removed active recognizer either. An active recognizer with
  /// no paired interaction region in the rendered tree has genuinely departed
  /// — release it so it stops receiving events and its armed deadline cannot
  /// fire.
  private func releaseDepartedActiveGestures() {
    let departedActiveGestureIdentities = localGestureRegistry.activeRecognizers()
      .filter { identity, recognizer in
        recognizer.isActive
          && pairedInteractionRegion(for: primaryRouteID(for: identity)) == nil
      }
      .map { $0.0 }
    if !departedActiveGestureIdentities.isEmpty {
      localGestureRegistry.removeDepartedRecognizers(departedActiveGestureIdentities)
    }
  }

  // MARK: - Focus requests and relocation

  /// Reads the frame's authored and default focus requests. An initial
  /// default applies while nothing is focused, or when the frame entered a
  /// different modal scope, and only if no authored request claims the frame.
  private func focusSyncRequests(
    in snapshot: SemanticSnapshot,
    previousModalFocusScopePath: [Identity]?
  ) -> FocusSyncRequests {
    let nextModalFocusScopePath = activeModalFocusScopePath(
      in: snapshot.focusRegions
    )
    let shouldApplyDefaultFocus =
      focusTracker.currentFocusIdentity == nil && !focusTracker.isPreservingNoFocus
      || (nextModalFocusScopePath != nil && nextModalFocusScopePath != previousModalFocusScopePath)
    let desiredFocusRequest = localFocusBindingRegistry.desiredFocusRequest(
      allowedIdentities: Set(snapshot.focusRegions.map(\.identity))
    )
    let defaultFocusRequest = localDefaultFocusRegistry.desiredFocusRequest(
      focusRegions: snapshot.focusRegions,
      shouldApplyInitialDefault: desiredFocusRequest == .none && shouldApplyDefaultFocus
    )
    return FocusSyncRequests(
      desired: desiredFocusRequest,
      defaultFocus: defaultFocusRequest,
      nextModalFocusScopePath: nextModalFocusScopePath
    )
  }

  /// Scrolls the focused control back into view when this frame's geometry
  /// displaced it. Returns whether a scroll position moved.
  private func revealFocusDisplacedByGeometry(
    in snapshot: SemanticSnapshot,
    previous: PreviousFrameSemantics
  ) -> Bool {
    guard let focusedIdentity = focusTracker.currentFocusIdentity,
      let focusedRegion = focusTracker.focusRegions.first(where: { $0.identity == focusedIdentity })
    else { return false }
    if localScrollPositionRegistry.revealFocusAfterGeometryChange(
      focusedRegion,
      previousRoutes: previous.scrollRoutes,
      previousTargets: previous.scrollTargets,
      scrollRoutes: snapshot.scrollRoutes,
      scrollTargets: snapshot.scrollTargets,
      focusRegions: snapshot.focusRegions)
    {
      return true
    }
    return localScrollPositionRegistry.revealCollectionFocusAfterResize(
      focusedRegion,
      currentFocusedRegion: snapshot.focusRegions.first {
        $0.identity == focusedIdentity
      },
      previousRoutes: previous.scrollRoutes,
      scrollRoutes: snapshot.scrollRoutes,
      scrollTargets: snapshot.scrollTargets)
  }

  /// Hands the frame's focus regions to the tracker, then applies the focus
  /// moves the runtime itself owes: a collection's pending key move, a
  /// hot-reload restore, and the two vanished-landing recoveries. Returns
  /// whether the focused identity changed.
  private func relocateFocus(toRegionsOf snapshot: SemanticSnapshot) -> Bool {
    let regions = snapshot.focusRegions
    let focusIdentityBeforeRegionUpdate = focusTracker.currentFocusIdentity
    var focusChanged = focusTracker.updateRegions(
      regions,
      activeModalScopePath: snapshot.activeModalScopePath,
      mountedModalScopePaths: snapshot.mountedModalScopePaths)
    focusChanged = applyPendingKeyFocus(in: regions) || focusChanged
    focusChanged = applyPendingHotReloadFocus(in: regions) || focusChanged
    focusChanged = continueVanishedFocusTraversal(in: regions) || focusChanged
    focusChanged =
      restoreVanishedClickFocus(
        in: regions, focusIdentityBeforeRegionUpdate: focusIdentityBeforeRegionUpdate)
      || focusChanged
    return focusChanged
  }

  /// Applies a collection's pending key-driven focus move, when the row it
  /// names was realized under the same owner.
  private func applyPendingKeyFocus(in regions: [FocusRegion]) -> Bool {
    guard let pending = pendingKeyFocus else { return false }
    pendingKeyFocus = nil
    guard
      regions.contains(where: {
        $0.identity == pending.identity && $0.ownerNodeID == pending.ownerNodeID
      })
    else { return false }
    return focusTracker.setFocus(to: pending.identity)
  }

  /// Restores the focus a hot reload carried over: to the same identity, or
  /// to the single region whose path differs from it by one wrapper.
  private func applyPendingHotReloadFocus(in regions: [FocusRegion]) -> Bool {
    guard let pending = hotReloadSession?.pendingFocus else { return false }
    hotReloadSession?.pendingFocus = nil
    let target: Identity?
    if regions.contains(where: { $0.identity == pending }) {
      target = pending
    } else if let root = hotReloadSession?.generationRoot,
      let source = HotReloadReplay.relative(pending, to: root)
    {
      let matches = regions.compactMap { region -> Identity? in
        guard let relative = HotReloadReplay.relative(region.identity, to: root),
          HotReloadReplay.differsByOneWrapper(source, relative)
        else { return nil }
        return region.identity
      }
      target = matches.count == 1 ? matches.first : nil
    } else {
      target = nil
    }
    guard let target else { return false }
    return focusTracker.setFocus(to: target)
  }

  /// A traversal's landing region vanished before any further input: the
  /// control revoked its own focusability as a consequence of receiving
  /// focus (e.g. `.disabled` reading a `@FocusedValue` that the traversal
  /// un-published). The tracker's scope-replacement re-seat points backward
  /// and would trap the Tab cycle, so continue the traversal instead: focus
  /// the vanished region's next surviving document-order neighbor in the
  /// traversal direction. Consumed one-shot; any explicit focus request
  /// still overrides.
  private func continueVanishedFocusTraversal(in regions: [FocusRegion]) -> Bool {
    guard let pending = pendingFocusTraversal,
      !regions.contains(where: {
        $0.identity == pending.landedIdentity
      })
    else { return false }
    pendingFocusTraversal = nil
    guard
      let continuation = focusTraversalContinuationIdentity(
        for: pending,
        in: regions
      )
    else { return false }
    return focusTracker.setFocus(to: continuation)
  }

  /// Click-focus twin of the traversal continuation: the control a press
  /// click-focused revoked its own focusability before any further input (the
  /// same self-revoking class — e.g. a consumer button that disables itself
  /// once the publishing field lost focus). The tracker's re-seat would land
  /// on an arbitrary scope entry; return focus to the control the user was in
  /// when the press began instead, so the press + release cycle leaves focus
  /// where the user had it. Kept until the next input like the traversal
  /// record — the vanish materializes only on the frame *after* the
  /// focused-values change propagates into the control's re-resolve, so the
  /// record must survive intermediate frames where the landed region is still
  /// present. Consumed on the vanish.
  private func restoreVanishedClickFocus(
    in regions: [FocusRegion],
    focusIdentityBeforeRegionUpdate: Identity?
  ) -> Bool {
    guard let pending = pendingClickFocusRestore,
      !regions.contains(where: {
        $0.identity == pending.landedIdentity
      })
    else { return false }
    pendingClickFocusRestore = nil
    // A release action may already have moved focus to another control on
    // the preceding eager pass. Only restore a still-landed click target.
    guard focusIdentityBeforeRegionUpdate == pending.landedIdentity,
      regions.contains(where: {
        $0.identity == pending.originIdentity
      })
    else { return false }
    return focusTracker.setFocus(to: pending.originIdentity)
  }

  /// Applies the authored request, then the namespace default, then arms any
  /// arriving `.defaultFocus` that neither of them displaced.
  private func applyFocusRequests(
    _ requests: FocusSyncRequests,
    changes: inout FocusSyncChanges
  ) {
    changes.appliedFocusRequest = applyDesiredFocusRequest(requests.desired)
    changes.appliedDefaultFocusRequest = applyDesiredFocusRequest(requests.defaultFocus)
    // Binding `.defaultFocus` arrivals — fresh subtrees whose default lost
    // the resolve-time race to an already-focused control — arbitrate
    // strictly below authored requests and namespace defaults: either of
    // those claiming the frame discards the arrivals. Arming writes an
    // authored-style request whose generation bump shields it from the
    // binding sync that follows (registrations captured the pre-arm
    // generation); the request's owner invalidation rides the eager
    // re-render, and the re-registered site's pending request moves the
    // tracker next iteration.
    if requests.isEmpty {
      changes.armedArrivalDefault = localFocusBindingRegistry.consumeArrivalDefaults()
    } else {
      localFocusBindingRegistry.discardArrivalDefaults()
    }
  }

  /// Brings everything that follows the focused identity up to date:
  /// assistive focus, `@FocusState` bindings, focused values and the scroll
  /// positions that reveal the focused control.
  private func synchronizeFocusDependents(
    with renderedArtifacts: FrameArtifacts,
    changes: inout FocusSyncChanges
  ) {
    let snapshot = renderedArtifacts.semanticSnapshot
    changes.accessibilityFocusChanged = accessibilityFocusCoordinator.synchronize(
      snapshot: snapshot, registry: localFocusBindingRegistry)
    changes.focusStateChanged = localFocusBindingRegistry.sync(
      actualFocusedIdentity: focusTracker.currentFocusIdentity
    )
    let resolvedFocusedValues = localFocusedValuesRegistry.focusedValues(
      for: focusTracker.currentFocusIdentity,
      in: renderedArtifacts.resolvedTree
    )
    // Equality decides invalidation; the current publication always replaces
    // its closures, including equal values re-created by a live publisher.
    changes.focusedValuesChanged = !resolvedFocusedValues.focusSyncEquals(currentFocusedValues)
    currentFocusedValues = resolvedFocusedValues
    changes.scrollPositionChanged = localScrollPositionRegistry.sync(
      focusedIdentity: focusTracker.currentFocusIdentity,
      focusRegions: snapshot.focusRegions,
      scrollRoutes: snapshot.commandScrollRoutes,
      scrollTargets: snapshot.scrollTargets,
      accessibilityNodes: snapshot.accessibilityNodes
    )
    // The frame's scroll registrations are current now — retire any fling
    // whose route re-registered a different authored binding this frame.
    reconcileScrollMomentumBindings()
  }

  // MARK: - Convergence

  /// Folds one pass's changes into `convergence` and decides whether the
  /// frame needs its single eager re-render.
  private func settleFocusSync(
    _ changes: FocusSyncChanges,
    for renderedArtifacts: FrameArtifacts,
    convergence: inout FocusSyncConvergenceState
  ) -> FocusSyncIterationOutcome {
    convergence.midFrameRelocationInvalidations.formUnion(changes.staleCollectionBands)
    convergence.focusGraphChanged = convergence.focusGraphChanged || changes.focusChanged
    convergence.focusBindingChanged =
      convergence.focusBindingChanged || changes.focusBindingChanged
    convergence.focusedValuesChanged =
      convergence.focusedValuesChanged || changes.focusedValuesChanged
    convergence.scrollPositionChanged =
      convergence.scrollPositionChanged || changes.scrollPositionChanged

    guard !changes.isEmpty else {
      return .converged
    }
    carryCommittedLifecycleForward(
      renderedArtifacts.commitEffects.lifecycle,
      into: &convergence.lifecycleCarryForward
    )

    // Single-pass convergence, split by node kind — no loop, no budget.
    //
    // Focus *location* (focus moved / a focus request applied / a `@FocusState`
    // flip / scroll-to-reveal) is not a feedback edge — it is determined by the
    // event plus the rendered regions, then applied, and cannot oscillate. Apply
    // it eagerly with exactly **one** extra render so the committed frame shows
    // the correct focus. `currentFocusedValues` was updated before this point, so
    // the focused values ride along on that same re-render. Capped at one pass by
    // `didEagerFocusLocationRerender` (the termination guarantee); any residual
    // change after it lags a frame.
    let focusLocationChanged =
      changes.focusLocationChanged
      || previousFrameFocusIdentity != focusTracker.currentFocusIdentity
    if focusLocationChanged, !convergence.didEagerFocusLocationRerender {
      convergence.didEagerFocusLocationRerender = true
      convergence.rerenderedForFocusSync = true
      convergence.midFrameRelocationInvalidations.formUnion(
        schedulerPendingInvalidations().subtracting(
          convergence.pendingInvalidationsAtPassStart
        )
      )
      return .rerender
    }

    if changes.focusedValuesChanged {
      invalidateFocusedValueReaders()
    }
    return .converged
  }

  /// Schedules the readers of a focused value that changed in place.
  ///
  /// A *pure* focused-value change (the focused subtree republished without
  /// focus moving) is the genuine output→input feedback edge. Do not loop on
  /// it: it lags one frame via reader invalidation. Invalidate exactly the
  /// `@FocusedValue`/`@FocusedBinding` readers — found via the reader
  /// attribution recorded during resolve — rather than the whole tree. The
  /// readers re-resolve next frame (selective evaluation) and read the
  /// just-updated `currentFocusedValues`, while sibling subtrees stay reused.
  /// The dependency index persists across reuse, so a reader reused since its
  /// last resolve is still found and never left stale. An empty set means
  /// nothing reads the focused value, so there is nothing to invalidate.
  private func invalidateFocusedValueReaders() {
    let focusedValueReaders = renderer.focusedValuesDependentIdentities()
    if !focusedValueReaders.isEmpty {
      scheduler.requestInvalidation(of: focusedValueReaders)
    }
  }

  private func applyDesiredFocusRequest(
    _ request: FocusBindingRequest
  ) -> Bool {
    switch request {
    case .none:
      return false
    case .clear:
      return focusTracker.clearFocus()
    case .focus(let identity):
      return focusTracker.setFocus(to: identity)
    }
  }

  private func activeModalFocusScopePath(
    in regions: [FocusRegion]
  ) -> [Identity]? {
    guard
      let firstRegion = regions.first,
      let firstModalFocusScopePath = firstRegion.modalFocusScopePath
    else {
      return nil
    }
    return regions.allSatisfy { $0.modalFocusScopePath == firstModalFocusScopePath }
      ? firstModalFocusScopePath
      : nil
  }
}
