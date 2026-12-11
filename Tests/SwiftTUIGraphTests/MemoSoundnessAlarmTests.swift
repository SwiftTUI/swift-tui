import Testing

@testable import SwiftTUIGraph

/// Coverage for the memo-soundness alarm (F90): the shadow oracle's unsound
/// class splits into per-resolve entity bookkeeping (histogram-only) and
/// *content* divergence (a comparator false-equal — the class that would have
/// served stale UI had the production gate skipped the node). Only a no-reads
/// content divergence raises the cumulative alarm on
/// `SoundnessProbeConfiguration`, which the run loop routes to the host as a
/// `RuntimeIssue` alongside the other F34 soundness counters.
@MainActor
@Suite("Memo soundness alarm", .serialized)
struct MemoSoundnessAlarmTests {
  /// Save and restore every process-global static this suite touches so an
  /// enabled trace or a synthetic alarm never leaks into unrelated suites.
  private func withRestoredTraceAndAlarmState(_ body: () throws -> Void) rethrows {
    let enabled = MemoSkipTrace.isEnabled
    let sample = MemoSkipTrace.sampleEveryNFrames
    let probeEnabled = SoundnessProbeConfiguration.isEnabled
    let traceEnabled = SoundnessProbeConfiguration.isTraceEnabled
    let alarmCount = SoundnessProbeConfiguration.memoUnsoundSkipCount
    let detail = SoundnessProbeConfiguration.lastViolationDetail
    let detailsByKind = SoundnessProbeConfiguration.lastViolationDetailByKind
    defer {
      MemoSkipTrace.isEnabled = enabled
      MemoSkipTrace.sampleEveryNFrames = sample
      MemoSkipTrace.reset()
      SoundnessProbeConfiguration.isEnabled = probeEnabled
      SoundnessProbeConfiguration.isTraceEnabled = traceEnabled
      SoundnessProbeConfiguration.memoUnsoundSkipCount = alarmCount
      SoundnessProbeConfiguration.lastViolationDetail = detail
      SoundnessProbeConfiguration.lastViolationDetailByKind = detailsByKind
    }
    // This suite asserts the alarm channel itself, so its synthetic records
    // must not become gate findings.
    SoundnessProbeConfiguration.isEnabled = false
    SoundnessProbeConfiguration.isTraceEnabled = false
    try body()
  }

  /// A graph inside a frame that the memo shadow oracle observes. The
  /// recorders count only for a graph whose current frame is observed.
  private func beginObservedFrame() -> ViewGraph {
    MemoSkipTrace.isEnabled = true
    MemoSkipTrace.sampleEveryNFrames = 1
    let graph = ViewGraph()
    graph.beginFrame()
    MemoSkipTrace.reset()
    return graph
  }

  private func leafPair() -> (ResolvedNode, ResolvedNode) {
    let node = ResolvedNode(identity: testIdentity("Root"), kind: .view(.init("Leaf")))
    return (node, node)
  }

  // MARK: - Content-vs-bookkeeping classification

  @Test("entity bookkeeping divergence alone is not a content divergence")
  func bookkeepingOnlyDivergenceIsNotContent() {
    var (current, committed) = leafPair()
    current.entityIdentity = EntityIdentity("entity", occurrence: 0)
    committed.entityIdentity = EntityIdentity("entity", occurrence: 1)

    #expect(!current.memoReuseEquivalent(to: committed))
    #expect(current.memoUnsoundContentDivergence(from: committed) == nil)
    #expect(current.memoFirstDifferingField(from: committed) == "entityIdentity")
  }

  @Test("a content divergence is never masked by a coincident bookkeeping diff")
  func contentDivergenceIsNotMaskedByBookkeeping() {
    var (current, committed) = leafPair()
    // Both a bookkeeping diff (entity occurrence) and a content diff (kind):
    // the classifier and the histogram must both surface the content field.
    current.entityIdentity = EntityIdentity("entity", occurrence: 0)
    committed.entityIdentity = EntityIdentity("entity", occurrence: 1)
    committed.kind = .view(.init("Renamed"))

    #expect(current.memoUnsoundContentDivergence(from: committed) == "kind")
    #expect(current.memoFirstDifferingField(from: committed) == "kind")
  }

  @Test("a child content divergence surfaces with its path")
  func childContentDivergenceSurfaces() {
    let child = ResolvedNode(identity: testIdentity("Root", "Leaf"), kind: .view(.init("Leaf")))
    var changedChild = child
    changedChild.kind = .view(.init("Renamed"))
    let current = ResolvedNode(
      identity: testIdentity("Root"), kind: .root, children: [child]
    )
    let committed = ResolvedNode(
      identity: testIdentity("Root"), kind: .root, children: [changedChild]
    )

    #expect(current.memoUnsoundContentDivergence(from: committed) == "child.kind")
  }

  @Test("oracle-equivalent nodes report no differing field")
  func equivalentNodesReportNoField() {
    let (current, committed) = leafPair()
    #expect(current.memoReuseEquivalent(to: committed))
    #expect(current.memoUnsoundContentDivergence(from: committed) == nil)
    #expect(current.memoFirstDifferingField(from: committed) == nil)
  }

  // MARK: - Alarm intake

  @Test("a no-reads content divergence raises the memo-soundness alarm")
  func noReadsContentDivergenceRaisesAlarm() {
    withRestoredTraceAndAlarmState {
      let graph = beginObservedFrame()
      let before = SoundnessProbeConfiguration.memoUnsoundSkipCount
      MemoSkipTrace.recordUnsoundSkip(
        hadReads: false,
        contentDivergenceField: "drawPayload",
        firstDifferingField: "drawPayload",
        in: graph
      )
      #expect(SoundnessProbeConfiguration.memoUnsoundSkipCount == before + 1)
      #expect(MemoSkipTrace.unsoundContentNoReads == 1)
      #expect(SoundnessProbeConfiguration.lastViolationDetail?.contains("drawPayload") == true)
    }
  }

  @Test("the alarm detail names the diverging node and its view type")
  func alarmDetailNamesNodeAndViewType() {
    // A bare field name ("drawEffects diverged") gave a gallery user nothing
    // to bisect; the identity path and view type pin the authored site.
    withRestoredTraceAndAlarmState {
      let graph = beginObservedFrame()
      MemoSkipTrace.recordUnsoundSkip(
        hadReads: false,
        contentDivergenceField: "drawEffects",
        firstDifferingField: "drawEffects",
        identity: testIdentity("Root", "Cards", "HStack[1]"),
        viewTypeName: "ModifiedContent<ZStack, DrawEffectModifier>",
        in: graph
      )
      let detail = SoundnessProbeConfiguration.lastViolationDetail ?? ""
      #expect(detail.contains("drawEffects"))
      #expect(detail.contains("Root/Cards/HStack[1]"), "detail: \(detail)")
      #expect(detail.contains("(ModifiedContent<ZStack, DrawEffectModifier>)"), "detail: \(detail)")
    }
  }

  @Test("a with-reads divergence never alarms (dependency-explained re-run)")
  func withReadsDivergenceDoesNotAlarm() {
    withRestoredTraceAndAlarmState {
      let graph = beginObservedFrame()
      let before = SoundnessProbeConfiguration.memoUnsoundSkipCount
      MemoSkipTrace.recordUnsoundSkip(
        hadReads: true,
        contentDivergenceField: "drawPayload",
        firstDifferingField: "drawPayload",
        in: graph
      )
      #expect(SoundnessProbeConfiguration.memoUnsoundSkipCount == before)
      #expect(MemoSkipTrace.unsoundWithReads == 1)
      #expect(MemoSkipTrace.unsoundContentNoReads == 0)
    }
  }

  @Test("a bookkeeping-only no-reads divergence never alarms")
  func bookkeepingOnlyDivergenceDoesNotAlarm() {
    withRestoredTraceAndAlarmState {
      let graph = beginObservedFrame()
      let before = SoundnessProbeConfiguration.memoUnsoundSkipCount
      MemoSkipTrace.recordUnsoundSkip(
        hadReads: false,
        contentDivergenceField: nil,
        firstDifferingField: "entityIdentity",
        in: graph
      )
      #expect(SoundnessProbeConfiguration.memoUnsoundSkipCount == before)
      #expect(MemoSkipTrace.unsoundNoReads == 1)
      #expect(MemoSkipTrace.unsoundContentNoReads == 0)
      #expect(MemoSkipTrace.unsoundFieldCounts["entityIdentity"] == 1)
    }
  }

  @Test("an unobserved frame records nothing and never alarms")
  func unobservedFrameRecordsNothing() {
    withRestoredTraceAndAlarmState {
      let graph = beginObservedFrame()
      graph.frameSampling.memoShadowOracle = false
      let before = SoundnessProbeConfiguration.memoUnsoundSkipCount
      MemoSkipTrace.recordUnsoundSkip(
        hadReads: false,
        contentDivergenceField: "drawPayload",
        firstDifferingField: "drawPayload",
        in: graph
      )
      #expect(SoundnessProbeConfiguration.memoUnsoundSkipCount == before)
      #expect(MemoSkipTrace.unsoundSkip == 0)
    }
  }

  @Test("a record names its graph, and another graph's observed frame does not make it count")
  func recordersCountOnlyForTheirOwnGraph() {
    withRestoredTraceAndAlarmState {
      let observed = beginObservedFrame()
      let unobserved = ViewGraph()
      unobserved.frameSampling.memoShadowOracle = false

      MemoSkipTrace.recordComputed(in: unobserved)
      MemoSkipTrace.recordComputed(in: nil)
      #expect(MemoSkipTrace.computed == 0)

      MemoSkipTrace.recordComputed(in: observed)
      #expect(MemoSkipTrace.computed == 1)
    }
  }
}
