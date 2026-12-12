import SwiftTUICore

/// Reads `SWIFTTUI_*` values, and keeps an issue for each one that has no
/// meaning. Such a setting keeps its default. A blank value counts as no value.
package struct EnvironmentValueReader {
  private let environmentValue: (String) -> String?
  private var rejected = RuntimeIssueTally()

  package init(environmentValue: @escaping (String) -> String?) {
    self.environmentValue = environmentValue
  }

  /// One issue for each variable whose value has no meaning.
  package var issues: [RuntimeIssue] { rejected.issues }

  package mutating func value<Value>(
    _ key: SwiftTUIEnvironmentVariable, expecting expected: String,
    _ parse: (String) -> Value?
  ) -> Value? {
    guard let text = environmentValue(key.rawValue), !text.trimmedUnicodeWhitespace().isEmpty
    else { return nil }
    if let value = parse(text) { return value }
    reject(key, text, expecting: expected)
    return nil
  }

  package mutating func preference(_ key: SwiftTUIEnvironmentVariable) -> Bool? {
    value(key, expecting: "1 or 0", FeatureFlags.booleanValue)
  }

  /// Checks the settings that take effect where they are read, once for the
  /// process. The check is here, so that the issues of one environment arrive
  /// together.
  package mutating func checkProcessSettings() {
    _ = value(
      .renderMode, expecting: RuntimeRenderMode.allCases.map(\.rawValue).joined(separator: ", "),
      RuntimeRenderMode.init(rawValue:))
    let switches: [SwiftTUIEnvironmentVariable] = [
      .kittyKeyboard, .invalTrace, .memoTrace, .publicationDiagnostics, .reuseTrace,
      .soundnessProbeTrace,
    ]
    for key in FeatureGate.allCases.map(\.environmentVariable) + switches { _ = preference(key) }
    let trace = environmentValue(SwiftTUIEnvironmentVariable.trace.rawValue)
    let unknownTraces = DebugTraceSelection.parse(trace).unrecognized
    if !unknownTraces.isEmpty {
      reject(
        .trace, unknownTraces.joined(separator: ","),
        expecting: "trace names, such as frames,memo@256")
    }
  }

  private mutating func reject(
    _ key: SwiftTUIEnvironmentVariable, _ text: String, expecting expected: String
  ) {
    rejected.record(
      RuntimeIssue(
        severity: .warning, code: .Configuration.unrecognizedValue, origin: .system,
        message:
          "\(key.rawValue) has a value that SwiftTUI does not recognize. It expects \(expected).",
        reason: .init(key), detail: text))
  }
}
