import Testing

@testable import SwiftTUIGraph

@Suite(.serialized)
struct StateSlotTests {
  @Test("stored-value tokens distinguish writes even when equality omits an ID")
  func valueIdentityTracksStoresAndBranches() {
    struct PartialEquality: Equatable {
      var id: Int
      static func == (lhs: Self, rhs: Self) -> Bool { true }
    }
    var slot = AnyStateSlot(PartialEquality(id: 1))
    let baseline = slot
    #expect(slot.valueIdentity === baseline.valueIdentity)
    let firstChange = slot.set(PartialEquality(id: 2))
    #expect(!firstChange)
    let discarded = slot.valueIdentity
    #expect(discarded !== baseline.valueIdentity)
    slot = baseline
    #expect(slot.valueIdentity === baseline.valueIdentity)
    let secondChange = slot.set(PartialEquality(id: 3))
    #expect(!secondChange)
    #expect(slot.valueIdentity !== discarded)
    #expect(slot.value(as: PartialEquality.self).id == 3)
  }

  @Test("equatable state slot preserves type and reports real changes")
  func equatableStateSlotTracksChanges() {
    var slot = AnyStateSlot(1)

    let initial: Int = slot.value(as: Int.self)
    let unchanged = slot.set(1)
    let changed = slot.set(2)
    let updated: Int = slot.value(as: Int.self)

    #expect(initial == 1)
    #expect(!unchanged)
    #expect(changed)
    #expect(updated == 2)
  }

  @Test("uninitialized slot can be filled lazily")
  func uninitializedSlotInitializesLazily() {
    var slot = AnyStateSlot()
    slot.initializeIfNeeded(with: "hello")

    let value: String = slot.value(as: String.self)
    #expect(value == "hello")
  }

  @Test("overlay restoration onto a vanished owner raises the drop alarm; live owners restore")
  @MainActor
  func overlayRestorationOntoVanishedOwnerRaisesDropAlarm() {
    // F93: the state-mutation overlay carries in-flight user writes across a
    // discarded async frame draft. A vanished owner used to drop the write
    // with no signal — the F63/F43 lost-write class. The drop now raises
    // `stateSlotRestorationDropCount`; a live owner's restoration must be
    // unaffected by a dropped sibling entry.
    let graph = ViewGraph()
    graph.beginFrame()
    let identity = testIdentity("Root", "Owner")
    let node = graph.beginEvaluation(identity: identity, invalidator: nil)

    let probeEnabled = SoundnessProbeConfiguration.isEnabled
    let dropCount = SoundnessProbeConfiguration.stateSlotRestorationDropCount
    let traceEnabled = SoundnessProbeConfiguration.isTraceEnabled
    let detail = SoundnessProbeConfiguration.lastViolationDetail
    let detailsByKind = SoundnessProbeConfiguration.lastViolationDetailByKind
    defer {
      SoundnessProbeConfiguration.isEnabled = probeEnabled
      SoundnessProbeConfiguration.isTraceEnabled = traceEnabled
      SoundnessProbeConfiguration.stateSlotRestorationDropCount = dropCount
      SoundnessProbeConfiguration.lastViolationDetail = detail
      SoundnessProbeConfiguration.lastViolationDetailByKind = detailsByKind
    }
    SoundnessProbeConfiguration.isEnabled = false
    SoundnessProbeConfiguration.isTraceEnabled = false

    let liveKey = StateMutationSlotKey(
      key: GraphStateSlotKey(owner: node.ownerLifetimeID, ordinal: 0)
    )
    let vanishedKey = StateMutationSlotKey(
      key: GraphStateSlotKey(owner: NodeOwnerLifetimeID(rawValue: 999_999), ordinal: 0)
    )
    graph.applyStateMutationOverlay(
      ViewGraph.StateMutationOverlay(
        stateSlots: [liveKey: AnyStateSlot(7), vanishedKey: AnyStateSlot(9)],
        invalidatedOwnerLifetimeIDs: [],
        graphLocalDirtyOwnerLifetimeIDs: [],
        stateMutationKeys: [],
        stateMutationOwnerLifetimeIDsByKey: [:]
      )
    )

    #expect(SoundnessProbeConfiguration.stateSlotRestorationDropCount == dropCount + 1)
    #expect(
      SoundnessProbeConfiguration.lastViolationDetail?.contains("no longer exists") == true
    )
    #expect(
      node.stateSlot(ordinal: 0, seed: 0) == 7,
      "a dropped sibling entry must not disturb the live owner's restoration"
    )
  }

  @Test("overlay capture carries baseline owners and excludes draft-minted owners")
  @MainActor
  func overlayCaptureExcludesDraftMintedOwners() {
    // Gallery fuzzer find (2026-07-16, `--tab animations`, zero input): a
    // `@Namespace` allocation — a resolve-time lazy state write into a node
    // minted by the pending draft — was carried across the draft's discard,
    // and its vanished owner tripped the F93 drop alarm on every boot of an
    // animating tab. Input events dispatch against committed trees, so a
    // draft-minted owner's write is never preservable: capture must skip it
    // (the replayed resolve regenerates it), while a baseline-present
    // owner's in-flight write must still restore alarm-free.
    let graph = ViewGraph()
    graph.beginFrame()
    let baselineNode = graph.beginEvaluation(
      identity: testIdentity("Root", "Stable"),
      invalidator: nil
    )
    let baselineSeed: Int = 1
    _ = baselineNode.stateSlot(ordinal: 0, seed: baselineSeed)
    let checkpoint = graph.makeCheckpoint()

    let draftNode = graph.beginEvaluation(
      identity: testIdentity("Root", "DraftMinted"),
      invalidator: nil
    )
    let draftSeed: Int = 5
    _ = draftNode.stateSlot(ordinal: 0, seed: draftSeed)
    baselineNode.restoreStateSlot(ordinal: 0, slot: AnyStateSlot(42))
    graph.queueDirtyForStateChange(
      GraphStateSlotKey(owner: baselineNode.ownerLifetimeID, ordinal: 0)
    )
    draftNode.restoreStateSlot(ordinal: 0, slot: AnyStateSlot(99))
    graph.queueDirtyForStateChange(
      GraphStateSlotKey(owner: draftNode.ownerLifetimeID, ordinal: 0)
    )

    let overlay = graph.stateMutationOverlay(restorableInto: checkpoint)
    let baselineKey = StateMutationSlotKey(
      key: GraphStateSlotKey(owner: baselineNode.ownerLifetimeID, ordinal: 0)
    )
    let draftKey = StateMutationSlotKey(
      key: GraphStateSlotKey(owner: draftNode.ownerLifetimeID, ordinal: 0)
    )
    #expect(overlay.stateSlots[baselineKey] != nil)
    #expect(
      overlay.stateSlots.keys.allSatisfy {
        $0.key.owner == baselineNode.ownerLifetimeID
      },
      "the overlay must preserve exact owner currency, not raw node IDs"
    )
    #expect(
      overlay.stateSlots[draftKey] == nil,
      "a draft-minted owner's write must die with the draft, not ride the overlay"
    )

    let dropCount = SoundnessProbeConfiguration.stateSlotRestorationDropCount
    let detail = SoundnessProbeConfiguration.lastViolationDetail
    let detailsByKind = SoundnessProbeConfiguration.lastViolationDetailByKind
    defer {
      SoundnessProbeConfiguration.stateSlotRestorationDropCount = dropCount
      SoundnessProbeConfiguration.lastViolationDetail = detail
      SoundnessProbeConfiguration.lastViolationDetailByKind = detailsByKind
    }
    _ = graph.restoreCheckpoint(checkpoint)
    #expect(
      graph.nodeForOwnerLifetimeID(baselineNode.ownerLifetimeID) === baselineNode,
      "checkpoint restore must reinstall the same owner lifetime route"
    )
    graph.applyStateMutationOverlay(overlay)

    #expect(
      SoundnessProbeConfiguration.stateSlotRestorationDropCount == dropCount,
      "a baseline-filtered overlay must apply without tripping the drop alarm"
    )
    let restoredOwner = graph.nodeIfExists(for: baselineNode.viewNodeID)
    #expect(restoredOwner != nil)
    var restoredValue: Int = -1
    if let restoredOwner {
      let sentinel: Int = -1
      restoredValue = restoredOwner.stateSlot(ordinal: 0, seed: sentinel)
    }
    #expect(
      restoredValue == 42,
      "the baseline owner's in-flight write must survive the restore"
    )
  }

  @Test("overlay application unions the dirty and invalidation bookkeeping")
  @MainActor
  func overlayApplicationUnionsBookkeeping() {
    // F112 (pairs with the F93 drop-alarm test): the overlay's whole point
    // is carrying in-flight invalidation intent across a discarded draft —
    // the slot restore without the set unions would restore values that
    // nothing re-evaluates.
    let graph = ViewGraph()
    graph.beginFrame()
    let identity = testIdentity("Root", "Owner")
    let node = graph.beginEvaluation(identity: identity, invalidator: nil)
    let key = GraphStateSlotKey(owner: node.ownerLifetimeID, ordinal: 0)

    graph.applyStateMutationOverlay(
      ViewGraph.StateMutationOverlay(
        stateSlots: [:],
        invalidatedOwnerLifetimeIDs: [node.ownerLifetimeID],
        graphLocalDirtyOwnerLifetimeIDs: [node.ownerLifetimeID],
        stateMutationKeys: [key],
        stateMutationOwnerLifetimeIDsByKey: [key: [node.ownerLifetimeID]]
      )
    )

    #expect(graph.invalidatedNodeIDs.contains(node.viewNodeID))
    #expect(graph.graphLocalDirtyNodeIDs.contains(node.viewNodeID))
    #expect(graph.stateMutationKeys.contains(key))
    #expect(
      graph.stateMutationOwnerLifetimeIDsByKey[key]?.contains(node.ownerLifetimeID) == true
    )
  }
}

/// Pins the `.task(id:)` identity-slot contract (F112): the slot's stable
/// label is what keeps an unchanged `.task(id:)` from being cancelled and
/// restarted every pass — the stale-seed `.task` regression family.
@MainActor
@Suite("Task descriptor identity slots")
struct TaskDescriptorIdentitySlotTests {
  @Test("an unchanged id value keeps its stable label across passes")
  func unchangedValueKeepsLabel() {
    let graph = ViewGraph()
    graph.beginFrame()
    let node = graph.beginEvaluation(identity: testIdentity("Root", "Tasker"), invalidator: nil)

    let first = graph.taskDescriptorIdentityToken(for: node.viewNodeID, ordinal: 0, value: 42)
    let second = graph.taskDescriptorIdentityToken(for: node.viewNodeID, ordinal: 0, value: 42)
    #expect(first == second, "an unchanged id must not plan a cancel + restart")
  }

  @Test("a changed id value mints a new label")
  func changedValueMintsNewLabel() {
    let graph = ViewGraph()
    graph.beginFrame()
    let node = graph.beginEvaluation(identity: testIdentity("Root", "Tasker"), invalidator: nil)

    let first = graph.taskDescriptorIdentityToken(for: node.viewNodeID, ordinal: 0, value: 1)
    let second = graph.taskDescriptorIdentityToken(for: node.viewNodeID, ordinal: 0, value: 2)
    #expect(first != second)
  }

  @Test("a same-looking value of a different type mints a new label")
  func typeConfusionMintsNewLabel() {
    let graph = ViewGraph()
    graph.beginFrame()
    let node = graph.beginEvaluation(identity: testIdentity("Root", "Tasker"), invalidator: nil)

    let intLabel = graph.taskDescriptorIdentityToken(for: node.viewNodeID, ordinal: 0, value: 1)
    let stringLabel = graph.taskDescriptorIdentityToken(
      for: node.viewNodeID, ordinal: 0, value: "1"
    )
    #expect(intLabel != stringLabel, "the slot's type-erased equality must not cross types")
  }

  @Test("ordinals on one node hold independent slots")
  func ordinalsAreIndependent() {
    let graph = ViewGraph()
    graph.beginFrame()
    let node = graph.beginEvaluation(identity: testIdentity("Root", "Tasker"), invalidator: nil)

    let zero = graph.taskDescriptorIdentityToken(for: node.viewNodeID, ordinal: 0, value: 7)
    let one = graph.taskDescriptorIdentityToken(for: node.viewNodeID, ordinal: 1, value: 7)
    #expect(zero != one, "two .task(id:) modifiers on one node must not share a slot")
    // Both remain stable on re-query.
    #expect(graph.taskDescriptorIdentityToken(for: node.viewNodeID, ordinal: 0, value: 7) == zero)
    #expect(graph.taskDescriptorIdentityToken(for: node.viewNodeID, ordinal: 1, value: 7) == one)
  }

  @Test("checkpoint restore preserves nested owner and ordinal buckets")
  func checkpointRestorePreservesNestedBuckets() {
    let graph = ViewGraph()
    let firstOwner = ViewNodeID(rawValue: 101)
    let secondOwner = ViewNodeID(rawValue: 202)
    let firstZero = graph.taskDescriptorIdentityToken(
      for: firstOwner, ordinal: 0, value: "first-zero"
    )
    let firstOne = graph.taskDescriptorIdentityToken(
      for: firstOwner, ordinal: 1, value: "first-one"
    )
    let secondZero = graph.taskDescriptorIdentityToken(
      for: secondOwner, ordinal: 0, value: "second-zero"
    )
    let checkpoint = graph.makeCheckpoint()

    #expect(
      graph.taskDescriptorIdentityToken(
        for: firstOwner, ordinal: 0, value: "mutated-first-zero"
      ) != firstZero
    )
    #expect(
      graph.taskDescriptorIdentityToken(
        for: firstOwner, ordinal: 1, value: "mutated-first-one"
      ) != firstOne
    )
    graph.removeTaskDescriptorSlots(ownedBy: secondOwner)
    #expect(
      graph.taskDescriptorIdentityToken(
        for: secondOwner, ordinal: 0, value: "replacement-second-zero"
      ) != secondZero
    )

    graph.restoreCheckpoint(checkpoint)

    #expect(
      graph.taskDescriptorIdentityToken(
        for: firstOwner, ordinal: 0, value: "first-zero"
      ) == firstZero
    )
    #expect(
      graph.taskDescriptorIdentityToken(
        for: firstOwner, ordinal: 1, value: "first-one"
      ) == firstOne
    )
    #expect(
      graph.taskDescriptorIdentityToken(
        for: secondOwner, ordinal: 0, value: "second-zero"
      ) == secondZero
    )
  }
}
