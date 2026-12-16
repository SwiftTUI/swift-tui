import Testing

@testable import SwiftTUIGraph

@MainActor
@Suite("SwiftTUIGraph viewport lifecycle planning stress behavior", .serialized)
struct FrameworkStressViewportLifecyclePlanningTests {
  @Test("T266: unchanged tasks transfer while changed descriptors replace under the new node")
  func t266PartialTaskMigration() {
    let identity = testIdentity("Row")
    let oldID = ViewNodeID(rawValue: 41)
    let newID = ViewNodeID(rawValue: 42)
    let stable = lifecycleTask("stable")
    let oldTask = lifecycleTask("load", priority: .low)
    let newTask = lifecycleTask("load", priority: .high)
    let previous = lifecycleStateNode(
      nodeID: oldID, identity: identity, disappear: ["old"], tasks: [oldTask, stable])
    let plan = lifecyclePlan(
      visible: [
        lifecycleSummary(
          identity,
          metadata: .init(
            appearHandlerIDs: ["appear"], disappearHandlerIDs: ["new"], tasks: [stable, newTask]))
      ],
      previous: [.viewNode(oldID): previous], order: [.viewNode(oldID)],
      nodeIDs: [identity: newID])
    #expect(
      plan.events.map(\.operation) == [
        .taskCancel(oldTask), .taskTransfer(from: oldID, descriptor: stable), .taskStart(newTask),
      ])
    #expect(plan.events.map(\.viewNodeID) == [oldID, newID, newID])
    let departed = lifecyclePlan(
      visible: [], previous: plan.viewportLifecycleNodesByKey,
      order: plan.viewportLifecycleOrder)
    #expect(
      departed.events.map(\.operation) == [
        .taskCancel(stable), .taskCancel(newTask), .disappear(handlerIDs: ["new"]),
      ])
    #expect(departed.events.allSatisfy { $0.viewNodeID == newID })
  }

  @Test("T266: an identity fallback retains task ownership until the node index returns")
  func t266ReverseKeyMigration() {
    let identity = testIdentity("Row")
    let oldID = ViewNodeID(rawValue: 41)
    let newID = ViewNodeID(rawValue: 42)
    let task = lifecycleTask("load")
    let previous = lifecycleStateNode(nodeID: oldID, identity: identity, tasks: [task])
    let visible = [lifecycleSummary(identity, metadata: .init(tasks: [task]))]
    let fallback = lifecyclePlan(
      visible: visible, previous: [.viewNode(oldID): previous], order: [.viewNode(oldID)])
    #expect(fallback.events.isEmpty)
    #expect(fallback.viewportLifecycleNodesByKey[.identity(identity)]?.viewNodeID == oldID)
    let remapped = lifecyclePlan(
      visible: visible, previous: fallback.viewportLifecycleNodesByKey,
      order: fallback.viewportLifecycleOrder, nodeIDs: [identity: newID])
    #expect(remapped.events.map(\.operation) == [.taskTransfer(from: oldID, descriptor: task)])
    #expect(remapped.events.map(\.viewNodeID) == [newID])
  }

  @Test("T266: duplicate prior identities do not pick an arbitrary task owner")
  func t266AmbiguousIdentityDoesNotMigrate() {
    let identity = testIdentity("Duplicate")
    let firstID = ViewNodeID(rawValue: 41)
    let secondID = ViewNodeID(rawValue: 42)
    let newID = ViewNodeID(rawValue: 43)
    let task = lifecycleTask("load")
    let previous: [ViewportLifecycleKey: LifecycleStateNode] = [
      .viewNode(firstID): lifecycleStateNode(nodeID: firstID, identity: identity, tasks: [task]),
      .viewNode(secondID): lifecycleStateNode(nodeID: secondID, identity: identity, tasks: [task]),
    ]
    let plan = lifecyclePlan(
      visible: [lifecycleSummary(identity, metadata: .init(tasks: [task]))],
      previous: previous, order: [.viewNode(firstID), .viewNode(secondID)],
      nodeIDs: [identity: newID])
    #expect(
      plan.events.map(\.operation) == [.taskCancel(task), .taskCancel(task), .taskStart(task)])
    #expect(plan.events.map(\.viewNodeID) == [secondID, firstID, newID])
    let exact = lifecyclePlan(
      visible: [lifecycleSummary(identity, metadata: .init(tasks: [task]))],
      previous: previous, order: [.viewNode(firstID), .viewNode(secondID)],
      nodeIDs: [identity: secondID])
    #expect(exact.events.map(\.operation) == [.taskCancel(task)])
    #expect(exact.events.map(\.viewNodeID) == [firstID])
  }

  @Test("T266: backing node migration does not synthesize reentry")
  func t266NodeSwapDoesNotSynthesizeReentry() {
    let identity = testIdentity("Row")
    let oldID = ViewNodeID(rawValue: 41)
    let newID = ViewNodeID(rawValue: 42)
    let metadata = LifecycleMetadata(
      appearHandlerIDs: ["appear"], disappearHandlerIDs: ["disappear"])
    let previous = lifecycleStateNode(
      nodeID: oldID, identity: identity, appear: ["appear"], disappear: ["disappear"])
    let plan = lifecyclePlan(
      visible: [lifecycleSummary(identity, metadata: metadata)],
      previous: [.viewNode(oldID): previous], order: [.viewNode(oldID)],
      nodeIDs: [identity: newID])
    #expect(plan.events.isEmpty)
    #expect(plan.viewportLifecycleOrder == [.viewNode(newID)])
    #expect(Set(plan.viewportLifecycleNodesByKey.keys) == [.viewNode(newID)])
  }

  @Test("stress viewport lifecycle 001 duplicate stable cancel is emitted once")
  func viewportLifecycle001DuplicateStableCancelIsEmittedOnce() {
    let task = lifecycleTask("load")
    var stableCancels: [LifecycleCommitEntry] = []
    var structuralCancels: [LifecycleCommitEntry] = []
    let starts: [LifecycleCommitEntry] = []

    appendLifecycleCancel(
      task,
      identity: testIdentity("Leaf"),
      isStructural: false,
      stableCancels: &stableCancels,
      structuralCancels: &structuralCancels,
      starts: starts
    )
    appendLifecycleCancel(
      task,
      identity: testIdentity("Leaf"),
      isStructural: false,
      stableCancels: &stableCancels,
      structuralCancels: &structuralCancels,
      starts: starts
    )

    #expect(stableCancels.count == 1)
    #expect(structuralCancels.isEmpty)
  }

  @Test("stress viewport lifecycle 002 cancel deduplicates across stable and structural buffers")
  func viewportLifecycle002CancelDeduplicatesAcrossBuffers() {
    let task = lifecycleTask("load")
    var stableCancels: [LifecycleCommitEntry] = []
    var structuralCancels: [LifecycleCommitEntry] = []
    let starts: [LifecycleCommitEntry] = []

    appendLifecycleCancel(
      task,
      identity: testIdentity("Leaf"),
      isStructural: false,
      stableCancels: &stableCancels,
      structuralCancels: &structuralCancels,
      starts: starts
    )
    appendLifecycleCancel(
      task,
      identity: testIdentity("Leaf"),
      isStructural: true,
      stableCancels: &stableCancels,
      structuralCancels: &structuralCancels,
      starts: starts
    )

    #expect(stableCancels.count == 1)
    #expect(structuralCancels.isEmpty)
  }

  @Test("stress viewport lifecycle 003 duplicate task start is emitted once")
  func viewportLifecycle003DuplicateTaskStartIsEmittedOnce() {
    let task = lifecycleTask("load")
    var starts: [LifecycleCommitEntry] = []

    appendLifecycleStart(
      task,
      identity: testIdentity("Leaf"),
      starts: &starts
    )
    appendLifecycleStart(
      task,
      identity: testIdentity("Leaf"),
      starts: &starts
    )

    #expect(starts.count == 1)
  }

  @Test("stress viewport lifecycle 004 cancel and start for same task both survive")
  func viewportLifecycle004CancelAndStartForSameTaskBothSurvive() {
    let task = lifecycleTask("load")
    var stableCancels: [LifecycleCommitEntry] = []
    var structuralCancels: [LifecycleCommitEntry] = []
    var starts: [LifecycleCommitEntry] = []
    let identity = testIdentity("Leaf")

    appendLifecycleCancel(
      task,
      identity: identity,
      isStructural: false,
      stableCancels: &stableCancels,
      structuralCancels: &structuralCancels,
      starts: starts
    )
    appendLifecycleStart(
      task,
      identity: identity,
      starts: &starts
    )

    #expect(stableCancels.map(\.operation) == [.taskCancel(task)])
    #expect(starts.map(\.operation) == [.taskStart(task)])
  }

  /// The counter-demo RippleLayer double start (2026-08-06): a host node
  /// whose committed root aliases a branch node's identity emits the same
  /// task start the branch node's appearing arm already emitted, differing
  /// only in `viewNodeID` (the identity index re-aliases mid-frame). The
  /// start arm merges per (identity, descriptor) and keeps the latest
  /// non-nil node key — one dispatch per mount, keyed where cancels will
  /// look.
  @Test("stress viewport lifecycle 026 cross-node duplicate start merges to latest node key")
  func viewportLifecycle026CrossNodeDuplicateStartMergesToLatestNodeKey() {
    let task = lifecycleTask("load")
    var starts: [LifecycleCommitEntry] = []
    let identity = testIdentity("Leaf")

    appendLifecycleStart(
      task,
      viewNodeID: ViewNodeID(rawValue: 1),
      identity: identity,
      starts: &starts
    )
    appendLifecycleStart(
      task,
      viewNodeID: ViewNodeID(rawValue: 2),
      identity: identity,
      starts: &starts
    )
    appendLifecycleStart(
      task,
      viewNodeID: nil,
      identity: identity,
      starts: &starts
    )

    #expect(starts.count == 1)
    #expect(starts.first?.viewNodeID == ViewNodeID(rawValue: 2))
    #expect(starts.first?.operation == .taskStart(task))
  }

  @Test("stress viewport lifecycle 005 equal task operations keep distinct node owners")
  func viewportLifecycle005EqualTaskOperationsKeepDistinctNodeOwners() {
    let task = lifecycleTask("load")
    var stableCancels: [LifecycleCommitEntry] = []
    var structuralCancels: [LifecycleCommitEntry] = []
    let starts: [LifecycleCommitEntry] = []
    let identity = testIdentity("Leaf")

    appendLifecycleCancel(
      task,
      viewNodeID: ViewNodeID(rawValue: 1),
      identity: identity,
      isStructural: false,
      stableCancels: &stableCancels,
      structuralCancels: &structuralCancels,
      starts: starts
    )
    appendLifecycleCancel(
      task,
      viewNodeID: ViewNodeID(rawValue: 2),
      identity: identity,
      isStructural: false,
      stableCancels: &stableCancels,
      structuralCancels: &structuralCancels,
      starts: starts
    )

    #expect(stableCancels.map(\.viewNodeID) == [ViewNodeID(rawValue: 1), ViewNodeID(rawValue: 2)])
  }

  @Test("stress viewport lifecycle 006 equal task operations keep distinct identities")
  func viewportLifecycle006EqualTaskOperationsKeepDistinctIdentities() {
    let task = lifecycleTask("load")
    var stableCancels: [LifecycleCommitEntry] = []
    var structuralCancels: [LifecycleCommitEntry] = []
    let starts: [LifecycleCommitEntry] = []
    let nodeID = ViewNodeID(rawValue: 1)

    appendLifecycleCancel(
      task,
      viewNodeID: nodeID,
      identity: testIdentity("A"),
      isStructural: false,
      stableCancels: &stableCancels,
      structuralCancels: &structuralCancels,
      starts: starts
    )
    appendLifecycleCancel(
      task,
      viewNodeID: nodeID,
      identity: testIdentity("B"),
      isStructural: false,
      stableCancels: &stableCancels,
      structuralCancels: &structuralCancels,
      starts: starts
    )

    #expect(stableCancels.map(\.identity) == [testIdentity("A"), testIdentity("B")])
  }

  @Test("stress viewport lifecycle 007 live distinct owner suppresses child lifecycle")
  func viewportLifecycle007LiveDistinctOwnerSuppressesChildLifecycle() {
    let child = lifecycleViewNode(1, "Child")

    let emits = ViewGraphLifecycleEventCollector.nodeEmitsOwnLifecycleEvents(
      child,
      ownerNodeID: ViewNodeID(rawValue: 2),
      ownerExists: true
    )

    #expect(!emits)
  }

  @Test("stress viewport lifecycle 008 missing owner restores child lifecycle")
  func viewportLifecycle008MissingOwnerRestoresChildLifecycle() {
    let child = lifecycleViewNode(1, "Child")

    let emits = ViewGraphLifecycleEventCollector.nodeEmitsOwnLifecycleEvents(
      child,
      ownerNodeID: ViewNodeID(rawValue: 2),
      ownerExists: false
    )

    #expect(emits)
  }

  @Test("stress viewport lifecycle 009 first visibility appears before task start")
  func viewportLifecycle009FirstVisibilityAppearsBeforeTaskStart() {
    let identity = testIdentity("Row")
    let task = lifecycleTask("load")
    let summary = lifecycleSummary(
      identity,
      metadata: .init(appearHandlerIDs: ["appear"], tasks: [task])
    )

    let plan = lifecyclePlan(visible: [summary])

    #expect(plan.events.map(\.operation) == [.appear(handlerIDs: ["appear"]), .taskStart(task)])
  }

  @Test("stress viewport lifecycle 010 tasks only visibility emits no empty appear")
  func viewportLifecycle010TasksOnlyVisibilityEmitsNoEmptyAppear() {
    let task = lifecycleTask("load")
    let summary = lifecycleSummary(testIdentity("Row"), metadata: .init(tasks: [task]))

    let plan = lifecyclePlan(visible: [summary])

    #expect(plan.events.map(\.operation) == [.taskStart(task)])
  }

  @Test("stress viewport lifecycle 011 departure cancels before disappear")
  func viewportLifecycle011DepartureCancelsBeforeDisappear() {
    let identity = testIdentity("Row")
    let nodeID = ViewNodeID(rawValue: 1)
    let task = lifecycleTask("load")
    let previous = lifecycleStateNode(
      nodeID: nodeID,
      identity: identity,
      disappear: ["disappear"],
      tasks: [task]
    )

    let plan = lifecyclePlan(
      visible: [],
      previous: [.viewNode(nodeID): previous],
      order: [.viewNode(nodeID)]
    )

    #expect(
      plan.events.map(\.operation) == [
        .taskCancel(task),
        .disappear(handlerIDs: ["disappear"]),
      ])
  }

  @Test("stress viewport lifecycle 012 simultaneous departure unwinds reverse order")
  func viewportLifecycle012SimultaneousDepartureUnwindsReverseOrder() {
    let firstID = ViewNodeID(rawValue: 1)
    let secondID = ViewNodeID(rawValue: 2)
    let firstTask = lifecycleTask("first")
    let secondTask = lifecycleTask("second")
    let first = lifecycleStateNode(
      nodeID: firstID,
      identity: testIdentity("First"),
      disappear: ["first-disappear"],
      tasks: [firstTask]
    )
    let second = lifecycleStateNode(
      nodeID: secondID,
      identity: testIdentity("Second"),
      disappear: ["second-disappear"],
      tasks: [secondTask]
    )

    let plan = lifecyclePlan(
      visible: [],
      previous: [.viewNode(firstID): first, .viewNode(secondID): second],
      order: [.viewNode(firstID), .viewNode(secondID)]
    )

    #expect(
      plan.events.map(\.identity) == [
        second.identity,
        first.identity,
        second.identity,
        first.identity,
      ])
    #expect(
      plan.events.map(\.operation) == [
        .taskCancel(secondTask),
        .taskCancel(firstTask),
        .disappear(handlerIDs: ["second-disappear"]),
        .disappear(handlerIDs: ["first-disappear"]),
      ])
  }

  @Test("stress viewport lifecycle 013 unchanged visible node emits nothing")
  func viewportLifecycle013UnchangedVisibleNodeEmitsNothing() {
    let identity = testIdentity("Row")
    let nodeID = ViewNodeID(rawValue: 1)
    let task = lifecycleTask("load")
    let metadata = LifecycleMetadata(
      appearHandlerIDs: ["appear"],
      disappearHandlerIDs: ["disappear"],
      tasks: [task]
    )
    let previous = lifecycleStateNode(
      nodeID: nodeID,
      identity: identity,
      appear: ["appear"],
      disappear: ["disappear"],
      tasks: [task]
    )

    let plan = lifecyclePlan(
      visible: [lifecycleSummary(identity, metadata: metadata)],
      previous: [.viewNode(nodeID): previous],
      order: [.viewNode(nodeID)],
      nodeIDs: [identity: nodeID]
    )

    #expect(plan.events.isEmpty)
  }

  @Test("stress viewport lifecycle 014 priority change cancels before replacement start")
  func viewportLifecycle014PriorityChangeCancelsBeforeReplacementStart() {
    let identity = testIdentity("Row")
    let nodeID = ViewNodeID(rawValue: 1)
    let oldTask = lifecycleTask("load", priority: .low)
    let newTask = lifecycleTask("load", priority: .high)
    let previous = lifecycleStateNode(nodeID: nodeID, identity: identity, tasks: [oldTask])

    let plan = lifecyclePlan(
      visible: [lifecycleSummary(identity, metadata: .init(tasks: [newTask]))],
      previous: [.viewNode(nodeID): previous],
      order: [.viewNode(nodeID)],
      nodeIDs: [identity: nodeID]
    )

    #expect(plan.events.map(\.operation) == [.taskCancel(oldTask), .taskStart(newTask)])
  }

  @Test("stress viewport lifecycle 015 partial task replacement preserves source orders")
  func viewportLifecycle015PartialTaskReplacementPreservesSourceOrders() {
    let identity = testIdentity("Row")
    let nodeID = ViewNodeID(rawValue: 1)
    let removedA = lifecycleTask("removed-a")
    let stable = lifecycleTask("stable")
    let removedB = lifecycleTask("removed-b")
    let addedB = lifecycleTask("added-b")
    let addedA = lifecycleTask("added-a")
    let previous = lifecycleStateNode(
      nodeID: nodeID,
      identity: identity,
      tasks: [removedA, stable, removedB]
    )

    let plan = lifecyclePlan(
      visible: [lifecycleSummary(identity, metadata: .init(tasks: [addedB, stable, addedA]))],
      previous: [.viewNode(nodeID): previous],
      order: [.viewNode(nodeID)],
      nodeIDs: [identity: nodeID]
    )

    #expect(
      plan.events.map(\.operation) == [
        .taskCancel(removedA),
        .taskCancel(removedB),
        .taskStart(addedB),
        .taskStart(addedA),
      ])
  }

  @Test("stress viewport lifecycle 016 appear handler replacement does not reappear")
  func viewportLifecycle016AppearHandlerReplacementDoesNotReappear() {
    let identity = testIdentity("Row")
    let nodeID = ViewNodeID(rawValue: 1)
    let previous = lifecycleStateNode(
      nodeID: nodeID,
      identity: identity,
      appear: ["old-appear"]
    )

    let plan = lifecyclePlan(
      visible: [
        lifecycleSummary(identity, metadata: .init(appearHandlerIDs: ["new-appear"]))
      ],
      previous: [.viewNode(nodeID): previous],
      order: [.viewNode(nodeID)],
      nodeIDs: [identity: nodeID]
    )

    #expect(plan.events.isEmpty)
  }

  @Test("stress viewport lifecycle 017 later departure uses current disappear handlers")
  func viewportLifecycle017LaterDepartureUsesCurrentDisappearHandlers() {
    let identity = testIdentity("Row")
    let nodeID = ViewNodeID(rawValue: 1)
    let previous = lifecycleStateNode(
      nodeID: nodeID,
      identity: identity,
      disappear: ["old-disappear"]
    )
    let refreshed = lifecyclePlan(
      visible: [
        lifecycleSummary(identity, metadata: .init(disappearHandlerIDs: ["new-disappear"]))
      ],
      previous: [.viewNode(nodeID): previous],
      order: [.viewNode(nodeID)],
      nodeIDs: [identity: nodeID]
    )

    let departed = lifecyclePlan(
      visible: [],
      previous: refreshed.viewportLifecycleNodesByKey,
      order: refreshed.viewportLifecycleOrder,
      nodeIDs: [identity: nodeID]
    )

    #expect(departed.events.map(\.operation) == [.disappear(handlerIDs: ["new-disappear"])])
  }

  @Test("stress viewport lifecycle 018 empty metadata records no viewport row")
  func viewportLifecycle018EmptyMetadataRecordsNoViewportRow() {
    let summary = lifecycleSummary(testIdentity("Row"), metadata: .init())

    let plan = lifecyclePlan(visible: [summary])

    #expect(plan.events.isEmpty)
    #expect(plan.viewportLifecycleNodesByKey.isEmpty)
    #expect(plan.viewportLifecycleOrder.isEmpty)
  }

  @Test("stress viewport lifecycle 019 nested visible nodes preserve preorder")
  func viewportLifecycle019NestedVisibleNodesPreservePreorder() {
    let parentIdentity = testIdentity("Parent")
    let childIdentity = testIdentity("Parent", "Child")
    let summary = lifecycleSummary(
      parentIdentity,
      metadata: .init(appearHandlerIDs: ["parent"]),
      children: [
        lifecycleSummary(childIdentity, metadata: .init(appearHandlerIDs: ["child"]))
      ]
    )

    let plan = lifecyclePlan(visible: [summary])

    #expect(plan.events.map(\.identity) == [parentIdentity, childIdentity])
    #expect(
      plan.viewportLifecycleOrder == [
        .identity(parentIdentity),
        .identity(childIdentity),
      ])
  }

  @Test("matching resumes after each indexed subtree and ignores unmatched placement")
  func visibleRowsAcrossSiblingContainers() {
    let regular = ResolvedNode(identity: testIdentity("Regular"), kind: .view(.text))
    let resolved = ResolvedNode(
      identity: testIdentity("Root"), kind: .root,
      children: [indexedLifecycleRoot(), regular, indexedLifecycleRoot()])
    let metadata = LifecycleMetadata(appearHandlerIDs: ["appear"])
    let first = testIdentity("First")
    let second = testIdentity("Second")
    let placed = lifecycleRootSummary(children: [
      lifecycleRootSummary(children: [
        lifecycleSummary(first, metadata: metadata)
      ]),
      lifecycleSummary(
        regular.identity, metadata: metadata,
        children: [
          lifecycleSummary(testIdentity("Extra"), metadata: metadata)
        ]),
      lifecycleRootSummary(children: [
        lifecycleSummary(second, metadata: metadata)
      ]),
    ])

    let plan = ViewGraphLifecyclePlanner.plan(
      resolved: resolved, placed: placed, input: lifecycleInput())

    #expect(plan.events.map(\.identity) == [first, second])
  }

  @Test("stress viewport lifecycle 020 indexed barrier without placement emits nothing")
  func viewportLifecycle020IndexedBarrierWithoutPlacementEmitsNothing() {
    let resolved = indexedLifecycleRoot()

    let plan = ViewGraphLifecyclePlanner.plan(
      resolved: resolved,
      placed: nil,
      input: lifecycleInput()
    )

    #expect(plan.events.isEmpty)
    #expect(plan.viewportLifecycleNodesByKey.isEmpty)
  }

  @Test("stress viewport lifecycle 021 indexed barrier trusts placed only descendants")
  func viewportLifecycle021IndexedBarrierTrustsPlacedOnlyDescendants() {
    let identity = testIdentity("PlacedOnly")
    let placed = lifecycleRootSummary(
      children: [lifecycleSummary(identity, metadata: .init(appearHandlerIDs: ["appear"]))]
    )

    let plan = ViewGraphLifecyclePlanner.plan(
      resolved: indexedLifecycleRoot(),
      placed: placed,
      input: lifecycleInput()
    )

    #expect(plan.events.map(\.identity) == [identity])
    #expect(plan.events.map(\.operation) == [.appear(handlerIDs: ["appear"])])
  }

  @Test("stress viewport lifecycle 022 nonindexed tree ignores extra placed children")
  func viewportLifecycle022NonindexedTreeIgnoresExtraPlacedChildren() {
    let resolved = ResolvedNode(identity: testIdentity("Root"), kind: .root)
    let placed = lifecycleRootSummary(
      children: [
        lifecycleSummary(
          testIdentity("Extra"),
          metadata: .init(appearHandlerIDs: ["extra"])
        )
      ]
    )

    let plan = ViewGraphLifecyclePlanner.plan(
      resolved: resolved,
      placed: placed,
      input: lifecycleInput()
    )

    #expect(plan.events.isEmpty)
    #expect(plan.viewportLifecycleNodesByKey.isEmpty)
  }

  @Test("stress viewport lifecycle 023 mapped identity stamps exact node key")
  func viewportLifecycle023MappedIdentityStampsExactNodeKey() {
    let identity = testIdentity("Row")
    let nodeID = ViewNodeID(rawValue: 41)
    let summary = lifecycleSummary(identity, metadata: .init(appearHandlerIDs: ["appear"]))

    let plan = lifecyclePlan(visible: [summary], nodeIDs: [identity: nodeID])

    #expect(plan.events.map(\.viewNodeID) == [nodeID])
    #expect(plan.viewportLifecycleOrder == [.viewNode(nodeID)])
    #expect(plan.viewportLifecycleNodesByKey[.viewNode(nodeID)]?.viewNodeID == nodeID)
  }

  @Test("stress viewport lifecycle 024 unmapped identity uses fallback key")
  func viewportLifecycle024UnmappedIdentityUsesFallbackKey() {
    let identity = testIdentity("Row")
    let summary = lifecycleSummary(identity, metadata: .init(appearHandlerIDs: ["appear"]))

    let plan = lifecyclePlan(visible: [summary])

    #expect(plan.events.map(\.viewNodeID) == [nil])
    #expect(plan.viewportLifecycleOrder == [.identity(identity)])
    #expect(plan.viewportLifecycleNodesByKey[.identity(identity)]?.viewNodeID == nil)
  }

  @Test("stress viewport lifecycle 025 key migration does not synthesize reentry")
  func viewportLifecycle025KeyMigrationDoesNotSynthesizeReentry() {
    let identity = testIdentity("Row")
    let nodeID = ViewNodeID(rawValue: 41)
    let task = lifecycleTask("load")
    let metadata = LifecycleMetadata(
      appearHandlerIDs: ["appear"],
      disappearHandlerIDs: ["disappear"],
      tasks: [task]
    )
    let previous = lifecycleStateNode(
      identity: identity,
      appear: ["appear"],
      disappear: ["disappear"],
      tasks: [task]
    )

    let plan = lifecyclePlan(
      visible: [lifecycleSummary(identity, metadata: metadata)],
      previous: [.identity(identity): previous],
      order: [.identity(identity)],
      nodeIDs: [identity: nodeID]
    )

    #expect(plan.events.isEmpty)
    #expect(plan.viewportLifecycleOrder == [.viewNode(nodeID)])
    #expect(Set(plan.viewportLifecycleNodesByKey.keys) == [.viewNode(nodeID)])
  }
}

@MainActor
private func appendLifecycleCancel(
  _ task: TaskDescriptor,
  viewNodeID: ViewNodeID? = nil,
  identity: Identity,
  isStructural: Bool,
  stableCancels: inout [LifecycleCommitEntry],
  structuralCancels: inout [LifecycleCommitEntry],
  starts: [LifecycleCommitEntry]
) {
  var buffers = ViewGraph.LifecycleEventBuffers()
  buffers.stableTaskCancelEvents = stableCancels
  buffers.structuralTaskCancelEvents = structuralCancels
  buffers.stableTaskStartEvents = starts
  ViewGraphLifecycleEventCollector.appendTaskCancelEvent(
    viewNodeID: viewNodeID,
    identity: identity,
    task: task,
    isStructural: isStructural,
    buffers: &buffers
  )
  stableCancels = buffers.stableTaskCancelEvents
  structuralCancels = buffers.structuralTaskCancelEvents
}

@MainActor
private func appendLifecycleStart(
  _ task: TaskDescriptor,
  viewNodeID: ViewNodeID? = nil,
  identity: Identity,
  starts: inout [LifecycleCommitEntry]
) {
  ViewGraphLifecycleEventCollector.appendTaskStartEvent(
    viewNodeID: viewNodeID,
    identity: identity,
    task: task,
    stableTaskStartEvents: &starts
  )
}

@MainActor
private func lifecycleViewNode(
  _ rawID: UInt64,
  _ components: String...
) -> ViewNode {
  ViewNode(
    viewNodeID: ViewNodeID(rawValue: rawID),
    identity: Identity(components: components)
  )
}

private func lifecycleTask(
  _ id: String,
  priority: ViewTaskPriority = .medium
) -> TaskDescriptor {
  TaskDescriptor(id: id, priority: priority)
}

private func lifecycleStateNode(
  nodeID: ViewNodeID? = nil,
  identity: Identity,
  appear: [String] = [],
  disappear: [String] = [],
  tasks: [TaskDescriptor] = []
) -> LifecycleStateNode {
  LifecycleStateNode(
    viewNodeID: nodeID,
    identity: identity,
    appearHandlerIDs: appear.map(LifecycleHandlerID.legacy),
    disappearHandlerIDs: disappear.map(LifecycleHandlerID.legacy),
    tasks: tasks
  )
}

private func lifecycleSummary(
  _ identity: Identity,
  metadata: LifecycleMetadata,
  children: [ViewportVisibilitySummary] = []
) -> ViewportVisibilitySummary {
  var entries = [
    ViewportVisibilitySummary.Entry(
      depth: 0, identity: identity, lifecycleMetadata: metadata)
  ]
  for child in children {
    for entry in child.entries {
      entries.append(
        .init(
          depth: entry.depth + 1, identity: entry.identity,
          lifecycleMetadata: entry.lifecycleMetadata))
    }
  }
  return ViewportVisibilitySummary(entries: entries)
}

private func lifecycleRootSummary(
  children: [ViewportVisibilitySummary]
) -> ViewportVisibilitySummary {
  lifecycleSummary(testIdentity("Root"), metadata: .init(), children: children)
}

private func indexedLifecycleRoot() -> ResolvedNode {
  let rootIdentity = testIdentity("Root")
  return ResolvedNode(
    identity: rootIdentity,
    kind: .root,
    indexedChildSource: IndexedChildSourceSnapshot(
      identityRoot: rootIdentity,
      measurementSignature: .init(elementPaths: ["stress-lifecycle"]),
      children: []
    )
  )
}

private func lifecycleInput(
  previous: [ViewportLifecycleKey: LifecycleStateNode] = [:],
  order: [ViewportLifecycleKey] = [],
  nodeIDs: [Identity: ViewNodeID] = [:]
) -> ViewGraphLifecyclePlanningInput {
  ViewGraphLifecyclePlanningInput(
    viewportLifecycleNodesByKey: previous,
    viewportLifecycleOrder: order,
    nodeIDByIdentity: nodeIDs,
    changeHandlerIDsByIdentity: [],
    stableTaskCancelEvents: [],
    stableTaskStartEvents: [],
    structuralAppearEvents: [],
    structuralTaskCancelEvents: [],
    structuralDisappearEvents: []
  )
}

@MainActor
private func lifecyclePlan(
  visible: [ViewportVisibilitySummary],
  previous: [ViewportLifecycleKey: LifecycleStateNode] = [:],
  order: [ViewportLifecycleKey] = [],
  nodeIDs: [Identity: ViewNodeID] = [:]
) -> ViewGraphFrameLifecycleEventPlan {
  ViewGraphLifecyclePlanner.plan(
    resolved: indexedLifecycleRoot(),
    placed: lifecycleRootSummary(children: visible),
    input: lifecycleInput(previous: previous, order: order, nodeIDs: nodeIDs)
  )
}
