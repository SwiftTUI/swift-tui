@_spi(Launch) import SwiftTUITerminalHost

// Adversarial set B, pass 4: CLI runner and attach (361–370).
//
// The terminal runner resolves SwiftTUIOptions over the environment baseline,
// parses its own verbs with a fall-through to the run verb, and advertises scenes
// over a line-framed Unix socket whose path the server reports. These probes
// feed the resolver an empty --scene and env-enabled web sub-options, give
// the verbs conflicting selectors and malformed argument lists, push a line
// terminator and C0 controls through the scene protocol, split a request
// across two writes, hand the discovery server a path longer than sun_path,
// and run the instances verb under a web configuration.
//
// Excluded from Windows builds like the other attach tests: the subsystem's
// POSIX half builds empty there.
#if !os(Windows)

  import Foundation
  import SwiftTUIArguments
  import SwiftTUIPlatformIO
  @_spi(Testing) import SwiftTUITestSupport
  import Synchronization
  import Testing

  @testable import SwiftTUICLIAttach
  @testable import SwiftTUITerminalCLI

  #if canImport(Darwin)
    import Darwin
  #elseif canImport(Glibc)
    import Glibc
  #endif

  @MainActor
  @Suite("Adversarial set B: CLI runner and attach", .serialized)
  struct AdversarialSetBCLITests {
    // An empty `--scene` means "no scene selection", exactly as the
    // SWIFTTUI_WEB_SCENE resolver treats an empty value; it does not select a
    // scene named "window".
    @Test func setB361EmptySceneOptionSelectsNoScene() throws {
      let fromEnvironment = try SwiftTUIOptions.parse([]).runtimeConfiguration(
        environment: ["SWIFTTUI_WEB": "1", "SWIFTTUI_WEB_SCENE": ""], isStdoutTTY: false)
      #expect(fromEnvironment.web != nil)
      #expect(fromEnvironment.web?.sceneID == nil, "\(String(describing: fromEnvironment.web))")
      let options = try? SwiftTUIOptions.parse(["--web", "--scene", ""])
      let sceneID = options?.runtimeConfiguration(environment: [:], isStdoutTTY: false).web?
        .sceneID
      do {
        #expect(options == nil || sceneID == nil, "\(String(describing: sceneID))")
      }
    }

    // CLI web sub-options override the environment's values even when the
    // web session itself was enabled by SWIFTTUI_WEB rather than by --web.
    @Test func setB362WebSubOptionsOverrideAnEnvironmentEnabledWebSession() throws {
      let options = try SwiftTUIOptions.parse(["--port", "9000", "--scene", "details"])
      let configuration = options.runtimeConfiguration(
        environment: ["SWIFTTUI_WEB": "1", "SWIFTTUI_PORT": "8080"], isStdoutTTY: false)
      let web = try #require(configuration.web)
      do {
        #expect(web.port == 9000, "\(web)")
        #expect(web.sceneID == WindowIdentifier("details"), "\(web)")
      }
      let explicit = try SwiftTUIOptions.parse(["--web", "--port", "9000"]).runtimeConfiguration(
        environment: ["SWIFTTUI_PORT": "8080"], isStdoutTTY: false)
      #expect(explicit.web?.port == 9000, "\(String(describing: explicit.web))")
    }

    // `--pid` and `--instance` are alternative selectors; giving both is a
    // usage error, not a silent preference for the PID.
    @Test func setB363ConflictingInstanceSelectorsAreRejected() {
      let conflicting = ["attach", "dash", "--pid", "1", "--instance", "dev"]
      let verb = RunnerVerbParser.parse(["app"] + conflicting)
      do {
        #expect(throws: (any Error).self, "\(verb)") {
          _ = try RunnerCLI.parseAsRoot(conflicting)
        }
        #expect(throws: (any Error).self) {
          _ = try RunnerCLI.parseAsRoot(["scenes", "--pid", "1", "--instance", "dev"])
        }
      }
      let single = RunnerVerbParser.parse(["app", "scenes", "--instance", "dev"])
      #expect(single == .listScenes(selector: .name("dev")), "\(single)")
    }

    // A runner verb with a malformed argument list (a missing scene id, an
    // out-of-range or non-numeric --pid, an extra value, a verb behind `--`
    // or behind an option) is not an error to the bare runner: it falls
    // through to the plain run verb.
    @Test func setB364MalformedRunnerVerbsFallThroughToAppMode() {
      let malformed: [[String]] = [
        ["app", "attach"],
        ["app", "attach", "dash", "--pid", "99999999999"],
        ["app", "scenes", "--pid", "x"],
        ["app", "instances", "extra"],
        ["app", "--", "instances"],
        ["app", "--instance", "dev", "instances"],
      ]
      for arguments in malformed {
        let verb = RunnerVerbParser.parse(arguments)
        #expect(verb == .run(instanceName: nil), "\(arguments) -> \(verb)")
      }
      let wellFormed = RunnerVerbParser.parse(["app", "attach", "dash", "--pid", "2147483647"])
      #expect(wellFormed == .attach(sceneID: "dash", selector: .pid(Int32.max)), "\(wellFormed)")
    }

    // The `instances` verb needs no web host: a web configuration (for
    // example SWIFTTUI_WEB=1 in the environment) must not stop it.
    @Test func setB370InstancesVerbRunsUnderAWebConfiguration() async throws {
      try await TerminalRunner.launch(
        SetBVerbApp(), configuration: .default, arguments: ["app", "instances"])
      do {
        try await TerminalRunner.launch(
          SetBVerbApp(), configuration: .init(web: .init()), arguments: ["app", "instances"])
      }
    }
  }

  @MainActor
  private struct SetBVerbApp: @MainActor App {
    var body: some Scene {
      WindowGroup { EmptyView() }
    }
  }

#endif
