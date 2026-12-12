@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
struct StateMutationDuringViewUpdateTests {
  @Test(arguments: [false, true])
  func graphlessSeedWarnsOnlyDuringViewUpdates(throughBinding: Bool) {
    let pending = ImperativeRuntimeIssueQueue.drain()
    defer { ImperativeRuntimeIssueQueue.requeue(pending) }

    let state = State(initialValue: 0)
    let binding = state.projectedValue
    func write(_ value: Int) {
      if throughBinding {
        binding.wrappedValue = value
      } else {
        state.wrappedValue = value
      }
    }
    ViewUpdateGuard.withViewUpdate { write(1) }
    #expect(state.wrappedValue == 1)
    #expect(
      ImperativeRuntimeIssueQueue.drain().map(\.typedCode) == [.State.mutationDuringViewUpdate])
    write(2)
    #expect(state.wrappedValue == 2)
    #expect(ImperativeRuntimeIssueQueue.pending.isEmpty)
  }

  @Test(arguments: [false, true])
  func bodyWriteAppliesOnceAndLetsTheSchedulerIdle(throughBinding: Bool) throws {
    let root = testIdentity("BodyWrite")
    let surface = FrameRecordingTerminalHost(surfaceSize: .init(width: 20, height: 2))
    let loop = RunLoop(
      rootIdentity: root, host: surface,
      terminalInputReader: InjectedTerminalInputReader(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [root]),
      focusTracker: FocusTracker(invalidationIdentities: [root])
    ) { _, _ in BodyWritesCounter(throughBinding: throughBinding) }
    var issues: [RuntimeIssue] = []
    loop.runtimeIssueSink = RuntimeIssueSink { issues.append($0) }

    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(surface.frames.last?.contains("count 1") == true)
    #expect(frames == 1)
    #expect(loop.scheduler.nextWakeInstant(after: .now()) == nil)
    #expect(
      issues.filter { $0.code == "state.mutationDuringViewUpdate" }.map(\.severity) == [.warning])
  }

  @Test func eachStateThatABodyWritesIsItsOwnIssue() throws {
    let root = testIdentity("BodyWritesTwo")
    let loop = RunLoop(
      rootIdentity: root,
      host: FrameRecordingTerminalHost(surfaceSize: .init(width: 20, height: 2)),
      terminalInputReader: InjectedTerminalInputReader(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [root]),
      focusTracker: FocusTracker(invalidationIdentities: [root])
    ) { _, _ in BodyWritesTwoStates() }
    var issues: [RuntimeIssue] = []
    loop.runtimeIssueSink = RuntimeIssueSink { issues.append($0) }

    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let writes = issues.filter { $0.typedCode == .State.mutationDuringViewUpdate }
    #expect(writes.count == 2)
    #expect(Set(writes.map(\.reason)).count == 2)
    #expect(writes.allSatisfy { $0.viewType?.hasSuffix("BodyWritesTwoStates") == true })
  }
}

private struct BodyWritesTwoStates: View {
  @State private var first = 0
  @State private var second = 0

  var body: some View {
    first += 1
    second += 1
    return Text("\(first) \(second)")
  }
}

private struct BodyWritesCounter: View {
  let throughBinding: Bool
  @State private var count = 0

  var body: some View {
    if throughBinding {
      $count.wrappedValue += 1
    } else {
      count += 1
    }
    return Text("count \(count)")
  }
}
