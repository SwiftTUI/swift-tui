import SwiftTUICore

/// Why a clipboard was not written or read. A host throws it, and the run loop
/// reports it where the application or a text field asked.
package struct ClipboardFailure: Error {
  package enum Reason: String, RuntimeIssueReason, CaseIterable {
    /// The host has no clipboard, or none that SwiftTUI can read.
    case noClipboard
    /// The host has a clipboard and did not take the text.
    case refused
    /// The clipboard owner explicitly denied the requested operation.
    case permissionDenied
    /// No completion arrived within the transfer deadline.
    case timedOut
    /// The text is longer than one record of the host wire.
    case overWireBudget
    /// A program that the application started has the terminal.
    case terminalHandoff
    /// The command that reads the system's clipboard failed.
    case commandFailed
    /// The write to the host failed.
    case transport
  }

  package var reason: Reason
  package var detail: String?

  package init(_ reason: Reason, detail: String? = nil) {
    self.reason = reason
    self.detail = detail
  }
}

extension ClipboardFailure {
  var editorOutcome: EditorClipboardOutcome {
    switch reason {
    case .permissionDenied: .denied
    case .timedOut: .timeout
    default: .failed
    }
  }

  /// The failure that `error` is. An error of another type came from the
  /// channel to the host.
  init(_ error: any Error) {
    self = error as? Self ?? Self(.transport, detail: String(describing: error))
  }

  func issue(code: RuntimeIssue.Code, message: String) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning, code: code, origin: origin, message: message, reason: .init(reason),
      detail: detail)
  }

  private var origin: RuntimeIssue.Origin {
    switch reason {
    case .noClipboard, .refused, .permissionDenied, .timedOut, .overWireBudget: .host
    case .terminalHandoff: .app
    case .commandFailed, .transport: .system
    }
  }
}
