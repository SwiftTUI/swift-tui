import SwiftTUICore

extension RunLoop {
  package struct EventPump {
    var stream: AsyncStream<Void>
    var drainEvents: () -> [RuntimeEvent]
    var hasPendingEvents: () -> Bool
    var cancel: () -> Void
    var scheduleDeadlineWake: @Sendable (Duration) -> Void
    /// Synchronously reads, parses, and enqueues whatever a
    /// ``SynchronousInputPulling`` reader's source holds, returning the number
    /// of events delivered. A no-op returning `0` for stream-adapter readers.
    /// Called at the start of each outer-loop turn and before each frame
    /// acquisition in a drain pass (plan 2026-09-24-001 §4D, STUI-618).
    var pullInput: @MainActor () -> Int = { 0 }
    /// Batches waiting in the pump buffer right now.
    var pendingBatchCount: () -> Int = { 0 }
    /// Enqueue instant of the oldest pending pump entry, if any.
    var oldestPendingArrival: () -> MonotonicInstant? = { nil }
    /// Puts a wake into `stream` now, so the run loop's next wait for an
    /// event returns at once. See ``RunLoop/requestNextWake(using:acquiredFrames:)``.
    var wakeNow: @Sendable () -> Void = {}
  }

  package func makeEventPump() -> EventPump {
    // Input and signal forwarders can still be unwinding after their last
    // event ends a session. They need no UI registration sinks. Let them
    // inherit the caller's other task locals, including its issue mailbox.
    AccessibilityAnnouncementStorage.$currentTaskSink.withValue(nil) {
      AnimationRegistrationStorage.$currentTaskSink.withValue(nil) {
        TransitionRegistrationStorage.$currentTaskSink.withValue(nil) {
          AnimationCompletionStorage.$currentTaskSink.withValue(nil) {
            makeEventPumpWithoutRegistrationSinks()
          }
        }
      }
    }
  }

  private func makeEventPumpWithoutRegistrationSinks() -> EventPump {
    let wakeNotifyingScheduler = scheduler as? any WakeNotifyingFrameScheduling

    let completion = EventPumpCompletion(remainingStreams: 2)
    let buffer = EventPumpBuffer()
    let renderSuspensionDiagnostics = renderSuspensionDiagnostics
    let ingressDiagnostics = ingressDiagnostics
    var inputTask: Task<Void, Never>?
    var signalTask: Task<Void, Never>?
    // A pulling reader (the WASI stdin ring) is drained synchronously by the
    // run loop and by the reader's own idle poll; the stream adapter stays
    // for blocking readers. Exactly one delivery path per reader (plan
    // 2026-09-24-001 §4D, STUI-618).
    let pullingReader = terminalInputReader as? any SynchronousInputPulling
    let deadlineState = DeadlineWakeState(
      polling: pullingReader?.pollsDeadlines == true
        && !(terminalInputReader is any ScopedInputReading))

    // The buffer and scheduler own the work; wake tokens carry no payload.
    // One pending wake suffices, including bursts during an in-flight frame.
    let stream = AsyncStream<Void>(bufferingPolicy: .bufferingNewest(1)) { continuation in
      deadlineState.setContinuation(continuation)

      // Synchronous rendering holds MainActor. Copy input and signals into
      // the locked pump buffer independently so they are visible between
      // frame acquisitions. UI dispatch stays on MainActor, and the pump
      // cancels its owned copy tasks when the session ends.
      if let scopedReader = terminalInputReader as? any ScopedInputReading {
        let inputEvents = scopedReader.scopedInputEvents()
        inputTask = Task.detached {
          for await event in inputEvents {
            renderSuspensionDiagnostics.recordInputEventQueuedIfSuspended()
            if buffer.enqueue(event) { continuation.yield() }
            ingressDiagnostics.recordPumpEnqueue(depth: buffer.pendingBatchCount())
          }
          if buffer.enqueue(.inputEnded) { continuation.yield() }
          completion.streamFinished(continuation)
        }
      } else if let pullingReader {
        let receive: @MainActor @Sendable (RuntimeEvent) -> Void = { event in
          renderSuspensionDiagnostics.recordInputEventQueuedIfSuspended()
          if buffer.enqueue(event) { continuation.yield() }
          ingressDiagnostics.recordPumpEnqueue(depth: buffer.pendingBatchCount())
        }
        pullingReader.installPullDelivery(
          InputPullDeliverySink(
            deliver: { event in receive(.input(event)) },
            deliverScoped: receive,
            nextPollDelay: { deadlineState.nextPollDelay(maximum: $0) },
            inputEnded: {
              if buffer.enqueue(.inputEnded) {
                continuation.yield()
              }
              completion.streamFinished(continuation)
            },
            recordSourceRead: { bytes, events in
              ingressDiagnostics.recordSourceRead(bytes: bytes, events: events)
            }
          )
        )
      } else {
        let inputEvents = terminalInputReader.inputEvents()
        inputTask = Task.detached {
          for await event in inputEvents {
            renderSuspensionDiagnostics.recordInputEventQueuedIfSuspended()
            if buffer.enqueue(.input(event)) {
              continuation.yield()
            }
            ingressDiagnostics.recordPumpEnqueue(depth: buffer.pendingBatchCount())
          }
          if buffer.enqueue(.inputEnded) {
            continuation.yield()
          }
          completion.streamFinished(continuation)
        }
      }

      let signalEvents =
        signalReader?.runtimeSignals()
        ?? AsyncStream { continuation in
          continuation.finish()
        }
      signalTask = Task.detached {
        for await signalName in signalEvents {
          if buffer.enqueue(.signal(signalName)) {
            continuation.yield()
          }
        }
        completion.streamFinished(continuation)
      }

      wakeNotifyingScheduler?.setWakeHandler {
        continuation.yield()
      }
    }

    let scheduleDeadlineWake: @Sendable (Duration) -> Void = { sleepDuration in
      deadlineState.schedule(sleepDuration: sleepDuration)
    }

    return EventPump(
      stream: stream,
      drainEvents: {
        buffer.drain()
      },
      hasPendingEvents: {
        buffer.hasPendingEvents()
      },
      cancel: {
        inputTask?.cancel()
        signalTask?.cancel()
        pullingReader?.uninstallPullDelivery()
        deadlineState.cancel()
        wakeNotifyingScheduler?.setWakeHandler(nil)
      },
      scheduleDeadlineWake: scheduleDeadlineWake,
      pullInput: {
        guard let pullingReader else { return 0 }
        let delivered = pullingReader.pullPendingInput()
        ingressDiagnostics.recordPullDelivered(delivered)
        return delivered
      },
      pendingBatchCount: {
        buffer.pendingBatchCount()
      },
      oldestPendingArrival: {
        buffer.oldestPendingArrival()
      },
      wakeNow: {
        deadlineState.wakeNow()
      }
    )
  }

  package func drainPendingEvents(
    from eventPump: EventPump
  ) async -> [RuntimeEvent] {
    // Turn-boundary pull: whatever a pulling reader's source holds is parsed
    // and enqueued here, synchronously, before this turn decides what to do.
    _ = eventPump.pullInput()
    var drainedEvents = eventPump.drainEvents()

    guard drainedEvents.allSatisfy(isCoalesciblePointerRuntimeEvent) else {
      return drainedEvents
    }

    for _ in 0..<EventPumpTiming.coalescedPointerDrainYieldCount {
      await Task.yield()
      let additionalEvents = eventPump.drainEvents()
      guard !additionalEvents.isEmpty else {
        break
      }
      guard additionalEvents.allSatisfy(isCoalesciblePointerRuntimeEvent) else {
        drainedEvents.append(contentsOf: additionalEvents)
        break
      }
      drainedEvents.append(contentsOf: additionalEvents)
    }

    return drainedEvents
  }

  package func drainPendingRenderEvents(
    from eventPump: EventPump,
    initialEvents: [RuntimeEvent]
  ) -> RenderEventDrain {
    var events = initialEvents
    var coalescedEventBatches = 0

    while true {
      let additionalEvents = eventPump.drainEvents()
      guard !additionalEvents.isEmpty else {
        break
      }
      coalescedEventBatches += 1
      events.append(contentsOf: additionalEvents)
    }

    return RenderEventDrain(
      events: events,
      coalescedEventBatches: coalescedEventBatches
    )
  }
}
