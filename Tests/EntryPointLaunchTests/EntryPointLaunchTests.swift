// Excluded from Windows builds (Windows plan, Stage 6 item 3): exercises a
// POSIX-only subsystem whose modules build empty (or not at all) on Windows.
#if !os(Windows)

  import CEntryPointImageLocator
  import Foundation
  import SwiftTUIArguments
  import SwiftTUICore
  import SwiftTUIPTYPrimitives
  import Testing

  // Signal constants (`SIGKILL`) come from the platform C library; `dladdr` is
  // reached through `CEntryPointImageLocator` because `Glibc` does not surface it.
  #if canImport(Darwin)
    import Darwin
  #elseif canImport(Glibc)
    import Glibc
  #endif

  /// End-to-end regression coverage for the app-launch entry point.
  ///
  /// These tests exist because the synchronous-`main()` trap is invisible to a
  /// "builds + unit tests pass" gate: it lives purely in `main()` overload
  /// resolution. The only way to catch it is to *run a built executable* and
  /// observe what it does. Each fixture is a tiny executable target
  /// (`Tests/EntryPointLaunchFixtures/*`) that the test launches under a PTY via
  /// `ChildProcessPty`.
  ///
  /// Coverage:
  ///   - `@main` (the supported form) starts the runtime and renders a frame.
  ///   - a bare `MyApp.main()` selects the SwiftTUI `main() -> Never` diagnostic
  ///     shim (not swift-argument-parser's synchronous `ParsableCommand.main()`),
  ///     prints an accurate message, and exits non-zero — for the batteries-
  ///     included `SwiftTUI.App`, the `SwiftTUICLI`, and the `SwiftTUIWebHostCLI`
  ///     launch layers.
  ///
  /// The fixtures are run in whichever configuration the test bundle was built
  /// in, so the repo gate (DEBUG) exercises this suite directly. The fix is
  /// `main()` overload resolution — a compile-time decision independent of the
  /// optimization level — so DEBUG and release are equivalent by construction.
  ///
  /// The fixture executables are NOT dependencies of this test target: an
  /// executable dependency links its `main` into the package test runner, and
  /// under `-c release` a fixture's entry point wins the runner binary's
  /// `_main`, hijacking every `swift test -c release` invocation (the release
  /// soundness lane's discovery, F05). The gate builds the fixtures explicitly
  /// before running this suite; running it standalone requires
  /// `swift build --target EntryPointFixture…` first (the locator error names
  /// the missing binary).
  @Suite("EntryPointLaunch", .serialized)
  struct EntryPointLaunchTests {
    /// A marker rendered by the `@main` fixture's single `Text` view. Its
    /// appearance in the PTY output proves the runtime actually started.
    static let frameMarker = "ENTRYPOINTOK"

    @Test("@main launches the runtime and renders a frame")
    func atMainLaunchesRuntimeAndRendersFrame() async throws {
      let result = try await runFixture(
        "EntryPointFixtureAtMain",
        stoppingAt: Self.frameMarker,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains(Self.frameMarker),
        "expected a rendered frame; got:\n\(result.output)"
      )
      // The supported path must never surface either failure message.
      #expect(!result.output.contains("availability annotation"))
      #expect(!result.output.contains("synchronous `main()`"))
    }

    @Test(
      "a bare MyApp.main() prints the SwiftTUI diagnostic and exits non-zero",
      arguments: [
        "EntryPointFixtureBare",
        "EntryPointFixtureCLIBare",
        "EntryPointFixtureWebHostCLIBare",
      ]
    )
    func bareMainProducesDiagnostic(fixture: String) async throws {
      let result = try await runFixture(fixture, stoppingAt: nil, watchdog: .seconds(20))

      // The SwiftTUI diagnostic, not swift-argument-parser's misleading message.
      #expect(
        result.output.contains("was launched through the synchronous `main()`"),
        "expected the SwiftTUI synchronous-launch diagnostic; got:\n\(result.output)"
      )
      #expect(result.output.contains("@main"))
      // The diagnostic names the offending command type.
      #expect(result.output.contains(fixture))
      // It must NOT be swift-argument-parser's DEBUG-only availability message.
      #expect(!result.output.contains("availability annotation"))
      // The runtime never started; the marker must be absent.
      #expect(!result.output.contains(Self.frameMarker))

      // Loud failure: a non-zero exit, identical in DEBUG and release.
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code != 0)
    }

    @Test("bare launcher routes runner selectors before general options")
    func bareRunnerSelectors() async throws {
      let result = try await runFixture(
        "EntryPointFixtureAtMain", arguments: ["scenes", "--pid", "2147483647"],
        stoppingAt: nil, watchdog: .seconds(20))
      #expect(!result.output.contains(Self.frameMarker))
      #expect(!result.output.contains("Unknown option"))
      #expect(!result.output.contains("unknownOption"))
      #expect(result.output.contains("noRunningInstances"), "\(result.output)")
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal lookup failure, got \(result.exit)")
        return
      }
      #expect(code != 0)
    }

    @Test("bare launcher rejects conflicting selectors without starting the runtime")
    func bareRunnerRejectsConflictingSelectors() async throws {
      let result = try await runFixture(
        "EntryPointFixtureAtMain",
        arguments: ["scenes", "--pid", "1", "--instance", "contract"],
        stoppingAt: nil, watchdog: .seconds(20))
      #expect(result.output.contains("alternative selectors"))
      #expect(!result.output.contains(Self.frameMarker))
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal usage failure, got \(result.exit)")
        return
      }
      #expect(code != 0)
    }

    // MARK: - Verb dispatch
    //
    // A root command that declares an `@Argument` shadows its own subcommands,
    // because swift-argument-parser parses the current command's arguments before
    // it looks for a verb. `swiftTUIRootSubcommand(forRawArguments:)` claims the
    // verb from raw argv first. Which command runs, and which command's usage a
    // failure is attributed to, are both decided inside `App.main()` — invisible
    // to a unit test, because the deciding code paths end in `exit`.

    @Test("T-20 a claimed verb runs instead of the runtime")
    func claimedVerbRunsInsteadOfRuntime() async throws {
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatch",
        arguments: ["probe", "ok"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("PROBEOK ok"),
        "expected the verb's output; got:\n\(result.output)"
      )
      // The runtime must not have started.
      #expect(!result.output.contains(Self.frameMarker))
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code == 0)
    }

    @Test(
      "T-21 unclaimed positional values launch the runtime",
      arguments: [["some.gif"], ["instances"], ["scenes"], ["attach", "x"]])
    func nonVerbValueStillLaunchesRuntime(arguments: [String]) async throws {
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatch",
        arguments: arguments,
        stoppingAt: Self.frameMarker,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("ENTRYPOINTOK " + arguments.joined(separator: " ")),
        "expected a rendered frame carrying the path; got:\n\(result.output)"
      )
      #expect(!result.output.contains("PROBEOK"))
    }

    @Test("T-22 a terminator pushes a verb name back to the positional")
    func terminatorPushesVerbNameToPositional() async throws {
      // The documented escape for naming a file after a verb. `--` is disqualified
      // from matching, so the root parses `probe` as its positional value.
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatch",
        arguments: ["--", "probe"],
        stoppingAt: Self.frameMarker,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("ENTRYPOINTOK probe"),
        "expected the verb name rendered as the path; got:\n\(result.output)"
      )
      #expect(!result.output.contains("PROBEOK"))
    }

    @Test("T-23 a claimed verb's --help prints the verb's help and exits cleanly")
    func claimedVerbHelpPrintsVerbHelp() async throws {
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatch",
        arguments: ["probe", "--help"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("USAGE: probe"),
        "expected the verb's help; got:\n\(result.output)"
      )
      #expect(!result.output.contains("verbdispatch"))
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code == 0)
    }

    @Test("T-24 a claimed verb missing its argument prints the verb's usage")
    func claimedVerbMissingArgumentPrintsVerbUsage() async throws {
      // The `ParserError.noArguments` case: the verb is invoked with nothing
      // after it, so the parse fails before any instance of it exists, and
      // swift-argument-parser renders help for whichever type is handed to
      // `exit(withError:)` rather than for the stack on the error. Without the
      // dispatched-verb attribution this prints the *root's* usage under the
      // verb's error message.
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatch",
        arguments: ["probe"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("USAGE: probe"),
        "expected the verb's usage; got:\n\(result.output)"
      )
      #expect(
        !result.output.contains("verbdispatch"),
        "usage was attributed to the root command; got:\n\(result.output)"
      )
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code != 0)
    }

    @Test("T-25 a ValidationError from a claimed verb is attributed to the verb")
    func validationErrorFromClaimedVerbIsAttributedToVerb() async throws {
      // A `ValidationError` thrown from a dispatched `run()` carries no command
      // stack, so it is rendered through whichever type `exit(withError:)`
      // receives. This is the row that fails if the launch layers stop routing
      // through the dispatched command's dynamic type.
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatch",
        arguments: ["probe", "ok", "--fail-validation"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("probe rejected the input"),
        "expected the validation message; got:\n\(result.output)"
      )
      #expect(
        result.output.contains("Usage: probe"),
        "expected usage attributed to the verb; got:\n\(result.output)"
      )
      #expect(
        !result.output.contains("verbdispatch"),
        "usage was attributed to the root command; got:\n\(result.output)"
      )
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code != 0)
    }

    @Test(
      "T-26 completions works with either option-storage shape",
      arguments: ["EntryPointFixtureVerbDispatch", "EntryPointFixtureVerbDispatchNoOptions"])
    func completionsStillWorksAlongsideVerbDispatch(fixture: String) async throws {
      // The framework resolves `completions` before the hook, so a consumer's
      // table can never displace it — including for a root whose own positional
      // would otherwise swallow the verb.
      let result = try await runFixture(
        fixture,
        arguments: ["completions", "print", "zsh"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("#compdef"),
        "expected a zsh completion script; got:\n\(result.output)"
      )
      #expect(!result.output.contains(Self.frameMarker))
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code == 0)
    }

    @Test("T-28 the hook is honored without a stored swiftTUIOptions")
    func hookIsHonoredWithoutStoredOptions() async throws {
      // `App.main()` skips `parseSwiftTUIRootCommand` entirely when the conformer
      // declares no stored `swiftTUIOptions`. That branch has to consult the hook
      // itself, or an app on it loses verb dispatch silently.
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatchNoOptions",
        arguments: ["probe", "ok"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("BAREPROBEOK ok"),
        "expected the verb's output; got:\n\(result.output)"
      )
      #expect(!result.output.contains(Self.frameMarker))
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code == 0)
    }

    @Test("T-29 an async claimed verb runs through the parsed-command path")
    func asyncClaimedVerbRunsThroughParsedCommandPath() async throws {
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatch",
        arguments: ["probe-async"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("ASYNCPROBEOK"),
        "expected the async verb's output; got:\n\(result.output)"
      )
      #expect(!result.output.contains("USAGE:"))
      #expect(!result.output.contains(Self.frameMarker))
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code == 0)
    }

    @Test("T-30 an async claimed verb runs through the no-options path")
    func asyncClaimedVerbRunsThroughNoOptionsPath() async throws {
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatchNoOptions",
        arguments: ["probe-async"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("BAREASYNCPROBEOK"),
        "expected the async verb's output; got:\n\(result.output)"
      )
      #expect(!result.output.contains("USAGE:"))
      #expect(!result.output.contains(Self.frameMarker))
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code == 0)
    }

    @Test(
      "an async claimed verb runs through each runner-owned launch tail",
      arguments: AsyncVerbLaunchLayer.allCases
    )
    func asyncClaimedVerbRunsThroughRunnerLaunchTail(
      layer: AsyncVerbLaunchLayer
    ) async throws {
      let result = try await runFixture(
        layer.fixture,
        arguments: ["probe-async"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains(layer.outputMarker),
        "expected \(layer)'s async verb output; got:\n\(result.output)"
      )
      #expect(!result.output.contains("USAGE:"))
      #expect(!result.output.contains(Self.frameMarker))
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal exit, got \(result.exit)")
        return
      }
      #expect(code == 0)
    }

    @Test("the diagnostic message is accurate and framework-specific")
    func diagnosticMessageIsAccurate() {
      let message = synchronousLaunchDiagnosticMessage(commandTypeName: "MyApp")
      #expect(message.contains("MyApp"))
      #expect(message.contains("@main"))
      #expect(message.contains("synchronous `main()`"))
      #expect(message.contains("`App.main()` is `async`"))
      // Explicitly not swift-argument-parser's misleading wording.
      #expect(!message.contains("availability annotation"))
    }

    // MARK: - Harness

    private struct FixtureRun {
      var output: String
      var exit: ChildProcessPty.ExitStatus
    }

    /// Launches a fixture executable under a PTY and collects its combined
    /// stdout/stderr.
    ///
    /// When `marker` is set, reading stops as soon as it appears (and the child
    /// is terminated). A watchdog sends `SIGTERM` after `watchdog` elapses so a
    /// hung or never-rendering fixture cannot wedge the suite — the forced EOF
    /// ends the read loop deterministically.
    private func runFixture(
      _ name: String,
      arguments: [String] = [],
      stoppingAt marker: String?,
      watchdog: Duration
    ) async throws -> FixtureRun {
      let binary = try Self.fixtureExecutableURL(named: name)
      let pty = ChildProcessPty(
        executable: binary.path,
        arguments: arguments,
        environment: Self.fixtureEnvironment(),
        workingDirectory: nil,
        initialSize: CellSize(width: 100, height: 30)
      )
      try await pty.start()

      // SIGKILL, not SIGTERM: the interactive runtime installs handlers and does
      // not reliably exit on SIGTERM, so the bare backstop must be uncatchable.
      // The bare fixtures exit on their own (the diagnostic calls `exit`), so the
      // watchdog only ever fires for the long-lived `@main` fixture.
      let watchdogTask = Task {
        try? await Task.sleep(for: watchdog)
        try? await pty.sendSignal(SIGKILL)
      }
      defer { watchdogTask.cancel() }

      var bytes: [UInt8] = []
      for await chunk in await pty.pair.read() {
        bytes.append(contentsOf: chunk)
        if let marker, String(decoding: bytes, as: UTF8.self).contains(marker) {
          // The frame rendered; stop the running runtime deterministically.
          try? await pty.sendSignal(SIGKILL)
          break
        }
      }
      let status = await pty.waitForExit()
      return FixtureRun(output: String(decoding: bytes, as: UTF8.self), exit: status)
    }

    /// A minimal, deterministic terminal environment for the fixtures.
    private static func fixtureEnvironment() -> [String: String] {
      var environment: [String: String] = ["TERM": "xterm-256color", "LANG": "en_US.UTF-8"]
      if let path = ProcessInfo.processInfo.environment["PATH"] {
        environment["PATH"] = path
      }
      return environment
    }

    /// Resolves a sibling fixture executable in the test bundle's products
    /// directory.
    ///
    /// `Bundle`/`CommandLine` are unreliable here: under SwiftPM's testing
    /// helper they point at the toolchain, not the package `.build` directory.
    /// Instead, `dladdr` on this module's metadata yields the loaded test image
    /// path (inside `.build/<triple>/<config>/…`); we then ascend to the
    /// directory that actually contains the fixture binary. This works for both
    /// the macOS `.xctest` bundle layout and the flat Linux layout, and naturally
    /// follows the DEBUG/release configuration the suite was built in. `dladdr`
    /// is reached through the `CEntryPointImageLocator` C shim because Swift's
    /// `Glibc` overlay does not surface it on Linux.
    private static func fixtureExecutableURL(named name: String) throws -> URL {
      let imagePath = try #require(testImagePath(), "could not resolve the test image path")
      var directory = URL(fileURLWithPath: imagePath).deletingLastPathComponent()
      for _ in 0..<8 {
        let candidate = directory.appendingPathComponent(name)
        if FileManager.default.isExecutableFile(atPath: candidate.path) {
          return candidate
        }
        directory = directory.deletingLastPathComponent()
      }
      throw EntryPointLaunchError.fixtureNotFound(name: name, searchedFrom: imagePath)
    }

    private static func testImagePath() -> String? {
      let address = unsafe unsafeBitCast(ImageAnchor.self, to: UnsafeRawPointer.self)
      guard let name = unsafe swift_tui_image_path_containing(address) else {
        return nil
      }
      return unsafe String(cString: name)
    }
  }

  enum AsyncVerbLaunchLayer: String, CaseIterable, CustomStringConvertible, Sendable {
    case terminal
    case webHost

    var description: String { rawValue }

    var fixture: String {
      switch self {
      case .terminal: "EntryPointFixtureCLIAsyncVerbDispatch"
      case .webHost: "EntryPointFixtureWebHostCLIAsyncVerbDispatch"
      }
    }

    var outputMarker: String {
      switch self {
      case .terminal: "CLIASYNCPROBEOK"
      case .webHost: "WEBHOSTCLIASYNCPROBEOK"
      }
    }
  }

  /// Anchors `dladdr` to this test module's loaded image.
  private final class ImageAnchor {}

  private enum EntryPointLaunchError: Error, CustomStringConvertible {
    case fixtureNotFound(name: String, searchedFrom: String)

    var description: String {
      switch self {
      case .fixtureNotFound(let name, let searchedFrom):
        return "Fixture executable '\(name)' not found ascending from \(searchedFrom)"
      }
    }
  }

#endif
