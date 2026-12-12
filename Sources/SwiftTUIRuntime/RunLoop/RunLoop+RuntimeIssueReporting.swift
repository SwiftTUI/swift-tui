import SwiftTUICore

extension RunLoop {
  /// Reports `issue` to the sink, unless an issue with the same code, reason
  /// and view was reported before. Such a repeat only adds to a count.
  @MainActor
  package func reportRuntimeIssue(_ issue: RuntimeIssue) {
    let issue = renderer.viewGraph.namingAuthor(of: issue)
    guard reportedRuntimeIssues.record(issue) else {
      return
    }
    runtimeIssueSink?.report(issue)
  }

  package func reportRuntimeIssues(_ issues: [RuntimeIssue]) {
    for issue in issues {
      reportRuntimeIssue(issue)
    }
  }

  /// Reports what the end of the session left unreported, and then the
  /// repeat counts.
  @MainActor
  func finishRuntimeIssueReporting() {
    reportNewSoundnessProbeViolations()
    runtimeIssueSink?.reportRepeats(reportedRuntimeIssues.repeated)
  }
}
