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
