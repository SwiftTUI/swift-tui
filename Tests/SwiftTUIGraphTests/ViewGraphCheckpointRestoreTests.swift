import Testing

@testable import SwiftTUIGraph

// F29 slice 3: checkpoint restores are generation-gated (only nodes whose live
// generation differs from the image are rewritten) — the successor of the
// Stage-2B guarded delta restore, without the shadow tracker, restore plans,
// budget heuristic, or fallback reasons. These tests carry forward the shadow
// suite's behavioral scenarios: exact baseline/prepared round-trips, precision
// (untouched nodes are skipped), created/removed membership, materialize ↔
// suspend cycles with a preserved dirty overlay, near-full changes, and an
// intervening mutation between suspend and materialize. Under DEBUG every
// restore additionally runs the gated-vs-ungated oracle and every capture the
// restore-no-op oracle.
@MainActor
@Suite("ViewGraph gen-gated checkpoint restore")
struct ViewGraphCheckpointRestoreTests {
  @Test("checkpoint snapshots compare root fields and independently stored descendants")
  func retainedCommittedChildrenPreserveSnapshotEquality() throws {
    let graph = ViewGraph()
    let leaf = ResolvedNode(identity: testIdentity("Root", "Child", "Leaf"), kind: .view(.text))
    let child = ResolvedNode(
      identity: testIdentity("Root", "Child"), kind: .view(.group), children: [leaf])
    let root = ResolvedNode(identity: testIdentity("Root"), kind: .root, children: [child])
    _ = graph.runFrame(applying: root)

    let baseline = try #require(graph.root).debugTotalStateSnapshot()
    var changed = baseline
    changed.committed.kind = .view(.group)
    #expect(changed != baseline)

    changed = baseline
    changed.committed.children[0].children[0].kind = .view(.group)
    #expect(changed != baseline)
    changed.committed.children[0].children[0].kind = .view(.text)
    #expect(changed == baseline)
  }

  @Test("restore lands exactly on baseline and reports the restored count")
  func restoreLandsOnBaseline() throws {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let siblingIdentity = testIdentity("Root", "Sibling")

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child"))),
          ResolvedNode(identity: siblingIdentity, kind: .view(.init("Sibling"))),
        ]
      )
    )

    let baseline = graph.debugTotalStateSnapshot()
    let draft = makeDraft(graph)

    updateNode(
      graph,
      identity: childIdentity,
      kind: .view(.init("ChildUpdated"))
    )
    draft.recordPreparedCheckpoint(from: graph)

    #expect(graph.debugTotalStateSnapshot() != baseline)
    draft.restoreBaselineState(in: graph)
    #expect(graph.debugTotalStateSnapshot() == baseline)

    // Skip precision is NOT observable here under DEBUG: the create oracle's
    // ungated restore inside every makeCheckpoint bumps all live generations
    // past the handed-out images' capture metadata, so gated restores rewrite
    // everything on oracle-verified captures (release unsampled frames skip
    // precisely — see `gatingSkipsGenerationMatchedNodes` for the primitive).
    let restored = try #require(draft.debugLastRestoreRestoredNodeCount)
    #expect(restored >= 1 && restored <= 3)
  }

  @Test("an unchanged node keeps one shared image across captures")
  func unchangedNodeSharesItsImageAcrossCaptures() throws {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let siblingIdentity = testIdentity("Root", "Sibling")

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child"))),
          ResolvedNode(identity: siblingIdentity, kind: .view(.init("Sibling"))),
        ]
      )
    )
    let childID = try #require(graph.nodeIfExists(for: childIdentity)?.viewNodeID)
    let siblingID = try #require(graph.nodeIfExists(for: siblingIdentity)?.viewNodeID)

    let first = graph.makeCheckpoint()
    updateNode(graph, identity: childIdentity, kind: .view(.init("ChildUpdated")))
    let second = graph.makeCheckpoint()

    #expect(first.nodeCheckpoints[siblingID] === second.nodeCheckpoints[siblingID])
    #expect(first.nodeCheckpoints[childID] !== second.nodeCheckpoints[childID])
    #expect(first.nodeCheckpoints[childID]?.checkpoint.committed.kind == .view(.init("Child")))
    #expect(
      second.nodeCheckpoints[childID]?.checkpoint.committed.kind == .view(.init("ChildUpdated")))
  }

  @Test("the gating primitive skips generation-matched nodes and counts rewrites")
  func gatingSkipsGenerationMatchedNodes() {
    let idA = ViewNodeID(rawValue: 1)
    let idB = ViewNodeID(rawValue: 2)
    let nodeA = ViewNode(viewNodeID: idA, identity: testIdentity("A"))
    let nodeB = ViewNode(viewNodeID: idB, identity: testIdentity("B"))
    let nodes = [idA: nodeA, idB: nodeB]

    let images = ViewGraphNodeCheckpointing.makeNodeCheckpoints(nodes)

    // Untouched since capture: both skipped.
    #expect(
      ViewGraphNodeCheckpointing.restoreNodeCheckpoints(images, nodesByNodeID: nodes) == 0
    )
    #expect(nodeB.isDirty == true)

    // Mutate one node past its image (markDirty is fresh-node-idempotent on
    // state but still bumps the generation through the observer).
    nodeB.markDirty()
    #expect(
      ViewGraphNodeCheckpointing.restoreNodeCheckpoints(images, nodesByNodeID: nodes) == 1
    )
    // The rewrite itself bumps the generation (restores never rewind), so a
    // second pass restores the same node again rather than aliasing.
    #expect(
      ViewGraphNodeCheckpointing.restoreNodeCheckpoints(images, nodesByNodeID: nodes) == 1
    )
    // The ungated ground truth rewrites unconditionally.
    ViewGraphNodeCheckpointing.restoreNodeCheckpointsUngated(images, nodesByNodeID: nodes)
    #expect(nodeA.isDirty == true && nodeB.isDirty == true)
  }

  @Test("checkpoint image cache rejects raw-ID plus generation ABA")
  func checkpointImageCacheUsesOwnerLifetimeCurrency() {
    let rawID = ViewNodeID(rawValue: 1)
    let first = ViewNode(
      viewNodeID: rawID,
      identity: testIdentity("ImageABA", "First"),
      ownerLifetimeID: NodeOwnerLifetimeID(rawValue: 10)
    )
    let replacement = ViewNode(
      viewNodeID: rawID,
      identity: testIdentity("ImageABA", "Replacement"),
      ownerLifetimeID: NodeOwnerLifetimeID(rawValue: 11)
    )
    #expect(
      first.currentCheckpointMutationGeneration
        == replacement.currentCheckpointMutationGeneration
    )

    var store = NodeCheckpointImageStore()
    let firstImages = store.currentImages(of: [rawID: first])
    #expect(firstImages[rawID]?.ownerLifetimeID == first.ownerLifetimeID)

    // Raw ID and mutation generation are equal. Only owner currency can force
    // this cache entry to refresh instead of lending the first node's image to
    // an unrelated replacement.
    let replacementImages = store.currentImages(of: [rawID: replacement])
    #expect(replacementImages[rawID]?.ownerLifetimeID == replacement.ownerLifetimeID)
    #expect(replacementImages[rawID]?.checkpoint.committed.identity == replacement.identity)
  }

  @Test("gen-gated restore round-trips baseline and prepared state")
  func restoreRoundTripsBaselineAndPreparedState() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let siblingIdentity = testIdentity("Root", "Sibling")

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child"))),
          ResolvedNode(identity: siblingIdentity, kind: .view(.init("Sibling"))),
        ]
      )
    )

    let baseline = graph.debugTotalStateSnapshot()
    let draft = makeDraft(graph)

    updateNode(
      graph,
      identity: childIdentity,
      kind: .view(.init("ChildUpdated"))
    )
    draft.recordPreparedCheckpoint(from: graph)
    let prepared = graph.debugTotalStateSnapshot()

    draft.restoreBaselineState(in: graph)
    #expect(graph.debugTotalStateSnapshot() == baseline)

    draft.materializePreparedState(in: graph)
    #expect(graph.debugTotalStateSnapshot() == prepared)
  }

  @Test("gen-gated restore round-trips created and removed node state")
  func restoreRoundTripsCreatedAndRemovedNodeState() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let insertedIdentity = testIdentity("Root", "Inserted")

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child")))
        ]
      )
    )

    let baseline = graph.debugTotalStateSnapshot()
    let draft = makeDraft(graph)

    updateNode(
      graph,
      identity: rootIdentity,
      kind: .root,
      children: [
        ResolvedNode(identity: insertedIdentity, kind: .view(.init("Inserted")))
      ]
    )
    draft.recordPreparedCheckpoint(from: graph)
    let prepared = graph.debugTotalStateSnapshot()

    draft.restoreBaselineState(in: graph)
    #expect(graph.debugTotalStateSnapshot() == baseline)

    draft.materializePreparedState(in: graph)
    #expect(graph.debugTotalStateSnapshot() == prepared)
  }

  @Test("gen-gated restore survives materialize suspend cycles with preserved dirty overlay")
  func restoreSurvivesMaterializeSuspendCyclesWithPreservedDirtyOverlay() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let siblingIdentity = testIdentity("Root", "Sibling")

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child"))),
          ResolvedNode(identity: siblingIdentity, kind: .view(.init("Sibling"))),
        ]
      )
    )
    graph.scheduleEvaluation(of: [siblingIdentity])

    let baseline = graph.debugTotalStateSnapshot()
    let draft = makeDraft(graph)

    updateNode(
      graph,
      identity: childIdentity,
      kind: .view(.init("ChildUpdated"))
    )
    draft.recordPreparedCheckpoint(from: graph)

    draft.restoreBaselineState(in: graph)
    #expect(graph.debugTotalStateSnapshot() == baseline)

    draft.materializePreparedState(
      in: graph,
      preservingCurrentStateMutations: true
    )
    #expect(
      graph.debugTotalStateSnapshot().scheduledIdentities.contains(
        siblingIdentity
      )
    )

    draft.restoreBaselineState(
      in: graph,
      preservingCurrentStateMutations: true
    )
    #expect(
      graph.debugTotalStateSnapshot().scheduledIdentities.contains(
        siblingIdentity
      )
    )

    draft.materializePreparedState(
      in: graph,
      preservingCurrentStateMutations: true
    )
    #expect(
      graph.debugTotalStateSnapshot().scheduledIdentities.contains(
        siblingIdentity
      )
    )
  }

  @Test("near-full structural change restores exactly (no budget heuristic)")
  func nearFullChangeRestoresExactly() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentities = (0..<40).map { index in
      testIdentity("Root", "Child\(index)")
    }

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: childIdentities.map {
          ResolvedNode(identity: $0, kind: .view(.init("Child")))
        }
      )
    )

    let baseline = graph.debugTotalStateSnapshot()
    let draft = makeDraft(graph)

    updateNode(
      graph,
      identity: rootIdentity,
      kind: .root,
      children: []
    )
    draft.recordPreparedCheckpoint(from: graph)

    draft.restoreBaselineState(in: graph)
    #expect(graph.debugTotalStateSnapshot() == baseline)
  }

  @Test("a mutation between suspend and materialize still lands exactly on prepared")
  func interveningMutationStillLandsOnPrepared() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child")))
        ]
      )
    )

    let draft = makeDraft(graph, diagnostics: true)

    updateNode(
      graph,
      identity: childIdentity,
      kind: .view(.init("ChildUpdated"))
    )
    draft.recordPreparedCheckpoint(from: graph)
    let prepared = graph.debugTotalStateSnapshot()

    draft.restoreBaselineState(in: graph)
    graph.scheduleEvaluation(of: [rootIdentity])

    draft.materializePreparedState(in: graph)
    #expect(graph.debugTotalStateSnapshot() == prepared)

    let diagnostics = draft.commitRuntimeRegistrations(from: graph)
    #expect(diagnostics.publication.graphCheckpointRestoreStrategy == "gen_gated")
    #expect(diagnostics.publication.graphCheckpointRestoreFallbackReason == nil)
    #expect(diagnostics.publication.graphCheckpointDeltaRestoreCount == 2)
    #expect(diagnostics.publication.graphCheckpointFallbackRestoreCount == 0)
  }

  @Test("publication diagnostics carry the gen-gated strategy and restored count")
  func publicationDiagnosticsCarryGenGatedRestoreCounts() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child")))
        ]
      )
    )
    let draft = makeDraft(graph, diagnostics: true)

    updateNode(
      graph,
      identity: childIdentity,
      kind: .view(.init("ChildUpdated"))
    )
    draft.recordPreparedCheckpoint(from: graph)
    draft.restoreBaselineState(in: graph)

    let diagnostics = draft.commitRuntimeRegistrations(from: graph)
    #expect(diagnostics.publication.graphCheckpointStrategy == "gen_gated_store")
    #expect(diagnostics.publication.graphCheckpointRestoreStrategy == "gen_gated")
    #expect(
      diagnostics.publication.graphDeltaCheckpointNodeCount
        == draft.debugLastRestoreRestoredNodeCount
    )
    #expect(diagnostics.publication.graphCheckpointDeltaRestoreCount == 1)
  }

  private func updateNode(
    _ graph: ViewGraph,
    identity: Identity,
    kind: NodeKind,
    children: [ResolvedNode] = []
  ) {
    graph.beginFrame()
    let node = graph.beginEvaluation(identity: identity, invalidator: nil)
    _ = graph.finishEvaluation(
      node,
      resolved: ResolvedNode(
        identity: identity,
        kind: kind,
        children: children
      ),
      accessedStateSlots: 0
    )
  }

  private func makeDraft(
    _ graph: ViewGraph,
    diagnostics: Bool = true
  ) -> ViewGraphFrameDraft {
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)
    return ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: graph.makeCheckpoint(),
      publicationDiagnosticsEnabled: diagnostics
    )
  }
}
