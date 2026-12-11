import Testing

@testable import SwiftTUIGraph

/// Coverage for the sampled-release reconciliation soundness probe.
///
/// The probe runs the framework's read-only soundness oracles (stamp coherence,
/// delta-checkpoint equality) on a sampled fraction of frames in release builds,
/// so the reconciliation-seam bug class they catch is no longer invisible in
/// release. These tests validate the gating/sampling math and the extracted
/// stamp-coherence oracle directly — including a deliberately corrupted input
/// that must trip it — without needing a release build. The wired release
/// `#else` call sites themselves are only compiled under `-c release`; the
/// org-gate CI exercises that configuration.
@MainActor
@Suite("Soundness probe", .serialized)
struct SoundnessProbeConfigurationTests {
  /// Save and restore every process-global static the probe owns so a test
  /// never leaks the probe being enabled into unrelated suites (which would
  /// make them pay the oracle cost and could flake under load).
  private func withRestoredProbeState(_ body: () throws -> Void) rethrows {
    let enabled = SoundnessProbeConfiguration.isEnabled
    let traceEnabled = SoundnessProbeConfiguration.isTraceEnabled
    let sample = SoundnessProbeConfiguration.sampleEveryNFrames
    let stampCount = SoundnessProbeConfiguration.stampCoherenceViolationCount
    let deltaCount = SoundnessProbeConfiguration.deltaCheckpointViolationCount
    let rasterCount = SoundnessProbeConfiguration.rasterDamageMismatchCount
    let teardownCount = SoundnessProbeConfiguration.teardownCoherenceViolationCount
    let leakCount = SoundnessProbeConfiguration.teardownCoherenceLeakCount
    let leakCensus = SoundnessProbeConfiguration.lastTeardownLeakUnreachableCount
    let publicationCount = SoundnessProbeConfiguration.registrationPublicationViolationCount
    let memoCount = SoundnessProbeConfiguration.memoUnsoundSkipCount
    let duplicateCount = SoundnessProbeConfiguration.duplicateRegistrationOverwriteCount
    let slotDropCount = SoundnessProbeConfiguration.stateSlotRestorationDropCount
    let barrierCount = SoundnessProbeConfiguration.barrierNonConvergenceCount
    let automaticAnchorCount = SoundnessProbeConfiguration.automaticLifetimeAnchorCount
    let unclassifiedCount = SoundnessProbeConfiguration.unclassifiedResolvedNodeCount
    let layoutShadowCount = SoundnessProbeConfiguration.layoutShadowDivergenceCount
    let layoutShadowExclusions = SoundnessProbeConfiguration.layoutShadowWindowedExclusionCount
    let layoutShadowDepthExclusions = SoundnessProbeConfiguration.layoutShadowDepthExclusionCount
    let detail = SoundnessProbeConfiguration.lastViolationDetail
    let detailByKind = SoundnessProbeConfiguration.lastViolationDetailByKind
    defer {
      SoundnessProbeConfiguration.isEnabled = enabled
      SoundnessProbeConfiguration.isTraceEnabled = traceEnabled
      SoundnessProbeConfiguration.sampleEveryNFrames = sample
      SoundnessProbeConfiguration.stampCoherenceViolationCount = stampCount
      SoundnessProbeConfiguration.deltaCheckpointViolationCount = deltaCount
      SoundnessProbeConfiguration.rasterDamageMismatchCount = rasterCount
      SoundnessProbeConfiguration.teardownCoherenceViolationCount = teardownCount
      SoundnessProbeConfiguration.teardownCoherenceLeakCount = leakCount
      SoundnessProbeConfiguration.lastTeardownLeakUnreachableCount = leakCensus
      SoundnessProbeConfiguration.registrationPublicationViolationCount = publicationCount
      SoundnessProbeConfiguration.memoUnsoundSkipCount = memoCount
      SoundnessProbeConfiguration.duplicateRegistrationOverwriteCount = duplicateCount
      SoundnessProbeConfiguration.stateSlotRestorationDropCount = slotDropCount
      SoundnessProbeConfiguration.barrierNonConvergenceCount = barrierCount
      SoundnessProbeConfiguration.automaticLifetimeAnchorCount = automaticAnchorCount
      SoundnessProbeConfiguration.unclassifiedResolvedNodeCount = unclassifiedCount
      SoundnessProbeConfiguration.layoutShadowDivergenceCount = layoutShadowCount
      SoundnessProbeConfiguration.layoutShadowWindowedExclusionCount = layoutShadowExclusions
      SoundnessProbeConfiguration.layoutShadowDepthExclusionCount = layoutShadowDepthExclusions
      SoundnessProbeConfiguration.lastViolationDetail = detail
      SoundnessProbeConfiguration.lastViolationDetailByKind = detailByKind
    }
    // These tests deliberately exercise recorder plumbing. Keep the counters
    // live while excluding their synthetic records from gate-owned traces.
    SoundnessProbeConfiguration.isTraceEnabled = false
    try body()
  }

  @Test("memo unsound skips are counted with detail")
  func memoUnsoundSkipRecordsCountAndDetail() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = false
      let before = SoundnessProbeConfiguration.memoUnsoundSkipCount
      SoundnessProbeConfiguration.recordMemoUnsoundSkip("drawPayload diverged")
      #expect(SoundnessProbeConfiguration.memoUnsoundSkipCount == before + 1)
      #expect(SoundnessProbeConfiguration.lastViolationDetail == "drawPayload diverged")
      #expect(
        SoundnessProbeConfiguration.lastViolationDetailByKind[.memoUnsoundSkip]
          == "drawPayload diverged"
      )
    }
  }

  @Test("layout shadow divergences are counted with detail")
  func layoutShadowDivergenceRecordsCountAndDetail() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = false
      let before = SoundnessProbeConfiguration.layoutShadowDivergenceCount
      SoundnessProbeConfiguration.recordLayoutShadowDivergence("measured size diverged")
      #expect(SoundnessProbeConfiguration.layoutShadowDivergenceCount == before + 1)
      #expect(SoundnessProbeConfiguration.lastViolationDetail == "measured size diverged")
      #expect(
        SoundnessProbeConfiguration.lastViolationDetailByKind[.layoutShadowDivergence]
          == "measured size diverged"
      )
    }
  }

  @Test("layout shadow depth exclusions accumulate without a violation record")
  func layoutShadowDepthExclusionsAccumulateInformationally() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = false
      let before = SoundnessProbeConfiguration.layoutShadowDepthExclusionCount
      let divergencesBefore = SoundnessProbeConfiguration.layoutShadowDivergenceCount
      let detailBefore = SoundnessProbeConfiguration.lastViolationDetail
      SoundnessProbeConfiguration.recordLayoutShadowDepthExclusions(2)
      #expect(SoundnessProbeConfiguration.layoutShadowDepthExclusionCount == before + 2)
      #expect(
        SoundnessProbeConfiguration.layoutShadowDivergenceCount == divergencesBefore,
        "a depth exclusion is T-info currency, not a violation"
      )
      #expect(SoundnessProbeConfiguration.lastViolationDetail == detailBefore)
    }
  }

  @Test("layout shadow windowed exclusions accumulate without a violation record")
  func layoutShadowWindowedExclusionsAccumulateInformationally() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = false
      let before = SoundnessProbeConfiguration.layoutShadowWindowedExclusionCount
      let divergencesBefore = SoundnessProbeConfiguration.layoutShadowDivergenceCount
      let detailBefore = SoundnessProbeConfiguration.lastViolationDetail
      SoundnessProbeConfiguration.recordLayoutShadowWindowedExclusions(3)
      #expect(SoundnessProbeConfiguration.layoutShadowWindowedExclusionCount == before + 3)
      #expect(
        SoundnessProbeConfiguration.layoutShadowDivergenceCount == divergencesBefore,
        "an exclusion is T-info currency, not a violation"
      )
      #expect(SoundnessProbeConfiguration.lastViolationDetail == detailBefore)
    }
  }

  @Test("teardown coherence violations are counted with detail")
  func teardownCoherenceViolationRecordsCountAndDetail() {
    withRestoredProbeState {
      let before = SoundnessProbeConfiguration.teardownCoherenceViolationCount
      let leakBefore = SoundnessProbeConfiguration.teardownCoherenceLeakCount
      SoundnessProbeConfiguration.recordTeardownCoherenceViolation("orphan strand")
      #expect(SoundnessProbeConfiguration.teardownCoherenceViolationCount == before + 1)
      #expect(
        SoundnessProbeConfiguration.teardownCoherenceLeakCount == leakBefore,
        "the over-removal record must not count into the leak subclass"
      )
      #expect(SoundnessProbeConfiguration.lastViolationDetail == "orphan strand")
    }
  }

  @Test("teardown coherence leaks count into both the combined and leak counters")
  func teardownCoherenceLeakRecordsBothCounters() {
    withRestoredProbeState {
      let before = SoundnessProbeConfiguration.teardownCoherenceViolationCount
      let leakBefore = SoundnessProbeConfiguration.teardownCoherenceLeakCount
      SoundnessProbeConfiguration.recordTeardownCoherenceLeak("census orphan", unreachableCount: 3)
      #expect(
        SoundnessProbeConfiguration.teardownCoherenceViolationCount == before + 1,
        "existing combined-counter delta asserts must keep covering the leak direction"
      )
      #expect(SoundnessProbeConfiguration.teardownCoherenceLeakCount == leakBefore + 1)
      #expect(SoundnessProbeConfiguration.lastTeardownLeakUnreachableCount == 3)
      #expect(SoundnessProbeConfiguration.lastViolationDetail == "census orphan")
      #expect(
        SoundnessProbeConfiguration.lastViolationDetailByKind[.teardownCoherenceLeak]
          == "census orphan"
      )
    }
  }

  @Test("registration publication violations are counted with detail")
  func registrationPublicationViolationRecordsCountAndDetail() {
    withRestoredProbeState {
      let before = SoundnessProbeConfiguration.registrationPublicationViolationCount
      SoundnessProbeConfiguration.recordRegistrationPublicationViolation("keys diverged")
      #expect(
        SoundnessProbeConfiguration.registrationPublicationViolationCount == before + 1
      )
      #expect(SoundnessProbeConfiguration.lastViolationDetail == "keys diverged")
    }
  }

  @Test("raster damage mismatches are counted with detail")
  func rasterDamageMismatchRecordsCountAndDetail() {
    withRestoredProbeState {
      let before = SoundnessProbeConfiguration.rasterDamageMismatchCount
      SoundnessProbeConfiguration.recordRasterDamageMismatch("rows [3] diverged")
      #expect(SoundnessProbeConfiguration.rasterDamageMismatchCount == before + 1)
      #expect(SoundnessProbeConfiguration.lastViolationDetail == "rows [3] diverged")
    }
  }

  @Test("snapshot attributes publication and leak growth and excludes informational counters")
  func snapshotAttributesPublicationAndLeakGrowth() {
    withRestoredProbeState {
      let before = SoundnessCounterSnapshot.current()
      SoundnessProbeConfiguration.recordAutomaticLifetimeAnchor()
      SoundnessProbeConfiguration.recordRegistrationPublicationViolation("publication")
      SoundnessProbeConfiguration.recordTeardownCoherenceLeak(
        "leak",
        unreachableCount: 7
      )

      let after = SoundnessCounterSnapshot.current()
      #expect(after.automaticLifetimeAnchorCount == before.automaticLifetimeAnchorCount + 1)
      #expect(
        after.registrationPublicationViolationCount
          == before.registrationPublicationViolationCount + 1
      )
      #expect(after.teardownCoherenceLeakCount == before.teardownCoherenceLeakCount + 1)
      #expect(after.lastTeardownLeakUnreachableCount == 7)
      #expect(
        after.violationGrowth(since: before) == [
          .init(kind: .teardownCoherenceLeak, count: 1, detail: "leak"),
          .init(kind: .registrationPublication, count: 1, detail: "publication"),
        ])
    }
  }

  // MARK: - Gating & sampling math (this is how the release #else logic is validated)

  @Test("every frame is sampled at period 1")
  func samplesEveryFrameAtPeriodOne() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = true
      SoundnessProbeConfiguration.sampleEveryNFrames = 1
      for frame: UInt64 in 0...3 {
        #expect(SoundnessProbeConfiguration.sampler.samples(frameID: frame))
      }
    }
  }

  @Test("1-in-N sampling answers yes only on multiples of N")
  func samplesEveryNthFrame() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = true
      SoundnessProbeConfiguration.sampleEveryNFrames = 4
      let expectations: [(UInt64, Bool)] = [
        (0, true), (1, false), (2, false), (3, false), (4, true), (5, false), (8, true),
      ]
      for (frame, expected) in expectations {
        #expect(
          SoundnessProbeConfiguration.sampler.samples(frameID: frame) == expected,
          "frame \(frame)"
        )
      }
    }
  }

  @Test("a zero period is clamped to 1, never a divide-by-zero")
  func zeroPeriodIsClamped() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = true
      SoundnessProbeConfiguration.sampleEveryNFrames = 0
      #expect(SoundnessProbeConfiguration.sampler.samples(frameID: 3))
    }
  }

  @Test("a disabled probe never samples")
  func disabledProbeNeverSamples() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = false
      SoundnessProbeConfiguration.sampleEveryNFrames = 1
      #expect(SoundnessProbeConfiguration.sampler.samples(frameID: 0) == false)
      let graph = ViewGraph()
      #expect(graph.frameSampling.soundnessOracles == false)
      graph.beginFrame()
      #expect(graph.frameSampling.soundnessOracles == false)
    }
  }

  // MARK: - The per-graph latch

  @Test("a graph latches its own sampling decision, and another graph's frames leave it alone")
  func samplingDecisionIsPerGraph() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = true
      SoundnessProbeConfiguration.sampleEveryNFrames = 2
      let first = ViewGraph()
      let second = ViewGraph()

      // Frame 1 of the first graph is off the period.
      first.beginFrame()
      #expect(first.frameSampling.soundnessOracles == false)

      // The second graph reaches a sampled frame. A process-wide latch would
      // now answer yes for the first graph too.
      second.beginFrame()
      second.beginFrame()
      #expect(second.frameSampling.soundnessOracles)
      #expect(first.frameSampling.soundnessOracles == false)

      // And the other way round: the first graph's sampled frame 2 stays
      // sampled while the second graph moves to its unsampled frame 3.
      first.beginFrame()
      second.beginFrame()
      #expect(first.frameSampling.soundnessOracles)
      #expect(second.frameSampling.soundnessOracles == false)
    }
  }

  @Test("before its first frame a graph is sampled only when every frame is")
  func graphBeforeItsFirstFrameIsSampledOnlyAtEveryFrame() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = true
      // Release's rate. The renderer checkpoints a graph before the graph's
      // first frame, and that checkpoint must not pay for an oracle.
      SoundnessProbeConfiguration.sampleEveryNFrames = 256
      let sampledRate = ViewGraph()
      #expect(sampledRate.frameSampling.soundnessOracles == false)
      sampledRate.beginFrame()
      #expect(sampledRate.frameSampling.soundnessOracles == false)

      // The DEBUG rate: work on a graph that never begins a frame runs the
      // oracles, whichever graphs ran before it in the process.
      SoundnessProbeConfiguration.sampleEveryNFrames = 1
      #expect(ViewGraph().frameSampling.soundnessOracles)
    }
  }

  @Test("a change to the probe's switch reaches a graph at its next frame")
  func switchReachesGraphAtNextFrame() {
    withRestoredProbeState {
      SoundnessProbeConfiguration.isEnabled = true
      SoundnessProbeConfiguration.sampleEveryNFrames = 1
      let graph = ViewGraph()
      graph.beginFrame()
      #expect(graph.frameSampling.soundnessOracles)

      SoundnessProbeConfiguration.isEnabled = false
      #expect(graph.frameSampling.soundnessOracles)
      graph.beginFrame()
      #expect(graph.frameSampling.soundnessOracles == false)
    }
  }

  @Test("one sampler type serves both configurations, each at its own rate")
  func oneSamplerServesBothConfigurations() {
    withRestoredProbeState {
      let memoSampler = MemoSkipTrace.sampler
      defer { MemoSkipTrace.sampler = memoSampler }
      SoundnessProbeConfiguration.sampler = OracleFrameSampler(
        isEnabled: true, sampleEveryNFrames: 1)
      MemoSkipTrace.sampler = OracleFrameSampler(isEnabled: true, sampleEveryNFrames: 2)

      let graph = ViewGraph()
      graph.beginFrame()
      #expect(
        graph.frameSampling
          == OracleFrameSampling(soundnessOracles: true, memoShadowOracle: false))
      #expect(MemoSkipTrace.observes(graph) == false)
      graph.beginFrame()
      #expect(
        graph.frameSampling
          == OracleFrameSampling(soundnessOracles: true, memoShadowOracle: true))
      #expect(MemoSkipTrace.observes(graph))
      #expect(MemoSkipTrace.observes(nil) == false)

      // The observer's switch cuts observation off at once, without waiting
      // for the graph's next frame.
      MemoSkipTrace.isEnabled = false
      #expect(MemoSkipTrace.observes(graph) == false)
    }
  }

  // MARK: - The extracted stamp-coherence oracle

  /// Builds a stamped two-level graph and returns its root live node + the
  /// coherently stamped committed snapshot.
  private func stampedRootAndSnapshot() throws -> (root: ViewNode, committed: ResolvedNode) {
    let graph = ViewGraph()
    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: testIdentity("Root"),
        kind: .root,
        children: [
          ResolvedNode(identity: testIdentity("Root", "Leaf"), kind: .view(.init("Leaf")))
        ]
      )
    )
    let committed = graph.resolvedTree()
    let rootID = try #require(committed.viewNodeID)
    let root = try #require(graph.nodeForViewNodeID(rootID))
    return (root, committed)
  }

  @Test("a coherently stamped subtree reports no violation")
  func soundSubtreeHasNoViolation() throws {
    let (root, committed) = try stampedRootAndSnapshot()
    #expect(root.resolvedStampsCoherenceViolation(committed, children: root.liveChildren) == nil)
  }

  @Test("count mismatch is tolerated, not reported as a violation")
  func countMismatchIsTolerated() throws {
    // Group splices / capture-host injections legitimately misalign child
    // counts; the oracle stops descending rather than false-positive.
    let (root, committed) = try stampedRootAndSnapshot()
    #expect(root.resolvedStampsCoherenceViolation(committed, children: []) == nil)
  }

  @Test("a divergent value stamp is detected and recorded")
  func divergentStampIsDetected() throws {
    try withRestoredProbeState {
      let (root, committed) = try stampedRootAndSnapshot()

      var corrupted = committed
      corrupted.viewNodeID = ViewNodeID(rawValue: 999_999)  // diverges from the live root

      let violation = root.resolvedStampsCoherenceViolation(corrupted, children: root.liveChildren)
      #expect(violation != nil)
      #expect(violation?.contains("diverges") == true)

      let before = SoundnessProbeConfiguration.stampCoherenceViolationCount
      SoundnessProbeConfiguration.recordStampCoherenceViolation(violation ?? "")
      #expect(SoundnessProbeConfiguration.stampCoherenceViolationCount == before + 1)
      #expect(SoundnessProbeConfiguration.lastViolationDetail != nil)
    }
  }
}
