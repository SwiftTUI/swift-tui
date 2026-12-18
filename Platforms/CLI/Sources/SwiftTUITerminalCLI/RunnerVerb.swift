#if !canImport(WASILibc)
  internal import ArgumentParser

  @_spi(Launch) import SwiftTUITerminalHost

  enum RunnerVerbParser {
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

      return RunnerVerbParser.verb(parsed: parsed)
    }

    static func verb(parsed: any ParsableCommand) -> RunnerVerb {
      switch parsed {
      case let attach as RunnerCLI.Attach:
        return .attach(
          sceneID: attach.sceneID, selector: Self.selector(pid: attach.pid, name: attach.instance))
      case let scenes as RunnerCLI.Scenes:
        return .listScenes(selector: Self.selector(pid: scenes.pid, name: scenes.instance))
      case is RunnerCLI.Instances:
        return .listInstances
      case let run as RunnerCLI.Run:
        return .run(instanceName: run.instance)
      default:
        return .run(instanceName: nil)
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
