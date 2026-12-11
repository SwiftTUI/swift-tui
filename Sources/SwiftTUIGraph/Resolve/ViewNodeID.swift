/// The ID of one node of one graph, and the only ID a node has.
///
/// A graph issues each ID once. A checkpoint restore brings back the nodes of
/// the checkpoint with the IDs they had, and does not rewind the allocator
/// (`ViewGraph.issueViewNodeID()`). So an ID can outlive its node safely: the
/// lookup finds that node or no node, and never a node that came later, at the
/// same identity or at another one.
///
/// Two graphs issue the same values. A holder that can meet more than one graph
/// keeps the graph's `StateGraphScopeID` beside the ID (`StateOwnerHandle`).
package struct ViewNodeID: Hashable, Comparable, Sendable, Codable,
  CustomStringConvertible
{
  package let rawValue: UInt64

  package init(rawValue: UInt64) {
    self.rawValue = rawValue
  }

  package var description: String {
    "ViewNodeID(\(rawValue))"
  }

  package static func < (lhs: ViewNodeID, rhs: ViewNodeID) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}
