import SwiftTUICore
import SwiftTUIViews

/// Monotonic count of frame commits published to live state.
///
/// One instance per renderer. Every `FrameHeadTransaction` captures the value
/// at prepare time and bumps it on commit; a mismatch at a later restore point
/// means a SIBLING frame committed after this head's baseline checkpoint was
/// captured, so that baseline is stale: restoring it (or this head's prepared
/// checkpoint) would rewind the sibling's committed effects — node membership
/// rides the whole-index checkpoint restore, so a subtree the sibling minted
/// (with its running tasks and `@State`) would be evicted from the live graph
/// while its closures stay bound to the orphaned nodes (the gallery Life-tab
/// revisit freeze: an input frame completed around a tab-revisit commit was
/// dropped and its stale baseline restore orphaned the fresh tab's auto-tick
/// state box, leaving a permanent empty-frame invalidation loop).
@MainActor
package final class FrameCommitSequence {
  /// One reading of the sequence. A reading can only be compared with another
  /// reading: two readings are equal exactly when no frame committed between
  /// them. The number inside is not exposed, so a reading cannot be mixed with
  /// a render generation or with any other frame counter.
  package struct Reading: Equatable, Sendable {
    private var commitCount: UInt64 = 0

    /// The reading after one more commit. Wraps at the top of the range.
    func afterCommit() -> Reading {
      var reading = self
      reading.commitCount &+= 1
      return reading
    }
  }

  package private(set) var value = Reading()

  package init() {}

  package func bump() {
    value = value.afterCommit()
  }
}

/// Run of consecutive completed frames dropped visual-only. One instance per
/// renderer (a reference box shared by every copy of the renderer struct);
/// feeds the forward-progress guard in ``CompletedFramePolicy/decide``.
@MainActor
final class VisualOnlyDropRunCounter {
  private(set) var count = 0

  func recordDrop() {
    count += 1
  }

  func recordCommit() {
    count = 0
  }
}

/// Selects execution-strategy-specific work when preparing a frame head.
package enum FrameHeadMode {
  /// Synchronous one-shot render: captures no checkpoints and no worker-safe
  /// indexed-child snapshot, because a one-shot head is never discarded and
  /// its frame tail runs synchronously on the main actor.
  case oneShot
  /// Asynchronous render: captures the live-state checkpoint bundle and the
  /// worker-safe indexed-child snapshot. Both asynchronous strategies use this
  /// mode, the one that can cancel a queued tail and the one that cannot. The
  /// checkpoints let the head stay suspended while the tail runs, and let it
  /// be discarded when its frame does not commit.
  case checkpointed
}

/// The non-graph checkpoint bundle captured for a checkpointed frame head.
///
/// Present only on drafts prepared with `FrameHeadMode.checkpointed`; a
/// one-shot draft carries `nil`. The graph checkpoint is owned by
/// ``ViewGraphFrameDraft``.
package struct FrameHeadCheckpoints {
  /// Previous-frame selector memory only. Current-frame resolve inputs are
  /// carried by the prepared head and overwritten by the next frame.
  let baselineFrameState: FrameResolveState.Checkpoint
  /// Current-frame input box contents visible to retained evaluator closures.
  let baselineFrameInputs: FrameResolveInputBox.Checkpoint
  /// Prepared selector state captured after resolve, restored only while
  /// previewing or committing this draft.
  let preparedFrameState: FrameResolveState.Checkpoint
  /// Prepared frame input box contents captured after resolve, restored only
  /// while previewing or committing this draft.
  let preparedFrameInputs: FrameResolveInputBox.Checkpoint
}

@MainActor
package final class FrameHeadTransaction {
  package let graphDraft: ViewGraphFrameDraft
  package let registrationDraft: FrameHeadRegistrationDraft
  package let presentationPortalDraft: PresentationPortalDraft
  package let observationDraft: ObservationBridgeDraft?
  package let animationDraft: AnimationFrameDraft
  private let elidedFrameTimingRecorder: ElidedFrameTimingRecorder
  private let frameHeadTimingRecorder: FrameHeadTimingRecorder
  package let checkpoints: FrameHeadCheckpoints?

  private let viewGraph: ViewGraph
  private let frameState: FrameResolveState
  private let frameInputs: FrameResolveInputBox
  private let commitSequence: FrameCommitSequence
  private let baselineCommitSequence: FrameCommitSequence.Reading
  private var didCommit = false
  private var didDiscard = false
  // After the first rollback to baseline, live @State writes may happen while
  // the async tail is still running. Later restores must keep those writes.
  private var hasSuspendedPreparedState = false

  package init(
    viewGraph: ViewGraph,
    frameState: FrameResolveState,
    frameInputs: FrameResolveInputBox,
    graphDraft: ViewGraphFrameDraft,
    registrationDraft: FrameHeadRegistrationDraft,
    presentationPortalDraft: PresentationPortalDraft,
    observationDraft: ObservationBridgeDraft?,
    animationDraft: AnimationFrameDraft,
    elidedFrameTimingRecorder: ElidedFrameTimingRecorder,
    frameHeadTimingRecorder: FrameHeadTimingRecorder,
    checkpoints: FrameHeadCheckpoints?,
    commitSequence: FrameCommitSequence
  ) {
    self.viewGraph = viewGraph
    self.frameState = frameState
    self.frameInputs = frameInputs
    self.graphDraft = graphDraft
    self.registrationDraft = registrationDraft
    self.presentationPortalDraft = presentationPortalDraft
    self.observationDraft = observationDraft
    self.animationDraft = animationDraft
    self.elidedFrameTimingRecorder = elidedFrameTimingRecorder
    self.frameHeadTimingRecorder = frameHeadTimingRecorder
    self.checkpoints = checkpoints
    self.commitSequence = commitSequence
    baselineCommitSequence = commitSequence.value
  }

  /// True when another frame committed to live state after this head's
  /// baseline checkpoints were captured. Restoring this head's baseline (or
  /// materializing its prepared state) would rewind that sibling commit, so
  /// stale heads must be skipped without touching live state.
  package var baselineIsStale: Bool {
    commitSequence.value != baselineCommitSequence
  }

  /// Commits the rendered-frame draft transaction: fires deferred animation
  /// completions, publishes advanced animation/observation/portal/graph state
  /// to live, and returns registration diagnostics.
  package func commit() -> RuntimeRegistrationDiagnostics {
    commitSubDrafts(measuringWith: nil)
  }

  /// Commits the frame-head draft transaction for an ELIDED frame — fires
  /// deferred animation completions and publishes advanced
  /// animation/observation/portal/graph state to live — WITHOUT a rendering
  /// tail or presentation.
  ///
  /// Same single commit body as ``commit()``, with the elided-frame timing
  /// recorder measuring the two heavyweight steps. Precondition: the caller
  /// must NOT run finalizeFrame/commitEffectsBuilder/present afterward.
  package func commitElided() -> RuntimeRegistrationDiagnostics {
    commitSubDrafts(measuringWith: elidedFrameTimingRecorder)
  }

  /// The one commit body behind ``commit()`` and ``commitElided()`` (F177):
  /// the four sub-drafts publish in a load-bearing order (graph
  /// registrations → observation → portal → animation). `recorder` is
  /// non-nil only on the elided path, which wraps the two heavyweight steps
  /// in its timing measurements.
  private func commitSubDrafts(
    measuringWith recorder: ElidedFrameTimingRecorder?
  ) -> RuntimeRegistrationDiagnostics {
    precondition(!didCommit && !didDiscard)
    let diagnostics: RuntimeRegistrationDiagnostics
    if let recorder {
      diagnostics = recorder.measure(.commitRuntimeRegistrations) {
        graphDraft.commitElidedRuntimeRegistrations(from: viewGraph)
      }
    } else {
      diagnostics = graphDraft.commitRuntimeRegistrations(from: viewGraph)
    }
    observationDraft?.commit()
    presentationPortalDraft.commit()
    if let recorder {
      recorder.measure(.animationCommit) {
        animationDraft.commit()
      }
    } else {
      animationDraft.commit()
    }
    didCommit = true
    commitSequence.bump()
    return diagnostics
  }

  package func materializePreparedState() {
    materializePreparedState(carryingBaselineStateMutations: false)
  }

  /// Suspends the prepared state for a suspension point inside the layout
  /// stage when it retires an owner the committed baseline still holds, and
  /// reports whether it did. The prepared graph is recorded first, so content
  /// the inline layout realized joins its checkpoint; then the committed
  /// baseline is the live graph while other main-actor work runs. A prepared
  /// graph that retires nothing stays live: every owner that work can reach
  /// is in it, and the stage's final suspension carries its writes back.
  package func suspendPreparedStateForLayoutSuspension() -> Bool {
    precondition(!didCommit && !didDiscard)
    guard checkpoints != nil,
      graphDraft.liveGraphRetiresBaselineOwner(in: viewGraph)
    else {
      return false
    }
    recordPreparedGraphState()
    suspendPreparedState()
    return true
  }

  /// Re-materializes the prepared state after a layout-stage suspension,
  /// holding the baseline writes made meanwhile for the next baseline
  /// restore, which re-applies them.
  package func materializePreparedStateAfterLayoutSuspension() {
    materializePreparedState(carryingBaselineStateMutations: true)
  }

  private func materializePreparedState(carryingBaselineStateMutations: Bool) {
    precondition(!didCommit && !didDiscard)
    guard let checkpoints else {
      return
    }
    elidedFrameTimingRecorder.measure(.graphCheckpointRestore) {
      frameHeadTimingRecorder.measure(.graphCheckpointRestore) {
        graphDraft.materializePreparedState(
          in: viewGraph,
          preservingCurrentStateMutations: hasSuspendedPreparedState,
          carryingBaselineStateMutations: carryingBaselineStateMutations
        )
      }
    }
    observationDraft?.resumeRecording()
    elidedFrameTimingRecorder.measure(.resolveCheckpointRestore) {
      frameHeadTimingRecorder.measure(.resolveCheckpointRestore) {
        frameState.restoreCheckpoint(checkpoints.preparedFrameState)
        frameInputs.restoreCheckpoint(checkpoints.preparedFrameInputs)
      }
    }
  }

  package func recordPreparedGraphState() {
    precondition(!didCommit && !didDiscard)
    guard checkpoints != nil else {
      return
    }
    graphDraft.recordPreparedCheckpoint(from: viewGraph)
  }

  /// Runs `work` with this head's prepared state live and keeps what it did:
  /// the prepared state is materialized, `work` runs, its graph effects join
  /// the prepared checkpoint, and the committed baseline is live again on
  /// return. `work` must not suspend, so no other main-actor work observes
  /// the uncommitted graph.
  ///
  /// For graph work that runs after the head while the head is suspended
  /// (late-preference reconciliation in the asynchronous frame tail). Run
  /// against the baseline instead, that work resolves against the previous
  /// frame's graph and resolve inputs, and the commit's restore of the
  /// prepared checkpoint then discards every node, handler record and queued
  /// publication it produced.
  ///
  /// Returns `nil` without running `work` when a sibling frame committed
  /// after this head's baseline was captured: a stale head is skipped without
  /// touching live state, and neither checkpoint may be restored over the
  /// sibling's commit. A one-shot head has no checkpoints and no suspension,
  /// so `work` runs in place.
  package func withPreparedStateLive<Result>(_ work: () -> Result) -> Result? {
    precondition(!didCommit && !didDiscard)
    guard checkpoints != nil else {
      return work()
    }
    guard !baselineIsStale else {
      return nil
    }
    materializePreparedState()
    let result = work()
    recordPreparedGraphState()
    suspendPreparedState()
    return result
  }

  package func suspendPreparedState() {
    precondition(!didCommit && !didDiscard)
    guard let checkpoints else {
      return
    }
    elidedFrameTimingRecorder.measure(.graphCheckpointRestore) {
      frameHeadTimingRecorder.measure(.graphCheckpointRestore) {
        graphDraft.restoreBaselineState(
          in: viewGraph,
          preservingCurrentStateMutations: hasSuspendedPreparedState
        )
      }
    }
    observationDraft?.suspendRecording()
    elidedFrameTimingRecorder.measure(.resolveCheckpointRestore) {
      frameHeadTimingRecorder.measure(.resolveCheckpointRestore) {
        frameState.restoreCheckpoint(checkpoints.baselineFrameState)
        frameInputs.restoreCheckpoint(checkpoints.baselineFrameInputs)
      }
    }
    hasSuspendedPreparedState = true
  }

  package func measureElidedCommit<Value>(_ operation: () -> Value) -> Value {
    elidedFrameTimingRecorder.measure(.commit, operation)
  }

  package var headTimings: FrameHeadTimings {
    frameHeadTimingRecorder.snapshot
  }

  package func measureHeadTiming<Value>(
    _ field: FrameHeadTimingField,
    _ operation: () -> Value
  ) -> Value {
    frameHeadTimingRecorder.measure(field, operation)
  }

  package func discard() {
    precondition(!didCommit && !didDiscard)
    guard let checkpoints else {
      preconditionFailure(
        "Cannot abort a one-shot frame head — it has no checkpoints."
      )
    }
    registrationDraft.discard()
    // A stale head's baseline predates a sibling frame's commit, so restoring
    // the GRAPH checkpoint would rewind that commit — evicting subtrees the
    // sibling minted while their `@State`/task closures stay bound to the
    // orphaned nodes. The head is suspended at every discard site, so live
    // graph state already reflects the baseline plus the sibling commits:
    // discarding the pending graph draft without a restore leaves it exactly
    // as the last commit left it.
    if baselineIsStale {
      graphDraft.discardWithoutRestore()
    } else {
      graphDraft.discard(
        from: viewGraph,
        preservingCurrentStateMutations: hasSuspendedPreparedState
      )
    }
    // The resolve-selector restore always runs: it returns the invalidations
    // this head consumed at prepare to the pending state, so the replayed
    // intent re-renders them. For a stale head this can also re-pend
    // invalidations a sibling commit already served — a benign extra
    // re-render (over-invalidation is the safe direction); skipping it eats
    // the pending set and the replay renders nothing.
    frameState.restoreCheckpoint(checkpoints.baselineFrameState)
    frameInputs.restoreCheckpoint(checkpoints.baselineFrameInputs)
    presentationPortalDraft.discard()
    observationDraft?.discard()
    animationDraft.discard()
    didDiscard = true
  }

  package func draftDropEligibilityBlockers() -> Set<FrameDropEligibility.Blocker> {
    registrationDraft.draftDropEligibilityBlockers()
      .union(animationDraft.frameDropEligibilityBlockers)
  }
}

/// Checkpointed main-actor frame head prepared before tail work starts.
///
/// A draft owns preview resolve-side state that can be discarded only if the
/// corresponding tail job is still queued. Once the tail starts, ordered commit
/// decides whether its completed candidate can commit or be dropped.
package struct FrameHeadDraft {
  var clock: ContinuousClock?
  var renderGeneration: RenderGeneration
  var transaction: FrameHeadTransaction
  var resolveContext: ResolveContext
  var graphRootIdentity: Identity
  var frameContext: FrameContext
  var frameTailInput: FrameTailInput
  var runtimeIssues: [RuntimeIssue]
  var animationTimestamp: MonotonicInstant
  var resolveDuration: Duration
  var capturedSubviewFallbacks: [CapturedSubviewArchiveCommitRefresh]

  /// This frame's sampled tree: the resolved tree with the animation samples
  /// applied. The canonical tree is `frameTailInput.canonicalResolved`.
  ///
  /// Projected onto the tail input rather than stored alongside it. The two
  /// were separate stored properties holding the same value, seeded from one
  /// source at construction and then hand-synced — animation injection wrote
  /// the pair three times in one function, and a worker snapshot rewrote both
  /// again. Nothing checked they agreed, and consumers read whichever was
  /// nearer: the tail coordinator reads `draft.sampledResolved` and
  /// `draft.frameTailInput` in adjacent arguments of the same call.
  var sampledResolved: ResolvedNode {
    get { frameTailInput.sampledResolved }
    set { frameTailInput.sampledResolved = newValue }
  }

  var graphDraft: ViewGraphFrameDraft { transaction.graphDraft }
  var animationDraft: AnimationFrameDraft { transaction.animationDraft }
  @MainActor var headTimings: FrameHeadTimings { transaction.headTimings }
}
