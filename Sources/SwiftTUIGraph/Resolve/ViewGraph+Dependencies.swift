// The dependency index: the edges from a state slot, an environment key or an
// observable object to the nodes that read it.

extension ViewGraph {
  package func environmentDependentIdentities(
    for changedKeys: Set<ObjectIdentifier>
  ) -> Set<Identity> {
    changedKeys.reduce(into: Set<Identity>()) { partial, key in
      partial.formUnion(identities(for: environmentDependents[key] ?? []))
    }
  }

  package func dependencies(
    for identity: Identity
  ) -> DependencySet? {
    nodeIfExists(for: identity)?.dependencies
  }

  package func stateDependentIdentities(
    for key: GraphStateSlotKey
  ) -> Set<Identity> {
    Set(
      (stateSlotDependents[key] ?? []).compactMap { viewNodeID in
        guard let node = nodesByNodeID[viewNodeID] else {
          return nil
        }
        return stateReaderIdentity(of: node)
      }
    )
  }

  /// The identity a state write names for `node` as a reader: the identity
  /// the node is indexed at, which a flattening commit re-keys to the node's
  /// output (a body-root conditional's branch).
  package func stateReaderIdentity(of node: ViewNode) -> Identity {
    (identityByNodeID[node.viewNodeID] ?? node.resolvedIdentity).rawValue
  }

  package func environmentDependentIdentities(
    for key: ObjectIdentifier
  ) -> Set<Identity> {
    identities(for: environmentDependents[key] ?? [])
  }

  package func observableDependentIdentities(
    for key: ObjectIdentifier
  ) -> Set<Identity> {
    identities(for: observableDependents[key] ?? [])
  }

  func reindexDependencies(
    for node: ViewNode,
    previous: DependencySet
  ) {
    ViewGraphDependencyIndex.reindex(
      viewNodeID: node.viewNodeID,
      previous: previous,
      current: node.dependencies,
      index: &dependencyIndex
    )
  }

  func removeDependencyEdges(
    for node: ViewNode
  ) {
    ViewGraphDependencyIndex.remove(
      viewNodeID: node.viewNodeID,
      dependencies: node.dependencies,
      index: &dependencyIndex
    )
  }
}
