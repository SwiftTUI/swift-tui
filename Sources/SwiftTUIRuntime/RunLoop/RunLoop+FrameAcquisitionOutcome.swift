import SwiftTUICore

extension RunLoop {
  /// Outcome of the async artifact-acquisition strategy for one focus-sync
  /// iteration. A `.rendered` outcome carries a committed frame; `.skipped`
  /// reports that the frame ended cancelled before start, dropped completed,
  /// or skipped for a stale baseline, and the enclosing
  /// frame must be abandoned without invoking the shared per-frame body;
  /// `.elided` reports that the off-screen elision gate fired — the reduced
  /// commit already ran (firing completions and publishing animation state),
  /// so the frame must reschedule the next deadline and emit its diagnostic
  /// without running the tail or presenting.
  enum FrameAcquisitionOutcome {
    case rendered(FrameArtifacts, CompletedFrameDropDecision?, HostGeometryStamp?, UInt64?)
    case skipped
    case elided
  }

  /// Does the run loop's bookkeeping for the ending of one cancellable frame,
  /// and says what the frame loop acquired.
  ///
  /// Each ending has its own arm. A new ending does not compile until it has
  /// one, so it cannot fall into the bookkeeping of another ending.
  func recordCancellableFrameEnding(
    _ renderOutcome: CancellableRenderOutcome,
    scheduledFrame: ScheduledFrame,
    renderIntentDiagnostics: RenderIntentCoalescingDiagnostics,
    renderedFrames: Int,
    convergence: FocusSyncConvergenceState,
    geometry: HostGeometryStamp?
  ) -> FrameAcquisitionOutcome {
    switch renderOutcome {
    case .committed(let frame):
      // No reset here: a COMPLETED convergence pass can still belong to a
      // frame that a later pass abandons, and resetting per pass lets an
      // input frame's multi-pass convergence stretch the pre-start cancel
      // run past the bound. The reset for genuinely applied frames lives in
      // `applyAcquiredFrame`.
      return .rendered(
        frame.artifacts,
        frame.completedFrameDropDecision,
        geometry,
        frame.newestDesiredGeneration.rawValue
      )
    case .elided:
      // The elided commit published state — progress happened.
      consecutivePreStartCancelCount = 0
      return .elided
    case .cancelledBeforeStart(let frame):
      // Only this ending counts toward the forward-progress bound.
      consecutivePreStartCancelCount += 1
      recordCancelledFrame(
        frame,
        ending: .cancelledBeforeStart,
        scheduledFrame: scheduledFrame,
        renderIntentDiagnostics: renderIntentDiagnostics,
        renderedFrames: renderedFrames,
        convergence: convergence
      )
      return .skipped
    case .skippedStaleBaseline(let frame):
      // A stale-baseline skip means a sibling frame committed (progress
      // happened), so it resets the pre-start cancel run.
      consecutivePreStartCancelCount = 0
      recordCancelledFrame(
        frame,
        ending: .skippedStaleBaseline,
        scheduledFrame: scheduledFrame,
        renderIntentDiagnostics: renderIntentDiagnostics,
        renderedFrames: renderedFrames,
        convergence: convergence
      )
      return .skipped
    case .droppedCompleted(let frame, let decision):
      defer { reportNewSoundnessProbeViolations() }
      // The tail ran to completion — the pre-start cancel run is broken.
      // Drop starvation is separately bounded by `progress_starvation`.
      consecutivePreStartCancelCount = 0
      reportRuntimeIssues(frame.runtimeIssues)
      deferCarriedLifecycle(convergence.lifecycleCarryForward)
      replayCancelledFrameIntent(scheduledFrame)
      emitDroppedCompletedFrame(
        renderedFrames: renderedFrames,
        scheduledFrame: scheduledFrame,
        renderIntentDiagnostics: renderIntentDiagnostics,
        renderGeneration: frame.renderGeneration,
        newestDesiredGeneration: frame.newestDesiredGeneration,
        decision: decision,
        runtimeIssues: frame.runtimeIssues,
        animationControllerActiveAnimationCount: renderer
          .internalAnimationController.activeAnimationCount,
        animationControllerHasPendingWork: renderer
          .internalAnimationController.lastTickResult.hasPendingWork
      )
      recordSkippedFrameProgress(
        renderedFrames: renderedFrames,
        renderIntentDiagnostics: renderIntentDiagnostics,
        renderGeneration: frame.renderGeneration,
        ending: .droppedCompleted
      )
      return .skipped
    }
  }

  /// The bookkeeping that a cancel before start and a stale-baseline skip
  /// share: the head was abandoned, so the frame intent is replayed and the
  /// frame is counted and logged as cancelled. `ending` says which of the two
  /// it was.
  private func recordCancelledFrame(
    _ frame: CancellableRenderOutcome.UncommittedFrame,
    ending: FrameEnding,
    scheduledFrame: ScheduledFrame,
    renderIntentDiagnostics: RenderIntentCoalescingDiagnostics,
    renderedFrames: Int,
    convergence: FocusSyncConvergenceState
  ) {
    defer { reportNewSoundnessProbeViolations() }
    reportRuntimeIssues(frame.runtimeIssues)
    deferCarriedLifecycle(convergence.lifecycleCarryForward)
    cancelledRenderCount += 1
    replayCancelledFrameIntent(scheduledFrame)
    emitCancelledFrameTail(
      renderedFrames: renderedFrames,
      scheduledFrame: scheduledFrame,
      renderIntentDiagnostics: renderIntentDiagnostics,
      renderGeneration: frame.renderGeneration,
      runtimeIssues: frame.runtimeIssues,
      ending: ending,
      newestDesiredGeneration: frame.newestDesiredGeneration,
      animationControllerActiveAnimationCount: renderer
        .internalAnimationController.activeAnimationCount,
      animationControllerHasPendingWork: renderer
        .internalAnimationController.lastTickResult.hasPendingWork
    )
    recordSkippedFrameProgress(
      renderedFrames: renderedFrames,
      renderIntentDiagnostics: renderIntentDiagnostics,
      renderGeneration: frame.renderGeneration,
      ending: ending
    )
  }

  @MainActor
  func replayCancelledFrameIntent(_ frame: ScheduledFrame) {
    guard let scheduler = scheduler as? any CancelledFrameIntentReplaying else {
      return
    }
    scheduler.replayCancelledFrameIntent(frame)
  }

  func completedFrameAdditionalDropBlockers(
    artifacts: FrameArtifacts,
    scheduledFrame: ScheduledFrame
  ) -> Set<FrameDropEligibility.Blocker> {
    var blockers = renderer.internalAnimationController.frameDropEligibilityBlockers
    if scheduledFrame.hasExplicitAnimationTransactions {
      blockers.insert(.animationTransaction)
    }
    if artifacts.semanticSnapshot.focusRegions != latestSemanticSnapshot.focusRegions {
      blockers.insert(.focusGraph)
    }
    if artifacts.semanticSnapshot.scrollRoutes != latestSemanticSnapshot.scrollRoutes
      || artifacts.semanticSnapshot.scrollTargets != latestSemanticSnapshot.scrollTargets
      || artifacts.semanticSnapshot.selectionRoutes != latestSemanticSnapshot.selectionRoutes
    {
      blockers.insert(.scrollSync)
    }
    return blockers
  }

  func completedFrameHasStableInteractionRouting(
    artifacts: FrameArtifacts
  ) -> Bool {
    let snapshot = artifacts.semanticSnapshot
    return snapshot.interactionRegions == latestSemanticSnapshot.interactionRegions
      && snapshot.focusRegions == latestSemanticSnapshot.focusRegions
      && snapshot.accessibilityActionRegions == latestSemanticSnapshot.accessibilityActionRegions
      && snapshot.navigationRoutes == latestSemanticSnapshot.navigationRoutes
      && snapshot.scrollRoutes == latestSemanticSnapshot.scrollRoutes
      && snapshot.scrollTargets == latestSemanticSnapshot.scrollTargets
      && snapshot.selectionRoutes == latestSemanticSnapshot.selectionRoutes
      && snapshot.namedCoordinateSpaces == latestSemanticSnapshot.namedCoordinateSpaces
  }

  private func recordSkippedFrameProgress(
    renderedFrames: Int,
    renderIntentDiagnostics: RenderIntentCoalescingDiagnostics,
    renderGeneration: RenderGeneration,
    ending: FrameEnding
  ) {
    progressProbe?.record(
      .frameSkipped,
      frameNumber: renderedFrames + 1,
      desiredGeneration: renderIntentDiagnostics.desiredGeneration,
      renderGeneration: renderGeneration.rawValue,
      ending: ending
    )
  }
}
