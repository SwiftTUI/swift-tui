internal import ArgumentParser
public import SwiftTUIArguments
@_spi(Launch) import SwiftTUIRuntime
@_spi(Launch) import SwiftTUITerminalHost

#if os(Linux)
  import FoundationEssentials
#else
  import Foundation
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
    try await TerminalLaunch.launch(
      app, configuration: configuration, verb: .run(instanceName: nil))
  }

  @MainActor
  static func launch<A: App>(
    _ app: A,
    configuration: RuntimeConfiguration,
    arguments: [String]
  ) async throws {
    try await TerminalLaunch.launch(
      app, configuration: configuration, verb: RunnerVerbParser.parse(arguments))
  }

  /// Runs a scene-based app type with explicit runtime configuration.
  @MainActor
  public static func run<A: App>(_ appType: A.Type, configuration: RuntimeConfiguration)
    async throws
  {
    try await run(appType.init(), configuration: configuration)
  }

}
