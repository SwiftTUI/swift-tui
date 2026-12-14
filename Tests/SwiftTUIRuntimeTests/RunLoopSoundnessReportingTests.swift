@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite(.serialized)
struct RunLoopSoundnessReportingTests {
  @Test(arguments: [FrameEnding.cancelledBeforeStart, .skippedStaleBaseline, .droppedCompleted])
  func skippedFrameReportsWithoutPresentation(ending: FrameEnding) throws {
    let restore = suppressInjectedViolation()
    defer { restore() }
    let surface = FrameRecordingTerminalHost(surfaceSize: .init(width: 20, height: 2))
    let loop = makeLoop(surface: surface)
    var issues: [RuntimeIssue] = []
    loop.runtimeIssueSink = RuntimeIssueSink { issues.append($0) }
    loop.lastSeenSoundnessViolationCounts = .currentTotals()
    SoundnessProbeConfiguration.recordDeltaCheckpointViolation("discarded frame")
    let frame = ScheduledFrame(
      causes: [.invalidation], invalidatedIdentities: [], signalNames: [],
      externalReasons: [], triggeredDeadline: nil, nextDeadline: nil)
    let uncommitted = CancellableRenderOutcome.UncommittedFrame(
      runtimeIssues: [], renderGeneration: RenderGeneration(1),
      newestDesiredGeneration: RenderGeneration(1))
    let renderOutcome: CancellableRenderOutcome
    switch ending {
    case .cancelledBeforeStart:
      renderOutcome = .cancelledBeforeStart(uncommitted)
    case .skippedStaleBaseline:
      renderOutcome = .skippedStaleBaseline(uncommitted)
    case .droppedCompleted:
      renderOutcome = .droppedCompleted(
        uncommitted,
        .dropVisualOnly(eligibility: FrameDropEligibility(decision: .canDropVisualOnly)))
    case .committed, .elided:
      Issue.record("\(ending) is not an ending that skips the frame")
      return
    }
    #expect(renderOutcome.ending == ending)
    let outcome = loop.recordCancellableFrameEnding(
      renderOutcome,
      scheduledFrame: frame,
      renderIntentDiagnostics: loop.nextRenderIntentDiagnostics(for: frame),
      acquiredFrames: 0,
      convergence: .init(),
      geometry: nil
    )
    guard case .skipped = outcome else {
      Issue.record("expected skipped acquisition")
      return
    }
    #expect(loop.cancelledRenderCount == (ending == .cancelledBeforeStart ? 1 : 0))
    #expect(surface.frames.isEmpty)
    #expect(issues.map(\.code) == ["soundness.deltaCheckpoint"])
    #expect(issues.first?.message == "1 sampled soundness violation(s): discarded frame")

    loop.scheduler.requestInvalidation(of: [loop.rootIdentity])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(frames > 0)
    #expect(issues.count == 1)
  }

  @Test(arguments: [false, true])
  func emptyDrainReportsAndCleanDrainDoesNotDuplicate(synchronous: Bool) async throws {
    let restore = suppressInjectedViolation()
    defer { restore() }
    let loop = makeLoop()
    var issues: [RuntimeIssue] = []
    loop.runtimeIssueSink = RuntimeIssueSink { issues.append($0) }
    loop.lastSeenSoundnessViolationCounts = .currentTotals()
    SoundnessProbeConfiguration.recordDeltaCheckpointViolation("no pending frame")
    var frames = 0
    if synchronous {
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    } else {
      try await loop.renderPendingFramesAsync(acquiredFrames: &frames)
    }
    #expect(frames == 0)
    #expect(issues.count == 1)
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(issues.count == 1)
  }

  @Test func reentrantSinkAndCounterReset() {
    let restore = suppressInjectedViolation()
    defer { restore() }
    let loop = makeLoop()
    var issues: [RuntimeIssue] = []
    loop.lastSeenSoundnessViolationCounts = .currentTotals()
    loop.runtimeIssueSink = RuntimeIssueSink { issue in
      issues.append(issue)
      // Without publishing the baseline before delivery this recurses forever.
      loop.reportNewSoundnessProbeViolations()
    }
    SoundnessProbeConfiguration.recordDeltaCheckpointViolation("first")
    loop.reportNewSoundnessProbeViolations()
    #expect(issues.count == 1)
    SoundnessProbeConfiguration.deltaCheckpointViolationCount = 0
    loop.reportNewSoundnessProbeViolations()
    SoundnessProbeConfiguration.recordDeltaCheckpointViolation("after reset")
    loop.reportNewSoundnessProbeViolations()
    // A second violation of one kind adds to its count. A stale high-water
    // mark would have hidden it.
    #expect(issues.count == 1)
    #expect(loop.reportedRuntimeIssues.entries.map(\.repeatCount) == [1])
  }

  @Test func shutdownDeliversViolationAfterLastFrame() async throws {
    let restore = suppressInjectedViolation()
    defer { restore() }
    let identity = testIdentity("SoundnessShutdown")
    let input = InjectedTerminalInputReader()
    input.finish()
    let loop = RunLoop(
      rootIdentity: identity,
      host: SoundnessShutdownSurface(),
      terminalInputReader: input,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [identity]),
      focusTracker: FocusTracker(invalidationIdentities: [identity])
    ) { _, _ in
      Text("ready")
    }
    var issues: [RuntimeIssue] = []
    loop.runtimeIssueSink = RuntimeIssueSink { issues.append($0) }
    // Pre-session growth must be baselined away by run().
    SoundnessProbeConfiguration.recordDeltaCheckpointViolation("before session")
    _ = try await loop.run()
    #expect(issues.map(\.code) == ["soundness.deltaCheckpoint"])
    #expect(issues.first?.message == "1 sampled soundness violation(s): shutdown")
  }

  private func makeLoop(
    surface: FrameRecordingTerminalHost = FrameRecordingTerminalHost(
      surfaceSize: .init(width: 20, height: 2))
  ) -> RunLoop<Int, Text> {
    let identity = testIdentity("SoundnessReporting")
    return RunLoop(
      rootIdentity: identity,
      host: surface,
      terminalInputReader: InjectedTerminalInputReader(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [identity]),
      focusTracker: FocusTracker(invalidationIdentities: [identity])
    ) { _, _ in Text("ready") }
  }

  private func suppressInjectedViolation() -> () -> Void {
    let enabled = SoundnessProbeConfiguration.isEnabled
    let traced = SoundnessProbeConfiguration.isTraceEnabled
    let count = SoundnessProbeConfiguration.deltaCheckpointViolationCount
    let detail = SoundnessProbeConfiguration.lastViolationDetail
    let details = SoundnessProbeConfiguration.lastViolationDetailByKind
    SoundnessProbeConfiguration.isEnabled = false
    SoundnessProbeConfiguration.isTraceEnabled = false
    return {
      SoundnessProbeConfiguration.isEnabled = enabled
      SoundnessProbeConfiguration.isTraceEnabled = traced
      SoundnessProbeConfiguration.deltaCheckpointViolationCount = count
      SoundnessProbeConfiguration.lastViolationDetail = detail
      SoundnessProbeConfiguration.lastViolationDetailByKind = details
    }
  }
}

private final class SoundnessShutdownSurface: TerminalHost {
  let surfaceSize = CellSize(width: 20, height: 2)
  let capabilityProfile = TerminalCapabilityProfile.previewUnicode
  let appearance = TerminalAppearance.fallback

  func enterSession() throws {}
  func exitSession() throws {
    MainActor.assumeIsolated {
      SoundnessProbeConfiguration.recordDeltaCheckpointViolation("shutdown")
    }
  }
  func writeInvalidatingBaseline(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    .fullRepaint(for: surface, capabilityProfile: capabilityProfile)
  }
}
