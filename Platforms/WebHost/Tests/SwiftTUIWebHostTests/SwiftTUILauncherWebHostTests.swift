import Foundation
import SwiftTUICLI
@_spi(Launch) import SwiftTUIRuntime
import Testing

@testable import SwiftTUIWebHost
@testable import SwiftTUIWebHostCLI

@Suite
@MainActor
struct SwiftTUILauncherWebHostTests {
  @Test("the launcher parses standard SwiftTUI web arguments")
  func launcherParsesStandardSwiftTUIWebArguments() throws {
    let configuration = try SwiftTUILauncher.runtimeConfiguration(
      arguments: [
        "--web", "--port", "4567", "--bind", "127.0.0.1", "--open", "--scene", "details",
      ],
      environment: [:],
      isStdoutTTY: true
    )

    #expect(configuration.web?.port == 4567)
    #expect(configuration.web?.bind == "127.0.0.1")
    #expect(configuration.web?.openBrowser == true)
    #expect(configuration.web?.sceneID == WindowIdentifier("details"))
  }

  @Test("the launcher routes web configuration to the web host")
  func launcherRoutesWebConfigurationToWebHost() async throws {
    var route: RunnerRoute?

    try await SwiftTUILauncher.run(
      SingleSceneApp(),
      configuration: .init(web: .init()),
      webRunner: { _, configuration in
        route = .web(configuration)
      },
      terminalRunner: { _, configuration in
        route = .terminal(configuration)
      }
    )

    #expect(route?.isWeb == true)
  }

  @Test("the launcher routes terminal configuration to the terminal runner")
  func launcherRoutesTerminalConfigurationToTerminalRunner() async throws {
    var route: RunnerRoute?

    try await SwiftTUILauncher.run(
      SingleSceneApp(),
      configuration: .default,
      webRunner: { _, configuration in
        route = .web(configuration)
      },
      terminalRunner: { _, configuration in
        route = .terminal(configuration)
      }
    )

    #expect(route?.isTerminal == true)
  }

  /// Synchronous on the main actor: the registry is global to the process, and
  /// `SwiftTUILauncherTests` reads it.
  @Test("installWebHost installs the runners of the web host and of the companion")
  func installWebHostInstallsBothRunners() {
    SwiftTUILaunchRegistry.resetWebRunnerForTesting()
    defer { SwiftTUILaunchRegistry.resetWebRunnerForTesting() }
    #expect(SwiftTUILaunchRegistry.webRunner == nil)
    #expect(!CompanionRegistration.isInstalled)

    SwiftTUILauncher.installWebHost()

    #expect(SwiftTUILaunchRegistry.webRunner != nil)
    #expect(CompanionRegistration.isInstalled)
  }

  @Test("terminal-only runner still rejects web configuration")
  func terminalOnlyRunnerStillRejectsWebConfiguration() async throws {
    do {
      try await TerminalRunner.run(SingleSceneApp(), configuration: .init(web: .init()))
      Issue.record("Expected terminal-only runner to reject web configuration.")
    } catch let error as TerminalRunnerError {
      #expect(error == .webHostNotLinked)
    } catch {
      Issue.record("Expected TerminalRunnerError.webHostNotLinked, got \(error).")
    }
  }

  @Test("SwiftTUICLI target graph remains server-free")
  func swiftTUICLITargetGraphRemainsServerFree() throws {
    let packageURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Package.swift")
    let manifest = try String(contentsOf: packageURL, encoding: .utf8)
    let source = try #require(targetBlock(named: "SwiftTUICLI", in: manifest))

    #expect(!source.contains("SwiftTUIWebHost"))
    #expect(!source.contains("Flying" + "Fox"))
  }

  private func targetBlock(named targetName: String, in manifest: String) -> String? {
    let marker = ".target(\n      name: \"\(targetName)\""
    guard let markerRange = manifest.range(of: marker) else {
      return nil
    }

    let suffix = manifest[markerRange.lowerBound...]
    if let nextTarget = suffix.dropFirst(marker.count).range(of: "\n    .target(") {
      return String(suffix[..<nextTarget.lowerBound])
    }
    if let nextTestTarget = suffix.dropFirst(marker.count).range(of: "\n    .testTarget(") {
      return String(suffix[..<nextTestTarget.lowerBound])
    }
    return String(suffix)
  }
}

@MainActor
private struct SingleSceneApp: @MainActor App {
  var body: some Scene {
    WindowGroup("Primary", id: WindowIdentifier("primary")) {
      Text("Primary")
    }
  }
}

private enum RunnerRoute: Equatable {
  case web(RuntimeConfiguration)
  case terminal(RuntimeConfiguration)

  var isWeb: Bool {
    if case .web = self {
      return true
    }
    return false
  }

  var isTerminal: Bool {
    if case .terminal = self {
      return true
    }
    return false
  }
}
