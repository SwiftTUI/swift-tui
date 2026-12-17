@_spi(Launch) import SwiftTUIRuntime
import SwiftTUIWASIHostWireBridge

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(WASILibc)
  import WASILibc
#endif

public enum WASIRunnerError: Error, Hashable, Sendable, CustomStringConvertible {
  case nativeExecutionUnsupported
  case sceneNotFound(WindowIdentifier)
  /// The page asked, through `SWIFTTUI_TRANSPORT`, for an output that this
  /// runner does not have. The host wire, named `surface`, is the only one.
  case transportUnsupported(String)

  public var description: String {
    switch self {
    case .sceneNotFound(let identifier):
      return "wasi.scene.notFound: no scene named \(identifier.rawValue)."
    case .transportUnsupported(let name):
      return
        "wasi.transport.unsupported: SWIFTTUI_TRANSPORT is \(name). The only transport is surface."
    case .nativeExecutionUnsupported:
      return
        "WASIRunner can run natively only in manifest mode. Build for WASI to execute scenes."
    }
  }
}

/// Refuses a page that asks for an output other than the host wire. Without
/// this check the page would receive host wire records that it cannot read.
package func validateWASITransport(
  environmentValue: (String) -> String?
) throws(WASIRunnerError) {
  guard let name = environmentValue(SwiftTUIEnvironmentVariable.transport.rawValue),
    !name.isEmpty, name.lowercased() != "surface"
  else { return }
  throw .transportUnsupported(name)
}

package func wasiHostWireDeltaEnabled(
  environmentValue: (String) -> String?
) -> Bool {
  FeatureFlags.booleanValue(environmentValue(SwiftTUIEnvironmentVariable.hostWireDelta.rawValue))
    ?? false
}

/// Resolves the WASI browser host's ``HostWireCapabilities`` from the
/// environment — the WASI capability ingress, named so the manifest has a
/// declaration site to point at. Each key turns on one capability, and an absent
/// key leaves it off. See `HostWireSchema.capabilityMappings`.
///
/// The retired `SWIFTTUI_SURFACE_MAX_VERSION` key used to override a declared
/// version ceiling. Capabilities are named feature bits now, so there is no
/// ceiling to override: setting it has no effect.
package func wasiHostWireCapabilities(
  environmentValue: (String) -> String?
) -> HostWireCapabilities {
  HostWireCapabilities(
    acceptsDeltaFrames: wasiHostWireDeltaEnabled(environmentValue: environmentValue),
    styleAppend: FeatureFlags.booleanValue(
      environmentValue(SwiftTUIEnvironmentVariable.hostWireStyleAppend.rawValue)) ?? false,
    geometryRevisions: FeatureFlags.booleanValue(
      environmentValue(SwiftTUIEnvironmentVariable.geometryRevisions.rawValue)) ?? false,
    relativeAccessibilityPaths: FeatureFlags.booleanValue(
      environmentValue(SwiftTUIEnvironmentVariable.hostWireRelativeAccessibilityPaths.rawValue))
      ?? false,
    editingInputV2: FeatureFlags.booleanValue(
      environmentValue(SwiftTUIEnvironmentVariable.hostWireEditingInputV2.rawValue)) ?? false,
    editingConvention: environmentValue(
      SwiftTUIEnvironmentVariable.hostWireEditingConvention.rawValue
    ).flatMap(TextEditingConvention.init(browserToken:)) ?? .unknownBrowser
  )
}

/// The issues of the environment that the page passed: one for each
/// `SWIFTTUI_*` value that has no meaning. The setting keeps its default.
package func wasiEnvironmentIssues(
  environmentValue: @escaping (String) -> String?
) -> [RuntimeIssue] {
  var reader = EnvironmentValueReader(environmentValue: environmentValue)
  let switches: [SwiftTUIEnvironmentVariable] = [
    .hostWireDelta, .hostWireStyleAppend, .geometryRevisions, .hostWireRelativeAccessibilityPaths,
    .hostWireEditingInputV2,
  ]
  for key in switches { _ = reader.preference(key) }
  _ = reader.value(
    .hostWireEditingConvention, expecting: "apple, desktop, or unknownBrowser",
    TextEditingConvention.init(browserToken:))
  for key in [SwiftTUIEnvironmentVariable.columns, .rows] {
    _ = reader.value(key, expecting: "a whole number") { Int($0) }
  }
  _ = reader.value(
    .renderStyle, expecting: "a render style in base64", TerminalRenderStyleCodec.decodeBase64)
  reader.checkProcessSettings()
  return reader.issues
}

/// Whether `SWIFTTUI_TRACE` arms the `frame-diagnostics` trace. The page gets
/// its rows over the wire.
package func wasiFrameDiagnosticsEnabled(
  environmentValue: (String) -> String?
) -> Bool {
  DebugTraceSelection.parse(environmentValue(SwiftTUIEnvironmentVariable.trace.rawValue))
    .isArmed(.frameDiagnostics)
}

/// Orchestrates scene manifest output and WASI-hosted scene launch.
public enum WASIRunner {
  /// Constructs an app on the main actor and runs it in the WASI host.
  ///
  /// A WASI app calls this from a `main` of its own, in a `main.swift` or on
  /// the app:
  ///
  /// ```swift
  /// import SwiftTUIWASI
  ///
  /// @main
  /// struct MyApp: App {
  ///   var body: some Scene { WindowGroup { ContentView() } }
  ///   static func main() async throws {
  ///     try await WASIRunner.run(Self.self)
  ///   }
  /// }
  /// ```
  ///
  /// `@main` alone does not compile. The `SwiftTUI` module is the only one that
  /// declares an `App.main()`, and it does not build for WASI, because it
  /// contains the terminal runner (`SwiftTUITerminalCLI`).
  @MainActor
  public static func run<A: App>(_ appType: A.Type) async throws {
    try await run(appType.init())
  }

  /// Runs an app in the WASI host.
  @MainActor
  public static func run<A: App>(_ app: A) async throws {
    let selections = collectWindowSceneSelections(from: app.body)
    try validateWindowSceneIdentifiers(selections.map(\.descriptor))
    if requestedManifestMode() {
      let manifest = SceneManifest(for: app)
      let selected = try wasiManifest(
        scenes: manifest.scenes,
        selector: environmentValue(named: SwiftTUIEnvironmentVariable.scene.rawValue))
      print(selected.jsonString)
      return
    }

    guard !selections.isEmpty else {
      throw AppLaunchError.noScenes
    }

    #if canImport(WASILibc)
      try validateWASITransport { environmentValue(named: $0) }
      for issue in wasiEnvironmentIssues(environmentValue: { environmentValue(named: $0) }) {
        RuntimeIssueMailbox.record(issue)
      }
      _ = try await runSelectedScene(
        selection: wasiSelection(from: selections, selector: wasiSceneSelector()),
        sessionName: String(reflecting: A.self),
        resources: hostWireSceneResources()
      )
    #else
      throw WASIRunnerError.nativeExecutionUnsupported
    #endif
  }

  @MainActor
  private static func runSelectedScene(
    selection: SelectedWindowScene,
    sessionName: String,
    resources: SceneSessionResources
  ) async throws -> RunLoopResult<SceneSessionState> {
    let sceneStateStore = SceneStateStore(
      initialState: SceneSessionState(),
      invalidationIdentities: [selection.rootIdentity]
    )
    let focusTracker = FocusTracker(
      invalidationIdentities: [selection.rootIdentity]
    )

    defer {
      if let inProcessSignalReader = resources.signalReader as? InProcessSignalReader {
        inProcessSignalReader.finish()
      }
    }

    return try await selection.run(
      sessionName: sessionName,
      resources: resources,
      sceneStateStore: sceneStateStore,
      focusTracker: focusTracker
    )
  }

  #if canImport(WASILibc)
    @MainActor
    private static func hostWireSceneResources() -> SceneSessionResources {
      let signalReader = InProcessSignalReader()
      let host = HostWireTransport(
        surfaceSize: wasiSurfaceSize(),
        renderStyle: wasiRenderStyle()
          ?? .init(appearance: .fallback),
        wireCapabilities: wasiHostWireCapabilities { name in
          environmentValue(named: name)
        },
        announcesDebugBuild: RunLog.isDebugBuild
      )
      let inputReader = HostWireInputReader(
        wireCapabilities: host.wireCapabilities, lease: host.inputLease
      ) { message in
        switch message {
        case .geometry(let request):
          if host.updateGeometry(request) { signalReader.send(.windowChange) }
        case .resize(let size, let cellPixelSize):
          host.updateSurfaceSize(size, cellPixelSize: cellPixelSize)
          signalReader.send(.windowChange)
        case .style(let style):
          host.updateStyle(style)
          signalReader.send(.windowChange)
        case .pointerCapabilities(let supportsScrollPanning):
          // Live on this transport, unlike `caps:` below: the pointer
          // paradigm is a property of the browsing device, not of the WASI
          // environment, and a device can switch paradigm mid-session. The
          // SIGWINCH re-resolves so views see the new declaration.
          host.updatePointerCapabilities(
            supportsScrollPanning: supportsScrollPanning
          )
          signalReader.send(.windowChange)
        case .capabilities:
          // The WASI ingress is environment-owned (resolved above at
          // transport construction); a stray caps record on stdin is not a
          // declaration channel here. Deliberate, not an oversight: this
          // transport never reconnects — a browser reload re-instantiates it
          // with freshly resolved environment — so there is no moment a
          // mid-session declaration would serve. The shared parser produces
          // this message for the WebSocket transport, which does have one.
          break
        case .resync(let request):
          host.requestResync(request)
          // Repair must progress even when the app has no further input or
          // animation. Encoding state alone only affects the next present.
          signalReader.send(.windowChange)
        }
      }

      let resources = SceneSessionResources(
        host: host,
        terminalInputReader: inputReader,
        signalReader: signalReader,
        sceneHostKind: .hostWire,
        frameSink: wasiFrameDiagnosticsEnabled { name in
          environmentValue(named: name)
        }
          ? WASIFrameDiagnosticsSink(notify: { record in
            // recovery-ok: the output that fails here is the one of the frames,
            // and a frame that fails ends the run loop with its error.
            try? host.notifyFrameDiagnostic(record)
          }) : nil
      )
      resources.runtimeIssueSink = RuntimeIssueSink { issue in
        do { try host.notifyRuntimeIssue(issue) } catch {
          // recovery-ok: the run log takes the issue in place of the page.
          // The page gets nothing from a wire that failed, but the console does.
          RunLog.current.report(issue)
        }
      }
      return resources
    }

    private static func wasiRenderStyle() -> TerminalRenderStyle? {
      guard let encoded = environmentValue(named: SwiftTUIEnvironmentVariable.renderStyle.rawValue),
        !encoded.isEmpty
      else {
        return nil
      }

      return TerminalRenderStyleCodec.decodeBase64(encoded)
    }

    private static func wasiSceneSelector() -> WindowIdentifier? {
      if let selector = environmentValue(named: SwiftTUIEnvironmentVariable.scene.rawValue),
        !selector.isEmpty
      {
        return WindowIdentifier(selector)
      }

      return CommandLine.arguments.dropFirst().first.map { WindowIdentifier($0) }
    }

    private static func wasiSurfaceSize() -> CellSize {
      let width = max(
        40,
        integerEnvironmentValue(named: "COLUMNS")
          ?? integerEnvironmentValue(named: SwiftTUIEnvironmentVariable.columns.rawValue)
          ?? 120
      )
      let height = max(
        20,
        integerEnvironmentValue(named: "LINES")
          ?? integerEnvironmentValue(named: SwiftTUIEnvironmentVariable.rows.rawValue)
          ?? 36
      )

      return .init(width: width, height: height)
    }
  #endif
}

private func requestedManifestMode() -> Bool {
  environmentValue(named: SwiftTUIEnvironmentVariable.mode.rawValue) == "manifest"
}

private func integerEnvironmentValue(
  named name: String
) -> Int? {
  guard let value = environmentValue(named: name) else {
    return nil
  }
  return Int(value)
}

private func environmentValue(
  named name: String
) -> String? {
  // Routed through the shared reader so the Windows secure-CRT spelling
  // (`_dupenv_s`) lives in exactly one place.
  FeatureFlags.environmentValue(named: name)
}

/// The scene that the page asks for, or the first one when it names none.
@MainActor
package func wasiSelection(
  from selections: [SelectedWindowScene], selector: WindowIdentifier?
) throws -> SelectedWindowScene {
  guard let selector else {
    guard let first = selections.first else { throw AppLaunchError.noScenes }
    return first
  }
  guard let selection = selections.first(where: { $0.identifier == selector }) else {
    throw WASIRunnerError.sceneNotFound(selector)
  }
  return selection
}

/// Native discovery uses the same explicit scene selector as browser launch.
package func wasiManifest(scenes: [SceneDescriptor], selector: String?) throws -> SceneManifest {
  let identifier = selector.flatMap { $0.isEmpty ? nil : WindowIdentifier($0) }
  if let identifier, !scenes.contains(where: { $0.id == identifier }) {
    throw WASIRunnerError.sceneNotFound(identifier)
  }
  return SceneManifest(defaultSceneID: identifier, scenes: scenes)
}
