import SwiftTUIRuntime

/// Why the web host refused a request or ended the connection of a client.
enum WebHostRejection: String, Error, RuntimeIssueReason, CaseIterable {
  // The head of an HTTP request.
  case incompleteRequest
  case oversizedRequest
  case malformedRequest
  case malformedHeader
  case duplicateHeader
  case missingHost
  // A request that is well formed.
  /// A page that is still open from an earlier run of the application has the
  /// token of that run, and asks again and again.
  case wrongToken
  case foreignOrigin
  case malformedUpgrade
  // A connection.
  case tooManyHandshakes
  case oversizedMessage
  case protocolViolation
  case inputFlood
  case outputBacklog
}

/// Reports what goes wrong between the web host and a browser.
///
/// The listener runs before a scene exists, and the connection that an issue is
/// about cannot carry it. The issues therefore go to the run log, each once
/// with a count.
struct WebHostIssues: Sendable {
  private let log = RunLog.current

  /// `detail` must not hold the token, which is in the query of a request.
  func reportRejection(_ rejection: WebHostRejection, detail: String? = nil) {
    log.reportWithoutScene(
      RuntimeIssue(
        severity: .warning, code: .WebHost.clientRejected, origin: .host,
        message: "The web host refused a request, or ended the connection of a client.",
        reason: .init(rejection), detail: detail))
  }

  /// A connection that could not be accepted. The listener tries again.
  func reportFailedAccept(errno code: Int32) {
    log.reportWithoutScene(
      RuntimeIssue(
        severity: .warning, code: .WebHost.acceptFailed, origin: .system,
        message: "The web host could not accept a connection. It tries again.",
        detail: "errno \(code)"))
  }

  /// The end of the listener while the application still runs.
  func reportStoppedListener(_ cause: String) {
    log.reportWithoutScene(
      RuntimeIssue(
        severity: .error, code: .WebHost.listenerStopped, origin: .system,
        message: "The web host stopped listening. No browser can connect until the next launch.",
        detail: cause))
  }
}
