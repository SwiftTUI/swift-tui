// Shape-stable incremental patching for `RetainedFrameIndex`.
//
// `StructuralNodeKey`s are minted in deterministic per-frame walk order, so a
// frame whose resolved tree keeps the previous frame's shape — every identity,
// kind, structural path, and child count pairwise unchanged — rebuilds to an
// index whose structural tables are byte-identical to the previous frame's.
// That is the patch window: carry the structural frame, parent map, and both
// identity-keyed range tables forward untouched, pair the new trees against
// the previous ones positionally, prune shared child storage, and rewrite
// only the changed nodes' identity-keyed entries
// plus their flat placed-entry slots.
//
// Two table families deliberately do NOT patch surgically:
//
//  - The four `ViewNodeID`-keyed tables rebuild wholesale each patch, via
//    walks that mirror `init(frame:)`'s write orders exactly. A `ViewNodeID`
//    is not unique within a frame — transparent chain absorption stamps a
//    wrapper's absorbed levels with the absorber's id — and the full rebuild
//    collapses those collisions with two different winners (storage tables
//    write preorder, the placed range table writes postorder), so a surgical
//    rekey cannot reproduce the collapse from local information. The walks
//    are cheap relative to what patching skips: `UInt64` keys, no identity
//    hashing, and none of the structural index's per-node signature work.
//
//  - Pairing is positional, never through the identity-keyed tables: those
//    collapse duplicate runtime identities last-writer-wins, which is exactly
//    how the reverted paired-walk equivalence proof selected the wrong hosted
//    occurrence (proposal 2026-07-14-003 §Slice B). Frames whose previous
//    index contains any duplicate identity take the rebuild arm outright.
//
// Any pairing mismatch aborts to a full rebuild — a shape change renumbers
// the walk-order key space, so the rebuild *is* the patch for structural
// frames — and the `#if DEBUG` oracle in `init(patching:with:)` checks every
// patched frame byte-equivalent against a fresh rebuild.

extension RetainedFrameIndex {
  /// Attempts the shape-stable patch; returns `nil` when the frame must take
  /// the full-rebuild arm (structural change, duplicate identities, or a
  /// previous index this frame's roots cannot be paired against).
  init?(
    patchingShapeStable previous: RetainedFrameIndex,
    frame: FrameArtifacts
  ) {
    // Positional pairing is only sound when runtime identities are unique.
    // One node per identity makes the multimap count equal the node count.
    guard
      previous.structuralFrame.nodeByRuntimeIdentity.count
        == previous.structuralFrame.postorder.count
    else {
      return nil
    }

    guard
      let previousRootKey = previous.structuralFrame.root,
      let previousResolvedRootIdentity =
        previous.structuralFrame.runtimeIdentityByNode[previousRootKey],
      previousResolvedRootIdentity == frame.resolvedTree.identity,
      let previousResolvedRoot =
        previous.resolvedStructuralIndex[previousResolvedRootIdentity],
      let previousMeasuredRoot =
        previous.measuredStructuralIndex[frame.measuredTree.identity],
      // Indexed rows can appear only during layout. If two rows share
      // an identity, patching just the earlier one would change the winner.
      previous.measuredStructuralIndex.count == previousMeasuredRoot.subtreeNodeCount,
      previous.placedStructuralIndex.count == previous.placedFrameEntries.count,
      previous.placedRoot.identity == frame.placedTree.identity,
      previous.placedFrameEntries.count == frame.placedTree.subtreeNodeCount
    else {
      return nil
    }

    var resolvedStructuralIndex = previous.resolvedStructuralIndex
    guard
      Self.patchResolvedIdentityTable(
        new: frame.resolvedTree,
        previous: previousResolvedRoot,
        byIdentity: &resolvedStructuralIndex
      )
    else {
      return nil
    }

    var measuredStructuralIndex = previous.measuredStructuralIndex
    guard
      Self.patchMeasuredIdentityTable(
        new: frame.measuredTree,
        previous: previousMeasuredRoot,
        byIdentity: &measuredStructuralIndex
      )
    else {
      return nil
    }

    var placedStructuralIndex = previous.placedStructuralIndex
    var placedFrameEntries = previous.placedFrameEntries
    guard
      Self.patchPlacedIdentityTables(
        new: frame.placedTree,
        previous: previous.placedRoot,
        byIdentity: &placedStructuralIndex,
        entries: &placedFrameEntries
      )
    else {
      return nil
    }

    var resolvedByNodeID: [ViewNodeID: ResolvedNode] = [:]
    Self.index(frame.resolvedTree, into: &resolvedByNodeID)

    var measuredByNodeID: [ViewNodeID: MeasuredNode] = [:]
    Self.index(frame.measuredTree, into: &measuredByNodeID)

    var placedByNodeID: [ViewNodeID: PlacedNode] = [:]
    var placedRangesByNodeID: [ViewNodeID: Range<Int>] = [:]
    Self.index(
      frame.placedTree,
      into: &placedByNodeID,
      ranges: &placedRangesByNodeID
    )

    self.init(
      resolvedByNodeID: resolvedByNodeID,
      measuredByNodeID: measuredByNodeID,
      placedByNodeID: placedByNodeID,
      structuralFrame: previous.structuralFrame,
      resolvedStructuralIndex: resolvedStructuralIndex,
      measuredStructuralIndex: measuredStructuralIndex,
      placedStructuralIndex: placedStructuralIndex,
      placedRoot: frame.placedTree,
      placedParentByStructuralIdentity: previous.placedParentByStructuralIdentity,
      placedFrameEntries: placedFrameEntries,
      placedFrameEntryRangesByNodeID: placedRangesByNodeID,
      placedFrameEntryRangesByStructuralIdentity:
        previous.placedFrameEntryRangesByStructuralIdentity,
      derivedByPatching: true
    )
  }

  // Compare each pair once. Tree equality at every ancestor used to re-read
  // a changed leaf (and every long identity leading to it) once per level.
  // A retained entry owns its descendants, so a change also replaces all
  // enclosing entries. Delay those writes until the first difference, then
  // flush the path in preorder. An equal branch drops out at its end offset.
  // Each ancestor is added and removed at most once.
  private static func patch<Node>(
    _ root: Node,
    against previousRoot: Node,
    children: (Node) -> [Node],
    size: (Node) -> Int,
    sameShape: (Node, Node) -> Bool,
    sameFields: (Node, Node) -> Bool,
    replace: (Node, Int) -> Void
  ) -> Bool {
    var pending = [(root, previousRoot)]
    var ancestors: [(node: Node, start: Int, end: Int)] = []
    var offset = 0
    while let (new, previous) = pending.popLast() {
      let count = size(new)
      let current = children(new)
      let old = children(previous)
      guard count == size(previous), current.count == old.count,
        sameShape(new, previous)
      else { return false }

      while let last = ancestors.last, last.end <= offset {
        ancestors.removeLast()
      }
      // Identical child storage also proves that every descendant's node ID
      // is unchanged. Ordinary resolved and placed equality omits those IDs.
      let shared = current.isTriviallyIdentical(to: old)
      if !sameFields(new, previous) {
        for ancestor in ancestors { replace(ancestor.node, ancestor.start) }
        ancestors.removeAll(keepingCapacity: true)
        replace(new, offset)
      } else if !shared && !current.isEmpty {
        ancestors.append((new, offset, offset + count))
      }
      if shared {
        offset += count
      } else {
        offset += 1
        for index in current.indices.reversed() {
          pending.append((current[index], old[index]))
        }
      }
    }
    return true
  }

  private static func patchResolvedIdentityTable(
    new: ResolvedNode,
    previous: ResolvedNode,
    byIdentity: inout [Identity: ResolvedNode]
  ) -> Bool {
    patch(
      new, against: previous, children: { $0.children }, size: { $0.subtreeNodeCount },
      sameShape: {
        $0.identity == $1.identity && $0.kind == $1.kind
          && $0.structuralPath == $1.structuralPath
      },
      sameFields: { $0.viewNodeID == $1.viewNodeID && ResolvedNode.haveEqualNodeFields($0, $1) },
      replace: { node, _ in byIdentity[node.identity] = node }
    )
  }

  private static func patchMeasuredIdentityTable(
    new: MeasuredNode,
    previous: MeasuredNode,
    byIdentity: inout [Identity: MeasuredNode]
  ) -> Bool {
    patch(
      new, against: previous, children: { $0.childMeasurements }, size: { $0.subtreeNodeCount },
      sameShape: { $0.identity == $1.identity },
      sameFields: MeasuredNode.haveEqualNodeFields,
      replace: { node, _ in byIdentity[node.identity] = node }
    )
  }

  private static func patchPlacedIdentityTables(
    new: PlacedNode,
    previous: PlacedNode,
    byIdentity: inout [Identity: PlacedNode],
    entries: inout [PlacedFrameTableEntry]
  ) -> Bool {
    patch(
      new, against: previous, children: { $0.children }, size: { $0.subtreeNodeCount },
      sameShape: { $0.identity == $1.identity },
      sameFields: { $0.viewNodeID == $1.viewNodeID && PlacedNode.haveEqualNodeFields($0, $1) },
      replace: { node, offset in
        entries[offset] = PlacedFrameTableEntry(node)
        byIdentity[node.identity] = node
      }
    )
  }
}
