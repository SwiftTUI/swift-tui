// Lookup: the node of an identity, an entity, a resolved value or a node ID, and
// the resolved tree of the graph.

extension ViewGraph {
  func nodeIfExists(
    for identity: Identity
  ) -> ViewNode? {
    GraphNodeIndexQuery.node(for: identity, in: index)
  }

  func nodeIfExists(
    for viewNodeID: ViewNodeID
  ) -> ViewNode? {
    GraphNodeIndexQuery.node(for: viewNodeID, in: index)
  }

  func nodeForResolvedNode(
    _ resolved: ResolvedNode
  ) -> ViewNode {
    if let viewNodeID = resolved.viewNodeID,
      let node = nodeIfExists(for: viewNodeID)
    {
      return node
    }
    return findOrCreateNode(for: resolved.identity)
  }

  func nodeIDsForResolvedNode(
    _ resolved: ResolvedNode
  ) -> Set<ViewNodeID> {
    GraphNodeIndexQuery.nodeIDs(forResolvedNode: resolved, in: index)
  }

  func viewNodeID(
    for identity: Identity
  ) -> ViewNodeID? {
    GraphNodeIndexQuery.viewNodeID(for: identity, in: index)
  }

  func identities(
    for viewNodeIDs: Set<ViewNodeID>
  ) -> Set<Identity> {
    GraphNodeIndexQuery.identities(for: viewNodeIDs, in: index)
  }

  /// Returns the graph node for the given identity, if any. This is a lookup:
  /// it never creates a node. `findOrCreateNode(for:entityIdentity:)` creates.
  ///
  /// Used by view modifiers such as ``ValueAnimationModifier`` that need
  /// to reach into per-node state slot storage without triggering
  /// invalidation.
  package func node(at identity: Identity) -> ViewNode? {
    nodeIfExists(for: identity)
  }

  /// The live node with this ID. A checkpoint restore swaps the node index
  /// with the rest of the graph state, so a node that only an inactive
  /// checkpoint holds is not found here.
  package func nodeForViewNodeID(_ viewNodeID: ViewNodeID) -> ViewNode? {
    nodeIfExists(for: viewNodeID)
  }

  package func nodeForEntityIdentity(_ entityIdentity: EntityIdentity) -> ViewNode? {
    guard let viewNodeID = entityRoutingTable.route(entityIdentity) else {
      return nil
    }
    return nodeIfExists(for: viewNodeID)
  }

  /// The action registration recorded on the exact node that produced a hit
  /// region. Duplicate explicit IDs collapse to a single `Identity` in the
  /// last-write-wins action registry, but every occurrence keeps its own
  /// node record — dispatching through the hit region's owner node runs the
  /// clicked occurrence's closure instead of the last-registered duplicate's.
  package func occurrenceActionRegistration(
    ownerNodeID: ViewNodeID,
    identity: Identity
  ) -> ActionRegistry.Registration? {
    nodeIfExists(for: ownerNodeID)?.registeredHandlers.action.registrations[identity]
  }

  /// Identities along the hosting chain from `identity` outward,
  /// nearest-first. `parent` links stop at
  /// island seams (`.id`-rerooted subtrees, capture-hosted content), so the
  /// walk bridges them with `evaluationHost`, mirroring the upward
  /// invalidation walks. Handlers registered above such a seam are
  /// otherwise unreachable from the focused identity: a rerooted focus
  /// identity is never a path-descendant of the handler's structural
  /// identity, so no identity-string walk can connect them.
  /// Synthetic targets start at their producing node. An explicit owner that
  /// has retired must not fall back to a different occurrence of the identity.
  package func keyEventHostingPath(
    from identity: Identity,
    ownerNodeID: ViewNodeID? = nil,
    ownerIdentity: Identity? = nil,
    stoppingAt boundaryIdentity: Identity? = nil,
    limit: Int = 64
  ) -> [Identity] {
    var path = [identity]
    var visited: Set<Identity> = [identity]
    var visitedNodes: Set<ViewNodeID> = []
    var node: ViewNode? =
      if let ownerNodeID { nodeIfExists(for: ownerNodeID) } else { nodeIfExists(for: identity) }
    if ownerNodeID != nil, node == nil { return [] }
    if let ownerIdentity, visited.insert(ownerIdentity).inserted {
      path.append(ownerIdentity)
    }
    while let current = node, path.count < limit,
      visitedNodes.insert(current.viewNodeID).inserted
    {
      if visited.insert(current.resolvedIdentity.rawValue).inserted {
        path.append(current.resolvedIdentity.rawValue)
      }
      if visited.insert(current.identity).inserted {
        path.append(current.identity)
      }
      if let boundaryIdentity,
        current.identity == boundaryIdentity
          || current.resolvedIdentity.rawValue == boundaryIdentity
          || current.committed.semanticMetadata.focusScopeIdentity == boundaryIdentity
      {
        break
      }
      node = current.parent ?? current.evaluationHost
    }
    return path
  }

  package func containsNode(
    for identity: Identity
  ) -> Bool {
    nodeIfExists(for: identity) != nil
  }

  /// Whether the live node at `identity` is a childless leaf of `kind`.
  /// Used by the run loop's focus-sync rerender to recognize re-carried
  /// invalidation identities whose re-resolve cannot host relocated content
  /// (the zero-size presentation trigger leaf) — see
  /// `RunLoop.rerenderScheduledFrame(from:convergence:)`. A missing node
  /// returns `false` so departed identities keep their re-carry semantics.
  package func isChildlessLeaf(
    _ identity: Identity,
    kind: NodeKind
  ) -> Bool {
    guard let node = nodeIfExists(for: identity) else {
      return false
    }
    return node.liveChildren.isEmpty && node.committed.kind == kind
  }

  /// The resolved tree of the root: the tree that the render engine consumes.
  /// A fresh committed subtree is served as it is, and a stale ancestor is
  /// rebuilt from its children.
  package func resolvedTree() -> ResolvedNode {
    guard let root else {
      fatalError("View graph has no root snapshot.")
    }
    return root.snapshot()
  }

  /// The root's committed value as-is (no rebuild), for read-only oracles
  /// that must observe exactly what the frame committed. `nil` before the
  /// first frame resolves a root.
  package func committedRootSnapshotIfAvailable() -> ResolvedNode? {
    root?.committed
  }

  /// Makes the node at `rootIdentity` the root, then returns its resolved tree.
  package func resolvedTree(
    rootIdentity: Identity
  ) -> ResolvedNode {
    guard let root = nodeIfExists(for: rootIdentity) else {
      fatalError("View graph has no node for root identity \(rootIdentity).")
    }
    self.root = root
    return root.snapshot()
  }

  package func visitedIdentitySnapshot() -> Set<Identity> {
    identities(for: visitedNodeIDs)
  }

  package func visitedNodeIDSnapshot() -> Set<ViewNodeID> {
    visitedNodeIDs
  }
}
