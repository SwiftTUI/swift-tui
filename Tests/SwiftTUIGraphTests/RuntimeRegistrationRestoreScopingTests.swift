import Testing

@testable import SwiftTUIGraph

/// Soundness guard for the scoped `.subtrees` runtime-registration restore
/// (commit_ms Fix 2). A narrow invalidation must leave the live registry
/// **byte-identical** to a full rebuild — including the order of the global
/// append-ordered focus lists, whose `desiredFocusRequest` returns the first
/// matching entry. The changed subtree sorts BEFORE the unchanged one here, so
/// without order normalization the scoped restore would re-append the changed
/// subtree's focus entries last and diverge from a full rebuild.
@MainActor
@Suite(.serialized)
struct RuntimeRegistrationRestoreScopingTests {
  @Test("live publication preserves joined-path ordering for nontrivial identities")
  func livePublicationPathOrdering() {
    let identities = [
      Identity(components: ["root", "a", "z"]),
      Identity(components: ["root", "a-"]),
      Identity(components: ["root", "a0"]),
      Identity(components: ["root", ""]),
      Identity(components: ["root", "Café"]),
      Identity(components: ["root", "漢字"]),
      Identity(components: ["root", "a/z"]),
      Identity(components: ["root/a", "z"]),
    ]
    let graph = ViewGraph()
    graph.beginFrame()
    var nodes: [ViewNodeID: ViewNode] = [:]
    for identity in identities {
      let node = graph.beginEvaluation(identity: identity, invalidator: nil)
      recordFocus(on: node, identity: identity, namespace: MatchedGeometryNamespace(0))
      graph.finishEvaluation(
        node, resolved: ResolvedNode(identity: identity, kind: .view(.init("Focusable"))),
        accessedStateSlots: 0)
      nodes[node.viewNodeID] = node
    }
    let registrations = RuntimeRegistrationSet.scratch()
    ViewGraphRuntimeRegistrationRestorer.restoreLiveIdentities(
      Set(nodes.keys), into: registrations, nodesByNodeID: nodes)
    // Component-wise ordering would put a/z before a-; joined-path ordering
    // has the opposite result and is observable in focus request precedence.
    // Equal display paths still use the component tie-break, never Set order.
    #expect(registrations.focusBindingRegistry?.snapshot().map(\.identity) == identities.sorted())
  }

  @Test("a routed descendant restores pointer handlers recorded by its ancestor")
  func routedDescendantIncludesRecordingOwner() {
    let rootIdentity = testIdentity("Root")
    let ownerIdentity = testIdentity("Root", "Host")
    let wrapperIdentity = testIdentity("Root", "Host", "Body", "RouteWrapper")
    let routeIdentity = testIdentity("Root", "Host", "Command")
    let graph = ViewGraph()
    graph.beginFrame()
    let root = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let owner = graph.beginEvaluation(identity: ownerIdentity, invalidator: nil)
    ViewNodeContext.withValue(owner) {
      RegistrationKindDriver.record(.pointerHandler, on: owner, identity: routeIdentity)
    }
    let wrapper = graph.beginEvaluation(identity: wrapperIdentity, invalidator: nil)
    let routed = ResolvedNode(identity: routeIdentity, kind: .view(.init("RouteWrapper")))
    graph.finishEvaluation(wrapper, resolved: routed, accessedStateSlots: 0)
    let hosted = ResolvedNode(
      identity: ownerIdentity, kind: .view(.init("Host")), children: [routed])
    graph.finishEvaluation(owner, resolved: hosted, accessedStateSlots: 0)
    graph.finishEvaluation(
      root, resolved: ResolvedNode(identity: rootIdentity, kind: .root, children: [hosted]),
      accessedStateSlots: 0)
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let live = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: live)
    let expected = live.publicationOracleFingerprint()
    #expect(!expected.isEmpty)
    let roots = graph.runtimeRegistrationResetRoots(for: [wrapperIdentity])
    live.removeSubtrees(rootedAt: roots)
    graph.restoreRuntimeRegistrationSubtrees(rootedAt: roots, into: live)
    #expect(live.publicationOracleFingerprint() == expected)
  }

  @Test(
    "scoped restore matches independent prefix checks before and after indexing",
    arguments: [1, 4, 16])
  func indexedRootsMatchIndependentRestores(rootCount: Int) {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let roots = (0..<rootCount).map { testIdentity("Rows", "r\($0)") }
    graph.beginFrame()
    let root = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    var children: [ResolvedNode] = []
    var expectedNodes: [ViewNodeID: ViewNode] = [:]
    // None of the roots has a graph node. A structural name, a resolved
    // name or a synthetic pointer route can each be the only way to find
    // the registered owner. A slash inside one component is not a boundary.
    for index in 0..<20 {
      let inside = testIdentity("Rows", "r\(index)")
      let outside = testIdentity("Rows/r\(index)")
      for axis in 0..<4 {
        let component = IdentityComponent.indexed("Leaf", index: axis)
        let structural = (axis == 0 ? inside : outside).child(component)
        let resolved = (axis == 1 ? inside : outside).child(component)
        let route = (axis == 2 ? inside : outside).child(component)
        let node = graph.beginEvaluation(identity: structural, invalidator: nil)
        ViewNodeContext.withValue(node) {
          RegistrationKindDriver.record(.action, on: node, identity: structural)
          RegistrationKindDriver.record(.pointerHandler, on: node, identity: route)
        }
        let child = ResolvedNode(identity: resolved, kind: .view(.init("Leaf")))
        graph.finishEvaluation(node, resolved: child, accessedStateSlots: 0)
        children.append(child)
        if roots.contains(where: { root in
          structural.isDescendant(of: root) || resolved.isDescendant(of: root)
            || route.isDescendant(of: root)
        }) {
          expectedNodes[node.viewNodeID] = node
        }
      }
    }
    graph.finishEvaluation(
      root, resolved: ResolvedNode(identity: rootIdentity, kind: .root, children: children),
      accessedStateSlots: 0)
    let tree = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: tree, placed: nil)
    let expected = RuntimeRegistrationSet.scratch()
    ViewGraphRuntimeRegistrationRestorer.restoreLiveIdentities(
      Set(expectedNodes.keys), into: expected, nodesByNodeID: expectedNodes)
    let scoped = RuntimeRegistrationSet.scratch()
    graph.restoreRuntimeRegistrationSubtrees(rootedAt: roots, into: scoped)
    #expect(expectedNodes.count == 3 * rootCount)
    #expect(scoped.publicationOracleFingerprint() == expected.publicationOracleFingerprint())

    // Selecting a synthetic route also selects its owner, whose other
    // registrations must then join the reset. Compare the complete result.
    let live = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: live)
    let before = live.publicationOracleFingerprint()
    graph.replaceRuntimeRegistrationSubtrees(rootedAt: roots, into: live)
    #expect(live.publicationOracleFingerprint() == before)
  }

  @Test("scoped .subtrees restore is byte-identical to a full rebuild (focus order)")
  func scopedSubtreeRestoreMatchesFullRebuild() {
    let rootIdentity = testIdentity("Root")
    // "A" sorts before "B", and the invalidated subtree is A — the case where a
    // naive append-at-end scoped restore would put A's focus entries last.
    let aIdentity = testIdentity("Root", "A")
    let bIdentity = testIdentity("Root", "B")
    let namespace = MatchedGeometryNamespace(0)

    let graph = ViewGraph()
    seedTwoFocusableSiblings(
      graph: graph,
      rootIdentity: rootIdentity,
      aIdentity: aIdentity,
      bIdentity: bIdentity,
      namespace: namespace
    )

    // Frame 1: full publish into the live registry — the canonical order.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)

    // Frame 2: narrowly re-evaluate ONLY subtree A (B is untouched), then
    // commit with a `.subtrees([A])` publication — the scoped restore path.
    graph.beginFrame()
    let aNode = graph.beginEvaluation(identity: aIdentity, invalidator: nil)
    recordFocus(on: aNode, identity: aIdentity, namespace: namespace)
    graph.finishEvaluation(
      aNode,
      resolved: ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil
    )
    let aNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[aIdentity]!
    graphDraft.recordDirtyEvaluationPlan(
      .init(frontierNodeIDs: [aNodeID], frontierIdentities: [aIdentity])
    )
    graphDraft.commitRuntimeRegistrations(from: graph)

    // Oracle: a full rebuild of the same committed graph.
    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)

    // Default-focus snapshot is Equatable: this compares scope/candidate ORDER.
    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
    // Focus-binding snapshots carry closures (not Equatable); compare the
    // identity ORDER, which is what `desiredFocusRequest` iterates.
    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
    // Both subtrees' candidates must still be present (scoped restore must not
    // drop the unchanged subtree B).
    let candidates = liveRegistrations.defaultFocusRegistry?.snapshot().candidates ?? []
    #expect(candidates.map(\.identity) == [aIdentity, bIdentity])
  }

  @Test(
    "scoped restore reproduces a full rebuild across a custom-ResolvableView identity rewrite (G7)")
  func scopedRestoreMatchesFullRebuildAcrossIdentityRewrite() {
    // Stage 5 deleted the registration-alias layer that bridged an authored
    // identity to the (different) identity its resolved output re-roots to — the
    // custom-`ResolvableView` identity-rewrite case. This is the gate evidence
    // that the structural restore replacing it reproduces the old alias
    // resolution: a node evaluated at `authored` but committing a resolved
    // identity of `rewritten`, with focus registered at the rewritten identity,
    // must scoped-restore to a registration set byte-identical to a full
    // rebuild — including against an unchanged sibling that sorts after it.
    let rootIdentity = testIdentity("Root")
    let authored = testIdentity("Root", "Custom")
    let rewritten = testIdentity("Root", "Custom", "Rewritten")
    let bIdentity = testIdentity("Root", "Z")
    let namespace = MatchedGeometryNamespace(0)

    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let customNode = graph.beginEvaluation(identity: authored, invalidator: nil)
    recordFocus(on: customNode, identity: rewritten, namespace: namespace)
    graph.finishEvaluation(
      customNode,
      resolved: ResolvedNode(identity: rewritten, kind: .view(.init("Custom"))),
      accessedStateSlots: 0
    )
    let bNode = graph.beginEvaluation(identity: bIdentity, invalidator: nil)
    recordFocus(on: bNode, identity: bIdentity, namespace: namespace)
    graph.finishEvaluation(
      bNode,
      resolved: ResolvedNode(identity: bIdentity, kind: .view(.init("Z"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: rewritten, kind: .view(.init("Custom"))),
          ResolvedNode(identity: bIdentity, kind: .view(.init("Z"))),
        ]
      ),
      accessedStateSlots: 0
    )
    let resolved0 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved0, placed: nil)

    // The rewrite is real: the node authored at `Custom` committed the resolved
    // identity `Custom/Rewritten`.
    #expect(graph.node(at: authored)?.resolvedIdentity.rawValue == rewritten)
    // The node's two names differ, and the identity index answers with the
    // resolved one. Both sides of the second comparison are `ResolvedIdentity`
    // values: the index's answer does not compare with `customNode.identity`.
    #expect(customNode.resolvedIdentity.rawValue != customNode.identity)
    #expect(graph.identityByNodeID[customNode.viewNodeID] == customNode.resolvedIdentity)

    // Frame 1: full publish — the canonical order.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)

    // Frame 2: narrowly re-evaluate ONLY the custom subtree (authored identity),
    // re-applying the same rewrite + focus, then commit with a scoped restore.
    graph.beginFrame()
    let custom2 = graph.beginEvaluation(identity: authored, invalidator: nil)
    recordFocus(on: custom2, identity: rewritten, namespace: namespace)
    graph.finishEvaluation(
      custom2,
      resolved: ResolvedNode(identity: rewritten, kind: .view(.init("Custom"))),
      accessedStateSlots: 0
    )
    let resolved2 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved2, placed: nil)

    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let customNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[authored]!
    graphDraft.recordDirtyEvaluationPlan(
      .init(frontierNodeIDs: [customNodeID], frontierIdentities: [authored])
    )
    graphDraft.commitRuntimeRegistrations(from: graph)

    // Oracle: a full rebuild of the same committed graph.
    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)

    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
    // Focus resolves at the rewritten identity, ahead of the later sibling —
    // the scoped restore reproduced the alias resolution exactly.
    let candidates = liveRegistrations.defaultFocusRegistry?.snapshot().candidates ?? []
    #expect(candidates.map(\.identity) == [rewritten, bIdentity])
  }

  @Test("scoped restore does not stack detached-identity focus registrations (F04)")
  func scopedRestoreDoesNotStackDetachedIdentityFocusRegistrations() {
    // A publisher can register focus entries at an identity DETACHED from the
    // frontier (an exact `.id(_:)` — an absolute identity that is no
    // descendant of any structural root). `removeSubtrees` prunes by
    // identity-prefix against the frontier roots and misses those entries,
    // while the scoped restore's structural view-node walk still reaches the
    // publisher node and re-appends its snapshots — so every scoped frame
    // stacks one more copy (the publication oracle's live=3 vs rebuilt=1
    // finding), and a churned old generation is never removed at all.
    let rootIdentity = testIdentity("Root")
    let authored = testIdentity("Root", "Custom")
    let detached = testIdentity("Detached", "field")
    let namespace = MatchedGeometryNamespace(0)

    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let customNode = graph.beginEvaluation(identity: authored, invalidator: nil)
    recordFocus(on: customNode, identity: detached, namespace: namespace)
    recordFocusedValues(on: customNode, identity: detached)
    graph.finishEvaluation(
      customNode,
      resolved: ResolvedNode(identity: authored, kind: .view(.init("Custom"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [ResolvedNode(identity: authored, kind: .view(.init("Custom")))]
      ),
      accessedStateSlots: 0
    )
    let resolved0 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved0, placed: nil)

    // Frame 1: full publish — the canonical state (one entry per registry).
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)

    // Frame 2: narrowly re-evaluate ONLY the publisher (same registrations),
    // then commit with a `.subtrees([authored])` scoped restore.
    graph.beginFrame()
    let custom2 = graph.beginEvaluation(identity: authored, invalidator: nil)
    recordFocus(on: custom2, identity: detached, namespace: namespace)
    recordFocusedValues(on: custom2, identity: detached)
    graph.finishEvaluation(
      custom2,
      resolved: ResolvedNode(identity: authored, kind: .view(.init("Custom"))),
      accessedStateSlots: 0
    )
    let resolved2 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved2, placed: nil)

    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil
    )
    let customNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[authored]!
    graphDraft.recordDirtyEvaluationPlan(
      .init(frontierNodeIDs: [customNodeID], frontierIdentities: [authored])
    )
    graphDraft.commitRuntimeRegistrations(from: graph)

    // Oracle: a full rebuild of the same committed graph holds exactly ONE
    // registration per focus registry.
    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)

    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
    #expect(
      liveRegistrations.focusedValuesRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusedValuesRegistry?.snapshot().map(\.identity)
    )
    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
  }

  @Test("scoped restore removes a churned detached-identity focus registration (F04)")
  func scopedRestoreRemovesChurnedDetachedIdentityFocusRegistration() {
    // The churn direction of the same hole: the publisher re-registers at a
    // NEW detached identity each generation (`.id(gen)`), so the previous
    // generation's entry — outside every frontier root — must still leave the
    // live registry on the scoped commit or it stacks forever and can win
    // dispatch ahead of the live generation.
    let rootIdentity = testIdentity("Root")
    let authored = testIdentity("Root", "Custom")
    let firstGeneration = testIdentity("Detached", "generation-0")
    let secondGeneration = testIdentity("Detached", "generation-1")
    let namespace = MatchedGeometryNamespace(0)

    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let customNode = graph.beginEvaluation(identity: authored, invalidator: nil)
    recordFocus(on: customNode, identity: firstGeneration, namespace: namespace)
    recordFocusedValues(on: customNode, identity: firstGeneration)
    graph.finishEvaluation(
      customNode,
      resolved: ResolvedNode(identity: authored, kind: .view(.init("Custom"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [ResolvedNode(identity: authored, kind: .view(.init("Custom")))]
      ),
      accessedStateSlots: 0
    )
    let resolved0 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved0, placed: nil)

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)

    // Frame 2: the publisher churns its detached registration identity.
    graph.beginFrame()
    let custom2 = graph.beginEvaluation(identity: authored, invalidator: nil)
    recordFocus(on: custom2, identity: secondGeneration, namespace: namespace)
    recordFocusedValues(on: custom2, identity: secondGeneration)
    graph.finishEvaluation(
      custom2,
      resolved: ResolvedNode(identity: authored, kind: .view(.init("Custom"))),
      accessedStateSlots: 0
    )
    let resolved2 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved2, placed: nil)

    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil
    )
    let customNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[authored]!
    graphDraft.recordDirtyEvaluationPlan(
      .init(frontierNodeIDs: [customNodeID], frontierIdentities: [authored])
    )
    graphDraft.commitRuntimeRegistrations(from: graph)

    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)

    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
    #expect(
      liveRegistrations.focusedValuesRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusedValuesRegistry?.snapshot().map(\.identity)
    )
    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
  }

  @Test("scoped restore withdraws a live owner's dropped registration (F04)")
  func scopedRestoreWithdrawsALiveOwnersDroppedRegistration() {
    // The node axis the identity-prefix reset cannot see. The publisher stays
    // alive and simply stops recording its registration, at an identity that
    // sits outside every frontier root — so the reset never covers it, and the
    // restore, which only writes, never removes it. A full rebuild drops it
    // (it republishes from live node records only), so the entry lingering
    // here is a handler still dispatchable that no rebuild can re-derive.
    let rootIdentity = testIdentity("Root")
    let authored = testIdentity("Root", "Custom")
    let pinned = testIdentity("Detached", "pinned")
    // Ballast siblings. A frontier covering half the live tree escalates to
    // the fingerprint-delta body, which resets — so a two-node fixture never
    // reaches the scoped restore this pins at all.
    let ballast = (0..<4).map { testIdentity("Root", "Ballast\($0)") }

    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let customNode = graph.beginEvaluation(identity: authored, invalidator: nil)
    customNode.beginRegistrationCapture()
    ViewNodeContext.withValue(customNode) {
      customNode.recordActionRegistration(
        identity: pinned,
        handler: { true },
        followUpInvalidationIdentity: nil
      )
      customNode.recordKeyPressHandlerRegistration(identity: pinned, ordinal: 0) { _ in true }
    }
    customNode.endRegistrationCapture()
    graph.finishEvaluation(
      customNode,
      resolved: ResolvedNode(identity: authored, kind: .view(.init("Custom"))),
      accessedStateSlots: 0
    )
    for identity in ballast {
      let node = graph.beginEvaluation(identity: identity, invalidator: nil)
      graph.finishEvaluation(
        node,
        resolved: ResolvedNode(identity: identity, kind: .view(.init("Ballast"))),
        accessedStateSlots: 0
      )
    }
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [ResolvedNode(identity: authored, kind: .view(.init("Custom")))]
          + ballast.map { ResolvedNode(identity: $0, kind: .view(.init("Ballast"))) }
      ),
      accessedStateSlots: 0
    )
    let resolved0 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved0, placed: nil)

    // The first commit through a draft is always a full publication (a fresh
    // registration target has no committed fingerprint to diff), so it is what
    // establishes the target the scoped frame below can then narrow against.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let seedDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    seedDraft.recordDirtyEvaluationPlan(nil)
    #expect(seedDraft.commitRuntimeRegistrations(from: graph).publication.publicationMode == "all")
    #expect(liveRegistrations.actionRegistry?.hasHandler(identity: pinned) == true)

    // Frame 2: the same live node re-evaluates and records nothing. The
    // capture session is what withdraws the registration — a node that
    // re-evaluates always resets its record, whether or not it re-registers.
    graph.beginFrame()
    let custom2 = graph.beginEvaluation(identity: authored, invalidator: nil)
    custom2.beginRegistrationCapture()
    custom2.endRegistrationCapture()
    graph.finishEvaluation(
      custom2,
      resolved: ResolvedNode(identity: authored, kind: .view(.init("Custom"))),
      accessedStateSlots: 0
    )
    let resolved2 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved2, placed: nil)

    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let customNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[authored]!
    graphDraft.recordDirtyEvaluationPlan(
      .init(frontierNodeIDs: [customNodeID], frontierIdentities: [authored])
    )
    let diagnostics = graphDraft.commitRuntimeRegistrations(from: graph)
    // The whole point is the SCOPED path: the rebuilding branches reset first
    // and cannot leave a withdrawn registration behind.
    #expect(diagnostics.publication.publicationMode == "subtrees")

    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)

    #expect(fullRebuild.actionRegistry?.hasHandler(identity: pinned) == false)
    #expect(liveRegistrations.actionRegistry?.hasHandler(identity: pinned) == false)
    #expect(liveRegistrations.keyHandlerRegistry?.snapshotKeyPressHandlers()[pinned] == nil)
  }

  @Test("scoped restore drops a departed owner's stacked handler bucket (F04)")
  func scopedRestoreDropsADepartedOwnersStackedHandlerBucket() {
    // The measured `live=2 rebuilt=1` shape. Two siblings register key press
    // handlers at ONE pinned identity — the shape an `.id(_:)`-re-rooted
    // control produces when its node re-mints while its registration identity
    // stays put. The first sibling then departs. Its bucket sits outside every
    // frontier root, so the identity-prefix reset cannot reach it, and the
    // arriving sibling's restore stacks a second bucket on top of it.
    let rootIdentity = testIdentity("Root")
    let departingIdentity = testIdentity("Root", "Departing")
    let arrivingIdentity = testIdentity("Root", "Arriving")
    let pinned = testIdentity("Detached", "pinned")
    let ballast = (0..<4).map { testIdentity("Root", "Ballast\($0)") }

    func seedBallast() {
      for identity in ballast {
        let node = graph.beginEvaluation(identity: identity, invalidator: nil)
        graph.finishEvaluation(
          node,
          resolved: ResolvedNode(identity: identity, kind: .view(.init("Ballast"))),
          accessedStateSlots: 0
        )
      }
    }

    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let departingNode = graph.beginEvaluation(identity: departingIdentity, invalidator: nil)
    departingNode.beginRegistrationCapture()
    ViewNodeContext.withValue(departingNode) {
      departingNode.recordKeyPressHandlerRegistration(identity: pinned, ordinal: 0) { _ in true }
      departingNode.recordScrollPositionRegistration(
        .init(identity: departingIdentity, currentOffset: { .zero }, applyOffset: { _ in }))
    }
    departingNode.endRegistrationCapture()
    graph.finishEvaluation(
      departingNode,
      resolved: ResolvedNode(identity: departingIdentity, kind: .view(.init("Departing"))),
      accessedStateSlots: 0
    )
    seedBallast()
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [ResolvedNode(identity: departingIdentity, kind: .view(.init("Departing")))]
          + ballast.map { ResolvedNode(identity: $0, kind: .view(.init("Ballast"))) }
      ),
      accessedStateSlots: 0
    )
    let resolved0 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved0, placed: nil)

    // As above: the first commit establishes the registration target.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let seedDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    seedDraft.recordDirtyEvaluationPlan(nil)
    #expect(seedDraft.commitRuntimeRegistrations(from: graph).publication.publicationMode == "all")

    // Frame 2: the publisher is replaced by a sibling registering at the SAME
    // pinned identity, and the root re-lists its children without it.
    graph.beginFrame()
    let root2 = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let arrivingNode = graph.beginEvaluation(identity: arrivingIdentity, invalidator: nil)
    arrivingNode.beginRegistrationCapture()
    ViewNodeContext.withValue(arrivingNode) {
      arrivingNode.recordKeyPressHandlerRegistration(identity: pinned, ordinal: 0) { _ in true }
      arrivingNode.recordScrollPositionRegistration(
        .init(identity: arrivingIdentity, currentOffset: { .zero }, applyOffset: { _ in }))
    }
    arrivingNode.endRegistrationCapture()
    graph.finishEvaluation(
      arrivingNode,
      resolved: ResolvedNode(identity: arrivingIdentity, kind: .view(.init("Arriving"))),
      accessedStateSlots: 0
    )
    seedBallast()
    graph.finishEvaluation(
      root2,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [ResolvedNode(identity: arrivingIdentity, kind: .view(.init("Arriving")))]
          + ballast.map { ResolvedNode(identity: $0, kind: .view(.init("Ballast"))) }
      ),
      accessedStateSlots: 0
    )
    let resolved2 = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved2, placed: nil)

    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let arrivingNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[arrivingIdentity]!
    graphDraft.recordDirtyEvaluationPlan(
      .init(frontierNodeIDs: [arrivingNodeID], frontierIdentities: [arrivingIdentity])
    )
    let diagnostics = graphDraft.commitRuntimeRegistrations(from: graph)
    #expect(diagnostics.publication.publicationMode == "subtrees")

    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)

    #expect(fullRebuild.keyHandlerRegistry?.snapshotKeyPressHandlers()[pinned]?.count == 1)
    // T242: the departed ScrollView's own identity is outside the arriving
    // frontier too. Scoped publication must match the full rebuild.
    let rebuiltScroll = fullRebuild.scrollPositionRegistry?.snapshot().map(\.identity).sorted()
    #expect(rebuiltScroll == [arrivingIdentity])
    #expect(
      liveRegistrations.scrollPositionRegistry?.snapshot().map(\.identity).sorted() == rebuiltScroll
    )
    #expect(
      liveRegistrations.keyHandlerRegistry?.snapshotKeyPressHandlers()[pinned]?.count
        == fullRebuild.keyHandlerRegistry?.snapshotKeyPressHandlers()[pinned]?.count
    )
  }

  @Test(".unchanged commit re-publishes nothing — registry stays byte-identical (no focus dup)")
  func unchangedCommitLeavesRegistryByteIdentical() {
    let rootIdentity = testIdentity("Root")
    let aIdentity = testIdentity("Root", "A")
    let bIdentity = testIdentity("Root", "B")
    let namespace = MatchedGeometryNamespace(0)

    let graph = ViewGraph()
    seedTwoFocusableSiblings(
      graph: graph,
      rootIdentity: rootIdentity,
      aIdentity: aIdentity,
      bIdentity: bIdentity,
      namespace: namespace
    )

    // Full publish into the live registry — the canonical state.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)

    // Commit an `.unchanged` frame: nothing was re-evaluated, so no dirty plan is
    // recorded and the publication stays at its `.unchanged` default. Committing
    // must NOT re-publish (which would append duplicate focus candidates).
    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil
    )
    graphDraft.commitRuntimeRegistrations(from: graph)

    // Oracle: a full rebuild of the same committed graph.
    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)

    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
    // No duplication: exactly the two candidates, once each.
    let candidates = liveRegistrations.defaultFocusRegistry?.snapshot().candidates ?? []
    #expect(candidates.map(\.identity) == [aIdentity, bIdentity])
  }

  @Test(".all publication skips restore when registration fingerprint is unchanged")
  func allPublicationSkipsRestoreWhenRegistrationFingerprintIsUnchanged() {
    let rootIdentity = testIdentity("Root")
    let aIdentity = testIdentity("Root", "A")
    let bIdentity = testIdentity("Root", "B")
    let namespace = MatchedGeometryNamespace(0)

    let graph = ViewGraph()
    seedTwoFocusableSiblings(
      graph: graph,
      rootIdentity: rootIdentity,
      aIdentity: aIdentity,
      bIdentity: bIdentity,
      namespace: namespace
    )

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let initialDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    initialDraft.recordDirtyEvaluationPlan(nil)
    let initialDiagnostics = initialDraft.commitRuntimeRegistrations(from: graph)
    #expect(initialDiagnostics.publication.publicationMode == "all")
    #expect(initialDiagnostics.publication.restoredNodeCount == 3)

    let secondDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    secondDraft.recordDirtyEvaluationPlan(nil)
    let secondDiagnostics = secondDraft.commitRuntimeRegistrations(from: graph)

    #expect(secondDiagnostics.publication.publicationMode == "all")
    #expect(secondDiagnostics.publication.restoredNodeCount == 0)

    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)
    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
  }

  @Test("a fresh registration target forces full publication before same-target unchanged reuse")
  func freshRegistrationTargetForcesFullPublication() {
    let rootIdentity = testIdentity("Root")
    let controlIdentity = testIdentity("Root", "Control")
    let graph = ViewGraph()

    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let controlNode = graph.beginEvaluation(identity: controlIdentity, invalidator: nil)
    ViewNodeContext.withValue(controlNode) {
      for kind in [
        RuntimeRegistrationKind.action,
        .keyHandler,
        .pointerHandler,
        .gesture,
        .command,
        .dropDestination,
      ] {
        RegistrationKindDriver.record(kind, on: controlNode, identity: controlIdentity)
      }
    }
    let control = ResolvedNode(identity: controlIdentity, kind: .view(.init("Control")))
    graph.finishEvaluation(controlNode, resolved: control, accessedStateSlots: 0)
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(identity: rootIdentity, kind: .root, children: [control]),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let firstTarget = RuntimeRegistrationSet.scratch()
    let firstDraft = ViewGraphFrameDraft(
      liveRegistrations: firstTarget,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    firstDraft.recordDirtyEvaluationPlan(nil)
    let firstDiagnostics = firstDraft.commitRuntimeRegistrations(from: graph)
    #expect(firstDiagnostics.publication.publicationMode == "all")
    expectInteractiveRegistrations(in: firstTarget, at: controlIdentity)

    // The graph and its registration fingerprint are unchanged, but the
    // publication target is a newly-created ResolveContext registry set. It
    // starts empty and therefore needs a full publication rather than the
    // same-target fingerprint-delta fast path.
    let freshTarget = RuntimeRegistrationSet.scratch()
    let freshDraft = ViewGraphFrameDraft(
      liveRegistrations: freshTarget,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let freshDiagnostics = freshDraft.commitRuntimeRegistrations(from: graph)
    #expect(freshDiagnostics.publication.publicationMode == "all")
    expectInteractiveRegistrations(in: freshTarget, at: controlIdentity)
    #expect(
      graph.debugTotalStateSnapshot().committedRuntimeRegistrationTargetIdentity
        == freshTarget.targetIdentity
    )
    #expect(
      graph.makeCheckpoint().frameCommit.committedRuntimeRegistrationTargetIdentity
        == freshTarget.targetIdentity
    )

    // Once that target has been recorded, the ordinary no-dirty-work path
    // remains unchanged and leaves its already-published registries intact.
    let sameTargetDraft = ViewGraphFrameDraft(
      liveRegistrations: freshTarget,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let sameTargetDiagnostics = sameTargetDraft.commitRuntimeRegistrations(from: graph)
    #expect(sameTargetDiagnostics.publication.publicationMode == "unchanged")
    expectInteractiveRegistrations(in: freshTarget, at: controlIdentity)
  }

  @Test("a publication violation carries plan and checkpoint context without the diagnostics flag")
  func publicationViolationCarriesContextWithoutDiagnosticsFlag() {
    // F92: the F04 scoped-restore oracle used to emit a context-free detail
    // unless SWIFTTUI_PUBLICATION_DIAGNOSTICS=1 was pre-set — a second,
    // independent opt-in. The cheap plan/checkpoint context now rides the
    // violation itself; this trips the oracle deliberately with the
    // diagnostics flag OFF and pins the attached context.
    let rootIdentity = testIdentity("Root")
    let itemIdentities = ["A", "B", "C"].map { testIdentity("Root", $0) }

    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    var children: [ResolvedNode] = []
    var itemNodes: [ViewNode] = []
    for identity in itemIdentities {
      let node = graph.beginEvaluation(identity: identity, invalidator: nil)
      node.recordActionRegistration(
        identity: identity,
        handler: { true },
        followUpInvalidationIdentity: nil
      )
      let resolvedChild = ResolvedNode(identity: identity, kind: .view(.init("Item")))
      graph.finishEvaluation(node, resolved: resolvedChild, accessedStateSlots: 0)
      children.append(resolvedChild)
      itemNodes.append(node)
    }
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(identity: rootIdentity, kind: .root, children: children),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let initialDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: false
    )
    initialDraft.recordDirtyEvaluationPlan(nil)
    _ = initialDraft.commitRuntimeRegistrations(from: graph)

    // Corrupt the live set OUTSIDE the frontier subtree: a phantom action no
    // node record carries. The scoped restore keeps it (its subtree is never
    // reset), the scratch rebuild cannot reproduce it, so the oracle fires.
    liveRegistrations.actionRegistry?.register(
      identity: testIdentity("Root", "Phantom"),
      handler: { true }
    )

    let probeEnabled = SoundnessProbeConfiguration.isEnabled
    let traceEnabled = SoundnessProbeConfiguration.isTraceEnabled
    let violationCount = SoundnessProbeConfiguration.registrationPublicationViolationCount
    let detail = SoundnessProbeConfiguration.lastViolationDetail
    let detailsByKind = SoundnessProbeConfiguration.lastViolationDetailByKind
    defer {
      SoundnessProbeConfiguration.isEnabled = probeEnabled
      SoundnessProbeConfiguration.isTraceEnabled = traceEnabled
      SoundnessProbeConfiguration.registrationPublicationViolationCount = violationCount
      SoundnessProbeConfiguration.lastViolationDetail = detail
      SoundnessProbeConfiguration.lastViolationDetailByKind = detailsByKind
    }
    SoundnessProbeConfiguration.isEnabled = true
    SoundnessProbeConfiguration.isTraceEnabled = false
    graph.frameSampling.soundnessOracles = true

    let scopedDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: false
    )
    scopedDraft.recordDirtyEvaluationPlan(
      DirtyEvaluationPlan(
        frontierNodeIDs: [itemNodes[0].viewNodeID],
        frontierIdentities: [itemIdentities[0]]
      ),
      diagnostics: DirtyEvaluationPlanDiagnostics(result: "formed", frontierRootCount: 1)
    )
    _ = scopedDraft.commitRuntimeRegistrations(from: graph)

    #expect(
      SoundnessProbeConfiguration.registrationPublicationViolationCount == violationCount + 1,
      "the corrupted live set must trip the scoped-restore oracle"
    )
    let violationDetail = SoundnessProbeConfiguration.lastViolationDetail ?? ""
    #expect(violationDetail.contains("mode=subtrees"))
    #expect(violationDetail.contains("dirty_plan=formed"))
    #expect(violationDetail.contains("ckpt=none"))
    #expect(violationDetail.contains("roots=1"))
  }

  @Test("a scoped restore into a target missing a registry does not trip the oracle")
  func sparseLiveTargetDoesNotTripPublicationOracle() {
    // The F04 oracle compares a scoped restore against a scratch full rebuild.
    // Registry members are OPTIONAL: a host installs the registries it needs,
    // and a bare `ResolveContext` — every `DefaultRenderer` stress render —
    // installs none. An unconditional fifteen-member scratch therefore
    // reported every registration of every ABSENT registry as
    // `live=0 rebuilt=1` with no scoped restore at fault: publishing into a
    // registry the target does not have is a no-op by construction, so there
    // is nothing a scoped restore can get wrong there. That artifact was 995
    // of the runtime lane's quarantined `registration-publication` residual.
    // The scratch now mirrors the target's membership.
    let rootIdentity = testIdentity("Root")
    let itemIdentities = ["A", "B", "C"].map { testIdentity("Root", $0) }

    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    var children: [ResolvedNode] = []
    var itemNodes: [ViewNode] = []
    for identity in itemIdentities {
      let node = graph.beginEvaluation(identity: identity, invalidator: nil)
      node.recordActionRegistration(
        identity: identity,
        handler: { true },
        followUpInvalidationIdentity: nil
      )
      let resolvedChild = ResolvedNode(identity: identity, kind: .view(.init("Item")))
      graph.finishEvaluation(node, resolved: resolvedChild, accessedStateSlots: 0)
      children.append(resolvedChild)
      itemNodes.append(node)
    }
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(identity: rootIdentity, kind: .root, children: children),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    // A target with no action registry at all, while every node record carries
    // an action registration.
    let sparseRegistrations = RuntimeRegistrationSet(
      lifecycleRegistry: LifecycleRegistry()
    )
    #expect(sparseRegistrations.allRegistries.count == 1)
    #expect(
      RuntimeRegistrationSet.scratch(mirroringMembershipOf: sparseRegistrations)
        .allRegistries.count == 1,
      "the mirrored scratch must carry exactly the target's member shape"
    )
    #expect(RuntimeRegistrationSet.scratch().allRegistries.count > 1)

    let initialDraft = ViewGraphFrameDraft(
      liveRegistrations: sparseRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: false
    )
    initialDraft.recordDirtyEvaluationPlan(nil)
    _ = initialDraft.commitRuntimeRegistrations(from: graph)

    let probeEnabled = SoundnessProbeConfiguration.isEnabled
    let traceEnabled = SoundnessProbeConfiguration.isTraceEnabled
    let violationCount = SoundnessProbeConfiguration.registrationPublicationViolationCount
    let detail = SoundnessProbeConfiguration.lastViolationDetail
    let detailsByKind = SoundnessProbeConfiguration.lastViolationDetailByKind
    defer {
      SoundnessProbeConfiguration.isEnabled = probeEnabled
      SoundnessProbeConfiguration.isTraceEnabled = traceEnabled
      SoundnessProbeConfiguration.registrationPublicationViolationCount = violationCount
      SoundnessProbeConfiguration.lastViolationDetail = detail
      SoundnessProbeConfiguration.lastViolationDetailByKind = detailsByKind
    }
    SoundnessProbeConfiguration.isEnabled = true
    SoundnessProbeConfiguration.isTraceEnabled = false
    graph.frameSampling.soundnessOracles = true

    let scopedDraft = ViewGraphFrameDraft(
      liveRegistrations: sparseRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: false
    )
    scopedDraft.recordDirtyEvaluationPlan(
      DirtyEvaluationPlan(
        frontierNodeIDs: [itemNodes[0].viewNodeID],
        frontierIdentities: [itemIdentities[0]]
      ),
      diagnostics: DirtyEvaluationPlanDiagnostics(result: "formed", frontierRootCount: 1)
    )
    _ = scopedDraft.commitRuntimeRegistrations(from: graph)

    #expect(
      SoundnessProbeConfiguration.registrationPublicationViolationCount == violationCount,
      """
      a registry the target does not have cannot carry a publication \
      divergence: \(SoundnessProbeConfiguration.lastViolationDetail ?? "-")
      """
    )
  }

  @Test("in-place action refresh escalates a plan-less commit's publication")
  func inPlaceActionRefreshEscalatesPlanlessCommitPublication() {
    let rootIdentity = testIdentity("Root")
    let itemIdentity = testIdentity("Root", "Item")

    // Seed: one node holding an action registration — the toolbar strip item
    // shape (`<strip>/base/content/Layout[i]`).
    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let itemNode = graph.beginEvaluation(identity: itemIdentity, invalidator: nil)
    itemNode.recordActionRegistration(
      identity: itemIdentity,
      handler: { true },
      followUpInvalidationIdentity: nil
    )
    graph.finishEvaluation(
      itemNode,
      resolved: ResolvedNode(identity: itemIdentity, kind: .view(.init("Item"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [ResolvedNode(identity: itemIdentity, kind: .view(.init("Item")))]
      ),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    // Frame 1: full publish; the commit records the registration fingerprint.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let initialDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil
    )
    initialDraft.recordDirtyEvaluationPlan(nil)
    initialDraft.commitRuntimeRegistrations(from: graph)

    // Between commits: the reused toolbar strip re-captures the item's action
    // in place (late-preference reconciliation). The refresh restores only a
    // frame-scoped resolve-context registry, so the refreshed record reaches
    // the persistent live registry solely through the next commit's
    // publication.
    let contextRegistry = ActionRegistry()
    var refreshedHandlerRan = false
    graph.refreshActionRegistration(
      identity: itemIdentity,
      handler: {
        refreshedHandlerRan = true
        return true
      },
      followUpInvalidationIdentity: nil,
      in: contextRegistry
    )

    // Frame 2: nothing re-evaluated — no dirty plan is recorded. The queued
    // refresh root must escalate the publication from `.unchanged` to a
    // narrow `.subtrees`, so (a) the refreshed record reaches the live
    // registry, and (b) the `.unchanged` commit's byte-stable-fingerprint
    // premise (the F63 DEBUG oracle at
    // `recordCommittedRuntimeRegistrationFingerprintForUnchangedFrame`)
    // stays true — pre-fix this commit trapped there (the gallery
    // todo-delete crash).
    let planlessDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let diagnostics = planlessDraft.commitRuntimeRegistrations(from: graph)
    #expect(diagnostics.publication.publicationMode == "subtrees")

    // The refreshed handler reached BOTH registries: the frame-scoped one the
    // refresh restored directly, and the live one via the escalated commit.
    #expect(contextRegistry.dispatch(identity: itemIdentity))
    #expect(refreshedHandlerRan)
    refreshedHandlerRan = false
    #expect(liveRegistrations.actionRegistry?.dispatch(identity: itemIdentity) == true)
    #expect(refreshedHandlerRan)

    // A follow-up plan-less commit with no interleaved refresh stays
    // `.unchanged` — and must not trap the oracle.
    let unchangedDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let unchangedDiagnostics = unchangedDraft.commitRuntimeRegistrations(from: graph)
    #expect(unchangedDiagnostics.publication.publicationMode == "unchanged")
  }

  @Test("layout-realized re-install escalates a plan-less commit's publication")
  func layoutRealizedReinstallEscalatesPlanlessCommitPublication() {
    let rootIdentity = testIdentity("Root")
    let boundaryIdentity = testIdentity("Root", "Reader")
    let contentIdentity = testIdentity("Root", "Reader", "content")

    // Seed: a layout-realized boundary (the GeometryReader shape) whose
    // realized content holds an action registration.
    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let boundaryNode = graph.beginEvaluation(identity: boundaryIdentity, invalidator: nil)
    let contentNode = graph.beginEvaluation(identity: contentIdentity, invalidator: nil)
    contentNode.recordActionRegistration(
      identity: contentIdentity,
      handler: { true },
      followUpInvalidationIdentity: nil
    )
    let resolvedContent = ResolvedNode(identity: contentIdentity, kind: .view(.init("Content")))
    graph.finishEvaluation(
      contentNode,
      resolved: resolvedContent,
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      boundaryNode,
      resolved: ResolvedNode(
        identity: boundaryIdentity,
        kind: .view(.geometryReader),
        children: [resolvedContent]
      ),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(
            identity: boundaryIdentity,
            kind: .view(.geometryReader),
            children: [resolvedContent]
          )
        ]
      ),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    // Frame 1: full publish; the commit records the registration fingerprint.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let initialDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil
    )
    initialDraft.recordDirtyEvaluationPlan(nil)
    initialDraft.commitRuntimeRegistrations(from: graph)

    // Between commits: layout re-realizes the boundary content (a terminal
    // resize changes the proposal, so the per-pass realization cache misses).
    // The realize re-resolves the content — re-recording its registrations —
    // and installs the realized children on the graph.
    var refreshedHandlerRan = false
    let reRealizedContent = graph.beginEvaluation(
      identity: contentIdentity,
      invalidator: nil
    )
    reRealizedContent.recordActionRegistration(
      identity: contentIdentity,
      handler: {
        refreshedHandlerRan = true
        return true
      },
      followUpInvalidationIdentity: nil
    )
    graph.finishEvaluation(
      reRealizedContent,
      resolved: resolvedContent,
      accessedStateSlots: 0
    )
    graph.installLayoutRealizedChildren(
      for: boundaryIdentity,
      children: [resolvedContent]
    )

    // Frame 2: nothing re-evaluated — no dirty plan is recorded. The queued
    // boundary root must escalate the publication from `.unchanged` to a
    // narrow `.subtrees`, so (a) the re-realized content's registrations
    // reach the live registry, and (b) the `.unchanged` commit's
    // byte-stable-fingerprint premise (the F63 DEBUG oracle at
    // `recordCommittedRuntimeRegistrationFingerprintForUnchangedFrame`)
    // stays true — pre-fix this commit trapped there (the gallery Life-tab
    // resize crash).
    let planlessDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let diagnostics = planlessDraft.commitRuntimeRegistrations(from: graph)
    #expect(diagnostics.publication.publicationMode == "subtrees")

    // The refreshed handler reached the live registry via the escalated commit.
    #expect(liveRegistrations.actionRegistry?.dispatch(identity: contentIdentity) == true)
    #expect(refreshedHandlerRan)

    // A follow-up plan-less commit with no interleaved re-realization stays
    // `.unchanged` — and must not trap the oracle.
    let unchangedDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let unchangedDiagnostics = unchangedDraft.commitRuntimeRegistrations(from: graph)
    #expect(unchangedDiagnostics.publication.publicationMode == "unchanged")
  }

  @Test(".all publication scopes restore to changed registration subtrees")
  func allPublicationScopesRestoreToChangedRegistrationSubtrees() {
    let rootIdentity = testIdentity("Root")
    let aIdentity = testIdentity("Root", "A")
    let bIdentity = testIdentity("Root", "B")
    let namespace = MatchedGeometryNamespace(0)

    let graph = ViewGraph()
    seedTwoFocusableSiblings(
      graph: graph,
      rootIdentity: rootIdentity,
      aIdentity: aIdentity,
      bIdentity: bIdentity,
      namespace: namespace
    )

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let initialDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    initialDraft.recordDirtyEvaluationPlan(nil)
    _ = initialDraft.commitRuntimeRegistrations(from: graph)

    graph.beginFrame()
    let aNode = graph.beginEvaluation(identity: aIdentity, invalidator: nil)
    recordFocus(on: aNode, identity: aIdentity, namespace: namespace)
    graph.finishEvaluation(
      aNode,
      resolved: ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let rootFrameDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    rootFrameDraft.recordDirtyEvaluationPlan(nil)
    let diagnostics = rootFrameDraft.commitRuntimeRegistrations(from: graph)

    #expect(diagnostics.publication.publicationMode == "all")
    #expect(diagnostics.publication.restoredNodeCount == 1)

    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)
    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
    let candidates = liveRegistrations.defaultFocusRegistry?.snapshot().candidates ?? []
    #expect(candidates.map(\.identity) == [aIdentity, bIdentity])
  }

  @Test(".all diffed publication is full-rebuild equivalent across registry families")
  func allPublicationDiffMatchesFullRebuildAcrossRegistryFamilies() {
    let rootIdentity = testIdentity("Root")
    let aIdentity = testIdentity("Root", "A")
    let bIdentity = testIdentity("Root", "B")
    let namespace = MatchedGeometryNamespace(0)
    let probe = RuntimeRegistrationProbeSink()

    let graph = ViewGraph()
    seedTwoBroadRegistrationSiblings(
      graph: graph,
      rootIdentity: rootIdentity,
      aIdentity: aIdentity,
      aMarker: "a0",
      bIdentity: bIdentity,
      bMarker: "b0",
      namespace: namespace,
      probe: probe
    )

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let initialDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    initialDraft.recordDirtyEvaluationPlan(nil)
    _ = initialDraft.commitRuntimeRegistrations(from: graph)

    graph.beginFrame()
    let aNode = graph.beginEvaluation(identity: aIdentity, invalidator: nil)
    recordBroadRegistrations(
      on: aNode,
      identity: aIdentity,
      marker: "a1",
      namespace: namespace,
      probe: probe
    )
    graph.finishEvaluation(
      aNode,
      resolved: ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let rootFrameDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    rootFrameDraft.recordDirtyEvaluationPlan(nil)
    let diagnostics = rootFrameDraft.commitRuntimeRegistrations(from: graph)

    #expect(diagnostics.publication.publicationMode == "all")
    #expect(diagnostics.publication.restoredNodeCount == 1)

    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)

    assertBroadRegistriesMatch(
      liveRegistrations,
      fullRebuild,
      identities: [aIdentity, bIdentity],
      changedIdentity: aIdentity,
      namespace: namespace,
      probe: probe
    )
  }

  // MARK: - Generative property: scoped restore == full rebuild over a shape space

  /// Generative reconciliation harness. The hand-written tests above pin one
  /// fixed two-sibling shape with sibling A invalidated; the dropped-handler
  /// "strand" class instead hides at *some* sibling count / *some* invalidated
  /// position, behind *some* framework seam, and on *some* publication path. This
  /// deterministically enumerates a `(kind, siblingCount, changedIndex,
  /// publication)` product and asserts the universal property — a scoped
  /// `.subtrees`, root-rooted `.subtrees` (fingerprint-delta body), or diffed
  /// `.all` restore must equal a full rebuild across all 15
  /// registry families
  /// (``assertBroadRegistriesMatch``) — for every shape. No RNG: the shapes are
  /// enumerated, so a failure is reproducible by its `SeamCase` argument.
  @Test(
    "scoped restore equals full rebuild across all registries for generated seam cases",
    arguments: RuntimeRegistrationRestoreScopingTests.generatedSeamCases
  )
  func scopedRestoreEqualsFullRebuildAcrossGeneratedSeamCases(_ seamCase: SeamCase) {
    let shape = seamCase.shape
    let rootIdentity = testIdentity("Root")
    let namespace = MatchedGeometryNamespace(0)
    let probe = RuntimeRegistrationProbeSink()

    let siblings = shape.siblings(rootIdentity: rootIdentity)

    let graph = ViewGraph()
    seedBroadRegistrationShape(
      graph: graph,
      rootIdentity: rootIdentity,
      shape: shape,
      siblings: siblings,
      namespace: namespace,
      probe: probe
    )

    // Frame 1: full publish into the live registry — the canonical order.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let initialDraft = ViewGraphFrameDraft(liveRegistrations: liveRegistrations, checkpoint: nil)
    initialDraft.recordDirtyEvaluationPlan(nil)
    _ = initialDraft.commitRuntimeRegistrations(from: graph)

    // Frame 2: narrowly re-evaluate ONLY the changed sibling -> scoped restore.
    let changed = siblings[shape.changedIndex]
    graph.beginFrame()
    reEvaluateBroadRegistrationSibling(
      changed,
      in: graph,
      shape: shape,
      namespace: namespace,
      probe: probe
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let rootFrameDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil
    )
    seamCase.publication.record(
      on: rootFrameDraft,
      graph: graph,
      rootIdentity: rootIdentity,
      changedIdentity: changed.identity
    )
    _ = rootFrameDraft.commitRuntimeRegistrations(from: graph)

    // Oracle: a full rebuild of the same committed graph.
    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)

    assertBroadRegistriesMatch(
      liveRegistrations,
      fullRebuild,
      identities: shape.registrationIdentities(for: siblings),
      changedIdentity: changed.identity,
      namespace: namespace,
      probe: probe
    )
  }

  @Test("a graph-root-rooted publication escalates to a full registration rebuild")
  func rootRootedPublicationEscalatesToFullRebuild() {
    // The portal host wraps the authored tree in a DIFFERENT identity space
    // (`__TerminalUIPortalHost/<root>` vs `<root>/...`), so a publication
    // whose frontier collapsed to the graph root cannot be scoped by identity
    // prefix: capture-island registrations that interaction history removed
    // from the live registry are unreachable by both the ViewNode walk (the
    // capture seam) and the identity-prefix island arm (no shared prefix) —
    // dead controls until the next full publication (the gallery's
    // "scroll-control actions after a tab revisit" report). Root-rooted
    // covers route onto the fingerprint-delta body; with NO committed
    // fingerprint to diff against (this graph never committed through a
    // draft), that body must fall back to the full reset-and-rebuild path
    // and heal the divergence.
    let portalIdentity = testIdentity("__TestPortalHost", "Root")
    let rootIdentity = testIdentity("Root")
    let islandIdentity = testIdentity("Root", "Island")

    let graph = ViewGraph()
    graph.beginFrame()
    let portalNode = graph.beginEvaluation(identity: portalIdentity, invalidator: nil)
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    // Capture-hosted island: evaluated during the frame but committed in no
    // children array — anchored through its evaluation host only.
    let islandNode = graph.beginEvaluation(identity: islandIdentity, invalidator: nil)
    ViewNodeContext.withValue(islandNode) {
      islandNode.recordActionRegistration(
        identity: islandIdentity,
        handler: { true },
        followUpInvalidationIdentity: nil
      )
    }
    graph.finishEvaluation(
      islandNode,
      resolved: ResolvedNode(identity: islandIdentity, kind: .view(.init("Island"))),
      accessedStateSlots: 0
    )
    // Production anchors a capture-hosted island to its declaring host; see
    // ``anchorSeededIsland(_:hostedBy:in:)``. Without it the island lands with
    // no lifetime anchor and the finalize-barrier census reports this fixture
    // as an unreachable stored node.
    anchorSeededIsland(islandNode, hostedBy: rootNode, in: graph)
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(identity: rootIdentity, kind: .view(.init("Root"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      portalNode,
      resolved: ResolvedNode(
        identity: portalIdentity,
        kind: .root,
        children: [ResolvedNode(identity: rootIdentity, kind: .view(.init("Root")))]
      ),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: portalIdentity)
    _ = graph.finalizeFrame(rootIdentity: portalIdentity, resolved: resolved, placed: nil)

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)
    #expect(liveRegistrations.actionRegistry?.hasHandler(identity: islandIdentity) == true)

    // Interaction history diverges the live registry: a narrow frame's reset
    // removed the island's action without a matching restore.
    liveRegistrations.actionRegistry?.removeSubtrees(rootedAt: [islandIdentity])
    #expect(liveRegistrations.actionRegistry?.hasHandler(identity: islandIdentity) == false)

    // A publication whose frontier is the GRAPH ROOT must heal the divergence.
    let draft = ViewGraphFrameDraft(liveRegistrations: liveRegistrations, checkpoint: nil)
    let portalNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[portalIdentity]!
    draft.recordDirtyEvaluationPlan(
      .init(frontierNodeIDs: [portalNodeID], frontierIdentities: [portalIdentity])
    )
    _ = draft.commitRuntimeRegistrations(from: graph)

    #expect(
      liveRegistrations.actionRegistry?.hasHandler(identity: islandIdentity) == true,
      "a graph-root-rooted publication left the capture-island action dead"
    )
    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)
    #expect(
      liveRegistrations.publicationOracleFingerprint()
        == fullRebuild.publicationOracleFingerprint()
    )
  }

  @Test("subtree cover threshold probe dedups overlap and stops at the cap")
  func subtreeCoverProbeDedupsOverlapAndStopsAtCap() {
    // Root → A(A1, A2, A3), B(B1) — 7 live nodes.
    let rootIdentity = testIdentity("Root")
    let aIdentity = testIdentity("Root", "A")
    let aChildIdentities = (1...3).map { testIdentity("Root", "A", "A\($0)") }
    let bIdentity = testIdentity("Root", "B")
    let bChildIdentity = testIdentity("Root", "B", "B1")

    let graph = ViewGraph()
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let aNode = graph.beginEvaluation(identity: aIdentity, invalidator: nil)
    for childIdentity in aChildIdentities {
      let child = graph.beginEvaluation(identity: childIdentity, invalidator: nil)
      graph.finishEvaluation(
        child,
        resolved: ResolvedNode(identity: childIdentity, kind: .view(.init("Leaf"))),
        accessedStateSlots: 0
      )
    }
    graph.finishEvaluation(
      aNode,
      resolved: ResolvedNode(
        identity: aIdentity,
        kind: .view(.init("A")),
        children: aChildIdentities.map { ResolvedNode(identity: $0, kind: .view(.init("Leaf"))) }
      ),
      accessedStateSlots: 0
    )
    let bNode = graph.beginEvaluation(identity: bIdentity, invalidator: nil)
    let bChild = graph.beginEvaluation(identity: bChildIdentity, invalidator: nil)
    graph.finishEvaluation(
      bChild,
      resolved: ResolvedNode(identity: bChildIdentity, kind: .view(.init("Leaf"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      bNode,
      resolved: ResolvedNode(
        identity: bIdentity,
        kind: .view(.init("B")),
        children: [ResolvedNode(identity: bChildIdentity, kind: .view(.init("Leaf")))]
      ),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
          ResolvedNode(identity: bIdentity, kind: .view(.init("B"))),
        ]
      ),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    #expect(graph.runtimeRegistrationSubtreeCoverReaches(4, rootedAt: [aIdentity]))
    #expect(!graph.runtimeRegistrationSubtreeCoverReaches(5, rootedAt: [aIdentity]))
    // Overlapping roots must not double-count: A1 is inside A's cover.
    #expect(
      !graph.runtimeRegistrationSubtreeCoverReaches(
        5,
        rootedAt: [aIdentity, aChildIdentities[0]]
      )
    )
    #expect(graph.runtimeRegistrationSubtreeCoverReaches(6, rootedAt: [aIdentity, bIdentity]))
    #expect(!graph.runtimeRegistrationSubtreeCoverReaches(7, rootedAt: [aIdentity, bIdentity]))
    // A zero threshold is vacuously reached; a positive one needs live roots.
    #expect(graph.runtimeRegistrationSubtreeCoverReaches(0, rootedAt: []))
    #expect(!graph.runtimeRegistrationSubtreeCoverReaches(1, rootedAt: []))
  }

  @Test("a wide-cover subtrees publication stays byte-identical to a full rebuild")
  func wideCoverSubtreesPublicationMatchesFullRebuild() {
    // A frontier covering most of the live tree escalates to the
    // fingerprint-delta publication (the `.all`-frame body) instead of the
    // per-node scoped restore — the wide-cover commit must stay
    // byte-identical to a full rebuild, including focus-list order.
    let rootIdentity = testIdentity("Root")
    let aIdentity = testIdentity("Root", "A")
    let bIdentity = testIdentity("Root", "B")
    let namespace = MatchedGeometryNamespace(0)

    let graph = ViewGraph()
    seedTwoFocusableSiblings(
      graph: graph,
      rootIdentity: rootIdentity,
      aIdentity: aIdentity,
      bIdentity: bIdentity,
      namespace: namespace
    )

    // Frame 1: an `.all` draft commit publishes the live registry AND records
    // the committed fingerprint the delta path diffs against.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let seedDraft = ViewGraphFrameDraft(liveRegistrations: liveRegistrations, checkpoint: nil)
    seedDraft.recordDirtyEvaluationPlan(nil)
    _ = seedDraft.commitRuntimeRegistrations(from: graph)

    // Frame 2: narrowly re-evaluate ONLY subtree A, then publish with a WIDE
    // frontier [A, B] — 2 of 3 live nodes, past the half-tree threshold.
    graph.beginFrame()
    let aNode = graph.beginEvaluation(identity: aIdentity, invalidator: nil)
    recordFocus(on: aNode, identity: aIdentity, namespace: namespace)
    graph.finishEvaluation(
      aNode,
      resolved: ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil
    )
    let nodeIDByIdentity = graph.debugTotalStateSnapshot().nodeIDByIdentity
    graphDraft.recordDirtyEvaluationPlan(
      .init(
        frontierNodeIDs: [nodeIDByIdentity[aIdentity]!, nodeIDByIdentity[bIdentity]!],
        frontierIdentities: [aIdentity, bIdentity]
      )
    )
    _ = graphDraft.commitRuntimeRegistrations(from: graph)

    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)
    #expect(
      liveRegistrations.publicationOracleFingerprint()
        == fullRebuild.publicationOracleFingerprint()
    )
    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
  }

  @Test("a root-rooted subtrees publication takes the fingerprint-delta body")
  func rootRootedSubtreesPublicationTakesFingerprintDeltaBody() {
    // With a committed fingerprint to diff against, a frontier that covers
    // the graph root routes onto the fingerprint-delta body instead of the
    // full reset-and-rebuild: F08's focus/press dirty frontier includes the
    // graph root on every interaction frame (the root node is a dirty focus
    // reader's nearest evaluator ancestor), so an unconditional full rebuild
    // is O(live) commit per interaction frame — the sheet-scenario
    // regression that held the 2026-07-03 reland. The commit must restore
    // only the changed entries and stay byte-identical to a full rebuild.
    let rootIdentity = testIdentity("Root")
    let aIdentity = testIdentity("Root", "A")
    let bIdentity = testIdentity("Root", "B")
    let namespace = MatchedGeometryNamespace(0)

    let graph = ViewGraph()
    seedTwoFocusableSiblings(
      graph: graph,
      rootIdentity: rootIdentity,
      aIdentity: aIdentity,
      bIdentity: bIdentity,
      namespace: namespace
    )

    // Frame 1: an `.all` draft commit publishes the live registry AND records
    // the committed fingerprint the delta path diffs against.
    let liveRegistrations = RuntimeRegistrationSet.scratch()
    let seedDraft = ViewGraphFrameDraft(liveRegistrations: liveRegistrations, checkpoint: nil)
    seedDraft.recordDirtyEvaluationPlan(nil)
    _ = seedDraft.commitRuntimeRegistrations(from: graph)

    // Frame 2: narrowly re-evaluate ONLY subtree A, then publish with the
    // frontier collapsed to the GRAPH ROOT.
    graph.beginFrame()
    let aNode = graph.beginEvaluation(identity: aIdentity, invalidator: nil)
    recordFocus(on: aNode, identity: aIdentity, namespace: namespace)
    graph.finishEvaluation(
      aNode,
      resolved: ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil,
      publicationDiagnosticsEnabled: true
    )
    let nodeIDByIdentity = graph.debugTotalStateSnapshot().nodeIDByIdentity
    graphDraft.recordDirtyEvaluationPlan(
      .init(
        frontierNodeIDs: [nodeIDByIdentity[rootIdentity]!],
        frontierIdentities: [rootIdentity]
      )
    )
    let diagnostics = graphDraft.commitRuntimeRegistrations(from: graph)

    // The delta body restored only A's changed entry — not the live tree the
    // frontier covers structurally (the pre-fix full rebuild reported the
    // whole live node count here).
    #expect(diagnostics.publication.publicationMode == "subtrees")
    #expect(diagnostics.publication.restoredNodeCount == 1)

    let fullRebuild = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: fullRebuild)
    #expect(
      liveRegistrations.publicationOracleFingerprint()
        == fullRebuild.publicationOracleFingerprint()
    )
    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
  }

  @Test("structured lifecycle teardown preserves path-colliding sibling component")
  func structuredLifecycleTeardownPreservesPathCollidingSiblingComponent() {
    let preservedIdentity = Identity(components: ["Root", "A/B"])
    let removedRoot = Identity(components: ["Root", "A"])
    let removedIdentity = Identity(components: ["Root", "A", "B"])
    let registry = LifecycleRegistry()

    _ = ViewNodeContext.withCurrentValue(
      ViewNode(viewNodeID: ViewNodeID(rawValue: 1), identity: preservedIdentity)
    ) {
      registry.registerAppear(identity: preservedIdentity, ordinal: 0) {}
    }
    _ = ViewNodeContext.withCurrentValue(
      ViewNode(viewNodeID: ViewNodeID(rawValue: 2), identity: removedIdentity)
    ) {
      registry.registerAppear(identity: removedIdentity, ordinal: 0) {}
    }

    #expect(registry.snapshot().appearRegistrations.count == 2)

    registry.removeSubtrees(rootedAt: [removedRoot])

    let identities = Set(registry.snapshot().appearRegistrations.values.map(\.identity))
    #expect(identities == [preservedIdentity])
  }

  @Test("structured preference teardown preserves path-colliding sibling component")
  func structuredPreferenceTeardownPreservesPathCollidingSiblingComponent() {
    let preservedIdentity = Identity(components: ["Root", "A/B"])
    let removedRoot = Identity(components: ["Root", "A"])
    let removedIdentity = Identity(components: ["Root", "A", "B"])
    let registry = PreferenceObservationRegistry()

    ViewNodeContext.withCurrentValue(
      ViewNode(viewNodeID: ViewNodeID(rawValue: 1), identity: preservedIdentity)
    ) {
      registry.register(
        identity: preservedIdentity,
        key: RuntimeRegistrationPathCollisionPreferenceKey.self,
        value: 1
      ) { _ in }
    }
    ViewNodeContext.withCurrentValue(
      ViewNode(viewNodeID: ViewNodeID(rawValue: 2), identity: removedIdentity)
    ) {
      registry.register(
        identity: removedIdentity,
        key: RuntimeRegistrationPathCollisionPreferenceKey.self,
        value: 2
      ) { _ in }
    }

    #expect(Set(registry.snapshot().map(\.handlerID)).count == 1)
    #expect(registry.snapshot().count == 2)

    registry.removeSubtrees(rootedAt: [removedRoot])

    let identities = Set(registry.snapshot().map(\.identity))
    #expect(identities == [preservedIdentity])
  }

  @Test("structured focus binding keys isolate path-colliding binding IDs")
  func structuredFocusBindingKeysIsolatePathCollidingBindingIDs() {
    let preservedIdentity = Identity(components: ["Root", "A/B"])
    let removedRoot = Identity(components: ["Root", "A"])
    let removedIdentity = Identity(components: ["Root", "A", "B"])
    let registry = FocusBindingRegistry()

    registry.register(
      identity: preservedIdentity,
      bindingKey: FocusBindingKey(
        owner: StateOwnerHandle(
          graphScope: StateGraphScopeID(rawValue: 1),
          ownerNodeID: ViewNodeID(rawValue: 1)
        ),
        suffix: .stateSlot(ordinal: 0)
      ),
      hasPendingRequest: false,
      isSelected: true,
      applyRuntimeFocus: { _ in false }
    )
    registry.register(
      identity: removedIdentity,
      bindingKey: FocusBindingKey(
        owner: StateOwnerHandle(
          graphScope: StateGraphScopeID(rawValue: 1),
          ownerNodeID: ViewNodeID(rawValue: 2)
        ),
        suffix: .stateSlot(ordinal: 0)
      ),
      hasPendingRequest: true,
      isSelected: false,
      applyRuntimeFocus: { _ in false }
    )

    #expect(Set(registry.snapshot().map(\.bindingKey)).count == 2)
    #expect(
      registry.desiredFocusRequest(allowedIdentities: [preservedIdentity]) == .clear
    )

    registry.removeSubtrees(rootedAt: [removedRoot])

    #expect(registry.snapshot().map(\.identity) == [preservedIdentity])
    #expect(
      registry.desiredFocusRequest(allowedIdentities: [preservedIdentity]) == .none
    )
  }

  @MainActor
  private func seedTwoFocusableSiblings(
    graph: ViewGraph,
    rootIdentity: Identity,
    aIdentity: Identity,
    bIdentity: Identity,
    namespace: MatchedGeometryNamespace
  ) {
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let aNode = graph.beginEvaluation(identity: aIdentity, invalidator: nil)
    recordFocus(on: aNode, identity: aIdentity, namespace: namespace)
    graph.finishEvaluation(
      aNode,
      resolved: ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
      accessedStateSlots: 0
    )
    let bNode = graph.beginEvaluation(identity: bIdentity, invalidator: nil)
    recordFocus(on: bNode, identity: bIdentity, namespace: namespace)
    graph.finishEvaluation(
      bNode,
      resolved: ResolvedNode(identity: bIdentity, kind: .view(.init("B"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
          ResolvedNode(identity: bIdentity, kind: .view(.init("B"))),
        ]
      ),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)
  }

  @MainActor
  private func recordFocus(
    on node: ViewNode,
    identity: Identity,
    namespace: MatchedGeometryNamespace
  ) {
    node.recordDefaultFocus(
      DefaultFocusCandidateRegistrationSnapshot(namespace: namespace, identity: identity)
    )
    node.recordFocusBindingRegistration(
      FocusBindingRegistrationSnapshot(
        identity: identity,
        bindingKey: .init(owner: nil, suffix: .navigator(identity)),
        hasPendingRequest: false,
        isSelected: false,
        applyRuntimeFocus: { _ in false }
      )
    )
  }

  @MainActor
  private func recordFocusedValues(
    on node: ViewNode,
    identity: Identity
  ) {
    node.recordFocusedValuesRegistration(
      FocusedValuesRegistrationSnapshot(
        identity: identity,
        descendantIdentities: [identity],
        values: FocusedValues()
      )
    )
  }

  @MainActor
  private func seedTwoBroadRegistrationSiblings(
    graph: ViewGraph,
    rootIdentity: Identity,
    aIdentity: Identity,
    aMarker: String,
    bIdentity: Identity,
    bMarker: String,
    namespace: MatchedGeometryNamespace,
    probe: RuntimeRegistrationProbeSink
  ) {
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let aNode = graph.beginEvaluation(identity: aIdentity, invalidator: nil)
    recordBroadRegistrations(
      on: aNode,
      identity: aIdentity,
      marker: aMarker,
      namespace: namespace,
      probe: probe
    )
    graph.finishEvaluation(
      aNode,
      resolved: ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
      accessedStateSlots: 0
    )
    let bNode = graph.beginEvaluation(identity: bIdentity, invalidator: nil)
    recordBroadRegistrations(
      on: bNode,
      identity: bIdentity,
      marker: bMarker,
      namespace: namespace,
      probe: probe
    )
    graph.finishEvaluation(
      bNode,
      resolved: ResolvedNode(identity: bIdentity, kind: .view(.init("B"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: aIdentity, kind: .view(.init("A"))),
          ResolvedNode(identity: bIdentity, kind: .view(.init("B"))),
        ]
      ),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)
  }

  /// A generated tree shape: `siblingCount` broadly-registered siblings, an
  /// optional framework seam around/under them, and the sibling at
  /// `changedIndex` invalidated on frame 2.
  struct SeamShape: CustomStringConvertible, Sendable {
    let kind: SeamKind
    let siblingCount: Int
    let changedIndex: Int

    var description: String {
      "\(kind),siblings=\(siblingCount),changed=\(changedIndex)"
    }

    func siblings(rootIdentity: Identity) -> [SeamSibling] {
      (0..<siblingCount).map { index in
        SeamSibling(
          identity: rootIdentity.child(.init(rawValue: "S\(index)")),
          label: "S\(index)",
          marker: "s\(index)-0"
        )
      }
    }

    func registrationIdentities(for siblings: [SeamSibling]) -> [Identity] {
      siblings.flatMap { sibling in
        var identities = [sibling.identity]
        if let islandIdentity = kind.islandIdentity(for: sibling) {
          identities.append(islandIdentity)
        }
        return identities
      }
    }
  }

  struct SeamCase: CustomStringConvertible, Sendable {
    let shape: SeamShape
    let publication: SeamPublication

    var description: String {
      "\(shape),publication=\(publication)"
    }
  }

  enum SeamPublication: String, CaseIterable, CustomStringConvertible, Sendable {
    case diffedAll
    case subtreeFrontier
    // A `.subtrees` frontier collapsed to the graph root — routed onto the
    // fingerprint-delta body (the identity-prefix scoped restore diverges at
    // the portal-host seam for such covers; see
    // `runtimeRegistrationRootsRequireFullPublication`).
    case rootRootedFrontier

    var description: String { rawValue }

    @MainActor
    func record(
      on draft: ViewGraphFrameDraft,
      graph: ViewGraph,
      rootIdentity: Identity,
      changedIdentity: Identity
    ) {
      switch self {
      case .diffedAll:
        draft.recordDirtyEvaluationPlan(nil)
      case .subtreeFrontier:
        let changedNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[changedIdentity]!
        draft.recordDirtyEvaluationPlan(
          .init(
            frontierNodeIDs: [changedNodeID],
            frontierIdentities: [changedIdentity]
          )
        )
      case .rootRootedFrontier:
        let rootNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[rootIdentity]!
        draft.recordDirtyEvaluationPlan(
          .init(
            frontierNodeIDs: [rootNodeID],
            frontierIdentities: [rootIdentity]
          )
        )
      }
    }
  }

  enum SeamKind: String, CaseIterable, CustomStringConvertible, Sendable {
    case flat
    case groupSplice
    case forEachSplice
    case portalIsland
    case overlayIsland
    case lazyTabIsland
    case sheetCapturedIsland
    case lazyViewportIsland
    case identityRerootIsland

    var description: String { rawValue }

    var wrapperLabel: String? {
      switch self {
      case .groupSplice:
        "GroupSplice"
      case .forEachSplice:
        "ForEachSplice"
      case .flat, .portalIsland, .overlayIsland, .lazyTabIsland, .sheetCapturedIsland,
        .lazyViewportIsland, .identityRerootIsland:
        nil
      }
    }

    var islandLabel: String? {
      switch self {
      case .portalIsland:
        "PortalIsland"
      case .overlayIsland:
        "OverlayIsland"
      case .lazyTabIsland:
        "LazyTabIsland"
      case .sheetCapturedIsland:
        "SheetCapturedIsland"
      case .lazyViewportIsland:
        "LazyViewportIsland"
      case .identityRerootIsland:
        "IdentityRerootIsland"
      case .flat, .groupSplice, .forEachSplice:
        nil
      }
    }

    func islandIdentity(for sibling: SeamSibling) -> Identity? {
      islandLabel.map { sibling.identity.child(.init(rawValue: $0)) }
    }
  }

  struct SeamSibling {
    let identity: Identity
    let label: String
    let marker: String
  }

  /// Deterministic enumeration of the shape space: every
  /// `(kind, count, changedIndex, publication)` tuple for 2...4 siblings.
  /// Enumerated, not random, so a failure is reproducible by its argument.
  nonisolated static let generatedSeamCases: [SeamCase] = {
    var cases: [SeamCase] = []
    for kind in SeamKind.allCases {
      for siblingCount in 2...4 {
        for changedIndex in 0..<siblingCount {
          let shape = SeamShape(
            kind: kind,
            siblingCount: siblingCount,
            changedIndex: changedIndex
          )
          for publication in SeamPublication.allCases {
            cases.append(
              SeamCase(
                shape: shape,
                publication: publication
              )
            )
          }
        }
      }
    }
    return cases
  }()

  /// N-sibling generalization of ``seedTwoBroadRegistrationSiblings``: seeds
  /// each sibling with the full broad registration set under the root, optionally
  /// wraps it in structural splices or emits live capture-island descendants,
  /// then commits frame 1.
  private func seedBroadRegistrationShape(
    graph: ViewGraph,
    rootIdentity: Identity,
    shape: SeamShape,
    siblings: [SeamSibling],
    namespace: MatchedGeometryNamespace,
    probe: RuntimeRegistrationProbeSink
  ) {
    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)

    var siblingNodes: [ViewNode] = []
    for sibling in siblings {
      siblingNodes.append(
        seedBroadRegistrationNode(
          identity: sibling.identity,
          label: sibling.label,
          marker: sibling.marker,
          in: graph,
          namespace: namespace,
          probe: probe
        )
      )
    }

    for (sibling, siblingNode) in zip(siblings, siblingNodes) {
      guard let islandIdentity = shape.kind.islandIdentity(for: sibling),
        let islandLabel = shape.kind.islandLabel
      else {
        continue
      }
      let islandNode = seedBroadRegistrationNode(
        identity: islandIdentity,
        label: islandLabel,
        marker: "\(sibling.marker)-\(islandLabel)-0",
        in: graph,
        namespace: namespace,
        probe: probe
      )
      anchorSeededIsland(islandNode, hostedBy: siblingNode, in: graph)
    }

    let siblingResolvedNodes = siblings.map {
      ResolvedNode(identity: $0.identity, kind: .view(.init($0.label)))
    }
    let rootChildren: [ResolvedNode]
    if let wrapperLabel = shape.kind.wrapperLabel {
      let wrapperIdentity = rootIdentity.child(.init(rawValue: wrapperLabel))
      let wrapperNode = graph.beginEvaluation(identity: wrapperIdentity, invalidator: nil)
      graph.finishEvaluation(
        wrapperNode,
        resolved: ResolvedNode(
          identity: wrapperIdentity,
          kind: .view(.init(wrapperLabel)),
          children: siblingResolvedNodes
        ),
        accessedStateSlots: 0
      )
      rootChildren = [
        ResolvedNode(
          identity: wrapperIdentity,
          kind: .view(.init(wrapperLabel)),
          children: siblingResolvedNodes
        )
      ]
    } else {
      rootChildren = siblingResolvedNodes
    }

    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(identity: rootIdentity, kind: .root, children: rootChildren),
      accessedStateSlots: 0
    )
    let resolved = graph.resolvedTree(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)
  }

  @discardableResult
  private func seedBroadRegistrationNode(
    identity: Identity,
    label: String,
    marker: String,
    in graph: ViewGraph,
    namespace: MatchedGeometryNamespace,
    probe: RuntimeRegistrationProbeSink
  ) -> ViewNode {
    let node = graph.beginEvaluation(identity: identity, invalidator: nil)
    recordBroadRegistrations(
      on: node,
      identity: identity,
      marker: marker,
      namespace: namespace,
      probe: probe
    )
    graph.finishEvaluation(
      node,
      resolved: ResolvedNode(identity: identity, kind: .view(.init(label))),
      accessedStateSlots: 0
    )
    return node
  }

  /// Anchors one seeded capture island to its declaring sibling, the way
  /// production does.
  ///
  /// An island here models a live capture-hosted descendant — a lazy tab body,
  /// a presentation-portal attachment, a lazy viewport entry — which resolves
  /// outside any frontier root and is therefore never a committed child. In
  /// the framework such a node is kept alive by a `hostedDetached` lifetime
  /// anchor its host's resolve-lifetime scope records
  /// (``ViewGraph/reportDetachedResolvedLifetimeResult(_:)`` and the scope
  /// close in `ResolveLifetimeScope.swift`). This fixture drives
  /// `beginEvaluation` directly, so without this the islands land with
  /// `anchors=[]` and the finalize-barrier teardown census counts every one of
  /// them as an unreachable stored node — 325 of the graph lane's quarantined
  /// `teardown-coherence-leak` residual was this fixture, not a framework
  /// under-removal.
  private func anchorSeededIsland(
    _ island: ViewNode,
    hostedBy host: ViewNode,
    in graph: ViewGraph
  ) {
    graph.recordDetachedHostedNode(
      island.viewNodeID,
      hostedByNodeID: host.viewNodeID
    )
  }

  private func reEvaluateBroadRegistrationSibling(
    _ sibling: SeamSibling,
    in graph: ViewGraph,
    shape: SeamShape,
    namespace: MatchedGeometryNamespace,
    probe: RuntimeRegistrationProbeSink
  ) {
    let siblingNode = seedBroadRegistrationNode(
      identity: sibling.identity,
      label: sibling.label,
      marker: "\(sibling.marker)-1",
      in: graph,
      namespace: namespace,
      probe: probe
    )
    guard let islandIdentity = shape.kind.islandIdentity(for: sibling),
      let islandLabel = shape.kind.islandLabel
    else {
      return
    }
    let islandNode = seedBroadRegistrationNode(
      identity: islandIdentity,
      label: islandLabel,
      marker: "\(sibling.marker)-\(islandLabel)-1",
      in: graph,
      namespace: namespace,
      probe: probe
    )
    // The host re-declared its detached content this frame, exactly as a
    // re-evaluating capture host does; without the re-record the barrier's
    // stale-detached-hosted-root sweep would retire the island.
    anchorSeededIsland(islandNode, hostedBy: siblingNode, in: graph)
  }

  @MainActor
  private func recordBroadRegistrations(
    on node: ViewNode,
    identity: Identity,
    marker: String,
    namespace: MatchedGeometryNamespace,
    probe: RuntimeRegistrationProbeSink
  ) {
    ViewNodeContext.withValue(node) {
      let route = OwnedRoute(identity: identity)
      node.recordActionRegistration(
        identity: identity,
        handler: { marker.hasSuffix("1") },
        followUpInvalidationIdentity: identity.child(.init(rawValue: "follow-up-\(marker)"))
      )
      node.recordKeyPressHandlerRegistration(identity: identity, ordinal: 0) { _ in
        marker.hasSuffix("1")
      }
      node.recordPasteHandlerRegistration(identity: identity, ordinal: 0) { _ in
        marker.hasSuffix("1")
      }
      node.recordTerminationHandlerRegistration(identity: identity) { _ in
        marker.hasSuffix("1") ? .cancel : .allow
      }
      node.recordPointerHandlerRegistration(route: route) { _ in
        marker.hasSuffix("1") ? .claimed : .ignored
      }
      node.recordPointerHoverHandlerRegistration(route: route) { phase in
        probe.record("hover:\(marker):\(phase)")
      }
      node.recordGestureRegistration(
        identity: identity,
        recognizer: AnyGestureRecognizer(RuntimeRegistrationProbeGesture(marker: marker))
      )
      node.recordGestureStateBinding(
        identity: identity,
        binding: RuntimeRegistrationProbeGestureBinding.binding(marker: marker)
      )
      recordFocus(on: node, identity: identity, namespace: namespace)
      var focusedValues = FocusedValues()
      focusedValues[RuntimeRegistrationFocusedValueKey.self] = marker
      node.recordFocusedValuesRegistration(
        FocusedValuesRegistrationSnapshot(
          identity: identity,
          descendantIdentities: [identity],
          values: focusedValues
        )
      )
      node.recordScrollPositionRegistration(
        ScrollPositionRegistration(
          identity: identity,
          currentOffset: { RuntimeRegistrationProbeValues.scrollOffset(for: marker) },
          applyOffset: { offset in
            probe.record("scroll:\(marker):\(offset.x),\(offset.y)")
          }
        )
      )
      node.recordLifecycleAppearRegistration(
        RuntimeRegistrationProbeValues.lifecycleRegistration(
          identity: identity,
          nodeID: node.viewNodeID,
          suffix: .appear(ordinal: 0),
          marker: marker,
          probe: probe
        )
      )
      node.recordLifecycleDisappearRegistration(
        RuntimeRegistrationProbeValues.lifecycleRegistration(
          identity: identity,
          nodeID: node.viewNodeID,
          suffix: .disappear(ordinal: 0),
          marker: marker,
          probe: probe
        )
      )
      node.recordLifecycleChangeRegistration(
        RuntimeRegistrationProbeValues.lifecycleRegistration(
          identity: identity,
          nodeID: node.viewNodeID,
          suffix: .change(ordinal: 0),
          marker: marker,
          probe: probe
        )
      )
      node.recordTaskRegistration(
        identity: identity,
        registration: TaskRegistration(
          descriptor: TaskDescriptor(id: "task-\(marker)", priority: .medium),
          operation: { probe.record("task:\(marker)") }
        )
      )

      let preferenceRegistry = PreferenceObservationRegistry()
      preferenceRegistry.register(
        identity: identity,
        key: RuntimeRegistrationPathCollisionPreferenceKey.self,
        value: RuntimeRegistrationProbeValues.preferenceValue(for: marker),
        action: { value in probe.record("preference:\(marker):\(value)") }
      )

      let keyBinding = RuntimeRegistrationProbeValues.keyBinding
      node.recordCommandRegistration(
        CommandRegistrySnapshot(
          keyCommandsByScope: [
            identity: [
              keyBinding: RegisteredKeyCommand(
                binding: keyBinding,
                description: "command-\(marker)",
                isEnabled: marker.hasSuffix("1"),
                action: { probe.record("command:\(marker)") }
              )
            ]
          ],
          ownersByScope: [identity: .current(identity: identity)]
        )
      )
      node.recordDropDestinationRegistration(
        DropDestinationRegistrySnapshot(
          handlersByScope: [
            identity: { paths, _ in
              probe.record("drop:\(marker):\(paths.map(\.rawValue).joined(separator: ","))")
              return marker.hasSuffix("1")
            }
          ],
          ownersByScope: [identity: .current(identity: identity)]
        )
      )
    }
  }

  @MainActor
  private func assertBroadRegistriesMatch(
    _ live: RuntimeRegistrationSet,
    _ fullRebuild: RuntimeRegistrationSet,
    identities: [Identity],
    changedIdentity: Identity,
    namespace: MatchedGeometryNamespace,
    probe: RuntimeRegistrationProbeSink
  ) {
    let liveActionSnapshot = live.actionRegistry?.snapshot() ?? [:]
    let fullActionSnapshot = fullRebuild.actionRegistry?.snapshot() ?? [:]
    #expect(Set(liveActionSnapshot.keys) == Set(fullActionSnapshot.keys))
    for identity in identities {
      #expect(live.actionRegistry?.hasHandler(identity: identity) == true)
      #expect(
        live.actionRegistry?.followUpInvalidationIdentity(for: identity)
          == fullRebuild.actionRegistry?.followUpInvalidationIdentity(for: identity)
      )
      #expect(
        live.actionRegistry?.dispatch(identity: identity)
          == fullRebuild.actionRegistry?.dispatch(identity: identity)
      )
    }

    let liveKeyRegistry = live.keyHandlerRegistry
    let fullKeyRegistry = fullRebuild.keyHandlerRegistry
    #expect(
      handlerCounts(liveKeyRegistry?.snapshotKeyPressHandlers() ?? [:])
        == handlerCounts(fullKeyRegistry?.snapshotKeyPressHandlers() ?? [:])
    )
    #expect(
      handlerCounts(liveKeyRegistry?.snapshotPasteHandlers() ?? [:])
        == handlerCounts(fullKeyRegistry?.snapshotPasteHandlers() ?? [:])
    )
    for identity in identities {
      #expect(liveKeyRegistry?.hasHandler(identity: identity) == true)
      #expect(liveKeyRegistry?.hasPasteHandler(identity: identity) == true)
      #expect(
        liveKeyRegistry?.dispatch(identity: identity, keyPress: KeyPress(.space))
          == fullKeyRegistry?.dispatch(identity: identity, keyPress: KeyPress(.space))
      )
      #expect(
        liveKeyRegistry?.dispatchPaste(identity: identity, content: "payload")
          == fullKeyRegistry?.dispatchPaste(identity: identity, content: "payload")
      )
    }

    #expect(
      handlerCounts(live.terminationRegistry?.snapshot() ?? [:])
        == handlerCounts(fullRebuild.terminationRegistry?.snapshot() ?? [:])
    )
    for identity in identities {
      #expect(
        live.terminationRegistry?.dispatch(.inputEnded, preferredPath: [identity])
          == fullRebuild.terminationRegistry?.dispatch(.inputEnded, preferredPath: [identity])
      )
    }

    let livePointerRegistry = live.pointerHandlerRegistry
    let fullPointerRegistry = fullRebuild.pointerHandlerRegistry
    let livePointerHandlerKeys = Set((livePointerRegistry?.snapshot() ?? [:]).keys)
    let fullPointerHandlerKeys = Set((fullPointerRegistry?.snapshot() ?? [:]).keys)
    #expect(livePointerHandlerKeys == fullPointerHandlerKeys)
    let livePointerHoverKeys = Set((livePointerRegistry?.snapshotHover() ?? [:]).keys)
    let fullPointerHoverKeys = Set((fullPointerRegistry?.snapshotHover() ?? [:]).keys)
    #expect(livePointerHoverKeys == fullPointerHoverKeys)
    for identity in identities {
      let route = OwnedRoute(identity: identity)
      let event = LocalPointerEvent(
        kind: .moved,
        location: .cellFallback(CellPoint(x: 0, y: 0)),
        targetRect: CellRect(origin: .zero, size: .init(width: 1, height: 1))
      )
      #expect(
        livePointerRegistry?.dispatch(route: route, event: event)
          == fullPointerRegistry?.dispatch(route: route, event: event)
      )
    }
    probe.reset()
    livePointerRegistry?.dispatchHover(
      route: OwnedRoute(identity: changedIdentity),
      phase: .moved(Point(x: 0, y: 0))
    )
    let liveHoverEvents = probe.events
    probe.reset()
    fullPointerRegistry?.dispatchHover(
      route: OwnedRoute(identity: changedIdentity),
      phase: .moved(Point(x: 0, y: 0))
    )
    #expect(liveHoverEvents == probe.events)

    #expect(
      gestureValues(live.gestureRegistry?.snapshot() ?? [:])
        == gestureValues(fullRebuild.gestureRegistry?.snapshot() ?? [:])
    )
    #expect(
      gestureStateValueTypes(live.gestureStateRegistry?.snapshot() ?? [:])
        == gestureStateValueTypes(fullRebuild.gestureStateRegistry?.snapshot() ?? [:])
    )

    #expect(
      live.defaultFocusRegistry?.snapshot()
        == fullRebuild.defaultFocusRegistry?.snapshot()
    )
    #expect(
      live.focusBindingRegistry?.snapshot().map(\.identity)
        == fullRebuild.focusBindingRegistry?.snapshot().map(\.identity)
    )
    #expect(
      live.defaultFocusRegistry?.snapshot().candidates.map(\.identity)
        == identities
    )
    #expect(
      live.defaultFocusRegistry?.snapshot().candidates.map(\.namespace)
        == Array(repeating: namespace, count: identities.count)
    )

    for identity in identities {
      #expect(
        live.focusedValuesRegistry?
          .focusedValues(for: identity)[RuntimeRegistrationFocusedValueKey.self]
          == fullRebuild.focusedValuesRegistry?
          .focusedValues(for: identity)[RuntimeRegistrationFocusedValueKey.self]
      )
    }
    #expect(
      scrollOffsets(live.scrollPositionRegistry?.snapshot() ?? [])
        == scrollOffsets(fullRebuild.scrollPositionRegistry?.snapshot() ?? [])
    )
    #expect(
      lifecycleHandlerIDs(live.lifecycleRegistry?.snapshot() ?? .init())
        == lifecycleHandlerIDs(fullRebuild.lifecycleRegistry?.snapshot() ?? .init())
    )
    #expect(
      taskDescriptors(live.taskRegistry?.snapshot() ?? [:])
        == taskDescriptors(fullRebuild.taskRegistry?.snapshot() ?? [:])
    )

    let fullPreferenceSnapshot = fullRebuild.preferenceObservationRegistry?.snapshot() ?? []
    #expect(
      preferenceHandlerIDs(live.preferenceObservationRegistry?.snapshot() ?? [])
        == preferenceHandlerIDs(fullPreferenceSnapshot)
    )
    #expect(
      live.preferenceObservationRegistry?.applyChanges(since: fullPreferenceSnapshot)
        == false
    )

    #expect(
      commandSummaries(live.commandRegistry?.snapshot() ?? .init())
        == commandSummaries(fullRebuild.commandRegistry?.snapshot() ?? .init())
    )
    let keyBinding = RuntimeRegistrationProbeValues.keyBinding
    #expect(
      live.commandRegistry?.dispatch(key: keyBinding, along: [changedIdentity])
        == fullRebuild.commandRegistry?.dispatch(key: keyBinding, along: [changedIdentity])
    )

    let liveDropScopes = Set(
      (live.dropDestinationRegistry?.snapshot().handlersByScope ?? [:]).keys
    )
    let fullDropScopes = Set(
      (fullRebuild.dropDestinationRegistry?.snapshot().handlersByScope ?? [:]).keys
    )
    #expect(liveDropScopes == fullDropScopes)
    let droppedPaths = [DroppedPath("/tmp/registration-fixture")]
    #expect(
      live.dropDestinationRegistry?.dispatch(paths: droppedPaths, along: [changedIdentity])
        == fullRebuild.dropDestinationRegistry?.dispatch(
          paths: droppedPaths,
          along: [changedIdentity]
        )
    )
  }

  private func expectInteractiveRegistrations(
    in registrations: RuntimeRegistrationSet,
    at identity: Identity
  ) {
    #expect(registrations.actionRegistry?.hasHandler(identity: identity) == true)
    #expect(registrations.keyHandlerRegistry?.hasHandler(identity: identity) == true)
    #expect(registrations.keyHandlerRegistry?.hasPasteHandler(identity: identity) == true)
    #expect(registrations.commandRegistry?.hasCommands(at: identity) == true)
    #expect(registrations.dropDestinationRegistry?.hasHandler(at: identity) == true)
    #expect(registrations.gestureRegistry?.hasRecognizer(for: identity) == true)
    #expect(
      registrations.pointerHandlerRegistry?.hasHandler(
        pairingWith: OwnedRoute(identity: identity)
      ) == true
    )
  }

  private func handlerCounts<Value>(
    _ handlers: [Identity: [Value]]
  ) -> [Identity: Int] {
    handlers.mapValues(\.count)
  }

  private func handlerCounts<Value>(
    _ handlers: [Identity: Value]
  ) -> Set<Identity> {
    Set(handlers.keys)
  }

  @MainActor
  private func gestureValues(
    _ recognizers: [Identity: AnyGestureRecognizer]
  ) -> [Identity: String] {
    recognizers.mapValues { recognizer in
      recognizer.currentValue(as: String.self) ?? ""
    }
  }

  private func gestureStateValueTypes(
    _ bindingsByIdentity: [Identity: [AnyGestureStateBinding]]
  ) -> [Identity: [String]] {
    bindingsByIdentity.mapValues { bindings in
      bindings.map { String(reflecting: $0.valueType) }
    }
  }

  @MainActor
  private func scrollOffsets(
    _ registrations: [ScrollPositionRegistration]
  ) -> [Identity: RegisteredScrollOffset] {
    Dictionary(
      uniqueKeysWithValues: registrations.map { registration in
        (registration.identity, registration.currentOffset())
      })
  }

  private func lifecycleHandlerIDs(
    _ snapshot: LifecycleHandlerSnapshot
  ) -> [String: Set<String>] {
    [
      "appear": Set(snapshot.appearRegistrations.keys.map(\.description)),
      "disappear": Set(snapshot.disappearRegistrations.keys.map(\.description)),
      "change": Set(snapshot.changeRegistrations.keys.map(\.description)),
    ]
  }

  private func taskDescriptors(
    _ registrations: [Identity: [TaskRegistration]]
  ) -> [Identity: [TaskDescriptor]] {
    registrations.mapValues { $0.map(\.descriptor) }
  }

  private func preferenceHandlerIDs(
    _ registrations: [PreferenceObservationRegistrationSnapshot]
  ) -> [String] {
    registrations.map(\.handlerID)
  }

  private func commandSummaries(
    _ snapshot: CommandRegistrySnapshot
  ) -> [Identity: [KeyBinding: RuntimeRegistrationCommandSummary]] {
    snapshot.keyCommandsByScope.mapValues { commands in
      commands.mapValues { command in
        RuntimeRegistrationCommandSummary(
          description: command.description,
          isEnabled: command.isEnabled
        )
      }
    }
  }
}

private enum RuntimeRegistrationPathCollisionPreferenceKey: PreferenceKey {
  static let defaultValue = 0

  static func reduce(
    value: inout Int,
    nextValue: () -> Int
  ) {
    value = nextValue()
  }
}

private enum RuntimeRegistrationFocusedValueKey: FocusedValueKey {
  typealias Value = String
}

private struct RuntimeRegistrationCommandSummary: Equatable {
  var description: String
  var isEnabled: Bool
}

@MainActor
private enum RuntimeRegistrationProbeValues {
  static let keyBinding = KeyBinding(
    key: .character("r"),
    modifiers: [.ctrl]
  )

  static func scrollOffset(for marker: String) -> RegisteredScrollOffset {
    if marker.hasSuffix("1") {
      return RegisteredScrollOffset(x: 11, y: 101)
    }
    if marker.hasPrefix("b") {
      return RegisteredScrollOffset(x: 2, y: 20)
    }
    return RegisteredScrollOffset(x: 1, y: 10)
  }

  static func preferenceValue(for marker: String) -> Int {
    if marker.hasSuffix("1") {
      return 101
    }
    if marker.hasPrefix("b") {
      return 20
    }
    return 10
  }

  static func lifecycleRegistration(
    identity: Identity,
    nodeID: ViewNodeID,
    suffix: LifecycleHandlerKeySuffix,
    marker: String,
    probe: RuntimeRegistrationProbeSink
  ) -> LifecycleHandlerRegistration {
    LifecycleHandlerRegistration(
      identity: identity,
      key: LifecycleHandlerKey(ownerNodeID: nodeID, suffix: suffix),
      handler: { probe.record("lifecycle:\(marker):\(suffix)") }
    )
  }
}

@MainActor
private enum RuntimeRegistrationProbeGestureBinding {
  static func binding(marker: String) -> AnyGestureStateBinding {
    if marker.hasSuffix("1") {
      return AnyGestureStateBinding(
        valueType: String.self,
        setValue: { _ in },
        reset: {}
      )
    }
    return AnyGestureStateBinding(
      valueType: Int.self,
      setValue: { _ in },
      reset: {}
    )
  }
}

@MainActor
private final class RuntimeRegistrationProbeGesture: GestureRecognizer {
  typealias Value = String

  private let marker: String

  init(marker: String) {
    self.marker = marker
  }

  var phase: GestureRecognizerPhase { .possible }

  func handle(event: LocalPointerEvent) -> GestureRecognizerEventDisposition {
    .ignored
  }

  func handleDeadline(at instant: MonotonicInstant) -> Bool {
    false
  }

  func currentValue() -> String? {
    marker
  }

  func tearDown() {}

  func reArm() {}
}

@MainActor
private final class RuntimeRegistrationProbeSink {
  private(set) var events: [String] = []

  func record(_ event: String) {
    events.append(event)
  }

  func reset() {
    events.removeAll(keepingCapacity: true)
  }
}
