public import SwiftTUIArguments
import SwiftTUIPlatformIO
public import SwiftTUIRuntime
import SwiftTUITerminalCLI

#if os(macOS) || os(iOS) || os(Linux) || os(Android) || os(Windows)
  import SwiftTUIWebHostCLI
#endif

// The entry point of an app that imports `SwiftTUI`.
//
// No other module declares a `main()` or a launching `run()` on `App`. An app
// that imports `SwiftTUI` gets its entry point from `@main`. An app on one host
// product (`SwiftTUICLI`, `SwiftTUIWebHostCLI`, `SwiftTUIWASI`) calls that
// product's runner instead. A second declaration in a host product would be as
// good a match as this one, and an app that imports both modules would not
// compile. `Scripts/check_entry_point_consumers.sh` builds such apps.

extension App {
  /// Launches an app that declares no command-line arguments of its own.
  ///
  /// Mark the app with `@main` to use it. The launch reads the framework's
  /// options, such as `--web` and `--no-color`, and the runner's verbs:
  /// `run`, `instances`, `scenes` and `attach`.
  ///
  /// An app that declares arguments or subcommands, or that offers the
  /// `completions` subcommand, also conforms to `SwiftTUICommand`. `@main` then
  /// parses the command line into the app before it launches.
  public static func main() async {
    installWebLaunch()
    let app = Self.init()
    #if DEBUG
      failIfArgumentsWereNotParsed(in: app)
    #endif
    do {
      try await SwiftTUILauncher.run(app)
    } catch {
      SwiftTUILauncher.exit(withError: error)
    }
  }
}

extension App where Self: SwiftTUICommand {
  /// Parses the command line, then launches the app or runs the subcommand
  /// that the arguments name.
  ///
  /// Mark the app with `@main` to use it.
  public static func main() async {
    installWebLaunch()
    var dispatchedCommandType: (any ParsableCommand.Type)?
    do {
      try await runParsedCommand(
        parseSwiftTUIRootCommand(), dispatchedCommandType: &dispatchedCommandType)
    } catch {
      exitAttributingDispatchedSubcommand(
        error,
        dispatchedCommandType: dispatchedCommandType,
        root: Self.self
      )
    }
  }

  /// Reports a launch through the synchronous `main()`, which never starts the
  /// runtime.
  ///
  /// swift-argument-parser also declares a synchronous `main()`, on
  /// `ParsableCommand`. A top-level `MyApp.main()`, which is how SwiftUI's
  /// synchronous `App.main()` is called, would select that overload, and so
  /// would `await MyApp.main()`. In a debug build the overload stops with a
  /// message about an availability annotation. In a release build it parses the
  /// app as the root command and prints the usage screen.
  ///
  /// This overload is more specialized, so a top-level call selects it and
  /// fails with one clear message in both configurations. `@main` cannot select
  /// it: a `() -> Never` function is not a valid entry point. An app that does
  /// not conform to `SwiftTUICommand` needs no such overload. Its only `main()`
  /// is asynchronous, so `await MyApp.main()` launches it and the compiler
  /// rejects the call without `await`.
  public static func main() -> Never {
    failSynchronousLaunch(commandType: self)
  }

  /// Launches the app with the configuration that its parsed options and the
  /// environment resolve to.
  ///
  /// `main()` calls this after it parses the command line. A root command that
  /// registers the app as a subcommand calls it too. Implement it to do other
  /// work for some arguments, and call `SwiftTUILauncher.run(_:configuration:)`
  /// to launch. `main()` has installed the web host by then; a root command
  /// that is not the app calls `SwiftTUILauncher.installWebHost()` first.
  @MainActor public func run() async throws {
    installWebLaunch()
    try await SwiftTUILauncher.run(self, configuration: runtimeConfiguration())
  }

  /// Runs the parsed command.
  ///
  /// Reports a dispatched subcommand through `dispatchedCommandType` *before*
  /// running it, not as a return value, so the caller's `catch` can attribute
  /// an error thrown by `run()` to the command that threw it.
  @MainActor
  package static func runParsedCommand(
    _ command: sending any ParsableCommand,
    dispatchedCommandType: inout (any ParsableCommand.Type)?
  ) async throws {
    if let script = completionScript(forParsedCommand: command) {
      writeToStandardOutput(script)
      return
    }
    if let installedPath = try installCompletionScript(forParsedCommand: command) {
      writeToStandardOutput("Installed completion script at \(installedPath)\n")
      return
    }
    // Anything but the root app is a verb that the hook claimed, or
    // swift-argument-parser's own help command. A failure from its `run()` is
    // rendered with that command's usage, not the app's.
    if !(command is Self) {
      dispatchedCommandType = type(of: command)
    }
    try await runDispatchedRootSubcommand(command)
  }
}

/// Wires the web arm into the portable launcher before anything can launch:
/// explicit and testable, never a module-load side effect. On platforms without
/// the web host the launcher has no web arm, and `--web` fails with the clear
/// not-linked diagnostic.
private func installWebLaunch() {
  #if os(macOS) || os(iOS) || os(Linux) || os(Android) || os(Windows)
    SwiftTUILauncher.installWebHost()
  #endif
}

/// Writes UTF-8 text to standard output without Foundation, keeping the
/// batteries-included layer free of `import Foundation`. Routed through the
/// SwiftTUIPlatformIO facade (Stage 5.4 of the Windows plan) so this layer
/// carries no libc import ladder of its own.
private func writeToStandardOutput(_ text: String) {
  let standardOutputFileDescriptor: Int32 = 1
  var text = text
  text.withUTF8 { buffer in
    guard let base = buffer.baseAddress, buffer.count > 0 else {
      return
    }
    _ = unsafe sceneWrite(standardOutputFileDescriptor, base, buffer.count)
  }
}
