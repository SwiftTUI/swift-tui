#if !canImport(WASILibc)
  internal import ArgumentParser

  enum InstanceSelector: Equatable, Sendable {
    case mostRecent
    case pid(Int32)
    case name(String)
  }

  /// What the command line asks the runner to do.
  ///
  /// The host that shows the app is not a verb. `RuntimeConfiguration.web` selects
  /// the web host, and `RuntimeConfiguration.output` the form of the output.
  enum RunnerVerb: Equatable, Sendable {
    case run(instanceName: String?)
    case listInstances
    case listScenes(selector: InstanceSelector)
    case attach(sceneID: String, selector: InstanceSelector)

    /// Parses `arguments` (typically `CommandLine.arguments`) into a `RunnerVerb`.
    ///
    /// The runner exposes four subcommands via `RunnerCLI`:
    ///
    /// - `myapp` / `myapp --instance NAME` — `.run(instanceName: ...)`
    ///   (the `Run` default subcommand picks up the bare invocation).
    /// - `myapp instances` — `.listInstances`.
    /// - `myapp scenes [--pid N | --instance NAME]` — `.listScenes(...)`.
    /// - `myapp attach <scene-id> [--pid N | --instance NAME]` — `.attach(...)`.
    ///
    /// When `arguments` doesn't match any of those (e.g., a `SwiftTUICommand`
    /// consumer's own flags appear in argv first), returns
    /// `.run(instanceName: nil)` — the consumer's parser owns argv, so the
    /// runner treats the invocation as the plain run verb.
    static func parse(_ arguments: [String]) -> RunnerVerb {
      // Skip argv[0]
      let args = Array(arguments.dropFirst())

      // recovery-ok: the parser of the application owns these arguments.
      guard let parsed = try? RunnerCLI.parseAsRoot(args) else {
        return .run(instanceName: nil)
      }

      return RunnerVerb(parsed: parsed)
    }

    init(parsed: any ParsableCommand) {
      switch parsed {
      case let attach as RunnerCLI.Attach:
        self = .attach(
          sceneID: attach.sceneID, selector: Self.selector(pid: attach.pid, name: attach.instance))
      case let scenes as RunnerCLI.Scenes:
        self = .listScenes(selector: Self.selector(pid: scenes.pid, name: scenes.instance))
      case is RunnerCLI.Instances:
        self = .listInstances
      case let run as RunnerCLI.Run:
        self = .run(instanceName: run.instance)
      default:
        self = .run(instanceName: nil)
      }
    }

    private static func selector(pid: Int32?, name: String?) -> InstanceSelector {
      if let pid {
        .pid(pid)
      } else if let name {
        .name(name)
      } else {
        .mostRecent
      }
    }
  }
#endif
