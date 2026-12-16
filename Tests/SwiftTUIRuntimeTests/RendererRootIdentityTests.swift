import SwiftTUICore
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@testable import SwiftTUIRuntime

@MainActor
@Suite
struct RendererRootIdentityTests {
  @Test(
    "Replacing a conditional branch delivers its last committed disappearance once",
    arguments: [false, true], [false, true])
  func conditionalRemoval(wrapped: Bool, refresh: Bool) throws {
    var visible = true
    var generation = 0
    var departures: [Int] = []

    @ViewBuilder
    func branch() -> some View {
      if visible {
        Text("present").onDisappear { [generation] in departures.append(generation) }
      } else {
        Text("gone")
      }
    }

    func check(_ harness: RunLoopTestHarness<some View>) throws {
      defer { harness.shutdown() }
      #expect(harness.lines.contains { $0.contains("present") })
      #expect(departures.isEmpty)
      if refresh {
        generation += 1
        try harness.render()
        #expect(departures.isEmpty)
      }
      visible = false
      try harness.render()
      #expect(harness.lines.contains { $0.contains("gone") })
      #expect(departures == [generation])
      try harness.render()
      #expect(departures == [generation])
      harness.shutdown()
      #expect(departures == [generation])
    }

    let size = CellSize(width: 32, height: 8)
    if wrapped {
      try check(RunLoopTestHarness(size: size) { VStack { branch() } })
    } else {
      try check(RunLoopTestHarness(size: size) { branch() })
    }
  }

  @Test("A root switch retires the old graph and mounts fresh state", arguments: [false, true])
  func rootSwitch(sharedID: Bool) async throws {
    @ViewBuilder
    func seed(_ value: Int) -> some View {
      if sharedID {
        RootSeed(value).id("shared")
      } else {
        RootSeed(value)
      }
    }

    let renderer = DefaultRenderer()
    let proposal = ProposedSize(width: 24, height: 3)
    let first = ResolveContext(identity: testIdentity("First"))
    let second = ResolveContext(identity: testIdentity("Second"))

    let initial = renderer.render(seed(1), context: first, proposal: proposal)
    let oldLeaf = try #require(
      initial.commitEffects.lifecycle.first {
        if case .appear = $0.operation { return true }
        return false
      }?.identity)
    let same = renderer.render(seed(2), context: first, proposal: proposal)
    #expect(same.rasterSurface.lines.contains { $0.contains("seed 1") })

    let draft = renderer.prepareFrameHeadForCancellationTesting(
      seed(3), context: second, proposal: proposal)
    renderer.abortPreparedFrameHeadForCancellationTesting(draft)
    let restored = renderer.render(seed(2), context: first, proposal: proposal)
    #expect(restored.rasterSurface.lines.contains { $0.contains("seed 1") })
    #expect(renderer.viewGraph.debugTeardownCoherenceViolation() == nil)

    let switched = await renderer.renderAsync(seed(3), context: second, proposal: proposal)
    #expect(switched.rasterSurface.lines.contains { $0.contains("seed 3") })
    #expect(
      switched.commitEffects.lifecycle.contains {
        guard $0.identity == oldLeaf, case .disappear = $0.operation else { return false }
        return true
      })
    #expect(renderer.viewGraph.debugTeardownCoherenceViolation() == nil)

    let returning = renderer.render(seed(4), context: first, proposal: proposal)
    #expect(returning.rasterSurface.lines.contains { $0.contains("seed 4") })
    #expect(renderer.viewGraph.debugTeardownCoherenceViolation() == nil)
  }
}

private struct RootSeed: View {
  @State private var seed: Int

  init(_ seed: Int) {
    _seed = State(initialValue: seed)
  }

  var body: some View {
    VStack {
      Text("seed \(seed)").onAppear {}.onDisappear {}
    }
  }
}
