public import SwiftTUITerminalCLI
import SwiftTUIWebHost

extension SwiftTUILauncher {
  /// Installs the web host, so that the launcher can serve an app to a browser.
  ///
  /// `App.main()` in `SwiftTUI` calls this. An app that imports
  /// `SwiftTUIWebHostCLI` without `SwiftTUI` calls it before it launches:
  ///
  /// ```swift
  /// @main
  /// struct MyApp: App {
  ///   var body: some Scene { WindowGroup { ContentView() } }
  ///   static func main() async throws {
  ///     SwiftTUILauncher.installWebHost()
  ///     try await SwiftTUILauncher.run(Self.self)
  ///   }
  /// }
  /// ```
  ///
  /// Without this step the launcher starts the app in the terminal only, and
  /// `--web` fails with ``TerminalRunnerError/webHostNotLinked``. Linking the
  /// product is not enough: Swift does not promise to run code when it loads a
  /// module. Calling this again has no further effect.
  public static func installWebHost() {
    SwiftTUILaunchRegistry.installCompanionRunner { endpoints, configuration in
      try await WebHostCompanion.start(endpoints: endpoints, configuration: configuration)
    }
    SwiftTUILaunchRegistry.installWebRunner { app, configuration in
      try await WebHostRunner.run(app, configuration: configuration)
    }
  }
}
