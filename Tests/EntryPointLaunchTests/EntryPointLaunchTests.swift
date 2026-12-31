// Excluded from Windows builds (Windows plan, Stage 6 item 3): exercises a
// POSIX-only subsystem whose modules build empty (or not at all) on Windows.
#if !os(Windows)

  #if os(macOS)
    import AppKit
  #endif
  import CEntryPointImageLocator
  import Foundation
  import SwiftTUIArguments
  import SwiftTUICore
  import SwiftTUIPTYPrimitives
  @_spi(Testing) import SwiftTUITestSupport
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
  ///   - `@main` (the supported form) starts the runtime and renders a frame,
  ///     and constructs an app without arguments once.
  ///   - a bare `MyApp.main()` on a `SwiftTUICommand` selects the SwiftTUI
  ///     `main() -> Never` diagnostic (not swift-argument-parser's synchronous
  ///     `ParsableCommand.main()`), prints an accurate message, and exits
  ///     non-zero.
  ///
  /// Which of these spellings compile, for which imports, is the subject of
  /// `Scripts/check_entry_point_consumers.sh`.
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

    @Test("@main constructs an app without arguments once")
    func atMainConstructsAppOnce() async throws {
      // The app's `init()` can have side effects, such as opening a file. The
      // launch must not construct an instance that it does not run.
      let result = try await runFixture(
        "EntryPointFixtureAtMain",
        stoppingAt: "\(Self.frameMarker) inits=1",
        watchdog: .seconds(20)
      )
      #expect(
        result.output.contains("\(Self.frameMarker) inits=1"),
        "expected one construction; got:\n\(result.output)"
      )
    }

    @Test(
      "an app stays on the main actor without naming it",
      arguments: [
        ("EntryPointFixtureMainActorIsolation", "ISOLATIONOK"),
        ("EntryPointFixtureMainActorDefault", "DEFAULTISOLATIONOK"),
      ])
    func appRunsOnMainActor(fixture: String, marker: String) async throws {
      // `App` names no isolation; the `@MainActor` entry point supplies it.
      // The first fixture traps when its app, scene or view runs elsewhere.
      let result = try await runFixture(fixture, stoppingAt: marker, watchdog: .seconds(20))
      #expect(result.output.contains(marker), "expected a rendered frame; got:\n\(result.output)")
    }

    @Test("a main-actor app that is also a command launches and parses its arguments")
    func mainActorCommandLaunches() async throws {
      let fixture = "EntryPointFixtureMainActorCommand"
      let marker = "COMMANDISOLATIONOK label=parsed"
      let launch = try await runFixture(
        fixture, arguments: ["--label", "parsed"], stoppingAt: marker, watchdog: .seconds(20))
      #expect(launch.output.contains(marker), "expected a rendered frame; got:\n\(launch.output)")

      let completions = try await runFixture(
        fixture, arguments: ["completions", "print", "zsh"], stoppingAt: nil,
        watchdog: .seconds(20))
      #expect(completions.output.contains("#compdef"), "\(completions.output)")
    }

    @Test("an app without SwiftTUICommand rejects the completions subcommand")
    func appWithoutCommandRejectsCompletions() async throws {
      let result = try await runFixture(
        "EntryPointFixtureAtMain",
        arguments: ["completions", "print", "zsh"],
        stoppingAt: nil,
        watchdog: .seconds(20)
      )
      #expect(result.output.contains("unexpected arguments"), "\(result.output)")
      // The usage names the program, not the framework's option type.
      #expect(result.output.contains("Usage: EntryPointFixtureAtMain <options>"))
      #expect(!result.output.contains("#compdef"))
      #expect(!result.output.contains(Self.frameMarker))
      guard case .exited(let code) = result.exit else {
        Issue.record("expected a normal usage failure, got \(result.exit)")
        return
      }
      #expect(code != 0)
    }

    @Test("a bare MyApp.main() prints the SwiftTUI diagnostic and exits non-zero")
    func bareMainProducesDiagnostic() async throws {
      let fixture = "EntryPointFixtureBare"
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

    @Test("bare launcher lists instances with a framework flag")
    func bareListsInstances() async throws {
      let result = try await runFixture(
        "EntryPointFixtureAtMain", arguments: ["--no-color", "instances"],
        stoppingAt: nil, watchdog: .seconds(20))
      #expect(!result.output.contains(Self.frameMarker))
      #expect(result.output.contains("No running instances") || result.output.contains("PID "))
      guard case .exited(0) = result.exit else {
        Issue.record("expected a successful listing, got \(result.exit)")
        return
      }
    }

    @Test("bare launcher starts a named instance with a framework flag")
    func bareNamedInstance() async throws {
      let result = try await runFixture(
        "EntryPointFixtureAtMain", arguments: ["--instance", "dev", "--no-color"],
        stoppingAt: Self.frameMarker, watchdog: .seconds(20))
      #expect(result.output.contains(Self.frameMarker), "\(result.output)")
    }

    @Test(
      "bare launcher routes runner selectors with framework options",
      arguments: [
        ["scenes", "--pid", "2147483647"],
        ["scenes", "--pid", "2147483647", "--no-color"],
        ["--no-color", "attach", "missing", "--pid", "2147483647"],
      ])
    func bareRunnerSelectors(arguments: [String]) async throws {
      let result = try await runFixture(
        "EntryPointFixtureAtMain", arguments: arguments,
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
      // receives. This is the row that fails if `App.main()` stops routing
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

    @Test("T-26 completions works alongside verb dispatch")
    func completionsStillWorksAlongsideVerbDispatch() async throws {
      // The framework resolves `completions` before the hook, so a consumer's
      // table can never displace it — including for a root whose own positional
      // would otherwise swallow the verb.
      let result = try await runFixture(
        "EntryPointFixtureVerbDispatch",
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

    // MARK: - An app with a `main` of its own

    private static let runnerFixture = "EntryPointFixtureRunner"

    @Test("a main that calls the runner reads the environment")
    func runnerLaunchReadsTheEnvironment() async throws {
      // A local macOS terminal inherits the desktop preference unless the
      // process overrides it. Hosted runners may start with either setting.
      #if os(macOS)
        let native = await MainActor.run {
          NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
      #else
        let native = false
      #endif
      for (override, expected) in [(nil, native), ("0", false), ("1", true)] {
        let environment = override.map { ["SWIFTTUI_REDUCE_MOTION": $0] } ?? [:]
        let result = try await runFixture(
          Self.runnerFixture, environment: environment,
          stoppingAt: "motion=", watchdog: .seconds(20))
        let marker = "\(Self.frameMarker) motion=\(expected ? "reduced" : "full")"
        #expect(result.output.contains(marker), "\(environment): \(result.output)")
      }
    }

    @Test("a main that calls the runner honors FORCE_COLOR")
    func runnerLaunchHonorsForceColor() async throws {
      // A terminal without color gets none unless the variable asks for it.
      let red = "\u{1b}[91m" + Self.frameMarker
      let plain = try await runFixture(
        Self.runnerFixture, environment: ["TERM": "dumb"], stoppingAt: "motion=",
        watchdog: .seconds(20))
      #expect(plain.output.contains(Self.frameMarker), "\(plain.output)")
      #expect(!plain.output.contains(red), "\(plain.output)")
      let forced = try await runFixture(
        Self.runnerFixture, environment: ["TERM": "dumb", "FORCE_COLOR": "1"],
        stoppingAt: "motion=", watchdog: .seconds(20))
      #expect(forced.output.contains(red), "\(forced.output)")
    }

    @Test("an app calling TerminalRunner owns --no-color and keeps the environment color policy")
    func runnerLeavesNoColorToTheApp() async throws {
      let result = try await runFixture(
        Self.runnerFixture, arguments: ["--no-color"],
        environment: ["TERM": "dumb", "FORCE_COLOR": "1"],
        stoppingAt: "motion=", watchdog: .seconds(20))
      #expect(result.output.contains("\u{1b}[91m" + Self.frameMarker), "\(result.output)")
      #expect(result.output.contains("app-read-flag"), "\(result.output)")
      #expect(!result.output.contains("--no-color"), "\(result.output)")
    }

    @Test("an error that the runner's launch throws is printed, and the exit code is 1")
    func runnerLaunchErrorEndsTheProcess() async throws {
      let result = try await runFixture(
        Self.runnerFixture, environment: ["SWIFTTUI_FIXTURE_COLLIDING_SCENES": "1"],
        watchdog: .seconds(20))
      #expect(result.exit == .exited(code: 1), "\(result.output)")
      #expect(result.output.contains("Error: "), "\(result.output)")
      #expect(result.output.contains("first"), "\(result.output)")
      #expect(!result.output.contains(Self.frameMarker))
    }

    // MARK: - Where runtime issues go
    //
    // The app raises one issue on its first frame. Each test types the exit key
    // once the frame is there, so the teardown and what follows it are in the
    // output too.

    private static let reportsFixture = "EntryPointFixtureReports"
    private static let reportsDirectory = "/tmp/swifttui/\(reportsFixture)"
    private static let issueText = "SwiftTUI runtime warning"

    private static func closingLine(forLogAt path: String) -> String? {
      #if DEBUG
        "SwiftTUI: application code raised 1 runtime issue. See \(path)"
      #else
        nil
      #endif
    }

    @Test(
      "no report reaches the terminal that the app draws on",
      arguments: [[], ["--reader"], ["--debug"]])
    func reportStaysOffTheTerminal(arguments: [String]) async throws {
      try? FileManager.default.removeItem(atPath: Self.reportsDirectory)
      defer { try? FileManager.default.removeItem(atPath: Self.reportsDirectory) }
      let result = try await runFixture(
        Self.reportsFixture, arguments: arguments, typing: "\u{3}", after: Self.frameMarker,
        watchdog: .seconds(20))
      #expect(result.exit == .exited(code: 0))
      #expect(!result.output.contains(Self.issueText), "\(result.output)")

      let log = try Self.onlyLog()
      #expect(log.text.contains(Self.issueText), "\(log.text)")
      #expect(log.text.contains(" from app "), "\(log.text)")
      let info = try FileManager.default.attributesOfItem(atPath: log.path)
      #expect(info[.posixPermissions] as? Int == 0o600)
      if let closingLine = Self.closingLine(forLogAt: log.path) {
        #expect(result.output.components(separatedBy: closingLine).count == 2, "\(result.output)")
      } else {
        #expect(!result.output.contains("runtime issue"), "\(result.output)")
      }
    }

    @Test("a redirected standard error gets the report, and the terminal gets nothing")
    func redirectedStandardErrorGetsTheReport() async throws {
      try? FileManager.default.removeItem(atPath: Self.reportsDirectory)
      let errors = NSTemporaryDirectory() + "entry-point-reports-" + UUID().uuidString
      defer {
        try? FileManager.default.removeItem(atPath: Self.reportsDirectory)
        try? FileManager.default.removeItem(atPath: errors)
      }
      let result = try await runFixture(
        Self.reportsFixture, redirectingStandardErrorTo: errors, typing: "\u{3}",
        after: Self.frameMarker, watchdog: .seconds(20))
      #expect(result.exit == .exited(code: 0))
      #expect(!result.output.contains(Self.issueText), "\(result.output)")
      #expect(!result.output.contains("runtime issue"), "\(result.output)")

      let log = try Self.onlyLog()
      let written = try String(contentsOfFile: errors, encoding: .utf8)
      let closing = Self.closingLine(forLogAt: log.path).map { $0 + "\n" } ?? ""
      #expect(written == log.text + closing)
    }

    @Test("a debug run writes its log at launch, with a header")
    func debugRunBeginsItsLogWithAHeader() async throws {
      let directory = "/tmp/swifttui/EntryPointFixtureAtMain"
      try? FileManager.default.removeItem(atPath: directory)
      defer { try? FileManager.default.removeItem(atPath: directory) }
      let result = try await runFixture(
        "EntryPointFixtureAtMain", arguments: ["--debug"], typing: "\u{3}",
        after: Self.frameMarker, watchdog: .seconds(20))
      #expect(result.exit == .exited(code: 0))
      #expect(!result.output.contains("SwiftTUI"), "\(result.output)")
      let log = try Self.onlyLog(in: directory)
      for part in [
        "binary: EntryPointFixtureAtMain", "process: ", "configuration: ", "terminal: ",
      ] {
        #expect(log.text.contains(part), "no \(part) in:\n\(log.text)")
      }
      let bundle = String(log.path.dropLast(".log".count))
      let manifest = try String(contentsOfFile: bundle + "/manifest.txt", encoding: .utf8)
      #expect(manifest.contains("run-log: \(log.path)"))
    }

    @Test("the issue-trap switch stops the process where the application raises an issue")
    func issueTrapStopsTheProcess() async throws {
      try? FileManager.default.removeItem(atPath: Self.reportsDirectory)
      defer { try? FileManager.default.removeItem(atPath: Self.reportsDirectory) }
      let result = try await runFixture(
        Self.reportsFixture, environment: ["SWIFTTUI_TRACE": "issue-trap"],
        watchdog: .seconds(20))
      guard case .signalled(let signal) = result.exit, signal != SIGKILL else {
        Issue.record("expected a trap, got \(result.exit): \(result.output)")
        return
      }
      let log = try Self.onlyLog()
      #expect(log.text.split(separator: "\n").count == 1, "\(log.text)")
      #expect(log.text.contains(Self.issueText), "\(log.text)")
    }

    @Test("a run without an issue leaves no file")
    func cleanRunLeavesNoFile() async throws {
      let directory = "/tmp/swifttui/EntryPointFixtureAtMain"
      try? FileManager.default.removeItem(atPath: directory)
      let result = try await runFixture(
        "EntryPointFixtureAtMain", typing: "\u{3}", after: Self.frameMarker,
        watchdog: .seconds(20))
      #expect(result.exit == .exited(code: 0))
      // Scene discovery made the directory, and removed its socket.
      #expect(try FileManager.default.contentsOfDirectory(atPath: directory).isEmpty)
      #expect(!result.output.contains("runtime issue"), "\(result.output)")
    }

    @Test("under --web, the address and the reports reach a pipe while the server runs")
    func webHostWritesToPipesAtOnce() async throws {
      try? FileManager.default.removeItem(atPath: Self.reportsDirectory)
      defer { try? FileManager.default.removeItem(atPath: Self.reportsDirectory) }
      let process = Process()
      process.executableURL = try Self.fixtureExecutableURL(named: Self.reportsFixture)
      process.arguments = ["--web", "--port", "0", "--no-open"]
      process.environment = Self.fixtureEnvironment()
      let (output, errors) = (Pipe(), Pipe())
      process.standardOutput = output
      process.standardError = errors
      let chunks = Self.chunks(of: [output, errors])
      try process.run()
      let child = process.processIdentifier
      let watchdogTask = Self.watchdog(after: .seconds(20)) { kill(child, SIGKILL) }
      defer { watchdogTask.cancel() }

      var texts = [Data(), Data()]
      for await (index, chunk) in chunks {
        texts[index].append(chunk)
        let (banner, report) = (String(decoding: texts[0], as: UTF8.self), texts[1])
        if banner.contains("listening at http://127.0.0.1:"),
          String(decoding: report, as: UTF8.self).contains(Self.issueText)
        {
          break
        }
      }
      kill(child, SIGKILL)
      process.waitUntilExit()
      let (banner, report) = (
        String(decoding: texts[0], as: UTF8.self), String(decoding: texts[1], as: UTF8.self)
      )
      #expect(banner.contains("SwiftTUI WebHost listening at http://127.0.0.1:"), "\(banner)")
      #expect(!banner.contains(Self.issueText), "\(banner)")
      #expect(report == (try Self.onlyLog().text))
    }

    /// What arrives on `pipes`, each chunk with the index of its pipe. The
    /// stream ends when one of them does.
    private static func chunks(of pipes: [Pipe]) -> AsyncStream<(Int, Data)> {
      AsyncStream { continuation in
        for (index, pipe) in pipes.enumerated() {
          pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
              handle.readabilityHandler = nil
              continuation.finish()
            } else {
              continuation.yield((index, chunk))
            }
          }
        }
      }
    }

    /// The log of the one run that wrote to `directory`, through its link.
    private static func onlyLog(
      in directory: String = reportsDirectory
    ) throws -> (path: String, text: String) {
      let names = try FileManager.default.contentsOfDirectory(atPath: directory)
      let logs = names.filter { $0.hasSuffix(".log") && $0 != "latest.log" }
      try #require(logs.count == 1, "\(names)")
      let latest = try FileManager.default.destinationOfSymbolicLink(
        atPath: directory + "/latest.log")
      try #require(latest == logs[0])
      let path = directory + "/" + latest
      return (path, try String(contentsOfFile: path, encoding: .utf8))
    }

    @Test("the diagnostic message is accurate and framework-specific")
    func diagnosticMessageIsAccurate() {
      let message = synchronousLaunchDiagnosticMessage(commandTypeName: "MyApp")
      #expect(message.contains("MyApp"))
      #expect(message.contains("@main"))
      #expect(message.contains("struct MyApp: App, SwiftTUICommand {"))
      #expect(message.contains("synchronous `main()`"))
      #expect(message.contains("`App.main()` is `async`"))
      // Explicitly not swift-argument-parser's misleading wording.
      #expect(!message.contains("availability annotation"))
    }

    // MARK: - Harness

    /// Complete the same source edits with three keyboard transports and the
    /// compatibility map. Each send waits for the preceding visible state.
    @Test(
      "the four-cell editing exercise works through a real PTY",
      arguments: ["menu", "kitty", "vt", "classic", "partial", "literal"])
    func editingJourney(mode: String) async throws {
      let size = CellSize(width: 72, height: 12)
      let enhanced = mode == "kitty" || mode == "partial"
      var environment = Self.fixtureEnvironment()
      environment["SWIFTTUI_FIXTURE_EDITOR"] = mode
      if !enhanced { environment["SWIFTTUI_KITTY_KEYBOARD"] = "0" }
      let executable = try Self.fixtureExecutableURL(named: "EntryPointFixtureRunner")
      let pty = ChildProcessPty(
        executable: executable.path, arguments: [], environment: environment, workingDirectory: nil,
        initialSize: size)
      try await pty.start()
      let watchdogTask = Self.watchdog(after: .seconds(25)) { try? await pty.sendSignal(SIGKILL) }
      defer { watchdogTask.cancel() }

      func menu(_ label: String) -> String { "\u{7}" + label + "\r" }
      let persistent = mode != "vt" && mode != "kitty"
      let start: String
      if mode == "kitty" {
        start = "\u{1B}[1;9D\u{1B}[1;10C"
      } else if mode == "vt" {
        start = "\u{1B}[H\u{1B}[1;2F"
      } else {
        start = menu("Row Start") + menu("Start Selection") + "\u{5}"
      }
      let finish = persistent ? menu("Finish Selection") : ""
      var steps: [(screen: String, input: String)] = [
        ("DOC[abcdef] RANGE[2,2,down]", start),
        ("DOC[abcdef] RANGE[0,4,up]", menu("Copy Within App") + finish + menu("Document End")),
        ("DOC[abcdef] RANGE[6,6,", menu("Paste Within App")),
        ("DOC[abcdefabcd] RANGE[10,10,", "\u{1A}"),
        ("DOC[abcdef] RANGE[6,6,", menu("Redo")),
        ("DOC[abcdefabcd] RANGE[10,10,", menu("Find") + "ef\r"),
        ("DOC[abcdefabcd] RANGE[4,6,", "!\t?"),
        ("DOC[abcd!abcd] RANGE[5,5,down] NEXT[?]", "\u{3}"),
      ]
      // The compatibility map still has a real path to Select All.
      if mode == "classic" {
        steps.insert(("DOC[abcdef] RANGE[0,6,", menu("Document Start") + start), at: 1)
        steps[0].input = "\u{1}"
      }
      if mode == "literal" {
        steps.removeLast(2)
        steps += [
          ("DOC[abcdefabcd] RANGE[4,6,", menu("Paste Literally") + "one\rtwo\u{7}\r"),
          ("DOC[abcdone|twoabcd] RANGE[11,11,down] NEXT[] SEND[0]", "\r"),
          ("SEND[1]", "\u{1A}"),
          ("DOC[abcdefabcd] RANGE[4,6,", "!\t?"),
          ("DOC[abcd!abcd] RANGE[5,5,down] NEXT[?] SEND[1]", "\u{3}"),
        ]
      }
      var screen = ANSIVisibleScreen(size: size)
      var bytes: [UInt8] = []
      var replies = 0
      for await chunk in await pty.pair.read() {
        bytes.append(contentsOf: chunk)
        screen.feed(Array(chunk))
        if enhanced && replies < 2 {
          let output = String(decoding: bytes, as: UTF8.self)
          let queries = output.components(separatedBy: "\u{1B}[?u").count - 1
          if queries > replies {
            let flags = replies == 0 ? 0 : (mode == "partial" ? 1 : 5)
            try await pty.pair.write(Array("\u{1B}[?\(flags)u".utf8))
            replies += 1
          }
        }
        if let next = steps.first, screen.renderedText.contains(next.screen) {
          steps.removeFirst()
          try await pty.pair.write(Array(next.input.utf8))
        }
      }
      let exit = await pty.waitForExit()
      #expect(steps.isEmpty, "Missing \(steps.first?.screen ?? "") in \(screen.renderedText)")
      #expect(exit == .exited(code: 0))
      let output = String(decoding: bytes, as: UTF8.self)
      #expect(output.contains("\u{1B}[>5u") == enhanced)
      #expect(output.contains("\u{1B}[<u") == enhanced)
    }

    @Test("External job control restores the PTY and reprobes, while Control+Z stays a key")
    func terminalJobControl() async throws {
      let size = CellSize(width: 80, height: 12)
      let executable = try Self.fixtureExecutableURL(named: "EntryPointFixtureAtMain")
      let pty = ChildProcessPty(
        executable: executable.path, arguments: ["--inspect-keyboard"],
        environment: Self.fixtureEnvironment(), workingDirectory: nil, initialSize: size)
      try await pty.start()
      let child = await pty.pid
      try #require(child > 0)
      let pair = await pty.pair
      let terminal = try #require(pair)
      let slavePath = await terminal.slavePath
      let watchdog = Self.watchdog(after: .seconds(25)) { try? await pty.sendSignal(SIGKILL) }
      defer { watchdog.cancel() }

      enum Stage { case entered, key, leaving, resumed, finished, exiting }
      var stage = Stage.entered
      var screen = ANSIVisibleScreen(size: size)
      var bytes: [UInt8] = []
      var replies = 0
      var stops = 0
      do {
        for await chunk in await terminal.read() {
          bytes.append(contentsOf: chunk)
          screen.feed(Array(chunk))
          let output = String(decoding: bytes, as: UTF8.self)
          let queries = output.components(separatedBy: "\u{1B}[?u\u{1B}[c").count - 1
          if queries > replies {
            let flags = replies.isMultiple(of: 2) ? 0 : 5
            try await terminal.write(Array("\u{1B}[?\(flags)u\u{1B}[?62;4c".utf8))
            replies += 1
          }
          switch stage {
          case .entered where screen.renderedText.contains("Keyboard inspector"):
            stage = .key
            // A resumed inspector keeps the previous key. Send a different
            // chord to require a fresh input event and repaint on each cycle.
            try await terminal.write(stops == 0 ? [0x1A] : Array("\u{1B}[1;5D".utf8))
          case .key where screen.renderedText.contains(stops == 0 ? "Ctrl+Character" : "Ctrl+Left"):
            stage = .leaving
            try #require(kill(child, SIGTSTP) == 0)
          case .leaving where output.components(separatedBy: "\u{1B}[?1049l").count == stops + 2:
            // Wait for the kernel's stop notification. A SIGCONT sent on
            // seeing the reset bytes alone could race the actual stop.
            try #require(await Self.waitForTerminalStop(child))
            #expect(Self.hasCookedMode(slavePath))
            let pop = try #require(output.range(of: "\u{1B}[<u", options: .backwards))
            let leave = try #require(output.range(of: "\u{1B}[?1049l", options: .backwards))
            #expect(pop.upperBound <= leave.lowerBound)
            stops += 1
            screen = ANSIVisibleScreen(size: size)
            stage = stops == 1 ? .entered : .resumed
            try #require(kill(child, SIGCONT) == 0)
          case .resumed where screen.renderedText.contains("Keyboard inspector"):
            stage = .finished
            try await terminal.write(Array("\u{1B}[1;9D".utf8))
          case .finished where screen.renderedText.contains("Command/Super+Left"):
            stage = .exiting
            try await terminal.write([0x03])
          default: break
          }
        }
      } catch {
        try? await pty.sendSignal(SIGKILL)
        _ = await pty.waitForExit()
        throw error
      }
      let exit = await pty.waitForExit()
      #expect(
        exit == .exited(code: 0),
        "stage \(stage), stops \(stops), replies \(replies), last frame \(screen.renderedText)")
      #expect(stops == 2 && replies == 6)
      let output = String(decoding: bytes, as: UTF8.self)
      for command in ["\u{1B}[>5u", "\u{1B}[<u", "\u{1B}[?1049h", "\u{1B}[?1049l"] {
        #expect(output.components(separatedBy: command).count == 4)
      }
    }

    private static func waitForTerminalStop(_ child: pid_t) async -> Bool {
      await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
          var info = unsafe siginfo_t()
          var result: Int32 = 0
          repeat {
            result = unsafe waitid(P_PID, id_t(child), &info, WSTOPPED)
          } while result < 0 && errno == EINTR
          continuation.resume(returning: result == 0)
        }
      }
    }

    private static func hasCookedMode(_ path: String) -> Bool {
      let fd = path.withCString { unsafe open($0, O_RDONLY | O_NONBLOCK | O_NOCTTY) }
      guard fd >= 0 else { return false }
      defer { _ = close(fd) }
      var attributes = termios()
      let required = tcflag_t(ICANON | ECHO | ISIG)
      return unsafe tcgetattr(fd, &attributes) == 0 && attributes.c_lflag & required == required
    }

    private struct FixtureRun {
      var output: String
      var exit: ChildProcessPty.ExitStatus
    }

    /// Ends a child that outlived its test. Cancel the task once the child is
    /// gone.
    private static func watchdog(
      after limit: Duration, end: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
      Task {
        try? await Task.sleep(for: limit)
        if !Task.isCancelled { await end() }
      }
    }

    /// Launches a fixture executable under a PTY and collects its combined
    /// stdout/stderr.
    ///
    /// When `marker` is set, reading stops as soon as it appears (and the child
    /// is terminated). With `keys`, the child gets them instead when `keysMarker`
    /// appears, and reading goes on until it exits. `errorPath` redirects the
    /// child's standard error to a file. A watchdog sends `SIGKILL` after
    /// `watchdog` elapses so a
    /// hung or never-rendering fixture cannot wedge the suite — the forced EOF
    /// ends the read loop deterministically.
    private func runFixture(
      _ name: String,
      arguments: [String] = [],
      environment: [String: String] = [:],
      redirectingStandardErrorTo errorPath: String? = nil,
      stoppingAt marker: String? = nil,
      typing keys: String? = nil,
      after keysMarker: String = "",
      watchdog: Duration
    ) async throws -> FixtureRun {
      let binary = try Self.fixtureExecutableURL(named: name)
      var command = [binary.path] + arguments
      if let errorPath {
        command =
          ["/bin/sh", "-c", #"errors=$1; shift; exec "$@" 2>"$errors""#, "sh", errorPath]
          + command
      }
      let pty = ChildProcessPty(
        executable: command[0],
        arguments: Array(command.dropFirst()),
        environment: Self.fixtureEnvironment().merging(environment) { $1 },
        workingDirectory: nil,
        initialSize: CellSize(width: 100, height: 30)
      )
      try await pty.start()

      // SIGKILL, not SIGTERM: the interactive runtime installs handlers and does
      // not reliably exit on SIGTERM, so the bare backstop must be uncatchable.
      // The bare fixtures exit on their own (the diagnostic calls `exit`), so the
      // watchdog only ever fires for the long-lived `@main` fixture.
      let watchdogTask = Self.watchdog(after: watchdog) { try? await pty.sendSignal(SIGKILL) }
      defer { watchdogTask.cancel() }

      var bytes: [UInt8] = []
      var unsentKeys = keys
      for await chunk in await pty.pair.read() {
        bytes.append(contentsOf: chunk)
        if let keys = unsentKeys, String(decoding: bytes, as: UTF8.self).contains(keysMarker) {
          unsentKeys = nil
          try await pty.pair.write(Array(keys.utf8))
        }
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
