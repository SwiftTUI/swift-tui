import Foundation
import Testing

@testable import TermUIPerf

struct CompareCommandTests {
  @Test("compare classifies clear win")
  func compareClassifiesClearWin() {
    let comparison = CompareCommand.compare(
      base: summary(latencyValues: [20, 30, 40], cpuSeconds: 1.0, mode: "sync"),
      candidate: summary(latencyValues: [10, 15, 20], cpuSeconds: 0.8, mode: "async")
    )

    #expect(comparison.classification == .clearWin)
    #expect(isApproximately(comparison.inputLatencyP95Delta, -19.5))
    #expect(isApproximately(comparison.totalCPUSecondsDelta, -0.2))
  }

  @Test("compare refuses mixed emission lanes")
  func compareRefusesMixedEmissionLanes() {
    #expect(throws: PerfCompareError.mixedEmissionLane(base: false, candidate: true)) {
      try CompareCommand.requireMatchingEmissionLanes(base: false, candidate: true)
    }
    #expect(throws: Never.self) {
      try CompareCommand.requireMatchingEmissionLanes(base: true, candidate: true)
      try CompareCommand.requireMatchingEmissionLanes(base: false, candidate: false)
    }
  }

  @Test("compare refuses mixed build configurations")
  func compareRefusesMixedBuildConfigurations() {
    #expect(
      throws: PerfCompareError.mixedBuildConfiguration(base: "debug", candidate: "release")
    ) {
      try CompareCommand.requireMatchingBuildConfigurations(
        base: "debug",
        candidate: "release"
      )
    }
    #expect(throws: Never.self) {
      try CompareCommand.requireMatchingBuildConfigurations(
        base: "release",
        candidate: "release"
      )
    }
  }

  @Test("compare classifies latency win with CPU cost")
  func compareClassifiesLatencyWinWithCPUCost() {
    let comparison = CompareCommand.compare(
      base: summary(latencyValues: [20, 30, 40], cpuSeconds: 1.0, mode: "sync"),
      candidate: summary(latencyValues: [10, 15, 20], cpuSeconds: 1.2, mode: "async")
    )

    #expect(comparison.classification == .latencyWinWithCPUCost)
  }

  @Test("compare classifies CPU regression")
  func compareClassifiesCPURegression() {
    let comparison = CompareCommand.compare(
      base: summary(latencyValues: [20, 30, 40], cpuSeconds: 1.0, mode: "sync"),
      candidate: summary(latencyValues: [20, 30, 40], cpuSeconds: 1.2, mode: "async")
    )

    #expect(comparison.classification == .cpuRegression)
  }

  @Test("compare formats summary deltas")
  func compareFormatsSummaryDeltas() {
    let comparison = CompareCommand.compare(
      base: summary(latencyValues: [20, 30, 40], cpuSeconds: 1.0, mode: "sync"),
      candidate: summary(latencyValues: [10, 15, 20], cpuSeconds: 1.2, mode: "async")
    )
    let output = CompareCommand.format(comparison)

    #expect(output.contains("classification: latency win with CPU cost"))
    #expect(output.contains("input latency p95 ms:"))
    #expect(output.contains("total CPU seconds:"))
    #expect(output.contains("CPU seconds/diagnostic frame:"))
    #expect(output.contains("elided frames:"))
    #expect(output.contains("worker layout compute p95 ms:"))
    #expect(output.contains("layout-dependent main-actor fallbacks:"))
  }

  @Test("compare classifies idle CPU-only improvements without latency")
  func compareClassifiesIdleCPUOnlyImprovements() {
    let comparison = CompareCommand.compare(
      base: summary(latencyValues: [], cpuSeconds: 1.0, mode: "async"),
      candidate: summary(latencyValues: [], cpuSeconds: 0.8, mode: "async")
    )

    #expect(comparison.classification == .clearWin)
    #expect(comparison.inputLatencyP95Delta == nil)
    #expect(isApproximately(comparison.totalCPUSecondsDelta, -0.2))
  }

  @Test("compare loads summary files from run directories")
  func compareLoadsSummaryFilesFromRunDirectories() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("termui-perf-compare-\(UUID().uuidString)", isDirectory: true)
    let baseDirectory = root.appendingPathComponent("base", isDirectory: true)
    let candidateDirectory = root.appendingPathComponent("candidate", isDirectory: true)
    try FileManager.default.createDirectory(
      at: baseDirectory,
      withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
      at: candidateDirectory,
      withIntermediateDirectories: true
    )
    defer {
      try? FileManager.default.removeItem(at: root)
    }

    try write(
      summary(latencyValues: [20, 30, 40], cpuSeconds: 1.0, mode: "sync"), to: baseDirectory)
    try write(
      summary(latencyValues: [10, 15, 20], cpuSeconds: 1.2, mode: "async"),
      to: candidateDirectory
    )

    let comparison = try CompareCommand.compare(
      baseRunDirectory: baseDirectory,
      candidateRunDirectory: candidateDirectory
    )

    #expect(comparison.classification == .latencyWinWithCPUCost)
  }

  @Test("summary files reject negative frame counts and work counters before differencing")
  func invalidCounts() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let base = root.appendingPathComponent("base")
    let candidate = root.appendingPathComponent("candidate")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: true)
    var record = summary(latencyValues: [], cpuSeconds: 0, mode: "sync")
    record.diagnosticFrameCount = .max
    record.deterministicCounters = .init(answeredInputs: .max)
    try write(record, to: candidate)
    record.diagnosticFrameCount = -1
    try write(record, to: base)
    #expect(throws: InvalidPerfCount(name: "diagnostic_frame_count", value: -1)) {
      try CompareCommand.compare(baseRunDirectory: base, candidateRunDirectory: candidate)
    }
    record.diagnosticFrameCount = 0
    record.deterministicCounters?.answeredInputs = -1
    try write(record, to: base)
    #expect(throws: InvalidPerfCount(name: "answered_inputs", value: -1)) {
      try CompareCommand.compare(baseRunDirectory: base, candidateRunDirectory: candidate)
    }
    record.deterministicCounters?.answeredInputs = 0
    try write(record, to: base)
    let result = try CompareCommand.compare(
      baseRunDirectory: base, candidateRunDirectory: candidate)
    #expect(result.diagnosticFrameCountDelta == Int.max)
    #expect(
      result.deterministicCounterDeltas.first { $0.name == "answered_inputs" }?.delta == Int.max)
  }

  @Test("artifact text cannot issue terminal commands or inject extra log lines")
  func terminalControls() throws {
    let name = "雪🌻\u{1b}]0;x\u{7}\r\n\t\u{9b}\u{7f}\u{2028}"
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    var record = summary(latencyValues: [], cpuSeconds: 0, mode: name)
    record.scenario = name
    try write(record, to: root)
    let result = try CompareCommand.compare(baseRunDirectory: root, candidateRunDirectory: root)
    #expect(result.base.scenario == name)
    let aggregate = AggregateComparison(
      scenario: name,
      metrics: [
        .init(
          metric: name, baseMedian: 0, candidateMedian: 1, delta: 1, noiseBand: 0,
          verdict: .real)
      ])
    let failed = CompareCommand.evaluateGate(aggregate, requireImprovement: [name])
    #expect(!failed.passed)
    let ratchet = BenchRatchet.evaluate(
      current: [:], baseline: [name: .init(value: 1)],
      scenario: "test", lane: "cold")
    let escaped = #"雪🌻\u{1b}]0;x\u{7}\u{d}\u{a}\u{9}\u{9b}\u{7f}\u{2028}"#
    for output in [
      CompareCommand.format(result), CompareCommand.format(aggregate),
      CompareCommand.formatGate(failed), BenchRatchet.format(ratchet),
      PerfCompareError.mixedBuildConfiguration(base: name, candidate: "release").description,
    ] {
      #expect(output.contains(escaped))
      #expect(
        !output.unicodeScalars.contains {
          $0.value != 10 && ($0.value < 32 || (127...159).contains($0.value))
        })
    }
  }

  private func summary(
    latencyValues: [Double],
    cpuSeconds: Double,
    mode: String
  ) -> PerfSummary {
    PerfSummary(
      scenario: "gallery-animation-click",
      renderMode: mode,
      iterationCount: 3,
      committedFrameCount: 3,
      diagnosticFrameCount: 5,
      skippedFrameCount: 2,
      elidedFrameCount: 1,
      cancelledFrameCount: 1,
      inputToPresentLatencyMs: PerfDistribution(values: latencyValues),
      inputToSettledLatencyMs: PerfDistribution(values: latencyValues),
      frameIntervalMs: PerfDistribution(values: [10, 12]),
      totalCPUSeconds: cpuSeconds,
      cpuSecondsPerCommittedFrame: cpuSeconds / 3,
      cpuSecondsPerDiagnosticFrame: cpuSeconds / 5,
      cpuSecondsPerInputEvent: cpuSeconds / 3,
      mainActorBlockedRatio: 0.1,
      mainActorSuspendedRatio: 0.2,
      workerLayoutEnqueueMs: PerfDistribution(values: [1, 2, 3]),
      workerLayoutComputeMs: PerfDistribution(values: [4, 5, 6]),
      workerRasterEnqueueMs: PerfDistribution(values: [1, 1, 2]),
      workerRasterComputeMs: PerfDistribution(values: [2, 3, 4]),
      presentDurationMs: PerfDistribution(values: [1, 2]),
      completedDropCount: 2,
      customLayoutFallbackCount: 3,
      layoutDependentMainActorFallbackCount: 4
    )
  }

  private func write(_ summary: PerfSummary, to directory: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(summary).write(to: directory.appendingPathComponent("summary.json"))
  }

  private func isApproximately(_ actual: Double?, _ expected: Double) -> Bool {
    guard let actual else {
      return false
    }
    return abs(actual - expected) < 0.000_001
  }
}
