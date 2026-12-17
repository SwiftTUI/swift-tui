import SwiftTUICore
import Synchronization

/// Wakes the run loop immediately or at a deadline. A cooperative input
/// reader can share its existing idle poll with the deadline wake. Other
/// hosts keep a single sleep task.
///
/// All mutable state is guarded by a `Mutex`, making this type safe for
/// concurrent access from multiple tasks.
package final class DeadlineWakeState: Sendable {
  private struct State: Sendable {
    var continuation: AsyncStream<Void>.Continuation?
    var task: Task<Void, Never>?
    var pollDeadline: ContinuousClock.Instant?
  }

  private let state = Mutex(State())
  private let polling: Bool

  init(polling: Bool = false) {
    self.polling = polling
  }

  func setContinuation(_ continuation: AsyncStream<Void>.Continuation) {
    state.withLock { $0.continuation = continuation }
  }

  func schedule(sleepDuration: Duration, now: ContinuousClock.Instant = .now) {
    state.withLock { state in
      if polling {
        state.pollDeadline = now.advanced(by: sleepDuration)
        return
      }
      state.task?.cancel()
      let continuation = state.continuation
      state.task = Task.detached {
        // recovery-ok: cancelled, and the code below asks for that.
        try? await Task.sleep(for: sleepDuration)
        guard !Task.isCancelled else { return }
        continuation?.yield()
      }
    }
  }

  /// A timer-only WASI poll blocks input until it returns. Bound that one
  /// poll by both the normal input backoff and the nearest frame deadline.
  /// Once due, deliver exactly one wake without holding the state lock.
  func nextPollDelay(maximum: Duration, now: ContinuousClock.Instant = .now) -> Duration {
    let (delay, wake) = state.withLock { state -> (Duration, AsyncStream<Void>.Continuation?) in
      guard let deadline = state.pollDeadline else { return (maximum, nil) }
      if now < deadline { return (min(maximum, now.duration(to: deadline)), nil) }
      state.pollDeadline = nil
      return (maximum, state.continuation)
    }
    wake?.yield()
    return delay
  }

  /// Yields into the event pump stream now. The stream buffers one wake, so
  /// this joins a wake that is already waiting there. A pending
  /// deadline-wake task is left alone: the run loop asks for its next wake
  /// again at the end of the turn this one starts.
  func wakeNow() {
    state.withLock { $0.continuation }?.yield()
  }

  func cancel() {
    state.withLock {
      $0.pollDeadline = nil
      $0.task?.cancel()
    }
  }
}

/// Finishes the event pump's wake stream once every input source feeding it
/// has ended.
package final class EventPumpCompletion: Sendable {
  private let remainingStreams: Mutex<Int>

  init(remainingStreams: Int) {
    self.remainingStreams = Mutex(remainingStreams)
  }

  func streamFinished<Element>(
    _ continuation: AsyncStream<Element>.Continuation
  ) {
    let shouldFinish = remainingStreams.withLock { remainingStreams in
      remainingStreams -= 1
      return remainingStreams == 0
    }
    if shouldFinish {
      continuation.finish()
    }
  }
}

extension RunLoop {
  enum EventPumpTiming {
    static var coalescedPointerDrainYieldCount: Int { 4 }
  }

  package struct RenderEventDrain {
    var events: [RuntimeEvent]
    var coalescedEventBatches: Int
  }

  package func isCoalesciblePointerRuntimeEvent(
    _ event: RuntimeEvent
  ) -> Bool {
    event.coalescibleMouse != nil
  }
}
