import SwiftTUICore

struct CommittedFrameDiagnosticInput {
  var draft: FrameHeadDraft
  var tailInputGeneration: RenderGeneration
  var layout: FrameTailLayoutOutput
  var resolved: ResolvedNode
  var tail: FrameTailOutput
  var phaseTimings: FramePhaseTimings
  var headTimings: FrameHeadTimings
  var workerTimings: FrameWorkerTimings?
  var mainActorTimings: FrameMainActorTimings
  var runtimeIssues: [RuntimeIssue]
  var runtimeRegistrationDiagnostics: RuntimeRegistrationDiagnostics
}

extension CommittedFrameArtifactBuilder {
  static func makeDiagnostics(
    _ input: CommittedFrameDiagnosticInput
  ) -> FrameDiagnostics {
    let dropEligibilityBlockers = frameTailCommitDropBlockers(
      workerCustomLayoutCacheUpdates: input.layout.workerCustomLayoutCacheUpdates
    )
    var diagnostics = FrameDiagnostics.fromCachedPhaseProducts(
      resolved: input.resolved,
      measured: input.tail.measured,
      placed: input.tail.effectivePlaced,
      semantics: input.tail.semantics,
      draw: input.tail.draw,
      invalidatedIdentities: input.draft.frameContext.invalidatedIdentities,
      resolveWork: input.draft.resolveContext.resolveWorkMetricsRecorder?.snapshot,
      layoutWork: input.tail.diagnostics.layoutWork,
      artifactDamage: input.tail.artifactDamage,
      rasterSurfaceWidth: input.tail.raster.size.width,
      phaseTimings: input.phaseTimings,
      headTimings: input.headTimings,
      renderGenerations: .init(
        render: input.draft.renderGeneration,
        layoutInput: input.tailInputGeneration,
        layoutOutput: input.layout.generation,
        rasterInput: input.tailInputGeneration,
        rasterOutput: input.tail.generation
      ),
      workerTimings: input.workerTimings,
      mainActorTimings: input.mainActorTimings,
      measurementCache: input.tail.diagnostics.measurementCache,
      runtimeIssues: input.runtimeIssues,
      dropEligibilityBlockers: dropEligibilityBlockers
    )
    // A missing diff on a rendered surface means that no compatible
    // baseline exists. Keep the actual host delta nil for a full repaint.
    if input.tail.artifactDamage == nil {
      diagnostics.raster.damage = .init(
        requiresFullTextRepaint: true,
        requiresFullGraphicsReplay: !input.tail.raster.imageAttachments.isEmpty)
    }
    diagnostics.runtime.registrations = input.runtimeRegistrationDiagnostics
    diagnostics.raster.rasterReuse = .init(
      path: input.tail.diagnostics.rasterPath,
      barriers: input.tail.diagnostics.rasterReuseBarriers.sorted { $0.rawValue < $1.rawValue }
    )
    return diagnostics
  }

  static func completedFrameMainActorTimings(
    draft: FrameHeadDraft,
    tailOutput: AsyncFrameTailDraftOutput,
    commitDuration: Duration
  ) -> FrameMainActorTimings {
    let layout = tailOutput.layout
    let tail = tailOutput.tail
    return FrameMainActorTimings(
      blocked: draft.resolveDuration
        + (layout.ranOffMain
          ? .zero : tail.diagnostics.measureDuration + tail.diagnostics.placeDuration)
        + commitDuration,
      suspended: tailOutput.renderSuspensionDuration
    )
  }

  static func phaseTimings(
    draft: FrameHeadDraft,
    tail: FrameTailOutput,
    commitDuration: Duration
  ) -> FramePhaseTimings {
    FramePhaseTimings(
      resolve: draft.resolveDuration,
      measure: tail.diagnostics.measureDuration,
      place: tail.diagnostics.placeDuration,
      semantics: tail.diagnostics.semanticsDuration,
      draw: tail.diagnostics.drawDuration,
      raster: tail.diagnostics.rasterDuration,
      commit: commitDuration
    )
  }

  private static func frameTailCommitDropBlockers(
    workerCustomLayoutCacheUpdates: [WorkerCustomLayoutCacheUpdate]
  ) -> Set<FrameDropEligibility.Blocker> {
    FrameDropEligibility.frameTailCommitBlockers(
      hasWorkerCustomLayoutCacheUpdates: !workerCustomLayoutCacheUpdates.isEmpty
    )
  }
}
