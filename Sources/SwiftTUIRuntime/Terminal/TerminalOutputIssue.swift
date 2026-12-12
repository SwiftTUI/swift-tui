import SwiftTUICore

/// The part of a scene's work on a terminal that failed.
package enum TerminalOutputFailure: String, RuntimeIssueReason {
  case attach
  case present
  case reader
}

extension RuntimeIssue {
  /// A terminal that did not take what a scene wrote, and that the scene goes
  /// on without. `nil` for a terminal that is gone, which is an ordinary end.
  package static func terminalOutputFailed(
    _ error: any Error, during failure: TerminalOutputFailure
  ) -> RuntimeIssue? {
    guard !isHangUp(error) else { return nil }
    return RuntimeIssue(
      severity: .warning, code: .Terminal.outputFailed, origin: .system,
      message: "The terminal did not take the output of a scene. The scene runs without it.",
      reason: .init(failure), detail: String(describing: error))
  }

  /// A terminal that keeps the modes of the session that ended. `nil` for a
  /// terminal that is gone.
  static func terminalRestoreFailed(_ error: any Error) -> RuntimeIssue? {
    guard !isHangUp(error) else { return nil }
    return RuntimeIssue(
      severity: .error, code: .Terminal.restoreFailed, origin: .system,
      message: "The terminal could not be restored. It can need the command `reset`.",
      detail: String(describing: error))
  }

  /// `EIO` is how a call on a terminal says that nothing is on the other side
  /// any more: the window was closed, or the client of the session left.
  private static func isHangUp(_ error: any Error) -> Bool {
    switch error as? TerminalHostError {
    case .failedToWrite(errno: 5), .failedToReadAttributes(errno: 5),
      .failedToSetAttributes(errno: 5):
      true
    default: false
    }
  }
}
