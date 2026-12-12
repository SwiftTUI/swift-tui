import ArgumentParser
import SwiftTUI
import SwiftTUIRuntime
import Testing

struct SwiftTUIConvenienceImportTests {
  @Test("SwiftTUI import exposes WebHost and animated image conveniences")
  func swiftTUIImportExposesWebHostAndAnimatedImageConveniences() throws {
    // The umbrella deliberately serves no WebHost surface on Windows
    // (Stage 5.3: one launch surface per platform).
    #if !os(Windows)
      _ = SwiftTUILauncher.installWebHost
    #endif
    _ = AnimatedGIF.self
    _ = try AnimatedImageFrame(
      width: 1,
      height: 1,
      pixels: [AnimatedImagePixel(red: 0, green: 0, blue: 0)]
    )
  }

  @Test("SwiftTUI import exposes standard argument parsing")
  func swiftTUIImportExposesStandardArgumentParsing() throws {
    let options = try SwiftTUIOptions.parse([
      "--web", "--port", "4567", "--bind", "127.0.0.1", "--open",
    ])
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)

    #expect(configuration.web?.port == 4567)
    #expect(configuration.web?.bind == "127.0.0.1")
    #expect(configuration.web?.openBrowser == true)
  }

  @MainActor
  @Test("SwiftTUI import exposes command conformance surface")
  func swiftTUIImportExposesCommandConformanceSurface() throws {
    let commandType: any SwiftTUICommand.Type = ImportSmokeCommand.self
    #expect(commandType.configuration.subcommands.count == 1)

    let app = try ImportSmokeCommand.parse(["--web", "--widgets", "8"])
    let configuration = app.runtimeConfiguration(environment: [:], isStdoutTTY: true)

    #expect(app.widgets == 8)
    #expect(configuration.web != nil)
    #expect(ImportSmokeCommand.configuration.subcommands.count == 1)
  }

  @MainActor
  @Test("App under SwiftTUI is the runtime protocol and not a command")
  func appUnderSwiftTUIIsTheRuntimeProtocol() {
    let appType: any SwiftTUIRuntime.App.Type = PlainImportSmokeApp.self
    #expect(!(appType is any SwiftTUICommand.Type))

    let app = PlainImportSmokeApp()
    #expect(String(describing: type(of: app.body)).contains("WindowGroup"))
  }

  @MainActor
  @Test("the entry point runs the root command's own run()")
  func entryPointRunsRootCommandsOwnRun() async throws {
    var dispatched: (any ParsableCommand.Type)?
    let error = try await #require(throws: OverriddenRun.self) {
      try await RunOverridingApp.runParsedCommand(
        RunOverridingApp.parseSwiftTUIRootCommand(arguments: ["--widgets", "7"]),
        dispatchedCommandType: &dispatched
      )
    }
    #expect(error.widgets == 7)
    // The failure is the root command's, so nothing claims it for a verb.
    #expect(dispatched == nil)
  }

  @MainActor
  @Test("SwiftTUI App command parsing uses stored SwiftTUI options when present")
  func swiftTUIAppCommandParsingUsesStoredOptionsWhenPresent() throws {
    let app = try ImportSmokeCommand.parse(["--web", "--port", "4567", "--widgets", "9"])
    let configuration = app.runtimeConfiguration(environment: [:], isStdoutTTY: true)

    #expect(app.widgets == 9)
    #expect(configuration.web?.port == 4567)
  }

  @Test("Plain SwiftTUI App runtime options still parse through WebHost CLI")
  func plainSwiftTUIAppRuntimeOptionsStillParseThroughWebHostCLI() throws {
    // The umbrella deliberately serves no WebHost surface on Windows
    // (Stage 5.3: one launch surface per platform).
    #if !os(Windows)
      let configuration = try SwiftTUILauncher.runtimeConfiguration(
        arguments: ["--web", "--port", "2468", "--bind", "127.0.0.1"],
        environment: [:],
        isStdoutTTY: true
      )

      #expect(configuration.web?.port == 2468)
      #expect(configuration.web?.bind == "127.0.0.1")
    #endif
  }
}

private struct OverriddenRun: Error {
  var widgets: Int
}

private struct RunOverridingApp: App, SwiftTUICommand {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions
  @Option var widgets: Int = 5

  func run() async throws {
    throw OverriddenRun(widgets: widgets)
  }

  var body: some Scene {
    WindowGroup {
      EmptyView()
    }
  }
}

private struct ImportSmokeCommand: App, SwiftTUICommand {
  @OptionGroup(title: "SwiftTUI Options") public var swiftTUIOptions: SwiftTUIOptions

  @Option(name: .shortAndLong) var widgets: Int = 5

  init() {}

  var body: some Scene {
    WindowGroup {
      Text("Smoke \(widgets)")
    }
  }
}

private struct PlainImportSmokeApp: App {
  init() {}

  var body: some Scene {
    WindowGroup {
      Text("Plain")
    }
  }
}
