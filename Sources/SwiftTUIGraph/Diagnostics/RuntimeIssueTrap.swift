import SwiftTUIPrimitives

/// The development switch `SWIFTTUI_TRACE=issue-trap`.
///
/// It stops the process where application code raises a runtime issue, so that a
/// debugger shows the call that raised it. Issues of any other origin do not
/// stop it.
package enum RuntimeIssueTrap {
  package static let isArmed = DebugTraceSelection.current.isArmed(.issueTrap)

  /// Stops at `issue` when the switch is on and the issue is the application's.
  ///
  /// The screen that the trap prints on is about to go, so the run log gets the
  /// issue first.
  package static func check(_ issue: RuntimeIssue) {
    guard isArmed, issue.origin == .app else { return }
    let text = RuntimeIssue.singleLine(issue.description)
    if let files = RunFiles.process, files.createLog() {
      _ = DebugLogRouter.appendToPrivateFile(
        "\(WallClockInstant.now().timestamp) \(text)\n", at: files.logPath)
    }
    fatalError(text)
  }
}
