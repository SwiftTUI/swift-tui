internal import ArgumentParser
import Foundation
public import SwiftTUIArguments
@_spi(Launch) import SwiftTUIRuntime

// The attach subsystem (PTY + Unix sockets) is POSIX-only; its dependency
// edge is platform-conditional, and these gates mirror that allowlist as a
// platform test rather than `canImport`: the whole-file-guarded attach
// module still builds (empty) on excluded platforms, so a stale module in
// the shared build directory makes `canImport` answer by build history.
#if os(macOS) || os(iOS) || os(Linux)
  import SwiftTUICLIAttach
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(ucrt)
  import CRT
#endif

/// Orchestrates scene-based app launch, verb routing, and scene lifecycle.
///
/// This is the public CLI launch entry point for scene-based SwiftTUI apps.
public enum TerminalRunner {
  /// Constructs an app on the main actor and runs it through the terminal
  /// launcher flow.
  ///
  /// An app that imports `SwiftTUICLI` without `SwiftTUI` calls this from a
  /// `main` of its own:
  ///
  /// ```swift
  /// @main
  /// struct MyApp: App {
  ///   var body: some Scene { WindowGroup { ContentView() } }
  ///   static func main() async {
  ///     await TerminalRunner.run(Self.self)
  ///   }
  /// }
  /// ```
  ///
  /// `@main` alone does not compile there. Only `SwiftTUI` declares an
  /// `App.main()`.
  ///
  /// The launch reads the runner's verbs from the command line, and its
  /// configuration from the environment, as `App.main()` does: `FORCE_COLOR`,
  /// and variables such as `SWIFTTUI_REDUCE_MOTION`. It reads no options from
  /// the command line.
  ///
  /// The launch is the whole program. It prints an error to standard error and
  /// ends the process with the exit code 1. To read options, or to handle an
  /// error yourself, call ``run(_:configuration:)``.
  @MainActor
  public static func run<A: App>(_ appType: A.Type) async {
    await run(appType.init())
  }

  /// Runs a scene-based app as the whole program, like the overload that takes
  /// the app's type.
  @MainActor
  public static func run<A: App>(_ app: A) async {
    do {
      let configuration = RuntimeConfiguration.detect(
        environment: ProcessInfo.processInfo.environment, isStdoutTTY: standardOutputIsATTY())
      try await launch(app, configuration: configuration, arguments: CommandLine.arguments)
    } catch {
      // recovery-ok: the process prints the error and ends with its code.
      RunnerCLI.exit(withError: error)
    }
  }

  /// Runs a scene-based app with explicit runtime configuration.
  ///
  /// Use this overload after an external parser parses CLI flags or environment variables.
  /// For example, `SwiftTUIArguments` can parse these values.
  @MainActor
  public static func run<A: App>(_ app: A, configuration: RuntimeConfiguration) async throws {
    try await launch(app, configuration: configuration, verb: .run(instanceName: nil))
  }

  @MainActor
  static func launch<A: App>(
    _ app: A,
    configuration: RuntimeConfiguration,
    arguments: [String]
  ) async throws {
    try await launch(app, configuration: configuration, verb: RunnerVerb.parse(arguments))
  }

  @MainActor
  static func launch<A: App>(
    _ app: A,
    configuration: RuntimeConfiguration,
    verb: RunnerVerb
  ) async throws {
    if configuration.printCompanionURL && !configuration.inspectKeyboard {
      try printCompanionURLs(appName: appNameFromType(A.self))
      return
    }
    let sessionName = String(reflecting: A.self)
    let appName = appNameFromType(A.self)

    switch verb {
    case .run(let instanceName):
      if configuration.inspectKeyboard && !interactiveTerminal {
        throw TerminalRunnerError.keyboardInspectorRequiresTTY
      }
      let configuration = TerminalKeyboardInspector.localConfiguration(configuration)
      guard configuration.web == nil else { throw TerminalRunnerError.webHostNotLinked }
      let selections =
        configuration.inspectKeyboard
        ? collectWindowSceneSelections(from: TerminalKeyboardInspector.scene)
        : collectWindowSceneSelections(from: app.body)
      try validateWindowSceneIdentifiers(selections.map(\.descriptor))
      guard !selections.isEmpty else {
        throw AppLaunchError.noScenes
      }

      // Runs after the teardown, when the terminal shows the shell again.
      defer {
        BodyChangeOutput.flushSuppressed()
        RunLog.current.finishRun()
      }
      try await launchApp(
        selections: selections,
        sessionName: sessionName,
        appName: appName,
        instanceName: instanceName,
        configuration: configuration
      )
    case .listInstances:
      listInstances(appName: appName)
    case .listScenes(let selector):
      try listScenes(appName: appName, selector: selector)
    case .attach(let sceneID, let selector):
      try await attach(appName: appName, sceneID: sceneID, selector: selector)
    }
  }

  /// Runs a scene-based app type with explicit runtime configuration.
  @MainActor
  public static func run<A: App>(_ appType: A.Type, configuration: RuntimeConfiguration)
    async throws
  {
    try await run(appType.init(), configuration: configuration)
  }

  @MainActor
  private static func launchApp(
    selections: [SelectedWindowScene],
    sessionName: String,
    appName: String,
    instanceName: String?,
    configuration: RuntimeConfiguration
  ) async throws {
    let startsCompanion = shouldStartCompanion(
      configuration: configuration, isInteractive: interactiveTerminal)
    // Create one supervisor for each scene
    var sceneSupervisors: [TerminalSceneSupervisor] = []
    for (index, selection) in selections.enumerated() {
      let supervisor = try TerminalSceneSupervisor(
        selection: selection,
        isPrimary: index == 0,
        configuration: index == 0 ? configuration : configuration.withoutIssues,
        browserOnlySecondary: startsCompanion || configuration.output == .tui
      )
      sceneSupervisors.append(supervisor)
    }

    // The local reader must reach every scene even with the browser companion disabled.
    let readerEndpoints =
      configuration.output == .tui && !configuration.inspectKeyboard
      ? sceneSupervisors.map { $0.enableCompanion() } : []
    let readerHub = TerminalReaderSceneHub(endpoints: readerEndpoints)
    sceneSupervisors.first?.connectReader(to: readerHub)
    defer { readerHub.reset() }

    let companion: SharedSceneCompanionSession?
    if startsCompanion {
      guard let start = SwiftTUILaunchRegistry.companionRunner else {
        throw TerminalRunnerError.webHostNotLinked
      }
      do {
        companion = try await start(sceneSupervisors.map { $0.enableCompanion() }, configuration)
      } catch {
        for supervisor in sceneSupervisors { supervisor.shutdown() }
        throw CompanionLaunchError(underlying: String(describing: error))
      }
    } else {
      companion = nil
    }

    #if os(Windows)
      let discovery: WindowsCompanionRegistration?
      do {
        discovery = try companion.map {
          try WindowsCompanionRegistration(app: appName, url: $0.url)
        }
      } catch {
        await companion?.stop()
        for supervisor in sceneSupervisors { supervisor.shutdown() }
        throw CompanionLaunchError(underlying: String(describing: error))
      }
      defer { discovery?.remove() }
    #endif

    #if os(macOS) || os(iOS) || os(Linux)
      let registry = SceneInfoRegistry(
        entries: sceneSupervisors.map { supervisor in
          .init(
            id: supervisor.selection.identifier,
            title: supervisor.selection.title,
            ptyPath: supervisor.attachPtyPath,
            isPrimary: supervisor.isPrimary
          )
        }
      )

      // Start socket server
      let identifier = instanceName ?? String(getpid())
      let server = SceneDiscoveryServer(
        appName: appName,
        identifier: identifier,
        sceneProvider: {
          registry.scenes()
        },
        companionURL: companion?.url,
        attachHandler: { sceneID in
          registry.attachResponse(for: sceneID)
        }
      )
    #endif

    var sceneTasks: [Task<RunLoopResult<SceneSessionState>, any Error>] = []
    for supervisor in sceneSupervisors {
      let sceneID = supervisor.selection.identifier
      let task = Task { @MainActor in
        #if os(macOS) || os(iOS) || os(Linux)
          try await supervisor.run(
            sessionName: sessionName,
            onAttachmentChanged: { isAttached in
              if isAttached {
                registry.markAttached(sceneID: sceneID)
              } else {
                registry.markDetached(sceneID: sceneID)
              }
            }
          )
        #else
          _ = sceneID
          return try await supervisor.run(sessionName: sessionName)
        #endif
      }
      sceneTasks.append(task)
    }

    defer {
      for task in sceneTasks {
        task.cancel()
      }
      for supervisor in sceneSupervisors {
        supervisor.shutdown()
      }
    }

    do {
      try await withThrowingTaskGroup(of: Void.self) { group in
        #if os(macOS) || os(iOS) || os(Linux)
          group.addTask {
            try await server.run()
          }
        #endif
        for sceneTask in sceneTasks {
          group.addTask {
            _ = try await sceneTask.value
          }
        }

        do {
          _ = try await group.next()
        } catch {
          for task in sceneTasks {
            task.cancel()
          }
          for supervisor in sceneSupervisors {
            supervisor.shutdown()
          }
          group.cancelAll()
          throw error
        }

        for task in sceneTasks {
          task.cancel()
        }
        for supervisor in sceneSupervisors {
          supervisor.shutdown()
        }
        group.cancelAll()
      }
    } catch {
      await companion?.stop()
      throw error
    }
    await companion?.stop()
  }

  package static func shouldStartCompanion(configuration: RuntimeConfiguration, isInteractive: Bool)
    -> Bool
  {
    guard !configuration.inspectKeyboard, configuration.web == nil, configuration.output == .tui
    else { return false }
    switch configuration.companion {
    case .off: return false
    case .on: return true
    case .auto: return isInteractive && SwiftTUILaunchRegistry.companionRunner != nil
    }
  }

  private static var interactiveTerminal: Bool {
    #if os(Windows)
      _isatty(STDIN_FILENO) != 0 && _isatty(STDOUT_FILENO) != 0
    #else
      isatty(STDIN_FILENO) != 0 && isatty(STDOUT_FILENO) != 0
    #endif
  }

  #if os(macOS) || os(iOS) || os(Linux)
    private static func printCompanionURLs(appName: String) throws {
      let instances = SocketClient.discoverInstances(appName: appName)
      guard !instances.isEmpty else { throw SocketClientError.noRunningInstances }
      for instance in instances {
        switch try discoveryRequest(.companion, socketPath: instance.socketPath) {
        case .companionURL(let url): print("Instance \(instance.identifier): \(url)")
        case .error(let message): print("Instance \(instance.identifier): ERR \(message)")
        default: throw SocketClientError.unexpectedResponse("Expected companion URL")
        }
      }
    }

    private static func listInstances(appName: String) {
      let instances = SocketClient.discoverInstances(appName: appName)
      if instances.isEmpty {
        print("No running instances found.")
        return
      }

      for instance in instances {
        if let name = instance.name {
          print("  \(name)  (PID \(instance.pid.map(String.init) ?? "?"))")
        } else {
          print("  PID \(instance.identifier)")
        }
      }
    }

    /// Selects a specific instance by selector strategy.
    ///
    /// Lives on the portable side (moved out of `SocketClient`) because the
    /// selector vocabulary is CLI-parsing state this module owns; the attach
    /// module only discovers instances. Internal (not private) so the
    /// selection strategy stays testable.
    static func selectInstance(
      appName: String,
      selector: InstanceSelector
    ) throws(SocketClientError) -> InstanceInfo {
      let instances = SocketClient.discoverInstances(appName: appName)
      guard !instances.isEmpty else { throw .noRunningInstances }

      switch selector {
      case .mostRecent:
        guard let instance = instances.last else { throw .noRunningInstances }
        return instance
      case .pid(let pid):
        let pidString = String(pid)
        guard let instance = instances.first(where: { $0.identifier == pidString }) else {
          throw .instanceNotFound("pid:\(pid)")
        }
        return instance
      case .name(let name):
        guard let instance = instances.first(where: { $0.identifier == name || $0.name == name })
        else {
          throw .instanceNotFound(name)
        }
        return instance
      }
    }

    private static func listScenes(
      appName: String,
      selector: InstanceSelector
    ) throws {
      let instance = try selectInstance(
        appName: appName,
        selector: selector
      )

      let response = try discoveryRequest(.list, socketPath: instance.socketPath)
      if case .error(let message) = response {
        print("ERR \(message)")
        return
      }
      guard case .sceneList(let scenes) = response else {
        throw SocketClientError.unexpectedResponse("Expected scene list")
      }

      for scene in scenes {
        let status = scene.isAttached ? "(attached)" : "(no client)"
        let title = scene.title.map { " — \($0)" } ?? ""
        print("  \(scene.id)\(title)  \(status)")
      }
    }

    private static func attach(
      appName: String,
      sceneID: String,
      selector: InstanceSelector
    ) async throws {
      let instance = try selectInstance(
        appName: appName,
        selector: selector
      )

      let response = try discoveryRequest(
        .attach(sceneID: WindowIdentifier(sceneID)), socketPath: instance.socketPath)
      if case .error(let message) = response {
        print("ERR \(message)")
        return
      }
      guard case .attachOK(let ptyPath) = response else {
        throw SocketClientError.unexpectedResponse("Expected PTY path")
      }
      try await AttachProxy.run(slavePath: ptyPath)
    }
  #else
    @MainActor
    private static func printCompanionURLs(appName: String) throws {
      #if os(Windows)
        let urls = try WindowsCompanionRegistration.urls(app: appName)
        guard !urls.isEmpty else { throw WindowsCompanionNotRunningError() }
        for url in urls { print(url) }
      #else
        throw SceneAttachUnavailableError()
      #endif
    }

    private static func listInstances(appName: String) {
      print(SceneAttachUnavailableError().description)
    }

    private static func listScenes(
      appName: String,
      selector: InstanceSelector
    ) throws {
      throw SceneAttachUnavailableError()
    }

    private static func attach(
      appName: String,
      sceneID: String,
      selector: InstanceSelector
    ) async throws {
      throw SceneAttachUnavailableError()
    }
  #endif

  // MARK: - Helpers

  private static func appNameFromType<A>(_ type: A.Type) -> String {
    let fullName = String(reflecting: type)
    if let lastDot = fullName.lastIndex(of: ".") {
      return String(fullName[fullName.index(after: lastDot)...])
    }
    return fullName
  }

  #if os(macOS) || os(iOS) || os(Linux)
    private static func discoveryRequest(_ request: SocketRequest, socketPath: String) throws
      -> SocketResponse
    {
      let reply = try SocketClient.sendRequest(socketPath: socketPath, request: request.encode())
      return try SocketResponse.parse(reply, for: request) {
        try JSONDecoder().decode([SceneInfo].self, from: Data($0.utf8))
      }
    }
  #endif
}

// periphery:ignore - used only on platforms without the attach module
/// Thrown (or printed, for the non-throwing verb) when an attach-bearing verb
/// runs on a platform without the POSIX-only `SwiftTUICLIAttach` module.
private struct SceneAttachUnavailableError: Error, CustomStringConvertible {
  var description: String {
    "Scene attach is not supported on this platform: instance discovery and "
      + "attachment need the POSIX-only attach subsystem (PTY + Unix sockets)."
  }
}

public enum TerminalRunnerError: Error, Equatable, Sendable, CustomStringConvertible {
  case webHostNotLinked
  /// The local keyboard inspector has no safe interactive input or output terminal.
  case keyboardInspectorRequiresTTY

  public var description: String {
    switch self {
    case .keyboardInspectorRequiresTTY:
      return "--inspect-keyboard requires interactive terminal input and output."
    case .webHostNotLinked:
      return "--web requires the web host, but this executable did not install it. "
        + "Link the SwiftTUI" + "WebHostCLI product and call "
        + "SwiftTUILauncher.installWebHost() before SwiftTUILauncher.run(...), or remove --web."
    }
  }
}

private struct CompanionLaunchError: Error, CustomStringConvertible {
  var underlying: String
  var description: String {
    "Unable to start the loopback browser accessibility companion: \(underlying) "
      + "Retry with --companion-port 0, or explicitly choose --companion off for terminal-only operation."
  }
}
