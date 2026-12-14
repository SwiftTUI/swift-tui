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
    let probe = ReportingProbe()
    let surface = FrameRecordingTerminalHost(surfaceSize: .init(width: 20, height: 2))
    let loop = makeLoop(probe, surface: surface)
    var issues: [RuntimeIssue] = []
    loop.runtimeIssueSink = RuntimeIssueSink { issues.append($0) }
    probe.record("discarded frame")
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
    let probe = ReportingProbe()
    let loop = makeLoop(probe)
    var issues: [RuntimeIssue] = []
    loop.runtimeIssueSink = RuntimeIssueSink { issues.append($0) }
    probe.record("no pending frame")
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
    let probe = ReportingProbe()
    let loop = makeLoop(probe)
    var issues: [RuntimeIssue] = []
    loop.runtimeIssueSink = RuntimeIssueSink { issue in
      issues.append(issue)
      // Without publishing the baseline before delivery this recurses forever.
      loop.reportNewSoundnessProbeViolations()
    }
    probe.record("first")
    loop.reportNewSoundnessProbeViolations()
    #expect(issues.count == 1)
    probe.snapshot.deltaCheckpointViolationCount = 0
    loop.reportNewSoundnessProbeViolations()
    probe.record("after reset")
    loop.reportNewSoundnessProbeViolations()
    // A second violation of one kind adds to its count. A stale high-water
    // mark would have hidden it.
    #expect(issues.count == 1)
    #expect(loop.reportedRuntimeIssues.entries.map(\.repeatCount) == [1])
  }

  @Test func shutdownDeliversViolationAfterLastFrame() async throws {
    let probe = ReportingProbe()
    let identity = testIdentity("SoundnessShutdown")
    let input = InjectedTerminalInputReader()
    input.finish()
    let loop = RunLoop(
      rootIdentity: identity,
      host: SoundnessShutdownSurface(probe: probe),
      terminalInputReader: input,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [identity]),
      focusTracker: FocusTracker(invalidationIdentities: [identity])
    ) { _, _ in
      Text("ready")
    }
    var issues: [RuntimeIssue] = []
    loop.runtimeIssueSink = RuntimeIssueSink { issues.append($0) }
    loop.readSoundnessCounters = { probe.snapshot }
    // Pre-session growth must be baselined away by run().
    probe.record("before session")
    _ = try await loop.run()
    #expect(probe.snapshot.deltaCheckpointViolationCount == 2)
    #expect(issues.map(\.code) == ["soundness.deltaCheckpoint"])
    #expect(issues.first?.message == "1 sampled soundness violation(s): shutdown")
  }

  private func makeLoop(
    _ probe: ReportingProbe,
    surface: FrameRecordingTerminalHost = FrameRecordingTerminalHost(
      surfaceSize: .init(width: 20, height: 2))
  ) -> RunLoop<Int, Text> {
    let identity = testIdentity("SoundnessReporting")
    let loop = RunLoop(
      rootIdentity: identity,
      host: surface,
      terminalInputReader: InjectedTerminalInputReader(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [identity]),
      focusTracker: FocusTracker(invalidationIdentities: [identity])
    ) { _, _ in Text("ready") }
    loop.readSoundnessCounters = { probe.snapshot }
    loop.lastSeenSoundnessViolationCounts = .currentTotals(from: probe.snapshot)
    return loop
  }
}

/// Freeze the unrelated counters once. Only this fixture changes the sample
/// that its run loop sees, even while another suite is recording violations.
@MainActor
private final class ReportingProbe {
  var snapshot = SoundnessCounterSnapshot.current()

  init() { snapshot.deltaCheckpointViolationCount = 0 }

  func record(_ detail: String) {
    snapshot.deltaCheckpointViolationCount += 1
    snapshot.lastViolationDetailByKind[.deltaCheckpoint] = detail
  }
}

private final class SoundnessShutdownSurface: TerminalHost {
  let probe: ReportingProbe
  init(probe: ReportingProbe) { self.probe = probe }

  let surfaceSize = CellSize(width: 20, height: 2)
  let capabilityProfile = TerminalCapabilityProfile.previewUnicode
  let appearance = TerminalAppearance.fallback

  func enterSession() throws {}
  func exitSession() throws {
    MainActor.assumeIsolated { [probe] in
      probe.record("shutdown")
    }
  }
  func writeInvalidatingBaseline(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    .fullRepaint(for: surface, capabilityProfile: capabilityProfile)
  }
}
