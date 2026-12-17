import Observation
@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite("Multiple task modifiers per view node")
struct MultipleTaskModifiersTests {

  @Test("two plain tasks on the same resolved element both register and start")
  func stackedPlainTasks() {
    struct Transparent: View { var body: some View { Text("content") } }

    func check(_ content: some View, sourceLocation: SourceLocation = #_sourceLocation) {
      let (artifacts, lifecycleRegistry, taskRegistry) = render(content.task {}.task {})
      let started = startedDescriptors(artifacts)
      let registrations = taskRegistry.snapshot().values.flatMap { $0 }
      #expect(started.count == 2, sourceLocation: sourceLocation)
      #expect(Set(started.map(\.id)).count == 2, sourceLocation: sourceLocation)
      #expect(registrations.count == 2, sourceLocation: sourceLocation)
      #expect(
        Set(registrations.map(\.descriptor.id)) == Set(started.map(\.id)),
        sourceLocation: sourceLocation)

      let coordinator = LifecycleCoordinator()
      defer { coordinator.shutdown() }
      coordinator.applyCommittedFrame(
        plan: artifacts.commitEffects,
        currentLifecycleRegistry: lifecycleRegistry,
        currentTaskRegistry: taskRegistry)
      #expect(coordinator.activeTaskCount == 2, sourceLocation: sourceLocation)
    }

    check(ScrollViewReader { _ in Text("content") })
    check(GeometryReader { _ in Text("content") })
    check(Group { Text("content") })
    check(Transparent())
    check(Text("content"))
  }

  @Test("both plain tasks on a scroll reader survive refresh and cancel on removal")
  func liveScrollReaderTasks() async throws {
    let model = MultiTaskModel()
    let harness = try RunLoopTestHarness(size: .init(width: 32, height: 8)) {
      if model.visible {
        ScrollViewReader { _ in Text("content") }
          .task { await model.recordTask("first") }
          .task { await model.recordTask("second") }
      } else {
        Text("hidden")
      }
    }
    defer { harness.shutdown() }
    try await waitForEvents(model, count: 2)
    #expect(Set(model.events) == ["start:first", "start:second"])

    // Re-evaluate while the content identity still points at the enclosing
    // node from the first frame, then remove the whole chain.
    try harness.render()
    model.visible = false
    try harness.render()
    try await waitForEvents(model, count: 4)
    #expect(Set(model.events.suffix(2)) == ["cancel:first", "cancel:second"])
  }

  @Test("changing both task IDs on a flattened element replaces both runs")
  func replaceStackedTasks() async throws {
    func check(_ content: some View) async throws {
      let model = MultiTaskModel()
      let harness = try RunLoopTestHarness(size: .init(width: 32, height: 8)) {
        if model.visible {
          let generation = model.generation
          content
            .task(id: generation) { await model.recordTask("first:\(generation)") }
            .task(id: generation) { await model.recordTask("second:\(generation)") }
        } else {
          Text("hidden")
        }
      }
      defer { harness.shutdown() }
      try await waitForEvents(model, count: 2)
      #expect(Set(model.events) == ["start:first:0", "start:second:0"])
      model.generation = 1
      try harness.render()
      try await waitForEvents(model, count: 6)
      #expect(
        Set(model.events.suffix(4)) == [
          "cancel:first:0", "cancel:second:0", "start:first:1", "start:second:1",
        ])
      model.visible = false
      try harness.render()
      try await waitForEvents(model, count: 8)
      #expect(Set(model.events.suffix(2)) == ["cancel:first:1", "cancel:second:1"])
    }
    try await check(ScrollViewReader { _ in Text("content") })
    try await check(Group { Text("content") })
  }

  @Test("stopping a progress bar's animation leaves its task modifiers running")
  func progressAnimationDoesNotRenumberTasks() {
    let renderer = DefaultRenderer()
    let registry = TaskRegistry()
    let context = ResolveContext(
      identity: testIdentity("ProgressTasks"), draftTaskRegistry: registry,
      applyEnvironmentValues: true)
    func frame(reduced: Bool) -> RenderResult {
      renderer.render(
        ProgressView().task {}.task {}.environment(
          \.accessibilityPreferences.reduceMotion, reduced),
        context: context)
    }

    let initial = startedDescriptors(frame(reduced: false))
    #expect(initial.count == 3)
    let modifiers = initial.filter { $0.owner != nil }
    #expect(modifiers.count == 2)
    #expect(startedDescriptors(frame(reduced: true)).isEmpty)
    let remaining = registry.snapshot().values.flatMap { $0 }.map(\.descriptor.id)
    #expect(Set(remaining) == Set(modifiers.map(\.id)))
  }

  @Test("id-less tasks on collapsed composite owners remain distinct across frames")
  func collapsedIdlessTasks() {
    struct Inner: View { var body: some View { Text("tasks").task {} } }
    let renderer = DefaultRenderer()
    let registry = TaskRegistry()
    let context = ResolveContext(
      identity: testIdentity("CollapsedTasks"), draftTaskRegistry: registry,
      applyEnvironmentValues: true)
    let first = renderer.render(Inner().task {}, context: context)
    #expect(startedDescriptors(first).count == 2)
    #expect(Set(startedDescriptors(first).map(\.id)).count == 2)
    let second = renderer.render(Inner().task {}, context: context)
    #expect(startedDescriptors(second).isEmpty)
    #expect(registry.snapshot().values.flatMap { $0 }.count == 2)
  }

  @Test(
    "both public task modifiers run, replace independently, and cancel on removal",
    .timeLimit(.minutes(1)))
  func liveReplacementAndRemoval() async throws {
    let model = MultiTaskModel()
    let identity = testIdentity("LiveMultipleTasks")
    let loop = RunLoop(
      rootIdentity: identity,
      host: FrameRecordingTerminalHost(surfaceSize: .init(width: 30, height: 8)),
      terminalInputReader: MultiTaskInput(), signalReader: ImmediateFinishSignalReader(),
      scheduler: FrameScheduler(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [identity]),
      focusTracker: FocusTracker(invalidationIdentities: [identity]),
      environmentValues: .init(), proposal: .init(width: 30, height: 8),
      viewBuilder: { _, _ in MultiTaskRoot(model: model) })
    defer { loop.lifecycleCoordinator.shutdown() }
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [identity])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    try render()
    #expect(loop.lifecycleCoordinator.activeTaskCount == 2)
    #expect(loop.lifecycleCoordinator.taskStartSkipCount == 0)
    #expect(loop.lifecycleCoordinator.taskStartSupersededCount == 0)
    try await waitForEvents(model, count: 2)
    #expect(Set(model.events) == ["start:first:0", "start:second"])
    #expect(loop.lifecycleCoordinator.activeTaskCount == 2)

    model.generation = 1
    try render()
    try await waitForEvents(model, count: 4)
    #expect(Set(model.events.suffix(2)) == ["cancel:first:0", "start:first:1"])
    #expect(loop.lifecycleCoordinator.activeTaskCount == 2)

    model.visible = false
    try render()
    try await waitForEvents(model, count: 6)
    #expect(Set(model.events.suffix(2)) == ["cancel:first:1", "cancel:second"])
    #expect(loop.lifecycleCoordinator.activeTaskCount == 0)
  }

  private func waitForEvents(_ model: MultiTaskModel, count: Int) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while model.events.count < count && ContinuousClock.now < deadline {
      await Task.yield()
    }
    try #require(model.events.count == count, "Observed task events: \(model.events)")
  }

  private func render(_ view: some View) -> (
    artifacts: RenderResult,
    lifecycleRegistry: LifecycleRegistry,
    taskRegistry: TaskRegistry
  ) {
    let lifecycleRegistry = LifecycleRegistry()
    let taskRegistry = TaskRegistry()
    let artifacts = DefaultRenderer().render(
      view,
      context: .init(
        identity: testIdentity("Root"),
        draftLifecycleRegistry: lifecycleRegistry,
        draftTaskRegistry: taskRegistry,
        applyEnvironmentValues: true
      )
    )
    return (artifacts, lifecycleRegistry, taskRegistry)
  }

  private func startedDescriptors(_ artifacts: RenderResult) -> [TaskDescriptor] {
    artifacts.commitEffects.lifecycle.compactMap { entry in
      if case .taskStart(let descriptor) = entry.operation {
        return descriptor
      }
      return nil
    }
  }

  @Test("two .task(id:) modifiers on one node each register with a distinct descriptor")
  func twoTasksOnOneNodeRegisterDistinctly() {
    let (artifacts, _, taskRegistry) = render(
      Text("Two tasks")
        .task(id: 1) {}
        .task(id: "a") {}
    )

    let started = startedDescriptors(artifacts)
    #expect(started.count == 2)
    #expect(Set(started.map(\.id)).count == 2)
    for descriptor in started {
      #expect(
        taskRegistry.registration(for: testIdentity("Root"), descriptor: descriptor) != nil)
    }
  }

  @Test("both tasks on one node start in the runner")
  func bothTasksStartInRunner() {
    let (artifacts, lifecycleRegistry, taskRegistry) = render(
      Text("Two tasks")
        .task(id: 1) {}
        .task(id: "a") {}
    )

    let coordinator = LifecycleCoordinator()
    coordinator.applyCommittedFrame(
      plan: artifacts.commitEffects,
      currentLifecycleRegistry: lifecycleRegistry,
      currentTaskRegistry: taskRegistry
    )

    #expect(coordinator.activeTaskCount == 2)
  }

  @Test("a non-id .task and a .task(id:) coexist on one node")
  func nonIDAndIDTaskCoexist() {
    let (artifacts, _, _) = render(
      Text("Mixed tasks")
        .task {}
        .task(id: 7) {}
    )

    #expect(startedDescriptors(artifacts).count == 2)
  }

  @Test("a single .task carries a stable site token and authored priority")
  func singleTaskKeepsHistoricalDescriptorID() {
    let (artifacts, _, _) = render(
      Text("One task").task(priority: .userInitiated) {}
    )

    let descriptors = startedDescriptors(artifacts)
    #expect(descriptors.count == 1)
    #expect(descriptors.first?.owner == testIdentity("Root"))
    #expect(descriptors.first?.priority == .userInitiated)
  }
}

@MainActor
@Observable
private final class MultiTaskModel {
  var generation = 0
  var visible = true
  var events: [String] = []

  func recordTask(_ name: String) async {
    events.append("start:\(name)")
    await suspendUntilCancelled()
    events.append("cancel:\(name)")
  }
}

private struct MultiTaskRoot: View {
  let model: MultiTaskModel

  var body: some View {
    if model.visible {
      let generation = model.generation
      Text("Two tasks")
        .task(id: generation) {
          model.events.append("start:first:\(generation)")
          await suspendUntilCancelled()
          model.events.append("cancel:first:\(generation)")
        }
        .task(id: "second") {
          model.events.append("start:second")
          await suspendUntilCancelled()
          model.events.append("cancel:second")
        }
    } else {
      Text("Removed")
    }
  }
}

private final class MultiTaskInput: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> { AsyncStream { $0.finish() } }
}
