public import ArgumentParser
public import SwiftTUIRuntime

#if os(Linux)
  public import FoundationEssentials
#else
  public import Foundation
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(WASILibc)
  import WASILibc
#elseif canImport(ucrt)
  import CRT
#endif

/// Whether stdout is a terminal, spelled per platform: `_isatty` is the
/// non-deprecated CRT name on Windows (the bare POSIX alias warns C4996).
/// Public because it serves as the `isStdoutTTY` default argument on the
/// public `runtimeConfiguration(environment:isStdoutTTY:)` overloads.
public func standardOutputIsATTY() -> Bool {
  #if os(Windows)
    _isatty(STDOUT_FILENO) != 0
  #else
    isatty(STDOUT_FILENO) != 0
  #endif
}

/// A SwiftTUI command with framework-managed argument parsing.
///
/// Conformers gain:
///
/// - Automatic parsing of `CommandLine.arguments` against `SwiftTUIOptions` and each declared `@Option`, `@Flag`, or `@Argument`.
/// - Environment-variable support through `SwiftTUIOptions.runtimeConfiguration(...)`.
/// - A separate SWIFTTUI OPTIONS section in `--help`.
/// - Helpers that generate completion scripts.
///
/// Conformers must declare a stored `swiftTUIOptions` property:
///
/// ```swift
/// @main
/// struct MyApp: App, SwiftTUICommand {
///   @OptionGroup public var swiftTUIOptions: SwiftTUIOptions
///   @Option public var widgets: Int = 10
///   var body: some Scene { WindowGroup { ContentView() } }
/// }
/// ```
///
/// This protocol adds argument parsing and runtime-configuration resolution to `App`.
/// A command owns its positional arguments, including `instances`, `scenes`, and `attach`.
/// To expose the built-in runner verbs from a custom entry point, explicitly route their
/// invocations to the bare `SwiftTUILauncher.run(_:)` before parsing app arguments.
///
/// The `SwiftTUI` module supplies the launch: `main()` for `@main`, and the `run()` that
/// starts the app. An app on one host product, such as `SwiftTUICLI`, implements `run()` and
/// calls that product's runner.
///
/// The protocol is nonisolated, like `App`: a conforming app type is not
/// inferred `@MainActor`, so its `body` satisfies `App`'s nonisolated
/// requirement. The launch entry points, `main()` and `run()`, are explicitly
/// `@MainActor`.
public protocol SwiftTUICommand: AsyncParsableCommand {
  /// The framework option group. Conformers must declare:
  /// `@OptionGroup public var swiftTUIOptions: SwiftTUIOptions`.
  var swiftTUIOptions: SwiftTUIOptions { get }

  /// Resolves `swiftTUIOptions` and the environment into the runtime configuration.
  /// Override this method to customize the result.
  /// For example, an override can force `accessible: true` regardless of the flags.
  func runtimeConfiguration(
    environment: [String: String],
    isStdoutTTY: Bool
  ) -> RuntimeConfiguration

  /// Claims a subcommand verb from raw arguments, before this root command's
  /// own positional parsing runs.
  ///
  /// Returns the parsed subcommand to run.
  /// A `nil` result makes this root command parse `arguments`.
  /// **The default implementation returns `nil`**.
  /// Thus, an app that does not implement this method keeps its prior behavior.
  ///
  /// Implement this method when the root command declares an `@Argument` *and* registers subcommands.
  /// The swift-argument-parser library parses the current command arguments before it searches for a verb.
  /// Thus, a leading bare value binds to the root positional argument, and the parser does not descend.
  /// `myapp info x.gif` means "open the file named `info`".
  /// Most apps use this one-line body:
  ///
  /// ```swift
  /// nonisolated static func swiftTUIRootSubcommand(
  ///   forRawArguments arguments: [String]
  /// ) throws -> (any ParsableCommand)? {
  ///   try registeredSubcommand(forRawArguments: arguments)
  /// }
  /// ```
  ///
  /// This method routes a command. It does not register a command.
  /// Both `--help` and the generated completion scripts use ``configuration``.
  /// Thus, its `subcommands` must still list the verbs.
  ///
  /// `completions` is resolved by the framework *before* this is called and
  /// cannot be shadowed, disabled, or forgotten by an implementation.
  nonisolated static func swiftTUIRootSubcommand(
    forRawArguments arguments: [String]
  ) throws -> (any ParsableCommand)?

  /// `Decodable.init(from:)`, restated as an explicitly `nonisolated`
  /// requirement. **Do not implement this by hand.** swift-argument-parser
  /// decodes a command through the compiler-synthesized `init(from:)`, and that
  /// synthesized initializer is the witness here too.
  ///
  /// The restatement exists for concurrency inference. A conforming type that
  /// is itself `@MainActor`, because the app declares it so or its module
  /// defaults to the main actor, is main-actor-isolated. Under the
  /// `InferIsolatedConformances` upcoming feature (part of
  /// `ApproachableConcurrency`, which `swift package init` enables by default
  /// from Swift 6.4) the synthesized `init(from:)` would be inferred
  /// main-actor-isolated, the type's `Decodable` conformance would follow it,
  /// and an isolated conformance cannot satisfy `ParsableArguments`'s
  /// `Self: Decodable` requirement because `ParsableArguments` refines
  /// `SendableMetatype` -- the build fails with "main actor-isolated
  /// conformance of 'MyApp' to 'Decodable' cannot satisfy conformance
  /// requirement for a 'SendableMetatype' type parameter 'Self'"
  /// (swift-tui issue #6). A witness infers `nonisolated` from an explicitly
  /// `nonisolated` requirement it satisfies, so this restatement keeps the
  /// synthesized initializer -- and with it the `Decodable` conformance --
  /// nonisolated, with or without the feature. The same mechanism keeps
  /// `App.init()` nonisolated in `SwiftTUIRuntime`.
  ///
  /// A conformer that does declare its own `init(from:)` must mark it
  /// `nonisolated`: it is the initializer swift-argument-parser already calls
  /// from nonisolated code.
  nonisolated init(from decoder: any Decoder) throws
}

extension SwiftTUICommand {
  /// Fails with a message that says how to launch the app.
  ///
  /// `SwiftTUI` supplies the `run()` that launches an `App`. Without that module
  /// nothing here knows which runner to start, and swift-argument-parser's own
  /// default prints the usage screen as if the command line were at fault.
  public func run() async throws {
    throw MissingLaunchError(commandTypeName: String(describing: Self.self))
  }

  public nonisolated static var configuration: CommandConfiguration {
    CommandConfiguration(subcommands: [CompletionsCommand.self])
  }

  public func runtimeConfiguration(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    isStdoutTTY: Bool = standardOutputIsATTY()
  ) -> RuntimeConfiguration {
    swiftTUIOptions.runtimeConfiguration(environment: environment, isStdoutTTY: isStdoutTTY)
  }

  public nonisolated static func completionScript(
    forParsedCommand command: any ParsableCommand
  ) -> String? {
    guard let printCommand = command as? CompletionsCommand.Print else {
      return nil
    }
    return completionScript(for: printCommand.shell.completionShell)
  }

  /// Installs the completion script for an `install` subcommand and returns the
  /// destination file path, or `nil` when `command` is not an install request.
  ///
  /// Returns a plain path string (not a `URL`) so the batteries-included
  /// `SwiftTUI` layer can consume it without importing Foundation.
  public nonisolated static func installCompletionScript(
    forParsedCommand command: any ParsableCommand
  ) throws -> String? {
    guard let installCommand = command as? CompletionsCommand.Install else {
      return nil
    }
    let script = completionScript(for: installCommand.shell.completionShell)
    return try installCommand.install(script: script, commandName: _commandName).path
  }

  public nonisolated static func completionCommand(
    forRawArguments arguments: [String]
  ) throws -> (any ParsableCommand)? {
    guard arguments.first == CompletionsCommand.configuration.commandName else {
      return nil
    }
    return try CompletionsCommand.parseAsRoot(Array(arguments.dropFirst()))
  }

  public nonisolated static func parseSwiftTUIRootCommand(
    arguments: [String] = Array(CommandLine.arguments.dropFirst())
  ) throws -> any ParsableCommand {
    if let completionsCommand = try completionCommand(forRawArguments: arguments) {
      return completionsCommand
    }

    // Resolved after `completions` so a conformer's hook can never shadow it,
    // and before `parseAsRoot` so a claimed verb is not first swallowed by the
    // root's own positional.
    if let subcommand = try swiftTUIRootSubcommand(forRawArguments: arguments) {
      return subcommand
    }

    return try parseAsRoot(arguments)
  }
}

/// The failure of a command that was parsed and has nothing to launch it.
package struct MissingLaunchError: Error, CustomStringConvertible {
  package var commandTypeName: String

  package var description: String {
    """
    `\(commandTypeName)` has no `run()` that launches it. `SwiftTUI` supplies one to an app \
    whose file imports it. An app on one host product calls that product's runner:

        mutating func run() async throws {
          try await TerminalRunner.run(self, configuration: runtimeConfiguration())
        }
    """
  }
}

/// The synchronous-launch diagnostic text for a command type named `name`.
///
/// Factored out of `failSynchronousLaunch(commandType:)` so the wording can be
/// asserted by a unit test without terminating the test process.
package func synchronousLaunchDiagnosticMessage(commandTypeName name: String) -> String {
  """
  SwiftTUI: `\(name)` was launched through the synchronous `main()` entry \
  point, so the runtime never started.

  SwiftTUI apps are asynchronous -- `App.main()` is `async`. A bare \
  `\(name).main()` call, or `await \(name).main()`, resolves to \
  swift-argument-parser's synchronous `ParsableCommand.main()` overload \
  instead of the async entry point, and that overload does not start the \
  runtime.

  Launch the app with `@main` and remove any explicit `main()` call:

      @main
      struct \(name): App, SwiftTUICommand {
        @OptionGroup var swiftTUIOptions: SwiftTUIOptions
        var body: some Scene { /* ... */ }
      }

  """
}

/// Writes the synchronous-launch diagnostic to standard error and exits.
///
/// Called by the `static func main() -> Never` overload beside the async
/// `main()` in the `SwiftTUI` module. Kept free of `ArgumentParser`'s own
/// (`#if DEBUG`-only) configuration-failure path so the message is identical and
/// present in DEBUG and release builds alike.
package func failSynchronousLaunch(commandType: Any.Type) -> Never {
  failLaunch(
    withMessage: synchronousLaunchDiagnosticMessage(
      commandTypeName: String(describing: commandType)
    )
  )
}

/// Writes a launch diagnostic to standard error and exits with a failure.
func failLaunch(withMessage message: String) -> Never {
  writeToStandardError(message)
  #if canImport(Darwin)
    Darwin.exit(EXIT_FAILURE)
  #elseif canImport(Glibc)
    Glibc.exit(EXIT_FAILURE)
  #elseif canImport(WASILibc)
    WASILibc.exit(EXIT_FAILURE)
  #else
    exit(EXIT_FAILURE)
  #endif
}

private func writeToStandardError(_ text: String) {
  var text = text
  text.withUTF8 { buffer in
    guard let base = buffer.baseAddress, buffer.count > 0 else {
      return
    }
    #if canImport(ucrt)
      _ = unsafe _write(STDERR_FILENO, base, UInt32(buffer.count))
    #else
      _ = unsafe write(STDERR_FILENO, base, buffer.count)
    #endif
  }
}
