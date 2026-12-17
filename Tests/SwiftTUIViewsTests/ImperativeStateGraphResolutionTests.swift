import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph
@testable import SwiftTUIViews

/// Proves the imperative `@State` resolution path that fixes the gallery "Logo
/// Breaker" footgun: a read or write that fires *outside* a resolve pass (a
/// `.task` loop, a gesture callback) reaches the graph-backed state slot even
/// when the body never read that property — so no per-box seed can go stale.
///
/// The end-to-end behavior is pinned by `TaskReadsUnbodiedStateTests`; these
/// tests isolate the mechanism. Since plan 2026-08-20-001 Stage 5 the
/// imperative tier serves only exactly-known bindings — the carried capture
/// or the dispatch snapshot's exact recorded owner — so this suite pins both
/// halves: the exact tier lands reads and writes on the owner's graph slot,
/// and every shape the deleted guessing tiers (ancestor walk, sole live
/// binding, imperative mint) used to serve now REFUSES loudly instead of
/// forking or borrowing state. A retired graph scope still falls back to the
/// seed instead of leaking another session's state.
@MainActor
struct ImperativeStateGraphResolutionTests {
  /// Smuggles the imperative authoring snapshot captured during resolve out to
  /// the test, the way `TaskLifecycleModifier` captures it for a `.task`.
  @MainActor
  final class CapturedSnapshot {
    var snapshot: ImperativeStateOwnerScopeSnapshot?
  }

  /// A view whose body **never reads** `flag` (it appears only in the imperative
  /// accessors below), reproducing the shape that left `LogoTab.isDragging`
  /// stale. The slot ordinal is pinned so the test can inspect the graph slot
  /// directly.
  private struct BodyNeverReadsFlagProbe: View {
    static let flagColumn: UInt = 7

    @State private var flag: Bool
    let captured: CapturedSnapshot

    init(captured: CapturedSnapshot, column: UInt = Self.flagColumn) {
      _flag = State(initialValue: false, line: 0, column: column)
      self.captured = captured
    }

    var body: some View {
      // Body never reads `flag`; it only records the imperative snapshot.
      captured.snapshot = currentImperativeStateOwnerScopeSnapshot()
      return Text("static")
    }

    /// A reader/writer pair closing over *this instance's* `StateBox`, the way a
    /// gesture or task closure captures `self`.
    func flagReader() -> @MainActor () -> Bool { { flag } }
    func flagWriter() -> @MainActor (Bool) -> Void { { flag = $0 } }
    // `rememberedOwnerCountForTesting` is `#if DEBUG` in SwiftTUIViews, so the
    // owner-accumulation assertion below is debug-only. The rest of this suite
    // is configuration-independent and still runs under `swift test -c release`.
    #if DEBUG
      func rememberedOwnerCount() -> Int { _flag.rememberedOwnerCountForTesting }
    #endif
  }

  private static let flagOrdinal = StateSlotOrdinals.authored(
    line: 0,
    column: BodyNeverReadsFlagProbe.flagColumn
  )

  /// Resolves `probe` into a fresh graph rooted at "Root" and returns the graph
  /// plus the captured imperative snapshot.
  private func resolve(
    _ probe: BodyNeverReadsFlagProbe,
    captured: CapturedSnapshot
  ) throws -> (
    graph: ViewGraph, ownerIdentity: Identity, snapshot: ImperativeStateOwnerScopeSnapshot
  ) {
    let graph = ViewGraph()
    let ownerIdentity = testIdentity("Root")
    graph.beginFrame()
    var context = ResolveContext(
      identity: ownerIdentity,
      environmentValues: .init(),
      applyEnvironmentValues: true
    )
    context.viewGraph = graph
    _ = Resolver().resolve(probe, in: context)
    let snapshot = try #require(captured.snapshot)
    return (graph, ownerIdentity, snapshot)
  }

  @Test("an imperative read of a body-unread @State resolves the live graph slot")
  func imperativeReadResolvesLiveSlot() throws {
    let captured = CapturedSnapshot()
    let probe = BodyNeverReadsFlagProbe(captured: captured)
    let (graph, ownerIdentity, snapshot) = try resolve(probe, captured: captured)

    // No box ever remembered a location (the body never read `flag`), so this
    // read can only succeed through the registry-backed imperative fallback. It
    // returns the seed-initialized slot value, and initializes the slot on the
    // owner node — not a detached per-box seed.
    let value = withImperativeStateOwnerScope(snapshot) { probe.flagReader()() }
    #expect(value == false)
    // The read initialized the slot on the owner node itself, not a detached seed.
    let node = try #require(graph.node(at: ownerIdentity))
    let storage = try #require(node.stateSlotStorage(ordinal: Self.flagOrdinal))
    #expect(storage.value(as: Bool.self) == false)
  }

  @Test("an imperative write of a body-unread @State reaches the graph slot")
  func imperativeWriteReachesGraphSlot() throws {
    let captured = CapturedSnapshot()
    let probe = BodyNeverReadsFlagProbe(captured: captured)
    let (graph, ownerIdentity, snapshot) = try resolve(probe, captured: captured)

    withImperativeStateOwnerScope(snapshot) { probe.flagWriter()(true) }

    // The write must land on the owner's graph slot, observable to any later
    // resolve — not on a per-box seed the next view construction would discard.
    let node = try #require(graph.node(at: ownerIdentity))
    let storage = try #require(node.stateSlotStorage(ordinal: Self.flagOrdinal))
    #expect(storage.value(as: Bool.self) == true)

    let readBack = withImperativeStateOwnerScope(snapshot) { probe.flagReader()() }
    #expect(readBack == true)
  }

  /// Deliberate refusals in this suite fire the gate-on
  /// `state-seed-fallback` oracle by design: suppress its trace, restore
  /// its counter, and drain the runtime-issue queue afterward so no
  /// parallel or later test observes this suite's deliberate fallbacks
  /// (the oracle-reduction convention).
  private func withDeliberateSeedFallback<Result>(
    _ body: () throws -> Result
  ) rethrows -> Result {
    let savedTrace = SoundnessProbeConfiguration.isTraceEnabled
    let savedCount = SoundnessProbeConfiguration.stateSeedFallbackViolationCount
    SoundnessProbeConfiguration.isTraceEnabled = false
    defer {
      SoundnessProbeConfiguration.isTraceEnabled = savedTrace
      SoundnessProbeConfiguration.stateSeedFallbackViolationCount = savedCount
      _ = RuntimeIssueMailbox.drain()
    }
    return try body()
  }

  @Test("a foreign-snapshot dispatch refuses instead of walking to an ancestor")
  func foreignSnapshotDispatchRefusesLoudly() throws {
    let captured = CapturedSnapshot()
    let probe = BodyNeverReadsFlagProbe(captured: captured)
    let (graph, ownerIdentity, ownerSnapshot) = try resolve(probe, captured: captured)
    let descendantIdentity = testIdentity("Root", "ForwardedButton")
    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: ownerIdentity,
        kind: .root,
        children: [ResolvedNode(identity: descendantIdentity, kind: .view(.button))]
      )
    )
    let descendant = try #require(graph.node(at: descendantIdentity))
    let descendantSnapshot = try snapshot(for: descendant)

    // The deleted live-parent ancestor walk used to route this write to the
    // author's slot. A dispatch context naming a foreign owner now refuses:
    // the write reaches only the box seed — loudly — and no node's slot
    // forks. The real forwarded-action shape carries the author as a
    // capture (the closure is created in the author's body) and never
    // reaches this tier.
    withDeliberateSeedFallback {
      withImperativeStateOwnerScope(descendantSnapshot) { probe.flagWriter()(true) }
    }
    let owner = try #require(graph.node(at: ownerIdentity))
    #expect(owner.stateSlot(ordinal: Self.flagOrdinal, seed: false) == false)
    #expect(descendant.stateSlotStorage(ordinal: Self.flagOrdinal) == nil)
    // The author's own snapshot still serves the live slot exactly.
    #expect(withImperativeStateOwnerScope(ownerSnapshot) { probe.flagReader()() } == false)
  }

  @Test("eager unread State binding prunes retired owner lifetimes")
  func eagerUnreadBindingPrunesRetiredOwners() throws {
    let captured = CapturedSnapshot()
    let probe = BodyNeverReadsFlagProbe(captured: captured)

    for index in 0..<8 {
      captured.snapshot = nil
      let mounted = try resolve(probe, captured: captured)
      let owner = try #require(mounted.graph.node(at: mounted.ownerIdentity))
      if index < 7 {
        mounted.graph.beginFrame()
        mounted.graph.removeSubtree(rootedAt: owner)
      }
    }

    #if DEBUG
      #expect(probe.rememberedOwnerCount() == 1)
    #endif
  }

  private final class Payload {}

  @MainActor
  private final class PayloadCapture {
    var binding: Binding<Payload?>?
  }

  private struct PayloadProbe: View {
    @State private var payload: Payload?
    let capture: PayloadCapture

    var body: some View {
      capture.binding = $payload
      return Text("payload")
    }

    #if DEBUG
      var ownerCount: Int { _payload.rememberedOwnerCountForTesting }
    #endif
  }

  /// Project once before the update pass refreshes the location, then write
  /// through the refreshed projection. Only the first binding escapes.
  private func writeAndRetire(_ probe: PayloadProbe, value: Payload) throws -> Binding<Payload?> {
    let graph = ViewGraph()
    let scheduler = FrameScheduler()
    defer { withExtendedLifetime(scheduler) {} }
    let identity = testIdentity("StateRemount")
    var context = ResolveContext(identity: identity, invalidatedIdentities: [identity])
    context.viewGraph = graph
    context.invalidationProxy = .init(invalidator: scheduler)
    func project() throws -> Binding<Payload?> {
      graph.beginFrame()
      _ = Resolver().resolve(probe, in: context)
      defer { probe.capture.binding = nil }
      return try #require(probe.capture.binding)
    }

    let first = try project()
    #expect(first.wrappedValue == nil)
    let refreshed = try project()
    try #require(first.bindingSourceID == refreshed.bindingSourceID)
    refreshed.wrappedValue = value
    let owner = try #require(graph.node(at: identity))
    graph.beginFrame()
    graph.removeSubtree(rootedAt: owner)
    return first
  }

  @Test("remounts release retired writes except those kept by a binding", arguments: [false, true])
  func retiredWritesAreBounded(keepFirstBinding: Bool) throws {
    let probe = PayloadProbe(capture: PayloadCapture())
    var retained: Binding<Payload?>?
    weak var first: Payload?
    weak var previous: Payload?
    for index in 0..<64 {
      let value = Payload()
      let binding = try writeAndRetire(probe, value: value)
      #expect(binding.wrappedValue === value)
      #expect(previous == nil, "binding a new owner must release the previous owner's value")
      #if DEBUG
        #expect(probe.ownerCount == 1)
      #endif
      if index == 0 && keepFirstBinding {
        first = value
        retained = binding
      } else {
        previous = value
      }
    }
    if keepFirstBinding {
      try #require(first != nil)
      #expect(retained?.wrappedValue === first)
      retained = nil
      #expect(first == nil, "releasing the last binding must also release its fallback")
    }
    withExtendedLifetime(probe) {}
  }

  @Test("cross-box rendezvous requires a resolved binding; an unresolved copy refuses")
  func crossBoxRendezvousRequiresAResolvedBinding() throws {
    let captured1 = CapturedSnapshot()
    let probe1 = BodyNeverReadsFlagProbe(captured: captured1)
    let (graph, ownerIdentity, snapshot) = try resolve(probe1, captured: captured1)
    let readViaBox1 = probe1.flagReader()

    // An unresolved copy's closure carries no capture and no remembered
    // binding. The deleted imperative mint used to fabricate a location
    // from the ambient handle; the write now reaches only that copy's own
    // pre-mount seed (its box was never graph-bound, so this stays the
    // quiet pre-mount arm) and the graph slot is untouched.
    let unresolved = BodyNeverReadsFlagProbe(captured: CapturedSnapshot())
    withImperativeStateOwnerScope(snapshot) { unresolved.flagWriter()(true) }
    #expect(withImperativeStateOwnerScope(snapshot) { readViaBox1() } == false)

    // A LATER RESOLVED copy — the real "a gesture captured a later body's
    // box" shape — rendezvous at the shared slot through its own binding.
    let captured2 = CapturedSnapshot()
    let probe2 = BodyNeverReadsFlagProbe(captured: captured2)
    var context = ResolveContext(
      identity: ownerIdentity,
      environmentValues: .init(),
      applyEnvironmentValues: true
    )
    context.viewGraph = graph
    _ = Resolver().resolve(probe2, in: context)
    withImperativeStateOwnerScope(snapshot) { probe2.flagWriter()(true) }

    #expect(withImperativeStateOwnerScope(snapshot) { readViaBox1() } == true)
    let node = try #require(graph.node(at: ownerIdentity))
    let storage = try #require(node.stateSlotStorage(ordinal: Self.flagOrdinal))
    #expect(storage.value(as: Bool.self) == true)
  }

  @Test("a leaf-snapshot dispatch never walks the parent chain or forks a node")
  func leafSnapshotDispatchRefusesWithoutWalkOrFork() throws {
    let captured = CapturedSnapshot()
    let probe = BodyNeverReadsFlagProbe(captured: captured)
    let (graph, ownerIdentity, _) = try resolve(probe, captured: captured)
    let wrapperIdentity = testIdentity("Root", "Wrapper")
    let leafIdentity = testIdentity("Root", "Wrapper", "DeepButton")
    let siblingIdentity = testIdentity("Root", "Sibling")
    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: ownerIdentity,
        kind: .root,
        children: [
          ResolvedNode(
            identity: wrapperIdentity,
            kind: .view(.init("Wrapper")),
            children: [ResolvedNode(identity: leafIdentity, kind: .view(.button))]
          ),
          ResolvedNode(identity: siblingIdentity, kind: .view(.init("Mount"))),
        ]
      )
    )
    let leaf = try #require(graph.node(at: leafIdentity))
    let sibling = try #require(graph.node(at: siblingIdentity))
    let leafSnapshot = try snapshot(for: leaf)

    // The deleted live-parent walk used to find the author's binding from
    // here, and the deleted sole-binding pick used to serve it even from
    // detached subtrees. Both now refuse: the write reaches only the box
    // seed — loudly, since the box was graph-bound — and no node in any
    // branch forks a slot. Graph- and sibling-isolation hold by refusal.
    withDeliberateSeedFallback {
      withImperativeStateOwnerScope(leafSnapshot) { probe.flagWriter()(true) }
    }
    let owner = try #require(graph.node(at: ownerIdentity))
    #expect(owner.stateSlot(ordinal: Self.flagOrdinal, seed: false) == false)
    #expect(leaf.stateSlotStorage(ordinal: Self.flagOrdinal) == nil)
    #expect(sibling.stateSlotStorage(ordinal: Self.flagOrdinal) == nil)
  }

  @Test("a retired descendant handle cannot recover an unmounted State owner")
  func retiredDescendantDoesNotRecoverUnmountedAncestor() throws {
    let probe = BodyNeverReadsFlagProbe(captured: CapturedSnapshot())
    let graph = ViewGraph()
    let rootIdentity = testIdentity("RetiredAncestorFallback")
    let ownerIdentity = testIdentity("RetiredAncestorFallback", "Owner")
    let leafIdentity = testIdentity("RetiredAncestorFallback", "Owner", "Button")
    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(
            identity: ownerIdentity,
            kind: .view(.init("Owner")),
            children: [ResolvedNode(identity: leafIdentity, kind: .view(.button))]
          )
        ]
      )
    )
    let owner = try #require(graph.node(at: ownerIdentity))
    let leaf = try #require(graph.node(at: leafIdentity))
    _ = withImperativeStateOwnerScope(try snapshot(for: owner)) { probe.flagReader()() }
    let retiredLeafSnapshot = try snapshot(for: leaf)

    graph.beginFrame()
    graph.removeSubtree(rootedAt: owner)
    let replacement = graph.findOrCreateNode(for: ownerIdentity)
    withImperativeStateOwnerScope(retiredLeafSnapshot) { probe.flagWriter()(true) }

    #expect(replacement.stateSlotStorage(ordinal: Self.flagOrdinal) == nil)
    #expect(graph.nodeForViewNodeID(owner.viewNodeID) == nil)
    #expect(graph.nodeForViewNodeID(leaf.viewNodeID) == nil)
  }

  @Test("a remembered binding never crosses into a node that follows a restore")
  func rememberedBindingDoesNotCrossCheckpointRestore() throws {
    let captured = CapturedSnapshot()
    let probe = BodyNeverReadsFlagProbe(captured: captured)
    let graph = ViewGraph()
    let rootIdentity = testIdentity("StateOwnerABARoot")
    let ownerIdentity = testIdentity("StateOwnerABARoot", "Candidate")
    let successorIdentity = testIdentity("StateOwnerABARoot", "Successor")
    graph.setRootEvaluator(rootIdentity: rootIdentity) {}

    _ = graph.runFrame(applying: ResolvedNode(identity: rootIdentity, kind: .root))
    let baseline = graph.makeCheckpoint()
    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [ResolvedNode(identity: ownerIdentity, kind: .view(.init("Candidate")))]
      )
    )
    graph.beginFrame()
    var context = ResolveContext(
      identity: ownerIdentity,
      environmentValues: .init(),
      applyEnvironmentValues: true
    )
    context.viewGraph = graph
    _ = Resolver().resolve(probe, in: context)
    let snapshot = try #require(captured.snapshot)
    #expect(withImperativeStateOwnerScope(snapshot) { probe.flagReader()() } == false)
    let candidateNodeID = try #require(graph.node(at: ownerIdentity)).viewNodeID

    graph.restoreCheckpoint(baseline)
    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: successorIdentity, kind: .view(.init("Successor")))
        ]
      )
    )
    let successor = try #require(graph.node(at: successorIdentity))
    #expect(
      successor.viewNodeID != candidateNodeID,
      "a checkpoint restore must not issue the discarded candidate's node ID again"
    )

    withImperativeStateOwnerScope(snapshot) {
      probe.flagWriter()(true)
    }

    #expect(
      successor.stateSlotStorage(ordinal: Self.flagOrdinal) == nil,
      "a retired candidate binding crossed into a different node lifetime"
    )
    #expect(withImperativeStateOwnerScope(snapshot) { probe.flagReader()() } == true)
  }

  @Test("a remembered binding rejects the node that follows a restore at the same identity")
  func rememberedBindingRejectsSameIdentityAfterRestore() throws {
    let captured = CapturedSnapshot()
    let probe = BodyNeverReadsFlagProbe(captured: captured)
    let graph = ViewGraph()
    let rootIdentity = testIdentity("StateSameIdentityABARoot")
    let ownerIdentity = testIdentity("StateSameIdentityABARoot", "Owner")

    _ = graph.runFrame(applying: ResolvedNode(identity: rootIdentity, kind: .root))
    let baseline = graph.makeCheckpoint()
    func applyOwner() {
      _ = graph.runFrame(
        applying: ResolvedNode(
          identity: rootIdentity,
          kind: .root,
          children: [ResolvedNode(identity: ownerIdentity, kind: .view(.init("Owner")))]
        )
      )
    }

    applyOwner()
    graph.beginFrame()
    var context = ResolveContext(
      identity: ownerIdentity,
      environmentValues: .init(),
      applyEnvironmentValues: true
    )
    context.viewGraph = graph
    _ = Resolver().resolve(probe, in: context)
    let snapshot = try #require(captured.snapshot)
    #expect(withImperativeStateOwnerScope(snapshot) { probe.flagReader()() } == false)
    let retiredID = try #require(graph.node(at: ownerIdentity)).viewNodeID

    graph.restoreCheckpoint(baseline)
    applyOwner()
    let replacement = try #require(graph.node(at: ownerIdentity))
    #expect(replacement.viewNodeID != retiredID)

    withImperativeStateOwnerScope(snapshot) {
      probe.flagWriter()(true)
    }

    #expect(replacement.stateSlotStorage(ordinal: Self.flagOrdinal) == nil)
    #expect(withImperativeStateOwnerScope(snapshot) { probe.flagReader()() } == true)
  }

  @Test("a remembered binding never crosses the same identity into a different entity")
  func rememberedBindingDoesNotCrossSameIdentityDifferentEntity() throws {
    let probe = BodyNeverReadsFlagProbe(captured: CapturedSnapshot())
    let graph = ViewGraph()
    let ownerIdentity = testIdentity("StateEntityReplacementRoot", "Owner")
    var firstOwner: SwiftTUICore.ViewNode? = graph.findOrCreateNode(
      for: ownerIdentity,
      entityIdentity: EntityIdentity("first")
    )
    let firstNodeID = try #require(firstOwner).viewNodeID
    let weakFirstOwner = WeakStateOwnerReference(try #require(firstOwner))
    let snapshot: ImperativeStateOwnerScopeSnapshot
    do {
      let authoredContext = StateOwnerScope(
        viewIdentity: ownerIdentity,
        focusedValues: FocusedValues(),
        viewNode: firstOwner
      )
      snapshot = try #require(
        withStateOwnerScope(authoredContext) {
          #expect(probe.flagReader()() == false)
          return currentImperativeStateOwnerScopeSnapshot()
        }
      )
    }

    // Retire the first entity, then mint a distinct entity owner at the same
    // authored identity. The stale authored binding must not follow identity.
    graph.beginFrame()
    graph.removeSubtree(rootedAt: try #require(firstOwner))
    firstOwner = nil
    let replacement = graph.findOrCreateNode(
      for: ownerIdentity,
      entityIdentity: EntityIdentity("replacement")
    )
    #expect(replacement.viewNodeID != firstNodeID)
    #expect(graph.nodeForViewNodeID(firstNodeID) == nil)
    #expect(weakFirstOwner.node == nil)

    withImperativeStateOwnerScope(snapshot) {
      probe.flagWriter()(true)
    }

    #expect(
      replacement.stateSlotStorage(ordinal: Self.flagOrdinal) == nil,
      "an authored identity match must not bridge distinct entity lifetimes"
    )
    #expect(withImperativeStateOwnerScope(snapshot) { probe.flagReader()() } == true)
  }

  @Test("a remembered binding never crosses into a replacement owner identity")
  func rememberedBindingDoesNotCrossOwnerReplacement() throws {
    let captured = CapturedSnapshot()
    let probe = BodyNeverReadsFlagProbe(captured: captured)
    let graph = ViewGraph()
    let rootIdentity = testIdentity("StateOwnerReplacementRoot")
    let originalIdentity = testIdentity("StateOwnerReplacementRoot", "Original")
    let replacementIdentity = testIdentity("StateOwnerReplacementRoot", "Replacement")
    graph.setRootEvaluator(rootIdentity: rootIdentity) {}

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [ResolvedNode(identity: originalIdentity, kind: .view(.init("Original")))]
      )
    )
    graph.beginFrame()
    var context = ResolveContext(
      identity: originalIdentity,
      environmentValues: .init(),
      applyEnvironmentValues: true
    )
    context.viewGraph = graph
    _ = Resolver().resolve(probe, in: context)
    let snapshot = try #require(captured.snapshot)
    #expect(withImperativeStateOwnerScope(snapshot) { probe.flagReader()() } == false)
    let retiredOwner = try #require(graph.node(at: originalIdentity))

    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: rootIdentity,
        kind: .root,
        children: [
          ResolvedNode(identity: replacementIdentity, kind: .view(.init("Replacement")))
        ]
      )
    )
    let replacementOwner = try #require(graph.node(at: replacementIdentity))

    withImperativeStateOwnerScope(snapshot) {
      probe.flagWriter()(true)
    }

    #expect(
      retiredOwner.stateSlot(ordinal: Self.flagOrdinal, seed: false) == false,
      "a retained reference must not let the binding write a node retired from its graph"
    )
    #expect(
      replacementOwner.stateSlotStorage(ordinal: Self.flagOrdinal) == nil,
      "a retired binding must not resurrect its slot in a different owner lifetime"
    )
    #expect(
      withImperativeStateOwnerScope(snapshot) { probe.flagReader()() } == true,
      "the retired binding should retain its local fallback without crossing owners"
    )
  }

  @Test("a write keyed to a retired graph scope falls back to the seed, not another graph")
  func retiredScopeDoesNotLeakAcrossSessions() throws {
    // Resolve into a graph we then retire. The captured snapshot still names the
    // retired scope; the imperative path must resolve it to nil and fall back to
    // the box seed, never binding to a different live graph.
    let captured = CapturedSnapshot()
    let probe = BodyNeverReadsFlagProbe(captured: captured)
    var owningGraph: ViewGraph? = ViewGraph()
    let ownerIdentity = testIdentity("Root")
    owningGraph!.beginFrame()
    var context = ResolveContext(
      identity: ownerIdentity,
      environmentValues: .init(),
      applyEnvironmentValues: true
    )
    context.viewGraph = owningGraph
    _ = Resolver().resolve(probe, in: context)
    let snapshot = try #require(captured.snapshot)

    // A live, unrelated graph that must never be reached by the retired scope.
    let otherGraph = ViewGraph()
    otherGraph.beginFrame()

    owningGraph = nil  // retire the owning session

    // The write cannot reach any graph slot now; it falls back to the box seed.
    withImperativeStateOwnerScope(snapshot) { probe.flagWriter()(true) }
    // The read sees the box's own retained seed (true) — never `otherGraph`.
    let readBack = withImperativeStateOwnerScope(snapshot) { probe.flagReader()() }
    #expect(readBack == true)
    // And the unrelated live graph never received the write.
    let otherSlot = otherGraph.node(at: ownerIdentity)?.stateSlotStorage(
      ordinal: Self.flagOrdinal
    )
    #expect(otherSlot == nil)
  }

  private func snapshot(
    for node: SwiftTUICore.ViewNode
  ) throws -> ImperativeStateOwnerScopeSnapshot {
    let context = StateOwnerScope(
      viewIdentity: node.identity,
      focusedValues: FocusedValues(),
      viewNode: node
    )
    return try #require(
      withStateOwnerScope(context) {
        currentImperativeStateOwnerScopeSnapshot()
      }
    )
  }
}

@MainActor
private final class WeakStateOwnerReference {
  weak var node: SwiftTUICore.ViewNode?

  init(_ node: SwiftTUICore.ViewNode) {
    self.node = node
  }
}
