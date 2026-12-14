// Reuse: whether a node serves its committed snapshot or its memoized value, and
// the commit of a reused subtree.

extension ViewGraph {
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
        if let pendingNode = nodesByNodeID[owner],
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
    let registrations = node.beginReuse(
      frameID: currentFrameID,
      invalidator: invalidator
    )
    // Reuse keeps every body edge. Index just the registrations supplied by
    // this update, including any projected slot first read in this frame.
    // Membership is a set, so a repeated registration is harmless.
    if !registrations.stateSlotReads.isEmpty || !registrations.environmentReads.isEmpty
      || !registrations.observableReads.isEmpty || !registrations.environmentWrites.isEmpty
    {
      ViewGraphDependencyIndex.reindex(
        viewNodeID: node.viewNodeID, previous: .init(), current: registrations,
        index: &dependencyIndex)
    }
    let previousResolvedIdentity = node.resolvedIdentity
    if retained {
      // Retained subtree: this root passed reusableSnapshot's full disjointness
      // check (no identity or structural intersection with the frame's
      // invalidation), so every descendant is unchanged. Its committed snapshot
      // carries the whole subtree by value, and each descendant keeps its place
      // in the graph and its presence (`hasCommittedPresence`) across
      // `beginFrame` — so we skip the O(subtree) descendant recursion and
      // refresh only this root. The snapshot already carries the unchanged
      // descendants' runtime node IDs. Commit it directly so runtime-ID stamping
      // stays O(1) at the retained root instead of walking the whole subtree
      // again.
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
  /// is preserved. Gated by the capture of the view value: the resolve work
  /// stores a value only when its type has a ``MemoComparisonPlan``, so a node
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
            .input(ObjectIdentifier(type(of: viewValue))), owner: node.viewNodeID)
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
}
