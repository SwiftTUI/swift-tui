/// The address of one state slot in the whole graph: the ID of the node that
/// owns the slot, and the slot's identifier within that node.
///
/// `StateSlotIdentifier` is the smaller key: it names a slot only within its
/// owning node. `StateOwnerHandle` names an owner and no slot.
package struct GraphStateSlotKey: Hashable, Sendable {
  /// The node that owns the slot. The graph never issues a node ID again, so a
  /// key that outlives its owner never addresses the slot of another node.
  package var owner: ViewNodeID
  package var slot: StateSlotIdentifier

  package init(owner: ViewNodeID, slot: StateSlotIdentifier) {
    self.owner = owner
    self.slot = slot
  }

  package init(owner: ViewNodeID, ordinal: Int) {
    self.init(owner: owner, slot: StateSlotIdentifier(ordinal: ordinal))
  }

  /// The slot's source-location ordinal. Diagnostics only — storage
  /// addressing must go through ``slot`` so path-qualified identities stay
  /// distinct.
  package var ordinal: Int {
    slot.ordinal
  }
}

package struct StateGraphScopeID: Hashable, Sendable {
  package let rawValue: UInt64

  @MainActor private static var nextRawValue: UInt64 = 0

  @MainActor
  package init(_ viewGraph: ViewGraph) {
    self = viewGraph.stateGraphScopeID
  }

  package init(rawValue: UInt64) {
    self.rawValue = rawValue
  }

  @MainActor
  package static func issue() -> Self {
    precondition(nextRawValue < .max, "StateGraphScopeID exhausted")
    nextRawValue += 1
    return Self(rawValue: nextRawValue)
  }
}

/// Sendable route from an authored callback to its exact graph-backed owner:
/// the graph, and the owner node's ID in that graph.
///
/// A callback can run long after the frame that created it. The route then
/// leads to the same node or to none, because a graph never issues a node ID
/// again (`ViewNodeID`).
package struct StateOwnerHandle: Hashable, Sendable {
  package let graphScope: StateGraphScopeID
  package let ownerNodeID: ViewNodeID

  package init(
    graphScope: StateGraphScopeID,
    ownerNodeID: ViewNodeID
  ) {
    self.graphScope = graphScope
    self.ownerNodeID = ownerNodeID
  }
}

package struct DependencySet: Equatable {
  package var stateSlotReads: Set<GraphStateSlotKey>
  package var stateReadCertificates: [GraphStateSlotKey: StateReadCertificate] = [:]
  package var observationCertificates: [MemoObservationCertificate] = []
  package var hasUncertifiedObservableReads = false
  package var environmentReads: Set<ObjectIdentifier>
  package var observableReads: Set<ObjectIdentifier>
  /// The exact identities a target-scoped runtime-focus side-field read
  /// compared against (all at or below the reader, per the framework read
  /// audit). Recorded alongside a target-scoped sentinel in
  /// `environmentReads`; the focus-move path predicate treats the reader as
  /// affected only when the moved identity is among these targets. Empty for
  /// broad-sentinel readers.
  package var focusComparisonTargets: Set<Identity>
  /// Reader-attributed-only environment keys this node WROTE during its last
  /// resolve (an authored `.environment`/`.transformEnvironment` below which
  /// the key's value is writer-controlled, not inherited). Consumed by the
  /// reader-scoped environment reuse toleration: a tolerated diff must deny
  /// when a changed key has a writer inside the candidate subtree — an
  /// interior write makes the subtree's stored values independent of the
  /// boundary's change, including the undetectable case where the written
  /// constant equals the boundary's prior value. Framework keys are never
  /// recorded (they never enter the toleration).
  package var environmentWrites: Set<ObjectIdentifier>

  package init(
    stateSlotReads: Set<GraphStateSlotKey> = [],
    environmentReads: Set<ObjectIdentifier> = [],
    observableReads: Set<ObjectIdentifier> = [],
    focusComparisonTargets: Set<Identity> = [],
    environmentWrites: Set<ObjectIdentifier> = []
  ) {
    self.stateSlotReads = stateSlotReads
    self.environmentReads = environmentReads
    self.observableReads = observableReads
    hasUncertifiedObservableReads = !observableReads.isEmpty
    self.focusComparisonTargets = focusComparisonTargets
    self.environmentWrites = environmentWrites
  }

  package mutating func formUnion(_ other: Self) {
    for key in other.stateSlotReads {
      mergeStateRead(key, certificate: other.stateReadCertificates[key] ?? .init(version: nil))
    }
    observationCertificates.append(contentsOf: other.observationCertificates)
    hasUncertifiedObservableReads =
      hasUncertifiedObservableReads || other.hasUncertifiedObservableReads
    stateSlotReads.formUnion(other.stateSlotReads)
    environmentReads.formUnion(other.environmentReads)
    observableReads.formUnion(other.observableReads)
    focusComparisonTargets.formUnion(other.focusComparisonTargets)
    environmentWrites.formUnion(other.environmentWrites)
  }

  package mutating func mergeStateRead(_ key: GraphStateSlotKey, certificate: StateReadCertificate)
  {
    if stateSlotReads.contains(key),
      stateReadCertificates[key] != certificate
    {
      stateReadCertificates[key] = .init(version: nil)
    } else {
      stateReadCertificates[key] = certificate
    }
    stateSlotReads.insert(key)
  }
}
