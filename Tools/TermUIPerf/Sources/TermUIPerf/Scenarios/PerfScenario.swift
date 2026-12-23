import Dispatch
import Foundation
@_spi(Launch) @_spi(Testing) import SwiftTUI
@_spi(Launch) import SwiftTUIProfiling

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

func monotonicSeconds() -> Double {
  Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
}

func environmentValue(_ key: String) -> String? {
  #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
    return key.withCString { name in
      guard let value = unsafe getenv(name) else {
        return nil
      }
      return unsafe String(cString: value)
    }
  #else
    return nil
  #endif
}

func setEnvironmentValue(_ value: String?, for key: String) throws {
  #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
    let result: Int32
    if let value {
      result = key.withCString { name in
        value.withCString { rawValue in
          setenv(name, rawValue, 1)
        }
      }
    } else {
      result = key.withCString { name in
        unsetenv(name)
      }
    }
    guard result == 0 else {
      throw PerfScenarioError.environmentUnavailable
    }
  #else
    throw PerfScenarioError.environmentUnavailable
  #endif
}

public enum PerfScenarioError: Error, Equatable, CustomStringConvertible {
  case cannotCreateDiagnostics(String)
  case noWindowScene(String)
  case markerTimedOut(String)
  case markerHasNoCell(String)
  case markerUnexpectedlyPresent(String)
  case quiescenceTimedOut
  case environmentUnavailable

  public var description: String {
    switch self {
    case .cannotCreateDiagnostics(let path):
      return "could not create frame diagnostics at \(path)."
    case .noWindowScene(let scenario):
      return "scenario \(scenario) did not produce a window scene."
    case .markerTimedOut(let marker):
      return "timed out waiting for marker '\(marker)'."
    case .markerHasNoCell(let marker):
      return "marker '\(marker)' was not found in the latest frame."
    case .markerUnexpectedlyPresent(let marker):
      return "marker '\(marker)' was already present before its scripted input."
    case .quiescenceTimedOut:
      return "timed out before the presented frames became quiescent."
    case .environmentUnavailable:
      return "environment mutation is unavailable on this platform."
    }
  }
}

public struct PerfScenarioRunOptions: Equatable, Sendable {
  /// Default cadence for the occupancy/memory sampler (was a magic literal).
  public static let defaultMemorySampleInterval = Duration.milliseconds(500)
  /// Default post-drive idle window during which memory keeps sampling, so a
  /// bounded cache has time to reach its plateau and a leak has time to show.
  public static let defaultMemoryIdleWindow = Duration.seconds(2)

  public var renderMode: RuntimeRenderMode
  public var iterations: Int
  public var artifactRoot: URL
  public var configuration: String
  public var terminalSize: PerfTerminalSize?
  public var cpuSampleInterval: Duration
  public var memorySampleInterval: Duration
  public var memoryIdleWindow: Duration

  public init(
    renderMode: RuntimeRenderMode = .async,
    iterations: Int = PerfRunConfig.defaultIterations,
    artifactRoot: URL = URL(fileURLWithPath: PerfRunConfig.defaultArtifactsRoot, isDirectory: true),
    configuration: String = PerfRunConfig.defaultConfiguration,
    terminalSize: PerfTerminalSize? = nil,
    cpuSampleInterval: Duration = .milliseconds(50),
    memorySampleInterval: Duration = defaultMemorySampleInterval,
    memoryIdleWindow: Duration = defaultMemoryIdleWindow
  ) {
    self.renderMode = renderMode
    self.iterations = iterations
    self.artifactRoot = artifactRoot
    self.configuration = configuration
    self.terminalSize = terminalSize
    self.cpuSampleInterval = cpuSampleInterval
    self.memorySampleInterval = memorySampleInterval
    self.memoryIdleWindow = memoryIdleWindow
  }
}

public struct PerfScenarioRunResult: Sendable {
  public var runDirectory: URL
  public var metadata: PerfRunMetadata
  public var events: [PerfEventRecord]
  public var cpuSamples: [PerfCPUSample]
  public var summary: PerfSummary
  public var presentedFrameCount: Int
}

@MainActor
public protocol PerfScenario {
  var name: PerfScenarioName { get }
  var defaultTerminalSize: PerfTerminalSize { get }
  var scriptedEvents: [String] { get }
  var visualMarkers: [String] { get }
  var settlingDescription: String { get }
  /// How long the runner waits for the FIRST presented frame before the drive
  /// closure runs. Scenarios whose initial tree is deliberately huge (the
  /// full-materialization baselines) override this; everything else keeps the
  /// historical 2 seconds.
  var initialFrameTimeout: Duration { get }

  func run(options: PerfScenarioRunOptions) async throws -> PerfScenarioRunResult
}

extension PerfScenario {
  public var initialFrameTimeout: Duration { .seconds(2) }
}

/// Supplies built-in and startup-registered workloads to the existing scenario runner.
public enum PerfScenarioRegistry {
  /// Extension point for scenarios registered at startup that cannot live in
  /// this package's committed sources — e.g. coordination-only scenarios that
  /// depend on a sibling repo (the example gallery). Populated before argument
  /// parsing; empty in a clean checkout.
  @MainActor
  public static var additionalScenarios: [any PerfScenario] = []

  /// Every built-in scenario, followed by workloads registered before command parsing.
  @MainActor
  public static var all: [any PerfScenario] {
    [
      BenchDeepGridScenario(),
      BenchStormScenario(),
      TextClippingScenario(painter: .plain, position: .visible),
      TextClippingScenario(painter: .plain, position: .top),
      TextClippingScenario(painter: .plain, position: .middle),
      TextClippingScenario(painter: .rich, position: .visible),
      TextClippingScenario(painter: .rich, position: .top),
      TextClippingScenario(painter: .rich, position: .middle),
      ExampleAppShellWorkflowScenario(),
      GalleryAnimationClickScenario(),
      LayoutScrollBurstScenario(),
      SyntheticPhaseAnimatorScenario(),
      SyntheticRepeatForeverScenario(),
      SyntheticSingleTweenScenario(),
      SyntheticAnimatableModifiersScenario(),
      SyntheticCustomTransitionScenario(),
      SyntheticShimmerScenario(),
      SyntheticNarrowInvalidationScenario(),
      SyntheticDisjointDamageScenario(),
      SyntheticObservableFanoutScenario(),
      SyntheticMeshGradientScenario(),
      SyntheticMeshTextScenario(),
      SyntheticLineLimitPreviewScenario(),
      SyntheticRichSteadyRepaintScenario(),
      TerminalTextRepaintScenario(linked: true),
      TerminalTextRepaintScenario(linked: false),
      SheetOpenLatencyScenario(),
      GalleryTabSwitchScenario(),
      FileBrowserSelectionScenario(),
      TextInputEditingScenario(),
      MemoEquatableBoundaryScenario(),
      CanvasPartialReuseScenario(),
      CanvasPixelEditingScenario(edit: .cursor),
      CanvasPixelEditingScenario(edit: .pixel),
      CanvasPixelEditingScenario(edit: .frame),
      GifPlaybackScenario(),
      DynamicPropertyHeavyScenario(),
      StillImagePresentationScenario(),
      LazyList1KScenario(),
      Table1Kx4Scenario(),
      LazyVStackScrollScenario(),
      ScrollNotchLatencyScenario(),
      ScrollCadence60HzScenario(),
      ScrollFlingMomentumScenario(),
      ScrollJumpScenario(),
      ScrollDocumentMixedScenario(),
      ScrollDocumentChromeScenario(),
    ] + additionalScenarios
  }

  @MainActor
  public static func scenario(named name: PerfScenarioName) -> (any PerfScenario)? {
    all.first { $0.name == name }
  }
}

public struct PerfScenarioDriver {
  public let inputReader: PerfScriptedInputReader
  public let terminalHost: PerfTerminalHost

  @MainActor
  func waitForFrame(
    afterFrame frameNumber: Int,
    timeout: Duration,
    hardCap: Duration,
    description: String,
    matching predicate: (PerfPresentedFrame) -> Bool
  ) async throws -> PerfPresentedFrame {
    let clock = ContinuousClock()
    return try await PerfScenarioRunner.waitForFrameMatching(
      in: terminalHost,
      afterFrame: frameNumber,
      timeout: timeout,
      hardCap: hardCap,
      timeoutMarker: description,
      now: { clock.now },
      sleep: { try await Task.sleep(for: .milliseconds(1)) },
      matches: predicate
    )
  }

  @MainActor
  public func waitForFrame(
    containing marker: String,
    afterFrame frameNumber: Int = 0,
    timeout: Duration = .seconds(2)
  ) async throws -> PerfPresentedFrame {
    try await PerfScenarioRunner.waitForFrame(
      in: terminalHost,
      containing: marker,
      afterFrame: frameNumber,
      timeout: timeout
    )
  }

  @MainActor
  public func waitForFrame(
    notContaining marker: String,
    afterFrame frameNumber: Int = 0,
    timeout: Duration = .seconds(2),
    hardCap: Duration = .seconds(30)
  ) async throws -> PerfPresentedFrame {
    try await PerfScenarioRunner.waitForFrame(
      in: terminalHost,
      notContaining: marker,
      afterFrame: frameNumber,
      timeout: timeout,
      hardCap: hardCap
    )
  }

  @MainActor
  public func cell(containing marker: String) throws -> CellPoint {
    guard let cell = terminalHost.firstCell(containing: marker) else {
      throw PerfScenarioError.markerHasNoCell(marker)
    }
    return cell
  }

  @MainActor
  public func sendClick(at cell: CellPoint) {
    let location = Point(x: Double(cell.x) + 0.5, y: Double(cell.y) + 0.5)
    inputReader.send(.mouse(.init(kind: .down(.primary), location: location)))
    inputReader.send(.mouse(.init(kind: .up(.primary), location: location)))
  }

  /// Sends one key press. Collection scenarios step a selection with this:
  /// since scroll-currency S1 the wheel moves a collection's window and leaves
  /// the selection alone, so arrow keys are the selection-stepping input.
  @MainActor
  public func sendKey(_ key: KeyPress) {
    inputReader.send(.key(key))
  }

  @MainActor
  public func sendScroll(deltaY: Int, at cell: CellPoint) {
    inputReader.send(
      .mouse(
        .init(
          kind: .scrolled(deltaX: 0, deltaY: deltaY),
          location: Point(x: Double(cell.x) + 0.5, y: Double(cell.y) + 0.5)
        )))
  }

  /// Sends one wheel notch and awaits the next frame the host presents.
  ///
  /// The per-notch closed loop. Deliberately content-free: settling on a
  /// marker asks "did the window reach row N", which a coalesced or clamped
  /// scroll may never satisfy exactly, while "did a frame come back" is the
  /// question a latency measurement is actually asking.
  @MainActor
  public func scrollAwaitingFrame(
    deltaY: Int,
    at cell: CellPoint,
    afterFrame frameNumber: Int,
    timeout: Duration = .seconds(30)
  ) async throws -> PerfPresentedFrame {
    sendScroll(deltaY: deltaY, at: cell)
    return try await waitForNextFrame(afterFrame: frameNumber, timeout: timeout)
  }

  /// Awaits the next presented frame after `frameNumber`, whatever it contains.
  @MainActor
  public func waitForNextFrame(
    afterFrame frameNumber: Int,
    timeout: Duration = .seconds(30)
  ) async throws -> PerfPresentedFrame {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while clock.now < deadline {
      if let frame = terminalHost.presentedFrames.last(where: {
        $0.frameNumber > frameNumber
      }) {
        return frame
      }
      try await Task.sleep(nanoseconds: 500_000)
    }
    throw PerfScenarioError.markerTimedOut("<frame after \(frameNumber)>")
  }

  /// Injects `notches` wheel steps with a delay after each send, without
  /// awaiting a settle. Actor scheduling adds to the requested delay; this
  /// does not guarantee fixed-rate arrival under backlog.
  ///
  /// This is the open loop, and it is the whole point of the cadence
  /// scenarios: a closed loop can only ever measure a runtime that is keeping
  /// up, because it refuses to send the next input until the last one has been
  /// answered. Latency for these runs is read from the runtime's own
  /// `input_to_commit_*` columns and from `presents.tsv`, not from marker
  /// matching — a per-notch marker wait would be a closed loop again.
  @MainActor
  public func driveScroll(
    cadence: Duration,
    notches: Int,
    at cell: CellPoint,
    deltaY: Int = 1
  ) async throws {
    try await driveScroll(
      cadence: cadence, notches: notches, at: cell, deltaY: deltaY,
      sleep: { try await Task.sleep(for: $0) }
    )
  }

  @MainActor
  func driveScroll(
    cadence: Duration,
    notches: Int,
    at cell: CellPoint,
    deltaY: Int = 1,
    sleep: (Duration) async throws -> Void
  ) async throws {
    try Task.checkCancellation()
    for _ in 0..<notches {
      try Task.checkCancellation()
      sendScroll(deltaY: deltaY, at: cell)
      try await sleep(cadence)
      try Task.checkCancellation()
    }
  }

  /// Presses at `from`, drags `cells` rows upward over `duration` in `samples`
  /// steps, then releases — arming scroll momentum from the release velocity.
  ///
  /// Timestamps are authored rather than left to the wall clock because the
  /// momentum controller derives fling velocity from the interval between
  /// pointer events; leaving that to scheduling noise would make the initial
  /// velocity, and therefore the entire decay, vary run to run. Real time is
  /// paced to match, so this stays a genuine drag rather than a burst the pump
  /// would merge into a single event.
  @MainActor
  public func sendFling(
    from cell: CellPoint,
    cells: Int,
    over duration: Duration,
    samples: Int
  ) async {
    precondition(samples > 0, "a fling needs at least one drag sample")
    let start = MonotonicInstant.now()
    let step = duration / samples
    inputReader.send(
      .mouse(
        .init(
          kind: .down(.primary),
          location: Self.point(of: cell),
          timestamp: start
        )))
    for sample in 1...samples {
      try? await Task.sleep(for: step)
      let travelled = Int((Double(cells) * Double(sample) / Double(samples)).rounded())
      inputReader.send(
        .mouse(
          .init(
            kind: .dragged(.primary),
            location: Self.point(of: CellPoint(x: cell.x, y: max(0, cell.y - travelled))),
            timestamp: start.advanced(by: step * sample)
          )))
    }
    inputReader.send(
      .mouse(
        .init(
          kind: .up(.primary),
          location: Self.point(of: CellPoint(x: cell.x, y: max(0, cell.y - cells))),
          timestamp: start.advanced(by: duration)
        )))
  }

  /// Awaits `idle` of no new presented frames — the settle tail after an
  /// open-loop burst or a fling, where momentum decay and the last coalesced
  /// frames land.
  @MainActor
  public func waitForQuiescence(
    idle: Duration = .milliseconds(300),
    timeout: Duration = .seconds(30)
  ) async throws {
    let clock = ContinuousClock()
    try await waitForQuiescence(
      idle: idle, timeout: timeout,
      now: { clock.now },
      sleep: { try await Task.sleep(for: .milliseconds(1)) }
    )
  }

  @MainActor
  func waitForQuiescence(
    idle: Duration,
    timeout: Duration,
    now: () -> ContinuousClock.Instant,
    sleep: () async throws -> Void
  ) async throws {
    let startedAt = now()
    let hardDeadline = startedAt.advanced(by: timeout)
    var newest = terminalHost.presentedFrames.last?.frameNumber ?? 0
    var idleUntil = startedAt.advanced(by: idle)
    while true {
      try Task.checkCancellation()
      let currentTime = now()
      let latest = terminalHost.presentedFrames.last?.frameNumber ?? 0
      if latest > newest {
        newest = latest
        idleUntil = currentTime.advanced(by: idle)
      }
      guard currentTime < hardDeadline else {
        throw PerfScenarioError.quiescenceTimedOut
      }
      if currentTime >= idleUntil { return }
      try await sleep()
    }
  }

  private static func point(of cell: CellPoint) -> Point {
    Point(x: Double(cell.x) + 0.5, y: Double(cell.y) + 0.5)
  }
}

public final class PerfScriptedInputReader: TerminalInputReading {
  private var continuation: AsyncStream<InputEvent>.Continuation?
  private var pendingEvents: [InputEvent] = []
  private var finished = false

  public init() {}

  public func send(_ event: InputEvent) {
    guard !finished else {
      return
    }
    if let continuation {
      continuation.yield(event)
    } else {
      pendingEvents.append(event)
    }
  }

  public func finish() {
    finished = true
    continuation?.finish()
    continuation = nil
    pendingEvents.removeAll(keepingCapacity: true)
  }

  public func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { continuation in
      self.continuation = continuation
      for event in pendingEvents {
        continuation.yield(event)
      }
      pendingEvents.removeAll(keepingCapacity: true)
      if finished {
        continuation.finish()
      }
    }
  }
}

public enum PerfScenarioRunner {
  @MainActor
  public static func runWindow<Content: View>(
    scenario: any PerfScenario,
    options: PerfScenarioRunOptions,
    pointerInputCapabilities: PointerInputCapabilities = .cellOnly,
    keyCommands: (@MainActor (FocusedValues) -> KeyCommandSet)? = nil,
    @ViewBuilder content: @escaping @MainActor () -> Content,
    drive: @escaping @MainActor (PerfScenarioDriver) async throws -> [PerfEventRecord]
  ) async throws -> PerfScenarioRunResult {
    let runDirectory = try makeRunDirectory(
      scenario: scenario.name,
      mode: options.renderMode,
      artifactRoot: options.artifactRoot
    )
    let terminalSize = options.terminalSize ?? scenario.defaultTerminalSize
    let terminalHost = PerfTerminalHost(
      size: terminalSize,
      pointerInputCapabilities: pointerInputCapabilities
    )
    // Lane ON (SWIFTTUI_PERF_EMISSION=1): present through the real terminal
    // planner + emission builder with a byte-counting sink, recording each
    // frame back into `terminalHost` so the drivers' presented-frame log is
    // identical in shape. Lane OFF keeps the semantic-host perf path.
    let emissionLane = PerfEmissionLane.isEnabled
    let host: any TerminalHost =
      emissionLane
      ? TerminalEmissionSimulationHost(
        surfaceSize: CellSize(width: terminalSize.columns, height: terminalSize.rows),
        pointerInputCapabilities: pointerInputCapabilities,
        onPresent: { surface, metrics in
          terminalHost.recordFrame(surface: surface, metrics: metrics)
        }
      )
      : terminalHost
    let inputReader = PerfScriptedInputReader()
    let signalReader = InProcessSignalReader()
    let framesURL = runDirectory.appendingPathComponent("frame-diagnostics.tsv")
    guard let framesSink = TSVFileSink(path: framesURL.path) else {
      throw PerfScenarioError.cannotCreateDiagnostics(framesURL.path)
    }
    let scene = WindowGroup(scenario.name.rawValue) {
      content()
    }
    let selections =
      if let keyCommands {
        collectWindowSceneSelections(from: scene.keyCommands(keyCommands))
      } else {
        collectWindowSceneSelections(from: scene)
      }
    guard let selection = selections.first else {
      throw PerfScenarioError.noWindowScene(scenario.name.rawValue)
    }

    let sceneStateStore = SceneStateStore(
      initialState: SceneSessionState(),
      invalidationIdentities: [selection.rootIdentity]
    )
    let focusTracker = FocusTracker(invalidationIdentities: [selection.rootIdentity])
    let resources = SceneSessionResources(
      host: host,
      terminalInputReader: inputReader,
      signalReader: signalReader,
      frameSink: framesSink,
      renderMode: options.renderMode
    )

    let startedAt = timestampString()
    let memorySampler = PerfMemorySampler()
    var events: [PerfEventRecord] = []
    // The sampler measures seconds from its own epoch. Pair a fresh reading
    // with the event and presentation clock just before this run starts.
    let cpuAnchor = try CPUSampler.readCurrentUsage()
    let uptimeOffset = monotonicSeconds() - cpuAnchor.timestampSeconds
    let cpuReadings = try await CPUSampler.collect(interval: options.cpuSampleInterval) {
      @MainActor in
      let runTask = Task { @MainActor in
        try await selection.run(
          sessionName: scenario.name.rawValue,
          resources: resources,
          sceneStateStore: sceneStateStore,
          focusTracker: focusTracker
        )
      }

      var memoryTask: Task<Void, Never>?
      do {
        _ = try await waitForPresentedFrame(
          in: terminalHost,
          timeout: scenario.initialFrameTimeout
        )
        memoryTask = memorySampler.startSampling(interval: options.memorySampleInterval)
        events = try await drive(
          PerfScenarioDriver(
            inputReader: inputReader,
            terminalHost: terminalHost
          ))
        if options.memoryIdleWindow > .zero {
          try? await Task.sleep(for: options.memoryIdleWindow)
        }
        memoryTask?.cancel()
        inputReader.finish()
        signalReader.finish()
        _ = try await runTask.value
      } catch {
        memoryTask?.cancel()
        inputReader.finish()
        signalReader.finish()
        runTask.cancel()
        _ = try? await runTask.value
        throw error
      }
    }
    let cpuSamples = cpuReadings.map { PerfCPUSample(from: $0, uptimeOffset: uptimeOffset) }

    let metadata = PerfRunMetadata(
      gitSHA: gitSHA(),
      dirty: gitDirty(),
      renderMode: options.renderMode,
      scenario: scenario.name,
      iterationCount: options.iterations,
      configuration: options.configuration,
      emissionLane: emissionLane,
      swiftVersion: swiftVersion(),
      osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
      hardwareModel: hardwareModel(),
      processorCount: ProcessInfo.processInfo.processorCount,
      terminalSize: terminalSize,
      startedAt: startedAt,
      endedAt: timestampString()
    )
    let frameRecords = try PerfFrameDiagnosticsTSVReader.read(
      from: framesURL,
      presentedFrames: terminalHost.presentedFrames
    )
    let summary = SummaryReducer.reduce(
      metadata: metadata,
      events: events,
      cpuSamples: cpuSamples,
      frames: frameRecords
    )

    try writeJSON(metadata, to: runDirectory.appendingPathComponent("run.json"))
    try writeString(
      PerfTSVWriter.eventsTSV(events),
      to: runDirectory.appendingPathComponent("events.tsv")
    )
    try writeString(
      PerfTSVWriter.cpuTSV(cpuSamples),
      to: runDirectory.appendingPathComponent("cpu.tsv")
    )
    try writeString(
      memorySampler.tsv(),
      to: runDirectory.appendingPathComponent("memory.tsv")
    )
    try writeString(
      MemoryGrowthAnalyzer.tsv(MemoryGrowthAnalyzer.analyze(memorySampler.samples)),
      to: runDirectory.appendingPathComponent("memory_growth.tsv")
    )
    try writeJSON(summary, to: runDirectory.appendingPathComponent("summary.json"))

    return PerfScenarioRunResult(
      runDirectory: runDirectory,
      metadata: metadata,
      events: events,
      cpuSamples: cpuSamples,
      summary: summary,
      presentedFrameCount: terminalHost.presentedFrames.count
    )
  }

  @MainActor
  public static func waitForFrame(
    in terminalHost: PerfTerminalHost,
    containing marker: String,
    afterFrame frameNumber: Int = 0,
    timeout: Duration = .seconds(2),
    hardCap: Duration = .seconds(30)
  ) async throws -> PerfPresentedFrame {
    let clock = ContinuousClock()
    return try await waitForFrameMatching(
      in: terminalHost,
      afterFrame: frameNumber,
      timeout: timeout,
      hardCap: hardCap,
      timeoutMarker: marker,
      now: { clock.now },
      sleep: { try await Task.sleep(nanoseconds: 1_000_000) },
      matches: { $0.text.contains(marker) }
    )
  }

  @MainActor
  public static func waitForFrame(
    in terminalHost: PerfTerminalHost,
    notContaining marker: String,
    afterFrame frameNumber: Int = 0,
    timeout: Duration = .seconds(2),
    hardCap: Duration = .seconds(30)
  ) async throws -> PerfPresentedFrame {
    let clock = ContinuousClock()
    return try await waitForFrameMatching(
      in: terminalHost,
      afterFrame: frameNumber,
      timeout: timeout,
      hardCap: hardCap,
      timeoutMarker: "!\(marker)",
      now: { clock.now },
      sleep: { try await Task.sleep(nanoseconds: 1_000_000) },
      matches: { !$0.text.contains(marker) }
    )
  }

  @MainActor
  static func waitForFrameMatching(
    in terminalHost: PerfTerminalHost,
    afterFrame frameNumber: Int,
    timeout: Duration,
    hardCap: Duration,
    timeoutMarker: String,
    now: () -> ContinuousClock.Instant,
    sleep: () async throws -> Void,
    matches: (PerfPresentedFrame) -> Bool
  ) async throws -> PerfPresentedFrame {
    let hardDeadline = now().advanced(by: hardCap)
    var deadline = now().advanced(by: timeout)
    var newestObserved = terminalHost.presentedFrames.last?.frameNumber ?? 0
    var inspectedFrameCount = 0
    while now() < hardDeadline {
      try Task.checkCancellation()
      // Presented frames are immutable and append-only, and these predicates
      // depend only on their frame. Inspect each new batch newest-first once;
      // repeated polls must not repeatedly parse the entire frame history.
      let frameCount = terminalHost.presentedFrames.count
      var index = frameCount
      while index > inspectedFrameCount {
        index -= 1
        let frame = terminalHost.presentedFrames[index]
        if frame.frameNumber > frameNumber, matches(frame) {
          return frame
        }
      }
      inspectedFrameCount = frameCount
      // Progress-gated deadline (never fixed wall-clock): while the run loop
      // keeps presenting new frames the scenario is advancing — just slowly,
      // e.g. on a loaded CI runner — so re-arm the idle window. The hard cap
      // bounds the wait even when continuous animation frames keep arriving.
      let currentTime = now()
      if let newest = terminalHost.presentedFrames.last?.frameNumber,
        newest > newestObserved
      {
        newestObserved = newest
        deadline = currentTime.advanced(by: timeout)
      }
      guard currentTime < deadline else {
        break
      }
      try await sleep()
    }
    throw PerfScenarioError.markerTimedOut(timeoutMarker)
  }

  @MainActor
  static func waitForPresentedFrame(
    in terminalHost: PerfTerminalHost,
    timeout: Duration = .seconds(2),
    now: () -> ContinuousClock.Instant = { .now },
    sleep: () async throws -> Void = { try await Task.sleep(for: .milliseconds(1)) }
  ) async throws -> PerfPresentedFrame {
    let deadline = now().advanced(by: timeout)
    while true {
      try Task.checkCancellation()
      // The producer and waiter share the main actor. A frame can finish
      // while the waiter is suspended past its deadline under executor load.
      // Inspect that completed work before diagnosing absent progress.
      if let frame = terminalHost.presentedFrames.last {
        return frame
      }
      guard now() < deadline else { break }
      try await sleep()
    }
    throw PerfScenarioError.markerTimedOut("<first frame>")
  }

  private static func makeRunDirectory(
    scenario: PerfScenarioName,
    mode: RuntimeRenderMode,
    artifactRoot: URL
  ) throws -> URL {
    let timestamp = timestampString()
      .replacingOccurrences(of: ":", with: "-")
    let directory = artifactRoot.appendingPathComponent(
      "\(timestamp)-\(scenario.rawValue)-\(mode.rawValue)-\(UUID().uuidString)",
      isDirectory: true
    )
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true
    )
    return directory
  }

  private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(value).write(to: url)
  }

  private static func writeString(_ value: String, to url: URL) throws {
    try value.data(using: .utf8)?.write(to: url)
  }

  private static func timestampString() -> String {
    ISO8601DateFormatter().string(from: Date())
  }

  private static func swiftVersion() -> String {
    processOutput(["swift", "--version"]) ?? "unknown"
  }

  private static func gitSHA() -> String {
    processOutput(["git", "rev-parse", "HEAD"]) ?? "unknown"
  }

  private static func gitDirty() -> Bool {
    guard let output = processOutput(["git", "status", "--porcelain"]) else {
      return true
    }
    return !output.isEmpty
  }

  private static func hardwareModel() -> String? {
    #if canImport(Darwin)
      processOutput(["/usr/sbin/sysctl", "-n", "hw.model"])
    #else
      nil
    #endif
  }

  static func processOutput(_ arguments: [String], timeout: TimeInterval = 5) -> String? {
    // Metadata must not block a completed benchmark. A file avoids pipe
    // backpressure even for a large git status; stderr needs no capture.
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("termui-perf-metadata-\(UUID().uuidString)", isDirectory: true)
    let output = directory.appendingPathComponent("stdout")
    defer { try? FileManager.default.removeItem(at: directory) }
    let handle: FileHandle
    do {
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
      guard
        FileManager.default.createFile(
          atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
      else { return nil }
      handle = try FileHandle(forWritingTo: output)
    } catch {
      return nil
    }
    defer { try? handle.close() }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    process.standardOutput = handle
    process.standardError = FileHandle.nullDevice
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    do {
      try process.run()
    } catch {
      return nil
    }
    if exited.wait(timeout: .now() + timeout) != .success {
      if process.isRunning { process.terminate() }
      if exited.wait(timeout: .now() + 0.25) != .success {
        #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
          if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
        #endif
        _ = exited.wait(timeout: .now() + 0.25)
      }
      return nil
    }
    guard process.terminationStatus == 0 else {
      return nil
    }
    guard let data = try? Data(contentsOf: output) else { return nil }
    return String(data: data, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func environmentValue(_ key: String) -> String? {
    #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
      return key.withCString { name in
        guard let value = unsafe getenv(name) else {
          return nil
        }
        return unsafe String(cString: value)
      }
    #else
      return nil
    #endif
  }

  private static func setEnvironmentValue(_ value: String?, for key: String) throws {
    #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
      let result: Int32
      if let value {
        result = key.withCString { name in
          value.withCString { rawValue in
            setenv(name, rawValue, 1)
          }
        }
      } else {
        result = key.withCString { name in
          unsetenv(name)
        }
      }
      guard result == 0 else {
        throw PerfScenarioError.environmentUnavailable
      }
    #else
      throw PerfScenarioError.environmentUnavailable
    #endif
  }

  /// When the reuse-denial trace (`SWIFTTUI_REUSE_TRACE`) is armed, default its
  /// file sink (`SWIFTTUI_REUSE_TRACE_FILE`) to `reuse-trace.log` under the
  /// artifacts root so the diagnostic is captured as a run artifact instead of
  /// scrolling past on stderr (where it was previously misread as silent). An
  /// explicit operator override of the file path is respected.
  @discardableResult
  static func configureReuseTraceArtifact(at artifactRoot: URL) -> URL? {
    guard let raw = environmentValue("SWIFTTUI_REUSE_TRACE"),
      !raw.isEmpty,
      raw != "0"
    else {
      return nil
    }
    if let existing = environmentValue("SWIFTTUI_REUSE_TRACE_FILE"), !existing.isEmpty {
      return URL(fileURLWithPath: existing)
    }
    try? FileManager.default.createDirectory(
      at: artifactRoot,
      withIntermediateDirectories: true
    )
    let path = artifactRoot.appendingPathComponent("reuse-trace.log").path
    try? setEnvironmentValue(path, for: "SWIFTTUI_REUSE_TRACE_FILE")
    return URL(fileURLWithPath: path)
  }
}
