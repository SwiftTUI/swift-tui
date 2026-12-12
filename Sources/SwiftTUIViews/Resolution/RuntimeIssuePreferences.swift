import SwiftTUICore

/// Resolve-authored runtime issues collected at the committed root alongside
/// layout-authored issues.
package enum RuntimeIssuePreferenceKey: PreferenceKey {
  package static var defaultValue: [RuntimeIssue] { [] }

  package static func reduce(
    value: inout [RuntimeIssue],
    nextValue: () -> [RuntimeIssue]
  ) {
    for issue in nextValue() where !value.contains(issue) {
      value.append(issue)
    }
  }
}

extension ResolvedNode {
  /// Adds issues a view found while resolving to the node's runtime-issue
  /// preference, skipping any the node already reports. Returns the issues
  /// that were new to the node, in the order given.
  @discardableResult
  mutating func mergeRuntimeIssues(_ issues: [RuntimeIssue]) -> [RuntimeIssue] {
    var preferences = preferenceValues
    var runtimeIssues = preferences[RuntimeIssuePreferenceKey.self]
    var added: [RuntimeIssue] = []
    for issue in issues where !runtimeIssues.contains(issue) {
      runtimeIssues.append(issue)
      added.append(issue)
    }
    preferences[RuntimeIssuePreferenceKey.self] = runtimeIssues
    preferenceValues = preferences
    return added
  }
}
