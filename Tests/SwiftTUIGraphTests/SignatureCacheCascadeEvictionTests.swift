import Testing

@testable import SwiftTUIGraph

@MainActor
@Suite("Signature cache cascade eviction")
struct SignatureCacheCascadeEvictionTests {
  @Test("owner and cached-node descendants are evicted when the cascade returns")
  func ownerAndNodeDescendantsAreEvictedByReturn() {
    let graph = ViewGraph()
    let source = evaluateStoredNode(graph, named: "Source")
    let unrelated = testIdentity("ReuseCacheCascadeEviction", "Unrelated")

    store(
      graph,
      namespace: "owner-rooted",
      owner: source.identity.child(.named("Toolbar")),
      nodeIdentity: unrelated
    )
    store(
      graph,
      namespace: "node-rooted",
      owner: unrelated,
      nodeIdentity: source.identity.child(.named("CachedBody"))
    )
    store(
      graph,
      namespace: "unrelated",
      owner: unrelated,
      nodeIdentity: unrelated.child(.named("CachedBody"))
    )

    graph.beginFrame()
    graph.removeSubtree(rootedAt: source)

    #expect(!contains(graph, namespace: "owner-rooted"))
    #expect(!contains(graph, namespace: "node-rooted"))
    #expect(contains(graph, namespace: "unrelated"))
  }

  @Test("one cascade-end flush covers a hosted-detached relation island")
  func hostedDetachedIslandIsCovered() {
    let graph = ViewGraph()
    let source = evaluateStoredNode(graph, named: "Host")
    let detached = evaluateStoredNode(graph, named: "Detached")
    let unrelated = testIdentity("ReuseCacheCascadeEviction", "Unrelated")
    graph.lifetimeAnchors.insert(
      anchor: .hostedDetached(source.viewNodeID),
      for: detached.viewNodeID
    )
    store(
      graph,
      namespace: "detached-island",
      owner: detached.identity.child(.named("Toolbar")),
      nodeIdentity: unrelated
    )
    store(
      graph,
      namespace: "unrelated",
      owner: unrelated,
      nodeIdentity: unrelated.child(.named("CachedBody"))
    )

    graph.beginFrame()
    graph.removeSubtree(rootedAt: source)

    #expect(graph.nodeIfExists(for: source.viewNodeID) == nil)
    #expect(graph.nodeIfExists(for: detached.viewNodeID) == nil)
    #expect(!contains(graph, namespace: "detached-island"))
    #expect(contains(graph, namespace: "unrelated"))
    // The flush-count oracle only exists in DEBUG builds; the release
    // soundness lane still exercises the cascade's behavioral expectations.
    #if DEBUG
      #expect(
        graph.debugSignatureCacheEvictionFlushCount == 1,
        "the multi-node relation cascade must filter the signature cache exactly once"
      )
    #endif
  }

  @Test("an empty cache skips the cascade-end filter")
  func emptyCacheSkipsFlush() {
    let graph = ViewGraph()
    let source = evaluateStoredNode(graph, named: "NoCache")

    graph.beginFrame()
    graph.removeSubtree(rootedAt: source)

    #if DEBUG
      #expect(graph.debugSignatureCacheEvictionFlushCount == 0)
    #endif
  }

  private func store(
    _ graph: ViewGraph,
    namespace: String,
    owner: Identity,
    nodeIdentity: Identity
  ) {
    graph.storeInSignatureCache(
      namespace: .toolbarStrip,
      owner: owner,
      signature: AnyID(namespace),
      node: ResolvedNode(identity: nodeIdentity, kind: .view(.init("Cached")))
    )
  }

  private func contains(_ graph: ViewGraph, namespace: String) -> Bool {
    graph.signatureCache.values.contains { $0.signature == AnyID(namespace) }
  }

  private func evaluateStoredNode(
    _ graph: ViewGraph,
    named name: String
  ) -> ViewNode {
    let identity = testIdentity("ReuseCacheCascadeEviction", name)
    let node = graph.beginEvaluation(identity: identity, invalidator: nil)
    _ = graph.finishEvaluation(
      node,
      resolved: ResolvedNode(identity: identity, kind: .view(.init(name))),
      accessedStateSlots: 0
    )
    return node
  }
}
