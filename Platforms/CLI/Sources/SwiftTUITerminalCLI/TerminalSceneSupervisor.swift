import Foundation
@_spi(Runners) import SwiftTUIRuntime

// Secondary (attachable) scenes render into a PTY, which only exists where
// the POSIX-only attach subsystem is linked (its dependency edge is
// platform-conditional).
#if os(macOS) || os(iOS) || os(Linux) || os(Android)
  import SwiftTUICLIAttach
#endif

// The sigaction-based vendor module carries CrashSignalHandler; its edge is
// platform-conditional (it can never build on Windows).
#if os(macOS) || os(iOS) || os(Linux) || os(Android)
  import SwiftTUIVendorUnixSignals
#elseif os(Windows)
  import SwiftTUITerminalCrashSupport
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(ucrt)
  import CRT
#endif

/// Runs one scene of an app on a terminal, and keeps it running.
///
/// The terminal runner makes one supervisor for each scene. A supervisor builds
/// the scene's terminal host and session resources. It starts the crash guard
/// and the signal sources for the primary scene, which uses the process's own
/// terminal. A secondary scene draws on a PTY: the supervisor waits for a client,
/// runs the scene's session, and waits again when the client detaches.
///
/// `SceneSession` is a different thing: it builds the run loop of one session.
@MainActor
final class TerminalSceneSupervisor {
  typealias SessionRunner =
    @MainActor (TerminalSceneSupervisor, String) async throws -> RunLoopResult<SceneSessionState>

  let selection: SelectedWindowScene
  let isPrimary: Bool
  /// Whether a client is attached to a secondary scene's PTY. It makes
  /// `onAttachmentChanged` report each change once.
  private var isClientAttached = false
  #if os(macOS) || os(iOS) || os(Linux) || os(Android)
    private let ptyPair: ScenePty?
  #endif
  #if os(macOS)
    private let nativePreferenceObserver: NativeAccessibilityPreferenceObserver?
  #endif
  private var resources: SceneSessionResources
  private var companionEndpoint: SharedSceneEndpoint?
  private let sceneStateStore: SceneStateStore<SceneSessionState>
  private let focusTracker: FocusTracker
  private let sessionRunner: SessionRunner

  init(
    selection: SelectedWindowScene,
    isPrimary: Bool,
    configuration: RuntimeConfiguration = .default,
    browserOnlySecondary: Bool = false,
    resources: SceneSessionResources? = nil,
    sessionRunner: SessionRunner? = nil
  ) throws {
    self.selection = selection
    self.isPrimary = isPrimary

    // Arm the session debug bundle before any sink resolves its destination,
    // so `--debug`'s default bundle directory catches every stream.
    DebugBundle.prepareIfNeeded(configuration: configuration)
    let frameSink: (any FrameDiagnosticSink)? =
      if isPrimary, let path = Self.diagnosticsFilePath(configuration: configuration) {
        FrameDiagnosticsFileSink(path: path)
      } else {
        nil
      }

    if let resources {
      #if os(macOS) || os(iOS) || os(Linux) || os(Android)
        ptyPair = nil
      #endif
      self.resources = resources
    } else if isPrimary {
      #if os(macOS) || os(iOS) || os(Linux) || os(Android)
        ptyPair = nil
      #endif
      let environment = ProcessInfo.processInfo.environment
      #if os(Windows)
        let isTTY = _isatty(STDOUT_FILENO) != 0
      #else
        let isTTY = isatty(STDOUT_FILENO) != 0
      #endif
      let capabilityProfile = TerminalCapabilityProfile.detect(
        environment: environment,
        isTTY: isTTY
      )
      .applying(configuration)
      let terminalHost = TerminalHost(capabilityProfile: capabilityProfile)
      #if os(Windows)
        terminalHost.crashResetChanged = { bytes in
          bytes.withUnsafeBufferPointer { unsafe stui_crash_update_reset($0.baseAddress, $0.count) }
        }
      #elseif os(macOS) || os(iOS) || os(Linux) || os(Android)
        terminalHost.crashResetChanged = CrashSignalHandler.updateResetBytes
      #endif
      let inputReader = InputReader()
      // The capability probes read the same input descriptor the reader's
      // dispatch source owns; the gate suspends the reader for each probe's
      // write→read cycle so the reply cannot be consumed by the reader (F42).
      terminalHost.inputSuspensionGate = inputReader
      #if canImport(ucrt)
        // Windows has no SIGWINCH: resize arrives as records in the console
        // input queue, which the reader's pump owns. Route it through the
        // injectable signal reader so the run loop's existing "SIGWINCH"
        // dispatch serves both platforms.
        let windowsSignalReader = InProcessSignalReader()
        inputReader.setWindowsResizeObserver { [windowsSignalReader] in
          windowsSignalReader.send(.windowChange)
        }
        let sessionSignalReader: (any SignalReading)? = windowsSignalReader
      #else
        let sessionSignalReader = defaultSignalReader()
      #endif
      let resources = SceneSessionResources(
        presentationSurface: terminalHost,
        terminalInputReader: inputReader,
        signalReader: sessionSignalReader,
        frameSink: frameSink,
        runtimeConfiguration: configuration
      )
      resources.runtimeIssueSink = .standardError
      // Windows plan Stage 6 item 9: a below-floor main-thread stack reserve
      // silently degrades the engine — debug builds must say so, loudly,
      // with the /STACK remedy. Nil everywhere else.
      if let stackFloorIssue = WindowsStackFloorDiagnostic.sessionIssue() {
        RuntimeIssueSink.standardError.report(stackFloorIssue)
      }
      self.resources = resources
    } else {
      #if os(macOS) || os(iOS) || os(Linux) || os(Android)
        let pty = try ScenePty()
        ptyPair = pty
        let environment = ProcessInfo.processInfo.environment
        let isTTY = isatty(pty.masterFD) != 0
        let capabilityProfile = TerminalCapabilityProfile.detect(
          environment: environment,
          isTTY: isTTY
        )
        .applying(configuration)
        let terminalHost = TerminalHost(
          inputFileDescriptor: pty.masterFD,
          outputFileDescriptor: pty.masterFD,
          capabilityProfile: capabilityProfile
        )
        let inputReader = InputReader(fileDescriptor: pty.masterFD)
        // Same shared-descriptor probe race as the primary path (F42).
        terminalHost.inputSuspensionGate = inputReader
        let resources = SceneSessionResources(
          presentationSurface: terminalHost,
          terminalInputReader: inputReader,
          runtimeConfiguration: configuration
        )
        resources.runtimeIssueSink = .standardError
        self.resources = resources
      #elseif os(Windows)
        guard browserOnlySecondary else {
          throw TerminalSceneSupervisorError.secondaryScenesRequireAttachSubsystem
        }
        // The browser shares this graph even though Windows has no POSIX PTY
        // attach endpoint. The primary scene still owns the real console.
        let resources = SceneSessionResources(
          presentationSurface: DetachedCompanionSurface(),
          terminalInputReader: DetachedCompanionInput(), runtimeConfiguration: configuration)
        resources.runtimeIssueSink = .standardError
        self.resources = resources
      #else
        throw TerminalSceneSupervisorError.secondaryScenesRequireAttachSubsystem
      #endif
    }

    #if os(macOS)
      nativePreferenceObserver = NativeAccessibilityPreferenceObserver(resources: self.resources)
    #endif
    if configuration.output == .tui {
      self.resources = self.resources.withTerminalReader()
    }

    sceneStateStore = SceneStateStore(
      initialState: SceneSessionState(),
      invalidationIdentities: [selection.rootIdentity]
    )
    focusTracker = FocusTracker(
      invalidationIdentities: [selection.rootIdentity]
    )
    self.sessionRunner =
      sessionRunner ?? { supervisor, sessionName in
        try await supervisor.runSceneSession(sessionName: sessionName)
      }
  }

  #if os(macOS) || os(iOS) || os(Linux) || os(Android)
    /// The slave path of the PTY an attach client would connect to, or `nil`
    /// for the primary scene (which owns the real tty).
    var attachPtyPath: String? {
      ptyPair?.slavePath
    }
  #endif

  func enableCompanion() -> SharedSceneEndpoint {
    if let companionEndpoint { return companionEndpoint }
    let endpoint = SharedSceneEndpoint(
      descriptor: selection.descriptor, resources: resources, isPrimary: isPrimary)
    resources = endpoint.resources
    companionEndpoint = endpoint
    return endpoint
  }

  func connectReader(to hub: TerminalReaderSceneHub) {
    companionEndpoint?.input.connectTerminalReader(to: hub)
  }

  func run(
    sessionName: String,
    onAttachmentChanged: @escaping @Sendable (Bool) -> Void = { _ in }
  ) async throws -> RunLoopResult<SceneSessionState> {
    if isPrimary {
      installCrashGuard()
      defer {
        #if os(macOS) || os(iOS) || os(Linux) || os(Android)
          CrashSignalHandler.uninstall()
        #elseif os(Windows)
          stui_windows_crash_uninstall()
        #endif
      }
      // Arm the OS signal sources before the session renders its first
      // frame: when registration instead rides the run loop's lazy startup
      // path it races the initial render, and a SIGTERM/SIGINT landing in
      // that window is discarded by the kernel.
      if let armableSignalReader = resources.signalReader as? any SignalSourceArming {
        await armableSignalReader.armSignalSources()
      }
      return try await sessionRunner(self, sessionName)
    }

    if let endpoint = companionEndpoint {
      // Keep dormant secondary scenes alive. PTY attachment only changes their
      // presentation/input, never the graph or its @State storage.
      let monitor = Task { @MainActor in
        #if os(macOS) || os(iOS) || os(Linux) || os(Android)
          guard let ptyPair else { return }
          while !Task.isCancelled {
            let attached = await ptyPair.hasAttachedClient()
            if attached != endpoint.surface.terminalIsAttached {
              do { try endpoint.setTerminalAttached(attached) } catch {
                try? endpoint.setTerminalAttached(false)
              }
              onAttachmentChanged(endpoint.surface.terminalIsAttached)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
          }
        #endif
      }
      endpoint.input.terminalEnded = { [weak endpoint] in
        try? endpoint?.setTerminalAttached(false)
        onAttachmentChanged(false)
      }
      defer { monitor.cancel() }
      return try await sessionRunner(self, sessionName)
    }

    while !Task.isCancelled {
      guard await waitForClient(onAttachmentChanged: onAttachmentChanged) else {
        break
      }

      let result = try await sessionRunner(self, sessionName)
      if Task.isCancelled {
        return result
      }

      if result.exitReason == .inputEnded {
        if isClientAttached {
          isClientAttached = false
          onAttachmentChanged(false)
        }
        continue
      }

      return result
    }

    return RunLoopResult(
      finalState: sceneStateStore.state,
      acquiredFrames: 0,
      exitReason: .inputEnded
    )
  }

  func shutdown() {
    companionEndpoint?.stop()
    #if os(macOS) || os(iOS) || os(Linux) || os(Android)
      guard let ptyPair else { return }
      Task {
        await ptyPair.close()
      }
    #endif
  }

  // ---------------------------------------------------------------------------
  // MARK: - Crash guard
  // ---------------------------------------------------------------------------

  /// Installs the crash signal handler so that fatal signals (SIGABRT, SIGSEGV,
  /// etc.) reset the terminal before the process dies.
  ///
  /// Only meaningful for the primary scene, which owns the real tty via stdio.
  private func installCrashGuard() {
    #if os(macOS) || os(iOS) || os(Linux) || os(Android)
      installPOSIXCrashGuard()
    #elseif os(Windows)
      stui_windows_crash_install()
    #endif
  }

  #if os(macOS) || os(iOS) || os(Linux) || os(Android)
    private func installPOSIXCrashGuard() {
      // Read the current terminal attributes before the session enters raw mode.
      // These are the attributes we want to restore on crash.
      var savedTermios = termios()
      let hasTermios = unsafe tcgetattr(STDIN_FILENO, &savedTermios) == 0

      let resetAction = CrashSignalHandler.ResetAction(
        outputFileDescriptor: STDOUT_FILENO,
        resetBytes: [],
        termiosFileDescriptor: hasTermios ? STDIN_FILENO : nil,
        savedTermios: hasTermios ? savedTermios : nil
      )
      CrashSignalHandler.install(
        for: CrashSignalHandler.fatalSignals,
        reset: resetAction
      )
    }
  #endif

  private func runSceneSession(
    sessionName: String
  ) async throws -> RunLoopResult<SceneSessionState> {
    try await selection.run(
      sessionName: sessionName,
      resources: resources,
      sceneStateStore: sceneStateStore,
      focusTracker: focusTracker
    )
  }

  /// Returns a diagnostics output file path when debug instrumentation or the
  /// `SWIFTTUI_DIAGNOSTICS` environment variable is enabled.
  ///
  /// A value of `1` or `true` writes the debug bundle's `diagnostics.tsv`
  /// when a bundle directory is active (`SWIFTTUI_DEBUG_DIR`, or the default
  /// bundle `--debug` installs), else `/tmp/termui-diagnostics.tsv`; any
  /// other truthy value is treated as a custom file path. `--debug` /
  /// `SWIFTTUI_DEBUG=1` follows the same bundle-then-default resolution when
  /// no custom diagnostics path is present.
  @MainActor
  static func diagnosticsFilePath(
    configuration: RuntimeConfiguration,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> String? {
    if let string = environment[.diagnostics],
      let path = diagnosticsFilePath(from: string)
    {
      return path
    }
    return configuration.debug ? bundleOrDefaultDiagnosticsFilePath() : nil
  }

  private static let defaultDiagnosticsFilePath = "/tmp/termui-diagnostics.tsv"

  @MainActor
  private static func bundleOrDefaultDiagnosticsFilePath() -> String {
    DebugBundle.bundleFilePath(named: "diagnostics.tsv") ?? defaultDiagnosticsFilePath
  }

  @MainActor
  private static func diagnosticsFilePath(from string: String) -> String? {
    switch FeatureFlags.booleanValue(string) {
    case false:
      return nil
    case true:
      return bundleOrDefaultDiagnosticsFilePath()
    default:
      return string
    }
  }

  private func waitForClient(
    onAttachmentChanged: @escaping @Sendable (Bool) -> Void
  ) async -> Bool {
    #if os(macOS) || os(iOS) || os(Linux) || os(Android)
      guard let pty = ptyPair else { return true }

      while !Task.isCancelled {
        if await pty.hasAttachedClient() {
          if !isClientAttached {
            isClientAttached = true
            onAttachmentChanged(true)
          }
          return true
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
      }

      return false
    #else
      // Secondary scenes cannot construct without the attach subsystem, so
      // this path is unreachable; primaries never wait.
      return true
    #endif
  }
}

// periphery:ignore - thrown only in the Windows and fallback-platform branches
enum TerminalSceneSupervisorError: Error, Equatable, Sendable, CustomStringConvertible {
  case secondaryScenesRequireAttachSubsystem

  var description: String {
    switch self {
    case .secondaryScenesRequireAttachSubsystem:
      return "Secondary scenes are PTY-backed and require the POSIX-only attach subsystem; "
        + "this platform supports single-scene apps only."
    }
  }
}

#if os(Windows)
  private final class DetachedCompanionSurface: PresentationSurfaceMetricsProvider {
    let surfaceSize = CellSize(width: 80, height: 24)
    let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
    let appearance: TerminalAppearance = .fallback
    let supportsUserExit = false
  }
  private final class DetachedCompanionInput: TerminalInputReading {
    func inputEvents() -> AsyncStream<InputEvent> { AsyncStream { $0.finish() } }
  }
#endif
