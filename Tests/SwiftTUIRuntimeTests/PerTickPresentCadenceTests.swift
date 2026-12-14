import Foundation
import SwiftTUICore
@_spi(Launch) import SwiftTUIProfiling
@_spi(Testing) import SwiftTUITestSupport
import Testing

@_spi(Testing) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Per-tick present cadence under completed-frame disposal policies.
///
/// The browser 0.1.9 incident: a steady autonomous tick (the Life scene) on a
/// slow drive coalesced to ~1 present per 3 completed frames because every
/// completed visual-only frame had a newer intent pending at its drop
/// decision (`dropped_completed`, bounded by the `progress_starvation`
/// guard), with pre-start cancels (`cancelled_before_start`) interleaved.
/// `renderMode = .asyncNoCancel` removes both disposal arms
/// (`completedFramePolicy: .orderedCommitOnly` + no pre-start cancellation),
/// so present-count equals commit-count equals consumed-intent-count.
///
/// The two composed-runtime tests here are an identical-harness A/B pair: the
/// same autonomous 5 ms tick workload with the same one-shot raster block
/// holding a started tail while the test injects a newer intent (the
/// deterministic supersession recipe from `AsyncFrameTailRenderingTests` —
/// a raced tick alone is probabilistic on fast native tails). Under
/// `.asyncNoCancel` the released frame must commit (zero skips); under
/// `.async` the released frame is the suppression witness (`frameSkipped`
/// with the disposal reason string) — the red-proof that this suite can
/// actually see the defect layer. Every wait is signal-native (`AsyncEvent`,
/// `PendingFrameAwaiting`, `frameSignal`, probe events) per the test-sync
/// ratchet; the suite time limit is the hang bound.
// The time limit is a HANG bound, not a performance assertion (see
// PreStartCancelForwardProgressTests: probe-event hops contend for the main
// actor under the full parallel run).
@Suite(.serialized, .timeLimit(.minutes(5)))
struct PerTickPresentCadenceTests {
  // MARK: Disposal-policy units

  @Test(
    "ordered-commit-only never drops a superseded frame, for any counter",
    arguments: [
      0, 1, CompletedFramePolicy.maxConsecutiveVisualOnlyDrops - 1,
      CompletedFramePolicy.maxConsecutiveVisualOnlyDrops,
      CompletedFramePolicy.maxConsecutiveVisualOnlyDrops + 7, Int.max,
    ]
  )
  func orderedCommitOnlyNeverDrops(consecutiveDrops: Int) {
    let decision = CompletedFramePolicy.orderedCommitOnly.decide(
      candidateGeneration: RenderGeneration(1),
      newestDesiredGeneration: RenderGeneration(2),
      eligibility: FrameDropEligibility(blockers: []),
      consecutiveVisualOnlyDrops: consecutiveDrops
    )
    #expect(decision.action == .commitOrdered)
    #expect(decision.reconciliation.blockReason == .orderedCommitPolicy)
  }

  @Test("unknown render-mode values parse to the platform default")
  func unknownRenderModeValuesParseToDefault() {
    #expect(RuntimeRenderMode.parse(nil) == RuntimeRenderMode.defaultMode)
    #expect(RuntimeRenderMode.parse("") == RuntimeRenderMode.defaultMode)
    #expect(RuntimeRenderMode.parse("garbage") == RuntimeRenderMode.defaultMode)
    #expect(RuntimeRenderMode.parse("ASYNC-NO-CANCEL") == RuntimeRenderMode.defaultMode)
    #expect(RuntimeRenderMode.parse("async-no-cancel") == .asyncNoCancel)
    #expect(RuntimeRenderMode.parse("async-no-drop") == .asyncNoDrop)
    #expect(RuntimeRenderMode.parse("async") == .async)
    #expect(RuntimeRenderMode.parse("sync") == .sync)
  }

  @Test("the steady-window wait cannot use presentations from before release")
  @MainActor
  func steadyWindowRequiresNewPresentations() async {
    var frames = ["tick 0", "tick 1", "tick 2", "tick 3", "tick 4"]
    let baseline = distinctTickValues(in: frames)
    let evaluated = AsyncEvent()
    let signal = MainActorConditionSignal()
    var resumed = false
    let waiter = Task { @MainActor in
      await signal.wait {
        evaluated.fire()
        return hasFourNewTicks(in: frames, since: baseline)
      }
      resumed = true
    }
    await evaluated.wait()
    #expect(!resumed)
    frames += ["tick 5", "tick 6", "tick 7"]
    signal.notify()
    #expect(!hasFourNewTicks(in: frames, since: baseline))
    frames.append("tick 8")
    signal.notify()
    await waiter.value
    #expect(resumed)
  }

  // MARK: Composed-runtime A/B pair

  @MainActor
  @Test("async-no-cancel presents every completed frame under an autonomous tick")
  func asyncNoCancelPresentsEveryCompletedFrame() async throws {
    let harness = PerTickCadenceHarness(rootName: "PerTickCadenceNoCancelRoot")
    defer { harness.removeDiagnostics() }
    harness.runLoop.renderMode = .asyncNoCancel

    let runTask = Task {
      try await harness.runLoop.run()
    }

    // Hold a steady tick frame's started tail mid-raster, inject a newer
    // intent while it is held, then release: the disposal decision sees a
    // newer desired generation, and under ordered-commit-only the frame must
    // still commit. The timestamped phase breadcrumbs exist for CI: when a
    // slow runner exceeds the suite time limit, the printed elapsed times
    // apportion the clock (the amd64 lane's latency has defeated two rounds
    // of workload sizing; its breadcrumbs show every phase completing).
    let clock = ContinuousClock()
    let start = clock.now
    func phase(_ name: String) {
      print("[per-tick-cadence] no-cancel +\(start.duration(to: clock.now)): \(name)")
    }
    phase("awaiting held tail")
    await harness.gate.waitUntilBlocked()
    harness.sceneStateStore.replace(with: 1)
    phase("awaiting injected pending intent")
    await harness.scheduler.waitForPendingFrame(at: .now())
    let ticksBeforeRelease = distinctTickValues(in: harness.terminal.frames)
    harness.gate.release()

    // Steady window, signal-synchronised on presents: at least 4 distinct
    // tick values must reach the surface (per-tick delivery beyond the held
    // frame; kept small so slow runners fit the suite time limit).
    phase("awaiting 4 new presented ticks; baseline=\(ticksBeforeRelease.sorted())")
    await harness.terminal.frameSignal.wait {
      hasFourNewTicks(in: harness.terminal.frames, since: ticksBeforeRelease)
    }

    harness.requestExit()
    phase("awaiting run-loop exit")
    let result = try await runTask.value
    phase("done")

    let skips = harness.probe.events.filter { $0.kind == .frameSkipped }
    #expect(skips.isEmpty)
    let acquired = harness.probe.events.filter { $0.kind == .frameAcquired }.count
    let committed = harness.probe.events.filter { $0.kind == .frameCommitted }.count
    #expect(acquired == committed)
    #expect(committed >= distinctTickValues(in: harness.terminal.frames).count)
    #expect(harness.runLoop.cancelledRenderCount == 0)
    #expect(result.acquiredFrames == committed)
  }

  @MainActor
  @Test(
    "async disposal suppresses the held frame — the red-proof witness",
    // Non-lean only: with reuse off (the bare stack-lean profile), every
    // frame re-records its `.task` spine and carries drop blockers, so the
    // visual-only disposal arm structurally never engages (Stage-0 live
    // capture: 172/172 lean decisions `blocked`, zero drops/cancels —
    // lean's only losses are scheduler intent fusion). Lean + retained
    // reuse (`SWIFTTUI_LEAN_RETAINED_REUSE=1`) DOES re-enter the
    // suppression family — measured in the bounded-depth-reuse Stage-2
    // slice — but the lean pipeline's timing lands this harness's injected
    // supersession in the pre-start-cancel arm (`cancelled_before_start`),
    // not the completed-drop arm this witness pins, so the G4-specific
    // red-proof stays a non-lean instrument. The shipped browser regime
    // (`async-no-cancel`) disposes of neither arm by mode.
    .enabled(
      if: ProcessInfo.processInfo.environment["SWIFTTUI_STACK_LEAN_PROFILE"] != "1",
      "lean-profile frames are never drop-eligible in this harness's arm; the G4 witness is a non-lean instrument"
    ),
    // A guard-on process soak (SWIFTTUI_PRESENTED_PROGRESS_GUARD=1) makes the
    // awaited drop structurally impossible — that inverse is exactly what
    // `presentedProgressGuardClosesDisposalArm` verifies.
    .enabled(
      if: {
        let raw = ProcessInfo.processInfo.environment["SWIFTTUI_PRESENTED_PROGRESS_GUARD"]
        return raw == nil || raw!.isEmpty || raw == "0"
      }(),
      "the presented-progress guard blocks the disposal arm under test"
    )
  )
  func asyncDisposalSuppressesHeldFrame() async throws {
    // This red-proof deliberately abandons a completed frame after the memo
    // shadow has recomputed it. The resulting would-skip draw divergence is
    // part of the synthetic disposal witness, not a gate finding.
    let probeEnabled = SoundnessProbeConfiguration.isEnabled
    let traceEnabled = SoundnessProbeConfiguration.isTraceEnabled
    let memoAlarmBefore = SoundnessProbeConfiguration.memoUnsoundSkipCount
    let detailBefore = SoundnessProbeConfiguration.lastViolationDetail
    let detailsByKindBefore = SoundnessProbeConfiguration.lastViolationDetailByKind
    SoundnessProbeConfiguration.isEnabled = false
    SoundnessProbeConfiguration.isTraceEnabled = false
    // The alarm this witness pins fires through the memo shadow oracle, which
    // samples 1-in-256 frames in release — ambient sampling would leave the
    // manufactured violation unobserved. Pin the oracle to every frame for
    // the witness's duration.
    let memoTraceEnabled = MemoSkipTrace.isEnabled
    let memoTraceSampling = MemoSkipTrace.sampleEveryNFrames
    MemoSkipTrace.isEnabled = true
    MemoSkipTrace.sampleEveryNFrames = 1
    defer {
      SoundnessProbeConfiguration.isEnabled = probeEnabled
      SoundnessProbeConfiguration.isTraceEnabled = traceEnabled
      SoundnessProbeConfiguration.memoUnsoundSkipCount = memoAlarmBefore
      SoundnessProbeConfiguration.lastViolationDetail = detailBefore
      SoundnessProbeConfiguration.lastViolationDetailByKind = detailsByKindBefore
      MemoSkipTrace.isEnabled = memoTraceEnabled
      MemoSkipTrace.sampleEveryNFrames = memoTraceSampling
    }

    let harness = PerTickCadenceHarness(rootName: "PerTickCadenceAsyncRoot")
    defer { harness.removeDiagnostics() }
    harness.runLoop.renderMode = .async

    let runTask = Task {
      try await harness.runLoop.run()
    }

    // Identical hold and injected supersession. Under `.async` the released
    // completed visual-only frame must be disposed, and the disposal layer
    // must record the skip with its reason string. The probe event wait is
    // signal-native — it resumes exactly when the skip records.
    let clock = ContinuousClock()
    let start = clock.now
    func phase(_ name: String) {
      print("[per-tick-cadence] red-proof +\(start.duration(to: clock.now)): \(name)")
    }
    phase("awaiting held tail")
    await harness.gate.waitUntilBlocked()
    harness.sceneStateStore.replace(with: 1)
    phase("awaiting injected pending intent")
    await harness.scheduler.waitForPendingFrame(at: .now())
    harness.gate.release()

    phase("awaiting disposal skip")
    _ = await harness.probe.event { $0.kind == .frameSkipped }

    harness.requestExit()
    phase("awaiting run-loop exit")
    _ = try await runTask.value
    phase("done")

    let skips = harness.probe.events.filter { $0.kind == .frameSkipped }
    #expect(!skips.isEmpty)
    // The held frame had already started, so its disposal is specifically the
    // completed-frame drop arm; later tick frames may hit either arm.
    #expect(skips.first?.tailJobState == FrameEnding.droppedCompleted.tailJobStateColumn)
    let disposalReasons = [
      FrameEnding.droppedCompleted.tailJobStateColumn,
      FrameEnding.cancelledBeforeStart.tailJobStateColumn,
    ]
    #expect(
      skips.allSatisfy { event in
        event.tailJobState.map { disposalReasons.contains($0) } ?? false
      }
    )
    // The frame-pipeline trace identifies the biting layer, not just the
    // fact of suppression: the dropped row must name the completed-frame
    // disposal policy (two-layer masking has fooled red-proofs before).
    let rows = diagnosticRows(harness.diagnosticsText())
    #expect(
      rows.contains { row in
        row["tail_job_state"] == "dropped_completed"
          && row["stale_frame_policy"] == "drop_completed_visual_only"
          && row["drop_decision"] == "drop_visual_only"
      }
    )
    // Historical piggyback, retired: this red-proof also asserted exactly one
    // memo-unsound alarm, riding on the shadow oracle observing the harness's
    // container nodes diverge across the abandoned commit. Implicit structural
    // memoization serves those value-unchanged containers instead of
    // recomputing them (their committed state-1 output is exactly what the
    // post-disposal frame presents), so the incidental oracle vehicle no
    // longer exists. The alarm plumbing itself is pinned end-to-end by
    // `MemoSoundnessAlarmTests`; the oracle's observation population is now
    // the unplannable-value classes the production gate cannot serve.
    #expect(SoundnessProbeConfiguration.memoUnsoundSkipCount == memoAlarmBefore)
  }

  @MainActor
  @Test(
    "the presented-progress guard closes the disposal arm under plain async",
    // Non-lean only, like the red-proof: this is its guard-on inverse on the
    // identical harness — the same held superseded frame that `.async` drops
    // must commit when undelivered pixels block disposal. Under lean +
    // retained reuse the harness's supersession lands in the pre-start-cancel
    // arm instead (see the red-proof's trait note), so the guard's G4 arm
    // stays a non-lean instrument.
    .enabled(
      if: ProcessInfo.processInfo.environment["SWIFTTUI_STACK_LEAN_PROFILE"] != "1",
      "lean-profile frames are never drop-eligible in this harness's arm; the guard has nothing to close"
    )
  )
  func presentedProgressGuardClosesDisposalArm() async throws {
    let wasEnabled = PresentedProgressGuardConfiguration.isEnabled
    try await PresentedProgressGuardConfiguration.$override.withValue(true) {
      try await checkGuardedSession(processDefault: wasEnabled)
    }
  }

  @MainActor
  private func checkGuardedSession(processDefault: Bool) async throws {
    // A task outside this run must still see the environment setting.
    let other = await Task.detached { await PresentedProgressGuardConfiguration.isEnabled }.value
    #expect(other == processDefault)
    let harness = PerTickCadenceHarness(rootName: "PerTickCadenceGuardRoot")
    defer { harness.removeDiagnostics() }
    harness.runLoop.renderMode = .async

    let runTask = Task {
      try await harness.runLoop.run()
    }

    let clock = ContinuousClock()
    let start = clock.now
    func phase(_ name: String) {
      print("[per-tick-cadence] guard +\(start.duration(to: clock.now)): \(name)")
    }
    phase("awaiting held tail")
    await harness.gate.waitUntilBlocked()
    harness.sceneStateStore.replace(with: 1)
    phase("awaiting injected pending intent")
    await harness.scheduler.waitForPendingFrame(at: .now())
    let ticksBeforeRelease = distinctTickValues(in: harness.terminal.frames)
    harness.gate.release()

    // The guard's commit is observable as the held tick value presenting:
    // under plain `.async` this exact scenario records `dropped_completed`
    // (the red-proof above); with the guard on the frame must reach the
    // surface instead.
    phase("awaiting 4 new presented ticks; baseline=\(ticksBeforeRelease.sorted())")
    await harness.terminal.frameSignal.wait {
      hasFourNewTicks(in: harness.terminal.frames, since: ticksBeforeRelease)
    }

    harness.requestExit()
    phase("awaiting run-loop exit")
    _ = try await runTask.value
    phase("done")

    // The guard closes the completed-frame drop arm only; a legitimate
    // pre-start cancel+replay (G2) is explicitly outside its scope
    // (the plan pre-registers `.asyncNoCancel` as the escalation for that
    // residual), so only `dropped_completed` skips are a failure here.
    let skips = harness.probe.events.filter { $0.kind == .frameSkipped }
    #expect(
      skips.allSatisfy {
        $0.tailJobState == FrameEnding.cancelledBeforeStart.tailJobStateColumn
      }
    )
    // The trace names the guard as the biting layer: the superseded frame's
    // decision is `blocked` with the guard blocker, never `drop_visual_only`.
    let rows = diagnosticRows(harness.diagnosticsText())
    #expect(rows.allSatisfy { $0["drop_decision"] != "drop_visual_only" })
    #expect(
      rows.contains { row in
        (row["drop_blockers"] ?? "").contains("undeliveredHostDamage")
      }
    )
  }
}

// MARK: - Harness

/// One composition shared by both A/B legs: autonomous 5 ms tick probe view,
/// recording surface, progress probe, and a one-shot raster block at the
/// second tail (the first is the bootstrap frame).
@MainActor
private final class PerTickCadenceHarness {
  let terminal: FrameRecordingTerminalHost
  let inputReader: InjectedTerminalInputReader
  let gate: AsyncFrameTailBlockingGate
  let probe: RunLoopProgressProbe
  let scheduler: FrameScheduler
  let sceneStateStore: SceneStateStore<Int>
  let model: PerTickProbeModel
  let runLoop: SwiftTUIRuntime.RunLoop<Int, PerTickAutonomousProbeView>
  let diagnosticsURL: URL

  func diagnosticsText() -> String {
    (try? String(contentsOf: diagnosticsURL, encoding: .utf8)) ?? ""
  }

  func removeDiagnostics() {
    try? FileManager.default.removeItem(at: diagnosticsURL)
  }

  init(rootName: String) {
    let model = PerTickProbeModel()
    let rootIdentity = testIdentity(rootName)
    let terminal = FrameRecordingTerminalHost(
      surfaceSize: CellSize(width: 32, height: 6)
    )
    let inputReader = InjectedTerminalInputReader()
    // Entry 6 holds a mid-steady tick frame: the first post-bootstrap frames
    // carry first-registration deltas (taskStart, observation intake) that
    // classify must-commit, so they cannot witness the visual-only drop arm.
    let gate = AsyncFrameTailBlockingGate(blockingEntry: 6)
    let probe = RunLoopProgressProbe()
    let renderer = DefaultRenderer()
    renderer.setFrameTailRenderHooks(
      .init(beforeRaster: {
        gate.beforeRaster()
      })
    )
    let sceneStateStore = SceneStateStore(
      initialState: 0,
      invalidationIdentities: [rootIdentity]
    )
    let scheduler = FrameScheduler()
    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      renderer: renderer,
      host: terminal,
      terminalInputReader: inputReader,
      scheduler: scheduler,
      sceneStateStore: sceneStateStore,
      focusTracker: FocusTracker(invalidationIdentities: [rootIdentity]),
      keyHandler: { keyPress, _, _ in
        if keyPress == KeyPress(.character("c"), modifiers: .ctrl) {
          return .exit(.userExit(keyPress))
        }
        return .ignored
      },
      proposal: ProposedSize(width: 32, height: 6),
      viewBuilder: { _, _ in
        PerTickAutonomousProbeView(model: model)
      }
    )
    runLoop.progressProbe = probe
    let diagnosticsURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("termui-per-tick-cadence-\(UUID().uuidString).tsv")
    runLoop.frameSink = TSVFileSink(path: diagnosticsURL.path)
    self.diagnosticsURL = diagnosticsURL

    self.terminal = terminal
    self.inputReader = inputReader
    self.gate = gate
    self.probe = probe
    self.scheduler = scheduler
    self.sceneStateStore = sceneStateStore
    self.model = model
    self.runLoop = runLoop
  }

  func requestExit() {
    // Stop the workload first so the cooperative-exit drain has no live
    // tick producer left to replay (the logo-tab flush-before-exit shape).
    model.stopped = true
    inputReader.send(.key(.character("c"), modifiers: .ctrl))
    inputReader.finish()
  }
}

private func diagnosticRows(_ text: String) -> [[String: String]] {
  let lines = text.components(separatedBy: "\n").filter { !$0.isEmpty }
  guard let headerLine = lines.first else {
    return []
  }
  let headers = headerLine.components(separatedBy: "\t")
  return lines.dropFirst().map { line in
    let fields = line.components(separatedBy: "\t")
    var row: [String: String] = [:]
    for (index, header) in headers.enumerated() where index < fields.count {
      row[header] = fields[index]
    }
    return row
  }
}

private func distinctTickValues(in frames: [String]) -> Set<Int> {
  var values: Set<Int> = []
  for frame in frames {
    var search = frame[...]
    while let range = search.range(of: "tick ") {
      let digits = search[range.upperBound...].prefix { $0.isNumber }
      if let value = Int(digits) {
        values.insert(value)
      }
      search = search[range.upperBound...]
    }
  }
  return values
}

private func hasFourNewTicks(in frames: [String], since baseline: Set<Int>) -> Bool {
  distinctTickValues(in: frames).subtracting(baseline).count >= 4
}
