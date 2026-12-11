/// The graph's dirty work: the nodes that a frame must evaluate again.
///
/// `record(_:as:)` is the only method that adds an entry. It takes the live
/// node and marks that node dirty in the same step, so an entry always has a
/// dirty node behind it, and an ID with no live node cannot get an entry.
///
/// `ViewGraph.finalizeFrame` clears the ledger once the frame commits.
package struct DirtyLedger: Equatable {
  package enum Entry: Equatable, Sendable {
    /// The planner must cover this node with an evaluator target.
    case scheduled
    /// The node cannot be served from its committed value, but it is no
    /// candidate for an evaluator target. The pass that starts at the
    /// presentation portal root reaches it.
    case deferredToRootPass
  }

  package private(set) var entriesByNodeID: [ViewNodeID: Entry] = [:]

  package var isEmpty: Bool { entriesByNodeID.isEmpty }

  /// The nodes that the planner must cover.
  package var scheduledNodeIDs: Set<ViewNodeID> {
    Set(entriesByNodeID.lazy.filter { $0.value == .scheduled }.map(\.key))
  }

  package func isScheduled(_ viewNodeID: ViewNodeID) -> Bool {
    entriesByNodeID[viewNodeID] == .scheduled
  }

  /// Marks `node` dirty and records it. A scheduled node stays scheduled when
  /// the root pass is recorded for it too.
  @MainActor
  mutating func record(_ node: ViewNode, as entry: Entry) {
    node.markDirty()
    if entry == .scheduled || entriesByNodeID[node.viewNodeID] == nil {
      entriesByNodeID[node.viewNodeID] = entry
    }
  }

  mutating func remove(_ viewNodeID: ViewNodeID) {
    entriesByNodeID.removeValue(forKey: viewNodeID)
  }

  mutating func removeAll() {
    entriesByNodeID.removeAll(keepingCapacity: true)
  }
}
