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
    #if os(Android)
      let directPumpState: AndroidDirectRunLoopPumpState<EventPump>
    #endif

    /// Reconciles the session's frame count with the frames Android's
    /// `directWake` committed. A no-op on every other host.
    ///
    /// `directWake` renders while the run loop's task is suspended and counts
    /// its frames in the pump state. Sync the loop's own count with it on both
    /// sides of each point where `directWake` can run (the wait for the next
    /// event and the yields in `drainPendingEvents`), so neither side's frames
    /// are lost.
    mutating func syncDirectPumpFrames() {
      #if os(Android)
        directPumpState.sync(loopFrames: &acquiredFrames)
      #endif
    }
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

  /// Presents the pending frames under `drainPolicy`, whatever exit reason
  /// the drain reports. This is the entry that picks a frame driver: Android's
  /// synchronous render mode presents on the caller's turn with
  /// `renderPendingFramesSync`; every other configuration takes
  /// `renderPendingFramesAsync`.
  func presentFrames(
    in session: inout EventLoopSession,
    eventPump: EventPump?,
    drainPolicy: FrameDrainPolicy
  ) async throws {
    #if os(Android)
      if renderMode == .sync {
        try renderPendingFramesSync(
          acquiredFrames: &session.acquiredFrames, eventPump: eventPump,
          drainPolicy: drainPolicy)
        return
      }
    #endif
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
    #if os(Android)
      if let error = session.directPumpState.error {
        throw error
      }
      if let exitReason = session.directPumpState.exitReason {
        return RunLoopResult(
          finalState: sceneStateStore.state,
          acquiredFrames: session.directPumpState.acquiredFrames,
          exitReason: exitReason
        )
      }
    #endif
    let pendingEvents = await drainPendingEvents(from: eventPump)
    session.syncDirectPumpFrames()
    guard !pendingEvents.isEmpty else {
      if scheduler.hasPendingFrame(at: .now()) {
        if let exitReason = try await renderPendingFramesAsync(
          acquiredFrames: &session.acquiredFrames,
          eventPump: eventPump
        ) {
          return sessionResult(of: session, exitReason: exitReason)
        }
      }
      session.syncDirectPumpFrames()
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
    session.syncDirectPumpFrames()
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

  #if os(Android)
    /// The wake the Android host's direct input and signal handlers fire. In
    /// synchronous render mode it processes the pending events and renders on
    /// the host's turn, recording the frames and any exit or error in
    /// `directPumpState` for the run loop to pick up; other modes have none.
    func makeDirectWake(
      reportingTo directPumpState: AndroidDirectRunLoopPumpState<EventPump>
    ) -> (@Sendable () -> Void)? {
      guard renderMode == .sync else {
        return nil
      }
      return { @Sendable [weak self, directPumpState] in
        // Fires from the direct input/signal handlers, which the Android
        // host only invokes on the main looper (via the send_input ABI).
        // Release-checked (F50): `HostMainExecutor.checkIsolated` proves
        // the thread via pthread_equal, so a mis-threaded wake traps
        // attributably instead of racing the run loop.
        withCheckedMainActorAccess("RunLoop.directWake") {
          guard let self,
            let eventPump = directPumpState.eventPump,
            directPumpState.exitReason == nil,
            directPumpState.error == nil,
            !directPumpState.isProcessing
          else {
            return
          }

          directPumpState.isProcessing = true
          defer {
            directPumpState.isProcessing = false
          }

          do {
            directPumpState.exitReason = try self.processPendingEventsSynchronously(
              from: eventPump,
              acquiredFrames: &directPumpState.acquiredFrames
            )
          } catch {
            // recovery-ok: the run loop throws it.
            directPumpState.error = error
          }
        }
      }
    }
  #endif
}

#if os(Android)
  // Main-actor-confined: every access is inside the run loop (`@MainActor`) or
  // the `directWake` closure's `withCheckedMainActorAccess` block. `@MainActor`
  // isolation makes it `Sendable` for capture in the `@Sendable` wake closure
  // without an `@unchecked` escape hatch.
  @MainActor
  final class AndroidDirectRunLoopPumpState<Pump> {
    var eventPump: Pump?
    /// Frames that this session acquired and finished, by `directWake` and by
    /// the run loop.
    var acquiredFrames = 0
    var isProcessing = false
    var exitReason: RunLoopExitReason?
    var error: (any Error)?
    /// The run loop's own count as of its last ``sync(loopFrames:)``.
    private var syncedLoopFrames = 0

    /// Adds the frames that the run loop acquired since its last sync to
    /// `acquiredFrames`, then sets the loop's count to that total, which
    /// includes the frames that `directWake` acquired in the meantime.
    /// Overwriting the total with the loop's count instead would drop them.
    func sync(loopFrames: inout Int) {
      acquiredFrames += loopFrames - syncedLoopFrames
      loopFrames = acquiredFrames
      syncedLoopFrames = loopFrames
    }
  }
#endif
