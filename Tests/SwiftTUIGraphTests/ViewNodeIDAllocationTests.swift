import Testing

@testable import SwiftTUIGraph

/// A graph issues each `ViewNodeID` once. Restoring a checkpoint brings back
/// the nodes of that checkpoint with the IDs they had, and never gives the ID
/// of a discarded node to another node.
@MainActor
struct ViewNodeIDAllocationTests {
  private func mintNodes(_ names: [String], in graph: ViewGraph) -> [ViewNodeID] {
    names.map { name in
      graph.prepareDynamicPropertyUpdate(identity: testIdentity("Root", name)).viewNodeID
    }
  }

  @Test("a node minted after a restore gets an ID that no discarded node had")
  func restoreDoesNotReissueNodeIDs() throws {
    let graph = ViewGraph()
    graph.beginFrame()
    let kept = try #require(mintNodes(["Kept"], in: graph).first)
    let checkpoint = graph.makeCheckpoint()

    let discarded = try #require(mintNodes(["Draft"], in: graph).first)
    graph.restoreCheckpoint(checkpoint)
    #expect(graph.nodeForViewNodeID(kept) != nil)
    #expect(graph.nodeForViewNodeID(discarded) == nil)

    // The same identity as the discarded node: the identity does not matter.
    let next = try #require(mintNodes(["Draft"], in: graph).first)
    #expect(next.rawValue > discarded.rawValue)
    #expect(graph.nodeForViewNodeID(discarded) == nil)
  }

  @Test("two drafts from one baseline mint disjoint IDs")
  func draftsFromOneBaselineMintDisjointIDs() {
    let graph = ViewGraph()
    graph.beginFrame()
    _ = mintNodes(["Kept"], in: graph)
    let baseline = graph.makeCheckpoint()

    let first = Set(mintNodes(["A", "B", "C"], in: graph))
    graph.restoreCheckpoint(baseline)
    let second = Set(mintNodes(["A", "D", "E"], in: graph))

    #expect(first.count == 3)
    #expect(second.count == 3)
    #expect(first.isDisjoint(with: second))
  }
}
