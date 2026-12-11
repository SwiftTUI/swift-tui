import SwiftTUICore

/// Raw, self-contained inputs for one frame's diagnostics, captured at the emit
/// point. Carries already-computed `Sendable` pipeline products plus the few
/// run-loop-resolved scalars that cannot be recomputed downstream (drained
/// input counts, eligibility blockers, animation-controller state). Holds no
/// formatting or derived fields. The profiling product turns this into a
/// `FrameDiagnosticRecord`.
@_spi(Runners) public enum RuntimeFrameSample: Sendable {
  case committed(CommittedFrameSample)
  case zeroArtifact(ZeroArtifactFrameSample)
  case elided(ElidedFrameSample)
}

/// Inputs for an off-screen-elided frame.
/// Like ``ZeroArtifactFrameSample``, it produces no pipeline artifacts.
/// However, the frame ran its reduced commit and is distinct.
/// The reduced commit fires completions and advances animation state.
/// The runtime records the frame as `elided`, not as cancelled or dropped.
/// The emit point captures the animation-controller scalars after the reduced commit publishes the advanced live state.
@_spi(Runners) public struct ElidedFrameSample: Sendable {
  package var frameNumber: Int
  package var scheduledFrame: ScheduledFrame
  package var desiredGeneration: RenderIntentOrdinal
  package var coalescedEventBatches: Int
  package var coalescedWakeCauses: Set<WakeCause>
  package var intentRequestCount: Int
  package var animationControllerActiveAnimationCount: Int
  package var animationControllerHasPendingWork: Bool
  package var cancelledRenderCount: Int
  package var timings: ElidedFrameTimings

  package init(
    frameNumber: Int,
    scheduledFrame: ScheduledFrame,
    desiredGeneration: RenderIntentOrdinal,
    coalescedEventBatches: Int,
    coalescedWakeCauses: Set<WakeCause>,
    intentRequestCount: Int,
    animationControllerActiveAnimationCount: Int,
    animationControllerHasPendingWork: Bool,
    cancelledRenderCount: Int,
    timings: ElidedFrameTimings = .empty
  ) {
    self.frameNumber = frameNumber
    self.scheduledFrame = scheduledFrame
    self.desiredGeneration = desiredGeneration
    self.coalescedEventBatches = coalescedEventBatches
    self.coalescedWakeCauses = coalescedWakeCauses
    self.intentRequestCount = intentRequestCount
    self.animationControllerActiveAnimationCount = animationControllerActiveAnimationCount
    self.animationControllerHasPendingWork = animationControllerHasPendingWork
    self.cancelledRenderCount = cancelledRenderCount
    self.timings = timings
  }
}

/// Inputs for a normally committed frame.
///
/// The render-intent coalescing numbers are flattened in (rather than carrying
/// the run-loop-nested `RenderIntentCoalescingDiagnostics`) so the sample stays
/// a free, non-generic value type.
@_spi(Runners) public struct CommittedFrameSample: Sendable {
  package var frameNumber: Int
  package var scheduledFrame: ScheduledFrame
  package var diagnostics: FrameDiagnostics
  package var desiredGeneration: RenderIntentOrdinal
  package var newestDesiredAtTailResult: UInt64
  package var coalescedEventBatches: Int
  package var coalescedWakeCauses: Set<WakeCause>
  package var intentRequestCount: Int
  package var focusSyncRerenders: Int
  package var animationControllerActiveAnimationCount: Int
  package var animationControllerHasPendingWork: Bool
  package var cancelledRenderCount: Int
  package var inputEventsQueuedDuringRenderSuspension: Int
  package var dropEligibilityBlockers: Set<FrameDropEligibility.Blocker>
  package var completedFrameDropDecision: CompletedFrameDropDecision?
  package var presentationMetrics: PresentationMetrics
  package var presentationDuration: Duration
  /// The inputs this frame answered — how many, and the arrival edges that
  /// bracket them. `nil` for a frame that answered none (a deadline-driven
  /// animation or momentum tick).
  package var answeredInputs: AnsweredInputs?
  /// The frame clock reading taken at commit, paired with `answeredInputs` to
  /// produce the two input→commit latency columns. Sampled through
  /// `RunLoop.frameClock` so a virtual-clock test is deterministic.
  package var commitInstant: MonotonicInstant
  /// The instant this frame animated to. Equal to `consumedAt` under the
  /// sampled-clock rule unless the non-decreasing guard held it at the
  /// previous frame's instant; published so `frame_instant_lag_ms` can show
  /// the relationship directly rather than by inference (STUI-618).
  package var frameInstant: MonotonicInstant
  /// The `RunLoop.frameClock` reading the frame was consumed at.
  package var consumedAt: MonotonicInstant
  /// The previous acquisition's frame instant, for `animation_time_delta_ms`.
  /// `nil` on the session's first frame.
  package var previousFrameInstant: MonotonicInstant?
  /// Ingress counters since the previous committed frame and the pump's
  /// state at this frame's acquisition (STUI-618).
  package var ingress: IngressFrameSample
  /// Rows realized and list layouts derived during this frame, when the
  /// collection probes are armed. Both `nil` in an unarmed release run.
  package var collectionProbes: CollectionProbeSample
  /// The frame's scroll-translation candidate (R2.2), when the presented
  /// frame's scroll ledger described a pure single-route vertical shift
  /// against the previously presented frame. `nil` otherwise.
  package var translationCandidate: ScrollTranslationCandidate?
  /// The frame's committed-products translation candidate (R3.2a), produced
  /// in the frame tail from committed placed products. `nil` otherwise.
  package var committedTranslation: CommittedScrollTranslation?

  package init(
    frameNumber: Int,
    scheduledFrame: ScheduledFrame,
    diagnostics: FrameDiagnostics,
    desiredGeneration: RenderIntentOrdinal,
    coalescedEventBatches: Int,
    coalescedWakeCauses: Set<WakeCause>,
    intentRequestCount: Int,
    focusSyncRerenders: Int,
    animationControllerActiveAnimationCount: Int,
    animationControllerHasPendingWork: Bool,
    cancelledRenderCount: Int,
    inputEventsQueuedDuringRenderSuspension: Int,
    dropEligibilityBlockers: Set<FrameDropEligibility.Blocker>,
    completedFrameDropDecision: CompletedFrameDropDecision?,
    presentationMetrics: PresentationMetrics,
    presentationDuration: Duration,
    answeredInputs: AnsweredInputs? = nil,
    commitInstant: MonotonicInstant = .zero,
    frameInstant: MonotonicInstant = .zero,
    consumedAt: MonotonicInstant = .zero,
    previousFrameInstant: MonotonicInstant? = nil,
    ingress: IngressFrameSample = .init(),
    collectionProbes: CollectionProbeSample = .init(
      realizedRows: nil,
      listLayoutDerivations: nil
    ),
    translationCandidate: ScrollTranslationCandidate? = nil,
    committedTranslation: CommittedScrollTranslation? = nil,
    newestDesiredAtTailResult: RenderGeneration? = nil
  ) {
    self.frameNumber = frameNumber
    self.scheduledFrame = scheduledFrame
    self.diagnostics = diagnostics
    self.desiredGeneration = desiredGeneration
    // This one column holds two counters. A frame that the cancellable path
    // committed reports a render generation here; a synchronous frame reports
    // its intent ordinal. The raw numbers meet here, at the edge of the
    // diagnostics record, and nowhere before it.
    self.newestDesiredAtTailResult =
      newestDesiredAtTailResult?.rawValue ?? desiredGeneration.rawValue
    self.coalescedEventBatches = coalescedEventBatches
    self.coalescedWakeCauses = coalescedWakeCauses
    self.intentRequestCount = intentRequestCount
    self.focusSyncRerenders = focusSyncRerenders
    self.animationControllerActiveAnimationCount = animationControllerActiveAnimationCount
    self.animationControllerHasPendingWork = animationControllerHasPendingWork
    self.cancelledRenderCount = cancelledRenderCount
    self.inputEventsQueuedDuringRenderSuspension = inputEventsQueuedDuringRenderSuspension
    self.dropEligibilityBlockers = dropEligibilityBlockers
    self.completedFrameDropDecision = completedFrameDropDecision
    self.presentationMetrics = presentationMetrics
    self.presentationDuration = presentationDuration
    self.answeredInputs = answeredInputs
    self.commitInstant = commitInstant
    self.frameInstant = frameInstant
    self.consumedAt = consumedAt
    self.previousFrameInstant = previousFrameInstant
    self.ingress = ingress
    self.collectionProbes = collectionProbes
    self.translationCandidate = translationCandidate
    self.committedTranslation = committedTranslation
  }
}

/// Inputs for a frame that produced no pipeline artifacts: it ended cancelled
/// before start, dropped completed, or skipped for a stale baseline, and
/// `ending` says which. The string fields are run-loop facts (enum raw values
/// and fixed policy tags), captured verbatim at the emit point.
@_spi(Runners) public struct ZeroArtifactFrameSample: Sendable {
  package var frameNumber: Int
  package var scheduledFrame: ScheduledFrame
  package var desiredGeneration: RenderIntentOrdinal
  package var coalescedEventBatches: Int
  package var coalescedWakeCauses: Set<WakeCause>
  package var intentRequestCount: Int
  package var renderGeneration: RenderGeneration
  package var runtimeIssues: [RuntimeIssue]
  package var staleFramePolicy: String
  package var ending: FrameEnding
  package var newestDesiredAtTailResult: UInt64
  package var animationControllerActiveAnimationCount: Int
  package var animationControllerHasPendingWork: Bool
  package var cancelledRenderCount: Int
  package var inputEventsQueuedDuringRenderSuspension: Int
  package var dropEligibilityBlockers: Set<FrameDropEligibility.Blocker>
  package var dropDecision: String
  package var dropGeneration: UInt64?
  package var newestDesiredAtDrop: UInt64?
  package var dropReconciliationMode: String
  package var dropReconciliationEffects: String

  package init(
    frameNumber: Int,
    scheduledFrame: ScheduledFrame,
    desiredGeneration: RenderIntentOrdinal,
    coalescedEventBatches: Int,
    coalescedWakeCauses: Set<WakeCause>,
    intentRequestCount: Int,
    renderGeneration: RenderGeneration,
    runtimeIssues: [RuntimeIssue],
    staleFramePolicy: String,
    ending: FrameEnding,
    newestDesiredAtTailResult: UInt64,
    animationControllerActiveAnimationCount: Int,
    animationControllerHasPendingWork: Bool,
    cancelledRenderCount: Int,
    inputEventsQueuedDuringRenderSuspension: Int,
    dropEligibilityBlockers: Set<FrameDropEligibility.Blocker>,
    dropDecision: String,
    dropGeneration: UInt64?,
    newestDesiredAtDrop: UInt64?,
    dropReconciliationMode: String,
    dropReconciliationEffects: String
  ) {
    self.frameNumber = frameNumber
    self.scheduledFrame = scheduledFrame
    self.desiredGeneration = desiredGeneration
    self.coalescedEventBatches = coalescedEventBatches
    self.coalescedWakeCauses = coalescedWakeCauses
    self.intentRequestCount = intentRequestCount
    self.renderGeneration = renderGeneration
    self.runtimeIssues = runtimeIssues
    self.staleFramePolicy = staleFramePolicy
    self.ending = ending
    self.newestDesiredAtTailResult = newestDesiredAtTailResult
    self.animationControllerActiveAnimationCount = animationControllerActiveAnimationCount
    self.animationControllerHasPendingWork = animationControllerHasPendingWork
    self.cancelledRenderCount = cancelledRenderCount
    self.inputEventsQueuedDuringRenderSuspension = inputEventsQueuedDuringRenderSuspension
    self.dropEligibilityBlockers = dropEligibilityBlockers
    self.dropDecision = dropDecision
    self.dropGeneration = dropGeneration
    self.newestDesiredAtDrop = newestDesiredAtDrop
    self.dropReconciliationMode = dropReconciliationMode
    self.dropReconciliationEffects = dropReconciliationEffects
  }
}
