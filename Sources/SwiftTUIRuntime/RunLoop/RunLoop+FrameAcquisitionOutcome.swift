import SwiftTUICore

extension RunLoop {
  /// Outcome of the async artifact-acquisition strategy for one focus-sync
  /// iteration. A `.rendered` outcome
  /// carries a frame plus its tail state; `.skipped` reports that the tail
  /// job was cancelled-before-start or dropped-completed and the enclosing
  /// frame must be abandoned without invoking the shared per-frame body;
  /// `.elided` reports that the off-screen elision gate fired — the reduced
  /// commit already ran (firing completions and publishing animation state),
  /// so the frame must reschedule the next deadline and emit its diagnostic
  /// without running the tail or presenting.
  enum FrameAcquisitionOutcome {
    case rendered(
      FrameArtifacts, FrameTailJobState, CompletedFrameDropDecision?, HostGeometryStamp?, UInt64?)
    case skipped
    case elided
  }

  func recordSkippedCancellableFrame(
    _ renderOutcome: CancellableRenderOutcome,
    scheduledFrame: ScheduledFrame,
    renderIntentDiagnostics: RenderIntentCoalescingDiagnostics,
    renderedFrames: Int,
    convergence: FocusSyncConvergenceState
  ) -> FrameAcquisitionOutcome? {
    switch renderOutcome.tailJobState {
    case .cancelledBeforeStart:
      defer { reportNewSoundnessProbeViolations() }
      // Only newer-intent cancels count toward the forward-progress bound: a
      // stale-baseline skip means a sibling frame committed (progress
      // happened), so it resets the run instead.
      if renderOutcome.tailCancelReason == .newerRenderIntent {
        consecutivePreStartCancelCount += 1
      } else {
        consecutivePreStartCancelCount = 0
      }
      reportRuntimeIssues(renderOutcome.runtimeIssues)
      deferCarriedLifecycle(convergence.lifecycleCarryForward)
      cancelledRenderCount += 1
      replayCancelledFrameIntent(scheduledFrame)
      emitCancelledFrameTail(
        renderedFrames: renderedFrames,
        scheduledFrame: scheduledFrame,
        renderIntentDiagnostics: renderIntentDiagnostics,
        renderGeneration: renderOutcome.renderGeneration,
        runtimeIssues: renderOutcome.runtimeIssues,
        tailJobState: renderOutcome.tailJobState,
        tailCancelReason: renderOutcome.tailCancelReason,
        newestDesiredGeneration: renderOutcome.newestDesiredGeneration
          ?? renderOutcome.renderGeneration,
        animationControllerActiveAnimationCount: renderer
          .internalAnimationController.activeAnimationCount,
        animationControllerHasPendingWork: renderer
          .internalAnimationController.lastTickResult.hasPendingWork
      )
      recordSkippedFrameProgress(
        renderedFrames: renderedFrames,
        renderIntentDiagnostics: renderIntentDiagnostics,
        renderOutcome: renderOutcome
      )
      return .skipped
    case .droppedCompleted:
      defer { reportNewSoundnessProbeViolations() }
      // The tail ran to completion — the pre-start cancel run is broken.
      // Drop starvation is separately bounded by `progress_starvation`.
      consecutivePreStartCancelCount = 0
      reportRuntimeIssues(renderOutcome.runtimeIssues)
      deferCarriedLifecycle(convergence.lifecycleCarryForward)
      replayCancelledFrameIntent(scheduledFrame)
      emitDroppedCompletedFrame(
        renderedFrames: renderedFrames,
        scheduledFrame: scheduledFrame,
        renderIntentDiagnostics: renderIntentDiagnostics,
        renderGeneration: renderOutcome.renderGeneration,
        newestDesiredGeneration: renderOutcome.newestDesiredGeneration
          ?? renderOutcome.renderGeneration,
        decision: renderOutcome.completedFrameDropDecision,
        runtimeIssues: renderOutcome.runtimeIssues,
        animationControllerActiveAnimationCount: renderer
          .internalAnimationController.activeAnimationCount,
        animationControllerHasPendingWork: renderer
          .internalAnimationController.lastTickResult.hasPendingWork
      )
      recordSkippedFrameProgress(
        renderedFrames: renderedFrames,
        renderIntentDiagnostics: renderIntentDiagnostics,
        renderOutcome: renderOutcome
      )
      return .skipped
    case .queued, .started, .completed:
      // No reset here: a COMPLETED convergence pass can still belong to a
      // frame that a later pass abandons, and resetting per pass lets an
      // input frame's multi-pass convergence stretch the pre-start cancel
      // run past the bound. The reset for genuinely applied frames lives in
      // `applyAcquiredFrame`.
      return nil
    }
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
    if artifacts.semanticSnapshot.focusRegions != routingSemanticSnapshot.focusRegions {
      blockers.insert(.focusGraph)
    }
    if artifacts.semanticSnapshot.scrollRoutes != routingSemanticSnapshot.scrollRoutes
      || artifacts.semanticSnapshot.scrollTargets != routingSemanticSnapshot.scrollTargets
      || artifacts.semanticSnapshot.selectionRoutes != routingSemanticSnapshot.selectionRoutes
    {
      blockers.insert(.scrollSync)
    }
    return blockers
  }

  func completedFrameHasStableInteractionRouting(
    artifacts: FrameArtifacts
  ) -> Bool {
    let snapshot = artifacts.semanticSnapshot
    return snapshot.interactionRegions == routingSemanticSnapshot.interactionRegions
      && snapshot.focusRegions == routingSemanticSnapshot.focusRegions
      && snapshot.accessibilityActionRegions == routingSemanticSnapshot.accessibilityActionRegions
      && snapshot.navigationRoutes == routingSemanticSnapshot.navigationRoutes
      && snapshot.scrollRoutes == routingSemanticSnapshot.scrollRoutes
      && snapshot.scrollTargets == routingSemanticSnapshot.scrollTargets
      && snapshot.selectionRoutes == routingSemanticSnapshot.selectionRoutes
      && snapshot.namedCoordinateSpaces == routingSemanticSnapshot.namedCoordinateSpaces
  }

  private func recordSkippedFrameProgress(
    renderedFrames: Int,
    renderIntentDiagnostics: RenderIntentCoalescingDiagnostics,
    renderOutcome: CancellableRenderOutcome
  ) {
    progressProbe?.record(
      .frameSkipped,
      frameNumber: renderedFrames + 1,
      desiredGeneration: renderIntentDiagnostics.desiredGeneration,
      renderGeneration: renderOutcome.renderGeneration.rawValue,
      tailJobState: renderOutcome.tailJobState
    )
  }
}
