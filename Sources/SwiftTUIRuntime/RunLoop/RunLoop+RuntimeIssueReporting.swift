import SwiftTUICore

extension DefaultRenderer {
  /// Reports the issues of a frame that was rendered without a run loop.
  @MainActor
  package func reportRuntimeIssues(of frame: RenderResult, to sink: RuntimeIssueSink) {
    var reported = RuntimeIssueTally()
    for issue in frame.diagnostics.runtime.issues {
      let issue = viewGraph.namingAuthor(of: issue)
      RuntimeIssueTrap.check(issue)
      if reported.record(issue) { sink.report(issue) }
    }
    sink.reportRepeats(reported.repeated)
  }
}

extension RunLoop {
  /// Reports `issue` to the sink, unless an issue with the same code, reason
  /// and view was reported before. Such a repeat only adds to a count.
  @MainActor
  package func reportRuntimeIssue(_ issue: RuntimeIssue) {
    let issue = renderer.viewGraph.namingAuthor(of: issue)
    // For the few issues that reach a session by another way than the places
    // that record them, which stop closer to the cause.
    RuntimeIssueTrap.check(issue)
    guard reportedRuntimeIssues.record(issue) else {
      return
    }
    runtimeIssueSink.report(issue)
  }

  package func reportRuntimeIssues(_ issues: [RuntimeIssue]) {
    for issue in issues {
      reportRuntimeIssue(issue)
    }
  }

  /// Reports what the end of the session left unreported, and then the
  /// repeat counts.
  @MainActor
  package func finishRuntimeIssueReporting() {
    reportRuntimeIssues(RuntimeIssueMailbox.drain())
    reportNewSoundnessProbeViolations()
    for entry in RuntimeIssueMailbox.takeRepeats() { reportedRuntimeIssues.merge(entry) }
    runtimeIssueSink.reportRepeats(reportedRuntimeIssues.repeated)
  }
}
