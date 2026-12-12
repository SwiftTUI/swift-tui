@_spi(Launch) import SwiftTUIRuntime

#if !canImport(WASILibc)
  import Foundation
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Android)
  import Android
#elseif canImport(Musl)
  import Musl
#elseif canImport(ucrt)
  import CRT
#endif

/// Owns the live profiling session.
/// It builds the configured sinks and connects the runtime frame contract to them.
/// It also runs the periodic memory and CPU timers.
/// Activation is idempotent. It does nothing if no configuration resolves.
@MainActor
public final class ProfileActivation {
  /// What a profile misses.
  package enum Gap: String, RuntimeIssueReason {
    case cpuReading
    case sinkFile
  }

  public static let shared = ProfileActivation()

  private var activated = false
  private var sinks: [any ProfileSink] = []
  private var timerTasks: [Task<Void, Never>] = []
  /// Candidate `presents.tsv` paths derived from the configured TSV sinks.
  private var presentsPaths: [String] = []
  /// Retains the installed output-write sink for this session; the
  /// registry holds it too, but ownership belongs here alongside `sinks`.
  private var outputWriteSink: (any TerminalOutputWriteSink)?

  private let readCPU: @MainActor () throws -> ProcessCPUReading
  private let environmentValue: (String) -> String?
  private var hasReportedEnvironment = false

  /// A test gives a CPU that cannot be read, or an environment of its own.
  package init(
    readCPU: @escaping @MainActor () throws -> ProcessCPUReading = {
      try CPUSampler.readCurrentUsage()
    },
    environmentValue: @escaping (String) -> String? = { ProfileActivation.processValue($0) }
  ) {
    self.readCPU = readCPU
    self.environmentValue = environmentValue
  }

  /// Activates with an explicit config, or — when `explicit` is `nil` — with the
  /// config parsed from `SWIFTTUI_PROFILE`. Does nothing on a second call or
  /// when no config resolves. A value that does not parse is reported once.
  package func activateIfNeeded(config explicit: ProfileConfig?) {
    guard !activated else {
      return
    }
    guard let config = explicit ?? environmentConfig(), !config.signals.isEmpty else {
      return
    }
    activated = true
    activate(config)
  }

  private func environmentConfig() -> ProfileConfig? {
    var reader = EnvironmentValueReader(environmentValue: environmentValue)
    let config = reader.value(
      .profile, expecting: "signals and sinks, such as frames,cpu@1s;tsv=profile.tsv"
    ) { EnvProfileParser.parse($0) }
    // A scene asks again each time that it is evaluated.
    if !hasReportedEnvironment {
      hasReportedEnvironment = true
      for issue in reader.issues { RuntimeIssueMailbox.record(issue) }
    }
    return config
  }

  private func report(_ gap: Gap, message: String, detail: String) {
    RuntimeIssueMailbox.record(
      RuntimeIssue(
        severity: .warning, code: .Profile.notRecorded, origin: .system, message: message,
        reason: .init(gap), detail: detail))
  }

  /// Test seam: activate with explicit sinks, bypassing descriptor → sink
  /// construction and env parsing.
  package func activate(signals: Set<ProfileConfig.Signal>, sinks: [any ProfileSink]) {
    guard !activated else {
      return
    }
    activated = true
    self.sinks = sinks
    installSignals(signals)
  }

  private func activate(_ config: ProfileConfig) {
    let descriptors = Self.resolvedDescriptors(config.sinks)
    sinks = makeSinks(descriptors)
    let authoredPaths = Set(
      descriptors.compactMap { descriptor -> String? in
        switch descriptor {
        case .tsv(let path), .jsonl(let path): canonicalPath(path)
        case .summary: nil
        }
      })
    var seen: Set<String> = []
    presentsPaths = descriptors.compactMap { descriptor in
      guard case .tsv(let path) = descriptor else { return nil }
      var candidate = Self.presentsPath(besideFramesPath: path)
      // Protect every authored destination, including a JSONL file or a second
      // frames sink. Normalize aliases before comparison and open each sidecar
      // once when several frame sinks share its directory.
      while authoredPaths.contains(canonicalPath(candidate)) {
        candidate += ".presents.tsv"
      }
      guard seen.insert(canonicalPath(candidate)).inserted else { return nil }
      return candidate
    }
    installSignals(config.signals)
  }

  /// Fills the bare-`tsv`/`jsonl` descriptors (empty path) with their debug
  /// bundle destinations (`profile.tsv` / `profile.jsonl`); drops them when
  /// no bundle directory is active.
  nonisolated static func resolvedDescriptors(
    _ descriptors: [ProfileConfig.SinkDescriptor]
  ) -> [ProfileConfig.SinkDescriptor] {
    descriptors.compactMap { descriptor in
      switch descriptor {
      case .summary:
        return descriptor
      case .tsv(let path):
        guard path.isEmpty else {
          return descriptor
        }
        return DebugLogRouter.resolvedFilePath(override: nil, bundleFileName: "profile.tsv")
          .map { resolved in .tsv(path: resolved) }
      case .jsonl(let path):
        guard path.isEmpty else {
          return descriptor
        }
        return DebugLogRouter.resolvedFilePath(override: nil, bundleFileName: "profile.jsonl")
          .map { resolved in .jsonl(path: resolved) }
      }
    }
  }

  /// Opens the `presents.tsv` sibling for each TSV sink the `frames` signal
  /// writes to.
  ///
  /// The grammar is deliberately untouched: write completion is part of what
  /// `frames` means, it just cannot ride the frame row (it happens after
  /// commit, on another queue). The file is a sibling rather than extra
  /// columns so every existing `frame-diagnostics.tsv` consumer keeps its per-row
  /// independence.
  ///
  /// Only the real terminal host runs an asynchronous output writer, so
  /// on other hosts this file is opened and stays empty — which is the honest
  /// outcome. A synchronous host's "write latency" would be a fabricated zero.
  private func installOutputWriteSinkIfNeeded(_ signals: Set<ProfileConfig.Signal>) {
    guard signals.contains(.frames) else { return }
    let destinations = presentsPaths.compactMap { TerminalOutputWriteTSVSink(path: $0) }
    guard !destinations.isEmpty else { return }
    let sink = TerminalOutputWriteFanout(sinks: destinations)
    outputWriteSink = sink
    ProfilingRegistry.shared.outputWriteSink = sink
  }

  /// `presents.tsv` beside the frames file: same directory, fixed name. Fixed
  /// rather than derived from the frames file name so a reducer can find it
  /// without knowing what the operator called the frames file.
  nonisolated static func presentsPath(besideFramesPath framesPath: String) -> String {
    guard let separatorIndex = framesPath.lastIndex(of: "/") else {
      return "presents.tsv"
    }
    return framesPath[...separatorIndex] + "presents.tsv"
  }

  private func canonicalPath(_ path: String) -> String {
    #if canImport(WASILibc)
      path
    #else
      URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    #endif
  }

  private func installSignals(_ signals: Set<ProfileConfig.Signal>) {
    if signals.contains(.frames) {
      ProfilingRegistry.shared.frameSink = ProfileFrameBridge(sinks: sinks)
    }
    installOutputWriteSinkIfNeeded(signals)
    for signal in signals {
      switch signal {
      case .frames:
        break
      case .memory(let interval):
        startTimer(interval) { [weak self] in self?.collectMemory() }
      case .cpu(let interval):
        startCPUTimer(interval)
      }
    }
  }

  /// Snapshots occupancy once and emits it to every sink. Extracted so tests can
  /// drive a tick without the timer.
  package func collectMemory() {
    let snapshots = MemoryMetricCollector().collect()
    emit(.memory(snapshots))
  }

  private func emit(_ record: ProfileRecord) {
    for sink in sinks {
      sink.emit(record)
    }
  }

  /// Cancels the timers and flushes every sink's reduced report. Call at app
  /// shutdown so buffered sinks (summary) produce output.
  public func finish() {
    for task in timerTasks {
      task.cancel()
    }
    timerTasks = []
    for sink in sinks {
      sink.finish()
    }
  }

  private func startTimer(_ interval: Duration, _ tick: @escaping @MainActor () -> Void) {
    let task = Task { @MainActor in
      while !Task.isCancelled {
        do {
          try await Task.sleep(for: interval)
        } catch {
          // recovery-ok: cancelled, because the profile ends.
          break
        }
        tick()
      }
    }
    timerTasks.append(task)
  }

  private func startCPUTimer(_ interval: Duration) {
    let task = Task { @MainActor [weak self] in
      var previous = self?.cpuReading()
      while !Task.isCancelled {
        do {
          try await Task.sleep(for: interval)
        } catch {
          // recovery-ok: cancelled, because the profile ends.
          break
        }
        guard let end = self?.cpuReading() else { continue }
        if let previous { self?.emit(.cpu(CPUSampler.sampleDelta(from: previous, to: end))) }
        previous = end
      }
    }
    timerTasks.append(task)
  }

  /// The CPU that the process used until now, or `nil` after a failed reading.
  package func cpuReading() -> ProcessCPUReading? {
    do {
      return try readCPU()
    } catch {
      // recovery-reported: profile.notRecorded
      report(
        .cpuReading, message: "The CPU time of the process could not be read for the profile.",
        detail: String(describing: error))
      return nil
    }
  }

  private func fileSink(_ path: String, format: FileProfileSink.Format) -> (any ProfileSink)? {
    if let sink = FileProfileSink(path: path, format: format) { return sink }
    report(
      .sinkFile, message: "The file of a profile could not be opened. SwiftTUI does not write it.",
      detail: path)
    return nil
  }

  private func makeSinks(_ descriptors: [ProfileConfig.SinkDescriptor]) -> [any ProfileSink] {
    // With no sink named, fall back to a summary on stderr so activation is
    // never silent.
    guard !descriptors.isEmpty else {
      return [SummarySink()]
    }
    return descriptors.compactMap { descriptor in
      switch descriptor {
      case .summary:
        SummarySink()
      case .tsv(let path):
        fileSink(path, format: .tsv)
      case .jsonl(let path):
        fileSink(path, format: .jsonl)
      }
    }
  }

  nonisolated private static func processValue(_ name: String) -> String? {
    #if canImport(WASILibc)
      return nil
    #else
      // Routed through the shared reader so the Windows secure-CRT spelling
      // (`_dupenv_s`) lives in exactly one place.
      return FeatureFlags.environmentValue(named: name)
    #endif
  }
}

/// Bridges the runtime's per-frame ``FrameDiagnosticSink`` contract into the
/// product's ``ProfileSink`` fan-out: derives the rich record once and emits it
/// to every sink.
@MainActor
final class ProfileFrameBridge: FrameDiagnosticSink {
  private let sinks: [any ProfileSink]

  init(sinks: [any ProfileSink]) {
    self.sinks = sinks
  }

  func record(_ sample: RuntimeFrameSample) {
    let record = FrameRecordDerivation.record(from: sample)
    for sink in sinks {
      sink.emit(.frame(record))
    }
  }
}

private struct TerminalOutputWriteFanout: TerminalOutputWriteSink {
  let sinks: [any TerminalOutputWriteSink]
  func record(_ sample: TerminalOutputWriteSample) {
    for sink in sinks { sink.record(sample) }
  }
}
