import DequeModule
import SwiftTUICore
import Synchronization

/// Thread-safe staging buffer for events flowing into the run loop's event
/// pump. Coalescible pointer events are merged in place so a burst of mouse
/// motion collapses to a single batch.
///
/// Every enqueued event is given an ``InputArrival`` stamped at enqueue — the
/// moment the runtime first sees the event — in its ``RuntimeEvent/arrival``
/// field. Merging fuses the arrivals rather than discarding one, so a merged
/// burst still reports how many raw arrivals it stands for.
///
/// Declared at module scope (rather than nested in the generic
/// `RunLoop<State, Content>`) so its metatype stays `Sendable`: the buffer is
/// captured by the `@Sendable` direct-handler closures in `makeEventPump`, and
/// a generic-nested type would drag the non-`Sendable` `Content.Type` metatype
/// across that isolation boundary (see `RunLoop+EventPump.swift`).
package final class EventPumpBuffer: Sendable {
  private struct BufferState {
    var pendingBatches: Deque<[RuntimeEvent]> = []
    var nextArrivalID: UInt64 = 0
  }

  private let state = Mutex(BufferState())
  /// Read-time clock. Injectable so latency tests can author arrival instants
  /// instead of racing the wall clock; production reads the monotonic clock.
  private let clock: @Sendable () -> MonotonicInstant

  package init(clock: @escaping @Sendable () -> MonotonicInstant = { .now() }) {
    self.clock = clock
  }

  /// Queues `event` and stamps its arrival. Returns whether the event started
  /// a new batch, which is when the pump owes the run loop a wake.
  @discardableResult
  func enqueue(_ event: RuntimeEvent) -> Bool {
    let arrivalInstant = clock()
    return state.withLock { state in
      var event = event
      let arrival = InputArrival(id: state.nextArrivalID, arrival: arrivalInstant)
      event.arrival = arrival
      state.nextArrivalID &+= 1

      if canAppendToLastBatch(event, batches: state.pendingBatches) {
        let batchIndex = state.pendingBatches.count - 1
        if let lastEntry = state.pendingBatches[batchIndex].last,
          var mergedEvent = mergedEvent(lastEntry, with: event)
        {
          mergedEvent.arrival = lastEntry.arrival?.fused(with: arrival) ?? arrival
          state.pendingBatches[batchIndex][state.pendingBatches[batchIndex].count - 1] =
            mergedEvent
        } else {
          state.pendingBatches[batchIndex].append(event)
        }
        return false
      }

      state.pendingBatches.append([event])
      return true
    }
  }

  /// The oldest pending batch. Every event in it carries its arrival.
  func drain() -> [RuntimeEvent] {
    state.withLock { state in
      state.pendingBatches.popFirst() ?? []
    }
  }

  func hasPendingEvents() -> Bool {
    state.withLock { !$0.pendingBatches.isEmpty }
  }

  /// Batches waiting to be drained. One batch is one dispatch unit: a single
  /// non-coalescible event, or a run of merged pointer events.
  package func pendingBatchCount() -> Int {
    state.withLock { $0.pendingBatches.count }
  }

  /// Enqueue instant of the oldest pending event, for the ingress
  /// diagnostics' oldest-pending-age column; `nil` when empty.
  package func oldestPendingArrival() -> MonotonicInstant? {
    state.withLock { $0.pendingBatches.first?.first?.arrival?.first }
  }

  /// Two mouse events merge only when they came from the same origin over
  /// the same connection. An event with no origin and no lease merges with
  /// another such event. The merged event keeps the first one's admission,
  /// and the caller fuses the arrivals.
  private func mergedEvent(
    _ current: RuntimeEvent,
    with next: RuntimeEvent
  ) -> RuntimeEvent? {
    guard current.origin == next.origin, current.lease === next.lease,
      case .input(.mouse(let first)) = current.payload,
      case .input(.mouse(let second)) = next.payload,
      let merged = first.merged(with: second)
    else { return nil }
    return .input(
      .mouse(merged), origin: current.origin, lease: current.lease,
      admission: current.admission)
  }

  private func canAppendToLastBatch(
    _ event: RuntimeEvent,
    batches: Deque<[RuntimeEvent]>
  ) -> Bool {
    isCoalesciblePointerEvent(event)
      // A batch starts with one event and admits only coalescible pointer
      // events afterward. Its first event proves the invariant in O(1), even
      // when alternating pointer kinds prevent adjacent events from merging.
      // Read in this helper so no copied last-batch array remains alive when
      // enqueue mutates it and accidentally forces copy-on-write per event.
      && batches.last?.first.map { isCoalesciblePointerEvent($0) } == true
  }

  private func isCoalesciblePointerEvent(
    _ event: RuntimeEvent
  ) -> Bool {
    event.coalescibleMouse != nil
  }
}
