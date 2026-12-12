package enum DebugTraceName: String, CaseIterable, Sendable {
  /// The frame trace, ten columns for each frame (`frames.tsv`).
  case frames
  /// The frame diagnostics table, about 180 columns for each frame
  /// (`frame-diagnostics.tsv`).
  case frameDiagnostics = "frame-diagnostics"
  case memo, reuse, inval, soundness, publication, cutoff
  /// Not a trace: stops the process where application code raises a runtime
  /// issue, so that a debugger shows the call.
  case issueTrap = "issue-trap"
}

/// The `SWIFTTUI_TRACE` selector: one variable that arms diagnostic-trace
/// *emission* across the framework, replacing the per-trace
/// `X` / `X_FILE` / `X_SAMPLE` variable triplets (which keep working as
/// overrides).
///
/// ```
/// SWIFTTUI_TRACE = trace *( "," trace )
/// trace          = name [ "@" sampleN ]
/// name           = "frames" | "frame-diagnostics" | "memo" | "reuse"
///                | "inval" | "soundness" | "publication" | "cutoff"
///                | "issue-trap"
/// ```
///
/// Example: `SWIFTTUI_TRACE=memo@256,reuse,frames`.
///
/// `@N` sets the owning oracle's 1-in-*N* frame sampling where one exists
/// (`memo`, `soundness`). Malformed input fails closed to an empty selection
/// — mirroring `SWIFTTUI_PROFILE` — rather than partially arming. Unknown
/// names are ignored so a newer environment keeps working against an older
/// binary. ``unrecognized`` keeps both, and the run reports them.
/// Destinations come from ``DebugLogRouter``: a per-trace `*_FILE` variable,
/// which also arms its trace, else `SWIFTTUI_DEBUG_DIR`, else the run's
/// directory beside the run log.
package struct DebugTraceSelection: Sendable, Equatable {
  package struct Entry: Sendable, Equatable {
    package var name: DebugTraceName
    package var sampleEveryNFrames: Int?

    package init(name: DebugTraceName, sampleEveryNFrames: Int? = nil) {
      self.name = name
      self.sampleEveryNFrames = sampleEveryNFrames
    }
  }

  package static let environmentVariableName = SwiftTUIEnvironmentVariable.trace.rawValue

  /// The process-level selection, parsed from `SWIFTTUI_TRACE` once.
  package static let current = DebugTraceSelection.parse(
    FeatureFlags.environmentValue(named: environmentVariableName)
  )

  package var entries: [Entry]
  /// The names that no trace has, or the whole input when it is malformed.
  package var unrecognized: [String]

  package init(entries: [Entry] = [], unrecognized: [String] = []) {
    self.entries = entries
    self.unrecognized = unrecognized
  }

  package static func parse(_ raw: String?) -> DebugTraceSelection {
    guard let raw else {
      return DebugTraceSelection()
    }
    let normalized = raw.trimmingWhitespace()
    guard !normalized.isEmpty else {
      return DebugTraceSelection()
    }
    let malformed = DebugTraceSelection(unrecognized: [normalized])
    var selection = DebugTraceSelection()
    for rawEntry in normalized.split(separator: ",", omittingEmptySubsequences: false) {
      let entry = rawEntry.trimmingWhitespace()
      guard !entry.isEmpty else {
        return malformed
      }
      let parts = entry.split(separator: "@", omittingEmptySubsequences: false)
      let name = String(parts[0]).lowercased()
      guard !name.isEmpty else {
        return malformed
      }
      var sample: Int? = nil
      if parts.count == 2 {
        guard let parsed = Int(parts[1]), parsed > 0 else {
          return malformed
        }
        sample = parsed
      } else if parts.count > 2 {
        return malformed
      }
      guard let traceName = DebugTraceName(rawValue: name) else {
        // Unknown names are skipped, not fatal: forward compatibility with
        // selections written for a newer framework.
        selection.unrecognized.append(name)
        continue
      }
      selection.entries.append(Entry(name: traceName, sampleEveryNFrames: sample))
    }
    return selection
  }

  package func entry(named name: DebugTraceName) -> Entry? {
    entries.first { entry in entry.name == name }
  }

  package func isArmed(_ name: DebugTraceName) -> Bool {
    entry(named: name) != nil
  }

  /// Whether the environment arms a trace that has variables of its own. The
  /// switch decides when it holds a Boolean value. Otherwise naming the file
  /// arms the trace, and so does this selection.
  package func isArmed(
    _ name: DebugTraceName,
    switch switchVariable: SwiftTUIEnvironmentVariable? = nil,
    file: SwiftTUIEnvironmentVariable,
    environmentValue: (String) -> String? = { FeatureFlags.environmentValue(named: $0) }
  ) -> Bool {
    if let value = switchVariable.flatMap({ environmentValue($0.rawValue) }),
      let isOn = FeatureFlags.booleanValue(value)
    {
      return isOn
    }
    return environmentValue(file.rawValue)?.isEmpty == false || isArmed(name)
  }
}

extension StringProtocol {
  fileprivate func trimmingWhitespace() -> String {
    var value = Substring(self)
    while value.first == " " || value.first == "\t" {
      value.removeFirst()
    }
    while value.last == " " || value.last == "\t" {
      value.removeLast()
    }
    return String(value)
  }
}
