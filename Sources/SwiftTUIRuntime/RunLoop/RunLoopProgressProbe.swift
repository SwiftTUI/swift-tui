import SwiftTUICore

@_spi(Testing) public struct RunLoopProgressEvent: Equatable, Sendable {
  @_spi(Testing) public enum Kind: String, Equatable, Sendable {
    case frameIntent = "frame_intent"
    case frameAcquired = "frame_acquired"
    case frameSkipped = "frame_skipped"
    case frameCommitted = "frame_committed"
    case eventDrain = "event_drain"
    /// A drain pass of a frame driver ended. It is recorded at the end of
    /// every pass, including one that stopped at its acquisition limit, for
    /// pending input or at its work budget, with a frame still ready. It does
    /// not say that the run loop is idle; ``runLoopIdle`` does.
    case drainPassEnded = "drain_pass_ended"
    /// The run loop is about to wait with nothing to do: no event is queued,
    /// no termination request is pending, no frame is ready and no wake is
    /// armed. Only an input, a signal or a new request to the scheduler wakes
    /// it. A session records it; a frame driver that a test calls directly
    /// does not.
    case runLoopIdle = "run_loop_idle"
    /// The pre-start cancel budget is exhausted: this queued frame tail is
    /// not cancellable and will run to its commit-or-drop decision (the
    /// forward-progress bound for the tab-leave livelock, report
    /// 2026-07-05-001).
    case preStartCancelBoundHeld = "pre_start_cancel_bound_held"
  }

  @_spi(Testing) public var sequence: UInt64
  @_spi(Testing) public var kind: Kind
  @_spi(Testing) public var frameNumber: Int
  @_spi(Testing) public var desiredGeneration: UInt64?
  @_spi(Testing) public var renderGeneration: UInt64?
  @_spi(Testing) public var tailJobState: String?
  @_spi(Testing) public var eventCount: Int?
  @_spi(Testing) public var coalescedEventBatches: Int?

  @_spi(Testing) public init(
    sequence: UInt64,
    kind: Kind,
    frameNumber: Int,
    desiredGeneration: UInt64? = nil,
    renderGeneration: UInt64? = nil,
    tailJobState: String? = nil,
    eventCount: Int? = nil,
    coalescedEventBatches: Int? = nil
  ) {
    self.sequence = sequence
    self.kind = kind
    self.frameNumber = frameNumber
    self.desiredGeneration = desiredGeneration
    self.renderGeneration = renderGeneration
    self.tailJobState = tailJobState
    self.eventCount = eventCount
    self.coalescedEventBatches = coalescedEventBatches
  }
}

/// Run-loop **quiescence/await** primitive. Tests synchronize poll-free on
/// run-loop progress through `idle()`/`frameCommitted(where:)`/`event(where:)`,
/// without linking a profiling product. `idle()` waits for the run loop to
/// have nothing to do (``RunLoopProgressEvent/Kind/runLoopIdle``), not for
/// the end of a drain pass. The retained `recordedEvents` is
/// load-bearing here: it lets an `await` resolve against an event that already
/// fired before the await was registered.
///
/// The *perf* event log is a separate concern: the runtime forwards every
/// recorded event to the ``RunLoopProgressObserver`` installed in
/// ``ProfilingRegistry`` (the profiling product's event log).
@_spi(Testing) @MainActor public final class RunLoopProgressProbe {
  private struct Waiter {
    var predicate: @MainActor (RunLoopProgressEvent) -> Bool
    var continuation: CheckedContinuation<RunLoopProgressEvent, Never>
  }

  private var nextSequence: UInt64 = 0
  private var recordedEvents: [RunLoopProgressEvent] = []
  private var waiters: [Waiter] = []

  @_spi(Testing) public init() {}

  @_spi(Testing) public var events: [RunLoopProgressEvent] {
    recordedEvents
  }

  @_spi(Testing) public func frameCommitted(
    where predicate: @escaping @MainActor (RunLoopProgressEvent) -> Bool = { _ in true }
  ) async -> RunLoopProgressEvent {
    await event { event in
      event.kind == .frameCommitted && predicate(event)
    }
  }

  @_spi(Testing) public func idle() async -> RunLoopProgressEvent {
    await event { event in
      event.kind == .runLoopIdle
    }
  }

  @_spi(Testing) public func event(
    where predicate: @escaping @MainActor (RunLoopProgressEvent) -> Bool
  ) async -> RunLoopProgressEvent {
    if let event = recordedEvents.first(where: predicate) {
      return event
    }

    return await withCheckedContinuation { continuation in
      waiters.append(
        Waiter(
          predicate: predicate,
          continuation: continuation
        )
      )
    }
  }

  package func record(
    _ kind: RunLoopProgressEvent.Kind,
    frameNumber: Int,
    desiredGeneration: RenderIntentOrdinal? = nil,
    renderGeneration: RenderGeneration? = nil,
    ending: FrameEnding? = nil,
    eventCount: Int? = nil,
    coalescedEventBatches: Int? = nil
  ) {
    let event = RunLoopProgressEvent(
      sequence: nextSequence,
      kind: kind,
      frameNumber: frameNumber,
      desiredGeneration: desiredGeneration?.rawValue,
      renderGeneration: renderGeneration?.rawValue,
      tailJobState: ending?.tailJobStateColumn,
      eventCount: eventCount,
      coalescedEventBatches: coalescedEventBatches
    )
    nextSequence &+= 1
    recordedEvents.append(event)

    var resumedWaiters: [CheckedContinuation<RunLoopProgressEvent, Never>] = []
    waiters.removeAll { waiter in
      guard waiter.predicate(event) else {
        return false
      }
      resumedWaiters.append(waiter.continuation)
      return true
    }

    for continuation in resumedWaiters {
      continuation.resume(returning: event)
    }

    // Forward to the profiling product's event log, if one is installed.
    ProfilingRegistry.shared.progressObserver?.record(event)
  }
}
