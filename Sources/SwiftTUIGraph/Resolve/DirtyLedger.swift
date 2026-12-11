/// The graph's dirty work: the nodes that a frame must evaluate again.
///
/// `record(_:)` is the only method that adds a node. It takes the live node
/// and marks that node dirty in the same step, so a recorded node is always
/// dirty when it enters, and an ID with no live node cannot enter.
///
/// `ViewGraph.finalizeFrame` clears the ledger once the frame commits.
package struct DirtyLedger: Equatable {
  package private(set) var nodeIDs: Set<ViewNodeID> = []

  package var isEmpty: Bool { nodeIDs.isEmpty }

  package func contains(_ viewNodeID: ViewNodeID) -> Bool {
    nodeIDs.contains(viewNodeID)
  }

  @MainActor
  mutating func record(_ node: ViewNode) {
    node.markDirty()
    nodeIDs.insert(node.viewNodeID)
  }

  mutating func remove(_ viewNodeID: ViewNodeID) {
    nodeIDs.remove(viewNodeID)
  }

  mutating func removeAll() {
    nodeIDs.removeAll(keepingCapacity: true)
  }
}
