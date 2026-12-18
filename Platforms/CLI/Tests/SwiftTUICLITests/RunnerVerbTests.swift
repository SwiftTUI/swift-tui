@_spi(Launch) import SwiftTUITerminalHost
import Testing

@testable import SwiftTUITerminalCLI

struct RunnerVerbTests {
  // MARK: - Default subcommand (`Run`)

  @Test("No arguments produces the run verb")
  func noArgumentsProducesRun() {
    let verb = RunnerVerbParser.parse(["myapp"])
    #expect(verb == .run(instanceName: nil))
  }

  @Test("--instance name routes through default subcommand to the run verb of a named instance")
  func instanceNameRoutesToDefaultSubcommand() {
    let verb = RunnerVerbParser.parse(["myapp", "--instance", "dev"])
    #expect(verb == .run(instanceName: "dev"))
  }

  @Test("Explicit `run --instance` form produces the run verb of a named instance")
  func explicitRunWithInstance() {
    let verb = RunnerVerbParser.parse(["myapp", "run", "--instance", "dev"])
    #expect(verb == .run(instanceName: "dev"))
  }

  // MARK: - `instances` subcommand

  @Test("Subcommand 'instances' produces the listInstances verb")
  func subcommandInstances() {
    let verb = RunnerVerbParser.parse(["myapp", "instances"])
    #expect(verb == .listInstances)
  }

  // MARK: - `scenes` subcommand

  @Test("Subcommand 'scenes' produces listScenes with no selector")
  func subcommandScenes() {
    let verb = RunnerVerbParser.parse(["myapp", "scenes"])
    #expect(verb == .listScenes(selector: .mostRecent))
  }

  @Test("Subcommand 'scenes --pid 1234' produces listScenes with pid selector")
  func subcommandScenesWithPid() {
    let verb = RunnerVerbParser.parse(["myapp", "scenes", "--pid", "1234"])
    #expect(verb == .listScenes(selector: .pid(1234)))
  }

  @Test("Subcommand 'scenes --instance dev' produces listScenes with name selector")
  func subcommandScenesWithInstance() {
    let verb = RunnerVerbParser.parse(["myapp", "scenes", "--instance", "dev"])
    #expect(verb == .listScenes(selector: .name("dev")))
  }

  // MARK: - `attach` subcommand

  @Test("Subcommand 'attach dashboard' produces the attach verb")
  func subcommandAttach() {
    let verb = RunnerVerbParser.parse(["myapp", "attach", "dashboard"])
    #expect(verb == .attach(sceneID: "dashboard", selector: .mostRecent))
  }

  @Test("Subcommand 'attach dashboard --pid 5678' produces attach with pid")
  func subcommandAttachWithPid() {
    let verb = RunnerVerbParser.parse(["myapp", "attach", "dashboard", "--pid", "5678"])
    #expect(verb == .attach(sceneID: "dashboard", selector: .pid(5678)))
  }

  @Test("Subcommand 'attach dashboard --instance dev' produces attach with instance")
  func subcommandAttachWithInstance() {
    let verb = RunnerVerbParser.parse(["myapp", "attach", "dashboard", "--instance", "dev"])
    #expect(verb == .attach(sceneID: "dashboard", selector: .name("dev")))
  }

  // MARK: - Consumer-flag passthrough

  @Test("Consumer flags fall through to the plain run verb")
  func consumerFlagsFallThroughToRun() {
    // A `SwiftTUICommand` consumer owns argv first; from RunnerVerb's perspective,
    // any non-runner-subcommand input should be treated as the run verb.
    let verb = RunnerVerbParser.parse(["myapp", "--widgets", "10", "--show-ids"])
    #expect(verb == .run(instanceName: nil))
  }
}
