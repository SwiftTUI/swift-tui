import SwiftTUIViews

@_spi(Launch) public struct SceneSessionState: Equatable, Sendable {
  @_spi(Launch) public init() {}
}

/// The host that owns a scene session.
@_spi(Launch) public enum SceneHostKind: Hashable, Sendable {
  case terminal, web, hostWire
  case hosted(WindowIdentifier)
  case custom(String)

  public var name: String {
    switch self {
    case .terminal: "terminal"
    case .web: "web"
    case .hostWire: "host-wire"
    case .hosted(let id): "hosted-\(id.rawValue)"
    case .custom(let name): name
    }
  }
}

@_spi(Launch) public final class SceneSessionResources {
  @_spi(Launch) public let host: any HostMetricsProvider
  @_spi(Launch) public let terminalInputReader: any TerminalInputReading
  @_spi(Launch) public let signalReader: (any SignalReading)?
  @_spi(Launch) public let scheduler: any FrameScheduling
  @_spi(Launch) public let sceneHostKind: SceneHostKind
  @_spi(Launch) public let environmentValues: [String: String]
  @_spi(Launch) public let frameSink: (any FrameDiagnosticSink)?
  @_spi(Launch) public let progressProbe: RunLoopProgressProbe?
  /// Where the runtime issues of the session go. A host with a channel of its
  /// own sets it before the session runs.
  @_spi(Launch) public var runtimeIssueSink: RuntimeIssueSink = .runLog
  @_spi(Launch) public let runtimeConfiguration: RuntimeConfiguration
  @_spi(Launch) public let renderMode: RuntimeRenderMode?
  @_spi(Launch) public let focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)?

  @_spi(Launch) public init(
    host: any HostMetricsProvider,
    terminalInputReader: any TerminalInputReading,
    signalReader: (any SignalReading)? = nil,
    scheduler: any FrameScheduling = FrameScheduler(),
    sceneHostKind: SceneHostKind = .terminal,
    environmentValues: [String: String] = [:],
    frameSink: (any FrameDiagnosticSink)? = nil,
    progressProbe: RunLoopProgressProbe?,
    runtimeConfiguration: RuntimeConfiguration = .default,
    renderMode: RuntimeRenderMode?,
    focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)? = nil
  ) {
    self.host = host
    self.terminalInputReader = terminalInputReader
    self.signalReader = signalReader
    self.scheduler = scheduler
    self.sceneHostKind = sceneHostKind
    self.environmentValues = environmentValues
    self.frameSink = frameSink
    self.progressProbe = progressProbe
    self.runtimeConfiguration = runtimeConfiguration
    self.renderMode = renderMode
    self.focusIndicatorHandler = focusIndicatorHandler
  }

  @_spi(Launch) public convenience init(
    host: any HostMetricsProvider,
    terminalInputReader: any TerminalInputReading,
    signalReader: (any SignalReading)? = nil,
    scheduler: any FrameScheduling = FrameScheduler(),
    sceneHostKind: SceneHostKind = .terminal,
    environmentValues: [String: String] = [:],
    frameSink: (any FrameDiagnosticSink)? = nil,
    progressProbe: RunLoopProgressProbe?,
    runtimeConfiguration: RuntimeConfiguration = .default,
    focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)? = nil
  ) {
    self.init(
      host: host,
      terminalInputReader: terminalInputReader,
      signalReader: signalReader,
      scheduler: scheduler,
      sceneHostKind: sceneHostKind,
      environmentValues: environmentValues,
      frameSink: frameSink,
      progressProbe: progressProbe,
      runtimeConfiguration: runtimeConfiguration,
      renderMode: nil,
      focusIndicatorHandler: focusIndicatorHandler
    )
  }

  @_spi(Launch) public convenience init(
    host: any HostMetricsProvider,
    terminalInputReader: any TerminalInputReading,
    signalReader: (any SignalReading)? = nil,
    scheduler: any FrameScheduling = FrameScheduler(),
    sceneHostKind: SceneHostKind = .terminal,
    environmentValues: [String: String] = [:],
    frameSink: (any FrameDiagnosticSink)? = nil,
    runtimeConfiguration: RuntimeConfiguration = .default,
    renderMode: RuntimeRenderMode?,
    focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)? = nil
  ) {
    self.init(
      host: host,
      terminalInputReader: terminalInputReader,
      signalReader: signalReader,
      scheduler: scheduler,
      sceneHostKind: sceneHostKind,
      environmentValues: environmentValues,
      frameSink: frameSink,
      progressProbe: nil,
      runtimeConfiguration: runtimeConfiguration,
      renderMode: renderMode,
      focusIndicatorHandler: focusIndicatorHandler
    )
  }

  @_spi(Launch) public convenience init(
    host: any HostMetricsProvider,
    terminalInputReader: any TerminalInputReading,
    signalReader: (any SignalReading)? = nil,
    scheduler: any FrameScheduling = FrameScheduler(),
    sceneHostKind: SceneHostKind = .terminal,
    environmentValues: [String: String] = [:],
    frameSink: (any FrameDiagnosticSink)? = nil,
    runtimeConfiguration: RuntimeConfiguration = .default,
    focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)? = nil
  ) {
    self.init(
      host: host,
      terminalInputReader: terminalInputReader,
      signalReader: signalReader,
      scheduler: scheduler,
      sceneHostKind: sceneHostKind,
      environmentValues: environmentValues,
      frameSink: frameSink,
      progressProbe: nil,
      runtimeConfiguration: runtimeConfiguration,
      renderMode: nil,
      focusIndicatorHandler: focusIndicatorHandler
    )
  }

  @_spi(Launch) public convenience init(
    host: any TerminalHost,
    terminalInputReader: any TerminalInputReading,
    signalReader: (any SignalReading)? = nil,
    scheduler: any FrameScheduling = FrameScheduler(),
    sceneHostKind: SceneHostKind = .terminal,
    environmentValues: [String: String] = [:],
    frameSink: (any FrameDiagnosticSink)? = nil,
    progressProbe: RunLoopProgressProbe?,
    runtimeConfiguration: RuntimeConfiguration = .default,
    renderMode: RuntimeRenderMode?,
    focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)? = nil
  ) {
    let metricsHost: any HostMetricsProvider = host
    self.init(
      host: metricsHost,
      terminalInputReader: terminalInputReader,
      signalReader: signalReader,
      scheduler: scheduler,
      sceneHostKind: sceneHostKind,
      environmentValues: environmentValues,
      frameSink: frameSink,
      progressProbe: progressProbe,
      runtimeConfiguration: runtimeConfiguration,
      renderMode: renderMode,
      focusIndicatorHandler: focusIndicatorHandler
    )
  }

  @_spi(Launch) public convenience init(
    host: any TerminalHost,
    terminalInputReader: any TerminalInputReading,
    signalReader: (any SignalReading)? = nil,
    scheduler: any FrameScheduling = FrameScheduler(),
    sceneHostKind: SceneHostKind = .terminal,
    environmentValues: [String: String] = [:],
    frameSink: (any FrameDiagnosticSink)? = nil,
    progressProbe: RunLoopProgressProbe?,
    runtimeConfiguration: RuntimeConfiguration = .default,
    focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)? = nil
  ) {
    let metricsHost: any HostMetricsProvider = host
    self.init(
      host: metricsHost,
      terminalInputReader: terminalInputReader,
      signalReader: signalReader,
      scheduler: scheduler,
      sceneHostKind: sceneHostKind,
      environmentValues: environmentValues,
      frameSink: frameSink,
      progressProbe: progressProbe,
      runtimeConfiguration: runtimeConfiguration,
      renderMode: nil,
      focusIndicatorHandler: focusIndicatorHandler
    )
  }

  @_spi(Launch) public convenience init(
    host: any TerminalHost,
    terminalInputReader: any TerminalInputReading,
    signalReader: (any SignalReading)? = nil,
    scheduler: any FrameScheduling = FrameScheduler(),
    sceneHostKind: SceneHostKind = .terminal,
    environmentValues: [String: String] = [:],
    frameSink: (any FrameDiagnosticSink)? = nil,
    runtimeConfiguration: RuntimeConfiguration = .default,
    renderMode: RuntimeRenderMode?,
    focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)? = nil
  ) {
    let metricsHost: any HostMetricsProvider = host
    self.init(
      host: metricsHost,
      terminalInputReader: terminalInputReader,
      signalReader: signalReader,
      scheduler: scheduler,
      sceneHostKind: sceneHostKind,
      environmentValues: environmentValues,
      frameSink: frameSink,
      progressProbe: nil,
      runtimeConfiguration: runtimeConfiguration,
      renderMode: renderMode,
      focusIndicatorHandler: focusIndicatorHandler
    )
  }

  @_spi(Launch) public convenience init(
    host: any TerminalHost,
    terminalInputReader: any TerminalInputReading,
    signalReader: (any SignalReading)? = nil,
    scheduler: any FrameScheduling = FrameScheduler(),
    sceneHostKind: SceneHostKind = .terminal,
    environmentValues: [String: String] = [:],
    frameSink: (any FrameDiagnosticSink)? = nil,
    runtimeConfiguration: RuntimeConfiguration = .default,
    focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)? = nil
  ) {
    let metricsHost: any HostMetricsProvider = host
    self.init(
      host: metricsHost,
      terminalInputReader: terminalInputReader,
      signalReader: signalReader,
      scheduler: scheduler,
      sceneHostKind: sceneHostKind,
      environmentValues: environmentValues,
      frameSink: frameSink,
      progressProbe: nil,
      runtimeConfiguration: runtimeConfiguration,
      renderMode: nil,
      focusIndicatorHandler: focusIndicatorHandler
    )
  }
}

@_spi(Launch) public enum SceneSession {
  @MainActor
  @_spi(Launch) public static func run<Content: View>(
    configuration: WindowSceneConfiguration<Content>,
    sessionName: String,
    sceneStateStore: SceneStateStore<SceneSessionState>,
    focusTracker: FocusTracker,
    resources: SceneSessionResources
  ) async throws -> RunLoopResult<SceneSessionState> {
    #if DEBUG && (os(macOS) || os(Linux))
      if resources.sceneHostKind == .terminal,
        let spool = FeatureFlags.environmentValue(.hotReloadSpool),
        !spool.isEmpty
      {
        let loader = try HotReloadLoader(
          spoolPath: spool,
          logicalModule: FeatureFlags.environmentValue(.hotReloadModule))
        let session = HotReloadSession(
          content: HotReloadGeneration {
            configuration.makeScopedRootView()
          })
        let loop = makeRunLoop(
          configuration: configuration, sessionName: sessionName,
          sceneStateStore: sceneStateStore, focusTracker: focusTracker, resources: resources
        ) { HotReloadHost(session: session) }
        loop.installHotReloadSession(session)
        loop.hotReloadLoader = loader
        return try await loop.run()
      }
    #endif
    let loop = makeRunLoop(
      configuration: configuration, sessionName: sessionName,
      sceneStateStore: sceneStateStore, focusTracker: focusTracker, resources: resources
    ) { configuration.makeScopedRootView() }
    return try await loop.run()
  }

  @MainActor
  private static func makeRunLoop<Content: View, Root: View>(
    configuration: WindowSceneConfiguration<Content>,
    sessionName: String,
    sceneStateStore: SceneStateStore<SceneSessionState>,
    focusTracker: FocusTracker,
    resources: SceneSessionResources,
    @ViewBuilder content: @escaping @MainActor () -> Root
  ) -> RunLoop<SceneSessionState, WindowHostView<Root>> {
    let environmentSnapshot = EnvironmentSnapshot(
      values: resources.environmentValues
    )

    let runLoop = RunLoop<SceneSessionState, WindowHostView<Root>>(
      rootIdentity: configuration.rootIdentity,
      host: resources.host,
      terminalInputReader: resources.terminalInputReader,
      signalReader: resources.signalReader,
      scheduler: resources.scheduler,
      sceneStateStore: sceneStateStore,
      focusTracker: focusTracker,
      focusIndicatorHandler: resources.focusIndicatorHandler,
      environment: environmentSnapshot,
      runtimeConfiguration: resources.runtimeConfiguration,
      exitKeyBindings: configuration.exitKeyBindings,
      viewBuilder: ScopedMapper { _ in
        WindowHostView(content: content())
      }
    )
    DebugBundle.prepareIfNeeded(configuration: resources.runtimeConfiguration)
    let frameSinks = [
      resources.frameSink,
      ProfilingRegistry.shared.frameSink,
      EnvFrameTraceSink.fromEnvironment(debug: resources.runtimeConfiguration.debug),
    ].compactMap { $0 }
    runLoop.frameSink = frameSinks.isEmpty ? nil : FrameDiagnosticFanout(sinks: frameSinks)
    runLoop.runtimeIssueSink = resources.runtimeIssueSink
    runLoop.progressProbe = resources.progressProbe
    if let renderMode = resources.renderMode {
      runLoop.renderMode = renderMode
    }

    return runLoop
  }
}
