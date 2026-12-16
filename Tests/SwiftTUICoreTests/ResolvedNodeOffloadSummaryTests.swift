import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph

/// Pins the resolve-time layout-offload disqualifier aggregate (F35): the
/// frame tail answers its offload-eligibility queries from
/// `customLayoutFallbackSummary` in O(1), so every mutation path that can
/// change a disqualifier must keep the summary current.
@MainActor
@Suite
struct ResolvedNodeOffloadSummaryTests {
  @Test("init aggregates layout-realized content boundaries bottom-up")
  func initAggregatesLayoutRealizedContent() {
    var leaf = makeNode("leaf")
    leaf.layoutRealizedContent = makeBoundary(for: leaf.identity)
    let root = makeNode("root", children: [makeNode("mid", children: [leaf])])

    #expect(root.customLayoutFallbackSummary.layoutRealizedContentCount == 1)
    #expect(root.customLayoutFallbackSummary.mainActorOnlyIndexedChildSourceCount == 0)
    #expect(root.customLayoutFallbackSummary.count == 0)
  }

  @Test("layoutRealizedContent didSet keeps the summary current")
  func layoutRealizedContentDidSetRecomputes() {
    var target = makeNode("target")
    #expect(target.customLayoutFallbackSummary.layoutRealizedContentCount == 0)

    target.layoutRealizedContent = makeBoundary(for: target.identity)
    #expect(target.customLayoutFallbackSummary.layoutRealizedContentCount == 1)

    target.layoutRealizedContent = nil
    #expect(target.customLayoutFallbackSummary.layoutRealizedContentCount == 0)
  }

  @Test("indexedChildSource didSet records main-actor-only sources")
  func indexedChildSourceDidSetRecords() {
    var target = makeNode("target")
    // The bare protocol witness reports `canRunOnWorker == false`;
    // `IndexedChildSourceSnapshot` reports `true`.
    target.indexedChildSource = MainActorOnlyChildSource(
      identityRoot: target.identity
    )
    #expect(target.customLayoutFallbackSummary.mainActorOnlyIndexedChildSourceCount == 1)

    target.indexedChildSource = IndexedChildSourceSnapshot(
      identityRoot: target.identity,
      measurementSignature: .init(elementPaths: ["sig"]),
      children: []
    )
    #expect(target.customLayoutFallbackSummary.mainActorOnlyIndexedChildSourceCount == 0)
  }

  @Test("main-actor source element counts aggregate through the subtree summary")
  func mainActorSourceElementCountsAggregate() {
    var lazyChild = makeNode("lazy-child")
    lazyChild.indexedChildSource = MainActorOnlyChildSource(
      identityRoot: lazyChild.identity,
      elementCount: 250
    )
    var target = makeNode("target")
    target.indexedChildSource = MainActorOnlyChildSource(
      identityRoot: target.identity,
      elementCount: 1_000
    )
    target.children = [lazyChild]

    #expect(target.customLayoutFallbackSummary.mainActorOnlyIndexedChildSourceCount == 2)
    #expect(
      target.customLayoutFallbackSummary.mainActorOnlyIndexedChildSourceElementCount == 1_250
    )

    target.children = []
    #expect(
      target.customLayoutFallbackSummary.mainActorOnlyIndexedChildSourceElementCount == 1_000
    )
  }

  @Test("children setter re-aggregates disqualifiers from the new subtree")
  func childrenSetterReaggregates() {
    var child = makeNode("child")
    child.layoutRealizedContent = makeBoundary(for: child.identity)
    var root = makeNode("root")
    #expect(root.customLayoutFallbackSummary.layoutRealizedContentCount == 0)

    root.children = [child]
    #expect(root.customLayoutFallbackSummary.layoutRealizedContentCount == 1)

    root.children = []
    #expect(root.customLayoutFallbackSummary.layoutRealizedContentCount == 0)
  }

  @Test("custom layout nesting depth aggregates the deepest chain, not sibling sums")
  func customLayoutNestingDepthAggregatesDeepestChain() {
    let leaf = makeCustomNode("leaf")
    let mid = makeCustomNode("mid", children: [makeNode("spacer", children: [leaf])])
    let sibling = makeCustomNode("sibling")
    let root = makeNode("root", children: [mid, sibling])

    #expect(leaf.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 1)
    #expect(mid.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 2)
    #expect(root.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 2)
  }

  @Test("children setter keeps custom layout nesting depth current")
  func childrenSetterKeepsNestingDepthCurrent() {
    var root = makeCustomNode("root")
    #expect(root.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 1)

    root.children = [makeCustomNode("child")]
    #expect(root.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 2)

    root.children = []
    #expect(root.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 1)
  }

  @Test("worker-capable custom layouts count toward nesting depth")
  func workerCapableCustomLayoutsCountTowardNestingDepth() {
    let inner = makeWorkerCapableCustomNode("inner")
    let outer = makeWorkerCapableCustomNode("outer", children: [inner])

    // Worker capability keeps the main-actor fallback count at zero, but the
    // compatibility recursion still nests per level, so depth counts them.
    #expect(outer.customLayoutFallbackSummary.count == 0)
    #expect(outer.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 2)
  }

  @Test("hosted-collection containers count toward engine re-entry nesting depth")
  func hostedCollectionContainersCountTowardReentryDepth() {
    var inner = makeNode("inner-list")
    inner.indexedChildSource = IndexedChildSourceSnapshot(
      identityRoot: inner.identity,
      measurementSignature: .init(elementPaths: ["inner"]),
      children: []
    )
    let row = makeNode("row", children: [inner])
    var outer = makeNode("outer-list")
    outer.indexedChildSource = IndexedChildSourceSnapshot(
      identityRoot: outer.identity,
      measurementSignature: .init(elementPaths: ["outer"]),
      children: [row]
    )

    #expect(inner.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 1)
    #expect(outer.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 2)
  }

  @Test("lazy-stack indexed sources measure through the work stack and do not count")
  func lazyStackSourcesDoNotCountTowardReentryDepth() {
    var stack = ResolvedNode(
      identity: Identity(components: ["lazy"]),
      kind: .view(.init("lazy")),
      layoutBehavior: .lazyStack(
        axis: .vertical,
        spacing: nil,
        horizontalAlignment: .center,
        verticalAlignment: .center
      )
    )
    stack.indexedChildSource = IndexedChildSourceSnapshot(
      identityRoot: stack.identity,
      measurementSignature: .init(elementPaths: ["lazy"]),
      children: []
    )

    #expect(stack.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 0)
  }

  @Test("custom layouts and hosted collections share one re-entry depth chain")
  func mixedReentryChainsShareOneDepth() {
    var hosted = makeNode("hosted-list")
    hosted.indexedChildSource = IndexedChildSourceSnapshot(
      identityRoot: hosted.identity,
      measurementSignature: .init(elementPaths: ["hosted"]),
      children: []
    )
    let outer = makeCustomNode("outer", children: [hosted])

    #expect(outer.customLayoutFallbackSummary.maxEngineReentryNestingDepth == 2)
  }

  @Test("worker-resolved children contribute their disqualifiers")
  func workerResolvedChildrenContribute() {
    var workerChild = makeNode("worker-child")
    workerChild.layoutRealizedContent = makeBoundary(for: workerChild.identity)
    var target = makeNode("target")
    target.indexedChildSource = IndexedChildSourceSnapshot(
      identityRoot: target.identity,
      measurementSignature: .init(elementPaths: ["sig"]),
      children: [workerChild]
    )

    #expect(target.customLayoutFallbackSummary.layoutRealizedContentCount == 1)
    #expect(target.customLayoutFallbackSummary.mainActorOnlyIndexedChildSourceCount == 0)
    // Realizations rewrite ordinary children, never an indexed worker snapshot.
    #expect(
      target.layoutRealizationWorkerSnapshot(using: [workerChild.identity: [makeNode("new")]])
        == nil)
  }
}

/// STUI-1237: layout-dependent realization rewrites the boundary and every
/// ancestor's children. The `children` setter re-derives a node's preferences
/// from its children alone, so a node's own declaration (a `TabView`'s
/// departing-tab archive refresh request, a `.preference` modifier) must not
/// be lost on that path; keys the realized content carries are re-folded.
@MainActor
@Suite
struct ResolvedNodeRealizationPreferenceTests {
  @Test("deep realizations and worker snapshots preserve siblings and refold preferences")
  func deepRealizationPaths() throws {
    var boundary = makeNode("boundary")
    boundary.layoutRealizedContent = makeBoundary(for: boundary.identity)
    var chain = boundary
    for index in 0..<1024 {
      chain = makeNode("wrapper-\(index)", children: [chain])
    }
    var root = makeNode("root", children: [makeNode("before"), chain, makeNode("after")])
    root.preferenceValues[RealizationLocalKey.self] = ["root"]
    var current = makeNode("current")
    current.preferenceValues[RealizationContentKey.self] = ["current"]
    let realizations = [boundary.identity: [current]]
    var realized = root.applyingLayoutDependentRealizations(realizations)
    var snapshot = try #require(realized.layoutRealizationWorkerSnapshot(using: realizations))
    defer {
      snapshot.flattenForRelease()
      realized.flattenForRelease()
      root.flattenForRelease()
      chain.flattenForRelease()
    }

    #expect(realized.customLayoutFallbackSummary.layoutRealizedContentCount == 1)
    #expect(realized.preferenceValues[RealizationContentKey.self] == ["current"])
    #expect(snapshot.customLayoutFallbackSummary.layoutRealizedContentCount == 0)
    #expect(snapshot.preferenceValues[RealizationLocalKey.self] == ["root"])
    #expect(snapshot.preferenceValues[RealizationContentKey.self] == ["current"])
    #expect(snapshot.children.map(\.identity) == root.children.map(\.identity))
    #expect(snapshot.layoutRealizationWorkerSnapshot(using: realizations) == nil)
  }

  @Test("a multi-child boundary keeps its layout but snapshots eligible descendants")
  func workerSnapshotDescendsThroughIneligibleBoundary() throws {
    var inner = makeNode("inner")
    inner.layoutRealizedContent = makeBoundary(for: inner.identity)
    var outer = makeNode("outer", children: [inner])
    outer.layoutRealizedContent = makeBoundary(for: outer.identity)
    let current = makeNode("current")
    let snapshot = try #require(
      outer.layoutRealizationWorkerSnapshot(using: [
        outer.identity: [makeNode("a"), makeNode("b")], inner.identity: [current],
      ]))
    #expect(snapshot.layoutRealizedContent != nil)
    #expect(snapshot.children.first?.layoutRealizedContent == nil)
    #expect(snapshot.children.first?.children.first?.identity == current.identity)
  }

  @Test("nested realizations replace stale inner content and re-fold its preferences")
  func nestedRealizationsUseCurrentInnerContent() throws {
    var stale = makeNode("stale")
    stale.preferenceValues[RealizationContentKey.self] = ["stale"]
    var inner = makeNode("inner", children: [stale])
    inner.layoutRealizedContent = makeBoundary(for: inner.identity)
    inner.preferenceValues[RealizationLocalKey.self] = ["inner"]
    var outer = makeNode("outer", children: [inner])
    outer.layoutRealizedContent = makeBoundary(for: outer.identity)
    let root = makeNode("root", children: [outer])
    var current = makeNode("current")
    current.preferenceValues[RealizationContentKey.self] = ["current"]

    // The outer boundary was resolved before the inner boundary's new
    // content, so its recorded value still carries the old inner subtree.
    let realized = root.applyingLayoutDependentRealizations([
      outer.identity: [inner], inner.identity: [current],
    ])
    let realizedInner = try #require(realized.children.first?.children.first)
    #expect(realizedInner.children.map(\.identity) == [current.identity])
    #expect(realizedInner.preferenceValues[RealizationLocalKey.self] == ["inner"])
    #expect(realized.preferenceValues[RealizationContentKey.self] == ["current"])

    let emptied = realized.applyingLayoutDependentRealizations([
      outer.identity: [inner], inner.identity: [],
    ])
    #expect(emptied.children.first?.children.first?.children.isEmpty == true)
    #expect(!emptied.preferenceValues.contains(RealizationContentKey.self))
    #expect(emptied.preferenceValues[RealizationLocalKey.self] == ["inner"])
  }

  @Test("realization keeps node-local declarations and re-folds the realized keys")
  func realizationReFoldsOnlyTheRealizedKeys() throws {
    var boundary = makeNode("boundary")
    boundary.layoutRealizedContent = makeBoundary(for: boundary.identity)
    boundary.preferenceValues[RealizationLocalKey.self] = ["boundary"]
    var ancestor = makeNode("ancestor", children: [boundary, makeNode("sibling")])
    ancestor.preferenceValues[RealizationLocalKey.self] = ["ancestor"]
    let root = makeNode("root", children: [ancestor])
    #expect(root.preferenceValues[RealizationLocalKey.self] == ["ancestor"])

    var content = makeNode("content")
    content.preferenceValues[RealizationContentKey.self] = ["content"]
    let realizations = [boundary.identity: [content]]
    let realized = root.applyingLayoutDependentRealizations(realizations)
    #expect(realized.preferenceValues[RealizationLocalKey.self] == ["ancestor"])
    #expect(realized.preferenceValues[RealizationContentKey.self] == ["content"])
    #expect(
      realized.children[0].children[0].preferenceValues[RealizationLocalKey.self] == ["boundary"])

    // A relayout whose realization no longer carries the content key drops it.
    let relaidOut = realized.applyingLayoutDependentRealizations(
      [boundary.identity: [makeNode("plain")]])
    #expect(!relaidOut.preferenceValues.contains(RealizationContentKey.self))
    #expect(relaidOut.preferenceValues[RealizationLocalKey.self] == ["ancestor"])

    // The worker snapshot rewrites the same path.
    let snapshot = try #require(realized.layoutRealizationWorkerSnapshot(using: realizations))
    #expect(snapshot.children[0].children[0].layoutRealizedContent == nil)
    #expect(snapshot.preferenceValues[RealizationLocalKey.self] == ["ancestor"])
    #expect(snapshot.preferenceValues[RealizationContentKey.self] == ["content"])
  }
}

private enum RealizationLocalKey: PreferenceKey {
  static let defaultValue: [String] = []
  static func reduce(value: inout [String], nextValue: () -> [String]) {
    value.append(contentsOf: nextValue())
  }
}

private enum RealizationContentKey: PreferenceKey {
  static let defaultValue: [String] = []
  static func reduce(value: inout [String], nextValue: () -> [String]) {
    value.append(contentsOf: nextValue())
  }
}

private func makeNode(
  _ name: String,
  children: [ResolvedNode] = []
) -> ResolvedNode {
  ResolvedNode(
    identity: Identity(components: [name]),
    kind: .view(.init(name)),
    children: children
  )
}

private func makeCustomNode(
  _ name: String,
  children: [ResolvedNode] = []
) -> ResolvedNode {
  ResolvedNode(
    identity: Identity(components: [name]),
    kind: .view(.init(name)),
    children: children,
    layoutBehavior: .custom(CustomLayoutHandle(OffloadSummaryCustomLayoutProxy()))
  )
}

private func makeWorkerCapableCustomNode(
  _ name: String,
  children: [ResolvedNode] = []
) -> ResolvedNode {
  ResolvedNode(
    identity: Identity(components: [name]),
    kind: .view(.init(name)),
    children: children,
    layoutBehavior: .custom(
      CustomLayoutHandle(
        OffloadSummaryCustomLayoutProxy(),
        workerProxy: ClosureWorkerCustomLayoutProxy(
          debugName: "OffloadSummaryWorkerCustomLayout",
          measureContainer: { _, _, _, _ in .init(width: 1, height: 1) },
          placeSubviews: { _, _, _, _, _ in [] }
        )
      )
    )
  )
}

private final class OffloadSummaryCustomLayoutProxy: CustomLayoutProxy {
  var debugName: String { "OffloadSummaryCustomLayout" }

  func measureContainer(
    engine _: LayoutEngine,
    node _: ResolvedNode,
    proposal _: ProposedSize
  ) -> CellSize {
    .init(width: 1, height: 1)
  }

  func placeSubviews(
    engine _: LayoutEngine,
    node _: ResolvedNode,
    measured _: MeasuredNode,
    in _: CellRect
  ) -> [PlacedNode] {
    []
  }
}

@MainActor
private func makeBoundary(for identity: Identity) -> LayoutRealizedContentBoundary {
  LayoutRealizedContentBoundary(
    identity: identity,
    sizingPolicy: .fillsProposal(unspecifiedIdeal: .init(width: 1, height: 1)),
    safeAreaInsets: .init(),
    cellPixelMetrics: .estimated,
    pointerInputCapabilities: .cellOnly,
    debugName: "OffloadSummaryTestContent",
    handle: LayoutDependentContentHandle(OffloadSummaryTestRealizer())
  )
}

@MainActor
private final class OffloadSummaryTestRealizer: LayoutDependentContentRealizer {
  var debugName: String { "OffloadSummaryTestContent" }

  func realize(in _: LayoutRealizationContext) -> [ResolvedNode] {
    []
  }
}

private struct MainActorOnlyChildSource: IndexedChildSource {
  let identityRoot: Identity
  var elementCount = 0
  var count: Int { elementCount }
  var measurementSignature: IndexedChildMeasurementSignature {
    .init(elementPaths: ["main-actor-only"])
  }

  func child(at index: Int) -> ResolvedNode {
    ResolvedNode(identity: identityRoot, kind: .view(.init("main-actor-only-child")))
  }
}
