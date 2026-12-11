@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite("Event pump burst handling")
struct EventPumpBurstTests {
  @Test("a large queued signal burst retains order and arrival accounting")
  func signalBurstPreservesOrder() throws {
    let buffer = EventPumpBuffer()
    for index in 0..<10_000 {
      #expect(buffer.enqueue(.signal(.other("signal-\(index)"))))
    }
    for index in 0..<10_000 {
      let batch = buffer.drain()
      #expect(batch.count == 1)
      let event = try #require(batch.first)
      guard case .signal(let name) = event.payload else {
        Issue.record("expected a queued signal")
        return
      }
      #expect(name == .other("signal-\(index)"))
      #expect(event.arrival?.id == UInt64(index))
      #expect(event.arrival?.count == 1)
    }
    #expect(!buffer.hasPendingEvents())
    #expect(buffer.drain().isEmpty)
  }

  @Test("alternating pointer kinds preserve one batch and every arrival")
  func alternatingPointerBurstPreservesArrivals() {
    let buffer = EventPumpBuffer()
    for index in 0..<2_000 {
      let event: MouseEvent = .init(
        kind: index.isMultiple(of: 2) ? .moved : .scrolled(deltaX: 0, deltaY: 1),
        location: .init(x: 2, y: 3)
      )
      #expect(buffer.enqueue(.input(.mouse(event))) == (index == 0))
    }
    let batch = buffer.drain()
    #expect(batch.count == 2_000)
    #expect(batch.compactMap(\.arrival?.id) == (0..<2_000).map(UInt64.init))
    #expect(batch.reduce(0) { $0 + ($1.arrival?.count ?? 0) } == 2_000)
    #expect(!buffer.hasPendingEvents())
  }

  @Test("the buffer reports its depth and oldest pending arrival for the ingress columns")
  func bufferReportsDepthAndOldestArrival() throws {
    let clock = VirtualFrameClock(MonotonicInstant(offset: .seconds(5)))
    let buffer = EventPumpBuffer(clock: { MainActor.assumeIsolated { clock.now } })
    #expect(buffer.pendingBatchCount() == 0)
    #expect(buffer.oldestPendingArrival() == nil)

    let first = clock.now
    #expect(buffer.enqueue(.input(.key(.character("a")))))
    clock.advance(by: .milliseconds(7))
    #expect(buffer.enqueue(.input(.key(.character("b")))))
    // Coalescible motion joins a batch of its own after the keys.
    clock.advance(by: .milliseconds(1))
    #expect(buffer.enqueue(.input(.mouse(.init(kind: .moved, location: .init(x: 1, y: 1))))))
    clock.advance(by: .milliseconds(1))
    #expect(!buffer.enqueue(.input(.mouse(.init(kind: .moved, location: .init(x: 2, y: 1))))))

    #expect(buffer.pendingBatchCount() == 3)
    #expect(buffer.oldestPendingArrival() == first)
    _ = buffer.drain()
    #expect(buffer.pendingBatchCount() == 2)
    #expect(buffer.oldestPendingArrival() == first.advanced(by: .milliseconds(7)))
    _ = buffer.drain()
    _ = buffer.drain()
    #expect(buffer.pendingBatchCount() == 0)
    #expect(buffer.oldestPendingArrival() == nil)
  }

  @Test("scheduler bursts retain bounded wake tokens while preserving pending work")
  func schedulerBurstCoalescesWakeTokens() async {
    let root = testIdentity("WakeBurst")
    let scheduler = FrameScheduler()
    let input = InjectedTerminalInputReader()
    let runLoop = RunLoop(
      rootIdentity: root,
      presentationSurface: RecordingPresentationSurface(surfaceSize: .init(width: 20, height: 4)),
      terminalInputReader: input,
      scheduler: scheduler,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [root]),
      focusTracker: FocusTracker(invalidationIdentities: [root]),
      viewBuilder: { _, _ in Text("Root") }
    )
    let pump = runLoop.makeEventPump()
    defer { pump.cancel() }
    for _ in 0..<10_000 { scheduler.requestInvalidation(of: [root]) }
    input.finish()
    var wakeCount = 0
    for await _ in pump.stream { wakeCount += 1 }
    // Input-end may arrive after the first wake is consumed. The 10,000
    // scheduler notifications represent only one pending unit of work.
    #expect(wakeCount <= 2)
    #expect(wakeCount > 0)
    #expect(scheduler.pendingInvalidatedIdentities == [root])
    #expect(pump.hasPendingEvents())
    let events = pump.drainEvents()
    #expect(events.count == 1)
    if case .inputEnded? = events.first?.payload {
    } else {
      Issue.record("input termination was lost while coalescing wakes")
    }
  }
}
