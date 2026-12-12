// The committed snapshot: its rebuild from the child nodes, and the walk that
// marks the snapshots of the ancestors stale.

extension ViewNode {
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

  package func markDirty() {
    let wasDirty = isDirty
    isDirty = true
    if !wasDirty {
      invalidateCachedSnapshotUpward()
    }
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

  func invalidateAncestorCachedSnapshots() {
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
}
