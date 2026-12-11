@MainActor
/// Draft-owned graph frame state that can be committed or discarded as a unit.
///
/// ViewGraph still applies node mutations while preparing the frame. This draft
/// owns the rollback checkpoint and the committed runtime-registration
/// publication plan so the frame-head registration draft never has to reset live
/// registries as part of its own commit.
package final class ViewGraphFrameDraft {
  package enum RuntimeRegistrationPublication: Equatable {
    case unchanged
    case all
    case subtrees([Identity])
  }

  private let liveRegistrations: RuntimeRegistrationSet
  private let checkpoint: ViewGraph.Checkpoint?
  private var preparedCheckpoint: ViewGraph.Checkpoint?
  /// State written against the baseline while the prepared graph was
  /// suspended inside the layout stage, held across the prepared graph's
  /// re-materialization (see `materializePreparedState`). The prepared graph
  /// cannot hold writes to owners it has retired (a departing tab), and the
  /// generation-gated baseline restore that follows would rewind them, so the
  /// next baseline restore re-applies them: the rest of the tail then sees
  /// the committed graph as that work left it, as it does after a write made
  /// while the raster stage is suspended.
  private var baselineStateMutationsAwaitingRestore: ViewGraph.StateMutationOverlay?
  private var dirtyEvaluationPlan: DirtyEvaluationPlan?
  /// The node count the most recent restore actually rewrote (the
  /// generation-gated restore skips nodes whose live generation matches the
  /// image). `nil` until a restore ran. Read by tests asserting restore
  /// precision.
  private(set) package var debugLastRestoreRestoredNodeCount: Int?
  private(set) package var runtimeRegistrationPublication: RuntimeRegistrationPublication =
    .unchanged
  private let publicationDiagnosticsEnabled: Bool
  private var publicationDiagnostics = RuntimeRegistrationPublicationDiagnostics()
  private var graphCheckpointRestoreCount = 0
  private var didCommit = false
  private var didDiscard = false

  package init(
    liveRegistrations: RuntimeRegistrationSet,
    checkpoint: ViewGraph.Checkpoint?,
    publicationDiagnosticsEnabled: Bool =
      RuntimeRegistrationPublicationDiagnosticsConfiguration.isEnabled
  ) {
    self.liveRegistrations = liveRegistrations
    self.checkpoint = checkpoint
    self.publicationDiagnosticsEnabled = publicationDiagnosticsEnabled
    // Cheap context (O(1) reads) is captured regardless of the diagnostics
    // flag, so a publication-oracle violation never arrives context-free
    // (F92). The flag now gates only the expensive census metrics (subtree
    // walks, identity censuses) and the downstream diagnostics exposure.
    publicationDiagnostics.graphCheckpointBaselineNodeCount =
      checkpoint?.index.nodesByNodeID.count
    publicationDiagnostics.nonGraphCheckpointPresent = checkpoint != nil
  }

  package func recordDirtyEvaluationPlan(
    _ plan: DirtyEvaluationPlan?,
    diagnostics dirtyPlanDiagnostics: DirtyEvaluationPlanDiagnostics? = nil
  ) {
    precondition(!didCommit && !didDiscard)
    dirtyEvaluationPlan = plan
    if let plan {
      recordSubtreePublication(rootedAt: plan.frontierIdentities)
    } else {
      runtimeRegistrationPublication = .all
    }
    recordDirtyPlanDiagnostics(dirtyPlanDiagnostics)
  }

  package func recordUnchangedDirtyEvaluation(
    diagnostics dirtyPlanDiagnostics: DirtyEvaluationPlanDiagnostics?
  ) {
    precondition(!didCommit && !didDiscard)
    recordDirtyPlanDiagnostics(dirtyPlanDiagnostics)
  }

  package func recordPresentationPortalRootQueued(
    _ queued: Bool,
    predicted: Bool
  ) {
    publicationDiagnostics.presentationPortalRootQueued = queued
    publicationDiagnostics.presentationPortalRootPredicted = predicted
    publicationDiagnostics.presentationPortalEscalated = false
  }

  package func recordPresentationPortalEscalation() {
    publicationDiagnostics.presentationPortalEscalated = true
  }

  package func recordPreparedCheckpoint(from viewGraph: ViewGraph) {
    precondition(!didCommit && !didDiscard)
    guard checkpoint != nil else {
      return
    }
    preparedCheckpoint = viewGraph.makeCheckpoint()
    publicationDiagnostics.graphCheckpointPreparedNodeCount =
      preparedCheckpoint?.index.nodesByNodeID.count
    publicationDiagnostics.graphCheckpointStrategy = "gen_gated_store"
    if publicationDiagnosticsEnabled {
      // The candidate count walks frontier subtrees — census-tier cost,
      // opt-in only.
      publicationDiagnostics.graphCheckpointDirtySubtreeCandidateNodeCount =
        graphCheckpointDirtySubtreeCandidateNodeCount(in: viewGraph)
    }
  }

  /// Restores the prepared checkpoint. With `carryingBaselineStateMutations`,
  /// the baseline's restorable state writes are first held for the next
  /// baseline restore; pass it only when re-materializing after a suspension
  /// whose writes must survive the round trip.
  package func materializePreparedState(
    in viewGraph: ViewGraph,
    preservingCurrentStateMutations: Bool = false,
    carryingBaselineStateMutations: Bool = false
  ) {
    precondition(!didCommit && !didDiscard)
    guard let preparedCheckpoint else {
      return
    }
    if carryingBaselineStateMutations, let checkpoint {
      let baselineStateMutations = viewGraph.stateMutationOverlay(restorableInto: checkpoint)
      if !baselineStateMutations.isEmpty {
        baselineStateMutationsAwaitingRestore = baselineStateMutations
      }
    }
    restoreGraphState(
      targetCheckpoint: preparedCheckpoint,
      in: viewGraph,
      preservingCurrentStateMutations: preservingCurrentStateMutations
    )
  }

  /// Whether the live graph has retired an owner the baseline still holds:
  /// with the prepared state materialized, a departure this draft has not
  /// committed. Work that runs while it is live would find that owner gone
  /// although its tasks and handlers are still dispatched against it.
  package func liveGraphRetiresBaselineOwner(in viewGraph: ViewGraph) -> Bool {
    guard let checkpoint else {
      return false
    }
    return checkpoint.index.nodesByOwnerLifetimeID.keys.contains {
      viewGraph.nodeForOwnerLifetimeID($0) == nil
    }
  }

  package func restoreBaselineState(
    in viewGraph: ViewGraph,
    preservingCurrentStateMutations: Bool = false
  ) {
    precondition(!didCommit && !didDiscard)
    guard let checkpoint else {
      return
    }
    let baselineStateMutations = baselineStateMutationsAwaitingRestore
    baselineStateMutationsAwaitingRestore = nil
    restoreGraphState(
      targetCheckpoint: checkpoint,
      in: viewGraph,
      preservingCurrentStateMutations: preservingCurrentStateMutations,
      reapplying: baselineStateMutations
    )
  }

  /// No frame tail follows an elided commit to replace geometry pruned by
  /// full or scoped registration publication. Its last published geometry
  /// remains authoritative until a rendered frame commits a new snapshot.
  package func commitElidedRuntimeRegistrations(
    from viewGraph: ViewGraph
  ) -> RuntimeRegistrationDiagnostics {
    guard let registry = liveRegistrations.scrollPositionRegistry else {
      return commitRuntimeRegistrations(from: viewGraph)
    }
    return registry.preservingGeometry {
      commitRuntimeRegistrations(from: viewGraph)
    }
  }

  @discardableResult
  package func commitRuntimeRegistrations(
    from viewGraph: ViewGraph
  ) -> RuntimeRegistrationDiagnostics {
    precondition(!didCommit && !didDiscard)
    var restoredNodeCount: Int?
    // On `.all` frames the publication-delta check below already builds the
    // current fingerprint; reuse it for the commit record instead of rebuilding
    // the full O(visitedNodeIDs) fingerprint a second time. Other branches leave
    // this nil and the record call rebuilds.
    var committedFingerprint: RuntimeRegistrationGraphFingerprint?
    var usedScopedRestore = false
    var publicationIsUnchanged = false
    let targetIdentity = liveRegistrations.targetIdentity
    let registrationTargetChanged =
      !viewGraph.runtimeRegistrationTargetMatches(targetIdentity)
    if registrationTargetChanged {
      // A committed graph fingerprint only describes the registry instances
      // it was published into. A fresh ResolveContext target starts empty even
      // when the graph is byte-unchanged, so no delta can populate it.
      runtimeRegistrationPublication = .all
    }
    // In-place registration refreshes (a reused toolbar strip re-capturing its
    // item actions in the late-preference stage) mutate node records outside
    // any dirty plan; their refreshed records reach the live registry only
    // through this publication. Merge them in — on a plan-less frame this
    // escalates `.unchanged` to a narrow `.subtrees` publication, keeping the
    // `.unchanged` commit's byte-stable-fingerprint premise (the F63 DEBUG
    // oracle) true by construction.
    let refreshRoots = viewGraph.takePendingRuntimeRegistrationRefreshRoots()
    if !refreshRoots.isEmpty {
      recordSubtreePublication(rootedAt: refreshRoots)
    }
    switch runtimeRegistrationPublication {
    case .unchanged:
      // Nothing was re-evaluated, so no node's registrations changed. The live
      // registry is the recorded publication target and already holds the last
      // committed (canonical) state. Still refresh the low-volume effect
      // registries from all live nodes because their captures can be replaced
      // in place without dirty graph work. Keep high-volume and order-sensitive
      // registries untouched so unchanged commits do not duplicate focus
      // candidates or handlers.
      restoredNodeCount = 0
      publicationIsUnchanged = true
      viewGraph.republishAllEffectRegistrations(into: liveRegistrations)
    case .all:
      commitFingerprintDeltaPublication(
        from: viewGraph,
        restoredNodeCount: &restoredNodeCount,
        committedFingerprint: &committedFingerprint,
        usedScopedRestore: &usedScopedRestore,
        forceFullPublication: registrationTargetChanged
      )
    case .subtrees(let roots):
      // Two escalations route onto the fingerprint-delta body (the `.all`-frame
      // publication), which restores only the entries whose registrations
      // actually changed and never consumes the frontier roots:
      //
      // 1. Root-rooted covers: a publication whose roots cover the graph root
      //    cannot take the identity-prefix scoped restore — the reset/restore
      //    axes diverge from the structural cover at the portal-host seam (see
      //    ``ViewGraph/runtimeRegistrationRootsRequireFullPublication(_:)``).
      //    The delta body is immune: its roots are fingerprint-entry
      //    identities, so capture-island entries are reached in their own
      //    authored identity space, and it self-escalates to the full
      //    reset-and-rebuild when the delta itself demands one (or when no
      //    committed fingerprint exists to diff against). F08's focus/press
      //    dirty frontier includes the graph root on every interaction frame
      //    (the root node is a dirty focus reader's nearest evaluator
      //    ancestor), so an unconditional full rebuild here costs O(live)
      //    commit per interaction frame — the sheet-scenario regression that
      //    held the 2026-07-03 reland.
      //
      // 2. Wide covers: a frontier that covers most of the live tree makes
      //    the per-node scoped restore O(live) even when almost no
      //    registration actually changed. Narrow, non-root frontiers keep the
      //    O(cover) scoped restore.
      let liveNodeCount = viewGraph.runtimeRegistrationVisitedNodeCount
      if viewGraph.runtimeRegistrationRootsRequireFullPublication(roots)
        || viewGraph.runtimeRegistrationSubtreeCoverReaches(
          (liveNodeCount + 1) / 2,
          rootedAt: roots
        )
      {
        commitFingerprintDeltaPublication(
          from: viewGraph,
          restoredNodeCount: &restoredNodeCount,
          committedFingerprint: &committedFingerprint,
          usedScopedRestore: &usedScopedRestore,
          forceFullPublication: registrationTargetChanged
        )
        break
      }
      // The reset is scoped to `roots`; scope the restore to match instead of
      // re-publishing the whole tree. Untouched subtrees' registrations stay in
      // place, so the result equals a full rebuild for the changed subtrees —
      // this is the O(tree) commit win (the reset already removed exactly these
      // subtrees). See the registration-restore fix plan.
      if publicationDiagnosticsEnabled {
        restoredNodeCount = viewGraph.runtimeRegistrationSubtreeNodeCount(rootedAt: roots)
      }
      // The reset and the restore must select the same identity prefixes,
      // including the resolved-identity space beneath an exact-`.id` host in
      // the cover (`ViewGraph.runtimeRegistrationResetRoots`); a reset by the
      // frontier roots alone left those entries in place for the restore to
      // publish a second time.
      let resetRoots = viewGraph.runtimeRegistrationResetRoots(for: roots)
      liveRegistrations.removeSubtrees(rootedAt: resetRoots)
      viewGraph.restoreRuntimeRegistrationSubtrees(
        rootedAt: resetRoots,
        into: liveRegistrations
      )
      // The scoped restore re-appends the changed subtree's focus registrations
      // at the end; normalize the order-sensitive focus lists back to canonical
      // identity order so the live registry is byte-identical to a full rebuild.
      liveRegistrations.normalizeScopedRestoreOrder()
      // The scoped restore above walks frontier-root ViewNode subtrees, which
      // cannot reach capture-hosted island nodes (lazy tab bodies, portal
      // attachments, lazy viewport entries) that resolved this frame outside any
      // frontier root, and reused stable subtrees are intentionally not walked.
      // Low-volume side-effect handlers on such nodes must still reach the
      // live registries or runtime commit/observation effects cannot invoke
      // them.
      viewGraph.republishAllEffectRegistrations(into: liveRegistrations)
      usedScopedRestore = true
    }
    // Every scoped restore is blind on one axis, and BOTH branches above take
    // one (the fingerprint-delta body restores its delta's roots). The resets
    // select registration-KEY identity prefixes and the restores only write,
    // so an entry registered under an identity outside those roots survives
    // both however dead it is — the `.id(_:)`-re-rooted control whose
    // registration identity is pinned while its node re-mints, and the live
    // node that stopped recording a registration it once made. A full rebuild
    // can produce neither: it resets, then republishes from live node records
    // only. Withdrawing them here is what makes a scoped restore equal the
    // rebuild it stands in for — which is exactly what the oracle below then
    // asserts.
    if usedScopedRestore {
      viewGraph.removeUnjustifiedRuntimeRegistrations(from: liveRegistrations)
    }
    // F04 publication oracle: on sampled probe frames, a scoped restore must
    // leave the live registries equal (keys + stacked-handler counts) to a
    // scratch full rebuild of the current frame's registrations. The scratch
    // set MIRRORS the live set's member shape and receives the same effect
    // republication the live set got, so the two constructions are comparable:
    // registry members are optional, and an unconditional 15-member scratch
    // reports every registration of every registry the live target lacks as
    // `live=0 rebuilt=1` — a comparison artifact, not a scoped-restore defect
    // (publication into an absent registry is a no-op by construction).
    if usedScopedRestore, SoundnessProbeConfiguration.isSampledFrame {
      let scratch = RuntimeRegistrationSet.scratch(mirroringMembershipOf: liveRegistrations)
      viewGraph.restoreCurrentFrameRuntimeRegistrations(into: scratch)
      viewGraph.republishAllEffectRegistrations(into: scratch)
      let live = liveRegistrations.publicationOracleFingerprint()
      let rebuilt = scratch.publicationOracleFingerprint()
      if live != rebuilt {
        // Mid-interaction preservation is part of the full-rebuild contract,
        // not a divergence: every publication teardown (`resetAll`,
        // `removeSubtrees`) spares ACTIVE recognizers and their paired
        // pointer/hover/gesture-state entries (`preservedGestureIdentities`,
        // F101 — a press-departed row's records vanish WITH the row while
        // the live registries deliberately keep the in-flight interaction).
        // The scratch is rebuilt from node records alone and cannot carry
        // that state, so live-side extras keyed exactly by a currently-
        // ACTIVE recognizer's identity are the designed one-interaction
        // window, not a publication bug. The excuse dies with the
        // interaction: the focus-sync liveness passes release a genuinely
        // departed recognizer (and its paired routes) right after commit,
        // so wrongful retention past the interaction still trips the oracle
        // on the next sampled scoped restore.
        let excusableKeys = excusableActiveInteractionKeys()
        let divergedKeys = Set(rebuilt.keys).union(live.keys)
          .filter { live[$0] != rebuilt[$0] }
          .filter { key in
            !(excusableKeys.contains(key) && rebuilt[key] == nil)
          }
          .sorted { $0.description < $1.description }
        if !divergedKeys.isEmpty {
          let diverged =
            divergedKeys
            .prefix(4)
            .map { "\($0) live=\(live[$0] ?? 0) rebuilt=\(rebuilt[$0] ?? 0)" }
          // The forensic context rides the violation itself (F92): the cheap
          // per-frame fields are captured regardless of the publication-
          // diagnostics flag, so a wild violation explains which plan and
          // checkpoint strategy produced it without a pre-set second opt-in.
          let disabledReasons = publicationDiagnostics.selectiveEvaluationDisabledReasons
          SoundnessProbeConfiguration.recordRegistrationPublicationViolation(
            """
            registration publication: scoped restore diverged from full \
            rebuild: \(diverged.joined(separator: ", ")) \
            [mode=\(publicationModeName) roots=\(publicationSubtreeRootCount) \
            dirty_plan=\(publicationDiagnostics.dirtyPlanResult) \
            selective_off=\(disabledReasons.isEmpty ? "-" : disabledReasons.joined(separator: "|")) \
            ckpt=\(publicationDiagnostics.graphCheckpointStrategy ?? "none") \
            portal_queued=\(publicationDiagnostics.presentationPortalRootQueued.map(String.init(describing:)) ?? "-") \
            portal_escalated=\(publicationDiagnostics.presentationPortalEscalated.map(String.init(describing:)) ?? "-")]
            """
          )
        }
      }
    }
    // Committed-handler resolution oracle (2026-07-17 campaign §5): every
    // appear/disappear handler ID the committed tree names must resolve in
    // the just-published live lifecycle registry. A hollow node record — a
    // re-minted or never-applied node adopted in place of the recording
    // owner — leaves the committed tree naming handlers no store can
    // dispatch, and the F04 oracle cannot see it (scoped restore and full
    // rebuild read the same hollowed records). Change handlers ride node
    // dispatch queues rather than committed metadata, so the appear and
    // disappear legs carry the class here.
    if SoundnessProbeConfiguration.isSampledFrame,
      let committedRoot = viewGraph.committedRootSnapshotIfAvailable()
    {
      CommittedHandlerResolutionOracle.inspect(
        committedRoot: committedRoot,
        registrations: liveRegistrations,
        publicationModeName: publicationModeName,
        publicationSubtreeRootCount: publicationSubtreeRootCount
      )
    }
    if publicationIsUnchanged {
      viewGraph.recordCommittedRuntimeRegistrationFingerprintForUnchangedFrame()
    } else {
      viewGraph.recordCommittedRuntimeRegistrationFingerprint(committedFingerprint)
    }
    viewGraph.recordCommittedRuntimeRegistrationTarget(targetIdentity)
    didCommit = true
    var diagnostics = liveRegistrations.diagnostics()
    publicationDiagnostics.publicationMode = publicationModeName
    publicationDiagnostics.subtreeRootCount = publicationSubtreeRootCount
    publicationDiagnostics.graphCheckpointDeltaRestoreCount = graphCheckpointRestoreCount
    publicationDiagnostics.graphCheckpointFallbackRestoreCount = 0
    if publicationDiagnosticsEnabled {
      publicationDiagnostics.restoredNodeCount = restoredNodeCount
      diagnostics.publication = publicationDiagnostics
    }
    return diagnostics
  }

  package func commitScrollGeometry(
    scrollRoutes: [ScrollRoute],
    scrollTargets: [ScrollTarget],
    resolvedScrollPositionRegistry: LocalScrollPositionRegistry?
  ) {
    // Standalone rendering has no host registry; its resolved registrations own the offsets.
    let registry = liveRegistrations.scrollPositionRegistry ?? resolvedScrollPositionRegistry
    registry?.updateGeometry(
      scrollRoutes: scrollRoutes,
      scrollTargets: scrollTargets
    )
    registry?.commitScrollOffsets(scrollRoutes)
  }

  package func discard(
    from viewGraph: ViewGraph,
    preservingCurrentStateMutations: Bool = false
  ) {
    precondition(!didCommit && !didDiscard)
    restoreBaselineState(
      in: viewGraph,
      preservingCurrentStateMutations: preservingCurrentStateMutations
    )
    didDiscard = true
  }

  /// Discards the draft without restoring the baseline checkpoint. For heads
  /// whose baseline predates a sibling frame's commit (a stale baseline): the
  /// head is suspended, so live graph state is the baseline plus the sibling
  /// commits, and restoring the captured baseline would rewind those commits
  /// (the checkpoint's whole-index restore evicts subtrees the sibling
  /// minted). Dropping the pending draft is the only sound action.
  package func discardWithoutRestore() {
    precondition(!didCommit && !didDiscard)
    didDiscard = true
  }

  /// The `.all`-frame publication body: fingerprint-delta scoped restore when
  /// the delta is publishable, full reset-and-rebuild otherwise. Also the
  /// escalation target for `.subtrees` frames whose frontier covers the graph
  /// root or most of the live tree.
  private func commitFingerprintDeltaPublication(
    from viewGraph: ViewGraph,
    restoredNodeCount: inout Int?,
    committedFingerprint: inout RuntimeRegistrationGraphFingerprint?,
    usedScopedRestore: inout Bool,
    forceFullPublication: Bool
  ) {
    let publication = viewGraph.runtimeRegistrationPublicationDeltaForCurrentFrame()
    committedFingerprint = publication?.current
    if !forceFullPublication,
      let delta = publication?.delta,
      !viewGraph.runtimeRegistrationDeltaRequiresFullPublication(delta)
    {
      if publicationDiagnosticsEnabled {
        restoredNodeCount = viewGraph.runtimeRegistrationSubtreeNodeCount(
          rootedAt: delta.restorationRoots
        )
      }
      if !delta.isEmpty {
        liveRegistrations.removeSubtrees(rootedAt: delta.removalRoots)
        viewGraph.restoreRuntimeRegistrationSubtrees(
          rootedAt: delta.restorationRoots,
          into: liveRegistrations
        )
        liveRegistrations.normalizeScopedRestoreOrder()
        usedScopedRestore = true
      }
      viewGraph.republishAllEffectRegistrations(into: liveRegistrations)
    } else {
      if publicationDiagnosticsEnabled {
        restoredNodeCount = viewGraph.runtimeRegistrationVisitedNodeCount
      }
      liveRegistrations.resetAll()
      viewGraph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)
    }
  }

  private func recordSubtreePublication(rootedAt roots: [Identity]) {
    guard !roots.isEmpty else {
      return
    }
    switch runtimeRegistrationPublication {
    case .unchanged:
      runtimeRegistrationPublication = .subtrees(roots)
    case .subtrees(let existing):
      runtimeRegistrationPublication = .subtrees(existing + roots)
    case .all:
      break
    }
  }

  private func graphCheckpointDirtySubtreeCandidateNodeCount(
    in viewGraph: ViewGraph
  ) -> Int? {
    switch runtimeRegistrationPublication {
    case .unchanged:
      return 0
    case .subtrees:
      guard let dirtyEvaluationPlan else {
        return nil
      }
      return viewGraph.runtimeRegistrationSubtreeNodeCount(
        rootedAt: dirtyEvaluationPlan.frontierIdentities
      )
    case .all:
      return nil
    }
  }

  private func recordDirtyPlanDiagnostics(
    _ dirtyPlanDiagnostics: DirtyEvaluationPlanDiagnostics?
  ) {
    guard let dirtyPlanDiagnostics else {
      return
    }
    publicationDiagnostics.dirtyPlanResult = dirtyPlanDiagnostics.result
    publicationDiagnostics.invalidatedIdentityCount =
      dirtyPlanDiagnostics.invalidatedIdentityCount
    publicationDiagnostics.unmappedInvalidatedIdentityCount =
      dirtyPlanDiagnostics.unmappedInvalidatedIdentityCount
    publicationDiagnostics.unmappedInvalidatedIdentitySample =
      dirtyPlanDiagnostics.unmappedInvalidatedIdentitySample
    publicationDiagnostics.remappedInvalidatedIdentityCount =
      dirtyPlanDiagnostics.remappedInvalidatedIdentityCount
    publicationDiagnostics.droppedInvalidatedIdentityCount =
      dirtyPlanDiagnostics.droppedInvalidatedIdentityCount
    publicationDiagnostics.reconciledInvalidatedNodeCount =
      dirtyPlanDiagnostics.reconciledInvalidatedNodeCount
    publicationDiagnostics.selectiveEvaluationDisabledReasons =
      dirtyPlanDiagnostics.selectiveEvaluationDisabledReasons
  }

  private func restoreGraphState(
    targetCheckpoint: ViewGraph.Checkpoint,
    in viewGraph: ViewGraph,
    preservingCurrentStateMutations: Bool,
    reapplying heldStateMutations: ViewGraph.StateMutationOverlay? = nil
  ) {
    let stateMutations =
      preservingCurrentStateMutations
      ? viewGraph.stateMutationOverlay(restorableInto: targetCheckpoint) : nil
    // The restore is generation-gated inside ViewGraph (only nodes whose live
    // generation differs from the image are rewritten) and carries its own
    // gated-vs-ungated soundness oracle — no plan/fallback machinery here.
    let restoredNodeCount = viewGraph.restoreCheckpoint(targetCheckpoint)
    recordRestoreResult(restoredNodeCount: restoredNodeCount)
    // Held writes are older than the current ones; apply them first so a
    // newer write to the same slot wins.
    if let heldStateMutations {
      viewGraph.applyStateMutationOverlay(heldStateMutations)
    }
    if let stateMutations, !stateMutations.isEmpty {
      viewGraph.applyStateMutationOverlay(stateMutations)
    }
  }

  private func recordRestoreResult(restoredNodeCount: Int) {
    debugLastRestoreRestoredNodeCount = restoredNodeCount
    graphCheckpointRestoreCount += 1

    guard publicationDiagnosticsEnabled else {
      return
    }
    publicationDiagnostics.graphCheckpointRestoreStrategy = "gen_gated"
    publicationDiagnostics.graphCheckpointRestoreFallbackReason = nil
    publicationDiagnostics.graphDeltaCheckpointNodeCount = restoredNodeCount
    publicationDiagnostics.graphCheckpointDeltaRestoreCount = graphCheckpointRestoreCount
    publicationDiagnostics.graphCheckpointFallbackRestoreCount = 0
  }

  private var publicationModeName: String {
    switch runtimeRegistrationPublication {
    case .unchanged:
      "unchanged"
    case .all:
      "all"
    case .subtrees:
      "subtrees"
    }
  }

  private var publicationSubtreeRootCount: Int {
    switch runtimeRegistrationPublication {
    case .unchanged, .all:
      0
    case .subtrees(let roots):
      roots.count
    }
  }

  /// The oracle-fingerprint keys the live registries may legitimately hold
  /// beyond a node-record rebuild: entries keyed by a currently-ACTIVE
  /// recognizer's identity, exactly the families the publication teardowns
  /// spare through `preservedGestureIdentities` (the recognizer itself, its
  /// paired pointer/hover/wheel routes, and its gesture-state bindings). Built
  /// from the LIVE registries so only keys that actually survived a spare
  /// can be excused — and only in the live-extra direction (the caller
  /// additionally requires the rebuilt side to lack the key entirely).
  private func excusableActiveInteractionKeys() -> Set<RegistrationFingerprintKey> {
    guard let gestureRegistry = liveRegistrations.gestureRegistry else {
      return []
    }
    let activeIdentities = Set(
      gestureRegistry.snapshot().compactMap { identity, recognizer in
        recognizer.isActive ? identity : nil
      }
    )
    guard !activeIdentities.isEmpty else {
      return []
    }
    var keys: Set<RegistrationFingerprintKey> = []
    for identity in activeIdentities {
      keys.insert(.init(family: .gesture, subject: .identity(identity)))
      keys.insert(.init(family: .gestureState, subject: .identity(identity)))
    }
    if let pointerRegistry = liveRegistrations.pointerHandlerRegistry {
      for routeID in pointerRegistry.snapshot().keys
      where activeIdentities.contains(routeID.identity) {
        keys.insert(.init(family: .pointer, subject: .route(routeID.pairingKey)))
      }
      for routeID in pointerRegistry.snapshotHover().keys
      where activeIdentities.contains(routeID.identity) {
        keys.insert(.init(family: .hover, subject: .route(routeID.pairingKey)))
      }
      for routeID in pointerRegistry.snapshotWheel().keys
      where activeIdentities.contains(routeID.identity) {
        keys.insert(.init(family: .wheel, subject: .route(routeID.pairingKey)))
      }
    }
    return keys
  }

}
