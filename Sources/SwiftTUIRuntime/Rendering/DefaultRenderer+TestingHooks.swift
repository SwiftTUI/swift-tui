import SwiftTUICore
import SwiftTUIViews

// Test-only entry points into `DefaultRenderer`.
//
// These `package` hooks let the test suite drive individual stages of the
// frame pipeline — preparing a frame head, rendering a tail, previewing or
// committing a completed-frame candidate — so cancellation, drop-eligibility,
// and reconciliation behavior can be exercised in isolation. They carry no
// production call sites; keeping them out of `DefaultRenderer.swift` keeps the
// production rendering surface easier to read.
extension DefaultRenderer {
  @MainActor
  package func prepareFrameHeadForCancellationTesting<V: View>(
    _ root: V,
    context: ResolveContext = .init(),
    proposal: ProposedSize = .unspecified,
    frameInstant: MonotonicInstant = .now()
  ) -> FrameHeadDraft {
    prepareFrameHead(
      root,
      context: context,
      proposal: proposal,
      frameInstant: frameInstant
    )
  }

  @MainActor
  package func abortPreparedFrameHeadForCancellationTesting(
    _ draft: FrameHeadDraft
  ) {
    abortPreparedFrameHead(draft)
  }

  /// Abandons a prepared head whose frame reports nothing (cancelled before
  /// its tail): the dispatch-time issues it drained return to the queue for
  /// the next frame.
  @MainActor
  package func abortPreparedFrameHead(
    _ draft: FrameHeadDraft
  ) {
    draft.transaction.discard()
    draft.frameTailInput.imperativeRuntimeIssues.requeue()
  }

  @MainActor
  package func renderPreparedFrameTailForCancellationTesting(
    _ draft: FrameHeadDraft
  ) async {
    _ = await frameTailCoordinator.renderFrameTailDraft(draft)
  }

  @MainActor
  package func discardPreparedFrameTailForReconciliationTesting(
    _ draft: FrameHeadDraft,
    decision: CompletedFrameDropDecision
  ) async -> Bool {
    guard decision.canSkipCompletedFrame else {
      return false
    }

    let tailOutput = await frameTailCoordinator.renderFrameTailDraft(draft)
    let candidate = makeCompletedFrameCandidate(
      draft: draft,
      tailOutput: tailOutput,
      newestDesiredGeneration: draft.renderGeneration,
      completedFramePolicy: .orderedCommitOnly
    )
    discardCompletedFrameCandidate(
      candidate,
      reconciliation: decision.reconciliation
    )
    return true
  }

  /// Runs the production completed-frame resolution for `draft` and reports
  /// whether the stale-baseline guard skipped it (a sibling frame committed
  /// after the head's baseline was captured).
  @MainActor
  package func resolveCompletedFrameCandidateForTesting(
    _ draft: FrameHeadDraft
  ) async -> Bool {
    let tailOutput = await frameTailCoordinator.renderFrameTailDraft(draft)
    switch resolveCompletedFrameCandidate(
      draft: draft,
      tailOutput: tailOutput,
      newestDesiredGeneration: draft.renderGeneration,
      completedFramePolicy: .orderedCommitOnly
    ) {
    case .skippedStaleBaseline:
      return true
    case .committed, .dropped:
      return false
    }
  }

  @MainActor
  package func previewCompletedFrameCandidateForTesting(
    _ draft: FrameHeadDraft
  ) async -> CompletedFrameDropDecision {
    let tailOutput = await frameTailCoordinator.renderFrameTailDraft(draft)
    let candidate = makeCompletedFrameCandidate(
      draft: draft,
      tailOutput: tailOutput,
      newestDesiredGeneration: draft.renderGeneration,
      completedFramePolicy: .orderedCommitOnly
    )
    return candidate.dropDecision
  }

  @MainActor
  package func commitCompletedFrameCandidateForTesting(
    _ draft: FrameHeadDraft
  ) async -> CompletedFrameCandidateCommitEffectsComparison {
    let tailOutput = await frameTailCoordinator.renderFrameTailDraft(draft)
    let candidate = makeCompletedFrameCandidate(
      draft: draft,
      tailOutput: tailOutput,
      newestDesiredGeneration: draft.renderGeneration,
      completedFramePolicy: .orderedCommitOnly
    )
    let artifacts = commitCompletedFrameCandidate(candidate)
    return CompletedFrameCandidateCommitEffectsComparison(
      previewCommit: candidate.previewArtifacts.commitEffects,
      committedCommit: artifacts.commitEffects,
      committedArtifacts: artifacts
    )
  }

  @MainActor
  package func runFrameTailLayoutWorkerJobForCancellationTesting(
    _ operation: @escaping @Sendable () -> Void
  ) async {
    await frameTailRenderer.runLayoutWorkerJobForCancellationTesting(operation)
  }
}
