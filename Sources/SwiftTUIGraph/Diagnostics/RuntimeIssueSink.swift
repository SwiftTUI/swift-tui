/// A host-owned sink for runtime issue notifications.
public struct RuntimeIssueSink: Sendable {
  private let handler: @MainActor @Sendable (RuntimeIssue) -> Void
  private let repeatsHandler: (@MainActor @Sendable ([RuntimeIssueTally.Entry]) -> Void)?

  public init(
    _ handler: @escaping @MainActor @Sendable (RuntimeIssue) -> Void
  ) {
    self.handler = handler
    self.repeatsHandler = nil
  }

  /// Creates a sink that also takes the repeat counts of a session.
  ///
  /// - Parameters:
  ///   - handler: Takes the first occurrence of each issue, as it arrives.
  ///   - repeats: Takes, at the end of a session, each issue that occurred
  ///     more than once.
  package init(
    _ handler: @escaping @MainActor @Sendable (RuntimeIssue) -> Void,
    repeats: @escaping @MainActor @Sendable ([RuntimeIssueTally.Entry]) -> Void
  ) {
    self.handler = handler
    self.repeatsHandler = repeats
  }

  @MainActor
  public func report(_ issue: RuntimeIssue) {
    handler(issue)
  }

  /// Hands over the issues of a finished session that occurred more than once.
  @MainActor
  package func reportRepeats(_ entries: [RuntimeIssueTally.Entry]) {
    guard !entries.isEmpty else { return }
    repeatsHandler?(entries)
  }

  /// A sink that reports to this one and then to `other`.
  package func combined(with other: RuntimeIssueSink) -> RuntimeIssueSink {
    RuntimeIssueSink { issue in
      report(issue)
      other.report(issue)
    } repeats: { entries in
      reportRepeats(entries)
      other.reportRepeats(entries)
    }
  }
}
