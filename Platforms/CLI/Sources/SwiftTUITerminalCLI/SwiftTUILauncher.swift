internal import ArgumentParser
public import SwiftTUIArguments
import SwiftTUIRuntime
import Synchronization

/// The installed web-launch arm, when one is linked.
///
/// The launcher routes `--web` here without naming the web-host module: the
/// umbrella (or any host that links the web CLI) installs the runner
/// explicitly at launch — never via module-load side effects, which Swift
/// does not guarantee for a module nothing references. Absent an
/// installation, `--web` fails with the clear not-linked diagnostic.
package enum SwiftTUILaunchRegistry {
  package typealias WebRunner =
    @MainActor @Sendable (any SwiftTUIRuntime.App, RuntimeConfiguration) async throws -> Void

  package typealias CompanionRunner =
    @MainActor @Sendable ([SharedSceneEndpoint], RuntimeConfiguration) async throws ->
    SharedSceneCompanionSession
  private static let companionStorage = Mutex<CompanionRunner?>(nil)
  package static func installCompanionRunner(_ runner: @escaping CompanionRunner) {
    companionStorage.withLock { $0 = runner }
  }
  package static var companionRunner: CompanionRunner? { companionStorage.withLock { $0 } }

  private static let storage = Mutex<WebRunner?>(nil)

  package static func installWebRunner(_ runner: @escaping WebRunner) {
    storage.withLock { $0 = runner }
  }

  package static var webRunner: WebRunner? {
    storage.withLock { $0 }
  }

  /// Test seam: clears an installed runner so routing tests leave no
  /// process-global state behind.
  package static func resetWebRunnerForTesting() {
    storage.withLock { $0 = nil }
    companionStorage.withLock { $0 = nil }
  }
}

/// Routes a SwiftTUI app between terminal-native launch and, when a web
/// runner is installed, the localhost web host.
///
/// This is the platform-neutral launch router (Stage 5.2 of the Windows
/// plan): it lives with the portable terminal half so `import SwiftTUI` +
/// `@main` composes identically on every platform, and only *names* the web
/// arm through the internal `SwiftTUILaunchRegistry`. The combined
/// product adds the step that installs the web host, `installWebHost()`.
///
/// `SwiftTUI`'s `App.main()` calls this launcher. ``TerminalRunner`` runs an
/// app on a terminal, and `WebHostRunner` serves one to a browser.
public enum SwiftTUILauncher {
  /// Constructs an app on the main actor and launches it using parsed CLI options.
  ///
  /// The launch is the whole program: see ``run(_:)-(A)``.
  @MainActor
  public static func run<A: App>(_ appType: A.Type) async {
    await run(appType.init())
  }

  /// Constructs an app on the main actor and launches it with explicit configuration.
  @MainActor
  public static func run<A: App>(
    _ appType: A.Type,
    configuration: RuntimeConfiguration
  ) async throws {
    try await run(appType.init(), configuration: configuration)
  }

  /// Parses CLI options and launches an app through terminal or web mode.
  ///
  /// The launch is the whole program. It prints the help, the completion script
  /// or an error, and ends the process with the code that belongs to it: 0 for
  /// help, 64 for a wrong command line, and 1 for an error of the launch. To
  /// handle an error yourself, call ``run(_:configuration:)``.
  @MainActor
  public static func run<A: App>(_ app: A) async {
    do {
      try await launch(app)
    } catch {
      // recovery-ok: the process prints the error and ends with its code.
      OptionsOnlyCommand.exit(withError: error)
    }
  }

  @MainActor
  private static func launch<A: App>(_ app: A) async throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    let (options, verb) = try parseLaunch(arguments)
    var configuration = options.runtimeConfiguration()
    if let verb {
      configuration.web = nil
      try await TerminalRunner.launch(app, configuration: configuration, verb: verb)
      return
    }
    try await run(app, configuration: configuration)
  }

  static func parseLaunch(_ arguments: [String]) throws -> (SwiftTUIOptions, RunnerVerb?) {
    // Let ArgumentParser consume each framework option with its value.
    // For example, the scene name in `--web --scene instances` is not a verb.
    let parsed = try LaunchArguments.parse(arguments)
    if parsed.remaining.isEmpty { return (parsed.options, nil) }
    guard RunnerCLI.isInvocation(parsed.remaining) else {
      // Keep the program's own usage and diagnostics for stray arguments.
      return (try OptionsOnlyCommand.parse(arguments).options, nil)
    }
    let verb = try RunnerVerb(parsed: RunnerCLI.parseAsRoot(parsed.remaining))
    return (parsed.options, verb)
  }

  /// Launches an app through terminal or web mode with explicit configuration.
  @MainActor
  public static func run<A: App>(
    _ app: A,
    configuration: RuntimeConfiguration
  ) async throws {
    guard let webRunner = SwiftTUILaunchRegistry.webRunner else {
      // No web arm installed: TerminalRunner itself rejects `--web` with the
      // clear not-linked diagnostic, so the ordinary launch path stays the
      // single owner of that error.
      try await TerminalRunner.run(app, configuration: configuration)
      return
    }
    try await run(
      app,
      configuration: configuration,
      webRunner: { app, configuration in
        try await webRunner(app, configuration)
      },
      terminalRunner: TerminalRunner.run
    )
  }

  @MainActor
  package static func run<A: App>(
    _ app: A,
    configuration: RuntimeConfiguration,
    webRunner: @MainActor (A, RuntimeConfiguration) async throws -> Void,
    terminalRunner: @MainActor (A, RuntimeConfiguration) async throws -> Void
  ) async throws {
    if configuration.web != nil && !configuration.inspectKeyboard {
      try await webRunner(app, configuration)
      return
    }

    try await terminalRunner(app, configuration)
  }

  package static func runtimeConfiguration(
    arguments: [String],
    environment: [String: String],
    isStdoutTTY: Bool
  ) throws -> RuntimeConfiguration {
    try SwiftTUIOptions.parse(arguments)
      .runtimeConfiguration(environment: environment, isStdoutTTY: isStdoutTTY)
  }
}

/// Only the bare launcher shares an argument list with the terminal runner.
/// The runner validates all remaining arguments, including its selectors.
private struct LaunchArguments: ParsableCommand {
  static var configuration: CommandConfiguration { OptionsOnlyCommand.configuration }
  @OptionGroup var options: SwiftTUIOptions
  @Argument(parsing: .allUnrecognized, help: .hidden) var remaining: [String] = []
}

/// The command line of an app that declares none of its own: the framework's
/// options, under the name of the running program.
///
/// `SwiftTUIOptions.parse` reads the same options, but its help, its usage line
/// and its generated completion script call the program `swift_tui`.
private struct OptionsOnlyCommand: ParsableCommand {
  static var configuration: CommandConfiguration {
    let path = CommandLine.arguments.first ?? ""
    var name = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init)
    if let program = name, program.hasSuffix(".exe") {
      name = String(program.dropLast(4))
    }
    return CommandConfiguration(commandName: name)
  }

  @OptionGroup var options: SwiftTUIOptions
}
