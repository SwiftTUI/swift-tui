/// Reasons that the runtime can schedule a new frame.
public enum WakeCause: String, Hashable, Sendable {
  case input
  case invalidation
  case signal
  case external
  case deadline
}

/// A consumed frame request containing every pending wake reason.
public struct ScheduledFrame: Equatable, Sendable {
  public var causes: Set<WakeCause>
  public var invalidatedIdentities: Set<Identity>
  public var signals: [RuntimeSignal]
  public var signalNames: [String] {
    get { signals.map(\.name) }
    set { signals = newValue.map(RuntimeSignal.init(name:)) }
  }
  public var externalReasons: [String]
  public var triggeredDeadline: MonotonicInstant?
  public var nextDeadline: MonotonicInstant?
  /// Why this frame must evaluate from the root, or `nil` when it can
  /// evaluate from its dirty nodes.
  package var rootEvaluationReason: RootEvaluationReason?
  package var animationSegments: [AnimationInvalidationSegment]
  /// Batch IDs whose every identity the segmented latest-wins coalescing
  /// displaced before this frame drained; the runtime parks their completions
  /// so they still fire.
  package var supersededAnimationBatchIDs: [AnimationBatchID]
  /// The total number of `request*` calls that the scheduler coalesced into this frame.
  /// These calls include input, invalidation, signal, external, and deadline requests.
  /// The `ASYNC_RENDER_GENERATION_SCHEDULER` Stage 3D rollout uses this value as a cancellation-pressure proxy.
  /// An `intentRequestCount > 1` value means that multiple intents merged into one render.
  /// In this state, a hypothetical pre-start cancellation can supersede an active tail job.
  public var intentRequestCount: Int
  package var mergedInvalidationRequestCount: Int = 0
  package var pacing: FramePacingSnapshot = .init()

  public init(
    causes: Set<WakeCause>,
    invalidatedIdentities: Set<Identity>,
    signalNames: [String],
    externalReasons: [String],
    triggeredDeadline: MonotonicInstant?,
    nextDeadline: MonotonicInstant?
  ) {
    self.causes = causes
    self.invalidatedIdentities = invalidatedIdentities
    self.signals = signalNames.map(RuntimeSignal.init(name:))
    self.externalReasons = externalReasons
    self.triggeredDeadline = triggeredDeadline
    self.nextDeadline = nextDeadline
    self.rootEvaluationReason = nil
    self.animationSegments = []
    self.supersededAnimationBatchIDs = []
    self.intentRequestCount = 0
  }

  package init(
    causes: Set<WakeCause>,
    invalidatedIdentities: Set<Identity>,
    signals: [RuntimeSignal],
    externalReasons: [String],
    triggeredDeadline: MonotonicInstant?,
    nextDeadline: MonotonicInstant?,
    rootEvaluationReason: RootEvaluationReason? = nil,
    animationSegments: [AnimationInvalidationSegment] = [],
    supersededAnimationBatchIDs: [AnimationBatchID] = [],
    intentRequestCount: Int = 0
  ) {
    self.causes = causes
    self.invalidatedIdentities = invalidatedIdentities
    self.signals = signals
    self.externalReasons = externalReasons
    self.triggeredDeadline = triggeredDeadline
    self.nextDeadline = nextDeadline
    self.rootEvaluationReason = rootEvaluationReason
    self.animationSegments = AnimationInvalidationSegments.normalized(animationSegments)
    self.supersededAnimationBatchIDs = supersededAnimationBatchIDs
    self.intentRequestCount = intentRequestCount
  }

  package var hasExplicitAnimationTransactions: Bool {
    !animationSegments.isEmpty
  }

  package var liveAnimationBatchIDs: [AnimationBatchID] {
    AnimationInvalidationSegments.liveBatchIDs(in: animationSegments)
  }

  /// Rewrites invalidation identities and their animation segments together.
  /// Batches whose every identity the rewrite drops or displaces are promoted
  /// to the superseded list so their completions remain deliverable.
  @discardableResult
  package mutating func rewriteInvalidationIdentities(
    _ transform: (Set<Identity>) -> Set<Identity>
  ) -> [AnimationBatchID] {
    let originalBatchIDs = liveAnimationBatchIDs
    let segmentedIdentities = AnimationInvalidationSegments.identityUnion(animationSegments)
    let unsegmentedIdentities = invalidatedIdentities.subtracting(segmentedIdentities)
    animationSegments = AnimationInvalidationSegments.rewritingIdentities(
      in: animationSegments,
      transform
    )
    invalidatedIdentities = transform(unsegmentedIdentities).union(
      AnimationInvalidationSegments.identityUnion(animationSegments)
    )
    let displacedBatchIDs = originalBatchIDs.filter { !liveAnimationBatchIDs.contains($0) }
    for batchID in displacedBatchIDs where !supersededAnimationBatchIDs.contains(batchID) {
      supersededAnimationBatchIDs.append(batchID)
    }
    return displacedBatchIDs
  }
}

/// Minimal invalidation interface used by state and lifecycle systems.
///
/// A request names the identities and gives no reason. `InvalidationSourceTrace`
/// finds the source of an invalidation. When it is on, it writes which part of
/// the framework made a request, and the set that each frame used.
public protocol Invalidating: AnyObject {
  func requestInvalidation(of identities: Set<Identity>)
}

/// An ``Invalidating`` conformer that accepts `requestInvalidation` calls from any executor.
/// ``FrameScheduler`` uses this protocol.
/// The Observation bridge narrows its invalidator to this protocol for off-main changes (F162).
/// Thus, a background mutation can directly wake a sleeping run loop.
public protocol ThreadSafeInvalidating: Invalidating, Sendable {}

package protocol WakeNotifyingFrameScheduling: AnyObject {
  func setWakeHandler(_ handler: (@Sendable () -> Void)?)
}

package protocol CancelledFrameIntentReplaying: AnyObject {
  func replayCancelledFrameIntent(_ frame: ScheduledFrame)
}

/// Releases a `waitForPendingFrame` wait early, without cancelling the
/// waiting task.
///
/// The frame tail's queued-cancellation wait used to be abandoned via task
/// cancellation, and a cancel that lands concurrently with a task's first
/// schedule or resume-enqueue can lose the wakeup inside the concurrency
/// runtime (`swift-tui-org/docs/swift-tui/KNOWN-TEST-FLAKES.md` entry 14). A release
/// latch wakes the waiter through the same continuation registry as a frame request instead,
/// so the wait can be retired with no task cancellation anywhere on the seam.
package protocol PendingFrameWaitReleasing: AnyObject, Sendable {
  /// True once the wait no longer needs to hold; checked between waits.
  var isReleased: Bool { get }

  /// Registers a waker fired exactly once when the release trips. Fires
  /// inline, on the registering thread, when already released.
  func onRelease(_ waker: @escaping @Sendable () -> Void)
}

package protocol PendingFrameAwaiting: AnyObject {
  func waitForPendingFrame(
    at now: MonotonicInstant,
    releasedBy release: (any PendingFrameWaitReleasing)?
  ) async
}

extension PendingFrameAwaiting {
  package func waitForPendingFrame(at now: MonotonicInstant) async {
    await waitForPendingFrame(at: now, releasedBy: nil)
  }
}

/// Reads the scheduler's coalesced `request*` tally without consuming a frame.
///
/// The run loop's input-attribution probe brackets each input dispatch with
/// this read: an input whose dispatch raised the tally asked for scheduler
/// work — an input frame, an invalidation, a deadline arm — and therefore
/// belongs to the next committed frame's latency columns. `hasPendingFrame`
/// cannot serve here: during a scroll burst it is already `true`, so it
/// saturates and can never tell whether *this* input asked for anything.
///
/// Deliberately a narrow opt-in protocol reached by cast, like
/// ``WakeNotifyingFrameScheduling`` — a required member on the public
/// ``FrameScheduling`` would break out-of-tree conformers for a diagnostic.
/// A scheduler that does not conform simply reports no answered inputs.
package protocol IntentRequestTallying: AnyObject {
  /// `request*` calls coalesced since the last `consumeReadyFrame`. Reset to
  /// zero on consume, so only *differences* taken within one dispatch are
  /// meaningful.
  var coalescedIntentRequestCount: Int { get }
}

/// A drain-pass boundary for deadline consumption: deadlines armed at or after
/// the cut are withheld from `consumeReadyFrame(at:armedBefore:)`, deferred to
/// the next pass rather than discarded. Captured by a frame driver at pass
/// entry so one drain is bounded to the work armed before it began (see
/// ``DrainPassDeadlineCutting``).
public struct DeadlineArmCut: Equatable, Sendable {
  public var rawValue: UInt64

  public init(rawValue: UInt64) {
    self.rawValue = rawValue
  }
}

/// Prevents a deadline livelock in a drain-until-quiescent frame loop (F41, report 2026-07-07-008).
/// The scheduler keeps each armed deadline until it is due.
/// Thus, later deadlines remain after nearer deadlines.
/// If the frame cost reaches the animation cadence, each frame re-arm is due at the next drain evaluation.
/// Without a limit, the loop cannot become quiescent.
/// A driver captures ``deadlineArmCut`` one time when a pass starts.
/// It uses this cut to consume deadlines.
/// Deadlines armed during the pass become consumable on the next pass.
/// Thus, the consumable set for a pass is finite and decreases after each consumption.
/// `hasPendingFrame` and `nextWakeInstant` retain the live view, including withheld deadlines.
/// This behavior lets the outer loop enter again or schedule its next wake promptly.
///
/// Each ``FrameScheduling`` conformer must provide the cut (F95).
/// The drain drivers consume deadlines only through this cut. They have no fallback without a gate.
/// Without cut semantics, a drain that exceeds the deadline cadence causes the F41 livelock.
/// This protocol has no default implementation.
/// An ungated implementation is correct only for schedulers that keep no deadline set.
/// A conformer with no deadline set must implement forwarding and explain the reason.
/// See `PerpetualSupersessionScheduler` in the tests.
public protocol DrainPassDeadlineCutting: AnyObject {
  /// The cut for one drain pass: a snapshot of the arm ordering. Deadlines
  /// armed after this read are withheld from consumes that pass this cut.
  var deadlineArmCut: DeadlineArmCut { get }

  /// `consumeReadyFrame(at:)` restricted to deadlines armed before `cut`.
  /// Pending causes (input, invalidation, signal, external) are unaffected.
  func consumeReadyFrame(
    at now: MonotonicInstant,
    armedBefore cut: DeadlineArmCut
  ) -> ScheduledFrame?
}

/// Scheduler contract for the runtime event loop.
/// It refines ``DrainPassDeadlineCutting`` to require a bound for each drain pass.
/// Thus, the type system enforces the F41 livelock correction without a runtime cast.
public protocol FrameScheduling: Invalidating, DrainPassDeadlineCutting {
  func requestInput()
  func requestSignal(named name: String)
  func requestSignal(_ signal: RuntimeSignal)
  func requestExternalWake(reason: String)
  func requestDeadline(_ deadline: MonotonicInstant)
  func hasPendingFrame(at now: MonotonicInstant) -> Bool
  func nextWakeInstant(after now: MonotonicInstant) -> MonotonicInstant?
  func consumeReadyFrame(at now: MonotonicInstant) -> ScheduledFrame?
  func reset()
}

extension FrameScheduling {
  public func requestSignal(_ signal: RuntimeSignal) { requestSignal(named: signal.name) }
}

/// Owns one independently replaceable deadline for the lifetime of a runtime producer.
@MainActor
package final class FrameDeadlineHandle {
  private let update: @MainActor @Sendable (ObjectIdentifier, MonotonicInstant?, Bool) -> Void
  private var hasRequested = false

  package init(
    update: @escaping @MainActor @Sendable (ObjectIdentifier, MonotonicInstant?, Bool) -> Void
  ) {
    self.update = update
  }

  package func request(_ deadline: MonotonicInstant, keepingEarlier: Bool = false) {
    hasRequested = true
    update(ObjectIdentifier(self), deadline, keepingEarlier)
  }

  package func cancel() {
    guard hasRequested else { return }
    hasRequested = false
    update(ObjectIdentifier(self), nil, false)
  }

  isolated deinit { cancel() }
}

extension FrameScheduling {
  @MainActor
  package func makeDeadlineHandle() -> FrameDeadlineHandle {
    FrameDeadlineHandle { [weak self] owner, instant, keepingEarlier in
      if let scheduler = self as? FrameScheduler {
        scheduler.updateDeadline(instant, owner: owner, keepingEarlier: keepingEarlier)
      } else if let instant {
        self?.requestDeadline(instant)
      }
    }
  }
}

/// Coalesces invalidations, input, signals, and deadlines into frame work.
///
/// `FrameScheduler` is `Sendable` and thread-safe.
/// A lock protects its coalescing state, and any thread can request a wake.
/// The `Invalidating` and `FrameScheduling` contracts are `public` and `nonisolated`.
/// The Observation `onChange` bridge can run for an off-main mutation.
/// The previous design had no lock for the coalescing sets.
/// It relied on all callers to run on the main actor.
/// An off-main caller caused a race with `consumeReadyFrame` in the run loop.
public final class FrameScheduler: FrameScheduling, ThreadSafeInvalidating, IntentRequestTallying,
  Sendable
{
  /// One armed wake deadline. `armOrdinal` records arm ORDER (not time) so a
  /// drain pass can be bounded to the deadlines armed before it began — see
  /// ``DrainPassDeadlineCutting``.
  private struct PendingDeadline {
    var owner: ObjectIdentifier?
    var instant: MonotonicInstant
    var armOrdinal: UInt64
  }

  /// The coalescing state mutated by every `request*` call and drained by
  /// `consumeReadyFrame`. Held behind `coalescingLock` so requests from any
  /// thread cannot race the main-actor run loop.
  private struct CoalescingState {
    var pendingMergedInvalidationCount = 0
    var lastMergeObservedAt: MonotonicInstant?
    var ewmaFrameCost: Duration = .zero
    var lastCommitAcknowledgedAt: MonotonicInstant?
    var pacingEngaged = false
    var pendingCauses: Set<WakeCause> = []
    var invalidatedIdentities: Set<Identity> = []
    var signals: Set<RuntimeSignal> = []
    var externalReasons: Set<String> = []
    /// Independent producers share the sorted queue. A gesture, the animation
    /// pump and scroll momentum each replace only their own wake. Legacy
    /// unowned requests coalesce at equal instants. A drain-pass cut keeps
    /// any new arm from extending the pass that produced it.
    var pendingDeadlines: [PendingDeadline] = []
    /// Monotonic arm counter backing ``DeadlineArmCut``. Never reset — a cut
    /// captured before `reset()` must stay meaningful.
    var nextDeadlineArmOrdinal: UInt64 = 0
    var pendingAnimationSegments: [AnimationInvalidationSegment] = []
    /// Every batch observed since the last drain, in first-observed order.
    /// Supersession is derived at drain time so a partially displaced batch
    /// remains live while any segment still carries it.
    var pendingObservedAnimationBatchIDs: [AnimationBatchID] = []
    /// Tally of `request*` calls received since the last `consumeReadyFrame`.
    /// Drained into the produced `ScheduledFrame` for cancellation-pressure
    /// diagnostics; reset to 0 on consume.
    var pendingIntentRequestCount: Int = 0
    /// Monotonic count of `requestInvalidation` calls. Never reset — a
    /// generation captured before an event dispatch must stay meaningful
    /// regardless of frame consumes, so "did the dispatch request an
    /// invalidation of its own" is a generation compare rather than a
    /// pending-SET compare (whose equality lied exactly when the dispatch
    /// re-requested an identity already pending — the coalesced
    /// focus-flip + scroll-write backstop accident, flip plan
    /// 2026-08-12-004 Stage 2).
    var invalidationRequestGeneration: UInt64 = 0
  }

  private let coalescingLock = PlatformLock<CoalescingState>(
    uncheckedState: CoalescingState()
  )
  private let wakeHandlerLock = PlatformLock<(@Sendable () -> Void)?>(uncheckedState: nil)
  private struct PendingFrameRequestWaiters {
    var nextID: UInt64 = 0
    var waiters: [UInt64: CheckedContinuation<Void, Never>] = [:]
  }

  private let pendingFrameRequestWaitersLock = PlatformLock<PendingFrameRequestWaiters>(
    uncheckedState: PendingFrameRequestWaiters()
  )

  private let deadlineWait: @Sendable (Duration) async -> Void
  private let pacingPolicy: MergePressurePacingPolicy
  package let mergePressurePacingEnabled: Bool

  public init() {
    mergePressurePacingEnabled = FeatureGate.mergePressurePacing.initialIsEnabled()
    pacingPolicy = .init()
    // recovery-ok: a wait that is cancelled is over.
    deadlineWait = { try? await Task.sleep(for: $0) }
  }

  package init(
    mergePressurePacingEnabled: Bool,
    pacingPolicy: MergePressurePacingPolicy = .init(),
    // recovery-ok: a wait that is cancelled is over.
    deadlineWait: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
  ) {
    self.mergePressurePacingEnabled = mergePressurePacingEnabled
    self.pacingPolicy = pacingPolicy
    self.deadlineWait = deadlineWait
  }

  private func pressureGap(_ state: CoalescingState, at now: MonotonicInstant) -> Duration {
    guard let merge = state.lastMergeObservedAt,
      merge.duration(to: now) >= .zero,
      merge.duration(to: now) <= pacingPolicy.pressureWindow
    else { return .zero }
    return min(
      max(state.ewmaFrameCost / pacingPolicy.gapDenominator * pacingPolicy.gapNumerator, .zero),
      pacingPolicy.gapCeiling)
  }

  private func paceUntil(
    _ state: inout CoalescingState, at now: MonotonicInstant, deadlineDue: Bool
  ) -> MonotonicInstant? {
    guard mergePressurePacingEnabled, state.pendingCauses == [.invalidation], !deadlineDue,
      let commit = state.lastCommitAcknowledgedAt
    else { return nil }
    let until = commit.advanced(by: pressureGap(state, at: now))
    guard until > now else { return nil }
    state.pacingEngaged = true
    return until
  }

  package func pacingSnapshot(at now: MonotonicInstant) -> FramePacingSnapshot {
    coalescingLock.withLock { state in snapshot(state, at: now) }
  }

  private func snapshot(_ state: CoalescingState, at now: MonotonicInstant) -> FramePacingSnapshot {
    FramePacingSnapshot(
      ewmaFrameCost: state.ewmaFrameCost,
      gap: mergePressurePacingEnabled ? pressureGap(state, at: now) : .zero,
      engaged: state.pacingEngaged,
      mergeAge: state.lastMergeObservedAt.map { $0.duration(to: now) })
  }

  /// The invalidation identities coalesced since the last `consumeReadyFrame`.
  /// Read by the run loop to tell whether an action it just dispatched already
  /// requested a (reader-attributed) invalidation, so a redundant coarse
  /// post-action follow-up can be skipped.
  package var pendingInvalidatedIdentities: Set<Identity> {
    coalescingLock.withLock { $0.invalidatedIdentities }
  }

  package var coalescedIntentRequestCount: Int {
    coalescingLock.withLock { $0.pendingIntentRequestCount }
  }

  /// Monotonic count of `requestInvalidation` calls over the scheduler's
  /// lifetime (never reset). The run loop captures it before dispatching an
  /// event and compares after: an unchanged generation proves the dispatch
  /// requested no invalidation of its own, which is the dispatch backstop's
  /// firing condition.
  package var invalidationRequestGeneration: UInt64 {
    coalescingLock.withLock { $0.invalidationRequestGeneration }
  }

  /// Records that an input needs a frame. It does not call the wake handler,
  /// and ``requestSignal(_:)`` does not call it either.
  ///
  /// The run loop makes both requests itself, while it dispatches an event. It
  /// is awake then, and it looks for a pending frame after the events of that
  /// wake. The wake handler puts another wake into the event stream of the run
  /// loop, so a call here would give each key press a second wake with nothing
  /// to do. An invalidation, an external wake and a deadline can come from any
  /// code while the run loop sleeps. Those requests call the handler, and code
  /// outside the run loop must use one of them.
  public func requestInput() {
    coalescingLock.withLock { state in
      state.pendingCauses.insert(.input)
      state.pendingIntentRequestCount += 1
    }
    notifyPendingFrameRequestWaiters()
  }

  public func requestInvalidation(of identities: Set<Identity>) {
    coalescingLock.withLock { state in
      if state.pendingCauses.contains(.invalidation) { state.pendingMergedInvalidationCount += 1 }
      state.pendingCauses.insert(.invalidation)
      state.invalidatedIdentities.formUnion(identities)
      state.pendingIntentRequestCount += 1
      state.invalidationRequestGeneration &+= 1
    }
    notifyPendingFrameRequestWaiters()
    wakeHandlerLock.withLockUnchecked { $0 }?()
  }

  public func requestSignal(named name: String) { requestSignal(RuntimeSignal(name: name)) }

  /// Records that a signal needs a frame. It does not call the wake handler,
  /// for the reason that ``requestInput()`` gives.
  public func requestSignal(_ signal: RuntimeSignal) {
    coalescingLock.withLock { state in
      state.pendingCauses.insert(.signal)
      state.signals.insert(signal)
      state.pendingIntentRequestCount += 1
    }
    notifyPendingFrameRequestWaiters()
  }

  public func requestExternalWake(reason: String) {
    coalescingLock.withLock { state in
      state.pendingCauses.insert(.external)
      state.externalReasons.insert(reason)
      state.pendingIntentRequestCount += 1
    }
    notifyPendingFrameRequestWaiters()
    wakeHandlerLock.withLockUnchecked { $0 }?()
  }

  public func requestDeadline(_ deadline: MonotonicInstant) {
    updateDeadline(deadline, owner: nil, keepingEarlier: false)
  }

  fileprivate func updateDeadline(
    _ deadline: MonotonicInstant?, owner: ObjectIdentifier?, keepingEarlier: Bool
  ) {
    let armed = coalescingLock.withLock { state in
      if let owner, let index = state.pendingDeadlines.firstIndex(where: { $0.owner == owner }) {
        let existing = state.pendingDeadlines[index].instant
        if let deadline, existing == deadline || (keepingEarlier && existing < deadline) {
          return false
        }
        state.pendingDeadlines.remove(at: index)
      }
      guard let deadline else { return false }
      state.pendingIntentRequestCount += 1
      // Unowned requests at the same instant keep their original drain-pass ordinal.
      if owner == nil
        && state.pendingDeadlines.contains(where: {
          $0.instant == deadline && $0.owner == nil
        })
      {
        return true
      }
      let index =
        state.pendingDeadlines.firstIndex { $0.instant >= deadline }
        ?? state.pendingDeadlines.endIndex
      state.pendingDeadlines.insert(
        PendingDeadline(owner: owner, instant: deadline, armOrdinal: state.nextDeadlineArmOrdinal),
        at: index)
      state.nextDeadlineArmOrdinal += 1
      return true
    }
    if armed {
      notifyPendingFrameRequestWaiters()
      wakeHandlerLock.withLockUnchecked { $0 }?()
    }
  }

  public func hasPendingFrame(at now: MonotonicInstant = .now()) -> Bool {
    coalescingLock.withLock { state in
      let due = state.pendingDeadlines.first.map { $0.instant <= now } ?? false
      return paceUntil(&state, at: now, deadlineDue: due) == nil
        && (!state.pendingCauses.isEmpty || due)
    }
  }

  public func nextWakeInstant(
    after now: MonotonicInstant = .now()
  ) -> MonotonicInstant? {
    coalescingLock.withLock { state in
      let deadline = state.pendingDeadlines.first?.instant
      if let until = paceUntil(&state, at: now, deadlineDue: deadline.map { $0 <= now } ?? false) {
        return deadline.map { min(until, $0) } ?? until
      }
      if !state.pendingCauses.isEmpty {
        return now
      }

      guard let nextDeadline = state.pendingDeadlines.first?.instant else {
        return nil
      }
      return nextDeadline <= now ? now : nextDeadline
    }
  }

  public func consumeReadyFrame(
    at now: MonotonicInstant = .now()
  ) -> ScheduledFrame? {
    consumeReadyFrame(at: now, armOrdinalBelow: .max)
  }

  private func consumeReadyFrame(
    at now: MonotonicInstant,
    armOrdinalBelow cut: UInt64
  ) -> ScheduledFrame? {
    coalescingLock.withLock { state in
      // Every due deadline armed below the cut drains into this one frame;
      // later deadlines SURVIVE (they used to be discarded by the single-slot
      // min-coalesce — F41). The triggered instant is the LATEST consumed due
      // deadline so every consumer whose deadline passed (gesture drains,
      // momentum) sees itself due. Due deadlines at/after the cut are
      // WITHHELD, not lost: they stay pending for the next drain pass, which
      // is what bounds a drain on a machine slower than the animation cadence
      // (report 2026-07-07-008).
      let duePrefixCount = state.pendingDeadlines.prefix { $0.instant <= now }.count
      var triggeredDeadline: MonotonicInstant?
      if duePrefixCount > 0 {
        var withheld: [PendingDeadline] = []
        for pending in state.pendingDeadlines[..<duePrefixCount] {
          if pending.armOrdinal < cut {
            // Ascending instants: the last consumed entry is the latest due.
            triggeredDeadline = pending.instant
          } else {
            withheld.append(pending)
          }
        }
        if triggeredDeadline != nil {
          state.pendingDeadlines.replaceSubrange(0..<duePrefixCount, with: withheld)
        }
      }
      let deadlineDue = triggeredDeadline != nil
      guard paceUntil(&state, at: now, deadlineDue: deadlineDue) == nil else { return nil }
      guard !state.pendingCauses.isEmpty || deadlineDue else {
        return nil
      }

      var causes = state.pendingCauses
      if deadlineDue {
        causes.insert(.deadline)
      }

      let liveAnimationBatchIDs = AnimationInvalidationSegments.liveBatchIDs(
        in: state.pendingAnimationSegments
      )
      if state.pendingMergedInvalidationCount > 0 { state.lastMergeObservedAt = now }
      var scheduled = ScheduledFrame(
        causes: causes,
        invalidatedIdentities: state.invalidatedIdentities,
        signals: state.signals.sorted { $0.name < $1.name },
        externalReasons: state.externalReasons.sorted(),
        triggeredDeadline: triggeredDeadline,
        nextDeadline: state.pendingDeadlines.first?.instant,
        animationSegments: state.pendingAnimationSegments,
        supersededAnimationBatchIDs: state.pendingObservedAnimationBatchIDs.filter {
          !liveAnimationBatchIDs.contains($0)
        },
        intentRequestCount: state.pendingIntentRequestCount
      )
      scheduled.mergedInvalidationRequestCount = state.pendingMergedInvalidationCount
      scheduled.pacing = snapshot(state, at: now)
      state.pendingMergedInvalidationCount = 0
      state.pacingEngaged = false

      state.pendingCauses.removeAll(keepingCapacity: true)
      state.invalidatedIdentities.removeAll(keepingCapacity: true)
      state.signals.removeAll(keepingCapacity: true)
      state.externalReasons.removeAll(keepingCapacity: true)
      state.pendingAnimationSegments.removeAll(keepingCapacity: true)
      state.pendingObservedAnimationBatchIDs.removeAll(keepingCapacity: true)
      state.pendingIntentRequestCount = 0

      return scheduled
    }
  }

  public func reset() {
    coalescingLock.withLock { state in
      state.pendingMergedInvalidationCount = 0
      state.lastMergeObservedAt = nil
      state.ewmaFrameCost = .zero
      state.lastCommitAcknowledgedAt = nil
      state.pacingEngaged = false
      state.pendingCauses.removeAll(keepingCapacity: true)
      state.invalidatedIdentities.removeAll(keepingCapacity: true)
      state.signals.removeAll(keepingCapacity: true)
      state.externalReasons.removeAll(keepingCapacity: true)
      state.pendingAnimationSegments.removeAll(keepingCapacity: true)
      state.pendingObservedAnimationBatchIDs.removeAll(keepingCapacity: true)
      state.pendingIntentRequestCount = 0
      // The arm ordinal is deliberately NOT reset: a drain-pass cut captured
      // before a reset must keep excluding deadlines armed after it.
      state.pendingDeadlines.removeAll(keepingCapacity: true)
    }
  }

  private func notifyPendingFrameRequestWaiters() {
    let waiters = pendingFrameRequestWaitersLock.withLockUnchecked { state in
      let waiters = Array(state.waiters.values)
      state.waiters.removeAll(keepingCapacity: true)
      return waiters
    }
    for waiter in waiters {
      waiter.resume()
    }
  }

  private func waitForNextFrameRequest(
    timeout: Duration? = nil,
    releasedBy release: (any PendingFrameWaitReleasing)? = nil,
    unlessFramePending framePending: () -> Bool = { false }
  ) async {
    let waiterIDLock = PlatformLock<UInt64?>(uncheckedState: nil)
    let timeoutTaskLock = PlatformLock<Task<Void, Never>?>(uncheckedState: nil)
    let pendingFrameRequestWaitersLock = pendingFrameRequestWaitersLock
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        if Task.isCancelled {
          continuation.resume()
          return
        }

        let waiterID = pendingFrameRequestWaitersLock.withLockUnchecked { state in
          let waiterID = state.nextID
          state.nextID &+= 1
          state.waiters[waiterID] = continuation
          return waiterID
        }
        waiterIDLock.withLockUnchecked { $0 = waiterID }
        if let timeout {
          let timeoutTask = Task { [deadlineWait] in
            await deadlineWait(timeout)
            let continuation = pendingFrameRequestWaitersLock.withLockUnchecked { state in
              state.waiters.removeValue(forKey: waiterID)
            }
            continuation?.resume()
          }
          timeoutTaskLock.withLockUnchecked { $0 = timeoutTask }
        }
        // The release waker resumes through the same registry as a frame
        // request, so a released waiter needs no task cancellation. The
        // timeout task is deliberately left to expire on its own: it finds
        // the waiter gone and no-ops, and this seam must not add a cancel
        // that could land concurrently with an enqueue (entry 14).
        if let release {
          release.onRelease {
            let continuation = pendingFrameRequestWaitersLock.withLockUnchecked { state in
              state.waiters.removeValue(forKey: waiterID)
            }
            continuation?.resume()
          }
        }
        if framePending() || Task.isCancelled {
          let continuation = pendingFrameRequestWaitersLock.withLockUnchecked { state in
            state.waiters.removeValue(forKey: waiterID)
          }
          if Task.isCancelled { timeoutTaskLock.withLockUnchecked { $0 }?.cancel() }
          continuation?.resume()
        }
      }
    } onCancel: {
      timeoutTaskLock.withLockUnchecked { $0 }?.cancel()
      guard let waiterID = waiterIDLock.withLockUnchecked({ $0 }),
        let continuation = pendingFrameRequestWaitersLock.withLockUnchecked({
          state in state.waiters.removeValue(forKey: waiterID)
        })
      else {
        return
      }
      continuation.resume()
    }
    // Only cancellation of the caller cancels its sleeper. Release and frame
    // wakes retire the continuation without racing a timer's first enqueue.
    if Task.isCancelled { timeoutTaskLock.withLockUnchecked { $0 }?.cancel() }
  }
}

extension FrameScheduler: WakeNotifyingFrameScheduling {
  package func setWakeHandler(_ handler: (@Sendable () -> Void)?) {
    wakeHandlerLock.withLockUnchecked { $0 = handler }
  }
}

// DrainPassDeadlineCutting conformance is inherited via FrameScheduling.
extension FrameScheduler {
  public var deadlineArmCut: DeadlineArmCut {
    DeadlineArmCut(rawValue: coalescingLock.withLock { $0.nextDeadlineArmOrdinal })
  }

  public func consumeReadyFrame(
    at now: MonotonicInstant,
    armedBefore cut: DeadlineArmCut
  ) -> ScheduledFrame? {
    consumeReadyFrame(at: now, armOrdinalBelow: cut.rawValue)
  }
}

extension FrameScheduler: PendingFrameAwaiting {
  package func waitForPendingFrame(
    at now: MonotonicInstant = .now(),
    releasedBy release: (any PendingFrameWaitReleasing)? = nil
  ) async {
    var currentInstant = now
    while !Task.isCancelled, release?.isReleased != true {
      if hasPendingFrame(at: currentInstant) {
        return
      }

      if let nextWake = nextWakeInstant(after: currentInstant) {
        let sleepDuration = currentInstant.duration(to: nextWake)
        if sleepDuration > .zero {
          await waitForNextFrameRequest(timeout: sleepDuration, releasedBy: release) {
            hasPendingFrame(at: .now())
          }
        } else {
          return
        }
        currentInstant = .now()
        continue
      }

      await waitForNextFrameRequest(releasedBy: release) {
        hasPendingFrame(at: .now())
      }
      currentInstant = .now()
    }
  }
}

extension FrameScheduler: AnimationAwareInvalidating {
  package func requestInvalidation(
    of identities: Set<Identity>,
    animation: AnimationRequest,
    batchID: AnimationBatchID?,
    isContinuous: Bool,
    customValues: [ObjectIdentifier: AnyHashableSendable],
    tracksVelocity: Bool
  ) {
    coalescingLock.withLock { state in
      if state.pendingCauses.contains(.invalidation) { state.pendingMergedInvalidationCount += 1 }
      state.pendingCauses.insert(.invalidation)
      state.invalidatedIdentities.formUnion(identities)
      state.pendingIntentRequestCount += 1
      state.invalidationRequestGeneration &+= 1
      AnimationInvalidationSegments.append(
        AnimationInvalidationSegment(
          identities: identities,
          animationRequest: animation,
          animationBatchID: batchID,
          isContinuous: isContinuous,
          customValues: customValues,
          tracksVelocity: tracksVelocity
        ),
        to: &state.pendingAnimationSegments
      )
      if let batchID, !state.pendingObservedAnimationBatchIDs.contains(batchID) {
        state.pendingObservedAnimationBatchIDs.append(batchID)
      }
    }
    notifyPendingFrameRequestWaiters()
    wakeHandlerLock.withLockUnchecked { $0 }?()
  }
}

extension FrameScheduler: CommittedFrameCostRecording {
  package func recordCommittedFrame(cost: Duration, at instant: MonotonicInstant) {
    coalescingLock.withLock { state in
      state.ewmaFrameCost = max(cost, .zero) / 2 + state.ewmaFrameCost / 2
      state.lastCommitAcknowledgedAt = instant
    }
  }
}

extension FrameScheduler: CancelledFrameIntentReplaying {
  package func replayCancelledFrameIntent(_ frame: ScheduledFrame) {
    let carriesInvalidationIntent =
      frame.causes.contains(.invalidation)
      || !frame.invalidatedIdentities.isEmpty
      || frame.hasExplicitAnimationTransactions
    guard carriesInvalidationIntent else {
      return
    }

    coalescingLock.withLock { state in
      state.pendingCauses.insert(.invalidation)
      state.invalidatedIdentities.formUnion(frame.invalidatedIdentities)
      state.pendingIntentRequestCount += 1
      // A cancelled frame is older than intent already pending at replay time.
      // Restore it first, then reapply the pending segments so newer intent
      // wins only for exact contested identities.
      let newerSegments = state.pendingAnimationSegments
      let newerObservedBatchIDs = state.pendingObservedAnimationBatchIDs
      state.pendingAnimationSegments = frame.animationSegments
      for segment in newerSegments {
        AnimationInvalidationSegments.append(
          segment,
          to: &state.pendingAnimationSegments
        )
      }

      state.pendingObservedAnimationBatchIDs.removeAll(keepingCapacity: true)
      let observedBatchIDs =
        frame.liveAnimationBatchIDs
        + frame.supersededAnimationBatchIDs
        + newerObservedBatchIDs
      for batchID in observedBatchIDs
      where !state.pendingObservedAnimationBatchIDs.contains(batchID) {
        state.pendingObservedAnimationBatchIDs.append(batchID)
      }
    }
    notifyPendingFrameRequestWaiters()
    wakeHandlerLock.withLockUnchecked { $0 }?()
  }
}
