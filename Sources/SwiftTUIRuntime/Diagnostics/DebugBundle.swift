import SwiftTUICore

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Android)
  import Android
#elseif canImport(Musl)
  import Musl
#elseif canImport(WASILibc)
  import WASILibc
#elseif canImport(ucrt)
  import CRT
#endif

/// The session debug bundle: the `--debug` / `SWIFTTUI_DEBUG_DIR` umbrella.
///
/// A bundle is one directory that collects every armed diagnostic under a
/// fixed name (`frames.tsv`, `diagnostics.tsv`, `memo.log`, `reuse.log`,
/// `inval.log`, `soundness.log`, `measure-cutoff.log`, `changes.log`, `changes.jsonl`,
/// `node-bodies.log`, `cell-effects.log`, `profile.tsv` / `profile.jsonl`) plus
/// a `manifest.txt` recording what was armed, so "collect debug output" is one
/// variable and the whole directory is the support artifact. Runtime issues are
/// not in it: they go to the ``RunLog``, whose path the manifest records.
///
/// `SWIFTTUI_DEBUG_DIR` names the directory explicitly. With `--debug` /
/// `SWIFTTUI_DEBUG=1` and no explicit directory, ``prepareIfNeeded(configuration:)``
/// uses the run's own directory beside the run log (``RunFiles/runDirectory``).
/// Bundle creation does not print to the terminal.
/// Unavailable on WASI (no path-based file sinks).
@MainActor
@_spi(Launch) public enum DebugBundle {
  /// The bundle directory this session prepared (installed default or
  /// explicit `SWIFTTUI_DEBUG_DIR` with the manifest written), or `nil` when
  /// no bundle is active.
  @_spi(Launch) public private(set) static var preparedDirectory: String?

  /// Arms the session bundle, and begins the run log with its header. Installs
  /// a default directory when `configuration.debug` is set and
  /// `SWIFTTUI_DEBUG_DIR` is not, then writes `manifest.txt` into whichever
  /// directory is active. Idempotent.
  @_spi(Launch) public static func prepareIfNeeded(configuration: RuntimeConfiguration) {
    #if !canImport(WASILibc)
      guard preparedDirectory == nil else {
        return
      }
      guard configuration.debug || DebugLogRouter.environmentDebugDirectory != nil else {
        return
      }
      let log = RunLog.current
      log.beginDebugRun(header: header(configuration: configuration))
      if DebugLogRouter.activeDebugDirectory() == nil, let files = log.files,
        files.createRunDirectory()
      {
        DebugLogRouter.installDefaultDebugDirectory(files.runDirectory)
      }
      guard
        let manifestPath = DebugLogRouter.resolvedFilePath(
          override: nil, bundleFileName: "manifest.txt"
        )
      else {
        return
      }
      guard DebugLogRouter.appendToFile(manifest(configuration: configuration), at: manifestPath)
      else {
        return
      }
      preparedDirectory = DebugLogRouter.activeDebugDirectory()
    #endif
  }

  /// Resolves a fixed-name file inside the active bundle, or `nil` when no
  /// bundle directory is active. Seam for runners (the CLI diagnostics TSV).
  @_spi(Launch) public static func bundleFilePath(named name: String) -> String? {
    DebugLogRouter.resolvedFilePath(override: nil, bundleFileName: name)
  }

  /// Test seam: clears the prepared-bundle latch. Pair with
  /// `DebugLogRouter.resetInstalledDefaultDirectoryForTesting()` so bundle
  /// tests leave no process-global state behind.
  @_spi(Testing) public static func resetForTesting() {
    preparedDirectory = nil
  }

  /// What the run log of a debug run begins with. A host adds what only it
  /// knows, such as the size and the capabilities of a terminal.
  private static func header(configuration: RuntimeConfiguration) -> [String] {
    var lines = ["SwiftTUI \(FrameworkVersion.current) debug run"]
    if let executable = CommandLine.arguments.first {
      lines.append("binary: \(executable.split { $0 == "/" || $0 == "\\" }.last ?? "")")
    }
    lines.append("process: \(processID)")
    lines.append(describe(configuration))
    return lines
  }

  private static var processID: Int32 {
    #if os(Windows)
      _getpid()
    #elseif canImport(WASILibc)
      0
    #else
      getpid()
    #endif
  }

  private static func describe(_ configuration: RuntimeConfiguration) -> String {
    "configuration: color=\(configuration.color.rawValue)"
      + " glyphs=\(configuration.glyphs.rawValue)"
      + " motion=\(configuration.motion.rawValue)"
      + " stableOutput=\(configuration.stableOutput)"
      + " output=\(configuration.output.rawValue)"
      + " debug=\(configuration.debug)"
      + " cursorFollowsFocus=\(configuration.cursorFollowsFocus)"
  }

  private static func manifest(configuration: RuntimeConfiguration) -> String {
    var lines: [String] = ["SwiftTUI debug bundle manifest"]
    lines.append("pid: \(processID)")
    lines.append(describe(configuration))
    let gates = FeatureGate.allCases
      .map { gate in
        "\(gate.environmentVariableName)=\(gate.initialIsEnabled() ? "on" : "off")"
      }
      .joined(separator: " ")
    lines.append("gates: \(gates)")
    let selection = DebugTraceSelection.current.entries
      .map { entry in
        entry.sampleEveryNFrames.map { sample in "\(entry.name.rawValue)@\(sample)" }
          ?? entry.name.rawValue
      }
      .joined(separator: ",")
    lines.append("trace-selection: \(selection.isEmpty ? "(none)" : selection)")
    lines.append(
      "armed: memo-emission=\(MemoSkipTrace.emitsTraceLines)"
        + " frames=\(EnvFrameTraceSink.isArmed(debug: configuration.debug))"
        + " reuse=\(ReuseDenialTrace.isEnabled)"
        + " inval=\(InvalidationSourceTrace.isEnabled)"
        + " soundness-trace=\(SoundnessProbeConfiguration.isTraceEnabled)"
        + " publication=\(RuntimeRegistrationPublicationDiagnosticsConfiguration.isEnabled)"
    )
    lines.append(
      "body-changes: opt-in per body; changes.log (text), changes.jsonl (schema 1); DEBUG builds only"
    )
    lines.append(
      "node-bodies: node-bodies.log; the body types each node evaluates; DEBUG builds only")
    lines.append("run-log: \(RunLog.current.path ?? "standard error")")
    return lines.joined(separator: "\n") + "\n"
  }
}
