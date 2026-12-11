import Testing

@testable import SwiftTUIGraph

@MainActor
@Suite
struct ViewGraphTests {
  @Test("applying a first snapshot emits appear and task start events")
  func firstSnapshotEmitsLifecycleEvents() {
    let graph = ViewGraph()
    let task = TaskDescriptor(id: "load", priority: .medium)
    let snapshot = ResolvedNode(
      identity: testIdentity("Root"),
      kind: .root,
      children: [
        ResolvedNode(
          identity: testIdentity("Root", "Leaf"),
          kind: .view(.init("Leaf")),
          lifecycleMetadata: .init(
            appearHandlerIDs: ["appear-leaf"],
            disappearHandlerIDs: ["disappear-leaf"],
            tasks: [task]
          )
        )
      ]
    )

    let events = graph.applySnapshot(snapshot)

    #expect(
      events == [
        .init(
          identity: testIdentity("Root", "Leaf"),
          operation: .appear(handlerIDs: ["appear-leaf"])
        ),
        .init(
          viewNodeID: ViewNodeID(rawValue: 2),
          identity: testIdentity("Root", "Leaf"),
          operation: .taskStart(task)
        ),
      ]
    )
    #expect(graph.snapshot() == snapshot)
  }

  @Test("removing a node emits task cancel before disappear")
  func removalEmitsTaskCancelBeforeDisappear() {
    let graph = ViewGraph()
    let task = TaskDescriptor(id: "load", priority: .medium)
    _ = graph.applySnapshot(
      ResolvedNode(
        identity: testIdentity("Root"),
        kind: .root,
        children: [
          ResolvedNode(
            identity: testIdentity("Root", "Leaf"),
            kind: .view(.init("Leaf")),
            lifecycleMetadata: .init(
              appearHandlerIDs: ["appear-leaf"],
              disappearHandlerIDs: ["disappear-leaf"],
              tasks: [task]
            )
          )
        ]
      )
    )

    let events = graph.applySnapshot(
      ResolvedNode(
        identity: testIdentity("Root"),
        kind: .root
      )
    )

    #expect(
      events == [
        .init(
          viewNodeID: ViewNodeID(rawValue: 2),
          identity: testIdentity("Root", "Leaf"),
          operation: .taskCancel(task)
        ),
        .init(
          identity: testIdentity("Root", "Leaf"),
          operation: .disappear(handlerIDs: ["disappear-leaf"])
        ),
      ]
    )
  }

  @Test("graph-local dirty evaluation prefers node evaluators over the root evaluator")
  func graphLocalDirtyEvaluationUsesNodeFrontier() {
    let graph = ViewGraph()
    let snapshot = ResolvedNode(
      identity: testIdentity("Root"),
      kind: .root,
      children: [
        ResolvedNode(
          identity: testIdentity("Root", "Leaf"),
          kind: .view(.init("Leaf"))
        )
      ]
    )
    _ = graph.applySnapshot(snapshot)

    var rootEvaluations = 0
    var leafEvaluations = 0

    graph.setRootEvaluator(rootIdentity: testIdentity("Root")) {
      rootEvaluations += 1
    }
    graph.setEvaluator(for: testIdentity("Root", "Leaf")) {
      leafEvaluations += 1
    }

    graph.beginFrame()
    graph.queueDirty([testIdentity("Root", "Leaf")])
    graph.invalidate([testIdentity("Root", "Leaf")])
    let usedDirtyFrontier = graph.evaluateDirtyNodes()

    #expect(usedDirtyFrontier)
    #expect(rootEvaluations == 0)
    #expect(leafEvaluations == 1)
  }

  @Test("graph-local suppression dirty work forms a plan without scheduler invalidation")
  func graphLocalSuppressionDirtyWorkFormsPlanWithoutSchedulerInvalidation() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let readerIdentity = testIdentity("Root", "Reader")
    let leafIdentity = testIdentity("Root", "Reader", "Leaf")
    let stableIdentity = testIdentity("Root", "Stable")
    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(
            identity: readerIdentity,
            kind: .view(.init("Reader")),
            children: [
              ResolvedNode(identity: leafIdentity, kind: .view(.init("Leaf")))
            ]
          ),
          ResolvedNode(identity: stableIdentity, kind: .view(.init("Stable"))),
        ]
      )
    )

    graph.setRootEvaluator(rootIdentity: rootIdentity) {}
    graph.setEvaluator(for: readerIdentity) {}

    graph.beginFrame()
    graph.invalidateAndQueueDirtyDescendants(of: [readerIdentity])
    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: []
    )

    #expect(result.plan?.frontierIdentities == [readerIdentity])
    #expect(result.diagnostics.result == "formed")
    #expect(result.diagnostics.invalidatedIdentityCount == 0)
    #expect(result.diagnostics.unmappedInvalidatedIdentityCount == 0)
  }

  @Test("graph-local root dirtiness still reevaluates through the root node evaluator")
  func graphLocalRootDirtyEvaluationUsesRootNodeEvaluator() {
    let graph = ViewGraph()
    let snapshot = ResolvedNode(
      identity: testIdentity("Root"),
      kind: .root
    )
    _ = graph.applySnapshot(snapshot)

    var rootEvaluatorCalls = 0
    var rootNodeEvaluatorCalls = 0

    graph.setRootEvaluator(rootIdentity: testIdentity("Root")) {
      rootEvaluatorCalls += 1
    }
    graph.setEvaluator(for: testIdentity("Root")) {
      rootNodeEvaluatorCalls += 1
    }

    graph.beginFrame()
    graph.queueDirty([testIdentity("Root")])
    graph.invalidate([testIdentity("Root")])
    let usedDirtyFrontier = graph.evaluateDirtyNodes()

    #expect(usedDirtyFrontier)
    #expect(rootEvaluatorCalls == 0)
    #expect(rootNodeEvaluatorCalls == 1)
  }

  @Test("unmapped invalidation falls back to root evaluation")
  func unmappedInvalidationFallsBackToRootEvaluation() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root
      )
    )

    var rootEvaluations = 0
    graph.setRootEvaluator(rootIdentity: rootIdentity) {
      rootEvaluations += 1
    }

    graph.beginFrame()
    graph.invalidate([testIdentity("Root", "RemovedAlias")])

    #expect(graph.hasDirtyWork)
    #expect(graph.evaluateDirtyNodes() == false)
    #expect(rootEvaluations == 1)

    let resolved = graph.snapshot(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)
    #expect(!graph.hasDirtyWork)
  }

  @Test("unmapped invalidation remaps to its nearest live interior ancestor")
  func unmappedInvalidationRemapsToNearestLiveInteriorAncestor() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let containerIdentity = rootIdentity.child(.named("Container"))
    let removedIdentity = containerIdentity.child(.named("RemovedRow")).child(.named("Leaf"))
    seedContainerGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      containerIdentity: containerIdentity
    )
    graph.setEvaluator(for: containerIdentity) {}

    graph.beginFrame()
    graph.invalidateAndQueueDirty([removedIdentity])

    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: [removedIdentity]
    )

    #expect(result.plan?.frontierIdentities == [containerIdentity])
    #expect(result.diagnostics.result == "formed")
    #expect(result.diagnostics.invalidatedIdentityCount == 1)
    #expect(result.diagnostics.unmappedInvalidatedIdentityCount == 1)
    #expect(result.diagnostics.unmappedInvalidatedIdentitySample == [removedIdentity])
    #expect(result.diagnostics.remappedInvalidatedIdentityCount == 1)
    #expect(result.diagnostics.droppedInvalidatedIdentityCount == 0)
  }

  @Test("departed invalidations select the nearest currently mounted parent after restore")
  func departedInvalidationRechecksRestoredAncestors() {
    let graph = ViewGraph()
    let root = testIdentity("Root")
    let interior = root.child(.named("Interior"))
    let departed = interior.child(.named("Row")).child(.named("Field"))
    let empty = graph.makeCheckpoint()

    _ = graph.applySnapshot(ResolvedNode(identity: root, kind: .root))
    graph.setEvaluator(for: root) {}
    graph.beginFrame()
    let coarse = graph.makeCheckpoint()

    seedContainerGraph(graph: graph, rootIdentity: root, containerIdentity: interior)
    graph.setEvaluator(for: interior) {}
    graph.beginFrame()
    let nested = graph.makeCheckpoint()

    for (checkpoint, expected) in [(coarse, root), (nested, interior), (coarse, root)] {
      graph.restoreCheckpoint(checkpoint)
      graph.invalidateAndQueueDirty([departed])
      let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
        invalidatedIdentities: [departed])
      #expect(result.plan?.frontierIdentities == [expected])
    }
    graph.restoreCheckpoint(empty)
    #expect(!graph.hasLiveInvalidationTarget(for: departed))
    graph.restoreCheckpoint(nested)
    #expect(graph.hasLiveInvalidationTarget(for: departed))
  }

  @Test("cached identity parents use the live structural owner after a reparent")
  func departedInvalidationRechecksReparentedSubtree() throws {
    let graph = ViewGraph()
    let root = testIdentity("Root")
    let a = root.child(.named("A"))
    let b = root.child(.named("B"))
    let rebased = ResolvedNode(identity: testIdentity("Rebased"), kind: .view(.group))
    let departed = rebased.identity.child(.named("Row")).child(.named("Field"))

    func snapshot(underA: Bool) -> ResolvedNode {
      ResolvedNode(
        identity: root, kind: .root,
        children: [
          ResolvedNode(identity: a, kind: .view(.group), children: underA ? [rebased] : []),
          ResolvedNode(identity: b, kind: .view(.group), children: underA ? [] : [rebased]),
        ])
    }
    _ = graph.applySnapshot(snapshot(underA: true))
    let first = graph.makeCheckpoint()
    _ = graph.applySnapshot(snapshot(underA: false))
    let second = graph.makeCheckpoint()
    for (checkpoint, underA) in [(first, true), (second, false), (first, true)] {
      graph.restoreCheckpoint(checkpoint)
      let node = try #require(graph.nodeForIdentity(a))
      #expect(
        graph.memoSubtreeHasInvalidation(node, identity: a, invalidatedIdentities: [departed])
          == underA)
    }
  }

  @Test(
    "wide invalidations match individual graph walks as aliases, ancestry and checkpoints change")
  func wideInvalidationMatchesWalks() throws {
    let graph = ViewGraph()
    let a = testIdentity("A")
    let b = testIdentity("B")
    let children = (0..<8).map { testIdentity("Island", String($0)) }
    func tree(first: Bool) -> ResolvedNode {
      let leaves = children.map { ResolvedNode(identity: $0, kind: .view(.group)) }
      return ResolvedNode(
        identity: testIdentity("Root"), kind: .root,
        children: [
          ResolvedNode(identity: a, kind: .view(.group), children: first ? leaves : []),
          ResolvedNode(identity: b, kind: .view(.group), children: first ? [] : leaves),
        ])
    }
    let missing = children[0].child(.named("Field"))
    let dirty = Set(children.dropFirst().dropLast()).union([missing])
    func compare(_ invalidated: Set<Identity>) throws {
      for id in [a, b] + children {
        let node = try #require(graph.nodeForIdentity(id))
        #expect(
          graph.structuralInvalidationIntersects(node, invalidatedIdentities: invalidated)
            == invalidated.contains {
              graph.structuralInvalidationIntersects(node, invalidatedIdentities: [$0])
            })
        #expect(
          graph.memoSubtreeHasInvalidation(node, identity: id, invalidatedIdentities: invalidated)
            == invalidated.contains {
              graph.memoSubtreeHasInvalidation(node, identity: id, invalidatedIdentities: [$0])
            })
      }
    }
    _ = graph.applySnapshot(tree(first: true))
    try compare(dirty)
    let saved = graph.makeCheckpoint()
    _ = graph.applySnapshot(tree(first: false))
    try compare(dirty)
    // The previous nearest-live remap is superseded by a new exact mapping.
    let mounted = graph.prepareDynamicPropertyUpdate(identity: missing)
    mounted.parent = graph.nodeForIdentity(a)
    try compare(dirty)
    mounted.parent = graph.nodeForIdentity(b)
    try compare(dirty)
    try compare(dirty.union([testIdentity("unanchored")]))
    graph.restoreCheckpoint(saved)
    try compare(dirty)
  }

  @Test("the parent cache retains only identities within its component budget")
  func invalidationParentBudget() {
    var cache = InvalidationIdentityParents(componentBudget: 6)
    let deep = testIdentity("Root", "Interior", "Leaf", "Deep")
    let leaf = testIdentity("Root", "Interior", "Leaf")
    #expect(cache.parent(of: deep) == leaf)
    #expect(cache.parents.isEmpty)
    #expect(cache.parent(of: leaf) == leaf.parent)
    #expect(cache.parent(of: leaf) == leaf.parent)
    #expect(cache.parent(of: deep) == leaf)
    #expect(cache.parents.count == 1)
  }

  @Test("unmapped invalidation whose nearest live ancestor is the root remaps to the root")
  func unmappedInvalidationWithOnlyRootLiveRemapsToRoot() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let removedIdentity = testIdentity("Root", "RemovedAlias")
    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root
      )
    )
    graph.setEvaluator(for: rootIdentity) {}

    graph.beginFrame()
    graph.invalidateAndQueueDirty([removedIdentity])

    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: [removedIdentity]
    )

    #expect(result.plan?.frontierIdentities == [rootIdentity])
    #expect(result.diagnostics.result == "formed")
    #expect(result.diagnostics.invalidatedIdentityCount == 1)
    #expect(result.diagnostics.unmappedInvalidatedIdentityCount == 1)
    #expect(result.diagnostics.remappedInvalidatedIdentityCount == 1)
    #expect(result.diagnostics.droppedInvalidatedIdentityCount == 0)
  }

  @Test("inter-rail divergence reconciles into the plan instead of escalating")
  func interRailDivergenceReconcilesIntoThePlan() {
    // Rail drift — a node in `invalidatedNodeIDs` missing from
    // `graphLocalDirtyNodeIDs` — used to nil the plan
    // (`nil_invalidated_nodes_not_graph_local_dirty`) and escalate to a full
    // root evaluation. The planner now unions the difference into the dirty
    // set and proceeds; on non-selective frames the force-queued portal root
    // dominates the union, so the reconciled frontier still resolves from
    // the root as those frames intend.
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let containerIdentity = rootIdentity.child(.named("Container"))
    seedContainerGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      containerIdentity: containerIdentity
    )
    graph.setEvaluator(for: rootIdentity) {}
    graph.setEvaluator(for: containerIdentity) {}

    graph.beginFrame()
    graph.invalidate([containerIdentity])
    graph.queueDirty([rootIdentity])

    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: [containerIdentity]
    )

    #expect(result.diagnostics.result == "formed")
    #expect(result.plan?.frontierIdentities == [rootIdentity])
    #expect(result.diagnostics.reconciledInvalidatedNodeCount == 1)
  }

  @Test("a selective plan reports zero reconciled nodes when the rails agree")
  func selectivePlanReportsZeroReconciledNodesWhenRailsAgree() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let containerIdentity = rootIdentity.child(.named("Container"))
    seedContainerGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      containerIdentity: containerIdentity
    )
    graph.setEvaluator(for: containerIdentity) {}

    graph.beginFrame()
    graph.invalidateAndQueueDirty([containerIdentity])

    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: [containerIdentity]
    )

    #expect(result.diagnostics.result == "formed")
    #expect(result.diagnostics.reconciledInvalidatedNodeCount == 0)
  }

  @Test("unmapped invalidation with no live ancestor is dropped, not escalated")
  func unmappedInvalidationWithNoLiveAncestorIsDropped() {
    // A departed `.id`-rebased identity space shares no path prefix with any
    // live node (the authored `.id` rebases the subtree absolutely). There is
    // no node an evaluation could target, and the frame that removed the
    // subtree already committed the collapse — the residue invalidation is
    // dropped (census-visible) instead of escalating into a full evaluation.
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let departedRebasedIdentity = testIdentity("DetachedSpace", "DepartedControl")
    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root
      )
    )
    graph.setEvaluator(for: rootIdentity) {}

    graph.beginFrame()
    graph.invalidateAndQueueDirty([departedRebasedIdentity])

    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: [departedRebasedIdentity]
    )

    #expect(result.plan == nil)
    #expect(result.diagnostics.result == "nil_no_dirty_work")
    #expect(result.diagnostics.unmappedInvalidatedIdentityCount == 1)
    #expect(result.diagnostics.remappedInvalidatedIdentityCount == 0)
    #expect(result.diagnostics.droppedInvalidatedIdentityCount == 1)
    #expect(!graph.hasDirtyWork)
  }

  @Test("presentation portal descendant invalidation maps to existing overlay subtree")
  func presentationPortalInvalidationMapsToExistingOverlaySubtree() {
    let graph = ViewGraph()
    let portalRootIdentity = testPresentationPortalRootIdentity()
    let bodyIdentity = testPresentationPortalBodyIdentity(
      portalRootIdentity: portalRootIdentity
    )
    let staleBodyDescendant = bodyIdentity.child(.named("StaleResolvedLeaf"))

    seedPortalGraph(
      graph: graph,
      portalRootIdentity: portalRootIdentity,
      bodyIdentity: bodyIdentity
    )
    graph.setEvaluator(for: bodyIdentity) {}

    let translated = graph.translatePresentationPortalInvalidations(
      [staleBodyDescendant],
      portalRootIdentity: portalRootIdentity
    )

    #expect(translated == [bodyIdentity])

    graph.beginFrame()
    graph.invalidateAndQueueDirty(translated)
    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: translated
    )

    #expect(result.plan?.frontierIdentities == [bodyIdentity])
    #expect(result.diagnostics.result == "formed")
    #expect(result.diagnostics.invalidatedIdentityCount == 1)
    #expect(result.diagnostics.unmappedInvalidatedIdentityCount == 0)
  }

  @Test("active presentation portal entry maps slash-flattened stale identity")
  func activePresentationPortalEntryMapsSlashFlattenedStaleIdentity() {
    let graph = ViewGraph()
    let portalRootIdentity = testPresentationPortalRootIdentity()
    let entryIdentity = testPresentationPortalEntryIdentity(
      portalRootIdentity: portalRootIdentity,
      entryID: "sheet/source:Root/Layout[0]#sheet"
    )
    let bodyIdentity = entryIdentity.child(.named("body"))
    let staleFlattenedIdentity = Identity(
      components:
        bodyIdentity
        .child(.named("StaleResolvedLeaf"))
        .path
        .split(separator: "/")
        .map(String.init)
    )

    seedPortalGraph(
      graph: graph,
      portalRootIdentity: portalRootIdentity,
      bodyIdentity: bodyIdentity
    )
    graph.setEvaluator(for: bodyIdentity) {}

    let translated = graph.translatePresentationPortalInvalidations(
      [staleFlattenedIdentity],
      portalRootIdentity: portalRootIdentity
    )

    #expect(translated == [bodyIdentity])

    graph.beginFrame()
    graph.invalidateAndQueueDirty(translated)
    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: translated
    )

    #expect(result.plan?.frontierIdentities == [bodyIdentity])
    #expect(result.diagnostics.result == "formed")
    #expect(result.diagnostics.unmappedInvalidatedIdentityCount == 0)
  }

  @Test("unknown presentation-like invalidation remains unmapped")
  func unknownPresentationLikeInvalidationRemainsUnmapped() {
    let graph = ViewGraph()
    let portalRootIdentity = testPresentationPortalRootIdentity()
    let inactivePortalRootIdentity = Identity(
      components: ["__TerminalUIPortalHost", "InactiveRoot"]
    )
    let unknownBodyDescendant = testPresentationPortalBodyIdentity(
      portalRootIdentity: inactivePortalRootIdentity,
      entryID: "missing-sheet"
    ).child(.named("StaleResolvedLeaf"))

    _ = graph.applySnapshot(
      ResolvedNode(
        identity: portalRootIdentity,
        kind: .view(.presentationPortalRoot)
      )
    )

    let translated = graph.translatePresentationPortalInvalidations(
      [unknownBodyDescendant],
      portalRootIdentity: portalRootIdentity
    )

    #expect(translated == [unknownBodyDescendant])

    graph.beginFrame()
    graph.invalidateAndQueueDirty(translated)
    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: translated
    )

    // The inactive portal-root space shares no live ancestor with the graph:
    // the queue boundary drops the identity (census-visible) rather than
    // escalating into a full evaluation.
    #expect(result.plan == nil)
    #expect(result.diagnostics.result == "nil_no_dirty_work")
    #expect(result.diagnostics.invalidatedIdentityCount == 1)
    #expect(result.diagnostics.unmappedInvalidatedIdentityCount == 1)
    #expect(result.diagnostics.unmappedInvalidatedIdentitySample == [unknownBodyDescendant])
    #expect(result.diagnostics.remappedInvalidatedIdentityCount == 0)
    #expect(result.diagnostics.droppedInvalidatedIdentityCount == 1)
  }

  @Test("presentation entry with an absent overlay host remaps evaluation to the portal root")
  func presentationEntryUnderLivePortalRootRemapsEvaluationToPortalRoot() {
    // Regression guard for the sheet-settle cone: an overlay-entry invalidation
    // whose overlay host is not yet materialized must NOT translate onto the
    // portal root IDENTITY — the portal root is the graph root and an ancestor
    // of the content, so putting it in the invalidation set would sweep the
    // entire disjoint background into the reuse-conflict cone. The identity
    // stays untranslated (narrow cone), while the QUEUE boundary resolves the
    // evaluation target onto the nearest live ancestor — here the portal root
    // node, which `installPresentationPortalEvaluator` equips — so the frame
    // plans selectively instead of escalating into a full evaluation.
    let graph = ViewGraph()
    let portalRootIdentity = testPresentationPortalRootIdentity()
    let staleEntryDescendant = testPresentationPortalBodyIdentity(
      portalRootIdentity: portalRootIdentity,
      entryID: "missing-sheet"
    ).child(.named("StaleResolvedLeaf"))

    _ = graph.applySnapshot(
      ResolvedNode(
        identity: portalRootIdentity,
        kind: .view(.presentationPortalRoot)
      )
    )
    graph.setEvaluator(for: portalRootIdentity) {}

    let translated = graph.translatePresentationPortalInvalidations(
      [staleEntryDescendant],
      portalRootIdentity: portalRootIdentity
    )

    #expect(translated == [staleEntryDescendant])

    graph.beginFrame()
    graph.invalidateAndQueueDirty(translated)
    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: translated
    )

    #expect(result.plan?.frontierIdentities == [portalRootIdentity])
    #expect(result.diagnostics.result == "formed")
    #expect(result.diagnostics.unmappedInvalidatedIdentityCount == 1)
    #expect(result.diagnostics.remappedInvalidatedIdentityCount == 1)
    #expect(result.diagnostics.droppedInvalidatedIdentityCount == 0)
  }

  @Test("inactive presentation entry under live overlay host maps to overlay host")
  func inactivePresentationEntryUnderLiveOverlayHostMapsToOverlayHost() {
    let graph = ViewGraph()
    let portalRootIdentity = testPresentationPortalRootIdentity()
    let bodyIdentity = testPresentationPortalBodyIdentity(
      portalRootIdentity: portalRootIdentity
    )
    let overlayHostIdentity = testPresentationOverlayHostIdentity(
      portalRootIdentity: portalRootIdentity
    )
    let staleMissingEntryDescendant = testPresentationPortalBodyIdentity(
      portalRootIdentity: portalRootIdentity,
      entryID: "missing-sheet"
    ).child(.named("StaleResolvedLeaf"))

    seedPortalGraph(
      graph: graph,
      portalRootIdentity: portalRootIdentity,
      bodyIdentity: bodyIdentity
    )
    graph.setEvaluator(for: overlayHostIdentity) {}

    let translated = graph.translatePresentationPortalInvalidations(
      [staleMissingEntryDescendant],
      portalRootIdentity: portalRootIdentity
    )

    #expect(translated == [overlayHostIdentity])

    graph.beginFrame()
    graph.invalidateAndQueueDirty(translated)
    let result = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: translated
    )

    #expect(result.plan?.frontierIdentities == [overlayHostIdentity])
    #expect(result.diagnostics.result == "formed")
    #expect(result.diagnostics.unmappedInvalidatedIdentityCount == 0)
  }

  @Test("mapped presentation portal invalidation commits scoped runtime registrations")
  func mappedPresentationPortalInvalidationCommitsScopedRuntimeRegistrations() {
    let graph = ViewGraph()
    let portalRootIdentity = testPresentationPortalRootIdentity()
    let bodyIdentity = testPresentationPortalBodyIdentity(
      portalRootIdentity: portalRootIdentity
    )
    let staleBodyDescendant = bodyIdentity.child(.named("StaleResolvedLeaf"))
    let binding = KeyBinding(key: .character("p"), modifiers: .ctrl)
    let namespace = MatchedGeometryNamespace(0)
    let originalCommandCounter = RegistrationCounter()
    let updatedCommandCounter = RegistrationCounter()
    let actionCounter = RegistrationCounter()
    let lifecycleCounter = RegistrationCounter()

    seedPortalRegistrationGraph(
      graph: graph,
      portalRootIdentity: portalRootIdentity,
      bodyIdentity: bodyIdentity,
      binding: binding,
      commandDescription: "Original",
      commandCounter: originalCommandCounter,
      actionCounter: actionCounter,
      lifecycleCounter: lifecycleCounter,
      namespace: namespace
    )
    let resolved = graph.snapshot(rootIdentity: portalRootIdentity)
    _ = graph.finalizeFrame(
      rootIdentity: portalRootIdentity,
      resolved: resolved,
      placed: nil
    )

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)
    graph.recordCommittedRuntimeRegistrationTarget(liveRegistrations.targetIdentity)
    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: graph.makeCheckpoint(),
      publicationDiagnosticsEnabled: true
    )
    graph.setEvaluator(for: bodyIdentity) {
      let bodyNode = graph.beginEvaluation(identity: bodyIdentity, invalidator: nil)
      recordPortalRuntimeRegistrations(
        on: bodyNode,
        identity: bodyIdentity,
        binding: binding,
        commandDescription: "Updated",
        commandCounter: updatedCommandCounter,
        actionCounter: actionCounter,
        lifecycleCounter: lifecycleCounter,
        namespace: namespace
      )
      graph.finishEvaluation(
        bodyNode,
        resolved: ResolvedNode(identity: bodyIdentity, kind: .view(.init("SheetBody"))),
        accessedStateSlots: 0
      )
    }

    graph.beginFrame()
    let translated = graph.translatePresentationPortalInvalidations(
      [staleBodyDescendant],
      portalRootIdentity: portalRootIdentity
    )
    graph.invalidateAndQueueDirty(translated)
    let dirtyEvaluation = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: translated
    )
    graphDraft.recordDirtyEvaluationPlan(
      dirtyEvaluation.plan,
      diagnostics: dirtyEvaluation.diagnostics
    )
    #expect(graph.evaluateDirtyNodes(using: dirtyEvaluation.plan))
    let scopedResolved = graph.snapshot(rootIdentity: portalRootIdentity)
    _ = graph.finalizeFrame(
      rootIdentity: portalRootIdentity,
      resolved: scopedResolved,
      placed: nil
    )

    let diagnostics = graphDraft.commitRuntimeRegistrations(from: graph)

    #expect(diagnostics.publication.publicationMode == "subtrees")
    #expect(diagnostics.publication.dirtyPlanResult == "formed")
    #expect(diagnostics.publication.subtreeRootCount == 1)
    #expect(diagnostics.publication.invalidatedIdentityCount == 1)
    #expect(diagnostics.publication.unmappedInvalidatedIdentityCount == 0)
    #expect(liveRegistrations.actionRegistry?.hasHandler(identity: bodyIdentity) == true)
    #expect(
      liveRegistrations.defaultFocusRegistry?.snapshot().candidates.map(\.identity)
        == [bodyIdentity]
    )
    #expect(
      liveRegistrations.focusBindingRegistry?.snapshot().map(\.identity)
        == [bodyIdentity]
    )
    #expect(
      Set(
        liveRegistrations.lifecycleRegistry?
          .snapshot()
          .appearRegistrations
          .values
          .map(\.identity) ?? []
      ) == [bodyIdentity]
    )
    #expect(
      liveRegistrations.taskRegistry?.registration(for: bodyIdentity)?.descriptor
        == testPortalTaskDescriptor(for: bodyIdentity)
    )
    #expect(
      liveRegistrations.commandRegistry?
        .keyCommand(at: bodyIdentity, matching: binding)?
        .description == "Updated"
    )
    #expect(
      liveRegistrations.commandRegistry?.dispatch(
        key: binding,
        along: [portalRootIdentity, bodyIdentity]
      ) == true
    )
    #expect(liveRegistrations.actionRegistry?.dispatch(identity: bodyIdentity) == true)
    #expect(updatedCommandCounter.count == 1)
    #expect(originalCommandCounter.count == 0)
    #expect(actionCounter.count == 1)
    #expect(lifecycleCounter.count == 0)
  }

  @Test(
    "characterization: mapped invalidation without graph-local dirt falls back to root evaluation")
  func mappedInvalidationWithoutDirtyCauseFallsBackToRootEvaluation() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child")))
        ]
      )
    )

    var rootEvaluations = 0
    var childEvaluations = 0
    graph.setRootEvaluator(rootIdentity: rootIdentity) {
      rootEvaluations += 1
    }
    graph.setEvaluator(for: childIdentity) {
      childEvaluations += 1
    }

    graph.beginFrame()
    graph.invalidate([childIdentity])

    #expect(graph.evaluateDirtyNodes() == false)
    #expect(rootEvaluations == 1)
    #expect(childEvaluations == 0)
  }

  @Test("disabled selective evaluation diagnostics keep invalidation samples")
  func disabledSelectiveEvaluationDiagnosticsKeepInvalidationSamples() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let unknownIdentity = testIdentity("Detached", "Child")

    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child")))
        ]
      )
    )

    let diagnostics = graph.disabledSelectiveEvaluationPlanDiagnostics(
      invalidatedIdentities: [childIdentity, unknownIdentity],
      selectiveEvaluationDisabledReasons: [
        "pressed_changed",
        "root_invalidated",
      ]
    )

    #expect(diagnostics.result == "nil_selective_evaluation_disabled")
    #expect(diagnostics.frontierRootCount == 0)
    #expect(diagnostics.invalidatedIdentityCount == 2)
    #expect(diagnostics.unmappedInvalidatedIdentityCount == 1)
    #expect(diagnostics.unmappedInvalidatedIdentitySample == [unknownIdentity])
    #expect(
      diagnostics.selectiveEvaluationDisabledReasons == [
        "pressed_changed",
        "root_invalidated",
      ]
    )
  }

  @Test("ViewNodeID is stable for live identities and reminted after removal")
  func viewNodeIDTracksRuntimeLifetime() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")

    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(
            identity: childIdentity,
            kind: .view(.init("Child"))
          )
        ]
      )
    )
    let firstIDs = graph.debugTotalStateSnapshot().nodeIDByIdentity
    let firstRootID = firstIDs[rootIdentity]
    let firstChildID = firstIDs[childIdentity]

    #expect(firstRootID != nil)
    #expect(firstChildID != nil)
    #expect(firstRootID != firstChildID)

    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(
            identity: childIdentity,
            kind: .view(.init("Child"))
          )
        ]
      )
    )
    let reappliedIDs = graph.debugTotalStateSnapshot().nodeIDByIdentity
    #expect(reappliedIDs[rootIdentity] == firstRootID)
    #expect(reappliedIDs[childIdentity] == firstChildID)

    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root
      )
    )
    _ = graph.applySnapshot(
      ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(
            identity: childIdentity,
            kind: .view(.init("Child"))
          )
        ]
      )
    )

    let remountedIDs = graph.debugTotalStateSnapshot().nodeIDByIdentity
    #expect(remountedIDs[rootIdentity] == firstRootID)
    #expect(remountedIDs[childIdentity] != firstChildID)
  }

  @Test("dependency indices reindex when a node's reads change")
  func dependencyIndicesReindexOnReevaluation() throws {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let environmentKeyA = ObjectIdentifier(DependencyKeyA.self)
    let environmentKeyB = ObjectIdentifier(DependencyKeyB.self)
    let observableBox = DependencyObservableBox()
    let observableID = ObjectIdentifier(observableBox)

    graph.beginFrame()
    let node = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let stateKey = StateSlotKey(owner: node.ownerLifetimeID, ordinal: 0)
    _ = node.stateSlot(ordinal: 0, seed: 0)
    node.recordEnvironmentRead(environmentKeyA)
    node.recordObservableRead(observableID)
    graph.finishEvaluation(
      node,
      resolved: ResolvedNode(identity: rootIdentity, kind: .root),
      accessedStateSlots: 1
    )

    let initialDependencies = try #require(graph.dependencies(for: rootIdentity))
    #expect(initialDependencies.stateSlotReads == [stateKey])
    #expect(initialDependencies.environmentReads == [environmentKeyA])
    #expect(initialDependencies.observableReads == [observableID])
    #expect(graph.stateDependentIdentities(for: stateKey) == [rootIdentity])
    #expect(graph.environmentDependentIdentities(for: environmentKeyA) == [rootIdentity])
    #expect(graph.observableDependentIdentities(for: observableID) == [rootIdentity])

    graph.beginFrame()
    let reevaluatedNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    reevaluatedNode.recordEnvironmentRead(environmentKeyB)
    graph.finishEvaluation(
      reevaluatedNode,
      resolved: ResolvedNode(identity: rootIdentity, kind: .root),
      accessedStateSlots: 0
    )

    let updatedDependencies = try #require(graph.dependencies(for: rootIdentity))
    #expect(updatedDependencies.stateSlotReads.isEmpty)
    #expect(updatedDependencies.environmentReads == [environmentKeyB])
    #expect(updatedDependencies.observableReads.isEmpty)
    #expect(graph.stateDependentIdentities(for: stateKey).isEmpty)
    #expect(graph.environmentDependentIdentities(for: environmentKeyA).isEmpty)
    #expect(graph.environmentDependentIdentities(for: environmentKeyB) == [rootIdentity])
    #expect(graph.observableDependentIdentities(for: observableID).isEmpty)
  }

  @Test("dependency indices are removed when a subtree is pruned")
  func dependencyIndicesClearOnSubtreeRemoval() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let environmentKey = ObjectIdentifier(DependencyKeyA.self)

    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let childNode = graph.beginEvaluation(identity: childIdentity, invalidator: nil)
    childNode.recordEnvironmentRead(environmentKey)
    graph.finishEvaluation(
      childNode,
      resolved: ResolvedNode(identity: childIdentity, kind: .view(.init("Child"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child")))
        ]
      ),
      accessedStateSlots: 0
    )

    #expect(graph.environmentDependentIdentities(for: environmentKey) == [childIdentity])

    graph.beginFrame()
    let updatedRootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    graph.finishEvaluation(
      updatedRootNode,
      resolved: ResolvedNode(identity: rootIdentity, kind: .root),
      accessedStateSlots: 0
    )

    #expect(graph.environmentDependentIdentities(for: environmentKey).isEmpty)
    #expect(graph.dependencies(for: childIdentity) == nil)
  }

  @Test("state writes route to the current reader lifetime after raw node ID reuse")
  func stateReaderLifetimeAfterRollback() {
    let graph = ViewGraph()
    graph.beginFrame()
    let owner = graph.prepareDynamicPropertyUpdate(identity: testIdentity("Owner"))
    let baseline = graph.makeCheckpoint()

    func captureReader(of ordinal: Int) -> ViewNode {
      let identity = testIdentity("Reader")
      let reader = graph.beginEvaluation(identity: identity, invalidator: nil)
      ViewNodeContext.withValue(reader) { _ = owner.stateSlot(ordinal: ordinal, seed: 0) }
      graph.finishEvaluation(
        reader, resolved: ResolvedNode(identity: identity, kind: .view(.text)),
        accessedStateSlots: 0)
      return reader
    }

    let discarded = captureReader(of: 0)
    owner.setStateSlot(ordinal: 0, value: 1)
    #expect(discarded.isDirty)
    graph.restoreCheckpoint(baseline)
    let current = captureReader(of: 1)
    #expect(current.viewNodeID == discarded.viewNodeID)
    #expect(current.ownerLifetimeID != discarded.ownerLifetimeID)

    owner.setStateSlot(ordinal: 0, value: 2)
    #expect(!current.isDirty)
    owner.setStateSlot(ordinal: 1, value: 3)
    #expect(current.isDirty)
  }

  @Test("checkpoint restores shared dependency buckets after reindex and subtree removal")
  func populatedDependencyIndexRoundTrips() throws {
    let graph = ViewGraph()
    let root = testIdentity("Root")
    let changing = testIdentity("Root", "Changing")
    let departing = testIdentity("Root", "Departing")
    let stable = testIdentity("Root", "Stable")
    let owner = graph.prepareDynamicPropertyUpdate(identity: root)
    let slot = StateSlotKey(owner: owner.ownerLifetimeID, ordinal: 0)
    let readKey = ObjectIdentifier(DependencyKeyA.self)
    let writtenKey = ObjectIdentifier(DependencyKeyB.self)
    let model = DependencyObservableBox()
    let token = ObjectIdentifier(model)

    seedDependencyGraph(
      graph: graph, rootIdentity: root, childIdentities: [changing, departing, stable]
    ) {
      identity, node in
      ViewNodeContext.withValue(node) { _ = owner.stateSlot(ordinal: 0, seed: 7) }
      node.recordEnvironmentRead(readKey)
      node.recordObservableRead(token)
      node.recordEnvironmentWrite(writtenKey)
      if identity == departing { node.recordEnvironmentWrite(readKey) }
    }
    let baseline = graph.makeCheckpoint()
    let changed = try #require(graph.nodeIfExists(for: changing))
    let removed = try #require(graph.nodeIfExists(for: departing))
    let kept = try #require(graph.nodeIfExists(for: stable))
    let readers = [changed, removed, kept]
    let nodeIDs = Set(readers.map(\.viewNodeID))
    let readerLifetimes = Set(readers.map(\.ownerLifetimeID))

    graph.beginFrame()
    let parent = graph.beginEvaluation(identity: root, invalidator: nil)
    let child = graph.beginEvaluation(identity: changing, invalidator: nil)
    child.recordEnvironmentRead(writtenKey)
    graph.finishEvaluation(child, resolved: child.committed, accessedStateSlots: 0)
    graph.finishEvaluation(
      parent,
      resolved: ResolvedNode(
        identity: root, kind: .root, children: [child.committed, kept.committed]),
      accessedStateSlots: 0
    )

    let draft = graph.makeCheckpoint().dependencyIndex
    #expect(graph.nodeIfExists(for: departing) == nil)
    #expect(draft.stateSlotDependents == [slot: [kept.ownerLifetimeID]])
    #expect(
      draft.environmentDependents == [readKey: [kept.viewNodeID], writtenKey: [changed.viewNodeID]])
    #expect(draft.observableDependents == [token: [kept.viewNodeID]])
    #expect(draft.environmentKeyWriters == [writtenKey: [kept.viewNodeID]])

    graph.restoreCheckpoint(baseline)
    for index in [baseline.dependencyIndex, graph.makeCheckpoint().dependencyIndex] {
      #expect(index.stateSlotDependents == [slot: readerLifetimes])
      #expect(index.environmentDependents == [readKey: nodeIDs])
      #expect(index.observableDependents == [token: nodeIDs])
      #expect(index.environmentKeyWriters == [writtenKey: nodeIDs, readKey: [removed.viewNodeID]])
    }
  }

  @Test("environment invalidation reevaluates only readers of the changed key")
  func environmentInvalidationUsesDependencyIndices() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let readerIdentity = testIdentity("Root", "Reader")
    let unrelatedIdentity = testIdentity("Root", "Unrelated")
    let environmentKey = ObjectIdentifier(DependencyKeyA.self)

    seedDependencyGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      childIdentities: [readerIdentity, unrelatedIdentity]
    ) { identity, node in
      if identity == readerIdentity {
        node.recordEnvironmentRead(environmentKey)
      }
    }

    var rootEvaluations = 0
    var readerEvaluations = 0
    var unrelatedEvaluations = 0
    graph.setRootEvaluator(rootIdentity: rootIdentity) {
      rootEvaluations += 1
    }
    graph.setEvaluator(for: readerIdentity) {
      readerEvaluations += 1
    }
    graph.setEvaluator(for: unrelatedIdentity) {
      unrelatedEvaluations += 1
    }

    graph.beginFrame()
    graph.invalidateEnvironmentReaders(
      within: [rootIdentity],
      changedKeys: [environmentKey]
    )
    let usedDirtyFrontier = graph.evaluateDirtyNodes()

    #expect(usedDirtyFrontier)
    #expect(rootEvaluations == 0)
    #expect(readerEvaluations == 1)
    #expect(unrelatedEvaluations == 0)
  }

  @Test("precise observation firing spares same-object peer readers")
  func preciseObservationFiringSparesPeerReaders() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let triggeringIdentity = testIdentity("Root", "Triggering")
    let peerIdentity = testIdentity("Root", "Peer")
    let unrelatedIdentity = testIdentity("Root", "Unrelated")
    let sharedObservable = DependencyObservableBox()
    let unrelatedObservable = DependencyObservableBox()
    let sharedObservableID = ObjectIdentifier(sharedObservable)
    let unrelatedObservableID = ObjectIdentifier(unrelatedObservable)

    seedDependencyGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      childIdentities: [triggeringIdentity, peerIdentity, unrelatedIdentity]
    ) { identity, node in
      switch identity {
      case triggeringIdentity, peerIdentity:
        node.recordObservableRead(sharedObservableID)
      case unrelatedIdentity:
        node.recordObservableRead(unrelatedObservableID)
      default:
        break
      }
    }

    // Precondition: both readers share the object token (a legacy object-token
    // union would have dirtied the peer too); precise firing dirties only the
    // node whose tracking pass read the mutated property.
    #expect(
      graph.observableDependentIdentities(for: sharedObservableID) == [
        triggeringIdentity, peerIdentity,
      ])

    var rootEvaluations = 0
    var triggeringEvaluations = 0
    var peerEvaluations = 0
    var unrelatedEvaluations = 0
    graph.setRootEvaluator(rootIdentity: rootIdentity) {
      rootEvaluations += 1
    }
    graph.setEvaluator(for: triggeringIdentity) {
      triggeringEvaluations += 1
    }
    graph.setEvaluator(for: peerIdentity) {
      peerEvaluations += 1
    }
    graph.setEvaluator(for: unrelatedIdentity) {
      unrelatedEvaluations += 1
    }

    graph.beginFrame()
    graph.invalidate([triggeringIdentity])
    graph.queueDirtyForObservationChange(observedBy: triggeringIdentity)
    let usedDirtyFrontier = graph.evaluateDirtyNodes()

    #expect(usedDirtyFrontier)
    #expect(rootEvaluations == 0)
    // The genuine reader of the mutated property still re-resolves...
    #expect(triggeringEvaluations == 1)
    // ...but its same-object peer that read a *different* property is spared
    // (legacy union would re-resolve it: peerEvaluations == 1).
    #expect(peerEvaluations == 0)
    #expect(unrelatedEvaluations == 0)
  }

  @Test("observable and environment fan-out use separate reverse indices")
  func observableEnvironmentInvalidationUsesObjectTokensSeparateFromEnvironmentKeys() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let triggeringIdentity = testIdentity("Root", "Triggering")
    let peerIdentity = testIdentity("Root", "Peer")
    let unrelatedIdentity = testIdentity("Root", "Unrelated")
    let environmentKey = ObjectIdentifier(DependencyKeyA.self)
    let sharedObservable = DependencyObservableBox()
    let unrelatedObservable = DependencyObservableBox()
    let sharedObservableID = ObjectIdentifier(sharedObservable)
    let unrelatedObservableID = ObjectIdentifier(unrelatedObservable)

    seedDependencyGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      childIdentities: [triggeringIdentity, peerIdentity, unrelatedIdentity]
    ) { identity, node in
      node.recordEnvironmentRead(environmentKey)
      switch identity {
      case triggeringIdentity, peerIdentity:
        node.recordObservableRead(sharedObservableID)
      case unrelatedIdentity:
        node.recordObservableRead(unrelatedObservableID)
      default:
        break
      }
    }

    #expect(
      graph.environmentDependentIdentities(for: environmentKey) == [
        triggeringIdentity,
        peerIdentity,
        unrelatedIdentity,
      ]
    )
    #expect(
      graph.observableDependentIdentities(for: sharedObservableID) == [
        triggeringIdentity,
        peerIdentity,
      ]
    )

    var rootEvaluations = 0
    var triggeringEvaluations = 0
    var peerEvaluations = 0
    var unrelatedEvaluations = 0
    graph.setRootEvaluator(rootIdentity: rootIdentity) {
      rootEvaluations += 1
    }
    graph.setEvaluator(for: triggeringIdentity) {
      triggeringEvaluations += 1
    }
    graph.setEvaluator(for: peerIdentity) {
      peerEvaluations += 1
    }
    graph.setEvaluator(for: unrelatedIdentity) {
      unrelatedEvaluations += 1
    }

    graph.beginFrame()
    graph.invalidate([triggeringIdentity])
    graph.queueDirtyForObservationChange(observedBy: triggeringIdentity)
    let usedDirtyFrontier = graph.evaluateDirtyNodes()

    #expect(usedDirtyFrontier)
    #expect(rootEvaluations == 0)
    #expect(triggeringEvaluations == 1)
    // Precise firing dirties only the triggering reader; the same-object peer is
    // spared, and the environment-key index is a separate axis untouched here.
    #expect(peerEvaluations == 0)
    #expect(unrelatedEvaluations == 0)
  }

  @Test("runtime registration restore includes command and drop handlers")
  func runtimeRegistrationRestoreIncludesCommandAndDropHandlers() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let binding = KeyBinding(key: .character("s"), modifiers: .ctrl)
    let commandCounter = RegistrationCounter()
    let dropCounter = RegistrationCounter()

    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let childNode = graph.beginEvaluation(identity: childIdentity, invalidator: nil)
    childNode.recordCommandRegistration(
      CommandRegistrySnapshot(
        keyCommandsByScope: [
          childIdentity: [
            binding: RegisteredKeyCommand(
              binding: binding,
              description: "Save",
              isEnabled: true,
              action: { commandCounter.increment() }
            )
          ]
        ]
      )
    )
    childNode.recordDropDestinationRegistration(
      DropDestinationRegistrySnapshot(
        handlersByScope: [
          childIdentity: { _, _ in
            dropCounter.increment()
            return true
          }
        ]
      )
    )
    graph.finishEvaluation(
      childNode,
      resolved: ResolvedNode(identity: childIdentity, kind: .view(.init("Child"))),
      accessedStateSlots: 0
    )
    graph.finishEvaluation(
      rootNode,
      resolved: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: childIdentity, kind: .view(.init("Child")))
        ]
      ),
      accessedStateSlots: 0
    )
    let snapshot = graph.snapshot(rootIdentity: rootIdentity)
    let commandRegistry = CommandRegistry()
    let dropDestinationRegistry = DropDestinationRegistry()
    let registrations = RuntimeRegistrationSet(
      commandRegistry: commandRegistry,
      dropDestinationRegistry: dropDestinationRegistry
    )

    graph.restoreRuntimeRegistrations(
      for: snapshot,
      into: registrations
    )

    #expect(commandRegistry.dispatch(key: binding, along: [rootIdentity, childIdentity]))
    #expect(commandCounter.count == 1)
    #expect(
      dropDestinationRegistry.dispatch(
        paths: [DroppedPath("/tmp/example")],
        along: [rootIdentity, childIdentity]
      )
    )
    #expect(dropCounter.count == 1)
  }

  @Test("runtime registration restore includes same-structural-path command and drop handlers")
  func runtimeRegistrationRestoreIncludesSameStructuralPathCommandAndDropHandlers() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let targetIdentity = testIdentity("Root", "Target")
    let contributorIdentity = testIdentity("Root", "Contributor")
    let structuralPath = StructuralPath(identity: testIdentity("Root", "Slot"))
    let binding = KeyBinding(key: .character("a"), modifiers: .ctrl)
    let commandCounter = RegistrationCounter()
    let dropCounter = RegistrationCounter()

    graph.beginFrame()
    let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
    let targetNode = graph.beginEvaluation(identity: targetIdentity, invalidator: nil)
    graph.finishEvaluation(
      targetNode,
      resolved: ResolvedNode(
        identity: targetIdentity,
        structuralPath: structuralPath,
        kind: .view(.init("Target"))
      ),
      accessedStateSlots: 0
    )
    let contributorNode = graph.beginEvaluation(identity: contributorIdentity, invalidator: nil)
    contributorNode.recordCommandRegistration(
      CommandRegistrySnapshot(
        keyCommandsByScope: [
          contributorIdentity: [
            binding: RegisteredKeyCommand(
              binding: binding,
              description: "Contributor",
              isEnabled: true,
              action: { commandCounter.increment() }
            )
          ]
        ]
      )
    )
    contributorNode.recordDropDestinationRegistration(
      DropDestinationRegistrySnapshot(
        handlersByScope: [
          contributorIdentity: { _, _ in
            dropCounter.increment()
            return true
          }
        ]
      )
    )
    graph.finishEvaluation(
      contributorNode,
      resolved: ResolvedNode(
        identity: targetIdentity,
        structuralPath: structuralPath,
        kind: .view(.init("Target"))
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
            identity: targetIdentity,
            structuralPath: structuralPath,
            kind: .view(.init("Target"))
          )
        ]
      ),
      accessedStateSlots: 0
    )
    let snapshot = graph.snapshot(rootIdentity: rootIdentity)
    let registrations = RuntimeRegistrationSet.scratch()

    graph.restoreRuntimeRegistrations(
      for: snapshot,
      into: registrations
    )

    #expect(
      registrations.commandRegistry?.keyCommand(
        at: contributorIdentity,
        matching: binding
      ) != nil
    )
    #expect(
      registrations.commandRegistry?.dispatch(
        key: binding,
        along: [rootIdentity, contributorIdentity]
      ) == true
    )
    #expect(commandCounter.count == 1)
    #expect(
      registrations.dropDestinationRegistry?.dispatch(
        paths: [DroppedPath("/tmp/contributor.txt")],
        along: [rootIdentity, contributorIdentity]
      ) == true
    )
    #expect(dropCounter.count == 1)
  }

  @Test("view graph frame draft commit restores from committed graph")
  func viewGraphFrameDraftCommitRestoresFromCommittedGraph() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let targetIdentity = testIdentity("Root", "Target")
    let contributorIdentity = testIdentity("Root", "Contributor")
    let originalBinding = KeyBinding(key: .character("o"), modifiers: .ctrl)
    let draftBinding = KeyBinding(key: .character("d"), modifiers: .ctrl)
    let originalCounter = RegistrationCounter()
    let draftCounter = RegistrationCounter()

    seedStructuralPathContributorCommandGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      targetIdentity: targetIdentity,
      contributorIdentity: contributorIdentity,
      binding: originalBinding,
      description: "Original",
      counter: originalCounter
    )
    let resolved = graph.snapshot(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)
    #expect(
      liveRegistrations.commandRegistry?.keyCommand(
        at: contributorIdentity,
        matching: originalBinding
      ) != nil
    )

    let registrationDraft = FrameHeadRegistrationDraft()
    registrationDraft.draftRegistrations.commandRegistry?.registerKeyCommand(
      at: contributorIdentity,
      binding: draftBinding,
      description: "Draft",
      isEnabled: true
    ) {
      draftCounter.increment()
    }
    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: nil
    )
    graphDraft.recordDirtyEvaluationPlan(nil)
    graphDraft.commitRuntimeRegistrations(from: graph)

    #expect(
      liveRegistrations.commandRegistry?.keyCommand(
        at: contributorIdentity,
        matching: draftBinding
      ) == nil
    )
    #expect(
      liveRegistrations.commandRegistry?.dispatch(
        key: originalBinding,
        along: [rootIdentity, contributorIdentity]
      ) == true
    )
    #expect(originalCounter.count == 1)
    #expect(draftCounter.count == 0)
  }

  @Test("frame draft publication diagnostics describe subtree commit")
  func frameDraftPublicationDiagnosticsDescribeSubtreeCommit() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    // Padding siblings keep the one-node frontier under the half-tree
    // wide-cover escalation threshold: this test pins the SCOPED-restore
    // diagnostics, and in a two-node graph any single-node frontier covers
    // half the live tree and escalates to the fingerprint-delta body instead.
    let paddingIdentities = [
      testIdentity("Root", "PaddingA"),
      testIdentity("Root", "PaddingB"),
    ]
    seedCommandGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      childIdentity: childIdentity,
      binding: KeyBinding(key: .character("x"), modifiers: .ctrl),
      description: "Original",
      counter: RegistrationCounter(),
      paddingSiblingIdentities: paddingIdentities
    )
    let resolved = graph.snapshot(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)
    graph.setEvaluator(for: childIdentity) {}

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)
    graph.recordCommittedRuntimeRegistrationTarget(liveRegistrations.targetIdentity)
    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: graph.makeCheckpoint(),
      publicationDiagnosticsEnabled: true
    )

    graph.beginFrame()
    graph.invalidateAndQueueDirty([childIdentity])
    let dirtyEvaluation = graph.selectiveDirtyEvaluationPlanWithDiagnostics(
      invalidatedIdentities: [childIdentity]
    )
    graphDraft.recordDirtyEvaluationPlan(
      dirtyEvaluation.plan,
      diagnostics: dirtyEvaluation.diagnostics
    )
    graphDraft.recordPreparedCheckpoint(from: graph)

    let diagnostics = graphDraft.commitRuntimeRegistrations(from: graph)

    #expect(diagnostics.publication.publicationMode == "subtrees")
    #expect(diagnostics.publication.dirtyPlanResult == "formed")
    #expect(diagnostics.publication.subtreeRootCount == 1)
    #expect(diagnostics.publication.restoredNodeCount == 1)
    #expect(diagnostics.publication.invalidatedIdentityCount == 1)
    #expect(diagnostics.publication.unmappedInvalidatedIdentityCount == 0)
    #expect(diagnostics.publication.graphCheckpointBaselineNodeCount == 4)
    #expect(diagnostics.publication.graphCheckpointPreparedNodeCount == 4)
    #expect(
      diagnostics.publication.graphCheckpointDirtySubtreeCandidateNodeCount == 1
    )
  }

  @Test("view graph frame draft discard restores graph without live registry mutation")
  func viewGraphFrameDraftDiscardRestoresGraphWithoutLiveRegistryMutation() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let originalBinding = KeyBinding(key: .character("o"), modifiers: .ctrl)
    let draftBinding = KeyBinding(key: .character("d"), modifiers: .ctrl)
    let originalCounter = RegistrationCounter()
    let draftCounter = RegistrationCounter()

    seedCommandGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      childIdentity: childIdentity,
      binding: originalBinding,
      description: "Original",
      counter: originalCounter
    )
    let resolved = graph.snapshot(rootIdentity: rootIdentity)
    _ = graph.finalizeFrame(rootIdentity: rootIdentity, resolved: resolved, placed: nil)

    let liveRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: liveRegistrations)
    let graphDraft = ViewGraphFrameDraft(
      liveRegistrations: liveRegistrations,
      checkpoint: graph.makeCheckpoint()
    )

    graph.beginFrame()
    let childNode = graph.beginEvaluation(identity: childIdentity, invalidator: nil)
    childNode.recordCommandRegistration(
      commandSnapshot(
        identity: childIdentity,
        binding: draftBinding,
        description: "Draft",
        counter: draftCounter
      )
    )
    graph.finishEvaluation(
      childNode,
      resolved: ResolvedNode(identity: childIdentity, kind: .view(.init("Child"))),
      accessedStateSlots: 0
    )
    let childNodeID = graph.debugTotalStateSnapshot().nodeIDByIdentity[childIdentity]!
    graphDraft.recordDirtyEvaluationPlan(
      .init(frontierNodeIDs: [childNodeID], frontierIdentities: [childIdentity])
    )

    graphDraft.discard(from: graph)

    #expect(
      liveRegistrations.commandRegistry?.keyCommand(
        at: childIdentity,
        matching: draftBinding
      ) == nil
    )
    #expect(
      liveRegistrations.commandRegistry?.dispatch(
        key: originalBinding,
        along: [rootIdentity, childIdentity]
      ) == true
    )
    #expect(originalCounter.count == 1)

    let restoredRegistrations = RuntimeRegistrationSet.scratch()
    graph.restoreCurrentFrameRuntimeRegistrations(into: restoredRegistrations)
    #expect(
      restoredRegistrations.commandRegistry?.keyCommand(
        at: childIdentity,
        matching: draftBinding
      ) == nil
    )
    #expect(
      restoredRegistrations.commandRegistry?.keyCommand(
        at: childIdentity,
        matching: originalBinding
      ) != nil
    )
    #expect(draftCounter.count == 0)
  }

  @Test("checkpoint restore reverts command registration changes")
  func checkpointRestoreRevertsCommandRegistrationChanges() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let childIdentity = testIdentity("Root", "Child")
    let originalBinding = KeyBinding(key: .character("o"), modifiers: .ctrl)
    let draftBinding = KeyBinding(key: .character("d"), modifiers: .ctrl)
    let originalCounter = RegistrationCounter()
    let draftCounter = RegistrationCounter()

    seedCommandGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      childIdentity: childIdentity,
      binding: originalBinding,
      description: "Original",
      counter: originalCounter
    )
    let checkpoint = graph.makeCheckpoint()

    graph.beginFrame()
    let childNode = graph.beginEvaluation(identity: childIdentity, invalidator: nil)
    childNode.recordCommandRegistration(
      commandSnapshot(
        identity: childIdentity,
        binding: draftBinding,
        description: "Draft",
        counter: draftCounter
      )
    )
    graph.finishEvaluation(
      childNode,
      resolved: ResolvedNode(identity: childIdentity, kind: .view(.init("Child"))),
      accessedStateSlots: 0
    )

    graph.restoreCheckpoint(checkpoint)

    let snapshot = graph.snapshot(rootIdentity: rootIdentity)
    let registrations = RuntimeRegistrationSet.scratch()
    graph.restoreRuntimeRegistrations(
      for: snapshot,
      into: registrations
    )

    #expect(
      registrations.commandRegistry?.keyCommand(
        at: childIdentity,
        matching: originalBinding
      ) != nil
    )
    #expect(
      registrations.commandRegistry?.keyCommand(
        at: childIdentity,
        matching: draftBinding
      ) == nil
    )
    #expect(
      registrations.commandRegistry?.dispatch(
        key: originalBinding,
        along: [rootIdentity, childIdentity]
      ) == true
    )
    #expect(originalCounter.count == 1)
    #expect(draftCounter.count == 0)
  }

  @Test("checkpoint restore preserves same-structural-path registration restore")
  func checkpointRestorePreservesSameStructuralPathRegistrationRestore() {
    let graph = ViewGraph()
    let rootIdentity = testIdentity("Root")
    let targetIdentity = testIdentity("Root", "Target")
    let contributorIdentity = testIdentity("Root", "Contributor")
    let structuralPath = StructuralPath(identity: testIdentity("Root", "Slot"))
    let originalBinding = KeyBinding(key: .character("o"), modifiers: .ctrl)
    let draftBinding = KeyBinding(key: .character("d"), modifiers: .ctrl)
    let originalCounter = RegistrationCounter()
    let draftCounter = RegistrationCounter()

    seedStructuralPathContributorCommandGraph(
      graph: graph,
      rootIdentity: rootIdentity,
      targetIdentity: targetIdentity,
      contributorIdentity: contributorIdentity,
      binding: originalBinding,
      description: "Original",
      counter: originalCounter
    )
    let checkpoint = graph.makeCheckpoint()

    graph.beginFrame()
    let contributorNode = graph.beginEvaluation(identity: contributorIdentity, invalidator: nil)
    contributorNode.recordCommandRegistration(
      commandSnapshot(
        identity: contributorIdentity,
        binding: draftBinding,
        description: "Draft",
        counter: draftCounter
      )
    )
    graph.finishEvaluation(
      contributorNode,
      resolved: ResolvedNode(
        identity: targetIdentity,
        structuralPath: structuralPath,
        kind: .view(.init("Target"))
      ),
      accessedStateSlots: 0
    )

    graph.restoreCheckpoint(checkpoint)

    let snapshot = graph.snapshot(rootIdentity: rootIdentity)
    let registrations = RuntimeRegistrationSet.scratch()
    graph.restoreRuntimeRegistrations(
      for: snapshot,
      into: registrations
    )

    #expect(
      registrations.commandRegistry?.keyCommand(
        at: contributorIdentity,
        matching: originalBinding
      ) != nil
    )
    #expect(
      registrations.commandRegistry?.keyCommand(
        at: contributorIdentity,
        matching: draftBinding
      ) == nil
    )
    #expect(
      registrations.commandRegistry?.dispatch(
        key: originalBinding,
        along: [rootIdentity, contributorIdentity]
      ) == true
    )
    #expect(originalCounter.count == 1)
    #expect(draftCounter.count == 0)
  }

  @Test("a frame ID is not issued again after its frame was discarded")
  func frameIDDoesNotRepeatAfterADiscardedFrame() {
    let graph = ViewGraph()
    graph.beginFrame()
    let committedFrameID = graph.resolvePassID
    let checkpoint = graph.makeCheckpoint()

    // A frame head starts the next frame, and the frame is then discarded: the
    // checkpoint restore puts the graph back to the committed frame.
    graph.beginFrame()
    let discardedFrameID = graph.resolvePassID
    #expect(discardedFrameID != committedFrameID)
    graph.restoreCheckpoint(checkpoint)

    // The value is checkpointed: between frames the graph names the frame its
    // state belongs to.
    #expect(graph.resolvePassID == committedFrameID)

    // The next frame must not get the discarded frame's ID. Anything the
    // discarded frame stamped with its ID would otherwise match this frame.
    graph.beginFrame()
    #expect(graph.resolvePassID != discardedFrameID)
    #expect(graph.resolvePassID > discardedFrameID)
  }

  @Test("frame IDs keep rising across repeated discards and a commit")
  func frameIDsRiseAcrossRepeatedDiscards() {
    let graph = ViewGraph()
    graph.beginFrame()
    var issued: [UInt64] = [graph.resolvePassID]
    let checkpoint = graph.makeCheckpoint()

    for _ in 0..<3 {
      graph.beginFrame()
      issued.append(graph.resolvePassID)
      graph.restoreCheckpoint(checkpoint)
    }
    // A frame that is kept, not discarded.
    graph.beginFrame()
    issued.append(graph.resolvePassID)
    graph.beginFrame()
    issued.append(graph.resolvePassID)

    #expect(Set(issued).count == issued.count)
    #expect(issued == issued.sorted())
  }
}

private enum DependencyKeyA {}
private enum DependencyKeyB {}

private final class DependencyObservableBox {}

@MainActor
private final class RegistrationCounter {
  private(set) var count = 0

  func increment() {
    count += 1
  }
}

@MainActor
private func commandSnapshot(
  identity: Identity,
  binding: KeyBinding,
  description: String,
  counter: RegistrationCounter
) -> CommandRegistrySnapshot {
  CommandRegistrySnapshot(
    keyCommandsByScope: [
      identity: [
        binding: RegisteredKeyCommand(
          binding: binding,
          description: description,
          isEnabled: true,
          action: { counter.increment() }
        )
      ]
    ]
  )
}

@MainActor
private func seedCommandGraph(
  graph: ViewGraph,
  rootIdentity: Identity,
  childIdentity: Identity,
  binding: KeyBinding,
  description: String,
  counter: RegistrationCounter,
  paddingSiblingIdentities: [Identity] = []
) {
  graph.beginFrame()
  let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
  let childNode = graph.beginEvaluation(identity: childIdentity, invalidator: nil)
  childNode.recordCommandRegistration(
    commandSnapshot(
      identity: childIdentity,
      binding: binding,
      description: description,
      counter: counter
    )
  )
  graph.finishEvaluation(
    childNode,
    resolved: ResolvedNode(identity: childIdentity, kind: .view(.init("Child"))),
    accessedStateSlots: 0
  )
  for paddingIdentity in paddingSiblingIdentities {
    let paddingNode = graph.beginEvaluation(identity: paddingIdentity, invalidator: nil)
    graph.finishEvaluation(
      paddingNode,
      resolved: ResolvedNode(identity: paddingIdentity, kind: .view(.padding)),
      accessedStateSlots: 0
    )
  }
  graph.finishEvaluation(
    rootNode,
    resolved: ResolvedNode(
      identity: rootIdentity,
      kind: .root,
      children: [ResolvedNode(identity: childIdentity, kind: .view(.init("Child")))]
        + paddingSiblingIdentities.map { ResolvedNode(identity: $0, kind: .view(.padding)) }
    ),
    accessedStateSlots: 0
  )
  _ = graph.snapshot(rootIdentity: rootIdentity)
}

@MainActor
private func seedContainerGraph(
  graph: ViewGraph,
  rootIdentity: Identity,
  containerIdentity: Identity
) {
  graph.beginFrame()
  let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
  let containerNode = graph.beginEvaluation(identity: containerIdentity, invalidator: nil)
  graph.finishEvaluation(
    containerNode,
    resolved: ResolvedNode(identity: containerIdentity, kind: .view(.init("Container"))),
    accessedStateSlots: 0
  )
  graph.finishEvaluation(
    rootNode,
    resolved: ResolvedNode(
      identity: rootIdentity,
      kind: .root,
      children: [ResolvedNode(identity: containerIdentity, kind: .view(.init("Container")))]
    ),
    accessedStateSlots: 0
  )
  _ = graph.snapshot(rootIdentity: rootIdentity)
}

private func testPresentationPortalRootIdentity() -> Identity {
  Identity(components: ["__TerminalUIPortalHost", "Root"])
}

private func testPresentationPortalBodyIdentity(
  portalRootIdentity: Identity,
  entryID: String = "sheet"
) -> Identity {
  testPresentationPortalEntryIdentity(
    portalRootIdentity: portalRootIdentity,
    entryID: entryID
  )
  .child(.named("body"))
}

private func testPresentationPortalEntryIdentity(
  portalRootIdentity: Identity,
  entryID: String = "sheet"
) -> Identity {
  testPresentationOverlayHostIdentity(portalRootIdentity: portalRootIdentity)
    .child(.init(rawValue: "entry:\(entryID)"))
}

private func testPresentationOverlayHostIdentity(
  portalRootIdentity: Identity
) -> Identity {
  portalRootIdentity
    .child(.named("PortalHost"))
    .child(.named("overlays"))
}

@MainActor
private func seedPortalGraph(
  graph: ViewGraph,
  portalRootIdentity: Identity,
  bodyIdentity: Identity
) {
  let hostIdentity = portalRootIdentity.child(.named("PortalHost"))
  let overlaysIdentity = hostIdentity.child(.named("overlays"))
  let entryIdentity = bodyIdentity.parent!

  graph.beginFrame()
  let rootNode = graph.beginEvaluation(identity: portalRootIdentity, invalidator: nil)
  let hostNode = graph.beginEvaluation(identity: hostIdentity, invalidator: nil)
  let overlaysNode = graph.beginEvaluation(identity: overlaysIdentity, invalidator: nil)
  let entryNode = graph.beginEvaluation(identity: entryIdentity, invalidator: nil)
  let bodyNode = graph.beginEvaluation(identity: bodyIdentity, invalidator: nil)
  graph.finishEvaluation(
    bodyNode,
    resolved: ResolvedNode(identity: bodyIdentity, kind: .view(.init("SheetBody"))),
    accessedStateSlots: 0
  )
  graph.finishEvaluation(
    entryNode,
    resolved: ResolvedNode(
      identity: entryIdentity,
      kind: .view(.init("Sheet")),
      children: [
        ResolvedNode(identity: bodyIdentity, kind: .view(.init("SheetBody")))
      ]
    ),
    accessedStateSlots: 0
  )
  graph.finishEvaluation(
    overlaysNode,
    resolved: ResolvedNode(
      identity: overlaysIdentity,
      kind: .view(.overlayStackOverlays),
      children: [
        ResolvedNode(
          identity: entryIdentity,
          kind: .view(.init("Sheet")),
          children: [
            ResolvedNode(identity: bodyIdentity, kind: .view(.init("SheetBody")))
          ]
        )
      ]
    ),
    accessedStateSlots: 0
  )
  graph.finishEvaluation(
    hostNode,
    resolved: ResolvedNode(
      identity: hostIdentity,
      kind: .view(.init("PortalHost")),
      children: [
        ResolvedNode(
          identity: overlaysIdentity,
          kind: .view(.overlayStackOverlays),
          children: [
            ResolvedNode(
              identity: entryIdentity,
              kind: .view(.init("Sheet")),
              children: [
                ResolvedNode(identity: bodyIdentity, kind: .view(.init("SheetBody")))
              ]
            )
          ]
        )
      ]
    ),
    accessedStateSlots: 0
  )
  graph.finishEvaluation(
    rootNode,
    resolved: ResolvedNode(
      identity: portalRootIdentity,
      kind: .view(.presentationPortalRoot),
      children: [
        ResolvedNode(
          identity: hostIdentity,
          kind: .view(.init("PortalHost")),
          children: [
            ResolvedNode(
              identity: overlaysIdentity,
              kind: .view(.overlayStackOverlays),
              children: [
                ResolvedNode(
                  identity: entryIdentity,
                  kind: .view(.init("Sheet")),
                  children: [
                    ResolvedNode(identity: bodyIdentity, kind: .view(.init("SheetBody")))
                  ]
                )
              ]
            )
          ]
        )
      ]
    ),
    accessedStateSlots: 0
  )
  _ = graph.snapshot(rootIdentity: portalRootIdentity)
}

@MainActor
private func seedPortalRegistrationGraph(
  graph: ViewGraph,
  portalRootIdentity: Identity,
  bodyIdentity: Identity,
  binding: KeyBinding,
  commandDescription: String,
  commandCounter: RegistrationCounter,
  actionCounter: RegistrationCounter,
  lifecycleCounter: RegistrationCounter,
  namespace: MatchedGeometryNamespace
) {
  seedPortalGraph(
    graph: graph,
    portalRootIdentity: portalRootIdentity,
    bodyIdentity: bodyIdentity
  )
  let bodyNode = graph.nodeForIdentity(bodyIdentity)!
  recordPortalRuntimeRegistrations(
    on: bodyNode,
    identity: bodyIdentity,
    binding: binding,
    commandDescription: commandDescription,
    commandCounter: commandCounter,
    actionCounter: actionCounter,
    lifecycleCounter: lifecycleCounter,
    namespace: namespace
  )
}

@MainActor
private func recordPortalRuntimeRegistrations(
  on node: ViewNode,
  identity: Identity,
  binding: KeyBinding,
  commandDescription: String,
  commandCounter: RegistrationCounter,
  actionCounter: RegistrationCounter,
  lifecycleCounter: RegistrationCounter,
  namespace: MatchedGeometryNamespace
) {
  node.beginRegistrationCapture()
  defer {
    node.endRegistrationCapture()
  }

  node.recordActionRegistration(
    identity: identity,
    handler: {
      actionCounter.increment()
      return true
    },
    followUpInvalidationIdentity: nil
  )
  node.recordDefaultFocus(
    DefaultFocusCandidateRegistrationSnapshot(namespace: namespace, identity: identity)
  )
  node.recordFocusBindingRegistration(
    FocusBindingRegistrationSnapshot(
      identity: identity,
      bindingKey: FocusBindingKey(
        owner: node.stateOwnerHandle,
        suffix: .stateSlot(ordinal: 0)
      ),
      hasPendingRequest: false,
      isSelected: false,
      applyRuntimeFocus: { _ in false }
    )
  )
  node.recordLifecycleAppearRegistration(
    LifecycleHandlerRegistration(
      identity: identity,
      key: LifecycleHandlerKey(
        ownerNodeID: node.viewNodeID,
        suffix: .appear(ordinal: 0)
      )
    ) {
      lifecycleCounter.increment()
    }
  )
  node.recordTaskRegistration(
    identity: identity,
    registration: TaskRegistration(
      descriptor: testPortalTaskDescriptor(for: identity),
      operation: {}
    )
  )
  node.recordCommandRegistration(
    commandSnapshot(
      identity: identity,
      binding: binding,
      description: commandDescription,
      counter: commandCounter
    )
  )
}

private func testPortalTaskDescriptor(
  for identity: Identity
) -> TaskDescriptor {
  TaskDescriptor(id: "task-\(identity.path)", priority: .medium)
}

@MainActor
private func seedStructuralPathContributorCommandGraph(
  graph: ViewGraph,
  rootIdentity: Identity,
  targetIdentity: Identity,
  contributorIdentity: Identity,
  binding: KeyBinding,
  description: String,
  counter: RegistrationCounter
) {
  let structuralPath = StructuralPath(identity: testIdentity("Root", "Slot"))

  graph.beginFrame()
  let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
  let targetNode = graph.beginEvaluation(identity: targetIdentity, invalidator: nil)
  graph.finishEvaluation(
    targetNode,
    resolved: ResolvedNode(
      identity: targetIdentity,
      structuralPath: structuralPath,
      kind: .view(.init("Target"))
    ),
    accessedStateSlots: 0
  )
  let contributorNode = graph.beginEvaluation(identity: contributorIdentity, invalidator: nil)
  contributorNode.recordCommandRegistration(
    commandSnapshot(
      identity: contributorIdentity,
      binding: binding,
      description: description,
      counter: counter
    )
  )
  graph.finishEvaluation(
    contributorNode,
    resolved: ResolvedNode(
      identity: targetIdentity,
      structuralPath: structuralPath,
      kind: .view(.init("Target"))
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
          identity: targetIdentity,
          structuralPath: structuralPath,
          kind: .view(.init("Target"))
        )
      ]
    ),
    accessedStateSlots: 0
  )
  _ = graph.snapshot(rootIdentity: rootIdentity)
}

@MainActor
private func seedDependencyGraph(
  graph: ViewGraph,
  rootIdentity: Identity,
  childIdentities: [Identity],
  configureChild: (Identity, ViewNode) -> Void = { _, _ in }
) {
  graph.beginFrame()
  let rootNode = graph.beginEvaluation(identity: rootIdentity, invalidator: nil)
  let childSnapshots = childIdentities.map { identity -> ResolvedNode in
    let childNode = graph.beginEvaluation(identity: identity, invalidator: nil)
    let kindName = identity.lastComponent?.rawValue ?? "Child"
    configureChild(identity, childNode)
    graph.finishEvaluation(
      childNode,
      resolved: ResolvedNode(identity: identity, kind: .view(.init(kindName))),
      accessedStateSlots: 0
    )
    return ResolvedNode(identity: identity, kind: .view(.init(kindName)))
  }
  graph.finishEvaluation(
    rootNode,
    resolved: ResolvedNode(
      identity: rootIdentity,
      kind: .root,
      children: childSnapshots
    ),
    accessedStateSlots: 0
  )
  _ = graph.snapshot(rootIdentity: rootIdentity)
}
