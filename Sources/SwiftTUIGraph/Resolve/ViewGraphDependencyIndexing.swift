@MainActor
package enum ViewGraphDependencyIndex {
  // The whole `DependencyIndex` group crosses as ONE `inout` value: the caller's
  // stored group property is a single class ivar, and passing its four fields as
  // four simultaneous `inout` projections is a dynamic exclusivity violation
  // once the field accessors are `_modify` coroutines (class-property access
  // enforcement is per stored property, not per sub-path).
  package static func reindex(
    viewNodeID: ViewNodeID,
    ownerLifetimeID: NodeOwnerLifetimeID,
    previous: DependencySet,
    current: DependencySet,
    index: inout ViewGraph.DependencyIndex
  ) {
    replaceMembership(
      of: ownerLifetimeID, from: previous.stateSlotReads, to: current.stateSlotReads,
      in: &index.stateSlotDependents
    )
    replaceMembership(
      of: viewNodeID, from: previous.environmentReads, to: current.environmentReads,
      in: &index.environmentDependents
    )
    replaceMembership(
      of: viewNodeID, from: previous.observableReads, to: current.observableReads,
      in: &index.observableDependents
    )
    replaceMembership(
      of: viewNodeID, from: previous.environmentWrites, to: current.environmentWrites,
      in: &index.environmentKeyWriters
    )
  }

  package static func remove(
    viewNodeID: ViewNodeID,
    ownerLifetimeID: NodeOwnerLifetimeID,
    dependencies: DependencySet,
    index: inout ViewGraph.DependencyIndex
  ) {
    reindex(
      viewNodeID: viewNodeID,
      ownerLifetimeID: ownerLifetimeID,
      previous: dependencies,
      current: .init(),
      index: &index
    )
  }

  package static func environmentDependents(
    within roots: Set<Identity>,
    changedKeys: Set<ObjectIdentifier>,
    environmentDependents: [ObjectIdentifier: Set<ViewNodeID>],
    identityByNodeID: [ViewNodeID: ResolvedIdentity]
  ) -> Set<ViewNodeID> {
    // Keep the precise reader `ViewNodeID`s end to end. `Identity` is needed only
    // to scope readers to the changed subtree(s), resolved here via the forward
    // O(1) `identityByNodeID` lookup. The previous implementation mapped each
    // reader to its `Identity` and then tried to recover a node with a
    // nondeterministic `identityByNodeID.first(where:)` reverse scan; under
    // identity aliasing (duplicate `.id`, unstable `ForEach` ids) that scan could
    // return an aliased sibling and silently drop the genuine `@Environment`
    // reader — leaving it on stale environment until a full re-resolve — and also
    // collapsed two aliased readers into one. Filtering the original IDs in place
    // is both O(1) per dependent and aliasing-correct (every genuine reader is
    // kept).
    changedKeys.reduce(into: Set<ViewNodeID>()) { partial, key in
      partial.formUnion(
        (environmentDependents[key] ?? []).filter { viewNodeID in
          isScoped(viewNodeID, within: roots, identityByNodeID: identityByNodeID)
        }
      )
    }
  }

  private static func isScoped(
    _ viewNodeID: ViewNodeID,
    within roots: Set<Identity>,
    identityByNodeID: [ViewNodeID: ResolvedIdentity]
  ) -> Bool {
    guard let identity = identityByNodeID[viewNodeID]?.rawValue else {
      return false
    }
    return roots.contains { root in
      identity == root || identity.isDescendant(of: root)
    }
  }

  private static func replaceMembership<Key: Hashable, Member: Hashable>(
    of member: Member, from previous: Set<Key>, to current: Set<Key>,
    in index: inout [Key: Set<Member>]
  ) {
    for key in previous {
      index[key]?.remove(member)
      if index[key]?.isEmpty == true {
        index.removeValue(forKey: key)
      }
    }
    for key in current {
      index[key, default: []].insert(member)
    }
  }
}
