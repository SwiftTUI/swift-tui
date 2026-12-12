import SwiftTUIViews

#if os(macOS) || os(Linux)
  import Dispatch
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Android)
  import Android
#elseif canImport(Musl)
  import Musl
#elseif canImport(ucrt)
  import CRT
#endif

/// A host that opens links for the runtime's default
/// open-link action, instead of this process spawning a platform opener.
package protocol LinkOpeningHost: AnyObject {
  /// Whether the host installed an opener. Without one the default action
  /// keeps using the process-level system opener.
  @MainActor var opensLinksInHost: Bool { get }

  /// Hands `destination` to the host. The result reports whether the host
  /// accepted the request, which need not mean a destination opened.
  @MainActor func openLinkInHost(_ destination: LinkDestination) -> Bool
}

/// Why a link was not opened.
package struct LinkOpeningFailure: Error, Equatable {
  package enum Reason: String, RuntimeIssueReason, CaseIterable {
    /// The link has no destination.
    case emptyDestination
    /// SwiftTUI knows no program that opens links on this system, and the host
    /// opens none.
    case noOpener
    /// The host did not take the link.
    case refused
    /// The program that opens links did not start.
    case openerNotStarted
    /// The program that opens links ended with a failure.
    case openerFailed
  }

  package var reason: Reason
  package var detail: String?

  package init(_ reason: Reason, detail: String? = nil) {
    self.reason = reason
    self.detail = detail
  }

  /// The issue for a link to `destination`. A destination can hold a secret, so
  /// the issue has only its scheme.
  func issue(openingLinkTo destination: LinkDestination) -> RuntimeIssue {
    let scheme = destination.rawValue.firstIndex(of: ":").map {
      String(destination.rawValue[...$0].prefix(32))
    }
    let parts = [scheme, detail].compactMap { $0 }
    return RuntimeIssue(
      severity: .warning, code: .Link.notOpened, origin: origin, message: "A link was not opened.",
      reason: .init(reason), detail: parts.isEmpty ? nil : parts.joined(separator: " "))
  }

  private var origin: RuntimeIssue.Origin {
    switch reason {
    case .emptyDestination: .app
    case .refused: .host
    case .noOpener, .openerNotStarted, .openerFailed: .system
    }
  }
}

/// The default open-link action for a run loop presenting on `host`. A
/// host with a host opener receives the destination; every other host
/// keeps the process-level system opener. Both are the same host-default
/// action to authored code: a custom `OpenLinkAction` replaces either.
///
/// A link that is not opened answers `false` and goes to `report`.
@MainActor
package func systemOpenLinkAction(
  presentingOn host: any HostMetricsProvider,
  report: @escaping @MainActor @Sendable (RuntimeIssue) -> Void
) -> OpenLinkAction {
  let hostOpener = (host as? any LinkOpeningHost).flatMap { $0.opensLinksInHost ? $0 : nil }
  return OpenLinkAction(
    snapshotLabel: "OpenLinkAction.systemDefault",
    isPlaceholder: false,
    usesHostDefault: true
  ) { [weak hostOpener, opensInHost = hostOpener != nil] destination in
    do throws(LinkOpeningFailure) {
      guard !destination.isEmpty else { throw LinkOpeningFailure(.emptyDestination) }
      guard opensInHost else {
        try openLinkInSystem(destination)
        return true
      }
      guard let hostOpener, hostOpener.openLinkInHost(destination) else {
        throw LinkOpeningFailure(.refused)
      }
      return true
    } catch {
      // recovery-reported: link.notOpened
      report(error.issue(openingLinkTo: destination))
      return false
    }
  }
}

/// Starts the system's program for links. The program runs on its own, so a
/// failure of it comes later, as an issue.
package func openLinkInSystem(
  _ destination: LinkDestination
) throws(LinkOpeningFailure) {
  #if os(macOS) || os(Linux)
    let issues = RuntimeIssueMailbox.current
    let onExit: @Sendable (pid_t, Int32) -> Void = { _, status in
      guard status != 0 else { return }
      issues.record(
        LinkOpeningFailure(.openerFailed, detail: "wait status \(status)")
          .issue(openingLinkTo: destination))
    }
  #endif
  #if os(macOS)
    try spawnDetachedProcess(
      command: "/usr/bin/open",
      arguments: ["/usr/bin/open", destination.rawValue],
      searchPath: false,
      onExit: onExit
    )
  #elseif os(Linux)
    try spawnDetachedProcess(
      command: "xdg-open",
      arguments: ["xdg-open", destination.rawValue],
      searchPath: true,
      onExit: onExit
    )
  #else
    throw LinkOpeningFailure(.noOpener)
  #endif
}

#if os(macOS) || os(Linux)
  /// Starts a program without waiting for it. `onExit` gets the process and the
  /// status of `waitpid` once the program ended.
  func spawnDetachedProcess(
    command: String,
    arguments: [String],
    searchPath: Bool,
    onExit: (@Sendable (pid_t, Int32) -> Void)? = nil
  ) throws(LinkOpeningFailure) {
    #if canImport(Darwin)
      var fileActions: posix_spawn_file_actions_t? = nil
    #else
      var fileActions = unsafe posix_spawn_file_actions_t()
    #endif
    let initialization = unsafe posix_spawn_file_actions_init(&fileActions)
    guard initialization == 0 else {
      throw LinkOpeningFailure(.openerNotStarted, detail: "errno \(initialization)")
    }
    defer { _ = unsafe posix_spawn_file_actions_destroy(&fileActions) }
    // The helper must neither consume terminal input nor interleave output
    // with the renderer. Open in the child so the parent owns no extra fd.
    for descriptor in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] {
      let result = "/dev/null".withCString { path in
        unsafe posix_spawn_file_actions_addopen(
          &fileActions, descriptor, path, descriptor == STDIN_FILENO ? O_RDONLY : O_WRONLY, 0)
      }
      guard result == 0 else {
        throw LinkOpeningFailure(.openerNotStarted, detail: "errno \(result)")
      }
    }
    var pid = pid_t()
    var cArguments: [UnsafeMutablePointer<CChar>?] = unsafe arguments.map { argument in
      argument.withCString { cString in
        unsafe strdup(cString)
      }
    }
    unsafe cArguments.append(nil)
    defer {
      let argumentCount = unsafe cArguments.count
      var index = 0
      while index < argumentCount {
        if let pointer = unsafe cArguments[index] {
          unsafe free(pointer)
        }
        index += 1
      }
    }

    let environment = unsafe environ
    let spawnResult: Int32 = cArguments.withUnsafeMutableBufferPointer { buffer in
      guard let baseAddress = buffer.baseAddress else {
        return ENOENT
      }
      guard let executable = unsafe baseAddress[0] else {
        return ENOENT
      }

      if searchPath {
        return unsafe posix_spawnp(
          &pid,
          executable,
          &fileActions,
          nil,
          baseAddress,
          environment
        )
      }

      return command.withCString { commandCString in
        unsafe posix_spawn(
          &pid,
          commandCString,
          &fileActions,
          nil,
          baseAddress,
          environment
        )
      }
    }

    guard spawnResult == 0 else {
      throw LinkOpeningFailure(.openerNotStarted, detail: "\(command): errno \(spawnResult)")
    }
    let childPID = pid
    // waitpid blocks until the helper exits. Keep it off the caller and the
    // cooperative executor, and reap only this child without changing SIGCHLD.
    DispatchQueue.global(qos: .background).async {
      var status: Int32 = 0
      while unsafe waitpid(childPID, &status, 0) == -1 {
        guard errno == EINTR else { break }
      }
      onExit?(childPID, status)
    }
  }
#endif
