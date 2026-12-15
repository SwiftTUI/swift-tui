import SwiftTUICore
import SwiftTUIViews

// The steps of one interactive session's event loop. `RunLoop.swift` owns the
// session's setup and teardown and calls these in order; each step that can end
// the session returns the session's result, and `nil` to carry on.

extension RunLoop {
  /// What a session's event-loop steps share: the pump they read events from
  /// and the count of frames the session has acquired and finished.
  @MainActor
  struct EventLoopSession {
    let eventPump: EventPump
    /// Frames the session acquired and finished. Each one was presented, or it
    /// was elided because nothing that changed was on the screen. A frame whose
    /// acquisition was skipped is not counted: its tail was cancelled or
    /// dropped, and its work goes to a later frame.
    ///
    /// `RunLoopResult.acquiredFrames` reports this count.
    var acquiredFrames = 0
  }

  func sessionResult(
    of session: EventLoopSession,
    exitReason: RunLoopExitReason
  ) -> RunLoopResult<State> {
    RunLoopResult(
      finalState: sceneStateStore.state,
      acquiredFrames: session.acquiredFrames,
      exitReason: exitReason
    )
  }

  /// Presents pending frames under the drain policy for startup or exit.
  func presentFrames(
    in session: inout EventLoopSession,
    eventPump: EventPump?,
    drainPolicy: FrameDrainPolicy
  ) async throws {
    _ = try await renderPendingFramesAsync(
      acquiredFrames: &session.acquiredFrames, eventPump: eventPump, drainPolicy: drainPolicy)
  }

  /// Ends the session for a programmatic termination request.
  ///
  /// Startup callbacks and off-turn tasks can request termination without
  /// invalidating the tree. Their external wake still owes a present,
  /// including any state written by the termination handler and its final
  /// callbacks.
  func finishProgrammaticTermination(
    _ exitReason: RunLoopExitReason,
    in session: inout EventLoopSession
  ) async throws -> RunLoopResult<State> {
    lifecycleCoordinator.cancelTasksForShutdown()
    try await presentFrames(
      in: &session, eventPump: session.eventPump,
      drainPolicy: FrameDrainPolicy(exitReason: exitReason))
    return RunLoopResult(
      finalState: sceneStateStore.state,
      acquiredFrames: session.acquiredFrames,
      exitReason: consumeProgrammaticTerminationRequest() ?? exitReason
    )
  }

  /// Pulls the input that arrived during startup, so the first wake serves it
  /// before unrelated producer work can start another drain pass. With no
  /// input waiting, presents any frame startup left pending instead. Returns
  /// the session's result when that present ended the session.
  func pullStartupInput(
    in session: inout EventLoopSession
  ) async throws -> RunLoopResult<State>? {
    let eventPump = session.eventPump
    _ = eventPump.pullInput()
    guard !eventPump.hasPendingEvents(), scheduler.hasPendingFrame(at: .now()) else {
      return nil
    }
    if let exitReason = try await renderPendingFramesAsync(
      acquiredFrames: &session.acquiredFrames,
      eventPump: eventPump
    ) {
      return sessionResult(of: session, exitReason: exitReason)
    }
    requestNextWake(using: eventPump, acquiredFrames: session.acquiredFrames)
    return nil
  }

  /// Services one wake of the event stream: a termination request, then the
  /// drained events, then the frames they left pending. Returns the session's
  /// result when the wake ended the session.
  func serviceWake(
    in session: inout EventLoopSession
  ) async throws -> RunLoopResult<State>? {
    let eventPump = session.eventPump
    if let exitReason = consumeProgrammaticTerminationRequest() {
      return try await finishProgrammaticTermination(exitReason, in: &session)
    }
    let pendingEvents = await drainPendingEvents(from: eventPump)
    guard !pendingEvents.isEmpty else {
      if scheduler.hasPendingFrame(at: .now()) {
        if let exitReason = try await renderPendingFramesAsync(
          acquiredFrames: &session.acquiredFrames,
          eventPump: eventPump
        ) {
          return sessionResult(of: session, exitReason: exitReason)
        }
      }
      requestNextWake(using: eventPump, acquiredFrames: session.acquiredFrames)
      return nil
    }
    let renderEventDrain = drainPendingRenderEvents(
      from: eventPump,
      initialEvents: pendingEvents
    )
    progressProbe?.record(
      .eventDrain,
      frameNumber: session.acquiredFrames + 1,
      eventCount: renderEventDrain.events.count,
      coalescedEventBatches: renderEventDrain.coalescedEventBatches
    )
    pendingCoalescedEventBatches += renderEventDrain.coalescedEventBatches

    if let result = try await handleEvents(renderEventDrain.events, in: &session) {
      return result
    }
    if let exitReason = try await renderPendingFramesAsync(
      acquiredFrames: &session.acquiredFrames,
      eventPump: eventPump
    ) {
      return sessionResult(of: session, exitReason: exitReason)
    }
    requestNextWake(using: eventPump, acquiredFrames: session.acquiredFrames)
    return nil
  }

  /// Dispatches one drained batch of events in order. Returns the session's
  /// result when an event ended the session, after presenting what that exit
  /// still owes.
  private func handleEvents(
    _ events: [RuntimeEvent],
    in session: inout EventLoopSession
  ) async throws -> RunLoopResult<State>? {
    let eventPump = session.eventPump
    var handledNonExitEvent = false
    for event in events {
      let owedPresent = handledNonExitEvent || hasUnpresentedInput
      let hadReadyFrameBeforeEvent = scheduler.hasPendingFrame(at: .now())
      guard let exitReason = handle(event) else {
        handledNonExitEvent = true
        continue
      }
      let effectiveExit: RunLoopExitReason
      switch resolveExit(for: exitReason) {
      case .cancelled:
        handledNonExitEvent = true
        continue
      case .proceed(let reason):
        effectiveExit = reason
      }
      if shouldFlushOnExit(
        effectiveExit, owedPresent: owedPresent,
        hadReadyFrame: hadReadyFrameBeforeEvent)
      {
        // Cooperative exits present the final input and its synchronous
        // UI follow-ups, without draining unrelated producer writes.
        // Skipped acquisitions still retry within the normal count cap.
        // Signals retain the stricter single-acquisition flush.
        if let flushedExitReason = try await renderPendingFramesAsync(
          acquiredFrames: &session.acquiredFrames,
          eventPump: eventPump,
          drainPolicy: FrameDrainPolicy(exitReason: effectiveExit)
        ) {
          return sessionResult(of: session, exitReason: flushedExitReason)
        }
      }
      return RunLoopResult(
        finalState: sceneStateStore.state,
        acquiredFrames: session.acquiredFrames,
        exitReason: consumeProgrammaticTerminationRequest() ?? effectiveExit
      )
    }
    return nil
  }
}
