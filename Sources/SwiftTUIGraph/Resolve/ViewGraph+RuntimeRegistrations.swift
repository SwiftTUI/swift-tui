// Runtime registrations: their restore into the registries, the publication
// delta of a frame, and the fingerprint of the committed set.

extension ViewGraph {
  package func refreshActionRegistration(
    identity: Identity,
    handler: @escaping ActionRegistry.Handler,
    followUpInvalidationIdentity: Identity?,
    in actionRegistry: ActionRegistry?
  ) {
    let registration = ActionRegistry.Registration(
      handler: handler,
      followUpInvalidationIdentity: followUpInvalidationIdentity
    )
    guard let node = nodeIfExists(for: identity) else {
      actionRegistry?.restore([identity: registration])
      return
    }
    let owner = RuntimeRegistrationOwnerKey(
      viewNodeID: node.viewNodeID,
      identity: identity
    )
    actionRegistry?.restore(
      [identity: registration],
      ownersByIdentity: [identity: owner]
    )
    node.recordActionRegistration(
      identity: identity,
      handler: handler,
      followUpInvalidationIdentity: followUpInvalidationIdentity,
      owner: owner
    )
    // The registry restored above is frame-scoped (resolve-context) state, not
    // the persistent live registry — the refreshed handler reaches the live
    // registry only through the node record via the commit publication. Queue
    // the identity as a publication root so the committing draft escalates an
    // `.unchanged` publication to cover it: without this, a frame that formed
    // no dirty plan commits `.unchanged` while this node's registration
    // mutated — the stale live handler survives and the F63 `.unchanged`
    // fingerprint oracle traps (the gallery todo-delete crash).
    pendingRuntimeRegistrationRefreshRoots.insert(identity)
  }

  /// Drains the identities whose registrations were refreshed in place since
  /// the last commit (`refreshActionRegistration`,
  /// `installLayoutRealizedChildren`). The committing frame draft merges
  /// these into its publication so the refreshed records reach the live
  /// registry even on frames that formed no dirty plan.
  package func takePendingRuntimeRegistrationRefreshRoots() -> [Identity] {
    guard !pendingRuntimeRegistrationRefreshRoots.isEmpty else {
      return []
    }
    let roots = pendingRuntimeRegistrationRefreshRoots.sorted()
    pendingRuntimeRegistrationRefreshRoots.removeAll()
    return roots
  }

  package func restoreRuntimeRegistrations(
    for resolved: ResolvedNode,
    into registrations: RuntimeRegistrationSet
  ) {
    ViewGraphRuntimeRegistrationRestorer.restoreResolvedSubtree(
      resolved,
      into: registrations,
      nodesByNodeID: nodesByNodeID,
      nodeIDsByStructuralPath: nodeIDsByStructuralPath
    )
  }

  /// See ``ViewGraphRuntimeRegistrationRestorer/actionRegistrationIdentities(in:nodesByNodeID:nodeIDsByStructuralPath:)``.
  package func actionRegistrationIdentities(
    inReusedSubtree resolved: ResolvedNode
  ) -> [Identity] {
    ViewGraphRuntimeRegistrationRestorer.actionRegistrationIdentities(
      in: resolved,
      nodesByNodeID: nodesByNodeID,
      nodeIDsByStructuralPath: nodeIDsByStructuralPath
    )
  }

  /// Runs the publication path's node-axis teardown against this graph's
  /// records — see
  /// ``RuntimeRegistrationSet/removeUnjustifiedRegistrations(_:)``. A node
  /// that has left the graph resolves to nil, which withdraws everything it
  /// owned.
  package func removeUnjustifiedRuntimeRegistrations(
    from registrations: RuntimeRegistrationSet
  ) {
    registrations.removeUnjustifiedRegistrations { viewNodeID in
      guard visitedNodeIDs.contains(viewNodeID) else {
        return nil
      }
      return nodesByNodeID[viewNodeID]?.registeredHandlers
    }
  }

  package func restoreCurrentFrameRuntimeRegistrations(
    into registrations: RuntimeRegistrationSet
  ) {
    ViewGraphRuntimeRegistrationRestorer.restoreLiveIdentities(
      visitedNodeIDs,
      into: registrations,
      nodesByNodeID: nodesByNodeID
    )
  }

  package var runtimeRegistrationVisitedNodeCount: Int {
    visitedNodeIDs.count
  }

  package func runtimeRegistrationPublicationDeltaForCurrentFrame()
    -> (delta: RuntimeRegistrationPublicationDelta, current: RuntimeRegistrationGraphFingerprint)?
  {
    let current = currentRuntimeRegistrationFingerprint()
    guard let committedRuntimeRegistrationFingerprint else {
      return nil
    }
    return (committedRuntimeRegistrationFingerprint.publicationDelta(to: current), current)
  }

  package func runtimeRegistrationTargetMatches(
    _ targetIdentity: RuntimeRegistrationTargetIdentity
  ) -> Bool {
    committedRuntimeRegistrationTargetIdentity == targetIdentity
  }

  package func recordCommittedRuntimeRegistrationTarget(
    _ targetIdentity: RuntimeRegistrationTargetIdentity
  ) {
    committedRuntimeRegistrationTargetIdentity = targetIdentity
  }

  /// Records the committed fingerprint. The `.all` commit branch already builds
  /// the current fingerprint to compute its publication delta; pass it back here
  /// to avoid rebuilding the full O(visitedNodeIDs) fingerprint a second time on the
  /// same frame. The `.all` ops between delta and record mutate only the live
  /// registration set, never the fingerprint's node sources, so the precomputed
  /// value is byte-identical to a rebuild. Other branches pass `nil` and rebuild.
  package func recordCommittedRuntimeRegistrationFingerprint(
    _ precomputed: RuntimeRegistrationGraphFingerprint? = nil
  ) {
    committedRuntimeRegistrationFingerprint = precomputed ?? currentRuntimeRegistrationFingerprint()
  }

  /// The `.unchanged`-publication commit record: nothing was re-evaluated
  /// this frame, so no node's registrations mutated and no node entered or
  /// left the live set — the previously committed fingerprint is still
  /// byte-accurate. Keeping it skips the full O(visitedNodeIDs) rebuild that
  /// `.unchanged` commits used to pay every frame (F63). The DEBUG recompute
  /// pins that premise; the first frame (no committed fingerprint yet) still
  /// rebuilds.
  package func recordCommittedRuntimeRegistrationFingerprintForUnchangedFrame() {
    guard committedRuntimeRegistrationFingerprint != nil else {
      recordCommittedRuntimeRegistrationFingerprint()
      return
    }
    #if DEBUG
      assert(
        committedRuntimeRegistrationFingerprint == currentRuntimeRegistrationFingerprint(),
        """
        an .unchanged-publication frame changed the runtime-registration \
        fingerprint — a registration mutated or a node entered/left the live \
        set without recording a publication
        """
      )
    #endif
  }

  package func runtimeRegistrationDeltaRequiresFullPublication(
    _ delta: RuntimeRegistrationPublicationDelta
  ) -> Bool {
    runtimeRegistrationRootsRequireFullPublication(delta.removalRoots)
  }

  /// A publication rooted at the graph root (the portal host — an
  /// invalidation frame whose frontier collapses to the root publishes
  /// `.subtrees([portalRoot])`) covers every live node STRUCTURALLY, but the
  /// scoped reset/restore machinery matches IDENTITY prefixes — and
  /// capture-hosted island identities (a lazy tab payload's interiors) live
  /// in the authored identity space, which does not descend from the
  /// portal-host identity. A root-rooted scoped publication therefore both
  /// dropped island registrations an earlier narrow frame's reset had removed
  /// (dead controls: live=0/rebuilt=1) and failed to clear stale
  /// identity-space entries (live=1/rebuilt=0). Such roots must not take the
  /// identity-prefix scoped restore: `.subtrees` commits route them onto the
  /// fingerprint-delta body (whose roots are per-entry identities and thus
  /// island-safe), and a *delta* containing such roots takes the full
  /// reset-and-rebuild publication.
  package func runtimeRegistrationRootsRequireFullPublication(
    _ roots: [Identity]
  ) -> Bool {
    guard let root else {
      return true
    }
    return roots.contains { changedRoot in
      changedRoot == root.identity || changedRoot == root.resolvedIdentity.rawValue
    }
  }

  private func currentRuntimeRegistrationFingerprint()
    -> RuntimeRegistrationGraphFingerprint
  {
    RuntimeRegistrationGraphFingerprint(
      entriesByNodeID: Dictionary(
        uniqueKeysWithValues: visitedNodeIDs.compactMap { viewNodeID in
          guard
            let entry = nodesByNodeID[viewNodeID]?
              .runtimeRegistrationFingerprintEntry()
          else {
            return nil
          }
          return (viewNodeID, entry)
        }
      )
    )
  }

  /// Scoped counterpart to ``restoreCurrentFrameRuntimeRegistrations``: restores
  /// runtime registrations for ONLY the live subtrees rooted at `roots`. Used on
  /// `.subtrees` (and scoped `.all`) publication frames, where the preceding
  /// `removeSubtrees(rootedAt:)` cleared exactly these subtrees and untouched
  /// subtrees' registrations remain valid in place — so re-publishing the whole
  /// tree (the former behavior) is redundant O(tree) work.
  ///
  /// The restore is a **union** of three coverages:
  ///
  /// 1. Each root's live ViewNode subtree (the original behavior). This reaches
  ///    nodes through the live tree — including registrations whose effective
  ///    scope identity was re-rooted away from `roots` (e.g. `.keyCommand`
  ///    scopes) — and keeps the scoped restore byte-identical to a full rebuild
  ///    when no seam is present.
  /// 2. Plus live nodes selected by **identity prefix** that the ViewNode walk
  ///    cannot reach across capture-host island seams (lazy tab bodies,
  ///    presentation-portal attachments, `.id`-re-rooted subtrees, lazy viewport
  ///    entries). `removeSubtrees(rootedAt:)` clears those by identity prefix,
  ///    so without this a seam-hosted node's registrations — e.g. a lazy tab's
  ///    button action handler — were removed but never restored, leaving the
  ///    control dead until the next full publication.
  /// 3. Plus the recording owners of pointer/hover routes selected by those
  ///    prefixes. A style wrapper's synthetic resolved identity can select a
  ///    route recorded by an ancestor outside the wrapper's subtree.
  package func restoreRuntimeRegistrationSubtrees(
    rootedAt roots: [Identity],
    into registrations: RuntimeRegistrationSet
  ) {
    guard !roots.isEmpty else {
      return
    }
    ViewGraphRuntimeRegistrationRestorer.restoreLiveIdentities(
      runtimeRegistrationSubtreeNodeIDs(rootedAt: RuntimeRegistrationSubtreeRoots(roots)),
      into: registrations,
      nodesByNodeID: nodesByNodeID
    )
  }

  /// The live nodes a scoped publication covers for `roots`: each root's
  /// ViewNode subtree, plus every live node selected by identity or pointer
  /// owner prefix that the walk cannot reach. Shared by reset-root computation
  /// and restoration so both select the same node set by construction.
  private func runtimeRegistrationSubtreeNodeIDs(
    rootedAt roots: RuntimeRegistrationSubtreeRoots
  ) -> Set<ViewNodeID> {
    var nodeIDs: Set<ViewNodeID> = []
    for root in roots.identities {
      guard let node = nodeIfExists(for: root) else {
        continue
      }
      collectRuntimeRegistrationSubtreeNodeIDs(node, into: &nodeIDs)
    }
    for nodeID in visitedNodeIDs where !nodeIDs.contains(nodeID) {
      guard let node = nodesByNodeID[nodeID] else {
        continue
      }
      // Match the node's resolved identity as well as its structural identity:
      // stacked modifier levels at one `.id`-replaced identity keep their
      // registrations on sibling evaluation nodes whose STRUCTURAL identities
      // sit outside the frontier root even when the root covers the resolved
      // identity they registered under. The scoped reset removed those
      // registrations by identity prefix, so missing such a sibling here would
      // drop its stacked handler until the next full publication.
      let identity = node.identity
      let resolvedIdentity = node.resolvedIdentity.rawValue
      if roots.covers(identity)
        || (resolvedIdentity != identity && roots.covers(resolvedIdentity))
        || node.hasPointerRegistrationOwner(matchingAnySubtreeRoot: roots)
      {
        // A style route wrapper resolves to a synthetic pointer identity
        // whose handlers belong to an ancestor control. Reset-root expansion
        // includes that route, so restoration must include its recording
        // owner too. The fixed-point reset then covers the owner's other
        // registrations before they are restored together.
        nodeIDs.insert(nodeID)
      }
    }
    return nodeIDs
  }

  /// The reset and restore have the same cover. Keep the node IDs found
  /// while expanding the reset roots, so the restore needs no second walk.
  package func replaceRuntimeRegistrationSubtrees(
    rootedAt roots: [Identity],
    into registrations: RuntimeRegistrationSet
  ) {
    guard !roots.isEmpty else { return }
    let cover = runtimeRegistrationSubtreeCover(for: roots)
    registrations.removeSubtrees(rootedAt: cover.roots)
    ViewGraphRuntimeRegistrationRestorer.restoreLiveIdentities(
      cover.nodeIDs, into: registrations, nodesByNodeID: nodesByNodeID)
  }

  package func runtimeRegistrationResetRoots(
    for roots: [Identity]
  ) -> [Identity] {
    runtimeRegistrationSubtreeCover(for: roots).roots
  }

  /// The identity prefixes a scoped `.subtrees` reset must clear so that it
  /// covers exactly the nodes the paired restore
  /// (`restoreRuntimeRegistrationSubtrees`) republishes.
  ///
  /// The restore walks each root's ViewNode subtree, but the reset selects
  /// registration KEYS by identity prefix — and beneath an exact-`.id` host
  /// the two identity spaces part ways: the host's structural identity is the
  /// frontier root while its descendants extend its RESOLVED identity (the
  /// `.id` value), which is the prefix every registration they record is
  /// keyed under. A reset by the structural prefix alone cleared nothing
  /// there, so the restore republished the surviving entries on top of
  /// themselves: a `prefersDefaultFocus` candidate under a replaced `.id`
  /// owner was published twice on every selective frame rooted at the owner
  /// (org task T173). Collect every re-root boundary in the cover so the reset
  /// and the restore agree on the same node set.
  ///
  /// The cover is the restore's own selection
  /// (`runtimeRegistrationSubtreeNodeIDs`): the ViewNode walk PLUS the live
  /// nodes selected by identity prefix, which the walk cannot reach across a
  /// capture-host seam. A cover taken from the walk alone missed exactly those
  /// nodes — an `AnyView` payload's exact-`.id` control is hosted out-of-band,
  /// so its re-rooted identity never joined the reset roots while the restore
  /// still selected it by structural prefix, and every key beneath the control
  /// (its own pointer handler, a `Stepper`'s buttons, a `Slider`'s track, a
  /// `Picker`'s options) survived the reset to be published a second time on
  /// every selective key-press frame (org task T173). Each re-root boundary
  /// added can select further nodes by prefix, so iterate to the fixed point.
  private func runtimeRegistrationSubtreeCover(
    for roots: [Identity]
  ) -> (roots: [Identity], nodeIDs: Set<ViewNodeID>) {
    var resetRoots = RuntimeRegistrationSubtreeRoots(roots)
    var coveredNodeIDs: Set<ViewNodeID> = []
    while true {
      let previousCount = resetRoots.identities.count
      let nodeIDs = runtimeRegistrationSubtreeNodeIDs(rootedAt: resetRoots)
      for nodeID in nodeIDs.subtracting(coveredNodeIDs).sorted() {
        guard let node = nodesByNodeID[nodeID] else { continue }
        if !resetRoots.covers(node.identity) {
          resetRoots.append(node.identity)
        }
        let resolved = node.resolvedIdentity.rawValue
        if resolved != node.identity, !resetRoots.covers(resolved) {
          resetRoots.append(resolved)
        }
      }
      if resetRoots.identities.count == previousCount {
        return (resetRoots.identities, nodeIDs)
      }
      coveredNodeIDs = nodeIDs
    }
  }

  private func collectRuntimeRegistrationSubtreeNodeIDs(
    _ node: ViewNode,
    into nodeIDs: inout Set<ViewNodeID>
  ) {
    guard nodeIDs.insert(node.viewNodeID).inserted else {
      return
    }
    for child in node.liveChildren {
      collectRuntimeRegistrationSubtreeNodeIDs(child, into: &nodeIDs)
    }
  }

  package func runtimeRegistrationSubtreeNodeCount(
    rootedAt roots: [Identity]
  ) -> Int {
    var traversedNodes: Set<ObjectIdentifier> = []
    var count = 0
    for root in roots {
      guard let node = nodeIfExists(for: root) else {
        continue
      }
      count += runtimeRegistrationSubtreeNodeCount(
        node,
        traversedNodes: &traversedNodes
      )
    }
    return count
  }

  /// Returns whether the ViewNode cover rooted at `roots` reaches at least
  /// `threshold` nodes. Stops walking as soon as the threshold is met, so a
  /// narrow cover costs O(cover) and a wide cover costs O(threshold).
  package func runtimeRegistrationSubtreeCoverReaches(
    _ threshold: Int,
    rootedAt roots: [Identity]
  ) -> Bool {
    guard threshold > 0 else {
      return true
    }
    var traversedNodes: Set<ObjectIdentifier> = []
    var remaining = threshold
    for root in roots {
      guard let node = nodeIfExists(for: root) else {
        continue
      }
      if runtimeRegistrationSubtreeCoverConsumes(
        node,
        remaining: &remaining,
        traversedNodes: &traversedNodes
      ) {
        return true
      }
    }
    return false
  }

  private func runtimeRegistrationSubtreeCoverConsumes(
    _ node: ViewNode,
    remaining: inout Int,
    traversedNodes: inout Set<ObjectIdentifier>
  ) -> Bool {
    guard traversedNodes.insert(ObjectIdentifier(node)).inserted else {
      return false
    }
    remaining -= 1
    if remaining <= 0 {
      return true
    }
    for child in node.liveChildren {
      if runtimeRegistrationSubtreeCoverConsumes(
        child,
        remaining: &remaining,
        traversedNodes: &traversedNodes
      ) {
        return true
      }
    }
    return false
  }

  /// Republishes low-volume effect registries from every live effect-owning
  /// node, regardless of the frame's runtime-registration publication scope.
  /// Scoped (`.subtrees`) publication restores registrations by walking each
  /// frontier root's ViewNode subtree, which cannot cross capture-host island
  /// seams (scoped content payloads, presentation-portal attachments,
  /// `.id`-re-rooted subtrees, lazy viewport entries) or intentionally reused
  /// stable subtrees. Lifecycle, task, and preference-observation effects for
  /// such nodes would otherwise reach the runtime without matching live
  /// registrations.
  ///
  /// The walk iterates `effectRegistrationOwnerNodeIDs` — a maintained
  /// superset of the nodes whose handlers hold an effect family — instead of
  /// every live node (F148): effect owners are a handful while live trees are
  /// hundreds of nodes. The live-set membership gate and the per-node
  /// `hasEffectRegistrations` guard inside `restoreOwnEffectRegistrations`
  /// keep the restored content identical to the historical every-live-node
  /// walk by construction (superset entries restore nothing).
  package func republishAllEffectRegistrations(
    into registrations: RuntimeRegistrationSet
  ) {
    registrations.lifecycleRegistry?.reset()
    registrations.taskRegistry?.reset()
    registrations.preferenceObservationRegistry?.reset()
    for nodeID in effectRegistrationOwnerNodeIDs where visitedNodeIDs.contains(nodeID) {
      nodesByNodeID[nodeID]?.restoreOwnEffectRegistrations(into: registrations)
    }
  }

  /// Records that `viewNodeID`'s node holds (or just adopted) an
  /// effect-family registration. Called from every `ViewNode` effect record
  /// path and from registration adoption; entries leave the set only when the
  /// node leaves `nodesByNodeID`, so the set stays a superset of the true
  /// effect owners across capture-session resets and checkpoint rollbacks.
  package func noteEffectRegistrationOwner(_ viewNodeID: ViewNodeID) {
    effectRegistrationOwnerNodeIDs.insert(viewNodeID)
  }

  private func runtimeRegistrationSubtreeNodeCount(
    _ node: ViewNode,
    traversedNodes: inout Set<ObjectIdentifier>
  ) -> Int {
    guard traversedNodes.insert(ObjectIdentifier(node)).inserted else {
      return 0
    }
    var count = 1
    for child in node.liveChildren {
      count += runtimeRegistrationSubtreeNodeCount(child, traversedNodes: &traversedNodes)
    }
    return count
  }
}
