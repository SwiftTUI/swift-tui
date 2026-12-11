public import SwiftTUIRuntime
import SwiftTUITerminalCLI
import SwiftTUIWebHost

/// Installs the web-launch arm into the portable launcher's registry.
///
/// Called explicitly at launch by every entry that links this module (the
/// umbrella's `App.main()` and the facade entries below) — never via
/// module-load side effects, which Swift does not guarantee. Idempotent:
/// installing again replaces the arm with an identical one.
package func installWebHostRunner() {
  SwiftTUILaunchRegistry.installCompanionRunner { endpoints, configuration in
    try await WebHostCompanion.start(endpoints: endpoints, configuration: configuration)
  }
  SwiftTUILaunchRegistry.installWebRunner { app, configuration in
    try await WebHostRunner.run(app, configuration: configuration)
  }
}

/// Routes a SwiftTUI app between terminal-native and localhost WebHost launch.
///
/// Installs the web backend before delegating to `SwiftTUILauncher`.
/// An app that imports `SwiftTUIWebHostCLI` without `SwiftTUI` calls this from
/// a `main` of its own. Calling the portable launcher directly requires a
/// backend that this type or `SwiftTUI`'s `App.main()` has already installed.
public enum WebHostCLIRunner {
  /// Constructs an app on the main actor and launches it using parsed CLI options.
  @MainActor
  public static func run<A: App>(_ appType: A.Type) async throws {
    installWebHostRunner()
    try await SwiftTUILauncher.run(appType)
  }

  /// Constructs an app on the main actor and launches it with explicit configuration.
  @MainActor
  public static func run<A: App>(
    _ appType: A.Type,
    configuration: RuntimeConfiguration
  ) async throws {
    installWebHostRunner()
    try await SwiftTUILauncher.run(appType, configuration: configuration)
  }

  /// Parses CLI options and launches an app through terminal or WebHost mode.
  @MainActor
  public static func run<A: App>(_ app: A) async throws {
    installWebHostRunner()
    try await SwiftTUILauncher.run(app)
  }

  /// Launches an app through terminal or WebHost mode with explicit configuration.
  @MainActor
  public static func run<A: App>(
    _ app: A,
    configuration: RuntimeConfiguration
  ) async throws {
    installWebHostRunner()
    try await SwiftTUILauncher.run(app, configuration: configuration)
  }

  @MainActor
  package static func run<A: App>(
    _ app: A,
    configuration: RuntimeConfiguration,
    webRunner: @MainActor (A, RuntimeConfiguration) async throws -> Void,
    terminalRunner: @MainActor (A, RuntimeConfiguration) async throws -> Void
  ) async throws {
    try await SwiftTUILauncher.run(
      app,
      configuration: configuration,
      webRunner: webRunner,
      terminalRunner: terminalRunner
    )
  }

  package static func runtimeConfiguration(
    arguments: [String],
    environment: [String: String],
    isStdoutTTY: Bool
  ) throws -> RuntimeConfiguration {
    try SwiftTUILauncher.runtimeConfiguration(
      arguments: arguments,
      environment: environment,
      isStdoutTTY: isStdoutTTY
    )
  }
}
