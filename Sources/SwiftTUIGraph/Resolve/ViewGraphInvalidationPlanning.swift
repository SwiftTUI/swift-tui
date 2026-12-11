@MainActor
enum ViewGraphInvalidationPlanner {
  static func stateChangeDirtyOwnerLifetimeIDs(
    for key: GraphStateSlotKey,
    stateSlotDependents: [GraphStateSlotKey: Set<NodeOwnerLifetimeID>]
  ) -> Set<NodeOwnerLifetimeID> {
    // Reader-attributed: dirty only the genuine readers — a projection-only owner
    // is recorded as no reader and is therefore spared, which is what takes
    // sheet/palette open from O(background) to O(overlay). The write side
    // (`ViewNode.stateChangeInvalidationIdentities`) falls back to the owner when
    // no readers were recorded (deferred / conditional reads), so a change is
    // never dropped.
    stateSlotDependents[key] ?? []
  }

  static func observationChangeDirtyNodeIDs(
    observedBy viewNodeID: ViewNodeID
  ) -> Set<ViewNodeID> {
    // Precise firing: the `withObservationTracking` onChange already fired for
    // exactly the node that read the mutated property, so the firing node alone
    // is the correct dirty set. Dropping the co-reader union stops a `\.hot`
    // write from dirtying `\.cold`/`\.rare` peers on the same object token. The reader whose
    // tracking fired must re-evaluate. Other readers can serve their memoized
    // value while their read certificates remain current.
    Set([viewNodeID])
  }
}
