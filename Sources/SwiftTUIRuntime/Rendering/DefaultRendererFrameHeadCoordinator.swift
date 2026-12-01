import SwiftTUICore
import SwiftTUIViews

/// Coordinates the renderer stages that prepare a frame head before frame-tail
/// work starts.
///
/// The live state still belongs to `DefaultRenderer`. This helper only gives
/// the preparation pass named steps: generation, draft setup, resolve-input
/// checkpointing, graph evaluation, portal wrapping, retained tail input, and
/// animation injection.
@MainActor
struct DefaultRendererFrameHeadCoordinator {
  var resolver: Resolver
  var imageRepository: ImageAssetRepository
  var viewGraph: ViewGraph
  var frameState: FrameResolveState
  var frameInputs: FrameResolveInputBox
  var presentationPortalState: PresentationPortalState
  var animationController: AnimationController
  var renderGenerationSequencer: RenderGenerationSequencer
  var elidedFrameTimingRecorder: ElidedFrameTimingRecorder
  var frameTailRenderer: FrameTailRenderer
  var customLayoutCacheStore: CustomLayoutCacheStore?
  var storeObservationBridge: @MainActor (ObservationBridge?) -> Void
  var renderPipelineContentTree: (ResolvedNode) -> ResolvedNode
  var frameCommitSequence: FrameCommitSequence

  func computeFrameHead<V: View>(
    _ root: V,
    context: ResolveContext,
    proposal: ProposedSize,
    frameInstant: MonotonicInstant,
    mode: FrameHeadMode
  ) -> FrameHeadDraft {
    let clock = ContinuousClock()
    let frameHeadTimingRecorder = FrameHeadTimingRecorder()
    elidedFrameTimingRecorder.reset()
    // Same scope as the timing recorders above: the realized-row and
    // list-derivation counters are read at commit and divided into this
    // frame's milliseconds, so they must cover the same head attempt those
    // milliseconds do.
    CollectionProbeSample.resetForFrameHead()
    let headStart = elidedFrameTimingRecorder.start()
    let prepareStart = frameHeadTimingRecorder.start()
    defer {
      elidedFrameTimingRecorder.record(.headTotal, since: headStart)
      frameHeadTimingRecorder.record(.prepare, since: prepareStart)
    }
    let renderGeneration = renderGenerationSequencer.next()
    let capturedSubviewFallbacks =
      mode == .oneShot
      ? captureCapturedSubviewHeadFallbacks(in: viewGraph) : []

    var resolveContext = preparedResolveContext(context)
    let registrationDraft = FrameHeadRegistrationDraft()
    let graphCheckpoint: ViewGraph.Checkpoint?
    switch mode {
    case .oneShot:
      graphCheckpoint = nil
    case .abortable:
      graphCheckpoint = elidedFrameTimingRecorder.measure(
        .graphCheckpointCreate
      ) {
        frameHeadTimingRecorder.measure(.graphCheckpointCreate) {
          viewGraph.makeCheckpoint()
        }
      }
    }
    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: resolveContext.runtimeRegistrations,
      checkpoint: graphCheckpoint
    )
    let animationDraft = animationController.makeFrameDraft()
    // Imperative bridges must keep reaching the pre-draft registries — the
    // ones the commit publishes into — even from stored evaluator contexts
    // replayed frames later. Capture them before the draft replacement hides
    // them (see `ResolveContext.DraftSurvivingRegistries`).
    let draftSurvivingRegistries = resolveContext.capturingDraftSurvivingRegistries()
    resolveContext =
      resolveContext
      .replacingRuntimeRegistrations(registrationDraft.draftRegistrations)
      .seedingDraftSurvivingRegistries(from: draftSurvivingRegistries)
    resolveContext.imageAssetResolver = imageRepository.resolver()

    let baselineCheckpoints = baselineCheckpoints(for: mode)
    let resolveInputs = storeResolveInputs(
      in: &resolveContext,
      proposal: proposal,
      frameInstant: frameInstant,
      animationController: animationDraft.controller
    )
    let observationDraft = beginGraphEvaluation(
      resolveContext: &resolveContext,
      resolveInputs: resolveInputs
    )
    let portal = installPresentationPortalEvaluator(
      root,
      resolveContext: resolveContext,
      resolveInputs: resolveInputs
    )
    graphDraft.recordPresentationPortalRootQueued(
      portal.queuedRoot,
      predicted: portal.predictedRoot
    )
    let resolvedHead = resolveGraphHead(
      resolveContext: resolveContext,
      graphDraft: graphDraft,
      animationDraft: animationDraft,
      resolveInputs: resolveInputs,
      canUseSelectiveEvaluation: resolveInputs.usesSelectiveEvaluation,
      portal: portal,
      clock: clock
    )
    let frameProducts = makeFrameTailProducts(
      renderGeneration: renderGeneration,
      resolveContext: resolveContext,
      resolveInputs: resolveInputs,
      resolved: resolvedHead.resolved
    )
    // Merge resolve-authored graph-buffered issues (duplicate-slot-claim
    // warnings) into the frame's issue channel; every downstream diagnostics
    // assembly reads `layoutPassContext.runtimeIssues`.
    for issue in viewGraph.frameRuntimeIssues {
      frameProducts.frameTailInput.layoutPassContext.recordRuntimeIssue(issue)
    }
    // Dispatch-time issues recorded since the previous frame surface on this
    // frame (see `ImperativeRuntimeIssueQueue`); an abandoned frame returns
    // them.
    frameProducts.frameTailInput.imperativeRuntimeIssues.drainQueue(
      into: frameProducts.frameTailInput.layoutPassContext)
    let checkpoints = preparedCheckpoints(
      for: mode,
      graphDraft: graphDraft,
      baseline: baselineCheckpoints,
      frameHeadTimingRecorder: frameHeadTimingRecorder
    )
    let transaction = FrameHeadTransaction(
      viewGraph: viewGraph,
      frameState: frameState,
      frameInputs: frameInputs,
      graphDraft: graphDraft,
      registrationDraft: registrationDraft,
      presentationPortalDraft: portal.draft,
      observationDraft: observationDraft,
      animationDraft: animationDraft,
      elidedFrameTimingRecorder: elidedFrameTimingRecorder,
      frameHeadTimingRecorder: frameHeadTimingRecorder,
      checkpoints: checkpoints,
      commitSequence: frameCommitSequence
    )
    if mode == .abortable {
      transaction.suspendPreparedState()
    }

    // Drain the graph's per-frame anchor-projection tallies into this
    // draft's work tracker (serve-path plan 2026-08-12-003 counters). The
    // injection stage drains again for any post-head applies, so the two
    // merges together cover every resolve this draft performed.
    resolveContext.resolveWorkTracker?.recordLifetimeAnchorTallies(
      viewGraph.resolveDiagnostics.takeLifetimeAnchorTallies()
    )

    var frameTailInput = frameProducts.frameTailInput
    frameTailInput.cellSampleInstant = frameInstant
    return FrameHeadDraft(
      clock: clock,
      renderGeneration: renderGeneration,
      transaction: transaction,
      resolveContext: resolveContext,
      graphRootIdentity: portal.graphRootIdentity,
      frameContext: frameProducts.frameContext,
      frameTailInput: frameTailInput,
      runtimeIssues: [],
      animationTimestamp: frameInstant,
      resolveDuration: resolvedHead.resolveDuration,
      capturedSubviewFallbacks: capturedSubviewFallbacks
    )
  }

  func injectAnimations(
    into draft: FrameHeadDraft,
    mode: FrameHeadMode
  ) -> FrameHeadDraft {
    var draft = draft
    var resolved = draft.resolved
    // The head already carries this frame's instant; injection animates to the
    // same one rather than re-reading the clock. Sampling here used to
    // overwrite `draft.animationTimestamp`, so a single frame stamped two
    // instants and the later one won — invisible under the real clock, and a
    // guaranteed mismatch under a virtual one.
    let animationTimestamp = draft.animationTimestamp
    var redrawIdentities: Set<Identity> = []
    elidedFrameTimingRecorder.measure(.animationTick) {
      redrawIdentities = AnimationInjectionStage(animationDraft: draft.animationDraft).apply(
        to: &resolved,
        transactionPlan: FrameAnimationTransactionPlan(
          base: draft.frameContext.transaction,
          segments: draft.frameContext.animationSegments
        ),
        timestamp: animationTimestamp,
        surfaceSize: animationSurfaceSize(for: draft.frameTailInput.proposal),
        resolvedNodesComputed: draft.resolveContext.resolveWorkTracker?
          .snapshot.resolvedNodesComputed,
        evaluatedNodeIDs: draft.frameTailInput.evaluatedNodeIDs,
        graphAnimationInputToken: draft.frameTailInput.graphAnimationInputToken,
        frameHeadTransaction: draft.transaction
      )
    }

    draft.resolved = resolved
    // Injection rewrites already-resolved values, so the tail cannot infer
    // these from `invalidatedIdentities`. Carry them so the raster reuse
    // resolver can refuse to claim damage completeness on an animating frame.
    draft.frameTailInput.animationRedrawIdentities = redrawIdentities
    // Worker-safe snapshotting of lazy indexed child sources is only needed
    // when the frame tail runs off-main. One-shot renders run the tail
    // synchronously on the main actor, so they skip it.
    if mode == .abortable,
      frameTailRenderer.needsIndexedChildSourceWorkerSnapshot(draft.frameTailInput)
    {
      draft.transaction.materializePreparedState()
      // Late preferences rebuild the presentation from the canonical tree.
      // Freeze its sources once so reconciliation and any subsequent layout
      // pass retain the same rows that made this frame eligible for the worker.
      let canonical = indexedChildSourceWorkerSnapshot(of: draft.frameTailInput.canonicalResolved)
      draft.frameTailInput.canonicalResolved = canonical
      var presented = canonical
      draft.animationDraft.controller.reapplyCurrentResolvedPresentation(to: &presented)
      // Removal overlays come from a previous tree and can introduce sources
      // that were absent from this frame's canonical content.
      if presented.customLayoutFallbackSummary.mainActorOnlyIndexedChildSourceCount > 0 {
        presented = indexedChildSourceWorkerSnapshot(of: presented)
      }
      draft.resolved = presented
      draft.transaction.recordPreparedGraphState()
      draft.transaction.suspendPreparedState()
    }

    // Second drain: any anchor-projection work the injection stage's applies
    // performed lands on the same per-draft tracker (see computeFrameHead).
    draft.resolveContext.resolveWorkTracker?.recordLifetimeAnchorTallies(
      viewGraph.resolveDiagnostics.takeLifetimeAnchorTallies()
    )

    return draft
  }

  func prepareFrameHead<V: View>(
    _ root: V,
    context: ResolveContext,
    proposal: ProposedSize,
    frameInstant: MonotonicInstant = .now()
  ) -> FrameHeadDraft {
    let draft = computeFrameHead(
      root,
      context: context,
      proposal: proposal,
      frameInstant: frameInstant,
      mode: .abortable
    )
    return injectAnimations(
      into: draft,
      mode: .abortable
    )
  }

  private func preparedResolveContext(
    _ context: ResolveContext
  ) -> ResolveContext {
    storeObservationBridge(context.observationBridge)
    return context
  }

  private func baselineCheckpoints(
    for mode: FrameHeadMode
  ) -> FrameHeadBaselineCheckpoints? {
    switch mode {
    case .oneShot:
      nil
    case .abortable:
      FrameHeadBaselineCheckpoints(
        frameState: frameState.makeCheckpoint(),
        frameInputs: frameInputs.makeCheckpoint()
      )
    }
  }

  private func storeResolveInputs(
    in resolveContext: inout ResolveContext,
    proposal: ProposedSize,
    frameInstant: MonotonicInstant,
    animationController: AnimationController
  ) -> FrameResolveInputs {
    var resolveInputs = frameState.prepareInputs(
      from: resolveContext,
      proposal: proposal
    )
    invalidateValueAnimationOwners(
      in: &resolveInputs,
      contentRootIdentity: resolveContext.identity,
      frameInstant: frameInstant,
      animationController: animationController
    )
    let rawInvalidatedIdentities = resolveInputs.invalidatedIdentities
    translatePresentationPortalInvalidations(
      in: &resolveInputs,
      contentRootIdentity: resolveContext.identity,
      portalRootIdentity: presentationPortalIdentity(for: resolveContext.identity),
      frameInstant: frameInstant,
      animationController: animationController
    )
    // Diagnostic (inert unless SWIFTTUI_INVAL_TRACE): decompose how this frame's
    // invalidation set was assembled — raw scheduler set vs portal-translation
    // rewrite vs the force-root decision — to pin what injects an ancestor of a
    // reused subtree (e.g. the content root) on a presentation open/close.
    InvalidationSourceTrace.recordFrame(
      raw: rawInvalidatedIdentities,
      translated: resolveInputs.invalidatedIdentities,
      usesSelectiveEvaluation: resolveInputs.usesSelectiveEvaluation,
      disabledReasons: resolveInputs.selectiveEvaluationDisabledReasons.map(\.rawValue)
    )
    frameInputs.store(resolveInputs)
    resolveContext.frameInputs = frameInputs
    return resolveInputs
  }

  /// Ticks the data of `Animatable` views and modifiers and makes their
  /// owners part of this frame's invalidation.
  ///
  /// The controller samples each value animation once for the frame and
  /// names the identities whose bodies read the samples. They join the
  /// invalidation set before it is stored and before graph evaluation, so
  /// the dirty-frontier plan evaluates only those bodies, and retained
  /// layout, extraction reuse and raster damage see them as changed. An
  /// owner is invalidated like a state reader: its identity goes through the
  /// portal translation that follows, and the root's forces a root pass.
  private func invalidateValueAnimationOwners(
    in resolveInputs: inout FrameResolveInputs,
    contentRootIdentity: Identity,
    frameInstant: MonotonicInstant,
    animationController: AnimationController
  ) {
    let viewGraph = viewGraph
    let owners = animationController.beginValueSiteFrame(at: frameInstant) { viewNodeID in
      viewGraph.nodeForViewNodeID(viewNodeID).map { viewGraph.stateReaderIdentity(of: $0) }
    }
    guard !owners.isEmpty, !owners.isSubset(of: resolveInputs.invalidatedIdentities) else {
      return
    }
    let invalidated = resolveInputs.invalidatedIdentities.union(owners)
    resolveInputs.invalidatedIdentities = invalidated
    resolveInputs.invalidationSummary = .init(invalidatedIdentities: invalidated)
    guard resolveInputs.usesSelectiveEvaluation, invalidated.contains(contentRootIdentity) else {
      return
    }
    resolveInputs.usesSelectiveEvaluation = false
    resolveInputs.selectiveEvaluationDisabledReasons.append(.rootInvalidated)
  }

  private func translatePresentationPortalInvalidations(
    in resolveInputs: inout FrameResolveInputs,
    contentRootIdentity: Identity,
    portalRootIdentity: Identity,
    frameInstant: MonotonicInstant,
    animationController: AnimationController
  ) {
    guard !resolveInputs.invalidatedIdentities.isEmpty else {
      return
    }

    let originalIdentities = resolveInputs.invalidatedIdentities
    let originalAnimationSegments = resolveInputs.animationSegments
    let activeOverlayEntryIdentities = activePresentationOverlayEntryIdentities(
      portalRootIdentity: portalRootIdentity
    )
    let displacedBatchIDs = resolveInputs.rewriteInvalidationIdentities { identities in
      viewGraph.translatePresentationPortalInvalidations(
        identities,
        portalRootIdentity: portalRootIdentity,
        activeOverlayEntryIdentities: activeOverlayEntryIdentities
      )
    }
    if !displacedBatchIDs.isEmpty {
      animationController.parkSupersededBatchCompletions(
        displacedBatchIDs,
        at: frameInstant
      )
    }
    guard
      resolveInputs.invalidatedIdentities != originalIdentities
        || resolveInputs.animationSegments != originalAnimationSegments
    else {
      return
    }

    let translatedIdentities = resolveInputs.invalidatedIdentities
    resolveInputs.usesSelectiveEvaluation = FrameResolveState.selectiveEvaluationDecision(
      enabled: frameState.selectiveEvaluationEnabled,
      environmentRequiresRoot: resolveInputs.environmentRequiresRootEvaluation,
      rootInvalidated: translatedIdentities.contains(contentRootIdentity)
    )
    if resolveInputs.usesSelectiveEvaluation {
      resolveInputs.selectiveEvaluationDisabledReasons = []
    } else if !translatedIdentities.contains(contentRootIdentity) {
      resolveInputs.selectiveEvaluationDisabledReasons.removeAll {
        $0 == .rootInvalidated
      }
    }
  }

  private func activePresentationOverlayEntryIdentities(
    portalRootIdentity: Identity
  ) -> Set<Identity> {
    Set(
      presentationPortalState.overlayEntries().map { entry in
        PresentationOverlayEntryIdentityScheme.entryIdentity(
          portalRootIdentity: portalRootIdentity,
          entryID: entry.id
        )
      }
    )
  }

  private func beginGraphEvaluation(
    resolveContext: inout ResolveContext,
    resolveInputs: FrameResolveInputs
  ) -> ObservationBridgeDraft? {
    // Fresh observation window per head attempt: declaration emitters report
    // every resolve into the live-state log, and the post-evaluation portal
    // escalation reads it (see `resolveGraphHead`). The observer rides the
    // propagated context so evaluator closures captured on earlier frames
    // keep reporting into the current frame's log.
    presentationPortalState.triggerObservations.reset()
    resolveContext.presentationTriggerObserver = presentationPortalState.triggerObservations
    viewGraph.beginFrame()
    if resolveInputs.usesSelectiveEvaluation {
      viewGraph.invalidateAndQueueDirty(resolveInputs.invalidatedIdentities)
      queueRetainedReuseSuppressionScope(resolveInputs.retainedReuseSuppressionScope)
    } else {
      viewGraph.invalidate(resolveInputs.invalidatedIdentities)
    }
    resolveContext.viewGraph = viewGraph
    return resolveContext.observationBridge?.makeDraft(
      attaching: viewGraph
    )
  }

  private func queueRetainedReuseSuppressionScope(
    _ scope: RetainedReuseSuppressionScope
  ) {
    guard !scope.isEmpty,
      !scope.suppressesAll
    else {
      return
    }
    viewGraph.invalidateAndQueueDirtyDescendants(
      of: scope.identities,
      focusPresentationMembers: scope.focusPresentationMembers
    )
  }

  /// Whether this frame's narrow evaluation may have changed the
  /// overlay-entry set, requiring the portal root to re-reconcile:
  ///
  /// - an emitter observed ACTIVE (open, or item change while presented —
  ///   conservative: re-reconciling an unchanged declaration is idempotent),
  /// - an emitter observed INACTIVE whose source is still declared (close),
  /// - a declared source whose graph node departed this frame (prune —
  ///   the emitter is gone, so no observation can report the close).
  private func presentationPortalRequiresReconcileEscalation(
    portal: PresentationPortalPreparation
  ) -> Bool {
    let observations = presentationPortalState.triggerObservations.observations
    let declaredSources = portal.draft.declaredSourceIdentities()
    if observations.contains(where: { observation in
      observation.isActive || declaredSources.contains(observation.sourceIdentity)
    }) {
      return true
    }
    guard !declaredSources.isEmpty else {
      return false
    }
    return declaredSources.contains { !viewGraph.containsNode(for: $0) }
  }

  /// Re-evaluates the frame from the root when a dirty-frontier evaluation
  /// committed a changed preference output beneath a served ancestor
  /// (`ViewGraph.notePreferenceOutputChanged`). The presentation portal has
  /// its own escalation for the presentation declaration preference; this
  /// covers the general preference channel — navigation destination
  /// declarations and pop chains, `transformPreference`/
  /// `overlayPreferenceValue` chains, toolbar and title hosts — whose
  /// consumers otherwise re-stitch from snapshots computed over the previous
  /// frame's values. Publication becomes root-rooted exactly as for a nil
  /// plan. Returns whether the root evaluation ran.
  private func escalateForPreferenceDelta(
    graphDraft: ViewGraphFrameDraft,
    resolveInputs: FrameResolveInputs
  ) -> Bool {
    guard viewGraph.takePreferenceDeltaEscalation() else {
      return false
    }
    graphDraft.recordDirtyEvaluationPlan(
      nil,
      diagnostics: DirtyEvaluationPlanDiagnostics(
        result: "nil_preference_delta",
        invalidatedIdentityCount: resolveInputs.invalidatedIdentities.count
      )
    )
    _ = viewGraph.evaluateDirtyNodes(using: nil)
    return true
  }

  private func escalateToPresentationPortalReconcile(
    portal: PresentationPortalPreparation,
    graphDraft: ViewGraphFrameDraft,
    resolveInputs: FrameResolveInputs
  ) {
    viewGraph.queueDirty([portal.graphRootIdentity])
    let escalation:
      (
        plan: DirtyEvaluationPlan?,
        diagnostics: DirtyEvaluationPlanDiagnostics?
      )
    // Diagnostics are always attached so a publication-oracle violation
    // never arrives context-free (F92); the flag gates only the expensive
    // identity census input.
    let escalationEvaluation = viewGraph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: RuntimeRegistrationPublicationDiagnosticsConfiguration.isEnabled
        ? resolveInputs.invalidatedIdentities : []
    )
    escalation = (escalationEvaluation.plan, escalationEvaluation.diagnostics)
    // Accumulates onto the first plan's publication roots; a nil escalation
    // plan falls back to `.all` and the full root evaluation below.
    graphDraft.recordDirtyEvaluationPlan(
      escalation.plan,
      diagnostics: escalation.diagnostics
    )
    graphDraft.recordPresentationPortalEscalation()
    _ = viewGraph.evaluateDirtyNodes(using: escalation.plan)
  }

  /// A declared-child consumer must re-run its own splice/drop operation when
  /// a selectively evaluated producer changes that shape. Wait until the
  /// frontier has unwound, then include every additional evaluator in this
  /// draft's registration publication, just as for the initial frontier.
  private func recomposeDeclaredChildren(graphDraft: ViewGraphFrameDraft) {
    var evaluatedOwners: Set<NodeOwnerLifetimeID> = []
    var rounds = 0
    while true {
      let owners = viewGraph.takeDeclaredChildRecompositionRequests()
      guard !owners.isEmpty else { return }
      let requiresRoot = !owners.isDisjoint(with: evaluatedOwners) || rounds >= 16
      evaluatedOwners.formUnion(owners)
      rounds += 1
      if requiresRoot, let root = viewGraph.root {
        // A repeated request cannot converge by repeating the same narrow
        // work. Let normal root descent perform every consumption once.
        viewGraph.queueDirtyEvaluationOwners([root.ownerLifetimeID])
      } else {
        viewGraph.queueDirtyEvaluationOwners(owners)
      }
      let evaluation = viewGraph.selectiveDirtyEvaluationPlanWithDiagnostics(
        invalidatedIdentities: []
      )
      graphDraft.recordDirtyEvaluationPlan(evaluation.plan, diagnostics: evaluation.diagnostics)
      _ = viewGraph.evaluateDirtyNodes(using: evaluation.plan)
      if requiresRoot {
        _ = viewGraph.takeDeclaredChildRecompositionRequests()
        return
      }
    }
  }

  /// The frame head's pass for the `Animatable` views and modifiers of the
  /// transition bodies this frame inserts.
  ///
  /// Such a site resolves in the head with the data of the identity phase,
  /// before the injection stage has qualified the insertion. When some site
  /// resolved for the first time this frame and a transition with a body was
  /// newly registered, the controller qualifies the insertions now, on the
  /// tree as resolved so far, starts each site's animation from the data of
  /// the body's `.willAppear` phase, and names the views that have to run
  /// again. They are queued dirty and evaluated here, like the head's other
  /// same-frame escalations, so the first presented frame shows the origin
  /// values. The injection stage reads the decisions made here.
  ///
  /// Every other frame pays the controller's two emptiness checks.
  private func startTransitionBodySiteAnimations(
    animationDraft: AnimationFrameDraft,
    graphDraft: ViewGraphFrameDraft,
    resolveContext: ResolveContext,
    resolveInputs: FrameResolveInputs
  ) {
    let controller = animationDraft.controller
    guard controller.hasFreshTransitionBodySites, viewGraph.root != nil else {
      return
    }
    let resolved = wrapInContainerSafeArea(
      renderPipelineContentTree(viewGraph.snapshot()),
      context: resolveContext
    )
    let viewGraph = viewGraph
    let owners = controller.prepareTransitionBodyInsertions(
      in: resolved,
      transactionPlan: FrameAnimationTransactionPlan(
        base: resolveInputs.transaction,
        segments: resolveInputs.animationSegments
      ),
      reEvaluatedNodeIDs: viewGraph.evaluatedNodeIDsThisFrame,
      isLiveNode: { viewGraph.nodeForViewNodeID($0) != nil }
    ) { viewNodeID in
      viewGraph.nodeForViewNodeID(viewNodeID).map { viewGraph.stateReaderIdentity(of: $0) }
    }
    guard !owners.isEmpty else {
      return
    }
    viewGraph.invalidateAndQueueDirty(owners)
    let evaluation = viewGraph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: RuntimeRegistrationPublicationDiagnosticsConfiguration.isEnabled
        ? owners : []
    )
    graphDraft.recordDirtyEvaluationPlan(evaluation.plan, diagnostics: evaluation.diagnostics)
    viewGraph.reevaluatingThisFrame {
      _ = viewGraph.evaluateDirtyNodes(using: evaluation.plan)
      recomposeDeclaredChildren(graphDraft: graphDraft)
    }
    // The owners ran with other data than the first time. A preference one
    // of them writes (a presentation it declares is one) is then not what
    // the views above composed on this frame, which was the output of the
    // first run. They compose again, from the root, as they do when a
    // narrow evaluation changes a preference below a view that was served:
    // the head's checks for that ran before this pass. A body whose sites
    // write no preference pays the check and nothing more.
    _ = escalateForPreferenceDelta(graphDraft: graphDraft, resolveInputs: resolveInputs)
  }

  private func installPresentationPortalEvaluator<V: View>(
    _ root: V,
    resolveContext: ResolveContext,
    resolveInputs: FrameResolveInputs
  ) -> PresentationPortalPreparation {
    let presentationPortalContext = resolveContext.replacingIdentity(
      with: presentationPortalIdentity(for: resolveContext.identity)
    )
    let hasExistingPresentationPortalRoot = viewGraph.containsNode(
      for: presentationPortalContext.identity
    )
    let presentationPortalDraft = presentationPortalState.makeDraft()
    let wrappedRoot = PresentationPortalRoot(
      content: root,
      portalState: presentationPortalDraft,
      contentRootIdentity: resolveContext.identity
    )
    // Capture the stateless resolver, not this coordinator: the coordinator
    // owns the graph that stores these escaping evaluators.
    let resolver = resolver
    viewGraph.setRootEvaluator(rootIdentity: presentationPortalContext.identity) {
      _ = resolver.resolve(wrappedRoot, in: presentationPortalContext)
    }
    viewGraph.setEvaluator(for: presentationPortalContext.identity) {
      _ = resolver.resolve(wrappedRoot, in: presentationPortalContext)
    }
    // F08 step 4: a selective frame with invalidations no longer queues the
    // portal root eagerly (the removed third condition,
    // `!resolveInputs.invalidatedIdentities.isEmpty`, made every interaction
    // frame's frontier root-rooted). Declarative activation flips are
    // observed by the declaration emitters during subtree evaluation and
    // escalate to a portal-root re-resolve after the narrow plan runs
    // (`escalateToPresentationPortalReconcile`), so open/close/prune keep
    // their same-frame semantics. Stale overlay-entry identities that the
    // portal translation leaves unmapped resolve onto their nearest live
    // ancestor at the queue boundary (`ViewGraph.nodeIDsForInvalidation`,
    // F10 slice 1) — for an absent overlay host that is the portal root
    // itself, whose re-resolve recomposes the overlay.
    // Pre-plan escalation prediction: a queued-dirty emitter (or one below a
    // queued dirty ancestor) for a DECLARED source is guaranteed to re-resolve
    // this frame and re-observe, so the post-plan reconcile escalation would
    // root the frame at the portal anyway — after a narrow plan already
    // re-resolved overlapping subtrees. Rooting the plan here runs the frame
    // as ONE portal-root pass instead (transition-replay frames of an open
    // sheet previously paid narrow-plan + escalation ≈ 2× resolve). A departed
    // declared source (node pruned) is the same story. New activations (source
    // not yet declared) keep the cheap narrow plan and reach the portal root
    // through the post-plan escalation backstop, as do declared sources whose
    // emitter identity is not (yet) known to the sticky observation map.
    let declaredSources = presentationPortalDraft.declaredSourceIdentities()
    let emittersBySource =
      presentationPortalState.triggerObservations.emitterIdentitiesBySource
    let predictedReconcileEscalation = declaredSources.contains { source in
      guard viewGraph.containsNode(for: source) else {
        return true
      }
      guard let emitter = emittersBySource[source] else {
        return false
      }
      return viewGraph.hasQueuedDirtyEvaluationPath(to: emitter)
    }
    let shouldQueuePresentationPortalRoot =
      !hasExistingPresentationPortalRoot
      || !resolveInputs.usesSelectiveEvaluation
      || predictedReconcileEscalation
    if shouldQueuePresentationPortalRoot {
      viewGraph.queueDirty([presentationPortalContext.identity])
    }

    return PresentationPortalPreparation(
      graphRootIdentity: presentationPortalContext.identity,
      queuedRoot: shouldQueuePresentationPortalRoot,
      predictedRoot: predictedReconcileEscalation,
      draft: presentationPortalDraft
    )
  }

  private func resolveGraphHead(
    resolveContext: ResolveContext,
    graphDraft: ViewGraphFrameDraft,
    animationDraft: AnimationFrameDraft,
    resolveInputs: FrameResolveInputs,
    canUseSelectiveEvaluation: Bool,
    portal: PresentationPortalPreparation,
    clock: ContinuousClock
  ) -> (resolved: ResolvedNode, resolveDuration: Duration) {
    let (_, resolveDuration): (Void, Duration)
    animationDraft.controller.beginTransitionCollection()
    if canUseSelectiveEvaluation, !viewGraph.hasDirtyWork {
      // Nothing is dirty: keep the existing snapshot and leave root evaluator
      // registrations untouched for this frame.
      let diagnostics = viewGraph.noDirtyWorkPlanDiagnostics(
        invalidatedIdentities: RuntimeRegistrationPublicationDiagnosticsConfiguration.isEnabled
          ? resolveInputs.invalidatedIdentities : []
      )
      graphDraft.recordUnchangedDirtyEvaluation(diagnostics: diagnostics)
      resolveDuration = .zero
    } else {
      let dirtyEvaluation:
        (
          plan: DirtyEvaluationPlan?,
          diagnostics: DirtyEvaluationPlanDiagnostics?
        )
      // Diagnostics are always attached so a publication-oracle violation
      // never arrives context-free (F92); the flag gates only the expensive
      // identity census input.
      let censusIdentities =
        RuntimeRegistrationPublicationDiagnosticsConfiguration.isEnabled
        ? resolveInputs.invalidatedIdentities : []
      if canUseSelectiveEvaluation {
        let evaluation = viewGraph.selectiveDirtyEvaluationPlanWithDiagnostics(
          invalidatedIdentities: censusIdentities
        )
        dirtyEvaluation = (evaluation.plan, evaluation.diagnostics)
      } else {
        dirtyEvaluation = (
          nil,
          viewGraph.disabledSelectiveEvaluationPlanDiagnostics(
            invalidatedIdentities: censusIdentities,
            selectiveEvaluationDisabledReasons: resolveInputs
              .diagnosticSelectiveEvaluationDisabledReasonNames
          )
        )
      }
      let dirtyEvaluationPlan = dirtyEvaluation.plan
      graphDraft.recordDirtyEvaluationPlan(
        dirtyEvaluationPlan,
        diagnostics: dirtyEvaluation.diagnostics
      )

      (_, resolveDuration) = measurePhase(clock: clock) {
        withAnimationDraftSinks(animationDraft) {
          _ = viewGraph.evaluateDirtyNodes(
            using: dirtyEvaluationPlan
          )
          recomposeDeclaredChildren(graphDraft: graphDraft)
          // Portal reconcile escalation: a narrow plan cannot consume the
          // presentation declaration preference (only the portal root's own
          // resolve reconciles it), so when this frame's emitter
          // observations — or a departed declared source — prove the
          // overlay-entry set may have changed, re-evaluate from the portal
          // root within the same frame. The accumulated `.subtrees`
          // publication becomes root-rooted and routes onto the
          // fingerprint-delta commit body.
          var portalEscalated = false
          if dirtyEvaluationPlan != nil,
            !portal.queuedRoot,
            presentationPortalRequiresReconcileEscalation(portal: portal)
          {
            escalateToPresentationPortalReconcile(
              portal: portal,
              graphDraft: graphDraft,
              resolveInputs: resolveInputs
            )
            portalEscalated = true
          }
          // The general preference channel: a portal-root re-resolve above
          // already re-composed every consumer, so it also settles any delta
          // the narrow plan committed (drain the request); otherwise a
          // changed preference output beneath a served ancestor escalates
          // the frame to the root evaluator.
          if dirtyEvaluationPlan != nil {
            if portalEscalated {
              _ = viewGraph.takePreferenceDeltaEscalation()
            } else {
              _ = escalateForPreferenceDelta(
                graphDraft: graphDraft,
                resolveInputs: resolveInputs
              )
            }
          }
          // A transition body inserted this frame can hold a view or a
          // modifier that conforms to `Animatable`. It has just resolved
          // with the data of the identity phase; its animation starts from
          // the data of the `.willAppear` phase, and its body runs again
          // with that before the frame is final.
          startTransitionBodySiteAnimations(
            animationDraft: animationDraft,
            graphDraft: graphDraft,
            resolveContext: resolveContext,
            resolveInputs: resolveInputs
          )
        }
      }
    }
    // Prune transition registrations for nodes that were freshly re-evaluated
    // this frame yet declared no `.transition()` (they dropped the modifier).
    // Only the *evaluated* set is passed — reused subtrees are untouched, so
    // their still-valid registrations are preserved across selective frames.
    // A registration another node declared also goes when that node has left
    // the graph.
    let graph = viewGraph
    animationDraft.controller.finishTransitionCollection(
      reEvaluatedNodeIDs: graph.evaluatedNodeIDsThisFrame,
      isLiveNode: { graph.nodeForViewNodeID($0) != nil }
    )

    let resolved = wrapInContainerSafeArea(
      renderPipelineContentTree(viewGraph.snapshot()),
      context: resolveContext
    )
    return (resolved, resolveDuration)
  }

  private func makeFrameTailProducts(
    renderGeneration: RenderGeneration,
    resolveContext: ResolveContext,
    resolveInputs: FrameResolveInputs,
    resolved: ResolvedNode
  ) -> (frameContext: FrameContext, frameTailInput: FrameTailInput) {
    let frameTailRetainedInput = frameTailRenderer.retainedInput(
      invalidatedIdentities: resolveInputs.invalidatedIdentities
    )
    // The composed pipeline's entry points are all main-actor, and trees
    // whose custom-layout nesting exceeds the worker budget are disqualified
    // from worker offload, so this context can carry the main-thread depth
    // limit: the small-stack worker only ever sees trees within its budget.
    let layoutPassContext = LayoutPassContext(
      customLayoutCacheStore: customLayoutCacheStore,
      retainedLayout: frameTailRetainedInput.retainedLayout,
      invalidatedIdentities: resolveInputs.invalidatedIdentities,
      customLayoutCompatibilityDepthLimit:
        LayoutPassContext.mainActorCustomLayoutCompatibilityDepthLimit,
      retainedValidationRecorder: RetainedValidationRecorder.isEnabled ? .init() : nil
    )
    let frameContext = FrameContext(
      environment: resolveInputs.environment,
      transaction: resolveInputs.transaction,
      invalidatedIdentities: resolveInputs.invalidatedIdentities,
      animationSegments: resolveInputs.animationSegments
    )
    let frameTailInput = FrameTailInput(
      generation: renderGeneration,
      canonicalResolved: resolved,
      resolved: resolved,
      proposal: resolveInputs.proposal,
      rootIdentity: resolveContext.identity,
      retained: frameTailRetainedInput,
      layoutPassContext: layoutPassContext,
      graphAnimationInputToken: viewGraph.animationInputMutationToken,
      evaluatedNodeIDs: viewGraph.evaluatedNodeIDsThisFrame,
      animationSegmentTargetIdentities: AnimationInvalidationSegments.identityUnion(
        resolveInputs.animationSegments
      ),
      // Latch the layout shadow oracle's per-frame sampling decision here on
      // the main actor; the layout stage may run off-main, where this
      // `@MainActor` state is unreadable (same latch as the raster oracle's).
      verifyLayoutShadow: SoundnessProbeConfiguration.isSampledFrame,
      boundsRasterSurfaceToProposal: frameState.boundsRasterSurfaceToProposal
    )
    return (frameContext, frameTailInput)
  }

  private func preparedCheckpoints(
    for mode: FrameHeadMode,
    graphDraft: ViewGraphFrameDraft,
    baseline: FrameHeadBaselineCheckpoints?,
    frameHeadTimingRecorder: FrameHeadTimingRecorder
  ) -> FrameHeadCheckpoints? {
    switch mode {
    case .oneShot:
      return nil
    case .abortable:
      guard let baseline else {
        preconditionFailure("Abortable frame heads require baseline checkpoints.")
      }
      elidedFrameTimingRecorder.measure(.graphCheckpointCreate) {
        frameHeadTimingRecorder.measure(.graphCheckpointCreate) {
          graphDraft.recordPreparedCheckpoint(from: viewGraph)
        }
      }
      return FrameHeadCheckpoints(
        baselineFrameState: baseline.frameState,
        baselineFrameInputs: baseline.frameInputs,
        preparedFrameState: frameState.makeCheckpoint(),
        preparedFrameInputs: frameInputs.makeCheckpoint()
      )
    }
  }

  private func wrapInContainerSafeArea(
    _ resolved: ResolvedNode,
    context: ResolveContext
  ) -> ResolvedNode {
    let safeAreaInsets = context.environmentValues.safeAreaInsets
    guard !safeAreaInsets.isZero else {
      return resolved
    }

    return ResolvedNode(
      identity: resolved.identity.child(.named("ContainerSafeArea")),
      kind: .view(.containerSafeArea),
      children: [resolved],
      environmentSnapshot: context.environment,
      transactionSnapshot: context.transaction,
      layoutBehavior: .padding(safeAreaInsets)
    )
  }

}

@MainActor
package func indexedChildSourceWorkerSnapshot(
  of node: ResolvedNode
) -> ResolvedNode {
  var node = node
  node.children = node.children.map(indexedChildSourceWorkerSnapshot(of:))

  guard let source = node.indexedChildSource,
    !source.canRunOnWorker
  else {
    return node
  }

  // The canonical source may have widths applied by an earlier committed
  // frame. Freeze its original rows so worker discovery can still widen them.
  source.beginHostedTableColumnDiscovery()
  let elements = (0..<source.count).map { index in
    source.childElements(at: index).map(indexedChildSourceWorkerSnapshot(of:))
  }
  node.indexedChildSource = IndexedChildSourceSnapshot(
    identityRoot: source.identityRoot,
    measurementSignature: source.measurementSignature,
    children: (0..<source.count).map { indexedChildSourceWorkerSnapshot(of: source.child(at: $0)) },
    elements: elements,
    identities: (0..<source.count).map { source.elementIdentity(at: $0) },
    tags: (0..<source.count).map { source.elementSelectionTag(at: $0) },
    segments: (0..<source.count).map { source.estimationSegment(at: $0) },
    duplicateEntityIssues: source.duplicateEntityIssues,
    tableColumnWidthRetention: source.tableColumnWidthRetention
  )
  return node
}

private struct FrameHeadBaselineCheckpoints {
  var frameState: FrameResolveState.Checkpoint
  var frameInputs: FrameResolveInputBox.Checkpoint
}

private struct PresentationPortalPreparation {
  var graphRootIdentity: Identity
  var queuedRoot: Bool
  var predictedRoot: Bool
  var draft: PresentationPortalDraft
}

/// Mutates the resolved tree with in-flight animation values after resolve and
/// before measure.
///
/// This is the runtime's explicit animation-injection stage. It is not a new
/// public phase product; it is the single insertion point where resolved
/// animatable values are rewritten before the measure/place tail observes them.
private struct AnimationInjectionStage {
  var animationDraft: AnimationFrameDraft

  /// Returns the identities whose rendered cells this injection rewrote, so
  /// the frame tail can treat them as changed even though they never entered
  /// `invalidatedIdentities`.
  @MainActor
  func apply(
    to resolved: inout ResolvedNode,
    transactionPlan: FrameAnimationTransactionPlan,
    timestamp: MonotonicInstant,
    surfaceSize: CellSize?,
    resolvedNodesComputed: Int?,
    evaluatedNodeIDs: Set<ViewNodeID>,
    graphAnimationInputToken: UInt64,
    frameHeadTransaction: FrameHeadTransaction
  ) -> Set<Identity> {
    let controller = animationDraft.controller
    frameHeadTransaction.measureHeadTiming(.animationProcessResolvedTree) {
      // A fully-reused resolve hands the controller a tree animation-process
      // equivalent to the one it last processed. Only the resolve work tracker
      // proves that reuse: synthetic/direct composition can compute resolved
      // nodes without adding entries to the graph's freshly-evaluated set.
      // Animation-process equivalence deliberately ignores transaction changes
      // when the animatable target snapshot itself is unchanged.
      if resolvedNodesComputed == 0,
        evaluatedNodeIDs.isEmpty,
        controller.canSkipResolvedTreeProcessing(
          transactionPlan: transactionPlan,
          graphAnimationInputToken: graphAnimationInputToken
        )
      {
        controller.noteSkippedResolvedTreeProcessing(resolved: resolved)
      } else {
        controller.processResolvedTree(
          resolved,
          transactionPlan: transactionPlan,
          timestamp: timestamp, evaluatedNodeIDs: evaluatedNodeIDs,
          graphAnimationInputToken: graphAnimationInputToken
        )
      }
    }
    var redrawIdentities: Set<Identity> = []
    frameHeadTransaction.measureHeadTiming(.animationApplyInterpolations) {
      redrawIdentities =
        controller.applyInterpolations(
          to: &resolved,
          at: timestamp,
          surfaceSize: surfaceSize
        ).redrawIdentities
    }
    return redrawIdentities
  }
}

private func animationSurfaceSize(for proposal: ProposedSize) -> CellSize? {
  guard
    case .finite(let width) = proposal.width,
    case .finite(let height) = proposal.height
  else {
    return nil
  }

  return CellSize(width: max(0, width), height: max(0, height))
}
