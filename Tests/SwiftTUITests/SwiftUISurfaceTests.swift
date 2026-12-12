import SwiftTUITestSupport
import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

private struct PaletteRow: Identifiable {
  let id: String
  let label: String
}

private struct SampleTheme: Equatable, Sendable {
  let accent: String
  let emphasis: String
}

private enum SampleThemeKey: EnvironmentKey {
  static let defaultValue = SampleTheme(
    accent: "default-accent",
    emphasis: "default-emphasis"
  )
}

private enum SurfaceNameKey: EnvironmentKey {
  static let defaultValue = "unset"
}

extension EnvironmentValues {
  fileprivate var sampleTheme: SampleTheme {
    get { self[SampleThemeKey.self] }
    set { self[SampleThemeKey.self] = newValue }
  }

  fileprivate var surfaceName: String {
    get { self[SurfaceNameKey.self] }
    set { self[SurfaceNameKey.self] = newValue }
  }
}

private struct SampleThemeEnvironmentLabel: View {
  let prefix: String
  @Environment(\.sampleTheme) private var sampleTheme

  var body: some View {
    Text("\(prefix): \(sampleTheme.accent)")
  }
}

private struct SurfaceNameEnvironmentLabel: View {
  @Environment(\.surfaceName) private var surfaceName

  var body: some View {
    Text("Surface: \(surfaceName)")
  }
}

private struct AncestorIdentityStateRoot: View {
  @State private var generation = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Replace State Ancestor") { generation += 1 }
      Text("Ancestor generation \(generation)")
      AncestorIdentityStateChild()
        .id(testIdentity("StableStateDescendant"))
        .id("state-ancestor-\(generation)")
    }
  }
}

private struct AncestorIdentityStateChild: View {
  @State private var count = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Descendant count \(count)")
      Button("Increment State Descendant") { count += 1 }
    }
  }
}

private enum RaisedCenterAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Int {
    context[VerticalAlignment.center]
  }
}

extension VerticalAlignment {
  fileprivate static let raisedCenter = Self(RaisedCenterAlignmentID.self)
}

private enum GapAfterKey: LayoutValueKey {
  static let defaultValue = 0
}

private struct GappedRowLayout: Layout {
  func makeCache(subviews _: LayoutSubviews) {}

  func sizeThatFits(
    proposal _: ProposedViewSize,
    subviews: LayoutSubviews,
    cache _: inout Void
  ) -> LayoutSize {
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    let totalWidth = sizes.enumerated().reduce(0) { partial, entry in
      let gap = entry.offset < subviews.count - 1 ? subviews[entry.offset][GapAfterKey.self] : 0
      return partial + entry.element.width + gap
    }

    return .init(
      width: totalWidth,
      height: sizes.map(\.height).max() ?? 0
    )
  }

  func placeSubviews(
    in bounds: LayoutRect,
    proposal _: ProposedViewSize,
    subviews: LayoutSubviews,
    cache _: inout Void
  ) {
    var x = bounds.origin.x

    for (index, subview) in subviews.enumerated() {
      let size = subview.sizeThatFits(.unspecified)
      subview.place(
        at: .init(x: x, y: bounds.origin.y),
        anchor: .topLeading,
        proposal: .init(width: size.width, height: size.height)
      )
      x += size.width

      if index < subviews.count - 1 {
        x += subview[GapAfterKey.self]
      }
    }
  }
}

private struct RaisedGuideReadingLayout: Layout {
  func makeCache(subviews _: LayoutSubviews) {}

  func sizeThatFits(
    proposal _: ProposedViewSize,
    subviews: LayoutSubviews,
    cache _: inout Void
  ) -> LayoutSize {
    guard subviews.count == 2 else {
      return .zero
    }

    let first = subviews[0].dimensions(in: .unspecified)
    let second = subviews[1].sizeThatFits(.unspecified)
    return .init(
      width: max(first.width, first[.raisedCenter] + second.width),
      height: max(first.height, second.height)
    )
  }

  func placeSubviews(
    in _: LayoutRect,
    proposal _: ProposedViewSize,
    subviews: LayoutSubviews,
    cache _: inout Void
  ) {
    guard subviews.count == 2 else {
      return
    }

    let firstSize = subviews[0].sizeThatFits(.unspecified)
    let firstDimensions = subviews[0].dimensions(in: .unspecified)
    let secondSize = subviews[1].sizeThatFits(.unspecified)

    subviews[0].place(
      at: .init(x: 0, y: 0),
      anchor: .topLeading,
      proposal: .init(width: firstSize.width, height: firstSize.height)
    )
    subviews[1].place(
      at: .init(x: firstDimensions[.raisedCenter], y: 0),
      anchor: .topLeading,
      proposal: .init(width: secondSize.width, height: secondSize.height)
    )
  }
}

private final class LayoutCacheCounter: Sendable {
  private struct State: Sendable {
    var makeCalls = 0
    var lastMeasuredCache = 0
    var lastPlacedCache = 0
  }

  private let state = LockedBox(State())

  var makeCalls: Int {
    state.value.makeCalls
  }

  var lastMeasuredCache: Int {
    state.value.lastMeasuredCache
  }

  var lastPlacedCache: Int {
    state.value.lastPlacedCache
  }

  func nextMakeCallCount() -> Int {
    state.withLock { state in
      state.makeCalls += 1
      return state.makeCalls
    }
  }

  func recordMeasuredCache(_ cache: Int) {
    state.withLock { $0.lastMeasuredCache = cache }
  }

  func recordPlacedCache(_ cache: Int) {
    state.withLock { $0.lastPlacedCache = cache }
  }
}

private struct CacheTrackingLayout: Layout {
  let counter: LayoutCacheCounter

  func makeCache(subviews _: LayoutSubviews) -> Int {
    counter.nextMakeCallCount()
  }

  func updateCache(
    _ cache: inout Int,
    subviews _: LayoutSubviews
  ) {}

  func sizeThatFits(
    proposal _: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Int
  ) -> LayoutSize {
    counter.recordMeasuredCache(cache)
    return subviews.first?.sizeThatFits(.unspecified) ?? .zero
  }

  func placeSubviews(
    in bounds: LayoutRect,
    proposal _: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Int
  ) {
    counter.recordPlacedCache(cache)
    guard let subview = subviews.first else {
      return
    }

    let size = subview.sizeThatFits(.unspecified)
    subview.place(
      at: bounds.origin,
      anchor: .topLeading,
      proposal: .init(width: size.width, height: size.height)
    )
  }
}

private final class SharedLayoutCacheRecorder: Sendable {
  private let placedValuesStorage = LockedBox<[Int]>([])

  var placedValues: [Int] {
    placedValuesStorage.value
  }

  func appendPlacedValue(_ value: Int) {
    placedValuesStorage.withLock { $0.append(value) }
  }
}

private struct WidthStampingLayout: Layout {
  let recorder: SharedLayoutCacheRecorder

  func makeCache(subviews _: LayoutSubviews) -> Int {
    0
  }

  func updateCache(
    _ cache: inout Int,
    subviews _: LayoutSubviews
  ) {}

  func sizeThatFits(
    proposal _: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Int
  ) -> LayoutSize {
    let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
    cache = size.width
    return size
  }

  func placeSubviews(
    in bounds: LayoutRect,
    proposal _: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Int
  ) {
    recorder.appendPlacedValue(cache)
    guard let subview = subviews.first else {
      return
    }

    let size = subview.sizeThatFits(.unspecified)
    subview.place(
      at: bounds.origin,
      anchor: .topLeading,
      proposal: .init(width: size.width, height: size.height)
    )
  }
}

private struct LayoutConformanceDelegator<L: Layout>: Layout {
  var layout: L

  func makeCache(subviews: LayoutSubviews) -> L.Cache {
    layout.makeCache(subviews: subviews)
  }

  func updateCache(
    _ cache: inout L.Cache,
    subviews: LayoutSubviews
  ) {
    layout.updateCache(&cache, subviews: subviews)
  }

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout L.Cache
  ) -> LayoutSize {
    layout.sizeThatFits(
      proposal: proposal,
      subviews: subviews,
      cache: &cache
    )
  }

  func placeSubviews(
    in bounds: LayoutRect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout L.Cache
  ) {
    layout.placeSubviews(
      in: bounds,
      proposal: proposal,
      subviews: subviews,
      cache: &cache
    )
  }
}

private struct BodyBasedBadge: View {
  let title: String

  var body: some View {
    HStack(alignment: .center, spacing: 1) {
      Text("•")
        .foregroundStyle(.info)
      Text(title)
        .bold()
    }
  }
}

private struct BodyBasedCard: View {
  let title: String
  let value: String

  var body: some View {
    GroupBox(title) {
      BodyBasedBadge(title: value)
    }
  }
}

private struct BodyBasedStatefulCounter: View {
  @State private var count = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text("Count \(count)")
      Button(
        "Increment",
        action: {
          count += 1
        })
    }
  }
}

@MainActor
private final class SnapshotCounterVisibility {
  var isShown = true
}

/// Holds one counter instance, so every snapshot of this value reuses the same
/// `@State` box, and shows it only while `visibility` says so.
private struct RemovableSnapshotCounter: View {
  let visibility: SnapshotCounterVisibility
  let counter = BodyBasedStatefulCounter()

  var body: some View {
    if visibility.isShown {
      counter
    } else {
      Text("Hidden")
    }
  }
}

/// A dispatch whose snapshot owner is gone reports its seed-fallback
/// diagnostics deliberately; keep them out of the soundness gate.
@MainActor
private func withSnapshotDispatchDiagnostics(_ body: () -> Void) {
  let savedTrace = SoundnessProbeConfiguration.isTraceEnabled
  let savedSeed = SoundnessProbeConfiguration.stateSeedFallbackViolationCount
  let savedMiss = SoundnessProbeConfiguration.stateCaptureMissViolationCount
  SoundnessProbeConfiguration.isTraceEnabled = false
  defer {
    SoundnessProbeConfiguration.isTraceEnabled = savedTrace
    SoundnessProbeConfiguration.stateSeedFallbackViolationCount = savedSeed
    SoundnessProbeConfiguration.stateCaptureMissViolationCount = savedMiss
  }
  body()
  _ = RuntimeIssueMailbox.drain()
}

private struct BodyBasedStatefulField: View {
  @State private var value = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      TextField("Name", text: $value)
        .frame(width: 12, alignment: .leading)
      Text("Name: \(value)")
    }
  }
}

@MainActor
@Suite(.serialized)
struct SwiftUISurfaceTests {
  @Test("ViewBuilder flattens Group and drops EmptyView during container resolution")
  func builderFlattensStructuralContent() {
    let includeMiddle = true
    let root = VStack(spacing: 1) {
      Text("Top")
      if includeMiddle {
        Text("Middle")
      }
      Group {
        Text("A")
        EmptyView()
        Text("B")
      }
    }

    let resolved = Resolver().resolve(root, in: .init(identity: testIdentity("Root")))

    #expect(resolved.identity == testIdentity("Root"))
    #expect(resolved.kind == .view(.vStack))
    #expect(resolved.children.count == 4)
    #expect(resolved.children[0].identity == testIdentity("Root", "VStack[0]"))
    #expect(
      resolved.children[1].identity == testIdentity("Root", "VStack[1]", "true", "VStack[0]"))
    #expect(resolved.children[2].identity == testIdentity("Root", "VStack[2]", "Group[0]"))
    #expect(resolved.children[3].identity == testIdentity("Root", "VStack[2]", "Group[2]"))
  }

  @Test("root Group resolves into a synthetic structural wrapper when multiple elements remain")
  func rootGroupResolvesToSyntheticWrapper() {
    let root = Group {
      Text("A")
      Text("B")
    }

    let resolved = Resolver().resolve(root, in: .init(identity: testIdentity("Root")))

    #expect(resolved.identity == testIdentity("Root"))
    #expect(resolved.kind == .view(.group))
    #expect(resolved.children.count == 2)
    #expect(resolved.children[0].identity == testIdentity("Root", "Group[0]"))
    #expect(resolved.children[1].identity == testIdentity("Root", "Group[1]"))
  }

  @Test("default renderer accepts the SwiftUI-shaped surface end to end")
  func defaultRendererAcceptsSwiftUISurface() {
    let root = VStack {
      Text("Hello")
      Group {
        Text("Wide")
        Text("UI")
      }
    }

    let artifacts = DefaultRenderer().render(
      root,
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.resolvedTree.kind == .view(.vStack))
    #expect(artifacts.placedTree.children.count == 3)
    #expect(artifacts.rasterSurface.lines == ["Hello", "Wide", " UI"])
  }

  @Test(
    "public lifecycle modifiers register on the resolved node without executing during resolution")
  func publicLifecycleModifiersRegisterWithoutExecuting() async throws {
    final class CounterBox: Sendable {
      private struct State: Sendable {
        var appearCount = 0
        var disappearCount = 0
        var taskCount = 0
      }

      private let state = LockedBox(State())

      var appearCount: Int {
        get { state.value.appearCount }
        set { state.withLock { $0.appearCount = newValue } }
      }

      var disappearCount: Int {
        get { state.value.disappearCount }
        set { state.withLock { $0.disappearCount = newValue } }
      }

      var taskCount: Int {
        get { state.value.taskCount }
        set { state.withLock { $0.taskCount = newValue } }
      }
    }

    let counters = CounterBox()
    let lifecycleRegistry = LifecycleRegistry()
    let taskRegistry = TaskRegistry()

    let resolved = Resolver().resolve(
      Text("Load")
        .onAppear { counters.appearCount += 1 }
        .onDisappear { counters.disappearCount += 1 }
        .task(priority: .high) { counters.taskCount += 1 },
      in: .init(
        identity: testIdentity("Root"),
        draftLifecycleRegistry: lifecycleRegistry,
        draftTaskRegistry: taskRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(resolved.identity == testIdentity("Root"))
    #expect(counters.appearCount == 0)
    #expect(counters.disappearCount == 0)
    #expect(counters.taskCount == 0)
    #expect(resolved.lifecycleMetadata.appearHandlerIDs == ["Root#appear[0]"])
    #expect(resolved.lifecycleMetadata.disappearHandlerIDs == ["Root#disappear[0]"])
    #expect(
      resolved.lifecycleMetadata.tasks.map(\.labelOnly)
        == [.init(id: "Root#task", priority: .high)])
    #expect(lifecycleRegistry.appearHandler(for: "Root#appear[0]") != nil)
    #expect(lifecycleRegistry.disappearHandler(for: "Root#disappear[0]") != nil)

    let taskRegistration = try #require(taskRegistry.registration(for: testIdentity("Root")))
    #expect([taskRegistration.descriptor] == resolved.lifecycleMetadata.tasks)

    await MainActor.run {
      lifecycleRegistry.appearHandler(for: "Root#appear[0]")?()
      lifecycleRegistry.disappearHandler(for: "Root#disappear[0]")?()
    }
    await taskRegistration.run()

    #expect(counters.appearCount == 1)
    #expect(counters.disappearCount == 1)
    #expect(counters.taskCount == 1)
  }

  @Test(
    "onChange(of:initial:_:) defers execution until commit and tracks old and new values")
  func onChangeDefersExecutionUntilCommitAndTracksOldAndNewValues() async {
    final class ChangeBox: Sendable {
      private struct State: Sendable {
        var events: [String] = []
      }

      private let state = LockedBox(State())

      var events: [String] {
        state.value.events
      }

      func record(oldValue: Int, newValue: Int) {
        state.withLock { state in
          state.events.append("\(oldValue)->\(newValue)")
        }
      }
    }

    let box = ChangeBox()
    let lifecycleRegistry = LifecycleRegistry()
    let renderer = DefaultRenderer()

    func makeView(_ value: Int) -> some View {
      Text("Value \(value)")
        .onChange(of: value, initial: true) { oldValue, newValue in
          box.record(oldValue: oldValue, newValue: newValue)
        }
    }

    let initialArtifacts = renderer.render(
      makeView(1),
      context: .init(
        identity: testIdentity("Root"),
        draftLifecycleRegistry: lifecycleRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(box.events.isEmpty)
    #expect(initialArtifacts.commitEffects.lifecycle.map(\.identity) == [testIdentity("Root")])
    #expect(
      initialArtifacts.commitEffects.lifecycle.map(\.operation.displayLabels) == [
        .change(handlerIDs: ["Root#change[0]"])
      ]
    )
    #expect(initialArtifacts.commitEffects.lifecycle.map { $0.viewNodeID != nil } == [true])

    await MainActor.run {
      lifecycleRegistry.changeHandler(for: "Root#change[0]")?()
    }

    #expect(box.events == ["1->1"])

    let updatedArtifacts = renderer.render(
      makeView(2),
      context: .init(
        identity: testIdentity("Root"),
        draftLifecycleRegistry: lifecycleRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(updatedArtifacts.commitEffects.lifecycle.map(\.identity) == [testIdentity("Root")])
    #expect(
      updatedArtifacts.commitEffects.lifecycle.map(\.operation.displayLabels) == [
        .change(handlerIDs: ["Root#change[0]"])
      ]
    )
    #expect(updatedArtifacts.commitEffects.lifecycle.map { $0.viewNodeID != nil } == [true])

    await MainActor.run {
      lifecycleRegistry.changeHandler(for: "Root#change[0]")?()
    }

    #expect(box.events == ["1->1", "1->2"])

    let unchangedArtifacts = renderer.render(
      makeView(2),
      context: .init(
        identity: testIdentity("Root"),
        draftLifecycleRegistry: lifecycleRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(unchangedArtifacts.commitEffects.lifecycle.isEmpty)
  }

  @Test("onChange treats an explicit ID change as a fresh observation lifetime")
  func onChangeTreatsExplicitIDChangeAsFreshObservationLifetime() async {
    final class ChangeBox: Sendable {
      private let eventsBox = LockedBox<[String]>([])

      var events: [String] {
        eventsBox.value
      }

      func record(_ label: String, oldValue: Int, newValue: Int) {
        eventsBox.withLock { events in
          events.append("\(label):\(oldValue)->\(newValue)")
        }
      }
    }

    let box = ChangeBox()
    let lifecycleRegistry = LifecycleRegistry()
    let renderer = DefaultRenderer()

    func makeView(_ value: Int) -> some View {
      VStack {
        Text("inner \(value)")
          .id("inner-\(value)")
          .onChange(of: value, initial: true) { oldValue, newValue in
            box.record("inner", oldValue: oldValue, newValue: newValue)
          }
        Text("outer \(value)")
          .onChange(of: value, initial: true) { oldValue, newValue in
            box.record("outer", oldValue: oldValue, newValue: newValue)
          }
          .id("outer-\(value)")
        Text("nested \(value)")
          .onChange(of: value, initial: true) { oldValue, newValue in
            box.record("nested", oldValue: oldValue, newValue: newValue)
          }
          .id(testIdentity("NestedStable"))
          .id("nested-owner-\(value)")
      }
    }

    func renderAndDispatch(_ value: Int) async {
      let artifacts = renderer.render(
        makeView(value),
        context: .init(
          identity: testIdentity("Root"),
          draftLifecycleRegistry: lifecycleRegistry,
          applyEnvironmentValues: true
        )
      )
      let changeEvents = artifacts.commitEffects.lifecycle.compactMap {
        entry -> [LifecycleHandlerID]? in
        guard case .change(let handlerIDs) = entry.operation else {
          return nil
        }
        return handlerIDs
      }
      for handlerID in changeEvents.flatMap({ $0 }) {
        guard let handler = lifecycleRegistry.changeHandler(for: handlerID) else {
          Issue.record("missing change handler \(handlerID)")
          continue
        }
        await MainActor.run { handler() }
      }
    }

    await renderAndDispatch(1)
    await renderAndDispatch(2)

    #expect(
      box.events == [
        "inner:1->1", "outer:1->1", "nested:1->1",
        "inner:2->2", "outer:2->2", "nested:2->2",
      ]
    )
  }

  @Test(
    "onChange attached to a stateful view reserves modifier storage after body state slots"
  )
  func onChangeOnStatefulViewDoesNotCollideWithBodyStateSlots() async {
    final class ChangeBox: Sendable {
      private struct State: Sendable {
        var events: [String] = []
      }

      private let state = LockedBox(State())

      var events: [String] {
        state.value.events
      }

      func record(oldValue: Int, newValue: Int) {
        state.withLock { state in
          state.events.append("\(oldValue)->\(newValue)")
        }
      }
    }

    struct StatefulOnChangeFixture: View {
      let box: ChangeBox

      @State private var color: Color = .red
      @State private var count: Int = 1
      @State private var step: Int = 2

      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          Text("Color")
            .foregroundStyle(color)
          Text("Count \(count)")
          Text("Step \(step)")
        }
        .onChange(of: count, initial: true) { oldValue, newValue in
          box.record(oldValue: oldValue, newValue: newValue)
        }
      }
    }

    let box = ChangeBox()
    let lifecycleRegistry = LifecycleRegistry()
    let renderer = DefaultRenderer()

    let artifacts = renderer.render(
      StatefulOnChangeFixture(box: box),
      context: .init(
        identity: testIdentity("Root"),
        draftLifecycleRegistry: lifecycleRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(artifacts.commitEffects.lifecycle.map(\.identity) == [testIdentity("Root")])
    #expect(
      artifacts.commitEffects.lifecycle.map(\.operation.displayLabels) == [
        .change(handlerIDs: ["Root#change[0]"])
      ]
    )
    #expect(artifacts.commitEffects.lifecycle.map { $0.viewNodeID != nil } == [true])

    await MainActor.run {
      lifecycleRegistry.changeHandler(for: "Root#change[0]")?()
    }

    #expect(box.events == ["1->1"])
  }

  @Test(
    "conditional lifecycle ownership follows the branch child below its authored slot"
  )
  func conditionalLifecycleOwnershipFollowsResolvedBranchIdentity() {
    func makeRoot(_ isVisible: Bool) -> some View {
      Group {
        if isVisible {
          Text("Shown")
        } else {
          Text("Hidden")
        }
      }
      .onAppear {}
      .task(id: isVisible ? "shown" : "hidden") {}
    }

    let shown = Resolver().resolve(makeRoot(true), in: .init(identity: testIdentity("Root")))
    let hidden = Resolver().resolve(makeRoot(false), in: .init(identity: testIdentity("Root")))

    #expect(shown.identity == testIdentity("Root", "Group[0]", "true", "Group[0]"))
    #expect(hidden.identity == testIdentity("Root", "Group[0]", "false", "Group[0]"))
    #expect(
      shown.lifecycleMetadata.appearHandlerIDs == ["Root/Group[0]/true/Group[0]#appear[0]"])
    #expect(
      hidden.lifecycleMetadata.appearHandlerIDs == ["Root/Group[0]/false/Group[0]#appear[0]"])
    #expect(
      shown.lifecycleMetadata.tasks.map(\.labelOnly)
        == [
          .init(
            id: "Root/Group[0]/true/Group[0]#task[id:Swift.String]",
            priority: .userInitiated
          )
        ])
    #expect(
      hidden.lifecycleMetadata.tasks.map(\.labelOnly)
        == [
          .init(
            id: "Root/Group[0]/false/Group[0]#task[id:Swift.String]",
            priority: .userInitiated
          )
        ])
  }

  @Test(
    "public lifecycle and task modifiers drive insertion removal and task replacement commit deltas"
  )
  func publicLifecycleAndTaskModifiersDriveCommitDeltas() {
    func makeConditionalRoot(showRow: Bool, taskID: String = "load") -> some View {
      VStack {
        if showRow {
          Text("Row")
            .onAppear {}
            .onDisappear {}
            .task(id: taskID) {}
        }
      }
    }

    let renderer = DefaultRenderer()

    _ = renderer.render(
      makeConditionalRoot(showRow: false),
      context: .init(identity: testIdentity("Root"))
    )
    let shownArtifacts = renderer.render(
      makeConditionalRoot(showRow: true),
      context: .init(identity: testIdentity("Root"))
    )
    let updatedTaskArtifacts = renderer.render(
      makeConditionalRoot(showRow: true, taskID: "refresh"),
      context: .init(identity: testIdentity("Root"))
    )
    let removedArtifacts = renderer.render(
      makeConditionalRoot(showRow: false),
      context: .init(identity: testIdentity("Root"))
    )

    let rowIdentity = testIdentity("Root", "VStack[0]", "true", "VStack[0]")
    #expect(shownArtifacts.commitEffects.lifecycle.map(\.identity) == [rowIdentity, rowIdentity])
    #expect(
      shownArtifacts.commitEffects.lifecycle.map(\.operation.displayLabels) == [
        .appear(handlerIDs: ["Root/VStack[0]/true/VStack[0]#appear[0]"]),
        .taskStart(
          .init(id: "Root/VStack[0]/true/VStack[0]#task[id:1]", priority: .userInitiated)),
      ]
    )
    #expect(shownArtifacts.commitEffects.lifecycle.map { $0.viewNodeID != nil } == [false, true])
    #expect(
      updatedTaskArtifacts.commitEffects.lifecycle.map(\.identity) == [rowIdentity, rowIdentity])
    #expect(
      updatedTaskArtifacts.commitEffects.lifecycle.map(\.operation.displayLabels) == [
        .taskCancel(
          .init(id: "Root/VStack[0]/true/VStack[0]#task[id:1]", priority: .userInitiated)),
        .taskStart(
          .init(id: "Root/VStack[0]/true/VStack[0]#task[id:2]", priority: .userInitiated)),
      ]
    )
    #expect(
      updatedTaskArtifacts.commitEffects.lifecycle.map { $0.viewNodeID != nil } == [true, true])
    #expect(removedArtifacts.commitEffects.lifecycle.map(\.identity) == [rowIdentity, rowIdentity])
    #expect(
      removedArtifacts.commitEffects.lifecycle.map(\.operation.displayLabels) == [
        .taskCancel(
          .init(id: "Root/VStack[0]/true/VStack[0]#task[id:2]", priority: .userInitiated)),
        .disappear(handlerIDs: ["Root/VStack[0]/true/VStack[0]#disappear[0]"]),
      ]
    )
    #expect(removedArtifacts.commitEffects.lifecycle.map { $0.viewNodeID != nil } == [true, false])
  }

  @Test("explicit view identity churn cancels and restarts a lifecycle task")
  func explicitViewIdentityChurnCancelsAndRestartsLifecycleTask() {
    func makeRoot(_ generation: Int) -> some View {
      Text("generation \(generation)")
        .id("task-owner-\(generation)")
        .task(id: generation) {}
    }

    let renderer = DefaultRenderer()
    _ = renderer.render(
      makeRoot(0),
      context: .init(identity: testIdentity("Root"))
    )
    let updated = renderer.render(
      makeRoot(1),
      context: .init(identity: testIdentity("Root"))
    )

    #expect(updated.commitEffects.lifecycle.count == 2)
    guard updated.commitEffects.lifecycle.count == 2 else {
      return
    }
    guard
      case .taskCancel(let oldTask) = updated.commitEffects.lifecycle[0].operation,
      case .taskStart(let newTask) = updated.commitEffects.lifecycle[1].operation
    else {
      Issue.record("identity churn must emit taskCancel followed by taskStart")
      return
    }
    #expect(oldTask != newTask)
    #expect(updated.commitEffects.lifecycle.allSatisfy { $0.viewNodeID != nil })
  }

  @Test("ancestor identity churn resets state below a stable descendant ID")
  func ancestorIdentityChurnResetsStateBelowStableDescendantID() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("AncestorIdentityState"),
      size: .init(width: 48, height: 8)
    ) {
      AncestorIdentityStateRoot()
    }
    defer { harness.shutdown() }

    var frame = try harness.clickText("Increment State Descendant")
    #expect(frame.contains("Descendant count 1"))

    frame = try harness.clickText("Replace State Ancestor")
    #expect(frame.contains("Ancestor generation 1"))
    #expect(frame.contains("Descendant count 0"))

    frame = try harness.clickText("Increment State Descendant")
    #expect(frame.contains("Descendant count 1"))
  }

  @Test("ancestor identity churn restarts a task owned by a stable descendant ID")
  func ancestorIdentityChurnRestartsTaskOwnedByStableDescendantID() {
    func makeRoot(_ generation: Int) -> some View {
      VStack {
        Text("generation \(generation)")
          .task {}
          .id(testIdentity("StableTaskOwner"))
          .id("task-ancestor-\(generation)")
      }
    }

    let renderer = DefaultRenderer()
    _ = renderer.render(
      makeRoot(0),
      context: .init(identity: testIdentity("Root"))
    )
    let updated = renderer.render(
      makeRoot(1),
      context: .init(identity: testIdentity("Root"))
    )

    #expect(updated.commitEffects.lifecycle.count == 2)
    guard updated.commitEffects.lifecycle.count == 2 else {
      return
    }
    guard
      case .taskCancel(let oldTask) = updated.commitEffects.lifecycle[0].operation,
      case .taskStart(let newTask) = updated.commitEffects.lifecycle[1].operation
    else {
      Issue.record("ancestor identity churn must emit taskCancel followed by taskStart")
      return
    }
    #expect(oldTask.owner == newTask.owner)
    #expect(oldTask.priority == newTask.priority)
    // The author-facing owner is stable, but the replacement graph lifetime
    // owns a new id-less task token. Cancellation must name the old token.
    #expect(oldTask.id != newTask.id)
    let taskOwnerIDs = updated.commitEffects.lifecycle.compactMap(\.viewNodeID)
    #expect(taskOwnerIDs.count == 2)
    #expect(taskOwnerIDs.first != taskOwnerIDs.last)
  }

  @Test("focus changes do not emit lifecycle deltas for stable public lifecycle owners")
  func focusChangesDoNotEmitLifecycleDeltas() {
    var unfocusedEnvironment = EnvironmentValues()
    unfocusedEnvironment.focusedIdentity = nil

    var focusedEnvironment = EnvironmentValues()
    focusedEnvironment.focusedIdentity = testIdentity("Focusable")

    let view = Text("Focus")
      .focusable()
      .id(testIdentity("Focusable"))
      .onAppear {}
      .onDisappear {}
      .task(id: "stable") {}

    let renderer = DefaultRenderer()

    _ = renderer.render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: unfocusedEnvironment
      )
    )
    let focusedArtifacts = renderer.render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: focusedEnvironment
      )
    )

    #expect(focusedArtifacts.commitEffects.lifecycle.isEmpty)
  }

  @Test("scroll position changes do not emit lifecycle deltas for off-screen stable identities")
  func scrollPositionChangesDoNotEmitLifecycleDeltas() {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let box = ScrollBox()
    let view = ScrollView(
      .vertical,
      position: Binding(
        get: { box.position },
        set: { box.position = $0 }
      )
    ) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Row 0")
        Text("Row 1")
        Text("Row 2")
          .onAppear {}
          .onDisappear {}
          .task(id: "row-2") {}
      }
    }.scrollIndicators(.hidden)
      .frame(width: 5, height: 2, alignment: .topLeading)

    let renderer = DefaultRenderer()

    _ = renderer.render(
      view,
      context: .init(identity: testIdentity("Root"))
    )

    box.position.scrollBy(y: 1)

    let scrolledArtifacts = renderer.render(
      view,
      context: .init(identity: testIdentity("Root"))
    )

    #expect(scrolledArtifacts.rasterSurface.lines.prefix(2) == ["Row 1", "Row 2"])
    #expect(scrolledArtifacts.commitEffects.lifecycle.isEmpty)
  }

  @Test("custom View types can author through body like SwiftUI")
  func customBodyBasedViewsResolveThroughBody() {
    let resolved = Resolver().resolve(
      BodyBasedCard(
        title: "Status",
        value: "Ready"
      ),
      in: .init(identity: testIdentity("Root"))
    )

    #expect(resolved.descendant(withText: "Status") != nil)
    #expect(resolved.descendant(withText: "Ready") != nil)
  }

  @Test("body-based custom views compose with external modifiers and preserve semantics")
  func bodyBasedViewsComposeWithModifiers() {
    let artifacts = DefaultRenderer().render(
      BodyBasedCard(
        title: "Queue",
        value: "Build"
      )
      .id(testIdentity("QueueCard"))
      .semanticMetadata(.init(scrollRole: .scrollView))
      .foregroundStyle(.tint),
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.resolvedTree.identity == testIdentity("QueueCard"))
    #expect(artifacts.resolvedTree.semanticMetadata.scrollRole == .scrollView)
    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("Queue"))
  }

  @Test("@State persists on the same view instance when local button actions fire")
  func statePersistsAcrossRepeatedResolutionOfTheSameViewInstance() throws {
    let actionRegistry = ActionRegistry()
    let view = BodyBasedStatefulCounter()

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let initialArtifacts = renderer.render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        draftActionRegistry: actionRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(initialArtifacts.rasterSurface.lines.contains("Count 0"))

    let actionIdentity = try #require(
      initialArtifacts.semanticSnapshot.focusRegions.first?.identity)
    #expect(actionRegistry.dispatch(identity: actionIdentity))

    let updatedArtifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("Root"))
    )

    #expect(updatedArtifacts.rasterSurface.lines.contains("Count 1"))
  }

  // STUI-1241: a snapshot graph is not a mount lifetime (State.swift's
  // snapshot mirror), so a dispatch to an owner a later snapshot removed still
  // reaches the next snapshot of the same view value.
  @Test("a snapshot dispatch to a removed owner reaches a later snapshot of the same instance")
  func snapshotDispatchToRemovedOwnerReachesLaterSnapshot() throws {
    let actionRegistry = ActionRegistry()
    let visibility = SnapshotCounterVisibility()
    let view = RemovableSnapshotCounter(visibility: visibility)

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let initialArtifacts = renderer.render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        draftActionRegistry: actionRegistry,
        applyEnvironmentValues: true
      )
    )
    #expect(initialArtifacts.rasterSurface.lines.contains("Count 0"))
    let actionIdentity = try #require(
      initialArtifacts.semanticSnapshot.focusRegions.first?.identity)

    visibility.isShown = false
    let hidden = renderer.render(view, context: .init(identity: testIdentity("Root")))
    #expect(hidden.rasterSurface.lines.contains("Hidden"))

    withSnapshotDispatchDiagnostics {
      #expect(actionRegistry.dispatch(identity: actionIdentity))
    }

    visibility.isShown = true
    let updatedArtifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("Root"))
    )
    #expect(updatedArtifacts.rasterSurface.lines.contains("Count 1"))
  }

  @Test("@State projected bindings drive controls on the same view instance")
  func stateProjectedBindingsDriveControls() throws {
    let keyHandlerRegistry = KeyHandlerRegistry()
    let view = BodyBasedStatefulField()

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let initialArtifacts = renderer.render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        draftKeyHandlerRegistry: keyHandlerRegistry,
        applyEnvironmentValues: true
      )
    )

    let fieldIdentity = try #require(initialArtifacts.semanticSnapshot.focusRegions.first?.identity)
    #expect(
      keyHandlerRegistry.dispatch(identity: fieldIdentity, keyPress: KeyPress(.character("H")))
    )
    #expect(
      keyHandlerRegistry.dispatch(identity: fieldIdentity, keyPress: KeyPress(.character("i")))
    )

    let updatedArtifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("Root"))
    )

    #expect(updatedArtifacts.rasterSurface.lines.contains(where: { $0.contains("Name: Hi") }))
  }

  @Test(
    "@State reads in body use graph-owned slots when a view is re-rendered through bindings")
  func stateReadsInBodyUseGraphOwnedSlots() throws {
    let actionRegistry = ActionRegistry()
    let renderer = DefaultRenderer()
    let view = BodyBasedStatefulCounter()
    let context = ResolveContext(
      identity: testIdentity("Root"),
      draftActionRegistry: actionRegistry,
      applyEnvironmentValues: true
    )

    let initialArtifacts = renderer.render(
      view,
      context: context
    )

    #expect(initialArtifacts.rasterSurface.lines.contains("Count 0"))

    let actionIdentity = try #require(
      initialArtifacts.semanticSnapshot.focusRegions.first?.identity)
    #expect(actionRegistry.dispatch(identity: actionIdentity))

    let updatedArtifacts = renderer.render(
      view,
      context: context
    )

    #expect(updatedArtifacts.rasterSurface.lines.contains("Count 1"))
  }

  @Test(
    "@State button actions stay bound to their original runtime scope when the same view instance is rebound"
  )
  func stateButtonActionsStayBoundToTheirOriginalRuntimeScope() throws {
    let view = BodyBasedStatefulCounter()
    let firstActionRegistry = ActionRegistry()
    let secondActionRegistry = ActionRegistry()
    let firstRenderer = DefaultRenderer()
    let secondRenderer = DefaultRenderer()

    let firstContext = ResolveContext(
      identity: testIdentity("RootA"),
      draftActionRegistry: firstActionRegistry,
      applyEnvironmentValues: true
    )
    let firstArtifacts = firstRenderer.render(
      view,
      context: firstContext
    )
    let firstActionIdentity = try #require(
      firstArtifacts.semanticSnapshot.focusRegions.first?.identity
    )

    let secondContext = ResolveContext(
      identity: testIdentity("RootB"),
      draftActionRegistry: secondActionRegistry,
      applyEnvironmentValues: true
    )
    let secondArtifacts = secondRenderer.render(
      view,
      context: secondContext
    )
    let secondActionIdentity = try #require(
      secondArtifacts.semanticSnapshot.focusRegions.first?.identity
    )

    #expect(firstActionIdentity != secondActionIdentity)
    #expect(firstActionRegistry.dispatch(identity: firstActionIdentity))

    let updatedFirstArtifacts = firstRenderer.render(
      view,
      context: firstContext
    )
    let updatedSecondArtifacts = secondRenderer.render(
      view,
      context: secondContext
    )

    #expect(updatedFirstArtifacts.rasterSurface.lines.contains("Count 1"))
    #expect(updatedSecondArtifacts.rasterSurface.lines.contains("Count 0"))
  }

  @Test("public metadata modifiers update resolved identity, layout, draw, and semantic state")
  func publicMetadataModifiersUpdateResolvedState() {
    let resolved = Resolver().resolve(
      Text("Go")
        .foregroundStyle(.tint)
        .id(testIdentity("Explicit", "Button"))
        .layoutPriority(2)
        .focusable(),
      in: .init(identity: testIdentity("Root"))
    )

    #expect(resolved.identity == testIdentity("Explicit", "Button"))
    #expect(resolved.layoutMetadata.layoutPriority == 2)
    #expect(resolved.drawMetadata.foregroundStyle == .semantic(.tint))
    #expect(resolved.semanticMetadata.isFocusable == true)
    #expect(resolved.semanticMetadata.participatesInPointerHitTesting)
  }

  @Test("focusable false and explicit semantic opt-out both suppress built-in top-level focus")
  func explicitFocusOptOutSuppressesAutomaticControlFocus() {
    let modifierOptOut = DefaultRenderer().render(
      Button("Save") {}
        .focusable(false),
      context: .init(identity: testIdentity("ModifierOptOut"))
    )
    let explicitlyExcluded = DefaultRenderer().render(
      Button("Save") {}
        .semanticMetadata(.init(isFocusable: false)),
      context: .init(identity: testIdentity("SemanticOptOut"))
    )
    let explicitlyIncludedScrollView = DefaultRenderer().render(
      ScrollView(.vertical) {
        Text("Row 0")
        Text("Row 1")
      }.scrollIndicators(.hidden)
        .id(testIdentity("FocusableScroll"))
        .focusable(),
      context: .init(identity: testIdentity("FocusableScrollRoot"))
    )

    #expect(modifierOptOut.semanticSnapshot.focusRegions.isEmpty)
    #expect(explicitlyExcluded.semanticSnapshot.focusRegions.isEmpty)
    #expect(
      explicitlyIncludedScrollView.semanticSnapshot.focusRegions.map(\.identity)
        == [testIdentity("FocusableScroll")]
    )
  }

  @Test("automatic controls and explicit focusable surfaces share the same focus order")
  func automaticControlsAndExplicitFocusableSurfacesShareFocusOrder() {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 1) {
        Button("Action") {}
          .id(testIdentity("ActionButton"))
        ScrollView(.vertical) {
          Text("Scrollable")
        }.scrollIndicators(.hidden)
          .id(testIdentity("FocusableScroll"))
          .focusable()
        Button("Skip") {}
          .id(testIdentity("SkippedButton"))
          .focusable(false)
      },
      context: .init(identity: testIdentity("FocusOrderRoot"))
    )

    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity)
        == [testIdentity("ActionButton"), testIdentity("FocusableScroll")]
    )
  }

  @Test(
    "draw metadata merge multiplies opacity, making an explicit reset impossible")
  func drawMetadataOpacityMergeMultiplies() {
    // The ambient-propagation contract: same-node `.opacity` chains compound
    // multiplicatively, matching SwiftUI — `.opacity(0.4)` followed by
    // `.opacity(1)` stays 0.4, and a later wrapper can only fade further.
    let inherited = Resolver().resolve(
      Text("Dim")
        .drawMetadata(.init(opacity: 0.4))
        .drawMetadata(.init()),
      in: .init(identity: testIdentity("InheritedOpacity"))
    )
    let reset = Resolver().resolve(
      Text("Reset")
        .drawMetadata(.init(opacity: 0.4))
        .drawMetadata(.init(opacity: 1)),
      in: .init(identity: testIdentity("ResetOpacity"))
    )
    let compounded = Resolver().resolve(
      Text("Compound")
        .drawMetadata(.init(opacity: 0.4))
        .drawMetadata(.init(opacity: 0.5)),
      in: .init(identity: testIdentity("CompoundOpacity"))
    )

    #expect(inherited.drawMetadata.opacity == 0.4)
    #expect(inherited.drawMetadata.explicitOpacity == 0.4)
    #expect(reset.drawMetadata.opacity == 0.4)
    #expect(reset.drawMetadata.explicitOpacity == 0.4)
    #expect(abs(compounded.drawMetadata.opacity - 0.2) < 0.0001)
  }

  @Test("draw metadata keeps list-specific fields in a dedicated list-style payload")
  func drawMetadataUsesDedicatedListStylePayload() throws {
    let resolved = Resolver().resolve(
      Text("Row")
        .drawMetadata(
          .init(
            listStyle: .init(
              rowBackgroundStyle: AnyShapeStyle(Color.blue),
              rowSeparatorBottomVisibility: .hidden
            )
          )
        )
        .drawMetadata(
          .init(
            listStyle: .init(
              rowForegroundStyle: AnyShapeStyle(Color.yellow),
              sectionSeparatorTopVisibility: .hidden
            )
          )
        ),
      in: .init(identity: testIdentity("ListStylePayload"))
    )

    let listStyle = try #require(resolved.drawMetadata.listStyle)

    #expect(listStyle.rowForegroundStyle == AnyShapeStyle(Color.yellow))
    #expect(listStyle.rowBackgroundStyle == AnyShapeStyle(Color.blue))
    #expect(listStyle.rowSeparatorBottomVisibility == .hidden)
    #expect(listStyle.sectionSeparatorTopVisibility == .hidden)

    // Compatibility accessors still read through the dedicated list-style payload.
    #expect(resolved.drawMetadata.listRowForegroundStyle == AnyShapeStyle(Color.yellow))
    #expect(resolved.drawMetadata.listRowBackgroundStyle == AnyShapeStyle(Color.blue))
  }

  @Test("environment values can be injected, overridden, and read structurally")
  func environmentValuesCanBeReadAndOverridden() {
    var rootEnvironmentValues = EnvironmentValues()
    rootEnvironmentValues.sampleTheme = .init(
      accent: "root-accent",
      emphasis: "root-emphasis"
    )

    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        SampleThemeEnvironmentLabel(prefix: "Root")
        Group {
          SampleThemeEnvironmentLabel(prefix: "Inner")
        }
        .environment(
          \.sampleTheme,
          .init(accent: "nested-accent", emphasis: "nested-emphasis")
        )
      },
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: rootEnvironmentValues
      )
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "Root: root-accent",
        "Inner: nested-accent",
      ])
    #expect(
      artifacts.resolvedTree.environmentSnapshot.values[String(reflecting: SampleThemeKey.self)]
        != nil)
  }

  @Test("transformEnvironment mutates inherited values for descendants")
  func transformEnvironmentMutatesInheritedValues() {
    let resolved = Resolver().resolve(
      SurfaceNameEnvironmentLabel()
        .transformEnvironment(\.surfaceName) { name in
          name += "-styled"
        }
        .environment(\.surfaceName, "terminal"),
      in: .init(identity: testIdentity("Root"))
    )

    #expect(resolved.drawPayload == .text("Surface: terminal-styled"))
    #expect(
      resolved.environmentSnapshot.values[String(reflecting: SurfaceNameKey.self)]
        == "\"terminal-styled\""
    )
  }

  @Test("padding and frame participate in measurement and placement")
  func paddingAndFrameParticipateInLayout() {
    let artifacts = DefaultRenderer().render(
      Text("Hi")
        .padding(.init(all: 1))
        .frame(width: 6, height: 5, alignment: .bottomTrailing),
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 6, height: 5))
    #expect(artifacts.placedTree.kind == .view(.frame))
    #expect(artifacts.placedTree.children.count == 1)
    #expect(artifacts.placedTree.children[0].kind == .view(.padding))
    #expect(artifacts.placedTree.children[0].bounds.origin == .init(x: 2, y: 2))
    #expect(artifacts.placedTree.children[0].bounds.size == .init(width: 4, height: 3))
  }

  @Test("background and overlay are size-neutral wrappers on the new surface")
  func backgroundAndOverlayAreSizeNeutral() {
    let backgroundArtifacts = DefaultRenderer().render(
      Text("Hi").background {
        Text("WIDE")
      },
      context: .init(identity: testIdentity("Background"))
    )
    let overlayArtifacts = DefaultRenderer().render(
      Text("Hi").overlay {
        Text("X")
      },
      context: .init(identity: testIdentity("Overlay"))
    )

    #expect(backgroundArtifacts.measuredTree.measuredSize == .init(width: 2, height: 1))
    #expect(overlayArtifacts.measuredTree.measuredSize == .init(width: 2, height: 1))
    #expect(backgroundArtifacts.rasterSurface.lines == ["Hi"])
    #expect(overlayArtifacts.rasterSurface.lines == ["Xi"])
  }

  @Test("text preserves filled underlay backgrounds when composited on top")
  @MainActor
  func textPreservesFilledUnderlayBackground() {
    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = .init(
      foregroundColor: .yellow,
      backgroundColor: hexColor("#112233"),
      tintColor: .cyan,
      source: .override
    )

    let artifacts = DefaultRenderer().render(
      Text("Hi")
        .frame(width: 4, height: 1, alignment: .leading)
        .background(.background),
      context: .init(
        identity: testIdentity("BackgroundFill"),
        environmentValues: environmentValues
      )
    )

    #expect(artifacts.rasterSurface.lines == ["Hi  "])
    #expect(
      artifacts.rasterSurface.cells[0][0].style
        == .init(
          foregroundColor: .yellow,
          backgroundColor: hexColor("#112233")
        ))
    #expect(
      artifacts.rasterSurface.cells[0][1].style
        == .init(
          foregroundColor: .yellow,
          backgroundColor: hexColor("#112233")
        ))
  }

  @Test("compositingGroup order changes public blendMode raster output")
  @MainActor
  func compositingGroupOrderChangesPublicBlendModeRasterOutput() throws {
    let backdrop = Color(red: 0.15, green: 0.35, blue: 0.85, profile: .linearSRGB)
    let first = Color(red: 0.90, green: 0.30, blue: 0.20, profile: .linearSRGB)
    let second = Color(red: 0.20, green: 0.80, blue: 0.45, profile: .linearSRGB)

    let blendThenGroupStyle = try renderedFirstCellStyle(identity: "BlendThenGroup") {
      ZStack(alignment: .topLeading) {
        Rectangle().fill(backdrop).frame(width: 1, height: 1)
        ZStack(alignment: .topLeading) {
          Rectangle().fill(first).frame(width: 1, height: 1)
          Rectangle().fill(second).frame(width: 1, height: 1)
        }
        .blendMode(.multiply)
        .compositingGroup()
      }
    }
    let groupThenBlendStyle = try renderedFirstCellStyle(identity: "GroupThenBlend") {
      ZStack(alignment: .topLeading) {
        Rectangle().fill(backdrop).frame(width: 1, height: 1)
        ZStack(alignment: .topLeading) {
          Rectangle().fill(first).frame(width: 1, height: 1)
          Rectangle().fill(second).frame(width: 1, height: 1)
        }
        .compositingGroup()
        .blendMode(.multiply)
      }
    }
    let expectedBlendThenGroup = second.composited(
      over: first,
      mode: .multiply,
      workingSpace: .linearSRGB
    )
    let expectedGroupThenBlend = second.composited(
      over: backdrop,
      mode: .multiply,
      workingSpace: .linearSRGB
    )

    expectSurfaceColor(blendThenGroupStyle.backgroundColor, equals: expectedBlendThenGroup)
    expectSurfaceColor(groupThenBlendStyle.backgroundColor, equals: expectedGroupThenBlend)
    #expect(blendThenGroupStyle.backgroundColor != groupThenBlendStyle.backgroundColor)
  }

  @Test("background before blendMode differs from blendMode before background")
  @MainActor
  func backgroundAndBlendModeOrderAffectRasterOutput() throws {
    let backdrop = Color(red: 0.15, green: 0.35, blue: 0.85, profile: .linearSRGB)
    let childBackground = Color(red: 0.90, green: 0.30, blue: 0.20, profile: .linearSRGB)

    let backgroundThenBlendStyle = try renderedFirstCellStyle(identity: "BackgroundThenBlend") {
      ZStack(alignment: .topLeading) {
        Rectangle().fill(backdrop).frame(width: 1, height: 1)
        Text("A")
          .frame(width: 1, height: 1)
          .background(childBackground)
          .blendMode(.multiply)
      }
    }
    let blendThenBackgroundStyle = try renderedFirstCellStyle(identity: "BlendThenBackground") {
      ZStack(alignment: .topLeading) {
        Rectangle().fill(backdrop).frame(width: 1, height: 1)
        Text("A")
          .frame(width: 1, height: 1)
          .blendMode(.multiply)
          .background(childBackground)
      }
    }
    let expectedBlendedBackground = childBackground.composited(
      over: backdrop,
      mode: .multiply,
      workingSpace: .linearSRGB
    )

    expectSurfaceColor(backgroundThenBlendStyle.backgroundColor, equals: expectedBlendedBackground)
    expectSurfaceColor(blendThenBackgroundStyle.backgroundColor, equals: childBackground)
    #expect(backgroundThenBlendStyle.backgroundColor != blendThenBackgroundStyle.backgroundColor)
  }

  @Test("stroked borders keep underlay backgrounds out of the border ring")
  @MainActor
  func strokedBordersKeepUnderlayBackgroundOutOfBorderRing() {
    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = .init(
      foregroundColor: .yellow,
      backgroundColor: hexColor("#112233"),
      tintColor: .cyan,
      source: .override
    )

    let artifacts = DefaultRenderer().render(
      EmptyView()
        .frame(width: 4, height: 3, alignment: .topLeading)
        .background(.background)
        .overlay {
          Rectangle().strokeBorder(Color.red)
        },
      context: .init(
        identity: testIdentity("BorderFill"),
        environmentValues: environmentValues
      )
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "┌──┐",
        "│  │",
        "└──┘",
      ])
    #expect(
      artifacts.rasterSurface.cells[0][0].style
        == ResolvedTextStyle(
          foregroundColor: .red
        ))
    #expect(
      artifacts.rasterSurface.cells[1][1].style
        == ResolvedTextStyle(
          backgroundColor: hexColor("#112233")
        ))
  }

  @Test("translucent view backgrounds preserve alpha for terminal presentation")
  @MainActor
  func translucentViewBackgroundsPreserveAlphaForTerminalPresentation() {
    let background = Color.black.opacity(0.1)

    let artifacts = DefaultRenderer().render(
      Text("path")
        .background(background),
      context: .init(identity: testIdentity("TranslucentTextBackground"))
    )

    #expect(artifacts.rasterSurface.lines == ["path"])
    for cell in artifacts.rasterSurface.cells[0] {
      expectSurfaceColor(cell.style?.backgroundColor, equals: background)
    }
  }

  @Test("rounded border overlays clip background fills to the rounded interior")
  @MainActor
  func roundedBorderOverlayClipsBackgroundFillsToRoundedInterior() {
    let artifacts = DefaultRenderer().render(
      EmptyView()
        .frame(width: 5, height: 3, alignment: .topLeading)
        .background(.warning)
        .overlay {
          RoundedRectangle(cornerRadius: 1).strokeBorder(.danger)
        },
      context: .init(identity: testIdentity("RoundedBorderBackgroundMask"))
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "╭───╮",
        "│   │",
        "╰───╯",
      ])
    #expect(artifacts.rasterSurface.cells[0][0].style?.backgroundColor == nil)
    #expect(artifacts.rasterSurface.cells[1][2].style?.backgroundColor != nil)
  }

  @Test("stroked shapes keep border cells free of interior fill by default")
  @MainActor
  func strokedShapesKeepBorderCellsFreeOfInteriorFill() {
    let artifacts = DefaultRenderer().render(
      RoundedRectangle(cornerRadius: 1)
        .inset(by: 1).fill(.warning)
        .overlay {
          RoundedRectangle(cornerRadius: 1).strokeBorder(.danger)
        }
        .frame(width: 5, height: 3, alignment: .topLeading),
      context: .init(identity: testIdentity("InteriorOnlyFill"))
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "╭───╮",
        "│   │",
        "╰───╯",
      ])
    #expect(artifacts.rasterSurface.cells[0][0].style?.backgroundColor == nil)
    #expect(artifacts.rasterSurface.cells[1][2].style?.backgroundColor != nil)
  }

  @Test("rounded inset fills preserve rounded corner cells on taller containers")
  @MainActor
  func roundedInsetFillsPreserveRoundedCornerCells() {
    let artifacts = DefaultRenderer().render(
      RoundedRectangle(cornerRadius: 1)
        .inset(by: 1).fill(.warning)
        .overlay {
          RoundedRectangle(cornerRadius: 1).strokeBorder(.danger)
        }
        .frame(width: 7, height: 5, alignment: .topLeading),
      context: .init(identity: testIdentity("TallRoundedInteriorFill"))
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "╭─────╮",
        "│     │",
        "│     │",
        "│     │",
        "╰─────╯",
      ])
    #expect(artifacts.rasterSurface.cells[1][1].style?.backgroundColor == nil)
    #expect(artifacts.rasterSurface.cells[1][5].style?.backgroundColor == nil)
    #expect(artifacts.rasterSurface.cells[3][1].style?.backgroundColor == nil)
    #expect(artifacts.rasterSurface.cells[3][5].style?.backgroundColor == nil)
    #expect(artifacts.rasterSurface.cells[2][3].style?.backgroundColor != nil)
  }

  @Test("explicit internal border background styles only the border ring")
  @MainActor
  func explicitBorderBackgroundOnlyStylesBorderRing() {
    let artifacts = DefaultRenderer().render(
      RoundedRectangle(cornerRadius: 1)
        .strokeBorder(.danger, background: BorderBackgroundStyle(AnyShapeStyle(.warning)))
        .frame(width: 5, height: 3, alignment: .topLeading),
      context: .init(identity: testIdentity("BorderBackground"))
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "╭───╮",
        "│   │",
        "╰───╯",
      ])
    #expect(artifacts.rasterSurface.cells[0][0].style?.backgroundColor != nil)
    #expect(artifacts.rasterSurface.cells[1][2].style == nil)
  }

  @Test("the deprecated strokeBorder background still styles the full border ring")
  @MainActor
  @available(*, deprecated)
  func publicStrokeBorderBackgroundStylesBorderRing() {
    let artifacts = DefaultRenderer().render(
      RoundedRectangle(cornerRadius: 1)
        .strokeBorder(.danger, background: .warning)
        .frame(width: 5, height: 3, alignment: .topLeading),
      context: .init(identity: testIdentity("PublicBorderBackground"))
    )

    #expect(artifacts.rasterSurface.lines == ["╭───╮", "│   │", "╰───╯"])
    #expect(artifacts.rasterSurface.cells[0][2].style?.backgroundColor == Color.yellow)
    #expect(artifacts.rasterSurface.cells[1][0].style?.backgroundColor == Color.yellow)
    #expect(artifacts.rasterSurface.cells[1][2].style == nil)
  }

  @Test("border background styles can target each edge independently")
  @MainActor
  func borderBackgroundStylesCanTargetEdgesIndependently() {
    let artifacts = DefaultRenderer().render(
      Rectangle()
        .strokeBorder(
          .separator,
          background: BorderBackgroundStyle(
            top: Color.yellow,
            right: Color.blue,
            bottom: Color.green,
            left: Color.red
          )
        )
        .frame(width: 5, height: 4, alignment: .topLeading),
      context: .init(identity: testIdentity("DirectionalBorderBackground"))
    )

    #expect(artifacts.rasterSurface.lines == ["┌───┐", "│   │", "│   │", "└───┘"])
    #expect(artifacts.rasterSurface.cells[0][0].style?.backgroundColor == Color.yellow)
    #expect(artifacts.rasterSurface.cells[1][0].style?.backgroundColor == Color.red)
    #expect(artifacts.rasterSurface.cells[1][4].style?.backgroundColor == Color.blue)
    #expect(artifacts.rasterSurface.cells[3][2].style?.backgroundColor == Color.green)
    #expect(artifacts.rasterSurface.cells[1][2].style == nil)
  }

  @Test("stroke borders keep the background beneath them")
  @MainActor
  func strokeBordersKeepTheBackgroundBeneathThem() {
    // The fill covers the whole footprint, ring cells included, so the ring
    // shows the fill; the padding around it shows the green surface. Nothing
    // is inferred from the cells outside the ring.
    let artifacts = DefaultRenderer().render(
      RoundedRectangle(cornerRadius: 1)
        .fill(Color.blue)
        .frame(width: 4, height: 3, alignment: .topLeading)
        .overlay {
          RoundedRectangle(cornerRadius: 1)
            .strokeBorder(Color.white, style: .rounded)
        }
        .padding(1)
        .background {
          Rectangle().fill(Color.green)
        },
      context: .init(identity: testIdentity("BorderBackgroundBeneath"))
    )

    #expect(artifacts.rasterSurface.lines == ["      ", " ╭──╮ ", " │  │ ", " ╰──╯ ", "      "])
    #expect(artifacts.rasterSurface.cells[1][2].style?.backgroundColor == Color.blue)
    #expect(artifacts.rasterSurface.cells[2][1].style?.backgroundColor == Color.blue)
    #expect(artifacts.rasterSurface.cells[2][2].style?.backgroundColor == Color.blue)
    #expect(artifacts.rasterSurface.cells[0][2].style?.backgroundColor == Color.green)
    #expect(artifacts.rasterSurface.cells[2][0].style?.backgroundColor == Color.green)
  }

  @Test("an inset fill leaves the stroke border on the surrounding surface")
  @MainActor
  func insetFillLeavesStrokeBorderOnSurroundingSurface() {
    // The built-in control chrome shape: the fill is inset by the stroke
    // width, so the ring cells hold the surface the control sits on.
    let artifacts = DefaultRenderer().render(
      RoundedRectangle(cornerRadius: 1)
        .inset(by: 1)
        .fill(Color.blue)
        .frame(width: 4, height: 3, alignment: .topLeading)
        .overlay {
          RoundedRectangle(cornerRadius: 1)
            .strokeBorder(Color.white, style: .rounded)
        }
        .padding(1)
        .background {
          Rectangle().fill(Color.green)
        },
      context: .init(identity: testIdentity("BorderBackgroundInsetFill"))
    )

    #expect(artifacts.rasterSurface.lines == ["      ", " ╭──╮ ", " │  │ ", " ╰──╯ ", "      "])
    #expect(artifacts.rasterSurface.cells[1][2].style?.backgroundColor == Color.green)
    #expect(artifacts.rasterSurface.cells[2][1].style?.backgroundColor == Color.green)
    #expect(artifacts.rasterSurface.cells[2][2].style?.backgroundColor == Color.blue)
  }

  @Test("a highlighted neighbour never bleeds into a stroke border")
  @MainActor
  func highlightedNeighbourNeverBleedsIntoStrokeBorder() {
    // The reported shape: a selected row directly above a text field. The
    // field's top edge used to take the row's highlight as its background.
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("row")
          .frame(width: 6, alignment: .leading)
          .background {
            Rectangle().fill(Color.magenta)
          }
        RoundedRectangle(cornerRadius: 1)
          .inset(by: 1)
          .fill(Color.blue)
          .frame(width: 4, height: 3, alignment: .topLeading)
          .overlay {
            RoundedRectangle(cornerRadius: 1)
              .strokeBorder(Color.white, style: .rounded)
          }
      },
      context: .init(identity: testIdentity("BorderNeighbourHighlight"))
    )

    #expect(artifacts.rasterSurface.lines == ["row   ", "╭──╮", "│  │", "╰──╯"])
    #expect(artifacts.rasterSurface.cells[0][0].style?.backgroundColor == Color.magenta)
    #expect(artifacts.rasterSurface.cells[0][5].style?.backgroundColor == Color.magenta)
    for x in 0..<4 {
      #expect(artifacts.rasterSurface.cells[1][x].style?.backgroundColor == nil)
    }
    #expect(artifacts.rasterSurface.cells[2][1].style?.backgroundColor == Color.blue)
  }

  @Test("terminal appearance derives semantic foreground and background roles")
  @MainActor
  func terminalAppearanceDerivesSemanticRoles() {
    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = .init(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )

    let artifacts = DefaultRenderer().render(
      Text("Hi")
        .frame(width: 4, height: 1, alignment: .leading)
        .background(.background),
      context: .init(
        identity: testIdentity("AppearanceRoles"),
        environmentValues: environmentValues
      )
    )

    #expect(artifacts.rasterSurface.lines == ["Hi  "])
    #expect(
      artifacts.rasterSurface.cells[0][0].style
        == .init(
          foregroundColor: .black,
          backgroundColor: .white
        ))
    #expect(
      artifacts.rasterSurface.cells[0][1].style
        == .init(
          foregroundColor: .black,
          backgroundColor: .white
        ))
  }

  @Test("explicit foregroundStyle and tint override appearance-derived defaults")
  func explicitStyleAndTintOverrideAppearanceDefaults() {
    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = .init(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )

    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("Tint").foregroundStyle(.tint)
        Text("Color").foregroundStyle(Color.red)
        Text("Override").foregroundStyle(.tint).tint(Color.yellow)
      },
      context: .init(
        identity: testIdentity("AppearanceOverrides"),
        environmentValues: environmentValues
      )
    )

    #expect(
      (artifacts.rasterSurface.cells[0][0].style?.foregroundColor?.contrastRatio(to: .white) ?? 0)
        >= 4.5
    )
    #expect(
      artifacts.rasterSurface.cells[1][0].style?.foregroundColor?.hexString()
        == Color.red.hexString()
    )
    #expect(
      artifacts.rasterSurface.cells[2][0].style?.foregroundColor?.hexString()
        == Color.yellow.hexString()
    )
  }

  @Test("node draw metadata foregroundStyle wins over inherited environment foregroundStyle")
  func nodeForegroundStyleOverridesEnvironmentForegroundStyle() {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("Node").foregroundStyle(Color.red)
        Text("Inherited")
      }
      .foregroundStyle(Color.blue),
      context: .init(identity: testIdentity("ForegroundPrecedence"))
    )

    #expect(artifacts.rasterSurface.cells[0][0].style?.foregroundColor == Color.red)
    #expect(artifacts.rasterSurface.cells[1][0].style?.foregroundColor == Color.blue)
  }

  @Test("resolveStyleColorResult resolves semantic colors and surfaces empty-gradient diagnostics")
  func colorResolutionDiagnosticsAreExplicit() {
    let theme = Theme(
      foreground: try! .hex("#102030")
    )
    let emptyGradient = LinearGradient(
      gradient: .init(stops: []),
      startPoint: .leading,
      endPoint: .trailing
    )

    #expect(
      resolveStyleColorResult(
        style: .semantic(.foreground),
        theme: theme
      ) == .success(try! .hex("#102030"))
    )
    #expect(
      resolveStyleColorResult(
        style: .linearGradient(emptyGradient),
        theme: .default
      ) == .failure(.emptyGradient)
    )
  }

  @Test("primary and secondary spellings alias the foreground and muted roles")
  func primaryAndSecondarySpellingsAliasThemeRoles() {
    #expect(AnyShapeStyle(.primary) == .semantic(.foreground))
    #expect(AnyShapeStyle(.secondary) == .semantic(.muted))

    let theme = Theme(
      foreground: try! .hex("#102030"),
      muted: try! .hex("#405060")
    )
    #expect(
      resolveStyleColorResult(style: AnyShapeStyle(.primary), theme: theme)
        == .success(try! .hex("#102030"))
    )
    #expect(
      resolveStyleColorResult(style: AnyShapeStyle(.secondary), theme: theme)
        == .success(try! .hex("#405060"))
    )

    let resolved = Resolver().resolve(
      Text("Deemphasized").foregroundStyle(.secondary),
      in: .init(identity: testIdentity("Root"))
    )
    #expect(resolved.drawMetadata.foregroundStyle == .semantic(.muted))
  }

  @Test("opacity-wrapped styles resolve with the amount applied (F172)")
  func opacityWrappedStylesResolveWithAmountApplied() {
    // Color/Gradient fold `.opacity()` eagerly at construction, so the
    // residual `.opacity` shapes reaching the resolver wrap `.semantic`,
    // `.terminalChrome`, and `.tileStyle`. The Primitives resolver
    // previously discarded the amount (the rasterizer's resolver applied
    // it), so `contrastingForegroundStyle` and the text-figure color
    // pipeline saw full-alpha colors for faded styles.
    let theme = Theme(foreground: try! .hex("#102030"))

    let semantic = resolveStyleColorResult(
      style: .opacity(.semantic(.foreground), 0.5),
      theme: theme
    )
    #expect(semantic == .success(try! Color.hex("#102030").opacity(0.5)))

    // Nested wraps compound multiplicatively, matching `Color.opacity`.
    let nested = resolveStyleColorResult(
      style: .opacity(.opacity(.semantic(.foreground), 0.5), 0.5),
      theme: theme
    )
    #expect(nested == .success(try! Color.hex("#102030").opacity(0.25)))

    // The chrome leg resolves through the synthesized appearance and then
    // applies the amount to the resolved tone.
    let appearance = TerminalAppearance(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )
    let chromeTheme = appearance.synthesizedTheme()
    let chromeStyle = AnyShapeStyle(.terminalAccent(.warning))
    let chromeBase = resolveStyleColorResult(style: chromeStyle, theme: chromeTheme)
    let chromeFaded = resolveStyleColorResult(
      style: .opacity(chromeStyle, 0.5),
      theme: chromeTheme
    )
    #expect(chromeFaded == chromeBase.map { $0.opacity(0.5) })
  }

  @Test("terminal chrome shape styles resolve through synthesized appearances")
  func terminalChromeShapeStylesResolveToConcreteColors() {
    let appearance = TerminalAppearance(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )
    let theme = appearance.synthesizedTheme()

    let accent = resolveStyleColor(
      style: AnyShapeStyle(.terminalAccent(.warning)),
      theme: theme
    )
    let surface = resolveStyleColor(
      style: AnyShapeStyle(.terminalSurface(.warning)),
      theme: theme
    )
    let row = resolveStyleColor(
      style: AnyShapeStyle(.terminalRow(.warning, isSelected: true)),
      theme: theme
    )

    #expect(accent != nil)
    #expect(surface != nil)
    #expect(row != nil)
    #expect(accent != surface)
  }

  @Test("explicit theme overrides appearance-derived semantic and chrome colors")
  func explicitThemeOverridesAppearanceDerivedSemanticAndChromeColors() {
    let appearance = TerminalAppearance(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )
    let theme = Theme(
      foreground: try! .hex("#111827"),
      background: try! .hex("#F8FAFC"),
      tint: try! .hex("#2563EB"),
      separator: try! .hex("#CBD5E1"),
      selection: try! .hex("#DBEAFE"),
      placeholder: try! .hex("#94A3B8"),
      link: try! .hex("#2563EB"),
      fill: try! .hex("#F1F5F9"),
      windowBackground: try! .hex("#E2E8F0"),
      success: try! .hex("#16A34A"),
      warning: try! .hex("#D97706"),
      danger: try! .hex("#DC2626"),
      info: try! .hex("#0284C7"),
      muted: try! .hex("#64748B")
    )
    let snapshot = StyleEnvironmentSnapshot(
      appearance: appearance,
      theme: theme
    )

    #expect(
      resolveStyleColor(
        style: .semantic(.warning),
        theme: snapshot.theme
      ) == theme.warning
    )
    #expect(
      resolveStyleColor(
        style: AnyShapeStyle(.terminalAccent(.warning)),
        theme: snapshot.theme,
        appearance: snapshot.appearance
      ) == theme.warning
    )
    #expect(
      resolveStyleColor(
        style: AnyShapeStyle(.terminalAccent(.success)),
        theme: snapshot.theme,
        appearance: snapshot.appearance
      ) == theme.success
    )
  }

  @Test(
    "disabled writes isEnabled into environment and outer disabled overrides inner enabled requests"
  )
  func disabledWritesEnvironmentAndAncestorsOverride() {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        EnvironmentReader(\.isEnabled) { isEnabled in
          Text("Outer \(isEnabled)")
        }
        EnvironmentReader(\.isEnabled) { isEnabled in
          Text("Inner \(isEnabled)")
        }
        .disabled(false)
      }
      .disabled(true),
      context: .init(identity: testIdentity("DisabledHierarchy"))
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "Outer false",
        "Inner false",
      ])
  }

  @Test("disabled nodes are excluded from focus, action, and scroll semantics")
  func disabledNodesAreExcludedFromInteractiveSemantics() {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("Enabled")
          .id(testIdentity("enabled"))
          .focusable()
        Text("Disabled")
          .id(testIdentity("disabled"))
          .disabled(true)
          .focusable()
        Text("Scroll")
          .id(testIdentity("scroll"))
          .disabled(true)
          .semanticMetadata(.init(scrollRole: .scrollView, accessibilityRole: .scrollView))
      },
      context: .init(identity: testIdentity("Semantics"))
    )

    #expect(artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("enabled")])
    #expect(
      artifacts.semanticSnapshot.interactionRegions.map(\.identity) == [testIdentity("enabled")])
    #expect(artifacts.semanticSnapshot.scrollRoutes.isEmpty)
    #expect(artifacts.semanticSnapshot.selectionRoutes.isEmpty)
  }

  @Test("allowsHitTesting is pointer-only and suppresses descendant hit regions")
  func allowsHitTestingIsPointerOnlyAndSubtreeScoped() {
    let buttonIdentity = testIdentity("HitTestingSubtree", "Button")
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Button("Nested button") {}
          .id(buttonIdentity)
      }
      .allowsHitTesting(false),
      context: .init(identity: testIdentity("HitTestingSubtree", "Root"))
    )

    #expect(artifacts.semanticSnapshot.focusRegions.map(\.identity) == [buttonIdentity])
    #expect(
      !artifacts.semanticSnapshot.interactionRegions.contains { $0.identity == buttonIdentity })

    let directIdentity = testIdentity("HitTestingSubtree", "Direct")
    let directArtifacts = DefaultRenderer().render(
      Text("Direct focus target")
        .id(directIdentity)
        .focusable()
        .allowsHitTesting(false),
      context: .init(identity: testIdentity("HitTestingSubtree", "DirectRoot"))
    )

    #expect(directArtifacts.semanticSnapshot.focusRegions.map(\.identity) == [directIdentity])
    #expect(
      !directArtifacts.semanticSnapshot.interactionRegions.contains {
        $0.identity == directIdentity
      })
  }

  @Test("allowsHitTesting suppresses payload and indicator hits without suppressing focus")
  func allowsHitTestingSeparatesPayloadAndIndicatorFocusFromPointerHits() {
    let linkedTextIdentity = testIdentity("HitTestingPayload", "LinkedText")
    let inlineLinkIdentity = inlineLinkIdentity(
      parent: linkedTextIdentity,
      identifier: "InlineLink[0]"
    )
    let linkArtifacts = DefaultRenderer().render(
      Text("Open \(Link("Docs", destination: "https://example.com"))")
        .id(linkedTextIdentity)
        .allowsHitTesting(false),
      context: .init(identity: testIdentity("HitTestingPayload", "LinkRoot"))
    )

    let listIdentity = testIdentity("HitTestingPayload", "List")
    let listRowIdentities = [0, 1].map {
      listRowIdentity(for: listIdentity, rowIndex: $0)
    }
    let listArtifacts = DefaultRenderer().render(
      List(selection: .constant(nil as Int?)) {
        Text("Zero").tag(0)
        Text("One").tag(1)
      }
      .id(listIdentity)
      .allowsHitTesting(false),
      context: .init(identity: testIdentity("HitTestingPayload", "ListRoot")),
      proposal: .init(width: 8, height: 4)
    )

    let scrollIdentity = testIdentity("HitTestingPayload", "Scroll")
    let indicatorIdentity = verticalScrollIndicatorIdentity(for: scrollIdentity)
    let scrollArtifacts = DefaultRenderer().render(
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Row 0")
          Text("Row 1")
          Text("Row 2")
        }
      }
      .id(scrollIdentity)
      .frame(width: 6, height: 2, alignment: .topLeading)
      .allowsHitTesting(false),
      context: .init(identity: testIdentity("HitTestingPayload", "ScrollRoot"))
    )

    #expect(linkArtifacts.semanticSnapshot.focusRegions.map(\.identity) == [inlineLinkIdentity])
    #expect(
      !linkArtifacts.semanticSnapshot.interactionRegions.contains {
        $0.identity == inlineLinkIdentity
      })
    #expect(listArtifacts.semanticSnapshot.focusRegions.map(\.identity) == listRowIdentities)
    #expect(
      listArtifacts.semanticSnapshot.interactionRegions.allSatisfy {
        !listRowIdentities.contains($0.identity)
      })
    #expect(
      scrollArtifacts.semanticSnapshot.focusRegions.map(\.identity) == [
        scrollIdentity, indicatorIdentity,
      ])
    #expect(
      scrollArtifacts.semanticSnapshot.interactionRegions.allSatisfy {
        $0.identity != scrollIdentity && $0.identity != indicatorIdentity
      })
  }

  @Test("style environment snapshot derives control chrome for idle, focused, and disabled states")
  func styleEnvironmentSnapshotDerivesControlChromeStates() {
    let appearance = TerminalAppearance(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )
    let snapshot = StyleEnvironmentSnapshot(appearance: appearance)
    let semanticTheme = snapshot.theme

    let idle = snapshot.controlChrome(
      isEnabled: true,
      isFocused: false
    )
    let focused = snapshot.controlChrome(
      isEnabled: true,
      isFocused: true
    )
    let disabled = snapshot.controlChrome(
      isEnabled: false,
      isFocused: false
    )

    #expect(idle.foregroundStyle == semanticTheme.style(for: .foreground))
    #expect(
      resolveStyleColor(style: idle.backgroundStyle, theme: semanticTheme, appearance: appearance)
        != nil)
    #expect(
      resolveStyleColor(style: idle.borderStyle, theme: semanticTheme, appearance: appearance)
        != nil)
    #expect(idle.opacity == 1)

    #expect(
      resolveStyleColor(
        style: focused.backgroundStyle, theme: semanticTheme, appearance: appearance) != nil)
    #expect(
      resolveStyleColor(style: focused.borderStyle, theme: semanticTheme, appearance: appearance)
        != nil)
    #expect(idle.borderStyle != focused.borderStyle)
    #expect(focused.opacity == 1)

    #expect(disabled.foregroundStyle == semanticTheme.style(for: .placeholder))
    #expect(
      resolveStyleColor(
        style: disabled.backgroundStyle, theme: semanticTheme, appearance: appearance) != nil)
    #expect(
      resolveStyleColor(style: disabled.borderStyle, theme: semanticTheme, appearance: appearance)
        != nil)
    #expect(disabled.opacity == 0.6)
  }

  @Test("Label composes icon and title with SwiftUI-shaped builder semantics")
  func labelRendersIconAndTitle() {
    let artifacts = DefaultRenderer().render(
      Label("Network") {
        Text("◎")
      },
      context: .init(identity: testIdentity("Label"))
    )

    #expect(artifacts.rasterSurface.lines == ["◎ Network"])
  }

  @Test("LabeledContent aligns a muted label against trailing value content")
  func labeledContentRendersLabelAndValue() {
    let artifacts = DefaultRenderer().render(
      LabeledContent("Mode", value: "Accent")
        .frame(width: 14, height: 1, alignment: .leading),
      context: .init(identity: testIdentity("LabeledContent"))
    )

    #expect(artifacts.rasterSurface.lines == ["Mode    Accent"])
  }

  @Test("Toggle registers a local binding action and flips its bound value through the dispatcher")
  func toggleDispatchesLocalBindingAction() {
    final class ToggleBox {
      var isOn = false
    }

    let box = ToggleBox()
    let registry = ActionRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("AccentToggle")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Toggle(
        "Accent Preview",
        isOn: Binding(
          get: { box.isOn },
          set: { box.isOn = $0 }
        )
      )
      .id(testIdentity("AccentToggle")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftActionRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    let dispatched = registry.dispatch(identity: testIdentity("AccentToggle"))

    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("AccentToggle")])
    #expect(dispatched)
    #expect(box.isOn)
  }

  @Test("Stepper uses local action and arrow-key handling while clamping to its bounds")
  func stepperDispatchesAndClamps() {
    final class ValueBox {
      var value = 0
    }

    let box = ValueBox()
    let actionRegistry = ActionRegistry()
    let keyRegistry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("CountStepper")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Stepper(
        "Count",
        value: Binding(
          get: { box.value },
          set: { box.value = $0 }
        ), in: 0...2
      )
      .id(testIdentity("CountStepper")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftActionRegistry: actionRegistry,
        draftKeyHandlerRegistry: keyRegistry,
        applyEnvironmentValues: true
      )
    )

    let dispatched = actionRegistry.dispatch(identity: testIdentity("CountStepper"))

    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("CountStepper")])
    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("Count"))
    #expect(dispatched)
    #expect(box.value == 1)
    #expect(
      keyRegistry.dispatch(identity: testIdentity("CountStepper"), keyPress: KeyPress(.arrowRight)))
    #expect(box.value == 2)
    #expect(
      !keyRegistry.dispatch(identity: testIdentity("CountStepper"), keyPress: KeyPress(.arrowRight))
    )
    #expect(
      keyRegistry.dispatch(identity: testIdentity("CountStepper"), keyPress: KeyPress(.arrowLeft)))
    #expect(box.value == 1)

    // T256: external writes also take effect before the next render. Inactive
    // input must preserve these raw values rather than normalize the model.
    box.value = 3
    #expect(!actionRegistry.dispatch(identity: testIdentity("CountStepper")))
    #expect(box.value == 3)
    box.value = -1
    #expect(
      !keyRegistry.dispatch(identity: testIdentity("CountStepper"), keyPress: KeyPress(.arrowLeft)))
    #expect(box.value == -1)
  }

  @Test("Slider adjusts through left-right keys and renders a track plus value")
  func sliderHandlesArrowKeysAndRendersTrack() {
    final class ValueBox {
      var value = 1
    }

    let box = ValueBox()
    let keyRegistry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("ValueSlider")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Slider(
        "Value",
        value: Binding(
          get: { box.value },
          set: { box.value = $0 }
        ), in: 0...4
      )
      .id(testIdentity("ValueSlider")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: keyRegistry,
        applyEnvironmentValues: true
      )
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("ValueSlider")])
    #expect(surface.contains("Value"))
    #expect(surface.contains("●"))
    #expect(
      keyRegistry.dispatch(identity: testIdentity("ValueSlider"), keyPress: KeyPress(.arrowRight)))
    #expect(box.value == 2)
    #expect(
      keyRegistry.dispatch(identity: testIdentity("ValueSlider"), keyPress: KeyPress(.arrowLeft)))
    #expect(box.value == 1)
  }

  @Test("Double Stepper and Slider support clean fractional values")
  func doubleAdjustableControlsRenderCleanFractionalValues() {
    final class StepperBox {
      var value = 0.2
    }

    final class SliderBox {
      var value = 0.45
    }

    let stepperBox = StepperBox()
    let sliderBox = SliderBox()
    let actionRegistry = ActionRegistry()
    let keyRegistry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("DoubleSlider")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      VStack(alignment: .leading, spacing: 1) {
        Stepper(
          "Amount",
          value: Binding(
            get: { stepperBox.value },
            set: { stepperBox.value = $0 }
          ),
          in: 0.0...1.0,
          step: 0.1
        )
        .id(testIdentity("DoubleStepper"))

        Slider(
          "Ratio",
          value: Binding(
            get: { sliderBox.value },
            set: { sliderBox.value = $0 }
          ),
          in: 0.0...1.0,
          step: 0.1
        )
        .id(testIdentity("DoubleSlider"))
      },
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftActionRegistry: actionRegistry,
        draftKeyHandlerRegistry: keyRegistry,
        applyEnvironmentValues: true
      )
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(surface.contains("Amount"))
    #expect(surface.contains("Ratio"))
    #expect(surface.contains("0.2"))
    #expect(surface.contains("0.45"))
    #expect(!surface.contains("0.200000"))
    #expect(!surface.contains("0.449999"))
    #expect(actionRegistry.dispatch(identity: testIdentity("DoubleStepper")))
    #expect(stepperBox.value == 0.3)
    #expect(
      keyRegistry.dispatch(identity: testIdentity("DoubleSlider"), keyPress: KeyPress(.arrowRight)))
    #expect(sliderBox.value == 0.55)
  }

  @Test("Double Slider without a step is continuous")
  func doubleSliderDefaultsToContinuousAdjustment() {
    final class SliderBox {
      var value = 0.5
    }

    let box = SliderBox()
    let keyRegistry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("ContinuousSlider")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Slider(
        "Opacity",
        value: Binding(
          get: { box.value },
          set: { box.value = $0 }
        ),
        in: 0.0...1.0
      )
      .id(testIdentity("ContinuousSlider")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: keyRegistry,
        applyEnvironmentValues: true
      )
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(surface.contains("0.5"))
    // The SwiftUI-shaped call is not a two-position control: arrows move a
    // tenth of the span, not the whole range.
    #expect(
      keyRegistry.dispatch(
        identity: testIdentity("ContinuousSlider"), keyPress: KeyPress(.arrowRight)))
    #expect(box.value == 0.6)
    #expect(
      keyRegistry.dispatch(
        identity: testIdentity("ContinuousSlider"), keyPress: KeyPress(.arrowLeft)))
    #expect(box.value == 0.5)
  }

  @Test("Continuous slider steps derive from the span")
  func continuousSliderStepsDeriveFromSpan() {
    let unit = continuousSliderSteps(for: 0.0...1.0)
    #expect(abs(unit.track - 0.01) < 1e-12)
    #expect(abs(unit.adjustment - 0.1) < 1e-12)

    let byte = continuousSliderSteps(for: 0.0...255.0)
    #expect(byte.track == 1)
    #expect(byte.adjustment == 10)

    let wide = continuousSliderSteps(for: 0.0...1000.0)
    #expect(wide.track == 10)
    #expect(wide.adjustment == 100)

    let degenerate = continuousSliderSteps(for: 1.0...1.0)
    #expect(degenerate.track == 1)
    #expect(degenerate.adjustment == 1)
  }

  @Test("Slider track uses fractional pointer locations")
  func sliderTrackUsesFractionalPointerLocations() {
    final class SliderBox {
      var value = 0.0
    }

    let box = SliderBox()
    let pointerRegistry = PointerHandlerRegistry()
    let controlIdentity = testIdentity("PreciseSlider")
    var context = ResolveContext(identity: testIdentity("Root"))
    context.draftPointerHandlerRegistry = pointerRegistry
    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    _ = renderer.render(
      Slider(
        "Precision",
        value: Binding(
          get: { box.value },
          set: { box.value = $0 }
        ),
        in: 0.0...1.0,
        step: 0.01
      )
      .id(controlIdentity),
      context: context
    )

    let route = primaryRoute(for: sliderTrackIdentity(for: controlIdentity))
    let targetRect = CellRect(origin: .zero, size: .init(width: 4, height: 1))
    let metrics = CellPixelMetrics(width: 10, height: 20, source: .reported)

    #expect(
      pointerRegistry.dispatch(
        route: route,
        event: .init(
          kind: .down(.primary),
          location: .subCell(
            location: Point(x: 1.75, y: 0.5),
            source: .nativePixels,
            metrics: metrics
          ),
          targetRect: targetRect
        )
      ).wantsPointerStream
    )
    // Track centers span 0.5...3.5; protected track slots contain no caps.
    #expect(box.value == 0.42)

    #expect(
      pointerRegistry.dispatch(
        route: route,
        event: .init(
          kind: .dragged(.primary),
          location: .cellFallback(.init(x: 2, y: 0)),
          targetRect: targetRect
        )
      ).wantsPointerStream
    )
    #expect(box.value == 0.67)
  }

  @Test("Stepper renders its editing chrome directly from focus")
  func stepperRendersEditingChromeFromFocus() {
    func render(focused: Bool) -> RasterSurface {
      var environmentValues = EnvironmentValues()
      environmentValues.focusedIdentity = focused ? testIdentity("ActiveStepper") : nil
      return DefaultRenderer().render(
        Stepper("Count", value: .constant(1), in: 0...4)
          .id(testIdentity("ActiveStepper")),
        context: .init(
          identity: testIdentity("Root"),
          environmentValues: environmentValues
        )
      ).rasterSurface
    }

    #expect(render(focused: false) != render(focused: true))
  }

  @Test("Slider renders its editing chrome directly from focus")
  func sliderRendersEditingChromeFromFocus() {
    func render(focused: Bool) -> RasterSurface {
      var environmentValues = EnvironmentValues()
      environmentValues.focusedIdentity = focused ? testIdentity("ActiveSlider") : nil
      return DefaultRenderer().render(
        Slider("Value", value: .constant(2), in: 0...4)
          .id(testIdentity("ActiveSlider")),
        context: .init(
          identity: testIdentity("Root"),
          environmentValues: environmentValues
        )
      ).rasterSurface
    }

    #expect(render(focused: false) != render(focused: true))
  }

  @Test("focused Stepper and Slider share the row-control focus rail")
  func focusedAdjustableControlsUseSharedFocusRail() {
    func render<V: View>(
      id: Identity,
      _ view: V
    ) -> String {
      var environmentValues = EnvironmentValues()
      environmentValues.focusedIdentity = id
      return DefaultRenderer().render(
        view.id(id),
        context: .init(
          identity: testIdentity("Root"),
          environmentValues: environmentValues
        )
      ).rasterSurface.lines.joined(separator: "\n")
    }

    let stepperSurface = render(
      id: testIdentity("RailStepper"),
      Stepper("Count", value: .constant(1), in: 0...4)
    )
    let sliderSurface = render(
      id: testIdentity("RailSlider"),
      Slider("Value", value: .constant(2), in: 0...4)
    )

    #expect(stepperSurface.contains("▌ Count"))
    #expect(sliderSurface.contains("▌ Value"))
  }

  @Test("pressed Stepper and Slider do not introduce the focus rail")
  func pressedAdjustableControlsDoNotShowFocusRail() {
    func render<V: View>(
      id: Identity,
      _ view: V
    ) -> String {
      var environmentValues = EnvironmentValues()
      environmentValues.pressedIdentity = id
      return DefaultRenderer().render(
        view.id(id),
        context: .init(
          identity: testIdentity("Root"),
          environmentValues: environmentValues
        )
      ).rasterSurface.lines.joined(separator: "\n")
    }

    let stepperSurface = render(
      id: testIdentity("PressedRailStepper"),
      Stepper("Count", value: .constant(1), in: 0...4)
    )
    let sliderSurface = render(
      id: testIdentity("PressedRailSlider"),
      Slider("Value", value: .constant(2), in: 0...4)
    )

    #expect(!stepperSurface.contains("▌ Count"))
    #expect(!sliderSurface.contains("▌ Value"))
  }

  @Test(
    "TextField shows its prompt when idle, shows a cursor while active, and local key handling mutates the bound string"
  )
  func textFieldHandlesPromptCursorAndKeyInput() {
    final class TextBox {
      var value = ""
    }

    let box = TextBox()
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("NameField")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let focusedArtifacts = renderer.render(
      TextField(
        "Name",
        text: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      )
      .id(testIdentity("NameField")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )
    let promptArtifacts = DefaultRenderer().render(
      TextField("Name", text: .constant("")),
      context: .init(identity: testIdentity("PromptField"))
    )

    #expect(
      focusedArtifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("NameField")])
    #expect(!focusedArtifacts.rasterSurface.lines.joined(separator: "\n").isEmpty)
    #expect(!promptArtifacts.rasterSurface.lines.joined(separator: "\n").isEmpty)

    #expect(
      registry.dispatch(identity: testIdentity("NameField"), keyPress: KeyPress(.character("A"))))
    #expect(box.value == "A")
    #expect(registry.dispatch(identity: testIdentity("NameField"), keyPress: KeyPress(.space)))
    #expect(box.value == "A ")
    #expect(registry.dispatch(identity: testIdentity("NameField"), keyPress: KeyPress(.backspace)))
    #expect(box.value == "A")
  }

  @Test("TextField inserts typed characters at the moved caret")
  func textFieldInsertsAtMovedCaret() {
    final class TextBox {
      var value = "ac"
    }

    let box = TextBox()
    let identity = testIdentity("MovedCaretNameField")
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = identity

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    _ = renderer.render(
      TextField(
        "Name",
        text: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      )
      .id(identity)
      .textFieldStyle(.plain),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.arrowLeft)))
    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.character("b"))))
    #expect(box.value == "abc")
  }

  @Test("TextField backspace deletes before the moved caret")
  func textFieldBackspaceDeletesBeforeMovedCaret() {
    final class TextBox {
      var value = "abc"
    }

    let box = TextBox()
    let identity = testIdentity("BackspaceMovedCaretNameField")
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = identity

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    _ = renderer.render(
      TextField(
        "Name",
        text: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      )
      .id(identity)
      .textFieldStyle(.plain),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.arrowLeft)))
    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.backspace)))
    #expect(box.value == "ac")
  }

  @Test("TextField home and end move the caret within the line")
  func textFieldHomeAndEndMoveCaret() {
    final class TextBox {
      var value = "ac"
    }

    let box = TextBox()
    let identity = testIdentity("HomeEndNameField")
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = identity

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    _ = renderer.render(
      TextField(
        "Name",
        text: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      )
      .id(identity)
      .textFieldStyle(.plain),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.home)))
    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.character("b"))))
    #expect(box.value == "bac")
    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.end)))
    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.character("d"))))
    #expect(box.value == "bacd")
  }

  @Test("plain TextFieldStyle removes chrome while keeping active text entry visible")
  func plainTextFieldStyleRemovesChrome() {
    let artifacts = DefaultRenderer().render(
      TextField("Name", text: .constant("Ada"))
        .id(testIdentity("PlainField"))
        .textFieldStyle(.plain),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: {
          var values = EnvironmentValues()
          values.focusedIdentity = testIdentity("PlainField")
          return values
        }()
      )
    )

    #expect(artifacts.rasterSurface.lines == ["Ada_"])
  }

  @Test("custom TextFieldStyle can render field content")
  func customTextFieldStyleCanRenderFieldContent() {
    let identity = testIdentity("CustomFieldContent")
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = identity

    let artifacts = DefaultRenderer().render(
      TextField("Name", text: .constant("Ada"))
        .id(identity)
        .textFieldStyle(FieldContentProbeStyle()),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        applyEnvironmentValues: true
      )
    )

    #expect(artifacts.rasterSurface.lines == ["Ada_"])
  }

  @Test("roundedBorder TextField expands to fill an explicit frame width")
  func roundedBorderTextFieldFillsFrameWidth() {
    let artifacts = DefaultRenderer().render(
      TextField("Name", text: .constant("Ada"))
        .frame(width: 12, height: 3, alignment: .leading),
      context: .init(identity: testIdentity("WideField"))
    )

    let lines = artifacts.rasterSurface.lines
    #expect(lines.count == 3)
    #expect(lines.allSatisfy { $0.count == 12 || $0.isEmpty })
    #expect(lines.joined(separator: "\n").contains("╭"))
    #expect(lines.joined(separator: "\n").contains("╮"))
  }

  @Test("DisclosureGroup toggles expansion through the local action path and reveals its content")
  func disclosureGroupDispatchesLocalExpansionAction() {
    final class ExpansionBox {
      var isExpanded = false
    }

    let box = ExpansionBox()
    let registry = ActionRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("Disclosure")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let collapsedArtifacts = renderer.render(
      DisclosureGroup(
        "Options",
        isExpanded: Binding(
          get: { box.isExpanded },
          set: { box.isExpanded = $0 }
        )
      ) {
        Text("Detail")
      }
      .id(testIdentity("Disclosure")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftActionRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    let dispatched = registry.dispatch(identity: testIdentity("Disclosure"))

    let expandedArtifacts = DefaultRenderer().render(
      DisclosureGroup(
        "Options",
        isExpanded: Binding(
          get: { box.isExpanded },
          set: { box.isExpanded = $0 }
        )
      ) {
        Text("Detail")
      }
      .id(testIdentity("Disclosure")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues
      )
    )

    #expect(!collapsedArtifacts.rasterSurface.lines.joined(separator: "\n").contains("Detail"))
    #expect(dispatched)
    #expect(box.isExpanded)
    #expect(expandedArtifacts.rasterSurface.lines.joined(separator: "\n").contains("Detail"))
  }

  @Test("focused DisclosureGroup and Menu share the activation-row focus rail")
  func focusedActivationRowsUseSharedFocusRail() {
    func render<V: View>(
      id: Identity,
      _ view: V
    ) -> String {
      var environmentValues = EnvironmentValues()
      environmentValues.focusedIdentity = id
      return DefaultRenderer().render(
        view.id(id),
        context: .init(
          identity: testIdentity("Root"),
          environmentValues: environmentValues
        )
      ).rasterSurface.lines.joined(separator: "\n")
    }

    let disclosureSurface = render(
      id: testIdentity("RailDisclosure"),
      DisclosureGroup("Options", isExpanded: .constant(false)) {
        Text("Detail")
      }
    )
    let menuSurface = render(
      id: testIdentity("RailMenu"),
      Menu("Actions") {
        Button("Open") {}
      }
    )

    #expect(disclosureSurface.contains("▌ ▸ Options"))
    #expect(menuSurface.contains("▌ Actions"))
  }

  @Test("Picker uses tag metadata plus local key handling to update inline selection")
  func pickerUsesTagsAndArrowKeys() {
    final class SelectionBox {
      var value = 0
    }

    let box = SelectionBox()
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("PresetPicker")

    let root = Picker(
      "Preset",
      selection: Binding(
        get: { box.value },
        set: { box.value = $0 }
      )
    ) {
      Text("Zero").tag(0)
      Text("Two").tag(2)
      Text("Four").tag(4)
    }
    .id(testIdentity("PresetPicker"))
    .pickerStyle(.inline)

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      root,
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("PresetPicker")])
    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("▌ Zero"))
    #expect(
      registry.dispatch(identity: testIdentity("PresetPicker"), keyPress: KeyPress(.arrowDown)))
    #expect(box.value == 2)
  }

  @Test("Picker supports optional tag matching and segmented left-right navigation")
  func pickerSupportsOptionalTagsAndSegmentedStyle() {
    final class SelectionBox {
      var value: Int? = 1
    }

    let box = SelectionBox()
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("ModePicker")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Picker(
        "Mode",
        selection: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      ) {
        Text("One").tag(1)
        Text("Two").tag(2)
      }
      .id(testIdentity("ModePicker"))
      .pickerStyle(.segmented),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("Mode"))
    #expect(
      registry.dispatch(identity: testIdentity("ModePicker"), keyPress: KeyPress(.arrowRight)))
    #expect(box.value == 2)
  }

  @Test("Picker radioGroup style renders radio markers and uses vertical navigation")
  func pickerRadioGroupStyleRendersAndNavigates() {
    final class SelectionBox {
      var value = 1
    }

    let box = SelectionBox()
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("RadioPicker")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Picker(
        "Mode",
        selection: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      ) {
        Text("One").tag(1)
        Text("Two").tag(2)
        Text("Three").tag(3)
      }
      .id(testIdentity("RadioPicker"))
      .pickerStyle(.radioGroup),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("RadioPicker")])
    #expect(surface.contains("( ) Two"))
    #expect(
      registry.dispatch(identity: testIdentity("RadioPicker"), keyPress: KeyPress(.arrowDown)))
    #expect(box.value == 2)
  }

  @Test("Picker radioGroup preserves rounded inset corners across an explicit frame width")
  func pickerRadioGroupPreservesRoundedInsetCornersAcrossFrameWidth() {
    let artifacts = DefaultRenderer().render(
      Picker("Mode", selection: .constant(1)) {
        Text("One").tag(1)
        Text("Two").tag(2)
        Text("Three").tag(3)
      }
      .pickerStyle(.radioGroup)
      .frame(width: 18, alignment: .leading),
      context: .init(identity: testIdentity("FramedRadioPicker"))
    )

    let selectedRow = artifacts.rasterSurface.cells[2]
    #expect(selectedRow[1].style?.backgroundColor == nil)
    #expect(selectedRow[14].style?.backgroundColor != nil)
  }

  @Test("Picker radioGroup preserves its label and leading option under vertical stack compression")
  func pickerRadioGroupPreservesTopRowsUnderCompression() {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("Top")
          .frame(width: 18, height: 1, alignment: .leading)
        Picker("Mode", selection: .constant(1)) {
          Text("One").tag(1)
          Text("Two").tag(2)
          Text("Three").tag(3)
        }
        .pickerStyle(.radioGroup)
      }
      .frame(width: 18, height: 5, alignment: .topLeading),
      context: .init(identity: testIdentity("CompressedRadioPicker"))
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(surface.contains("Mode"))
  }

  @Test(
    "Picker menu style collapses by default, expands when focused, and uses vertical navigation")
  func pickerMenuStyleCollapsesExpandsAndNavigates() {
    final class SelectionBox {
      var value = 1
    }

    let box = SelectionBox()
    let collapsedArtifacts = DefaultRenderer().render(
      Picker(
        "Mode",
        selection: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      ) {
        Text("One").tag(1)
        Text("Two").tag(2)
        Text("Three").tag(3)
      }
      .id(testIdentity("MenuPicker"))
      .pickerStyle(.menu),
      context: .init(identity: testIdentity("CollapsedMenuPicker"))
    )

    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("MenuPicker")
    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let expandedArtifacts = renderer.render(
      Picker(
        "Mode",
        selection: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      ) {
        Text("One").tag(1)
        Text("Two").tag(2)
        Text("Three").tag(3)
      }
      .id(testIdentity("MenuPicker"))
      .pickerStyle(.menu),
      context: .init(
        identity: testIdentity("ExpandedMenuPicker"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    let collapsedSurface = collapsedArtifacts.rasterSurface.lines.joined(separator: "\n")
    let expandedSurface = expandedArtifacts.rasterSurface.lines.joined(separator: "\n")

    #expect(collapsedSurface.contains("▾"))
    #expect(collapsedSurface.contains("One"))
    #expect(!collapsedSurface.contains("Two"))
    #expect(
      expandedArtifacts.semanticSnapshot.focusRegions.map(\.identity) == [
        testIdentity("MenuPicker")
      ])
    #expect(expandedSurface.contains("▌ ▴"))
    #expect(expandedSurface.contains("▴"))
    #expect(expandedSurface.contains("Two"))
    #expect(expandedSurface.contains("Three"))
    #expect(registry.dispatch(identity: testIdentity("MenuPicker"), keyPress: KeyPress(.arrowDown)))
    #expect(box.value == 2)
  }

  @Test("focused radioGroup Picker reuses the shared row-selection rail")
  func focusedRadioGroupPickerUsesSharedSelectionRail() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("RadioRailPicker")

    let surface = DefaultRenderer().render(
      Picker("Mode", selection: .constant(2)) {
        Text("One").tag(1)
        Text("Two").tag(2)
        Text("Three").tag(3)
      }
      .id(testIdentity("RadioRailPicker"))
      .pickerStyle(.radioGroup),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues
      )
    ).rasterSurface.lines.joined(separator: "\n")

    #expect(surface.contains("▌ (*) Two"))
  }

  @Test("Picker inline, segmented, and radioGroup styles render editing chrome directly from focus")
  func pickerStylesRenderEditingChromeDirectlyFromFocus() {
    func renderPicker(
      id: Identity,
      style: AnyPickerStyle
    ) -> (unfocused: RasterSurface, focused: RasterSurface) {
      let picker =
        Picker("Mode", selection: .constant(1)) {
          Text("One").tag(1)
          Text("Two").tag(2)
          Text("Three").tag(3)
        }
        .id(id)
        .pickerStyle(style)

      let unfocused = DefaultRenderer().render(
        picker,
        context: .init(
          identity: testIdentity("Unfocused\(id)")
        )
      ).rasterSurface
      var focusedValues = EnvironmentValues()
      focusedValues.focusedIdentity = id
      let focused = DefaultRenderer().render(
        picker,
        context: .init(
          identity: testIdentity("Focused\(id)"),
          environmentValues: focusedValues
        )
      ).rasterSurface
      return (unfocused, focused)
    }

    let inline = renderPicker(id: testIdentity("InlinePicker"), style: .inline)
    let segmented = renderPicker(id: testIdentity("SegmentedPicker"), style: .segmented)
    let radioGroup = renderPicker(id: testIdentity("RadioPickerStyles"), style: .radioGroup)

    #expect(inline.unfocused != inline.focused)
    #expect(segmented.unfocused != segmented.focused)
    #expect(radioGroup.unfocused != radioGroup.focused)
  }

  @Test("inline Picker viewport markers derive from the internal viewport line count hook")
  func pickerViewportMarkersStayDeterministic() {
    let artifacts = DefaultRenderer().render(
      Picker(selection: .constant(2)) {
        ForEach(0..<8) { index in
          Text("Option \(index)").tag(index)
        }
      } label: {
        EmptyView()
      }
      .pickerViewportLineCount(5)
      .pickerStyle(.inline),
      context: .init(identity: testIdentity("ViewportPicker"))
    )

    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("↑"))
    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("↓"))
    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("▌ Option 2"))
  }

  @Test("List uses tag metadata plus local key handling to update row selection")
  func listUsesTagsAndArrowKeys() {
    final class SelectionBox {
      var value = 0
    }

    let box = SelectionBox()
    let registry = KeyHandlerRegistry()
    let actionRegistry = ActionRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("PresetList")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      List(
        selection: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      ) {
        Text("Zero").tag(0)
        Text("Two").tag(2)
        Text("Four").tag(4)
      }
      .id(testIdentity("PresetList"))
      .listStyle(.insetGrouped),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftActionRegistry: actionRegistry,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      ),
      proposal: .init(width: 8, height: 5)
    )

    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [
        listRowIdentity(for: testIdentity("PresetList"), rowIndex: 0),
        listRowIdentity(for: testIdentity("PresetList"), rowIndex: 1),
        listRowIdentity(for: testIdentity("PresetList"), rowIndex: 2),
      ])
    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("▌ Zero"))
    #expect(registry.dispatch(identity: testIdentity("PresetList"), keyPress: KeyPress(.arrowDown)))
    #expect(box.value == 2)
    #expect(
      actionRegistry.dispatch(
        identity: listRowIdentity(for: testIdentity("PresetList"), rowIndex: 2)
      )
    )
    #expect(box.value == 4)
  }

  @Test("List row focus renders the focused row without requiring selection")
  func listRowFocusRendersFocusedRow() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = listRowIdentity(
      for: testIdentity("PresetList"),
      rowIndex: 1
    )

    let artifacts = DefaultRenderer().render(
      List(selection: .constant(nil as Int?)) {
        Text("Zero").tag(0)
        Text("One").tag(1)
        Text("Two").tag(2)
      }
      .id(testIdentity("PresetList"))
      .listStyle(.plain),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        applyEnvironmentValues: true
      ),
      proposal: .init(width: 6, height: 5)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(surface.contains("▌ One"))
    #expect(!surface.contains("▌ Zero"))
    #expect(!surface.contains("▌ Two"))
  }

  @Test("plain List leaves Section headers and footers unobscured inline with tagged row content")
  func listRendersSectionHeaders() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("SectionList")

    let artifacts = DefaultRenderer().render(
      List(selection: .constant(1)) {
        Section {
          Text("One").tag(1)
          Text("Two").tag(2)
        } header: {
          Text("Primary")
        } footer: {
          Text("Footer")
        }
      }
      .listStyle(.plain),
      context: .init(
        identity: testIdentity("SectionList"),
        environmentValues: environmentValues
      ),
      proposal: .init(width: 7, height: 5)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(surface.contains("Primary"))
    #expect(surface.contains("▌ One"))
    #expect(surface.contains("  Two"))
    #expect(surface.contains("Footer"))
    #expect(!surface.contains("┌"))
  }

  @Test("insetGrouped List preserves grouped chrome while rendering multiple sections")
  func insetGroupedListRendersGroupedChromeAndSections() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("GroupedList")

    let artifacts = DefaultRenderer().render(
      List(selection: .constant(2)) {
        Section("Primary") {
          Text("One").tag(1)
          Text("Two").tag(2)
        }
        Section("Secondary") {
          Text("Three").tag(3)
        }
      }
      .listStyle(.insetGrouped),
      context: .init(
        identity: testIdentity("GroupedList"),
        environmentValues: environmentValues
      ),
      proposal: .init(width: 11, height: 9)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    let lines = artifacts.rasterSurface.lines
    #expect(lines.filter { $0.contains("╭") }.count == 2)
    #expect(surface.contains("Primary"))
    #expect(surface.contains("Secondary"))
    #expect(surface.contains("▌ Two"))
  }

  @Test("listRowSeparator hides plain-list separators on requested edges")
  func listRowSeparatorHidesRequestedEdges() {
    var defaultEnvironment = EnvironmentValues()
    defaultEnvironment.focusedIdentity = testIdentity("DefaultRowSeparators")
    let defaultArtifacts = DefaultRenderer().render(
      List(selection: .constant(1)) {
        Text("One").tag(1)
        Text("Two").tag(2)
      }
      .listStyle(.plain),
      context: .init(
        identity: testIdentity("DefaultRowSeparators"),
        environmentValues: defaultEnvironment
      ),
      proposal: .init(width: 5, height: 3)
    )
    var hiddenEnvironment = EnvironmentValues()
    hiddenEnvironment.focusedIdentity = testIdentity("HiddenRowSeparators")
    let hiddenArtifacts = DefaultRenderer().render(
      List(selection: .constant(1)) {
        Text("One")
          .tag(1)
          .listRowSeparator(.hidden, edges: .bottom)
        Text("Two").tag(2)
      }
      .listStyle(.plain),
      context: .init(
        identity: testIdentity("HiddenRowSeparators"),
        environmentValues: hiddenEnvironment
      ),
      proposal: .init(width: 5, height: 2)
    )

    let defaultSurface = defaultArtifacts.rasterSurface.lines.joined(separator: "\n")
    let hiddenSurface = hiddenArtifacts.rasterSurface.lines.joined(separator: "\n")

    #expect(defaultSurface.contains("─"))
    #expect(!hiddenSurface.contains("─"))
    #expect(hiddenSurface.contains("▌ One"))
    #expect(hiddenSurface.contains("  Two"))
  }

  @Test("listSectionSeparator hides plain-list section breaks on requested edges")
  func listSectionSeparatorHidesRequestedEdges() {
    let defaultArtifacts = DefaultRenderer().render(
      List(selection: .constant(1)) {
        Section("Primary") {
          Text("One").tag(1)
        }
        Section("Secondary") {
          Text("Two").tag(2)
        }
      }
      .listStyle(.plain),
      context: .init(identity: testIdentity("DefaultSectionSeparators")),
      proposal: .init(width: 9, height: 5)
    )
    let hiddenArtifacts = DefaultRenderer().render(
      List(selection: .constant(1)) {
        Section("Primary") {
          Text("One").tag(1)
        }
        .listSectionSeparator(.hidden, edges: .bottom)

        Section("Secondary") {
          Text("Two").tag(2)
        }
      }
      .listStyle(.plain),
      context: .init(identity: testIdentity("HiddenSectionSeparators")),
      proposal: .init(width: 9, height: 4)
    )

    let defaultSurface = defaultArtifacts.rasterSurface.lines.joined(separator: "\n")
    let hiddenSurface = hiddenArtifacts.rasterSurface.lines.joined(separator: "\n")

    #expect(defaultSurface.contains("─"))
    #expect(!hiddenSurface.contains("─"))
    #expect(hiddenSurface.contains("Primary"))
    #expect(hiddenSurface.contains("Secondary"))
  }

  @Test("List viewport markers derive from actual bounds")
  func listViewportMarkersStayDeterministic() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("ViewportListControl")

    let artifacts = DefaultRenderer().render(
      List(selection: .constant(2)) {
        ForEach(0..<8) { index in
          Text("Option \(index)").tag(index)
        }
      }
      .listStyle(.insetGrouped)
      .id(testIdentity("ViewportListControl"))
      .frame(width: 20, height: 7, alignment: .topLeading),
      context: .init(
        identity: testIdentity("ViewportList"),
        environmentValues: environmentValues
      ),
      proposal: .init(width: 20, height: 7)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(surface.contains("↑"))
    #expect(surface.contains("↓"))
    #expect(surface.contains("▌ Option 2"))
  }

  @Test(
    "List scrollIndicators hidden suppresses viewport markers without changing the selected row")
  func listScrollIndicatorsCanBeHidden() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("HiddenViewportListControl")

    let artifacts = DefaultRenderer().render(
      List(selection: .constant(2)) {
        ForEach(0..<8) { index in
          Text("Option \(index)").tag(index)
        }
      }
      .listStyle(.insetGrouped)
      .scrollIndicators(.hidden)
      .id(testIdentity("HiddenViewportListControl"))
      .frame(width: 20, height: 7, alignment: .topLeading),
      context: .init(
        identity: testIdentity("HiddenViewportList"),
        environmentValues: environmentValues
      ),
      proposal: .init(width: 20, height: 7)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(!surface.contains("^ more"))
    #expect(!surface.contains("v more"))
    #expect(surface.contains("▌ Option 2"))
  }

  @Test("listRowBackground fills an unselected row without changing list selection chrome")
  func listRowBackgroundFillsCustomRows() {
    let artifacts = DefaultRenderer().render(
      List(selection: .constant(1)) {
        Text("One").tag(1)
        Text("Two")
          .tag(2)
          .listRowBackground(Color.red)
      }
      .listStyle(.plain),
      context: .init(identity: testIdentity("RowBackgroundList")),
      proposal: .init(width: 5, height: 3)
    )

    #expect(artifacts.rasterSurface.lines[2].contains("Two"))
    #expect(artifacts.rasterSurface.cells[2][0].style?.backgroundColor == Color.red)
    #expect(artifacts.rasterSurface.cells[0][0].style?.backgroundColor != Color.red)
  }

  @Test("listRowForegroundStyle overrides the text color for an unselected row")
  func listRowForegroundStyleOverridesRowTextColor() {
    let artifacts = DefaultRenderer().render(
      List(selection: .constant(1)) {
        Text("One").tag(1)
        Text("Two")
          .tag(2)
          .listRowForegroundStyle(Color.yellow)
      }
      .listStyle(.plain),
      context: .init(identity: testIdentity("RowForegroundList")),
      proposal: .init(width: 5, height: 3)
    )

    #expect(artifacts.rasterSurface.lines[2].contains("Two"))
    #expect(artifacts.rasterSurface.cells[2][2].style?.foregroundColor == Color.yellow)
  }

  @Test("Table uses tagged rows plus local key handling to update row selection")
  func tableUsesTagsAndArrowKeys() {
    final class SelectionBox {
      var value = "alpha"
    }

    let box = SelectionBox()
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("MetricsTable")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Table(
        selection: Binding(
          get: { box.value },
          set: { box.value = $0 }
        ),
        columns: [
          .init("Name", width: 8),
          .init("Value", width: 5, alignment: .trailing),
        ]
      ) {
        TableRow {
          Text("Alpha")
          Text("10")
        }
        .tag("alpha")
        TableRow {
          Text("Beta")
          Text("25")
        }
        .tag("beta")
      }
      .id(testIdentity("MetricsTable")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      ),
      proposal: .init(width: 20, height: 7)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("MetricsTable")])
    #expect(surface.contains("Name"))
    #expect(surface.contains("│ Alpha"))
    #expect(
      registry.dispatch(identity: testIdentity("MetricsTable"), keyPress: KeyPress(.arrowDown)))
    #expect(box.value == "beta")
  }

  @Test("Table renders headers, separators, and explicit-width truncation")
  func tableRendersHeadersAndTruncatesCells() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("TruncatingTable")

    let artifacts = DefaultRenderer().render(
      Table(
        selection: .constant(1),
        columns: [
          .init("Metric", width: 6),
          .init("Value", width: 4, alignment: .trailing),
        ]
      ) {
        TableRow {
          Text("LongLabel")
          Text("12345")
        }
        .tag(1)
        TableRow {
          Text("Short")
          Text("7")
        }
        .tag(2)
      },
      context: .init(
        identity: testIdentity("TruncatingTable"),
        environmentValues: environmentValues
      ),
      proposal: .init(width: 17, height: 7)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(surface.contains("Metric"))
    #expect(surface.contains("╭"))
    #expect(surface.contains("LongL…"))
    #expect(surface.contains("123…"))
    #expect(surface.contains("│ LongL…"))
  }

  @Test("Table resolves to a structured row-and-cell payload")
  func tableResolvesToStructuredPayload() {
    let artifacts = DefaultRenderer().render(
      Table(
        selection: .constant(2),
        columns: [
          .init("Metric", width: 6),
          .init("Value", width: 5, alignment: .trailing),
        ]
      ) {
        TableRow {
          Text("Alpha").foregroundStyle(Color.yellow)
          Text("10")
        }
        .tag(1)

        TableRow {
          Text("Beta")
          Text("25").bold()
        }
        .tag(2)
      },
      context: .init(identity: testIdentity("StructuredTable")),
      proposal: .init(width: 18, height: 7)
    )

    guard case .table(let payload) = artifacts.resolvedTree.drawPayload else {
      Issue.record("Expected Table to resolve to a structured table payload")
      return
    }

    #expect(payload.columns.map(\.title) == ["Metric", "Value"])
    #expect(payload.rows.map { $0.cells.map(\.text) } == [["Alpha", "10"], ["Beta", "25"]])
    #expect(payload.selectedRowIndex == 1)
    #expect(payload.rows[0].cells[0].style.foregroundStyle == .color(Color.yellow))
    #expect(payload.rows[1].cells[1].style.emphasis.contains(.bold))
  }

  @Test("Table carries row styling modifiers through the structured table draw path")
  func tableCarriesRowStylingMetadata() {
    let artifacts = DefaultRenderer().render(
      Table(
        selection: .constant(1),
        columns: [
          .init("Metric", width: 6),
          .init("Value", width: 5, alignment: .trailing),
        ]
      ) {
        TableRow {
          Text("Alpha")
          Text("10")
        }
        .tag(1)
        .listRowSeparator(.hidden, edges: .bottom)

        TableRow {
          Text("Beta")
          Text("25")
        }
        .tag(2)
        .listRowBackground(Color.red)
        .listRowForegroundStyle(Color.yellow)
      }
      .tableStyle(.bordered),
      context: .init(identity: testIdentity("StyledTable")),
      proposal: .init(width: 18, height: 6)
    )

    let separatorLines = artifacts.rasterSurface.lines.filter { $0.contains("─") }
    #expect(separatorLines.count == 3)
    #expect(artifacts.rasterSurface.lines[4].contains("Beta"))
    #expect(artifacts.rasterSurface.cells[4][0].style?.backgroundColor == Color.red)
    #expect(artifacts.rasterSurface.cells[4][2].style?.foregroundColor == Color.yellow)
  }

  @Test("Table respects tableStyle and scrollIndicators environment controls")
  func tableHonorsListChromeAndIndicatorVisibility() {
    var visibleEnvironment = EnvironmentValues()
    visibleEnvironment.focusedIdentity = testIdentity("VisibleGroupedTableControl")
    let visibleArtifacts = DefaultRenderer().render(
      Table(
        selection: .constant(3),
        columns: [
          .init("Metric", width: 8),
          .init("Value", width: 5, alignment: .trailing),
        ]
      ) {
        ForEach(0..<8) { index in
          TableRow {
            Text("Item \(index)")
            Text("\(index)")
          }
          .tag(index)
        }
      }
      .tableStyle(.inset)
      .id(testIdentity("VisibleGroupedTableControl"))
      .frame(width: 20, height: 7, alignment: .topLeading),
      context: .init(
        identity: testIdentity("VisibleGroupedTable"),
        environmentValues: visibleEnvironment
      ),
      proposal: .init(width: 20, height: 7)
    )
    var hiddenEnvironment = EnvironmentValues()
    hiddenEnvironment.focusedIdentity = testIdentity("HiddenGroupedTableControl")
    let hiddenArtifacts = DefaultRenderer().render(
      Table(
        selection: .constant(3),
        columns: [
          .init("Metric", width: 8),
          .init("Value", width: 5, alignment: .trailing),
        ]
      ) {
        ForEach(0..<8) { index in
          TableRow {
            Text("Item \(index)")
            Text("\(index)")
          }
          .tag(index)
        }
      }
      .tableStyle(.inset)
      .scrollIndicators(.hidden)
      .id(testIdentity("HiddenGroupedTableControl"))
      .frame(width: 20, height: 7, alignment: .topLeading),
      context: .init(
        identity: testIdentity("HiddenGroupedTable"),
        environmentValues: hiddenEnvironment
      ),
      proposal: .init(width: 20, height: 7)
    )

    let visibleSurface = visibleArtifacts.rasterSurface.lines.joined(separator: "\n")
    let hiddenSurface = hiddenArtifacts.rasterSurface.lines.joined(separator: "\n")

    #expect(visibleSurface.contains("╭"))
    #expect(visibleSurface.contains("↑"))
    #expect(hiddenSurface.contains("╭"))
    #expect(!hiddenSurface.contains("↑"))
    #expect(hiddenSurface.contains("Item 3"))
  }

  @Test("Table headers can be hidden through the environment-driven surface")
  func tableHeadersCanBeHidden() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("HeaderlessTable")

    let artifacts = DefaultRenderer().render(
      Table(
        selection: .constant(2),
        columns: [
          .init("Metric", width: 6),
          .init("Value", width: 5, alignment: .trailing),
        ]
      ) {
        TableRow {
          Text("Alpha")
          Text("10")
        }
        .tag(1)
        TableRow {
          Text("Beta")
          Text("25")
        }
        .tag(2)
      }
      .tableHeaders(.hidden),
      context: .init(
        identity: testIdentity("HeaderlessTable"),
        environmentValues: environmentValues
      ),
      proposal: .init(width: 18, height: 5)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(!surface.contains("Metric"))
    #expect(artifacts.rasterSurface.lines[0] == "╭────────┬───────╮")
    #expect(artifacts.rasterSurface.lines[1] == "│ Alpha  │    10 │")
    #expect(surface.contains("│ Beta"))
  }

  @Test("Table columns can align header titles independently from cell content")
  func tableColumnHeaderAlignmentCanDifferFromCellAlignment() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("HeaderAlignmentTable")

    let artifacts = DefaultRenderer().render(
      Table(
        selection: .constant(1),
        columns: [
          .init("Name", width: 8, alignment: .leading, titleAlignment: .center),
          .init("Value", width: 5, alignment: .trailing, titleAlignment: .leading),
        ]
      ) {
        TableRow {
          Text("Alpha")
          Text("7")
        }
        .tag(1)
      },
      context: .init(
        identity: testIdentity("HeaderAlignmentTable"),
        environmentValues: environmentValues
      ),
      proposal: .init(width: 20, height: 5)
    )

    #expect(artifacts.rasterSurface.lines[1] == "│   Name   │ Value │")
    #expect(artifacts.rasterSurface.lines[3] == "│ Alpha    │     7 │")
  }

  @Test("read-only Table skips focus and selection markers while still rendering rows")
  func readOnlyTableSkipsSelectionChrome() {
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("ReadOnlyTable")

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Table(
        columns: [
          .init("Metric", width: 6),
          .init("Value", width: 5, alignment: .trailing),
        ]
      ) {
        TableRow {
          Text("Alpha")
          Text("10")
        }
        TableRow {
          Text("Beta")
          Text("25")
        }
      }
      .id(testIdentity("ReadOnlyTable")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      ),
      proposal: .init(width: 18, height: 7)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(artifacts.semanticSnapshot.focusRegions.isEmpty)
    #expect(
      !registry.dispatch(identity: testIdentity("ReadOnlyTable"), keyPress: KeyPress(.arrowDown)))
    #expect(surface.contains("Alpha"))
    #expect(surface.contains("Beta"))
    #expect(!surface.contains("| Alpha"))
    #expect(!surface.contains("| Beta"))
  }

  @Test("List and Table render editing chrome directly from focus")
  func listAndTableRenderEditingChromeDirectlyFromFocus() {
    func renderList(focused: Bool) -> RasterSurface {
      var environmentValues = EnvironmentValues()
      environmentValues.focusedIdentity = focused ? testIdentity("ActiveList") : nil
      return DefaultRenderer().render(
        List(selection: .constant(1)) {
          Text("One").tag(1)
          Text("Two").tag(2)
        }
        .id(testIdentity("ActiveList"))
        .listStyle(.plain),
        context: .init(
          identity: testIdentity("ListRoot"),
          environmentValues: environmentValues
        ),
        proposal: .init(width: 5, height: 3)
      ).rasterSurface
    }

    func renderTable(focused: Bool) -> RasterSurface {
      var environmentValues = EnvironmentValues()
      environmentValues.focusedIdentity = focused ? testIdentity("ActiveTable") : nil
      return DefaultRenderer().render(
        Table(
          selection: .constant(1),
          columns: [
            .init("Name", width: 6),
            .init("Value", width: 5, alignment: .trailing),
          ]
        ) {
          TableRow {
            Text("One")
            Text("1")
          }
          .tag(1)
          TableRow {
            Text("Two")
            Text("2")
          }
          .tag(2)
        }
        .id(testIdentity("ActiveTable")),
        context: .init(
          identity: testIdentity("TableRoot"),
          environmentValues: environmentValues
        ),
        proposal: .init(width: 18, height: 7)
      ).rasterSurface
    }

    let unfocusedList = renderList(focused: false)
    let focusedList = renderList(focused: true)
    #expect(unfocusedList != focusedList)
    // The selection-marker gutter is structural: the glyph reserves its
    // column on the selected row in both states, so the rendered character
    // grid is identical and only the cell styling differs on focus.
    #expect(unfocusedList.lines.joined(separator: "\n").contains("▌ One"))
    #expect(focusedList.lines.joined(separator: "\n").contains("▌ One"))
    #expect(unfocusedList.lines == focusedList.lines)

    let unfocusedTable = renderTable(focused: false)
    let focusedTable = renderTable(focused: true)
    #expect(unfocusedTable != focusedTable)
    #expect(unfocusedTable.lines.joined(separator: "\n").contains("│ One"))
    #expect(focusedTable.lines.joined(separator: "\n").contains("│ One"))
    #expect(unfocusedTable.cells[3][2].style != focusedTable.cells[3][2].style)
  }

  @Test("ScrollView clips overflow to its viewport and reports larger semantic content bounds")
  func scrollViewClipsAndReportsContentBounds() throws {
    let artifacts = DefaultRenderer().render(
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          Text("One  ")
          Text("Two  ")
          Text("Three")
        }
      }.scrollIndicators(.hidden)
        .frame(width: 5, height: 2, alignment: .topLeading),
      context: .init(identity: testIdentity("ScrollViewport"))
    )

    let route = try #require(artifacts.semanticSnapshot.scrollRoutes.first)

    #expect(
      artifacts.rasterSurface.lines.prefix(2) == [
        "One  ",
        "Two  ",
      ])
    #expect(artifacts.rasterSurface.lines.dropFirst(2).allSatisfy { $0.isEmpty })
    #expect(route.viewportRect.size == .init(width: 5, height: 2))
    #expect(route.contentBounds.size == .init(width: 5, height: 3))
  }

  @Test("framed ScrollView fills the remaining preview panel height")
  func framedScrollViewFillsTheRemainingPreviewPanelHeight() throws {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("Title")
        Divider()
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<8, id: \.self) { index in
              Text("Row \(index)")
            }
          }
        }.scrollIndicators(.hidden)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        Spacer(minLength: 0)
      }
      .frame(width: 8, height: 8, alignment: .topLeading),
      context: .init(identity: testIdentity("ScrollFillPanel"))
    )

    let route = try #require(artifacts.semanticSnapshot.scrollRoutes.first)

    #expect(route.viewportRect.size == .init(width: 8, height: 6))
    #expect(route.contentBounds.size.height == 8)
  }

  @Test("Lazy stacks outside ScrollView match their eager counterparts")
  func lazyStacksOutsideScrollViewMatchTheirEagerCounterparts() {
    let eagerVertical = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("One")
        Text("Two")
      },
      context: .init(identity: testIdentity("EagerVertical"))
    ).rasterSurface

    let lazyVertical = DefaultRenderer().render(
      LazyVStack(alignment: .leading, spacing: 0) {
        Text("One")
        Text("Two")
      },
      context: .init(identity: testIdentity("LazyVertical"))
    ).rasterSurface

    let eagerHorizontal = DefaultRenderer().render(
      HStack(alignment: .center, spacing: 1) {
        Text("A")
        Text("B")
      },
      context: .init(identity: testIdentity("EagerHorizontal"))
    ).rasterSurface

    let lazyHorizontal = DefaultRenderer().render(
      LazyHStack(alignment: .center, spacing: 1) {
        Text("A")
        Text("B")
      },
      context: .init(identity: testIdentity("LazyHorizontal"))
    ).rasterSurface

    #expect(lazyVertical == eagerVertical)
    #expect(lazyHorizontal == eagerHorizontal)
  }

  @Test("LazyVStack clips overflow to its viewport and reports larger semantic content bounds")
  func lazyVerticalStackClipsAndReportsContentBounds() throws {
    let artifacts = DefaultRenderer().render(
      ScrollView(.vertical) {
        LazyVStack(alignment: .leading, spacing: 0) {
          Text("One  ")
          Text("Two  ")
          Text("Three")
        }
      }.scrollIndicators(.hidden)
        .frame(width: 5, height: 2, alignment: .topLeading),
      context: .init(identity: testIdentity("LazyScrollViewport"))
    )

    let route = try #require(artifacts.semanticSnapshot.scrollRoutes.first)

    #expect(
      artifacts.rasterSurface.lines.prefix(2) == [
        "One  ",
        "Two  ",
      ])
    #expect(artifacts.rasterSurface.lines.dropFirst(2).allSatisfy { $0.isEmpty })
    #expect(route.viewportRect.size == .init(width: 5, height: 2))
    #expect(route.contentBounds.size == .init(width: 5, height: 3))
  }

  @Test("static lazy rows emit lifecycle transitions when entering the viewport")
  func staticLazyRowsEmitViewportLifecycleTransitions() {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let box = ScrollBox()
    let view = ScrollView(
      .vertical,
      position: Binding(
        get: { box.position },
        set: { box.position = $0 }
      )
    ) {
      LazyVStack(alignment: .leading, spacing: 0) {
        Text("Row 0")
        Text("Row 1")
        Text("Row 2")
          .onAppear {}
          .onDisappear {}
          .task(id: "row-2") {}
      }
    }.scrollIndicators(.hidden)
      .frame(width: 5, height: 2, alignment: .topLeading)

    let renderer = DefaultRenderer()

    _ = renderer.render(
      view,
      context: .init(identity: testIdentity("LazyScrollRoot"))
    )

    box.position.scrollBy(y: 1)

    let scrolledArtifacts = renderer.render(
      view,
      context: .init(identity: testIdentity("LazyScrollRoot"))
    )

    #expect(scrolledArtifacts.rasterSurface.lines.prefix(2) == ["Row 1", "Row 2"])
    let operations = scrolledArtifacts.commitEffects.lifecycle.map(\.operation)
    #expect(operations.count == 2)
    #expect(operations.contains(where: isAppear))
    #expect(operations.contains(where: isTaskStart))
  }

  @Test("lazy stacks scope focus and interaction to the visible viewport")
  func lazyStacksScopeFocusAndInteractionToViewport() {
    let visibleIdentity = testIdentity("VisibleButton")
    let hiddenIdentity = testIdentity("HiddenButton")
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = visibleIdentity

    let artifacts = DefaultRenderer().render(
      ScrollView(.vertical) {
        LazyVStack(alignment: .leading, spacing: 0) {
          Button("Visible") {}
            .id(visibleIdentity)
          Text("Spacer 1")
          Text("Spacer 2")
          Button("Hidden") {}
            .id(hiddenIdentity)
          Text("Tail")
        }
      }.scrollIndicators(.hidden)
        .frame(width: 12, height: 1, alignment: .topLeading),
      context: .init(
        identity: testIdentity("ViewportScope"),
        environmentValues: environmentValues
      )
    )

    #expect(artifacts.rasterSurface.lines.first?.contains("Visible") == true)
    #expect(artifacts.semanticSnapshot.focusRegions.map(\.identity).contains(visibleIdentity))
    #expect(!artifacts.semanticSnapshot.focusRegions.map(\.identity).contains(hiddenIdentity))
    #expect(artifacts.semanticSnapshot.interactionRegions.map(\.identity).contains(visibleIdentity))
    #expect(!artifacts.semanticSnapshot.interactionRegions.map(\.identity).contains(hiddenIdentity))
  }

  @Test("single-ForEach lazy stacks emit viewport lifecycle transitions as rows enter and leave")
  func lazyForEachRowsEmitViewportLifecycleTransitions() {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let box = ScrollBox()
    let rows = (0..<4).map {
      PaletteRow(id: "row-\($0)", label: "Row \($0)")
    }
    let view = ScrollView(
      .vertical,
      position: Binding(
        get: { box.position },
        set: { box.position = $0 }
      )
    ) {
      LazyVStack(alignment: .leading, spacing: 0) {
        Group {
          ForEach(rows) { row in
            Text(row.label)
              .onAppear {}
              .onDisappear {}
              .task(id: row.id) {}
          }
        }
      }
    }.scrollIndicators(.hidden)
      .frame(width: 5, height: 2, alignment: .topLeading)

    let renderer = DefaultRenderer()

    let initialArtifacts = renderer.render(
      view,
      context: .init(identity: testIdentity("LazyForEachScrollRoot"))
    )

    #expect(initialArtifacts.rasterSurface.lines.prefix(2) == ["Row 0", "Row 1"])

    box.position.scrollBy(y: 1)

    let scrolledArtifacts = renderer.render(
      view,
      context: .init(identity: testIdentity("LazyForEachScrollRoot"))
    )

    let operations = scrolledArtifacts.commitEffects.lifecycle.map(\.operation)

    #expect(scrolledArtifacts.rasterSurface.lines.prefix(2) == ["Row 1", "Row 2"])
    #expect(operations.count == 4)
    #expect(isTaskCancel(operations[0]))
    #expect(isDisappear(operations[1]))
    #expect(isAppear(operations[2]))
    #expect(isTaskStart(operations[3]))
  }

  @Test("mixed lazy sources emit lifecycle only for rows entering the viewport")
  func mixedLazySourcesEmitViewportLifecycleTransitions() {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let box = ScrollBox()
    let view = ScrollView(
      .vertical,
      position: Binding(
        get: { box.position },
        set: { box.position = $0 }
      )
    ) {
      LazyVStack(alignment: .leading, spacing: 0) {
        Text("Top")
        ForEach(0..<3) { index in
          Text("Row \(index)")
            .onAppear {}
            .onDisappear {}
            .task(id: "row-\(index)") {}
        }
        Text("End")
      }
    }.scrollIndicators(.hidden)
      .frame(width: 5, height: 2, alignment: .topLeading)

    let renderer = DefaultRenderer()

    _ = renderer.render(
      view,
      context: .init(identity: testIdentity("MixedLazyStackRoot"))
    )

    box.position.scrollBy(y: 1)

    let scrolledArtifacts = renderer.render(
      view,
      context: .init(identity: testIdentity("MixedLazyStackRoot"))
    )

    #expect(scrolledArtifacts.rasterSurface.lines.prefix(2) == ["Row 0", "Row 1"])
    let operations = scrolledArtifacts.commitEffects.lifecycle.map(\.operation)
    #expect(operations.count == 2)
    #expect(operations.contains(where: isAppear))
    #expect(operations.contains(where: isTaskStart))
  }

  @Test("ScrollCellOffset helper APIs support incremental and absolute updates")
  func scrollPositionHelpersApplyDirectionalChanges() {
    var position = ScrollCellOffset.zero

    position.scrollBy(x: 2, y: 3)
    #expect(position == .init(x: 2, y: 3))

    let advanced = position.scrolledBy(x: -1, y: 4)
    #expect(advanced == .init(x: 1, y: 7))
    #expect(position == .init(x: 2, y: 3))

    position.scrollTo(y: 1)
    #expect(position == .init(x: 2, y: 1))
  }

  @Test("ScrollViewReader scrollTo minimally reveals an identified row")
  func scrollViewReaderScrollToMinimallyRevealsIdentifiedRow() {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let box = ScrollBox()
    let actionRegistry = ActionRegistry()
    let scrollRegistry = ScrollPositionRegistry()
    let renderer = DefaultRenderer()
    let targetIdentity = testIdentity("ReaderTargetRow")
    let buttonIdentity = testIdentity("ReaderJumpButton")
    let rootIdentity = testIdentity("ScrollViewReaderRoot")
    let context = ResolveContext(
      identity: rootIdentity,
      draftActionRegistry: actionRegistry,
      applyEnvironmentValues: true
    )
    var renderContext = context
    renderContext.draftScrollPositionRegistry = scrollRegistry

    let view = ScrollViewReader { proxy in
      VStack(alignment: .leading, spacing: 0) {
        Button("Jump") {
          proxy.scrollTo(targetIdentity)
        }
        .id(buttonIdentity)

        ScrollView(
          .vertical,
          position: Binding(
            get: { box.position },
            set: { box.position = $0 }
          )
        ) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<10) { index in
              if index == 8 {
                Text("Row \(index)")
                  .id(targetIdentity)
              } else {
                Text("Row \(index)")
              }
            }
          }
        }.scrollIndicators(.hidden)
          .frame(width: 5, height: 3, alignment: .topLeading)
      }
    }

    let initial = renderer.render(view, context: renderContext)
    #expect(initial.rasterSurface.lines.prefix(4) == [" Jump ", "Row 0", "Row 1", "Row 2"])

    #expect(actionRegistry.dispatch(identity: buttonIdentity))
    #expect(box.position == .init(x: 0, y: 6))

    let scrolled = renderer.render(view, context: renderContext)
    #expect(scrolled.rasterSurface.lines.prefix(4) == [" Jump ", "Row 6", "Row 7", "Row 8"])
  }

  @Test("ScrollView home and end keys move the focused scroll view to content bounds")
  func scrollViewHomeAndEndKeysMoveFocusedScrollViewToContentBounds() {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let box = ScrollBox()
    let keyRegistry = KeyHandlerRegistry()
    let scrollRegistry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("KeyboardBoundaryScroll")
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = scrollIdentity

    var context = ResolveContext(
      identity: testIdentity("KeyboardBoundaryRoot"),
      environmentValues: environmentValues,
      draftKeyHandlerRegistry: keyRegistry,
      applyEnvironmentValues: true
    )
    context.draftScrollPositionRegistry = scrollRegistry

    let view =
      ScrollView(
        .vertical,
        position: Binding(
          get: { box.position },
          set: { box.position = $0 }
        )
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<8) { index in
            Text("Row \(index)")
          }
        }
      }.scrollIndicators(.hidden)
      .id(scrollIdentity)
      .frame(width: 5, height: 3, alignment: .topLeading)

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    _ = renderer.render(view, context: context)

    #expect(keyRegistry.dispatch(identity: scrollIdentity, keyPress: KeyPress(.end)))
    #expect(box.position == .init(x: 0, y: 5))
    #expect(keyRegistry.dispatch(identity: scrollIdentity, keyPress: KeyPress(.home)))
    #expect(box.position == .zero)
  }

  @Test("ScrollView renders indicator chrome by default and respects the scrollIndicators modifier")
  func scrollViewIndicatorsRespectVisibility() {
    let baseView =
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          Text("One ")
          Text("Two ")
          Text("Tre ")
        }
      }
      .frame(width: 5, height: 2, alignment: .topLeading)

    let visibleArtifacts = DefaultRenderer().render(
      baseView,
      context: .init(identity: testIdentity("VisibleScrollViewport"))
    )
    let hiddenArtifacts = DefaultRenderer().render(
      baseView.scrollIndicators(.hidden),
      context: .init(identity: testIdentity("HiddenScrollViewport"))
    )

    #expect(visibleArtifacts.resolvedTree.semanticMetadata.accessibilityRole == nil)
    #expect(visibleArtifacts.semanticSnapshot.scrollRoutes.count == 1)
    #expect(visibleArtifacts.rasterSurface.lines[1].hasSuffix("▐"))
    #expect(!hiddenArtifacts.rasterSurface.lines[1].hasSuffix("▐"))
    #expect(hiddenArtifacts.rasterSurface.lines.prefix(2) == ["One ", "Two "])
  }

  @Test("ScrollView indicator thumb scales with the visible-content ratio")
  func scrollViewIndicatorThumbScalesWithVisibleContentRatio() {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let box = ScrollBox()
    let view = ScrollView(
      .vertical,
      position: Binding(
        get: { box.position },
        set: { box.position = $0 }
      )
    ) {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(0..<10) { index in
          Text("Row \(index)")
        }
      }
    }
    .id(testIdentity("ProportionalScroll"))
    .frame(width: 8, height: 5, alignment: .topLeading)

    let renderer = DefaultRenderer()
    let topArtifacts = renderer.render(
      view,
      context: .init(identity: testIdentity("Root"))
    )

    box.position.scrollTo(y: 5)

    let bottomArtifacts = renderer.render(
      view,
      context: .init(identity: testIdentity("Root"))
    )

    let topThumbColumn = topArtifacts.rasterSurface.cells.prefix(5).map { row in
      row[7].character
    }
    let bottomThumbColumn = bottomArtifacts.rasterSurface.cells.prefix(5).map { row in
      row[7].character
    }

    #expect(topThumbColumn == ["▐", "▐", "▐", " ", " "])
    #expect(bottomThumbColumn == [" ", " ", "▐", "▐", "▐"])
  }

  @Test("ScrollView indicator keeps a usable thumb size for large content")
  func scrollViewIndicatorThumbMaintainsMinimumDragTargetForLargeContent() {
    let view =
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<100) { index in
            Text("Row \(index)")
          }
        }
      }
      .id(testIdentity("LargeScroll"))
      .frame(width: 8, height: 6, alignment: .topLeading)

    let artifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("Root"))
    )

    let thumbColumn = artifacts.rasterSurface.cells.prefix(6).map { row in
      row[7].character
    }

    #expect(thumbColumn == ["▐", "▐", " ", " ", " ", " "])
  }

  @Test("horizontal ScrollView renders a floating lower-block thumb without a track")
  func horizontalScrollViewRendersFloatingThumb() {
    let view =
      ScrollView(.horizontal) {
        Text("0123456789")
      }
      .frame(width: 5, height: 2, alignment: .topLeading)

    let artifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("HorizontalFloatingThumb"))
    )

    let indicatorRow = artifacts.rasterSurface.cells[1].map(\.character)

    #expect(indicatorRow == ["▂", "▂", "▂", " ", " "])
  }

  @Test("ScrollView indicator focus highlights only the indicator")
  func scrollViewIndicatorFocusHighlightsOnlyTheIndicator() {
    let view =
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Row \(index)")
          }
        }
      }
      .id(testIdentity("Scrollable"))
      .frame(width: 6, height: 5, alignment: .topLeading)

    let idleArtifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("Root"))
    )

    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = verticalScrollIndicatorIdentity(
      for: testIdentity("Scrollable")
    )
    let focusedArtifacts = DefaultRenderer().render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues
      )
    )

    #expect(focusedArtifacts.rasterSurface.cells[0][0].style?.backgroundColor == nil)
    #expect(focusedArtifacts.rasterSurface.cells[1][1].style?.backgroundColor == nil)
    #expect(focusedArtifacts.rasterSurface.cells[1][5].style?.backgroundColor == nil)
    #expect(
      idleArtifacts.rasterSurface.cells[1][5].style?.foregroundColor
        != focusedArtifacts.rasterSurface.cells[1][5].style?.foregroundColor
    )
    #expect(focusedArtifacts.rasterSurface.cells[4][5].character == " ")
    #expect(focusedArtifacts.rasterSurface.cells[4][5].style == nil)
  }

  @Test("focused controls inside a ScrollView keep their own focus chrome")
  func focusedControlsInsideScrollViewKeepTheirOwnFocusChrome() {
    let view =
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          Button("Go") {}
            .id(testIdentity("InnerButton"))
          Text("Row 1")
          Text("Row 2")
        }
      }
      .id(testIdentity("Scrollable"))
      .frame(width: 7, height: 4, alignment: .topLeading)

    let unfocused = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("Root"))
    )

    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("InnerButton")
    let artifacts = DefaultRenderer().render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues
      )
    )

    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [
        testIdentity("Scrollable"), testIdentity("InnerButton"),
      ])
    #expect(unfocused.rasterSurface.lines == artifacts.rasterSurface.lines)
    #expect(unfocused.rasterSurface != artifacts.rasterSurface)
  }

  @Test("overflowing ScrollView indicators are focusable and handle arrow-key scrolling")
  func scrollViewIndicatorsCanBeFocusedAndScrolledWithKeys() {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let box = ScrollBox()
    let registry = KeyHandlerRegistry()
    let indicatorIdentity = verticalScrollIndicatorIdentity(for: testIdentity("Scrollable"))
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = indicatorIdentity

    let view = ScrollView(
      .vertical,
      position: Binding(
        get: { box.position },
        set: { box.position = $0 }
      )
    ) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Row 0")
        Text("Row 1")
        Text("Row 2")
        Text("Row 3")
        Text("Row 4")
      }
    }
    .id(testIdentity("Scrollable"))
    .frame(width: 6, height: 3, alignment: .topLeading)

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [
        testIdentity("Scrollable"), indicatorIdentity,
      ])
    #expect(registry.dispatch(identity: indicatorIdentity, keyPress: KeyPress(.arrowDown)))
    #expect(box.position == .init(x: 0, y: 1))
  }

  @Test("ScrollView is a focusable view that handles arrow-key scrolling")
  func scrollViewBindsPositionAndHandlesArrowKeys() {
    final class ScrollBox {
      var position = ScrollCellOffset()
    }

    let box = ScrollBox()
    let registry = KeyHandlerRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("Scrollable")

    let view = ScrollView(
      .vertical,
      position: Binding(
        get: { box.position },
        set: { box.position = $0 }
      )
    ) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Row 0")
        Text("Row 1")
        Text("Row 2")
      }
    }.scrollIndicators(.hidden)
      .id(testIdentity("Scrollable"))
      .frame(width: 5, height: 2, alignment: .topLeading)

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let initialArtifacts = renderer.render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftKeyHandlerRegistry: registry,
        applyEnvironmentValues: true
      )
    )

    #expect(
      initialArtifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("Scrollable")]
    )
    #expect(initialArtifacts.rasterSurface.lines.prefix(2) == ["Row 0", "Row 1"])
    #expect(registry.dispatch(identity: testIdentity("Scrollable"), keyPress: KeyPress(.arrowDown)))
    #expect(box.position == .init(x: 0, y: 1))

    let scrolledArtifacts = DefaultRenderer().render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues
      )
    )

    #expect(scrolledArtifacts.rasterSurface.lines.prefix(2) == ["Row 1", "Row 2"])
  }

  @Test("ScrollView can be opted into focus explicitly when it needs a standalone surface")
  func scrollViewCanBeOptedIntoFocusExplicitly() {
    let artifacts = DefaultRenderer().render(
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Row 0")
          Text("Row 1")
          Text("Row 2")
        }
      }.scrollIndicators(.hidden)
        .focusable()
        .id(testIdentity("Scrollable"))
        .frame(width: 5, height: 2, alignment: .topLeading),
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("Scrollable")])
  }

  @Test("ScrollView renders its editing viewport state directly from focus")
  func scrollViewRendersEditingViewportStateDirectlyFromFocus() {
    let view =
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Row 0")
          Text("Row 1")
          Text("Row 2")
        }
      }.scrollIndicators(.hidden)
      .id(testIdentity("ActiveScroll"))
      .frame(width: 5, height: 2, alignment: .topLeading)

    let unfocused = DefaultRenderer().render(
      view,
      context: .init(
        identity: testIdentity("UnfocusedScrollRoot")
      )
    ).rasterSurface

    var focusedValues = EnvironmentValues()
    focusedValues.focusedIdentity = testIdentity("ActiveScroll")
    let focused = DefaultRenderer().render(
      view,
      context: .init(
        identity: testIdentity("FocusedScrollRoot"),
        environmentValues: focusedValues
      )
    ).rasterSurface

    #expect(unfocused == focused)
  }

  @Test("Button resolves built-in control chrome, focus semantics, and action role routing")
  func buttonResolvesBuiltInControlChromeAndSemantics() {
    var environmentValues = EnvironmentValues()
    let appearance = TerminalAppearance(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )
    environmentValues.terminalAppearance = appearance
    environmentValues.focusedIdentity = testIdentity("DeleteButton")
    final class TapBox {
      var didTap = false
    }
    let tapBox = TapBox()
    let actionRegistry = ActionRegistry()

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Button(
        role: .destructive,
        action: {
          tapBox.didTap = true
        }
      ) {
        Text("Delete")
          .frame(width: 6, height: 1, alignment: .center)
      }
      .id(testIdentity("DeleteButton"))
      .buttonStyle(.borderedProminent)
      .buttonBorderShape(.roundedRectangle),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftActionRegistry: actionRegistry,
        applyEnvironmentValues: true
      )
    )
    let plainArtifacts = DefaultRenderer().render(
      Button(
        role: .destructive,
        action: {}
      ) {
        Text("Delete")
          .frame(width: 6, height: 1, alignment: .center)
      }
      .id(testIdentity("PlainDeleteButton"))
      .buttonStyle(.plain),
      context: .init(
        identity: testIdentity("PlainRoot"),
        environmentValues: environmentValues
      )
    )

    #expect(artifacts.resolvedTree.kind == .view(.button))
    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("DeleteButton")])
    #expect(actionRegistry.dispatch(identity: testIdentity("DeleteButton")))
    #expect(tapBox.didTap)
    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("Delete"))
    #expect(plainArtifacts.rasterSurface.lines.joined(separator: "\n").contains("Delete"))
    #expect(artifacts.rasterSurface != plainArtifacts.rasterSurface)
  }

  @Test("plain Button removes chrome while preserving role-aware foreground semantics")
  func plainButtonRemovesChrome() {
    final class TapBox {
      var didTap = false
    }
    let tapBox = TapBox()
    let actionRegistry = ActionRegistry()
    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Button("Delete", role: .destructive) {
        tapBox.didTap = true
      }
      .id(testIdentity("DeleteButton"))
      .buttonStyle(.plain),
      context: .init(
        identity: testIdentity("Plain"),
        draftActionRegistry: actionRegistry,
        applyEnvironmentValues: true
      )
    )

    // Plain buttons reserve a one-cell leading gutter so the focus
    // rail (▌) can appear without overdrawing the label's first cell
    // when focus arrives. The gutter renders as a space when the
    // button is unfocused, which is what we see here.
    #expect(artifacts.rasterSurface.lines == [" Delete"])
    #expect(actionRegistry.dispatch(identity: testIdentity("DeleteButton")))
    #expect(tapBox.didTap)
  }

  @Test("link Button lowers to link-colored underlined text without border chrome")
  func linkButtonUsesInlineLinkChrome() {
    var environmentValues = EnvironmentValues()
    let appearance = TerminalAppearance(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )
    environmentValues.terminalAppearance = appearance

    final class TapBox {
      var didTap = false
    }
    let tapBox = TapBox()
    let actionRegistry = ActionRegistry()

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Button("Docs") {
        tapBox.didTap = true
      }
      .id(testIdentity("DocsButton"))
      .buttonStyle(.link),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftActionRegistry: actionRegistry,
        applyEnvironmentValues: true
      )
    )

    // Link buttons share the plain button's reserved focus-rail
    // gutter, so the rendered surface is one cell wider than the bare
    // label and the link-styled run starts at x=1.
    #expect(artifacts.rasterSurface.lines == [" Docs"])
    #expect(actionRegistry.dispatch(identity: testIdentity("DocsButton")))
    #expect(tapBox.didTap)
    let runs = artifacts.rasterSurface.styleRuns
    #expect(runs.count == 2)
    #expect(runs.first?.x == 0 && runs.first?.length == 1)
    #expect(runs.first?.style.underlineStyle == nil)
    #expect(runs.last?.x == 1 && runs.last?.length == 4)
    #expect(runs.last?.style.underlineStyle == .init(pattern: .solid))
    #expect(runs.allSatisfy { $0.style.backgroundColor == .white && $0.style.opacity == 1 })
    #expect((runs.last?.style.foregroundColor?.contrastRatio(to: .white) ?? 0) >= 4.5)
  }

  @Test("Link resolves as focusable rich text and dispatches open-link actions")
  func linkResolvesAsFocusableRichText() {
    final class OpenLinkRecorder: Sendable {
      private let destinationsStorage = LockedBox<[LinkDestination]>([])

      var destinations: [LinkDestination] {
        destinationsStorage.value
      }

      func record(_ destination: LinkDestination) {
        destinationsStorage.withLock { $0.append(destination) }
      }
    }

    let recorder = OpenLinkRecorder()
    let actionRegistry = ActionRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.openLinkAction = OpenLinkAction { destination in
      recorder.record(destination)
      return true
    }

    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Link("Docs", destination: "https://example.com")
        .id(testIdentity("DocsLink")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        draftActionRegistry: actionRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(artifacts.resolvedTree.kind == .view(.link))
    #expect(artifacts.semanticSnapshot.focusRegions.map(\.identity) == [testIdentity("DocsLink")])

    guard case .richText(let payload) = artifacts.resolvedTree.drawPayload else {
      Issue.record("Expected Link to resolve to a rich text payload")
      return
    }

    #expect(payload.visibleText == "Docs")
    #expect(payload.runs.compactMap(\.destination) == ["https://example.com"])
    #expect(actionRegistry.dispatch(identity: testIdentity("DocsLink")))
    #expect(recorder.destinations == ["https://example.com"])
  }

  @Test("Text interpolation keeps inline links in one rich text payload and separate focus targets")
  func textInterpolationBuildsRichLinkPayload() {
    let artifacts = DefaultRenderer().render(
      Text(
        "See \(Text("v1").bold()) \(Link("Docs", destination: "https://example.com")) or \(Link("API", destination: "https://example.org"))"
      ),
      context: .init(identity: testIdentity("InlineText"))
    )

    guard case .richText(let payload) = artifacts.resolvedTree.drawPayload else {
      Issue.record("Expected interpolated Text to resolve to a rich text payload")
      return
    }

    #expect(payload.visibleText == "See v1 Docs or API")
    #expect(payload.runs.map(\.text) == ["See ", "v1", " ", "Docs", " or ", "API"])
    #expect(payload.runs[1].style.emphasis.contains(.bold))
    #expect(payload.runs[3].destination?.rawValue == "https://example.com")
    #expect(payload.runs[3].linkIdentifier == "InlineLink[0]")
    #expect(payload.runs[5].destination?.rawValue == "https://example.org")
    #expect(payload.runs[5].linkIdentifier == "InlineLink[1]")
    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity) == [
        testIdentity("InlineText", "InlineLink[0]"),
        testIdentity("InlineText", "InlineLink[1]"),
      ]
    )
  }

  @Test("inline text background styles survive rich-content rasterization")
  func inlineTextBackgroundStyleSurvivesRichContentRasterization() throws {
    let artifacts = DefaultRenderer().render(
      Text("before \(Text("code").foregroundStyle(.yellow).cellBackground(.blue)) after"),
      context: .init(identity: testIdentity("InlineCode"))
    )

    guard case .richText(let payload) = artifacts.resolvedTree.drawPayload else {
      Issue.record("Expected interpolated Text to resolve to a rich text payload")
      return
    }

    #expect(payload.runs.map(\.text) == ["before ", "code", " after"])
    #expect(payload.runs[1].style.foregroundStyle == .color(.yellow))
    #expect(payload.runs[1].style.backgroundStyle == .color(.blue))
    #expect(artifacts.rasterSurface.cells[0][6].style?.backgroundColor == nil)
    #expect(artifacts.rasterSurface.cells[0][7].style?.backgroundColor == .blue)
    #expect(artifacts.rasterSurface.cells[0][10].style?.backgroundColor == .blue)
    #expect(artifacts.rasterSurface.cells[0][11].style?.backgroundColor == nil)
  }

  @Test("focused standalone and inline links use highlighted link chrome")
  func focusedLinksUseHighlightedChrome() throws {
    let appearance = TerminalAppearance(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )

    var standaloneEnvironment = EnvironmentValues()
    standaloneEnvironment.terminalAppearance = appearance
    standaloneEnvironment.focusedIdentity = testIdentity("DocsLink")
    let standaloneArtifacts = DefaultRenderer().render(
      Link("Docs", destination: "https://example.com")
        .id(testIdentity("DocsLink")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: standaloneEnvironment
      )
    )
    let standaloneStyle = try #require(standaloneArtifacts.rasterSurface.styleRuns.first?.style)
    #expect(standaloneStyle.underlineStyle == .init(pattern: .solid))
    #expect(standaloneStyle.backgroundColor != nil)

    var inlineEnvironment = EnvironmentValues()
    inlineEnvironment.terminalAppearance = appearance
    inlineEnvironment.focusedIdentity = inlineLinkIdentity(
      parent: testIdentity("InlineFocused"),
      identifier: "InlineLink[0]"
    )
    let inlineArtifacts = DefaultRenderer().render(
      Text("Go \(Link("Docs", destination: "https://example.com"))"),
      context: .init(
        identity: testIdentity("InlineFocused"),
        environmentValues: inlineEnvironment
      )
    )
    let inlineStyle = try #require(inlineArtifacts.rasterSurface.styleRuns.last?.style)
    #expect(inlineStyle.underlineStyle == .init(pattern: .solid))
    #expect(inlineStyle.backgroundColor != nil)
  }

  @Test("automatic and prominent buttons stay dense single-line controls by default")
  func automaticAndProminentButtonsStayDenseByDefault() {
    let standardArtifacts = DefaultRenderer().render(
      Button("OK") {},
      context: .init(identity: testIdentity("Standard"))
    )
    let increasedArtifacts = DefaultRenderer().render(
      Button("OK") {}
        .buttonStyle(.borderedProminent),
      context: .init(identity: testIdentity("Increased"))
    )

    #expect(standardArtifacts.rasterSurface.lines.count == 1)
    #expect(increasedArtifacts.rasterSurface.lines.count == 1)
    #expect(standardArtifacts.rasterSurface.lines[0].contains("OK"))
    #expect(increasedArtifacts.rasterSurface.lines[0].contains("OK"))
  }

  @Test("focused standard Button uses outline-first chrome instead of a filled border ring")
  func focusedStandardButtonUsesOutlineFirstChrome() {
    var environmentValues = EnvironmentValues()
    let appearance = TerminalAppearance(
      foregroundColor: .black,
      backgroundColor: .white,
      tintColor: .blue,
      source: .override
    )
    environmentValues.terminalAppearance = appearance
    environmentValues.focusedIdentity = testIdentity("OutlineButton")

    let artifacts = DefaultRenderer().render(
      Button("OK") {}
        .id(testIdentity("OutlineButton"))
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues
      )
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "┏━━┓",
        "┃OK┃",
        "┗━━┛",
      ])
    #expect(artifacts.rasterSurface.cells[0][0].style?.backgroundColor == nil)
    #expect(artifacts.rasterSurface.cells[1][1].style?.backgroundColor != nil)
  }

  @Test("focused prominent Button uses a distinct border ring from the idle state")
  func focusedProminentButtonUsesDistinctBorderChrome() {
    var environmentValues = EnvironmentValues()
    let appearance = TerminalAppearance(
      foregroundColor: .white,
      backgroundColor: hexColor("#2D2A2E"),
      tintColor: hexColor("#FC9867"),
      source: .override
    )
    environmentValues.terminalAppearance = appearance

    let idleArtifacts = DefaultRenderer().render(
      Button("OK") {}
        .id(testIdentity("ProminentButton"))
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues
      )
    )

    environmentValues.focusedIdentity = testIdentity("ProminentButton")
    let focusedArtifacts = DefaultRenderer().render(
      Button("OK") {}
        .id(testIdentity("ProminentButton"))
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues
      )
    )

    #expect(idleArtifacts.rasterSurface.lines == focusedArtifacts.rasterSurface.lines)
    #expect(idleArtifacts.rasterSurface != focusedArtifacts.rasterSurface)
  }

  @Test("pressed Button renders a distinct activated chrome state")
  func pressedButtonUsesActivatedChrome() {
    var focusedEnvironment = EnvironmentValues()
    focusedEnvironment.focusedIdentity = testIdentity("PressableButton")
    let focusedArtifacts = DefaultRenderer().render(
      Button("OK") {}
        .id(testIdentity("PressableButton")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: focusedEnvironment
      )
    )

    var pressedEnvironment = focusedEnvironment
    pressedEnvironment.pressedIdentity = testIdentity("PressableButton")
    let pressedArtifacts = DefaultRenderer().render(
      Button("OK") {}
        .id(testIdentity("PressableButton")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: pressedEnvironment
      )
    )

    #expect(focusedArtifacts.rasterSurface.lines == pressedArtifacts.rasterSurface.lines)
    #expect(focusedArtifacts.rasterSurface != pressedArtifacts.rasterSurface)
  }

  @Test("focused Toggle uses a rail highlight without obscuring its label")
  func focusedToggleUsesRailHighlight() {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = testIdentity("AccentToggle")

    let artifacts = DefaultRenderer().render(
      Toggle("Accent Preview", isOn: .constant(false))
        .id(testIdentity("AccentToggle")),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues
      )
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(surface.contains("▌ ○ Accent Preview"))
    #expect(!surface.contains("╭"))
    #expect(!surface.contains("╰"))
  }

  @Test("ControlGroup lays out grouped controls and labeled groups stack their label above content")
  func controlGroupRendersGroupedControls() {
    let unlabeledArtifacts = DefaultRenderer().render(
      ControlGroup {
        Button("A") {}
          .buttonStyle(.plain)
        Button("B") {}
          .buttonStyle(.plain)
      },
      context: .init(identity: testIdentity("ControlGroup"))
    )
    let labeledArtifacts = DefaultRenderer().render(
      ControlGroup("Actions") {
        Button("A") {}
          .buttonStyle(.plain)
        Button("B") {}
          .buttonStyle(.plain)
      },
      context: .init(identity: testIdentity("LabeledControlGroup"))
    )

    // Each plain button reserves a one-cell rail gutter, so the two
    // single-letter labels render as " A  B" — gutter + "A" + spacing
    // + gutter + "B".
    #expect(unlabeledArtifacts.rasterSurface.lines == [" A  B"])
    #expect(
      labeledArtifacts.rasterSurface.lines == [
        "Actions",
        " A  B",
      ])
  }

  @Test("button rows do not bleed their bottom border into the next stacked row")
  func buttonRowsDoNotBleedIntoFollowingRows() throws {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        ControlGroup {
          Button("+1", action: {})
            .buttonStyle(.borderedProminent)
          Button("-1", action: {})
            .buttonStyle(.bordered)
          Button("Reset", action: {})
            .buttonStyle(.borderedProminent)
        }
        .buttonBorderShape(.roundedRectangle)
        .frame(width: 40, height: 3, alignment: .leading)
        EmptyView()
          .frame(width: 40, height: 1, alignment: .leading)
        Toggle("Accent Preview", isOn: .constant(false))
          .frame(width: 40, height: 1, alignment: .leading)
      },
      context: .init(identity: testIdentity("ButtonBleed"))
    )

    let accentLine = try #require(
      artifacts.rasterSurface.lines.first(where: { $0.contains("Accent Preview") })
    )

    #expect(!accentLine.contains("╯"))
    #expect(!accentLine.contains("╰"))
  }

  @Test("GroupBox renders labeled container chrome around its content")
  func groupBoxRendersLabeledContainer() {
    let artifacts = DefaultRenderer().render(
      GroupBox("Panel") {
        VStack(alignment: .leading, spacing: 0) {
          Text("One").frame(width: 4, height: 1, alignment: .leading)
          Text("Two").frame(width: 4, height: 1, alignment: .leading)
        }
      },
      context: .init(identity: testIdentity("GroupBox"))
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "Panel",
        "╭────╮",
        "│One │",
        "│Two │",
        "╰────╯",
      ])
    #expect(artifacts.rasterSurface.cells[1][0].style?.backgroundColor == nil)
  }

  @Test("GroupBox stacks multiple direct content children vertically")
  func groupBoxStacksDirectContentChildren() {
    let artifacts = DefaultRenderer().render(
      GroupBox("Panel") {
        Text("One")
        Text("Two")
      },
      context: .init(identity: testIdentity("GroupBoxDirectChildren"))
    )

    #expect(
      artifacts.rasterSurface.lines == [
        "Panel",
        "╭───╮",
        "│One│",
        "│Two│",
        "╰───╯",
      ])
  }

  @Test("ProgressView renders a compact metrics display")
  func metricsDisplaysRenderCompactTracksAndTrendGlyphs() {
    let progressArtifacts = DefaultRenderer().render(
      ProgressView("Load", value: 3, total: 4, barWidth: 8),
      context: .init(identity: testIdentity("ProgressDisplay"))
    )

    let progressSurface = progressArtifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(progressSurface.contains("Load"))
    #expect(progressSurface.contains("3/4"))
    #expect(progressSurface.contains("█"))
  }

  @Test("TextEditor renders multiline entry with focused terminal-native chrome")
  func textEditorRendersMultilineEntryWithFocusedChrome() {
    let editorIdentity = testIdentity("TextEditorSurface")
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = editorIdentity

    let artifacts = DefaultRenderer().render(
      TextEditor(text: .constant("Line 1\nLine 2"))
        .id(editorIdentity)
        .frame(width: 16, height: 5, alignment: .topLeading),
      context: .init(
        identity: testIdentity("Root"),
        environmentValues: environmentValues,
        applyEnvironmentValues: true
      )
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")

    #expect(surface.contains("Line 1"))
    #expect(surface.contains("Line 2"))
    #expect(surface.contains("_"))
    #expect(artifacts.semanticSnapshot.focusRegions.map(\.identity).contains(editorIdentity))
  }

  @Test("indeterminate ProgressView renders a compact loading track without a summary")
  func indeterminateProgressViewRendersCompactLoadingTrack() {
    let artifacts = DefaultRenderer().render(
      ProgressView("Syncing", barWidth: 8),
      context: .init(identity: testIdentity("IndeterminateProgress"))
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")

    #expect(surface.contains("Syncing"))
    #expect(surface.contains("█"))
    #expect(surface.contains("─"))
    #expect(!surface.contains("/"))
  }

  @Test("alert and confirmationDialog render terminal-native presentation surfaces")
  func presentationModifiersRenderTerminalNativePrompts() {
    let alertSurface = DefaultRenderer().render(
      Text("Workspace")
        .alert(
          "Delete project",
          isPresented: .constant(true),
          actions: {
            Button("Delete") {}
            Button("Cancel") {}
          },
          message: {
            Text("This cannot be undone.")
          }
        )
        .frame(width: 32, height: 8, alignment: .topLeading),
      context: .init(identity: testIdentity("AlertRoot")),
      proposal: .init(width: 32, height: 8)
    ).rasterSurface.lines.joined(separator: "\n")

    let confirmationSurface = DefaultRenderer().render(
      Text("Workspace")
        .confirmationDialog(
          "Archive task",
          isPresented: .constant(true),
          actions: {
            Button("Archive") {}
          },
          message: {
            Text("Move the task out of the active list.")
          }
        )
        .frame(width: 32, height: 8, alignment: .topLeading),
      context: .init(identity: testIdentity("ConfirmationRoot")),
      proposal: .init(width: 32, height: 8)
    ).rasterSurface.lines.joined(separator: "\n")

    #expect(alertSurface.contains("Delete project"))
    #expect(alertSurface.contains("This cannot be undone."))
    #expect(alertSurface.contains("Delete"))
    #expect(confirmationSurface.contains("Archive task"))
    #expect(confirmationSurface.contains("Archive"))
  }

  @Test("toast auto-dismiss registers a lifecycle task on first render")
  func toastAutoDismissRegistersLifecycleTask() {
    struct ToastTaskProbe: View {
      let terminalSize: CellSize
      @State private var isPresented = true

      var body: some View {
        Text("Workspace")
          .frame(
            width: terminalSize.width,
            height: terminalSize.height,
            alignment: .topLeading
          )
          .toast(
            "Action performed",
            isPresented: $isPresented,
            style: .success,
            duration: 0.01
          )
      }
    }

    let terminalSize = CellSize(width: 20, height: 8)
    var environmentValues = EnvironmentValues()
    environmentValues.terminalSize = terminalSize
    let taskRegistry = TaskRegistry()

    let artifacts = DefaultRenderer().render(
      ToastTaskProbe(terminalSize: terminalSize),
      context: .init(
        identity: testIdentity("ToastTaskProbe"),
        environmentValues: environmentValues,
        draftTaskRegistry: taskRegistry,
        applyEnvironmentValues: true
      ),
      proposal: .init(width: terminalSize.width, height: terminalSize.height)
    )

    #expect(
      artifacts.commitEffects.lifecycle.contains(where: { entry in
        guard case .taskStart(let descriptor) = entry.operation else {
          return false
        }
        return taskRegistry.registration(for: entry.identity)?.descriptor == descriptor
      })
    )
    #expect(!taskRegistry.snapshot().isEmpty)
  }

  @Test("Text measures and rasterizes explicit newlines as multiline content")
  func textSupportsExplicitNewlines() {
    let artifacts = DefaultRenderer().render(
      Text("Hi\nThere"),
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 5, height: 2))
    #expect(artifacts.rasterSurface.lines == ["Hi", "There"])
  }

  @Test("Text wraps to the finite proposed width without rendering first")
  func textWrapsUnderFiniteWidthProposals() {
    let artifacts = DefaultRenderer().render(
      Text("ABCDEFG"),
      context: .init(identity: testIdentity("Root")),
      proposal: .init(width: 3, height: nil)
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 3, height: 5))
    #expect(artifacts.rasterSurface.lines == ["AB–", "–C–", "–D–", "–E–", "–FG"])
  }

  @Test("Text prefers word-boundary wrapping in measurement, draw extraction, and rasterization")
  func textUsesWordBoundaryWrappingAcrossPipeline() {
    let artifacts = DefaultRenderer().render(
      Text("alpha beta gamma")
        .textWrappingStrategy(.wordBoundary),
      context: .init(identity: testIdentity("WordBoundary")),
      proposal: .init(width: 6, height: nil)
    )

    #expect(artifacts.resolvedTree.layoutMetadata.textWrappingStrategy == .wordBoundary)
    #expect(artifacts.measuredTree.measuredSize == .init(width: 5, height: 3))
    #expect(artifacts.rasterSurface.lines == ["alpha", "beta", "gamma"])

    guard let firstCommand = artifacts.drawTree.commands.first else {
      Issue.record("Expected a text draw command on the wrapped root")
      return
    }
    guard case .text(_, _, _, _, _, let wrappingStrategy) = firstCommand else {
      Issue.record("Expected a text draw command on the wrapped root")
      return
    }

    #expect(wrappingStrategy == .wordBoundary)
  }

  @Test("Text measures terminal cell widths for wide glyphs and combining marks")
  func textMeasuresTerminalCellWidths() {
    let wideArtifacts = DefaultRenderer().render(
      Text("界A"),
      context: .init(identity: testIdentity("Wide")),
      proposal: .init(width: 2, height: nil)
    )
    let combiningArtifacts = DefaultRenderer().render(
      Text("e\u{301}A"),
      context: .init(identity: testIdentity("Combining"))
    )

    #expect(wideArtifacts.measuredTree.measuredSize == .init(width: 2, height: 2))
    #expect(wideArtifacts.rasterSurface.lines == ["界", "A"])

    #expect(combiningArtifacts.measuredTree.measuredSize == .init(width: 2, height: 1))
    #expect(combiningArtifacts.rasterSurface.lines == ["e\u{301}A"])
  }

  @Test("lineLimit and truncationMode shape the visible text layout")
  func lineLimitAndTruncationShapeVisibleText() {
    let tailArtifacts = DefaultRenderer().render(
      Text("ABCDEFG")
        .lineLimit(1),
      context: .init(identity: testIdentity("Tail")),
      proposal: .init(width: 4, height: nil)
    )
    let headArtifacts = DefaultRenderer().render(
      Text("ABCDEFG")
        .lineLimit(1)
        .truncationMode(.head),
      context: .init(identity: testIdentity("Head")),
      proposal: .init(width: 4, height: nil)
    )
    let middleArtifacts = DefaultRenderer().render(
      Text("ABCDEFG")
        .lineLimit(1)
        .truncationMode(.middle),
      context: .init(identity: testIdentity("Middle")),
      proposal: .init(width: 4, height: nil)
    )
    let multilineArtifacts = DefaultRenderer().render(
      Text("ABCDEFG")
        .lineLimit(2),
      context: .init(identity: testIdentity("Multiline")),
      proposal: .init(width: 3, height: nil)
    )

    #expect(tailArtifacts.measuredTree.measuredSize == .init(width: 4, height: 1))
    #expect(tailArtifacts.rasterSurface.lines == ["ABC…"])
    #expect(headArtifacts.rasterSurface.lines == ["…EFG"])
    #expect(middleArtifacts.rasterSurface.lines == ["A…FG"])
    #expect(multilineArtifacts.measuredTree.measuredSize == .init(width: 3, height: 2))
    #expect(multilineArtifacts.rasterSurface.lines == ["AB–", "–C…"])
  }

  @Test("rich Text wrapping and truncation treat inline links as one text layout")
  func richTextWrappingAndTruncationTreatLinksAsSingleLayout() throws {
    let artifacts = DefaultRenderer().render(
      Text("Alpha \(Link("Beta", destination: "https://example.com")) Gamma")
        .lineLimit(2)
        .textWrappingStrategy(.wordBoundary),
      context: .init(identity: testIdentity("RichWrap")),
      proposal: .init(width: 5, height: nil)
    )

    guard case .richText(let payload) = artifacts.resolvedTree.drawPayload else {
      Issue.record("Expected wrapped rich Text to resolve to a rich text payload")
      return
    }

    #expect(payload.visibleText == "Alpha Beta Gamma")
    #expect(artifacts.measuredTree.measuredSize == .init(width: 5, height: 2))
    #expect(artifacts.rasterSurface.lines == ["Alpha", "Beta…"])

    let focusRegion = try #require(artifacts.semanticSnapshot.focusRegions.first)
    #expect(focusRegion.identity == testIdentity("RichWrap", "InlineLink[0]"))
    #expect(
      focusRegion.rect
        == CellRect(
          origin: .init(x: 0, y: 1),
          size: .init(width: 4, height: 1)
        )
    )
  }

  @Test("multiline Text exposes distinct first and last baselines")
  func multilineTextBaselinesParticipateInAlignment() {
    let firstBaselineArtifacts = DefaultRenderer().render(
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        Text("A\nB")
        Text("C")
      },
      context: .init(identity: testIdentity("First"))
    )
    let lastBaselineArtifacts = DefaultRenderer().render(
      HStack(alignment: .lastTextBaseline, spacing: 0) {
        Text("A\nB")
        Text("C")
      },
      context: .init(identity: testIdentity("Last"))
    )

    #expect(
      firstBaselineArtifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 1, y: 0),
      ])
    #expect(firstBaselineArtifacts.rasterSurface.lines == ["AC", "B"])

    #expect(
      lastBaselineArtifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 1, y: 1),
      ])
    #expect(lastBaselineArtifacts.rasterSurface.lines == ["A", "BC"])
  }

  @Test("padding and frame preserve text baselines through wrapper propagation")
  func wrapperPropagationPreservesTextBaselines() {
    let paddedArtifacts = DefaultRenderer().render(
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        Text("A").padding(.init(top: 1, leading: 0, bottom: 1, trailing: 0))
        Text("B")
      },
      context: .init(identity: testIdentity("Padded"))
    )
    let framedArtifacts = DefaultRenderer().render(
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        Text("A").frame(width: 1, height: 3, alignment: .bottomLeading)
        Text("B")
      },
      context: .init(identity: testIdentity("Framed"))
    )

    #expect(paddedArtifacts.measuredTree.measuredSize == .init(width: 2, height: 3))
    #expect(
      paddedArtifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 1, y: 1),
      ])
    #expect(paddedArtifacts.rasterSurface.lines == ["", "AB", ""])

    #expect(framedArtifacts.measuredTree.measuredSize == .init(width: 2, height: 3))
    #expect(
      framedArtifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 1, y: 2),
      ])
    #expect(framedArtifacts.rasterSurface.lines == ["", "", "AB"])
  }

  @Test("offset is layout-neutral and moves rendered output")
  func offsetMovesRenderedOutputWithoutChangingWrapperLayout() {
    let artifacts = DefaultRenderer().render(
      Text("Hi")
        .offset(.init(width: 2, height: 1))
        .frame(width: 5, height: 3, alignment: .topLeading),
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 5, height: 3))
    #expect(artifacts.placedTree.kind == .view(.frame))
    #expect(artifacts.placedTree.children.count == 1)
    #expect(artifacts.placedTree.children[0].kind == .view(.offset))
    #expect(artifacts.placedTree.children[0].bounds.origin == .zero)
    #expect(artifacts.placedTree.children[0].children.map(\.bounds.origin) == [.init(x: 2, y: 1)])
    #expect(artifacts.rasterSurface.lines == ["", "  Hi", ""])
  }

  @Test("offset preserves stack baseline placement while moving the child visually")
  func offsetPreservesStackBaselinePlacement() {
    let artifacts = DefaultRenderer().render(
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        Text("A").offset(x: 0, y: 1)
        Text("B")
      }
      .frame(width: 2, height: 2, alignment: .topLeading),
      context: .init(identity: testIdentity("Root"))
    )

    let stack = artifacts.placedTree.children[0]
    #expect(
      stack.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 1, y: 0),
      ])
    #expect(stack.children[0].children.map(\.bounds.origin) == [.init(x: 0, y: 1)])
    #expect(artifacts.rasterSurface.lines == [" B", "A"])
  }

  @Test("width-only flexible frames preserve intrinsic height in vertical stacks")
  func widthOnlyFlexibleFramesPreserveIntrinsicHeightInVerticalStacks() {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Title")
          Text("Detail")
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Text("Tail")
      },
      context: .init(identity: testIdentity("FlexibleFrameRoot")),
      proposal: .init(width: 12, height: nil)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")

    #expect(artifacts.measuredTree.measuredSize == .init(width: 12, height: 3))
    #expect(artifacts.measuredTree.childMeasurements[0].measuredSize == .init(width: 12, height: 2))
    #expect(surface.contains("Title"))
    #expect(surface.contains("Detail"))
    #expect(surface.contains("Tail"))
  }

  @Test("flexible frames absorb extra horizontal slack in horizontal stacks")
  func widthOnlyFlexibleFramesPreserveIntrinsicWidthInHorizontalStacks() {
    // SwiftUI-faithful behaviour: when a rigid `.frame(width:)` sibling
    // leaves slack in an HStack, a `.frame(maxWidth: .infinity)` child
    // absorbs the remaining main-axis room. Without this, a lone
    // "submit"-style cell on a row of fixed-width siblings (the
    // classic calculator `=` key pattern) stays stuck at its minWidth
    // even though its explicit constraint says otherwise.
    let artifacts = DefaultRenderer().render(
      HStack(alignment: .top, spacing: 1) {
        Text("Nav")
          .frame(width: 4, alignment: .leading)

        VStack(alignment: .leading, spacing: 0) {
          Text("Latency")
          Text("Errors")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      },
      context: .init(identity: testIdentity("HorizontalFlexibleFrameRoot")),
      proposal: .init(width: 24, height: nil)
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")

    #expect(artifacts.measuredTree.measuredSize == .init(width: 24, height: 2))
    #expect(artifacts.measuredTree.childMeasurements[1].measuredSize.width == 19)
    #expect(surface.contains("Latency"))
    #expect(surface.contains("Errors"))
  }

  @Test("Divider expands across the stack minor axis under finite proposals")
  func dividerExpandsAcrossMinorAxis() {
    let verticalArtifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("A")
        Divider()
        Text("B")
      },
      context: .init(identity: testIdentity("Vertical")),
      proposal: .init(width: 4, height: nil)
    )
    let horizontalArtifacts = DefaultRenderer().render(
      HStack(alignment: .top, spacing: 0) {
        Text("A")
        Divider()
        Text("B")
      },
      context: .init(identity: testIdentity("Horizontal")),
      proposal: .init(width: nil, height: 3)
    )

    #expect(verticalArtifacts.measuredTree.measuredSize == .init(width: 4, height: 3))
    #expect(verticalArtifacts.rasterSurface.lines == ["A", "────", "B"])

    #expect(horizontalArtifacts.measuredTree.measuredSize == .init(width: 3, height: 3))
    #expect(horizontalArtifacts.rasterSurface.lines == ["A│B", " │", " │"])
  }

  @Test("Divider keeps the enclosing stack direction when framed")
  func dividerKeepsStackDrivenOrientationWhenFramed() {
    let verticalArtifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("A")
        Divider().frame(width: 3, height: 4)
        Text("B")
      },
      context: .init(identity: testIdentity("VerticalFramed"))
    )
    let horizontalArtifacts = DefaultRenderer().render(
      HStack(alignment: .top, spacing: 0) {
        Text("A")
        Divider().frame(width: 4, height: 3)
        Text("B")
      },
      context: .init(identity: testIdentity("HorizontalFramed"))
    )

    #expect(verticalArtifacts.measuredTree.measuredSize == .init(width: 3, height: 6))
    #expect(verticalArtifacts.rasterSurface.lines == ["A", "", "───", "", "", "B"])

    #expect(horizontalArtifacts.measuredTree.measuredSize == .init(width: 6, height: 3))
    #expect(horizontalArtifacts.rasterSurface.lines == ["A │  B", "  │", "  │"])
  }

  @Test("Divider inherits stack direction through lazy indexed child sources")
  func dividerInLazyIndexedChildSourceUsesStackDirection() {
    let artifacts = DefaultRenderer().render(
      LazyHStack(alignment: .top, spacing: 0) {
        ForEach([0, 1, 2], id: \.self) { index in
          if index == 0 {
            Text("A")
          } else if index == 1 {
            Divider().frame(width: 4, height: 3)
          } else {
            Text("B")
          }
        }
      },
      context: .init(identity: testIdentity("LazyHorizontalFramed"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 6, height: 3))
    #expect(artifacts.rasterSurface.lines == ["A │  B", "  │", "  │"])
  }

  @Test("border and divider styles lower through richer raster families")
  func borderAndRuleStylesLowerThroughRasterFamilies() {
    let borderArtifacts = DefaultRenderer().render(
      Text("Hi")
        .padding(1)
        .overlay {
          RoundedRectangle(cornerRadius: 1)
            .stroke(.separator, style: .init(borderSet: .rounded))
        },
      context: .init(identity: testIdentity("Border"))
    )
    let ruleArtifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Divider(strokeStyle: .heavy)
      },
      context: .init(identity: testIdentity("Rule")),
      proposal: .init(width: 4, height: nil)
    )

    #expect(
      borderArtifacts.rasterSurface.lines == [
        "╭──╮",
        "│Hi│",
        "╰──╯",
      ])
    #expect(ruleArtifacts.rasterSurface.lines == ["━━━━"])
  }

  @Test("additional border families lower through the shared BorderSet model")
  func additionalBorderFamiliesLowerThroughSharedBorderSetModel() {
    let blockArtifacts = DefaultRenderer().render(
      Text("Hi")
        .padding(1)
        .overlay {
          Rectangle()
            .stroke(.separator, style: .init(borderSet: .block))
        },
      context: .init(identity: testIdentity("Block"))
    )
    let outerHalfBlockArtifacts = DefaultRenderer().render(
      Text("Hi")
        .padding(1)
        .overlay {
          Rectangle()
            .stroke(.separator, style: .init(borderSet: .outerHalfBlock))
        },
      context: .init(identity: testIdentity("OuterHalfBlock"))
    )
    let innerHalfBlockArtifacts = DefaultRenderer().render(
      Text("Hi")
        .padding(1)
        .overlay {
          Rectangle()
            .stroke(.separator, style: .init(borderSet: .innerHalfBlock))
        },
      context: .init(identity: testIdentity("InnerHalfBlock"))
    )
    let hiddenArtifacts = DefaultRenderer().render(
      Text("Hi")
        .padding(1)
        .overlay {
          Rectangle()
            .stroke(.separator, style: .init(borderSet: .hidden))
        },
      context: .init(identity: testIdentity("Hidden"))
    )
    let markdownArtifacts = DefaultRenderer().render(
      Text("Hi")
        .padding(1)
        .overlay {
          Rectangle()
            .stroke(.separator, style: .init(borderSet: .markdown))
        },
      context: .init(identity: testIdentity("Markdown"))
    )

    #expect(
      blockArtifacts.rasterSurface.lines == [
        "████",
        "█Hi█",
        "████",
      ])
    #expect(
      outerHalfBlockArtifacts.rasterSurface.lines == [
        "▛▀▀▜",
        "▌Hi▐",
        "▙▄▄▟",
      ])
    #expect(
      innerHalfBlockArtifacts.rasterSurface.lines == [
        "▗▄▄▖",
        "▐Hi▌",
        "▝▀▀▘",
      ])
    #expect(
      hiddenArtifacts.rasterSurface.lines == [
        "    ",
        " Hi ",
        "    ",
      ])
    #expect(hiddenArtifacts.rasterSurface.cells[0][0].style != nil)
    #expect(
      markdownArtifacts.rasterSurface.lines == [
        "|--|",
        "|Hi|",
        "|--|",
      ])
  }

  // `StrokeStyle()` is not a row here: it equals `.single`, which is the first
  // row. `StrokeTrackRenderTests.defaultsAreSquare` pins the default.
  @Test(
    "StrokeStyle exposes lipgloss border presets with the expected glyph families",
    arguments: [
      (StrokeStyle(borderSet: .single), ["┌──┐", "│Hi│", "└──┘"]),
      (StrokeStyle.rounded, ["╭──╮", "│Hi│", "╰──╯"]),
      (StrokeStyle.heavy, ["┏━━┓", "┃Hi┃", "┗━━┛"]),
      (StrokeStyle.double, ["╔══╗", "║Hi║", "╚══╝"]),
      (StrokeStyle.ascii, ["+--+", "|Hi|", "+--+"]),
      (StrokeStyle.block, ["████", "█Hi█", "████"]),
      (StrokeStyle.innerHalfBlock, ["▗▄▄▖", "▐Hi▌", "▝▀▀▘"]),
      (StrokeStyle.hidden, ["    ", " Hi ", "    "]),
      (StrokeStyle.markdown, ["|--|", "|Hi|", "|--|"]),
    ]
  )
  func strokeStylePresetsMatchLipGlossBorderFamilies(
    style: StrokeStyle,
    expected: [String]
  ) {
    let artifacts = DefaultRenderer().render(
      Text("Hi")
        .padding(1)
        .overlay {
          Rectangle()
            .stroke(.separator, style: style)
        },
      context: .init(identity: testIdentity("LipGlossBorderFamily"))
    )

    #expect(artifacts.rasterSurface.lines == expected)
  }

  @Test("text styling survives draw extraction and raster style runs")
  func textStylingSurvivesDrawAndRaster() {
    let artifacts = DefaultRenderer().render(
      Text("Hi")
        .bold()
        .foregroundStyle(.tint)
        .lineLimit(1)
        .textWrappingStrategy(.wordBoundary)
        .drawMetadata(.init(opacity: 0.5)),
      context: .init(identity: testIdentity("Styled"))
    )

    // Text stamps the effective ambient attributes at resolve time, so the
    // unwritten truncation mode records its default rather than staying nil.
    #expect(artifacts.resolvedTree.layoutMetadata.lineLimit == 1)
    #expect(artifacts.resolvedTree.layoutMetadata.textTruncationMode == .tail)
    #expect(artifacts.resolvedTree.layoutMetadata.textWrappingStrategy == .wordBoundary)

    guard let firstCommand = artifacts.drawTree.commands.first else {
      Issue.record("Expected a draw command on the styled root")
      return
    }
    guard
      case .text(
        let bounds,
        let content,
        let style,
        let lineLimit,
        let truncationMode,
        let wrappingStrategy
      ) =
        firstCommand
    else {
      Issue.record("Expected a text draw command on the styled root")
      return
    }

    #expect(
      bounds == CellRect(origin: CellPoint.zero, size: CellSize(width: 2, height: 1)))
    #expect(content == "Hi")
    #expect(
      style
        == TextStyle(
          foregroundStyle: AnyShapeStyle.semantic(.tint),
          emphasis: .bold,
          opacity: 0.5
        ))
    #expect(lineLimit == 1)
    #expect(truncationMode == .tail)
    #expect(wrappingStrategy == .wordBoundary)
    // The raster surface bakes fractional opacity into the foreground
    // color so terminals see smooth intermediate shades instead of a
    // binary SGR "faint".  The emphasis and geometry still flow through
    // untouched; the style-run's opacity is normalized to 1.0 and the
    // foreground color is no longer the raw semantic(.tint) sentinel.
    #expect(artifacts.rasterSurface.styleRuns.count == 1)
    guard let rasterRun = artifacts.rasterSurface.styleRuns.first else {
      Issue.record("Expected one style run on the styled text raster")
      return
    }
    #expect(rasterRun.x == 0)
    #expect(rasterRun.y == 0)
    #expect(rasterRun.length == 2)
    #expect(rasterRun.style.emphasis == .bold)
    #expect(rasterRun.style.opacity == 1.0)
    #expect(rasterRun.style.foregroundColor != nil)
  }

  @Test("text emphasis and decoration modifiers map into typed draw metadata")
  func textEmphasisAndDecorationModifiersMapIntoTypedDrawMetadata() {
    let resolved = Resolver().resolve(
      Text("Emphasis")
        .bold()
        .italic()
        .underline(pattern: .dash, color: .yellow)
        .strikethrough(false),
      in: .init(identity: testIdentity("Text"))
    )

    #expect(resolved.drawMetadata.emphasis == [.bold, .italic])
    #expect(resolved.drawMetadata.underlineStyle == .init(pattern: .dash, color: .yellow))
    #expect(resolved.drawMetadata.strikethroughStyle == nil)
  }

  @Test("additional inline emphasis and underline variants map into typed draw metadata")
  func additionalInlineTextStylesMapIntoTypedDrawMetadata() {
    let resolved = Resolver().resolve(
      Text("Inline")
        .faint()
        .blink()
        .reverse()
        .underline(pattern: .curly, color: .yellow)
        .strikethrough(pattern: .double, color: .red),
      in: .init(identity: testIdentity("Text"))
    )

    #expect(resolved.drawMetadata.emphasis == [.faint, .blink, .reverse])
    #expect(resolved.drawMetadata.underlineStyle == .init(pattern: .curly, color: .yellow))
    #expect(resolved.drawMetadata.strikethroughStyle == .init(pattern: .double, color: .red))
  }

  @Test("gradient stop convenience APIs preserve typed linear gradients")
  func gradientStopConveniencesPreserveTypedLinearGradients() {
    let gradient = LinearGradient(
      stops: [
        .init(color: .red, location: 0),
        .init(color: .blue, location: 1),
      ],
      startPoint: .leading,
      endPoint: .trailing
    )
    let artifacts = DefaultRenderer().render(
      Text("AB")
        .foregroundStyle(gradient),
      context: .init(identity: testIdentity("Gradient"))
    )

    guard let firstCommand = artifacts.drawTree.commands.first else {
      Issue.record("Expected a draw command on the gradient root")
      return
    }
    guard case .text(_, _, let style, _, _, _) = firstCommand else {
      Issue.record("Expected a text draw command on the gradient root")
      return
    }

    #expect(
      style.foregroundStyle
        == .linearGradient(
          .init(
            gradient: .init(
              stops: [
                .init(color: .red, location: 0),
                .init(color: .blue, location: 1),
              ]
            ),
            startPoint: .leading,
            endPoint: .trailing
          )
        ))
    #expect(artifacts.rasterSurface.styleRuns.count == 2)
    #expect(
      artifacts.rasterSurface.styleRuns[0].style.foregroundColor
        != artifacts.rasterSurface.styleRuns[1].style.foregroundColor)
  }

  @Test("bold text samples linear gradient foreground per cell")
  func boldTextSamplesLinearGradientForegroundPerCell() {
    let gradient = LinearGradient(
      colors: [.red, .blue],
      startPoint: .leading,
      endPoint: .trailing
    )
    let artifacts = DefaultRenderer().render(
      Text("AB")
        .bold()
        .foregroundStyle(gradient),
      context: .init(identity: testIdentity("BoldGradientText"))
    )

    #expect(artifacts.rasterSurface.styleRuns.count == 2)
    #expect(artifacts.rasterSurface.styleRuns.allSatisfy { $0.style.emphasis == .bold })
    #expect(
      artifacts.rasterSurface.styleRuns[0].style.foregroundColor
        != artifacts.rasterSurface.styleRuns[1].style.foregroundColor)
  }

  @Test("linear gradient foreground handles shine stops clamped to both edges")
  func linearGradientForegroundHandlesClampedShineStops() {
    let gradient = LinearGradient(
      stops: [
        .init(color: .white, location: 0),
        .init(color: .yellow, location: 0),
        .init(color: .yellow, location: 1),
        .init(color: .white, location: 1),
      ],
      startPoint: .leading,
      endPoint: .trailing
    )
    let artifacts = DefaultRenderer().render(
      Text("SHINE")
        .foregroundStyle(gradient),
      context: .init(identity: testIdentity("ClampedShineGradient"))
    )

    #expect(artifacts.rasterSurface.styleRuns.count == 1)
    let color = artifacts.rasterSurface.styleRuns[0].style.foregroundColor
    #expect(color != nil)
    #expect(abs((color?.red ?? 0) - Color.yellow.red) < 0.0001)
    #expect(abs((color?.green ?? 0) - Color.yellow.green) < 0.0001)
    #expect(abs((color?.blue ?? 0) - Color.yellow.blue) < 0.0001)
  }

  @Test("inherited text gradients are bounded per sibling text leaf")
  func inheritedTextGradientsAreBoundedPerSiblingTextLeaf() {
    let gradient = LinearGradient(
      colors: [.red, .blue],
      startPoint: .leading,
      endPoint: .trailing
    )
    let artifacts = DefaultRenderer().render(
      HStack(spacing: 0) {
        Text("AB")
        Text("CD")
      }
      .foregroundStyle(gradient),
      context: .init(identity: testIdentity("SiblingGradientText"))
    )

    let firstSiblingStart = artifacts.rasterSurface.cells[0][0].style?.foregroundColor
    let secondSiblingStart = artifacts.rasterSurface.cells[0][2].style?.foregroundColor

    #expect(firstSiblingStart != nil)
    #expect(firstSiblingStart == secondSiblingStart)
  }

  @Test("tile style renders tiled content with framework styles")
  func tileStyleRendersTiledContent() {
    let artifacts = DefaultRenderer().render(
      Rectangle()
        .fill(TileStyle(.init(rows: ["xo"]), foreground: .terminalTile(.info)))
        .frame(width: 6, height: 2),
      context: .init(identity: testIdentity("TileStyle"))
    )

    #expect(artifacts.rasterSurface.lines == ["xoxoxo", "xoxoxo"])
    #expect(artifacts.rasterSurface.cells[0][0].style?.foregroundColor != nil)
  }

  @Test("text decoration styling survives draw extraction and raster style runs")
  func textDecorationStylingSurvivesDrawAndRaster() {
    let artifacts = DefaultRenderer().render(
      Text("Hi")
        .underline(pattern: .dashDot, color: .yellow)
        .strikethrough(color: .red),
      context: .init(identity: testIdentity("Decorated"))
    )

    guard let firstCommand = artifacts.drawTree.commands.first else {
      Issue.record("Expected a draw command on the decorated root")
      return
    }
    guard case .text(_, _, let style, _, _, _) = firstCommand else {
      Issue.record("Expected a text draw command on the decorated root")
      return
    }

    #expect(style.underlineStyle == .init(pattern: .dashDot, color: .yellow))
    #expect(style.strikethroughStyle == .init(pattern: .solid, color: .red))
    #expect(
      artifacts.rasterSurface.styleRuns == [
        RasterStyleRun(
          x: 0,
          y: 0,
          length: 2,
          style: ResolvedTextStyle(
            foregroundColor: hexColor("#ECEFF4"),
            backgroundColor: nil,
            emphasis: [],
            underlineStyle: .init(pattern: .dashDot, color: .yellow),
            strikethroughStyle: .init(pattern: .solid, color: .red),
            opacity: 1
          )
        )
      ])
  }

  @Test("clipped hides overflow beyond the current layout bounds")
  func clippedConstrainsRenderedOverflow() {
    let unclippedArtifacts = DefaultRenderer().render(
      Text("ABCDEFG")
        .fixedSize()
        .frame(width: 3, height: 1, alignment: .topLeading),
      context: .init(identity: testIdentity("Unclipped"))
    )
    let clippedArtifacts = DefaultRenderer().render(
      Text("ABCDEFG")
        .fixedSize()
        .frame(width: 3, height: 1, alignment: .topLeading)
        .clipped(),
      context: .init(identity: testIdentity("Clipped"))
    )

    #expect(unclippedArtifacts.rasterSurface.lines == ["ABCDEFG"])
    #expect(clippedArtifacts.measuredTree.measuredSize == .init(width: 3, height: 1))
    #expect(clippedArtifacts.rasterSurface.lines == ["ABC"])
  }

  @Test("offset and clipped respect modifier order")
  func offsetAndClippedRespectModifierOrder() {
    let offsetThenClipped = DefaultRenderer().render(
      Text("ABCDEFG")
        .fixedSize()
        .offset(x: 2)
        .frame(width: 5, height: 1, alignment: .leading)
        .clipped()
        .frame(width: 7, height: 1, alignment: .leading),
      context: .init(identity: testIdentity("OffsetThenClipped"))
    )
    let clippedThenOffset = DefaultRenderer().render(
      Text("ABCDEFG")
        .fixedSize()
        .frame(width: 5, height: 1, alignment: .leading)
        .clipped()
        .offset(x: 2)
        .frame(width: 7, height: 1, alignment: .leading),
      context: .init(identity: testIdentity("ClippedThenOffset"))
    )

    #expect(offsetThenClipped.rasterSurface.lines == ["  ABC"])
    #expect(clippedThenOffset.rasterSurface.lines == ["  ABCDE"])
  }

  @Test("fixedSize preserves ideal size along constrained axes")
  func fixedSizePreservesIdealSize() {
    let compressed = DefaultRenderer().render(
      Text("Hello"),
      context: .init(identity: testIdentity("Compressed")),
      proposal: .init(width: 3, height: 1)
    )
    let fixed = DefaultRenderer().render(
      Text("Hello").fixedSize(horizontal: true, vertical: false),
      context: .init(identity: testIdentity("Fixed")),
      proposal: .init(width: 3, height: 1)
    )

    #expect(compressed.measuredTree.measuredSize == .init(width: 3, height: 1))
    #expect(fixed.measuredTree.measuredSize == .init(width: 5, height: 1))
  }

  @Test("explicit frames preserve specified size under tighter proposals")
  func explicitFramesPreserveSpecifiedSizeUnderTightProposals() {
    let artifacts = DefaultRenderer().render(
      Text("BG")
        .bold()
        .padding(1)
        .frame(width: 8, height: 3, alignment: .center)
        .background {
          RoundedRectangle(cornerRadius: 1).inset(by: 1).fill(.fill)
        }
        .overlay {
          RoundedRectangle(cornerRadius: 1)
            .strokeBorder(.separator, background: BorderBackgroundStyle(.warning))
        },
      context: .init(identity: testIdentity("TightFrame")),
      proposal: .init(width: 8, height: 1)
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 8, height: 3))
    #expect(
      artifacts.rasterSurface.lines == [
        "╭──────╮",
        "│  BG  │",
        "╰──────╯",
      ])
  }

  @Test("finite stacks expand Spacer and respect layoutPriority when width is scarce")
  func finiteStacksAllocateMainAxisSpace() {
    let spacerArtifacts = DefaultRenderer().render(
      HStack(spacing: 0) {
        Text("A")
        Spacer()
        Text("B")
      },
      context: .init(identity: testIdentity("SpacerRoot")),
      proposal: .init(width: 6, height: 1)
    )
    let priorityArtifacts = DefaultRenderer().render(
      HStack(spacing: 0) {
        Text("Wide").layoutPriority(1)
        Text("Text")
      },
      context: .init(identity: testIdentity("PriorityRoot")),
      proposal: .init(width: 6, height: 1)
    )

    #expect(spacerArtifacts.measuredTree.measuredSize == .init(width: 6, height: 1))
    #expect(spacerArtifacts.placedTree.children.map { $0.bounds.size.width } == [1, 4, 1])
    #expect(priorityArtifacts.measuredTree.measuredSize == .init(width: 6, height: 1))
    #expect(priorityArtifacts.placedTree.children.map { $0.bounds.size.width } == [4, 2])
    #expect(priorityArtifacts.rasterSurface.lines == ["WideTe"])
  }

  @Test("horizontal ScrollView preserves bordered content height in tight vertical stacks")
  func horizontalScrollViewPreservesBorderedContentHeightInTightVerticalStacks() {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("Header")
          .frame(width: 8, height: 4, alignment: .topLeading)

        ScrollView(.horizontal) {
          HStack(spacing: 0) {
            Text("A")
              .frame(width: 3, height: 1, alignment: .topLeading)
              .border(.separator, style: .single, placement: .outset)
            Text("B")
              .frame(width: 3, height: 1, alignment: .topLeading)
              .border(.separator, style: .single, placement: .outset)
          }
        }.scrollIndicators(.hidden)
      },
      context: .init(identity: testIdentity("TightHorizontalScrollBorder")),
      proposal: .init(width: 8, height: 6)
    )

    #expect(artifacts.measuredTree.measuredSize.height == 7)
    #expect(artifacts.rasterSurface.cells.indices.contains(6))
    #expect(artifacts.rasterSurface.cells[6][0].character == "└")
  }

  @Test("vertical ScrollView text wraps to its pane width inside a horizontal stack")
  func verticalScrollViewWrapsInsideHorizontalStack() {
    // The pane/sidebar shell: a vertical scroll pane sharing an HStack with a
    // fixed sidebar. The HStack's ideal round measures the pane's content at
    // an unspecified width (so the text measures unwrapped); the scroll view
    // must NOT republish that unwrapped ideal as a hard structural minimum —
    // a `Text` keeps its zero horizontal structural minimum inside a vertical
    // scroll view, so the pane compresses to the remaining width and the
    // text wraps there instead of painting through the sibling's cells.
    let artifacts = DefaultRenderer().render(
      HStack(spacing: 0) {
        Text("Side")
          .frame(width: 6, alignment: .topLeading)
        ScrollView(.vertical) {
          Text("alpha beta gamma delta epsilon zeta")
        }
        .scrollIndicators(.hidden)
      },
      context: .init(identity: testIdentity("VerticalScrollPaneWrap")),
      proposal: .init(width: 20, height: 4)
    )

    #expect(artifacts.measuredTree.measuredSize.width == 20)
    let lines = artifacts.rasterSurface.lines
    #expect(lines.allSatisfy { $0.count <= 20 })
    let surface = lines.joined(separator: "\n")
    #expect(surface.contains("alpha beta"))
    // Wrapped, not truncated: the tail of the text is on a later line.
    #expect(surface.contains("epsilon"))
    #expect(lines.first?.contains("epsilon") == false)
  }

  @Test(
    "finite vertical stacks allow unclipped children to overflow a constrained frame"
  )
  func finiteVerticalStacksAllowOverflowBeyondConstrainedFrame() {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        GroupBox("First") {
          Text("alpha")
        }
        GroupBox("Second") {
          Text("beta")
            .frame(width: 4, height: 3, alignment: .center)
        }
      }
      .frame(width: 18, height: 8, alignment: .topLeading),
      context: .init(identity: testIdentity("ConstrainedPanelStack"))
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(artifacts.measuredTree.measuredSize == .init(width: 18, height: 8))
    #expect(artifacts.rasterSurface.lines.count > 8)
    #expect(surface.contains("First"))
    #expect(surface.contains("Second"))
  }

  @Test("constrained vertical stacks keep decorated framed content intact while overflowing")
  @MainActor
  func constrainedVerticalStacksKeepDecoratedFramedContentIntactWhileOverflowing() {
    let artifacts = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        GroupBox("First") {
          Text("alpha")
        }
        GroupBox("Second") {
          Text("BG")
            .bold()
            .padding(1)
            .frame(width: 8, height: 3, alignment: .center)
            .background {
              RoundedRectangle(cornerRadius: 1).inset(by: 1).fill(.fill)
            }
            .overlay {
              RoundedRectangle(cornerRadius: 1)
                .strokeBorder(.separator, background: BorderBackgroundStyle(.warning))
            }
        }
      }
      .frame(width: 18, height: 8, alignment: .topLeading),
      context: .init(identity: testIdentity("DecoratedOverflowingStack"))
    )

    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(artifacts.measuredTree.measuredSize == .init(width: 18, height: 8))
    #expect(artifacts.rasterSurface.lines.count > 8)
    #expect(surface.contains("╭──────╮"))
    #expect(surface.contains("│  BG  │"))
    #expect(surface.contains("╰──────╯"))
  }

  @Test("ViewThatFits chooses the first candidate whose ideal width fits")
  func viewThatFitsSelectsTheFirstFittingCandidate() {
    let root = ViewThatFits(in: .horizontal) {
      HStack(spacing: 0) {
        Text("Wide")
        Text("Mode")
      }
      Text("Narrow")
      Text("S")
    }

    let narrowArtifacts = DefaultRenderer().render(
      root,
      context: .init(identity: testIdentity("NarrowRoot")),
      proposal: .init(width: 5, height: 1)
    )
    let wideArtifacts = DefaultRenderer().render(
      root,
      context: .init(identity: testIdentity("WideRoot")),
      proposal: .init(width: 10, height: 1)
    )

    #expect(narrowArtifacts.placedTree.children.count == 1)
    #expect(
      narrowArtifacts.placedTree.children[0].identity
        == testIdentity("NarrowRoot", "ViewThatFits[2]"))
    #expect(narrowArtifacts.rasterSurface.lines == ["S"])
    #expect(wideArtifacts.placedTree.children.count == 1)
    #expect(
      wideArtifacts.placedTree.children[0].identity == testIdentity("WideRoot", "ViewThatFits[0]"))
    #expect(wideArtifacts.rasterSurface.lines == ["WideMode"])
  }

  @Test("alignmentGuide overrides feed ViewDimensions and stack placement")
  func alignmentGuideOverridesFeedStackPlacement() {
    let artifacts = DefaultRenderer().render(
      HStack(alignment: .bottom, spacing: 0) {
        Text("A")
          .frame(width: 1, height: 3, alignment: .topLeading)
        Text("B")
          .alignmentGuide(.bottom) { dimensions in
            dimensions[.top]
          }
      },
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 2, height: 4))
    #expect(
      artifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 1, y: 3),
      ])
    #expect(artifacts.rasterSurface.lines == ["A", "", "", " B"])
  }

  @Test("default stack spacing resolves through preferred ViewSpacing when spacing is nil")
  func stackSpacingUsesPreferredSpacingDefaults() {
    let artifacts = DefaultRenderer().render(
      HStack {
        Text("A").layoutMetadata(.init(spacing: .init(horizontal: 2)))
        Text("B")
      },
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 4, height: 1))
    #expect(
      artifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 3, y: 0),
      ])
    #expect(artifacts.rasterSurface.lines == ["A  B"])
  }

  @Test("custom alignment IDs are visible through LayoutSubview dimensions")
  func customAlignmentIDsFlowIntoCustomLayouts() {
    let defaultArtifacts = DefaultRenderer().render(
      RaisedGuideReadingLayout {
        Text("AB")
        Text("C")
      },
      context: .init(identity: testIdentity("Default"))
    )
    let overriddenArtifacts = DefaultRenderer().render(
      RaisedGuideReadingLayout {
        Text("AB").alignmentGuide(.raisedCenter) { dimensions in
          dimensions[.trailing]
        }
        Text("C")
      },
      context: .init(identity: testIdentity("Override"))
    )

    #expect(defaultArtifacts.rasterSurface.lines == ["CB"])
    #expect(overriddenArtifacts.rasterSurface.lines == ["ABC"])
    #expect(
      overriddenArtifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 2, y: 0),
      ])
  }

  @Test("explicit custom guides survive wrapper propagation into custom layouts")
  func wrapperPropagationPreservesExplicitCustomGuides() {
    let artifacts = DefaultRenderer().render(
      RaisedGuideReadingLayout {
        Text("AB")
          .alignmentGuide(.raisedCenter) { dimensions in
            dimensions[.trailing]
          }
          .padding(1)
        Text("C")
      },
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 4, height: 3))
    #expect(
      artifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 3, y: 0),
      ])
  }

  @Test("STUI-64: public wrapped alignment guides shift frame content", arguments: [false, true])
  func publicWrappedAlignmentGuidesShiftFrameContent(flexible: Bool) {
    let content = Text("X")
      .alignmentGuide(.leading) { _ in -2 }
      .alignmentGuide(.top) { _ in -2 }
      .padding(1)
    let artifacts = DefaultRenderer().render(
      Group {
        if flexible {
          content.frame(
            minWidth: 10, maxWidth: 10, minHeight: 5, maxHeight: 5,
            alignment: .topLeading)
        } else {
          content.frame(width: 10, height: 5, alignment: .topLeading)
        }
      },
      context: .init(identity: testIdentity("Root"))
    )
    // Padding's guide is (-1, -1), so its origin is (1, 1) and X is at (2, 2).
    #expect(artifacts.rasterSurface.lines == ["", "", "  X", "", ""])
  }

  @Test(
    "oversized frame content overflows around its alignment",
    arguments: [
      (Alignment.leading, 0, "ABCD"), (.center, -3, "DEFG"), (.trailing, -6, "GHIJ"),
    ])
  func oversizedFrameContentOverflowsAroundItsAlignment(
    alignment: Alignment, originX: Int, visible: String
  ) {
    let artifacts = DefaultRenderer().render(
      Text("ABCDEFGHIJ").fixedSize().frame(width: 4, height: 1, alignment: alignment),
      context: .init(identity: testIdentity("Root"))
    )
    #expect(artifacts.placedTree.children.first?.bounds.origin == .init(x: originX, y: 0))

    let clipped = DefaultRenderer().render(
      HStack(spacing: 0) {
        Text("|")
        Text("ABCDEFGHIJ").fixedSize().frame(width: 4, height: 1, alignment: alignment)
          .clipped()
        Text("|")
      },
      context: .init(identity: testIdentity("Clipped"))
    )
    #expect(clipped.rasterSurface.lines == ["|\(visible)|"])
  }

  @Test("centred oversized content leaves an odd overflow cell trailing and below")
  func centeredOversizedContentLeavesOddOverflowTrailing() {
    let artifacts = DefaultRenderer().render(
      VStack(spacing: 0) {
        Text("ABCDEFGHI")
        Text("2")
        Text("3")
        Text("4")
      }
      .fixedSize()
      .frame(width: 4, height: 1),
      context: .init(identity: testIdentity("Root"))
    )

    // (4 - 9) / 2 and (1 - 4) / 2 truncate to -2 and -1, just as (9 - 4) / 2
    // truncates to 2 for undersized content: the odd cell always falls on the
    // frame's trailing and bottom side.
    #expect(artifacts.placedTree.children.first?.bounds.origin == .init(x: -2, y: -1))
  }

  @Test("centred overlays and backgrounds overflow their primary symmetrically")
  func centeredDecorationsOverflowPrimarySymmetrically() {
    let overlaid = DefaultRenderer().render(
      Text("abcd").overlay { Text("ABCDEFGHIJ").fixedSize() },
      context: .init(identity: testIdentity("Overlay"))
    )
    #expect(overlaid.placedTree.children.map(\.bounds.origin) == [.zero, .init(x: -3, y: 0)])

    let backed = DefaultRenderer().render(
      Text("abcd").background { Text("ABCDEFGHIJ").fixedSize() },
      context: .init(identity: testIdentity("Background"))
    )
    #expect(
      backed.placedTree.children.map(\.bounds.origin).sorted { $0.x < $1.x } == [
        .init(x: -3, y: 0), .zero,
      ])

    let clipped = DefaultRenderer().render(
      HStack(spacing: 0) {
        Text("|")
        Text("abcd").overlay { Text("ABCDEFGHIJ").fixedSize() }.clipped()
        Text("|")
      },
      context: .init(identity: testIdentity("ClippedOverlay"))
    )
    #expect(clipped.rasterSurface.lines == ["|DEFG|"])
  }

  // STUI-1212: centre alignment has one rounding rule. A child without an
  // explicit centre guide sits (extent - length) / 2 cells in, whichever
  // container centres it, so the odd cell of an uneven split falls after it.

  @Test(
    "STUI-1212: a frame-centred glyph shares its row and column with stack-centred siblings"
  )
  func frameCentredGlyphAlignsWithStackCentredSibling() {
    let row = DefaultRenderer().render(
      HStack(alignment: .center, spacing: 1) {
        Text("A").frame(width: 3, height: 2)
        Text("B")
      },
      context: .init(identity: testIdentity("Row"))
    )
    #expect(row.rasterSurface.lines == [" A  B", ""])

    let column = DefaultRenderer().render(
      VStack(alignment: .center, spacing: 0) {
        Text("A").frame(width: 2, height: 1)
        Text("B")
      },
      context: .init(identity: testIdentity("Column"))
    )
    #expect(column.rasterSurface.lines == ["A", "B"])
  }

  @Test(
    "STUI-1212: every centring container leaves the odd cell after the child",
    arguments: [(2, 1), (4, 1), (4, 3), (1, 1), (3, 1), (3, 2), (4, 2), (5, 2)]
  )
  func centringContainersShareOneRoundingRule(extent: Int, length: Int) {
    let offset = (extent - length) / 2
    for axis: SwiftTUIViews.Axis in [.vertical, .horizontal] {
      for container in CentringContainer.allCases {
        let artifacts = DefaultRenderer().render(
          container.view(axis: axis, extent: extent, length: length, guide: .none),
          context: .init(identity: testIdentity("Centre"))
        )
        #expect(
          centringMarkerOffsets(in: artifacts.rasterSurface.lines, axis: axis)
            == Array(offset..<(offset + length)),
          "\(container) on the \(axis) axis, extent \(extent), length \(length)")
      }
    }
  }

  @Test(
    "STUI-1242: an identity centre guide places like the default in every container",
    arguments: [(2, 1), (4, 1), (4, 3), (3, 1), (3, 2), (5, 2)]
  )
  func identityCentreGuidePlacesLikeTheDefault(extent: Int, length: Int) {
    // `{ $0[.center] }` is the default guide (SwiftUI `alignmentGuide`). For an
    // odd length its integer value is the floor of the exact centre, and the
    // guide keeps that half cell, so it centres by extent like the default.
    let offset = (extent - length) / 2
    for axis: SwiftTUIViews.Axis in [.vertical, .horizontal] {
      for container in CentringContainer.allCases {
        let artifacts = DefaultRenderer().render(
          container.view(axis: axis, extent: extent, length: length, guide: .identity),
          context: .init(identity: testIdentity("Guided"))
        )
        #expect(
          centringMarkerOffsets(in: artifacts.rasterSurface.lines, axis: axis)
            == Array(offset..<(offset + length)),
          "\(container) on the \(axis) axis, extent \(extent), length \(length)")
      }
    }
  }

  @Test(
    "STUI-1242: a centre guide other than the default keeps integer guide arithmetic",
    arguments: [(4, 2), (5, 2), (6, 3)]
  )
  func nonDefaultCentreGuideKeepsGuideArithmetic(extent: Int, length: Int) {
    // The marker's centre guide is its leading or top edge, 0, which is not
    // its centre for these lengths. Every container subtracts guides:
    // extent / 2 - 0.
    let offset = extent / 2
    for axis: SwiftTUIViews.Axis in [.vertical, .horizontal] {
      for container in CentringContainer.allCases {
        let artifacts = DefaultRenderer().render(
          container.view(axis: axis, extent: extent, length: length, guide: .constant(0)),
          context: .init(identity: testIdentity("Constant"))
        )
        #expect(
          centringMarkerOffsets(in: artifacts.rasterSurface.lines, axis: axis)
            == Array(offset..<(offset + length)),
          "\(container) on the \(axis) axis, extent \(extent), length \(length)")
      }
    }
  }

  @Test("STUI-1242: an identity guide on the odd child of an x3s049 pair keeps the shared row")
  func identityCentreGuideOnOddChildPlacesLikeTheDefault() {
    let row = DefaultRenderer().render(
      HStack(alignment: .center, spacing: 1) {
        Text("A").frame(width: 3, height: 2)
        Text("B").alignmentGuide(VerticalAlignment.center) { $0[VerticalAlignment.center] }
      },
      context: .init(identity: testIdentity("Row"))
    )
    #expect(row.rasterSurface.lines == [" A  B", ""])

    let column = DefaultRenderer().render(
      VStack(alignment: .center, spacing: 0) {
        Text("A").frame(width: 2, height: 1)
        Text("B").alignmentGuide(HorizontalAlignment.center) { $0[HorizontalAlignment.center] }
      },
      context: .init(identity: testIdentity("Column"))
    )
    #expect(column.rasterSurface.lines == ["A", "B"])
  }

  @Test("STUI-1242: a default child centres on an explicit guide's line by the one rounding rule")
  func defaultChildCentresOnExplicitLineByTheOneRoundingRule() {
    // The filler's centre guide is its bottom edge, 2. Text "b" is one row, so
    // its exact centre is half a row down; on line 2 its top would be 1.5,
    // and the odd half row falls after it: row 1, in every container.
    let filler = Rectangle().fill(Color.clear).frame(width: 1, height: 2)
      .alignmentGuide(VerticalAlignment.center) { _ in 2 }
    let shapes: [(String, AnyView)] = [
      (
        "HStack",
        AnyView(
          HStack(alignment: .center, spacing: 0) {
            filler
            Text("b")
          })
      ),
      (
        "ZStack",
        AnyView(
          ZStack {
            filler
            Text("b")
          })
      ),
      ("overlay", AnyView(filler.overlay { Text("b") })),
    ]
    for (name, shape) in shapes {
      let lines = DefaultRenderer().render(
        shape.frame(width: 3, height: 4, alignment: .topLeading),
        context: .init(identity: testIdentity("ExplicitLine", name))
      ).rasterSurface.lines
      #expect(lines.firstIndex { $0.contains("b") } == 1, "\(name): \(lines)")
    }
  }

  @Test("STUI-1242: a windowed lazy stack with a guided row centres rows like the eager stack")
  func windowedLazyStackWithGuidedRowCentresLikeEagerStack() throws {
    // Row 197 declares an integer centre guide that leaves the line where the
    // other rows put it. The default "x" rows must keep one column whether or
    // not the guided row is measured, and match the eager stack's column.
    @ViewBuilder
    func row(_ index: Int) -> some View {
      if index == 197 {
        Text("x").alignmentGuide(HorizontalAlignment.center) { _ in 1 }
      } else {
        Text(index.isMultiple(of: 2) ? "abcd" : "x")
      }
    }
    func column(of frame: String) -> Int? {
      for line in frame.split(separator: "\n", omittingEmptySubsequences: false) {
        if let index = line.firstIndex(of: "x") {
          return line.distance(from: line.startIndex, to: index)
        }
      }
      return nil
    }
    let lazy = try StressRuntimeHarness(
      rootIdentity: testIdentity("GuidedWindow", "lazy"),
      size: .init(width: 10, height: 8)
    ) {
      ScrollView {
        LazyVStack(alignment: .center, spacing: 0) {
          ForEach(0..<200, id: \.self) { row($0) }
        }
      }.scrollIndicators(.hidden)
    }
    defer { lazy.shutdown() }
    let top = column(of: lazy.frame)
    _ = try lazy.pressKey(.init(.end))
    try #require(lazy.frame.contains("x"), "\(lazy.frame)")
    let bottom = column(of: lazy.frame)

    let eager = try StressRuntimeHarness(
      rootIdentity: testIdentity("GuidedWindow", "eager"),
      size: .init(width: 10, height: 8)
    ) {
      ScrollView {
        VStack(alignment: .center, spacing: 0) {
          ForEach(0..<200, id: \.self) { row($0) }
        }
      }.scrollIndicators(.hidden)
    }
    defer { eager.shutdown() }
    let eagerColumn = column(of: eager.frame)

    #expect(eagerColumn == 1, "\(eager.frame)")
    #expect(top == eagerColumn, "\(lazy.frame)")
    #expect(bottom == eagerColumn, "\(lazy.frame)")
  }

  @Test("STUI-1212: edge-aligned stacks keep their edge placement")
  func edgeAlignedStacksKeepTheirPlacement() {
    let filler = Rectangle().fill(Color.clear).frame(width: 1, height: 2)
    let top = DefaultRenderer().render(
      HStack(alignment: .top, spacing: 0) {
        filler
        Text("b")
      },
      context: .init(identity: testIdentity("Top")))
    let bottom = DefaultRenderer().render(
      HStack(alignment: .bottom, spacing: 0) {
        filler
        Text("b")
      },
      context: .init(identity: testIdentity("Bottom")))
    #expect(top.rasterSurface.lines == [" b", ""])
    #expect(bottom.rasterSurface.lines == ["", " b"])

    let wide = Rectangle().fill(Color.clear).frame(width: 2, height: 1)
    let leading = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        wide
        Text("b")
      },
      context: .init(identity: testIdentity("Leading")))
    let trailing = DefaultRenderer().render(
      VStack(alignment: .trailing, spacing: 0) {
        wide
        Text("b")
      },
      context: .init(identity: testIdentity("Trailing")))
    #expect(leading.rasterSurface.lines == ["", "b"])
    #expect(trailing.rasterSurface.lines == ["", " b"])
  }

  @Test("ZStack supports arbitrary combined alignment guides")
  func zStackSupportsCombinedAlignmentGuides() {
    let alignment = Alignment(horizontal: .trailing, vertical: .firstTextBaseline)
    let artifacts = DefaultRenderer().render(
      ZStack(alignment: alignment) {
        Text("AAAA").padding(.init(top: 1, leading: 0, bottom: 0, trailing: 0))
        Text("B")
      },
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 4, height: 2))
    #expect(
      artifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 3, y: 1),
      ])
    #expect(artifacts.rasterSurface.lines == ["", "AAAB"])
  }

  @Test("overlay alignment uses the base view's propagated guides")
  func overlayAlignmentUsesPrimaryGuides() {
    let alignment = Alignment(horizontal: .trailing, vertical: .firstTextBaseline)
    let artifacts = DefaultRenderer().render(
      Text("AB")
        .padding(.init(top: 1, leading: 0, bottom: 0, trailing: 0))
        .overlay(alignment: alignment) {
          Text("X")
        },
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 2, height: 2))
    #expect(artifacts.placedTree.children[1].bounds.origin == .init(x: 1, y: 1))
    #expect(artifacts.rasterSurface.lines == ["", "AX"])
  }

  @Test("ZStackLayout mirrors ZStack combined-alignment placement")
  func zStackLayoutMirrorsZStackPlacement() {
    let alignment = Alignment(horizontal: .trailing, vertical: .firstTextBaseline)
    let viewArtifacts = DefaultRenderer().render(
      ZStack(alignment: alignment) {
        Text("AAAA").padding(.init(top: 1, leading: 0, bottom: 0, trailing: 0))
        Text("B")
      },
      context: .init(identity: testIdentity("ViewRoot"))
    )
    let layoutArtifacts = DefaultRenderer().render(
      ZStackLayout(alignment: alignment) {
        Text("AAAA").padding(.init(top: 1, leading: 0, bottom: 0, trailing: 0))
        Text("B")
      },
      context: .init(identity: testIdentity("LayoutRoot"))
    )

    #expect(layoutArtifacts.measuredTree.measuredSize == viewArtifacts.measuredTree.measuredSize)
    #expect(
      layoutArtifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 3, y: 1),
      ])
    #expect(layoutArtifacts.rasterSurface.lines == viewArtifacts.rasterSurface.lines)
  }

  @Test("delegating to HStackLayout preserves flexible main-axis allocation")
  func delegatedHStackLayoutExpandsFlexibleChildren() {
    let reference = DefaultRenderer().render(
      HStack(spacing: 0) {
        Text("A")
        Spacer(minLength: 0)
        Text("B")
      },
      context: .init(identity: testIdentity("Reference")),
      proposal: .init(width: 7, height: 1)
    )
    let artifacts = DefaultRenderer().render(
      LayoutConformanceDelegator(layout: HStackLayout(spacing: 0)) {
        Text("A")
        Spacer(minLength: 0)
        Text("B")
      },
      context: .init(identity: testIdentity("Root")),
      proposal: .init(width: 7, height: 1)
    )

    #expect(artifacts.measuredTree.measuredSize == reference.measuredTree.measuredSize)
    #expect(
      artifacts.placedTree.children.map(\.bounds) == reference.placedTree.children.map(\.bounds))
    #expect(artifacts.rasterSurface.lines == reference.rasterSurface.lines)
  }

  @Test("delegating to VStackLayout preserves flexible main-axis allocation")
  func delegatedVStackLayoutExpandsFlexibleChildren() {
    let reference = DefaultRenderer().render(
      VStack(spacing: 0) {
        Text("A")
        Spacer(minLength: 0)
        Text("B")
      },
      context: .init(identity: testIdentity("Reference")),
      proposal: .init(width: 1, height: 7)
    )
    let artifacts = DefaultRenderer().render(
      LayoutConformanceDelegator(layout: VStackLayout(spacing: 0)) {
        Text("A")
        Spacer(minLength: 0)
        Text("B")
      },
      context: .init(identity: testIdentity("Root")),
      proposal: .init(width: 1, height: 7)
    )

    #expect(artifacts.measuredTree.measuredSize == reference.measuredTree.measuredSize)
    #expect(
      artifacts.placedTree.children.map(\.bounds) == reference.placedTree.children.map(\.bounds))
    #expect(artifacts.rasterSurface.lines == reference.rasterSurface.lines)
  }

  @Test("delegating to HStackLayout preserves unbounded flexible-frame allocation")
  func delegatedHStackLayoutExpandsFlexibleFrames() {
    let reference = DefaultRenderer().render(
      HStack(spacing: 0) {
        Text("A")
        Text("B").frame(maxWidth: .infinity, alignment: .leading)
      },
      context: .init(identity: testIdentity("Reference")),
      proposal: .init(width: 7, height: 1)
    )
    let artifacts = DefaultRenderer().render(
      LayoutConformanceDelegator(layout: HStackLayout(spacing: 0)) {
        Text("A")
        Text("B").frame(maxWidth: .infinity, alignment: .leading)
      },
      context: .init(identity: testIdentity("Root")),
      proposal: .init(width: 7, height: 1)
    )

    #expect(artifacts.measuredTree.measuredSize == reference.measuredTree.measuredSize)
    #expect(
      artifacts.placedTree.children.map(\.bounds) == reference.placedTree.children.map(\.bounds))
    #expect(artifacts.rasterSurface.lines == reference.rasterSurface.lines)
  }

  @Test("delegating to HStackLayout preserves finite-proposal compression")
  func delegatedHStackLayoutCompressesChildren() {
    let reference = DefaultRenderer().render(
      HStack(spacing: 0) {
        Text("ABCDEFG")
        Text("Z")
      },
      context: .init(identity: testIdentity("Reference")),
      proposal: .init(width: 5, height: 1)
    )
    let artifacts = DefaultRenderer().render(
      LayoutConformanceDelegator(layout: HStackLayout(spacing: 0)) {
        Text("ABCDEFG")
        Text("Z")
      },
      context: .init(identity: testIdentity("Root")),
      proposal: .init(width: 5, height: 1)
    )

    #expect(artifacts.measuredTree.measuredSize == reference.measuredTree.measuredSize)
    #expect(
      artifacts.placedTree.children.map(\.bounds) == reference.placedTree.children.map(\.bounds))
    #expect(artifacts.rasterSurface.lines == reference.rasterSurface.lines)
  }

  @Test("delegating to ZStackLayout proposes the available size to children")
  func delegatedZStackLayoutUsesParentProposal() {
    let reference = DefaultRenderer().render(
      ZStack(alignment: .bottomTrailing) {
        Rectangle()
        Text("X")
      },
      context: .init(identity: testIdentity("Reference")),
      proposal: .init(width: 6, height: 3)
    )
    let artifacts = DefaultRenderer().render(
      LayoutConformanceDelegator(layout: ZStackLayout(alignment: .bottomTrailing)) {
        Rectangle()
        Text("X")
      },
      context: .init(identity: testIdentity("Root")),
      proposal: .init(width: 6, height: 3)
    )

    #expect(artifacts.measuredTree.measuredSize == reference.measuredTree.measuredSize)
    #expect(
      artifacts.placedTree.children.map(\.bounds) == reference.placedTree.children.map(\.bounds))
    #expect(artifacts.rasterSurface.lines == reference.rasterSurface.lines)
  }

  @Test("ForEach expands data-driven children with stable explicit identities")
  func forEachExpandsDataDrivenChildren() {
    let rows = [
      PaletteRow(id: "red", label: "Red"),
      PaletteRow(id: "green", label: "Green"),
      PaletteRow(id: "blue", label: "Blue"),
    ]

    let resolved = Resolver().resolve(
      VStack {
        ForEach(rows) { row in
          Text(row.label)
        }
      },
      in: .init(identity: testIdentity("Root"))
    )

    #expect(
      resolved.children.map(\.identity) == [
        testIdentity("Root", "VStack[0]", "ID[\"red\"]"),
        testIdentity("Root", "VStack[0]", "ID[\"green\"]"),
        testIdentity("Root", "VStack[0]", "ID[\"blue\"]"),
      ])
    #expect(
      resolved.children.map(\.drawPayload) == [
        .text("Red"),
        .text("Green"),
        .text("Blue"),
      ])
  }

  @Test("ForEach keeps explicit child identity stable when data reorders")
  func forEachPreservesIdentityAcrossReorder() {
    let original = [
      PaletteRow(id: "red", label: "Red"),
      PaletteRow(id: "green", label: "Green"),
      PaletteRow(id: "blue", label: "Blue"),
    ]
    let reordered = [
      PaletteRow(id: "blue", label: "Blue"),
      PaletteRow(id: "red", label: "Red"),
      PaletteRow(id: "green", label: "Green"),
    ]

    let makeRoot = { (rows: [PaletteRow]) in
      VStack {
        ForEach(rows) { row in
          Text(row.label)
        }
      }
    }

    let originalResolved = Resolver().resolve(
      makeRoot(original), in: .init(identity: testIdentity("Root")))
    let reorderedResolved = Resolver().resolve(
      makeRoot(reordered), in: .init(identity: testIdentity("Root")))

    #expect(
      Set(originalResolved.children.map(\.identity))
        == Set(reorderedResolved.children.map(\.identity)))
    #expect(
      reorderedResolved.children.map(\.identity) == [
        testIdentity("Root", "VStack[0]", "ID[\"blue\"]"),
        testIdentity("Root", "VStack[0]", "ID[\"red\"]"),
        testIdentity("Root", "VStack[0]", "ID[\"green\"]"),
      ])

    let artifacts = DefaultRenderer().render(
      makeRoot(reordered),
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.rasterSurface.lines == ["Blue", " Red", "Green"])
  }

  @Test("AnyLayout preserves child identity while switching layout policy")
  func anyLayoutPreservesIdentityAcrossSwitches() {
    let horizontal = AnyLayout(HStackLayout(spacing: 1))
    let vertical = AnyLayout(VStackLayout(spacing: 1))
    let makeRoot = { (layout: AnyLayout) in
      layout {
        Text("A")
        Text("B")
      }
    }

    let horizontalResolved = Resolver().resolve(
      makeRoot(horizontal), in: .init(identity: testIdentity("Root")))
    let verticalResolved = Resolver().resolve(
      makeRoot(vertical), in: .init(identity: testIdentity("Root")))
    let horizontalArtifacts = DefaultRenderer().render(
      makeRoot(horizontal),
      context: .init(identity: testIdentity("Horizontal"))
    )
    let verticalArtifacts = DefaultRenderer().render(
      makeRoot(vertical),
      context: .init(identity: testIdentity("Vertical"))
    )

    #expect(horizontalResolved.kind == .view(.init("HStackLayout", custom: true)))
    #expect(verticalResolved.kind == .view(.init("VStackLayout", custom: true)))
    #expect(
      horizontalResolved.children.map(\.identity) == [
        testIdentity("Root", "Layout[0]"),
        testIdentity("Root", "Layout[1]"),
      ])
    #expect(
      verticalResolved.children.map(\.identity) == [
        testIdentity("Root", "Layout[0]"),
        testIdentity("Root", "Layout[1]"),
      ])
    #expect(
      horizontalArtifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 2, y: 0),
      ])
    #expect(
      verticalArtifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 0, y: 2),
      ])
  }

  @Test("AnyLayout flattens direct ForEach output into sibling layout subviews")
  func anyLayoutFlattensForEachChildren() {
    let root = AnyLayout(HStackLayout(spacing: 1)) {
      Text("A")
      ForEach(["B", "C"], id: \.self) { value in
        Text(value)
      }
    }

    let resolved = Resolver().resolve(
      root,
      in: .init(identity: testIdentity("Root"))
    )
    let artifacts = DefaultRenderer().render(
      root,
      context: .init(identity: testIdentity("Root"))
    )

    #expect(resolved.kind == .view(.init("HStackLayout", custom: true)))
    #expect(resolved.children.map(resolvedNodeLabelText(from:)) == ["A", "B", "C"])
    #expect(
      artifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 2, y: 0),
        .init(x: 4, y: 0),
      ])
    #expect(artifacts.rasterSurface.lines == ["A B C"])
  }

  @Test("custom Layout reads layout values and places subviews explicitly")
  func customLayoutReadsLayoutValuesAndPlacesSubviews() {
    let artifacts = DefaultRenderer().render(
      GappedRowLayout {
        Text("A").layoutValue(key: GapAfterKey.self, value: 2)
        Text("B")
      },
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.resolvedTree.kind == .view(.init("GappedRowLayout", custom: true)))
    #expect(
      artifacts.resolvedTree.children[0].layoutMetadata.layoutValues == [
        String(reflecting: GapAfterKey.self): "2"
      ])
    #expect(artifacts.measuredTree.measuredSize == .init(width: 4, height: 1))
    #expect(
      artifacts.placedTree.children.map(\.bounds.origin) == [
        .init(x: 0, y: 0),
        .init(x: 3, y: 0),
      ])
    #expect(artifacts.rasterSurface.lines == ["A  B"])
  }

  @Test("custom Layout reuses cache between measurement and placement")
  func customLayoutReusesCacheBetweenMeasurementAndPlacement() {
    // Invocation-economy pins measure the production pass; suppress the
    // layout shadow oracle's sampled re-run (intentional oracle-reduction).
    let probe = SoundnessProbeSuppression()
    defer { probe.restore() }
    let counter = LayoutCacheCounter()

    let artifacts = DefaultRenderer().render(
      CacheTrackingLayout(counter: counter) {
        Text("A")
      },
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 1, height: 1))
    #expect(counter.makeCalls == 1)
    #expect(counter.lastMeasuredCache == 1)
    #expect(counter.lastPlacedCache == 1)
  }

  @Test("custom Layout cache is pass-local across repeated layout passes")
  func customLayoutCacheIsPassLocalAcrossRepeatedLayoutPasses() {
    // Invocation-economy pins measure the production pass; suppress the
    // layout shadow oracle's sampled re-run (intentional oracle-reduction).
    let probe = SoundnessProbeSuppression()
    defer { probe.restore() }
    let counter = LayoutCacheCounter()
    let renderer = DefaultRenderer()
    let rootIdentity = testIdentity("CustomLayoutPassLocalCacheRoot")

    @MainActor
    func root(_ text: String) -> some View {
      CacheTrackingLayout(counter: counter) {
        Text(text)
      }
    }

    _ = renderer.render(
      root("A"),
      context: .init(identity: rootIdentity),
      proposal: .init(width: 12, height: 2)
    )
    #expect(counter.makeCalls == 1)
    #expect(counter.lastMeasuredCache == 1)
    #expect(counter.lastPlacedCache == 1)

    _ = renderer.render(
      root("AB"),
      context: .init(identity: rootIdentity),
      proposal: .init(width: 12, height: 2)
    )

    #expect(counter.makeCalls == 2)
    #expect(counter.lastMeasuredCache == 2)
    #expect(counter.lastPlacedCache == 2)
  }

  @Test("custom Layout cache is recreated after proposal and structure changes")
  func customLayoutCacheIsRecreatedAfterProposalAndStructureChanges() {
    // Invocation-economy pins measure the production pass; suppress the
    // layout shadow oracle's sampled re-run (intentional oracle-reduction).
    let probe = SoundnessProbeSuppression()
    defer { probe.restore() }
    let counter = LayoutCacheCounter()
    let renderer = DefaultRenderer()
    let rootIdentity = testIdentity("CustomLayoutProposalStructureCacheRoot")

    @MainActor
    func root(includeSecond: Bool) -> some View {
      CacheTrackingLayout(counter: counter) {
        Text("A")
        if includeSecond {
          Text("B")
        }
      }
    }

    _ = renderer.render(
      root(includeSecond: false),
      context: .init(identity: rootIdentity),
      proposal: .init(width: 12, height: 2)
    )
    #expect(counter.makeCalls == 1)
    #expect(counter.lastMeasuredCache == 1)
    #expect(counter.lastPlacedCache == 1)

    _ = renderer.render(
      root(includeSecond: false),
      context: .init(identity: rootIdentity),
      proposal: .init(width: 8, height: 2)
    )
    #expect(counter.makeCalls == 2)
    #expect(counter.lastMeasuredCache == 2)
    #expect(counter.lastPlacedCache == 2)

    _ = renderer.render(
      root(includeSecond: true),
      context: .init(identity: rootIdentity),
      proposal: .init(width: 8, height: 2)
    )
    #expect(counter.makeCalls == 3)
    #expect(counter.lastMeasuredCache == 3)
    #expect(counter.lastPlacedCache == 3)
  }

  @Test("custom Layout cache is recreated after binding-driven invalidation")
  func customLayoutCacheIsRecreatedAfterBindingDrivenInvalidation() {
    // Invocation-economy pins measure the production pass; suppress the
    // layout shadow oracle's sampled re-run (intentional oracle-reduction).
    let probe = SoundnessProbeSuppression()
    defer { probe.restore() }
    final class LabelBox {
      var value = "A"
    }

    let counter = LayoutCacheCounter()
    let renderer = DefaultRenderer()
    let rootIdentity = testIdentity("CustomLayoutBindingInvalidationCacheRoot")
    let box = LabelBox()
    let label = Binding(
      get: { box.value },
      set: { box.value = $0 }
    )

    @MainActor
    func root() -> some View {
      CacheTrackingLayout(counter: counter) {
        Text(label.wrappedValue)
      }
    }

    _ = renderer.render(
      root(),
      context: .init(identity: rootIdentity),
      proposal: .init(width: 12, height: 2)
    )
    #expect(counter.makeCalls == 1)
    #expect(counter.lastMeasuredCache == 1)
    #expect(counter.lastPlacedCache == 1)

    box.value = "AB"
    _ = renderer.render(
      root(),
      context: .init(identity: rootIdentity),
      proposal: .init(width: 12, height: 2)
    )
    #expect(counter.makeCalls == 2)
    #expect(counter.lastMeasuredCache == 2)
    #expect(counter.lastPlacedCache == 2)
  }

  @Test("shared AnyLayout instances keep cache scoped to each container")
  func sharedAnyLayoutInstancesKeepCacheScopedPerContainer() {
    // Invocation-economy pins measure the production pass; suppress the
    // layout shadow oracle's sampled re-run (intentional oracle-reduction).
    let probe = SoundnessProbeSuppression()
    defer { probe.restore() }
    let recorder = SharedLayoutCacheRecorder()
    let sharedLayout = AnyLayout(WidthStampingLayout(recorder: recorder))

    _ = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        sharedLayout {
          Text("A")
        }
        sharedLayout {
          Text("BBBB")
        }
      },
      context: .init(identity: testIdentity("Root"))
    )

    #expect(recorder.placedValues == [1, 4])
  }
}

/// The containers that centre a child (STUI-1212). Each centres a marker of
/// `length` cells within `extent` cells on one axis.
private enum CentringContainer: CaseIterable, CustomStringConvertible {
  case frame, overlay, background, zStack, stack, lazyStack

  var description: String {
    switch self {
    case .frame: "frame"
    case .overlay: "overlay"
    case .background: "background"
    case .zStack: "ZStack"
    case .stack: "stack"
    case .lazyStack: "lazy stack"
    }
  }

  @MainActor
  @ViewBuilder
  func view(
    axis: SwiftTUIViews.Axis, extent: Int, length: Int, guide: CentringMarker.Guide
  ) -> some View {
    let marker = CentringMarker(axis: axis, length: length, guide: guide)
    let filler = Rectangle().fill(Color.clear).frame(
      width: axis == .horizontal ? extent : 1, height: axis == .vertical ? extent : 1)
    switch self {
    case .frame:
      marker.frame(
        width: axis == .horizontal ? extent : nil, height: axis == .vertical ? extent : nil)
    case .overlay:
      filler.overlay { marker }
    case .background:
      filler.background { marker }
    case .zStack:
      ZStack {
        filler
        marker
      }
    case .stack:
      if axis == .vertical {
        HStack(alignment: .center, spacing: 0) {
          filler
          marker
        }
      } else {
        VStack(alignment: .center, spacing: 0) {
          filler
          marker
        }
      }
    case .lazyStack:
      if axis == .vertical {
        LazyHStack(alignment: .center, spacing: 0) {
          filler
          marker
        }
      } else {
        LazyVStack(alignment: .center, spacing: 0) {
          filler
          marker
        }
      }
    }
  }
}

/// `length` cells of "b" along `axis`, optionally declaring explicit centre
/// guides: the identity guide `d[.center]`, or a constant.
private struct CentringMarker: View {
  enum Guide {
    case none
    case identity
    case constant(Int)
  }

  let axis: SwiftTUIViews.Axis
  let length: Int
  let guide: Guide

  var body: some View {
    let content = Group {
      if axis == .vertical {
        VStack(spacing: 0) {
          ForEach(0..<length, id: \.self) { _ in Text("b") }
        }
      } else {
        Text(String(repeating: "b", count: length))
      }
    }
    switch guide {
    case .none:
      content
    case .identity:
      content
        .alignmentGuide(HorizontalAlignment.center) { $0[HorizontalAlignment.center] }
        .alignmentGuide(VerticalAlignment.center) { $0[VerticalAlignment.center] }
    case .constant(let value):
      content
        .alignmentGuide(HorizontalAlignment.center) { _ in value }
        .alignmentGuide(VerticalAlignment.center) { _ in value }
    }
  }
}

/// The rows (vertical) or columns (horizontal) the centring marker occupies.
private func centringMarkerOffsets(in lines: [String], axis: SwiftTUIViews.Axis) -> [Int] {
  switch axis {
  case .vertical:
    lines.indices.filter { lines[$0].contains("b") }
  case .horizontal:
    lines.flatMap { line in
      Array(line).enumerated().filter { $0.element == "b" }.map(\.offset)
    }
  }
}

private struct FieldContentProbeStyle: TextFieldStyle {
  @MainActor
  func makeBody(
    configuration: TextFieldStyleConfiguration
  ) -> some View {
    if configuration.displayText.isEmpty {
      Text("")
    } else {
      configuration.fieldContent
        .fixedSize(horizontal: true, vertical: false)
    }
  }
}

private func isAppear(_ operation: LifecycleCommitOperation) -> Bool {
  if case .appear = operation {
    return true
  }
  return false
}

private func isDisappear(_ operation: LifecycleCommitOperation) -> Bool {
  if case .disappear = operation {
    return true
  }
  return false
}

private func isTaskStart(_ operation: LifecycleCommitOperation) -> Bool {
  if case .taskStart = operation {
    return true
  }
  return false
}

private func isTaskCancel(_ operation: LifecycleCommitOperation) -> Bool {
  if case .taskCancel = operation {
    return true
  }
  return false
}

private func expectSurfaceColor(
  _ actual: Color?,
  equals expected: Color,
  tolerance: Double = 0.0001
) {
  guard let actual else {
    Issue.record("expected color \(expected), got nil")
    return
  }
  #expect(abs(actual.red - expected.red) < tolerance)
  #expect(abs(actual.green - expected.green) < tolerance)
  #expect(abs(actual.blue - expected.blue) < tolerance)
  #expect(abs(actual.alpha - expected.alpha) < tolerance)
}

@MainActor
private func renderedFirstCellStyle<Content: View>(
  identity: String,
  @ViewBuilder content: () -> Content
) throws -> ResolvedTextStyle {
  let artifacts = DefaultRenderer().render(
    content(),
    context: .init(identity: testIdentity(identity))
  )
  let cell = try #require(artifacts.rasterSurface.cells.first?.first)
  return try #require(cell.style)
}

extension ResolvedNode {
  fileprivate func descendant(withText text: String) -> ResolvedNode? {
    if drawPayload == .text(text) {
      return self
    }

    for child in children {
      if let match = child.descendant(withText: text) {
        return match
      }
    }

    return nil
  }
}
