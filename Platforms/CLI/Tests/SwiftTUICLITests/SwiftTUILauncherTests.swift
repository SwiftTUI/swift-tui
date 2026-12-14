import SwiftTUIArguments
import SwiftTUIRuntime
import Synchronization
import Testing

@testable import SwiftTUITerminalCLI

/// Serialized: the launch registry is process-global by design (one launch
/// per process), so these tests install/clear it without racing each other.
@Suite(.serialized)
@MainActor
struct SwiftTUILauncherTests {
  @Test("framework options can precede or follow every terminal verb")
  func optionsAndVerbs() throws {
    let routes: [([String], RunnerVerb)] = [
      (["--instance", "dev"], .run(instanceName: "dev")),
      (["run", "--instance=dev"], .run(instanceName: "dev")),
      (["instances"], .listInstances),
      (["scenes", "--pid", "42"], .listScenes(selector: .pid(42))),
      (["scenes", "--instance", "dev"], .listScenes(selector: .name("dev"))),
      (["attach", "main", "--pid", "42"], .attach(sceneID: "main", selector: .pid(42))),
      (["attach", "main", "--instance", "dev"], .attach(sceneID: "main", selector: .name("dev"))),
    ]
    for (arguments, expected) in routes {
      for flags in [arguments + ["--no-color"], ["--no-color"] + arguments] {
        do {
          let (options, verb) = try SwiftTUILauncher.parseLaunch(flags)
          #expect(verb == expected)
          #expect(options.runtimeConfiguration(environment: [:], isStdoutTTY: true).color == .never)
        } catch {
          Issue.record("Rejected \(flags): \(error)")
        }
      }
    }
  }

  @Test("option values are not mistaken for verbs and selector errors stay fatal")
  func runnerArgumentBoundaries() throws {
    let (options, verb) = try SwiftTUILauncher.parseLaunch(["--web", "--scene", "instances"])
    #expect(verb == nil)
    #expect(
      options.runtimeConfiguration(environment: [:], isStdoutTTY: true).web?.sceneID
        == WindowIdentifier("instances"))
    for invalid in [
      ["--no-color", "scenes", "--pid", "1", "--instance", "dev"],
      ["attach", "--no-color"], ["--no-color", "scenes", "--pid", "invalid"],
      ["--no-color", "instances", "--unknown"], ["--no-color", "--", "instances"],
    ] {
      #expect(throws: (any Error).self) { _ = try SwiftTUILauncher.parseLaunch(invalid) }
    }
  }

  @Test("default companion is interactive-only and explicit policy wins")
  func companionPolicy() {
    SwiftTUILaunchRegistry.installCompanionRunner { _, _ in .init(url: "test", stop: {}) }
    defer { SwiftTUILaunchRegistry.resetWebRunnerForTesting() }
    #expect(TerminalRunner.shouldStartCompanion(configuration: .default, isInteractive: true))
    #expect(!TerminalRunner.shouldStartCompanion(configuration: .default, isInteractive: false))
    var configuration = RuntimeConfiguration.default
    configuration.companion = .on
    #expect(TerminalRunner.shouldStartCompanion(configuration: configuration, isInteractive: false))
    configuration.companion = .off
    #expect(!TerminalRunner.shouldStartCompanion(configuration: configuration, isInteractive: true))
    configuration.companion = .on
    configuration.output = .json
    #expect(!TerminalRunner.shouldStartCompanion(configuration: configuration, isInteractive: true))
    configuration.output = .tui
    configuration.web = .init()
    #expect(!TerminalRunner.shouldStartCompanion(configuration: configuration, isInteractive: true))
  }

  @Test("web configuration without an installed web runner is rejected clearly")
  func webConfigurationWithoutRunnerIsRejected() async {
    SwiftTUILaunchRegistry.resetWebRunnerForTesting()
    defer { SwiftTUILaunchRegistry.resetWebRunnerForTesting() }

    do {
      try await SwiftTUILauncher.run(LauncherProbeApp(), configuration: .init(web: .init()))
      Issue.record("Expected the launcher to reject --web with no web runner installed.")
    } catch let error as TerminalRunnerError {
      #expect(error == .webHostNotLinked)
    } catch {
      Issue.record("Expected TerminalRunnerError.webHostNotLinked, got \(error).")
    }
  }

  @Test("web configuration routes through the installed web runner")
  func webConfigurationRoutesThroughInstalledRunner() async throws {
    SwiftTUILaunchRegistry.resetWebRunnerForTesting()
    defer { SwiftTUILaunchRegistry.resetWebRunnerForTesting() }

    let routed = Mutex<Bool>(false)
    SwiftTUILaunchRegistry.installWebRunner { _, configuration in
      #expect(configuration.web != nil)
      routed.withLock { $0 = true }
    }

    try await SwiftTUILauncher.run(LauncherProbeApp(), configuration: .init(web: .init()))
    #expect(routed.withLock { $0 })
  }
}

@MainActor
private struct LauncherProbeApp: App {
  var body: some Scene {
    WindowGroup { EmptyView() }
  }
}
