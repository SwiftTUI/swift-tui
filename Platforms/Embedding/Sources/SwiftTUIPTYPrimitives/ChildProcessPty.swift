// PTY process spawning is POSIX-only; the C shim dependency is conditional.
#if !os(Windows)
  import Foundation
  public import SwiftTUICore
  import SwiftTUIPTYCPrimitives

  #if canImport(Darwin)
    import Darwin
    @unsafe @preconcurrency import Dispatch
  #elseif canImport(Glibc)
    import Glibc
    @unsafe @preconcurrency import Dispatch
  #endif

  public actor ChildProcessPty {
    public enum ExitStatus: Sendable, Equatable {
      case exited(code: Int32)
      case signalled(signal: Int32)
      case unknown
    }

    public private(set) var pair: PTYPair!
    public private(set) var pid: Int32 = 0

    private let executable: String
    private let arguments: [String]
    private let environment: [String: String]?
    private let workingDirectory: String?
    private let initialSize: CellSize
    private var exitContinuations: [CheckedContinuation<ExitStatus, Never>] = []
    private var exitTask: Task<Void, Never>?
    private var exitStatus: ExitStatus?
    private var exitWaiterRegistrationHandlerForTesting: (@Sendable () -> Void)?
    private var hasStarted = false
    private var pendingSignal: Int32?

    public init(
      executable: String,
      arguments: [String] = [],
      environment: [String: String]? = nil,
      workingDirectory: String? = nil,
      initialSize: CellSize
    ) {
      self.executable = executable
      self.arguments = arguments
      self.environment = environment
      self.workingDirectory = workingDirectory
      self.initialSize = initialSize
    }

    public func start() async throws(PTYError) {
      guard !hasStarted else {
        throw .alreadyStarted
      }
      hasStarted = true
      var didStart = false
      defer { if !didStart { hasStarted = false } }
      guard !executable.isEmpty else { throw .spawnFailed(errno: EINVAL) }

      var argv = try unsafe CStringVector([executable] + arguments)
      defer { unsafe argv.deallocate() }

      let childEnvironment = environment ?? ProcessInfo.processInfo.environment
      guard childEnvironment.keys.allSatisfy({ !$0.isEmpty && !$0.contains("=") }) else {
        throw .spawnFailed(errno: EINVAL)
      }
      var envp = try unsafe CStringVector(Self.environmentStrings(from: childEnvironment))
      defer { unsafe envp.deallocate() }

      var childWorkingDirectory = try unsafe CStringBox(workingDirectory)
      defer { unsafe childWorkingDirectory.deallocate() }

      let handles = try openPTY()
      do {
        try ptyResize(masterFD: handles.masterFD, cols: initialSize.width, rows: initialSize.height)
      } catch {
        closeFD(handles.masterFD)
        closeFD(handles.slaveFD)
        throw error
      }
      let childPair = PTYPair(handles: handles, retainSlaveFD: true)
      pair = childPair
      // Start draining before the child can fill or close its terminal. The
      // pair buffers at most 64 KiB until the caller begins consuming read().
      await childPair.startReading()

      let forkedPID = unsafe argv.withUnsafeMutablePointer { argvPointer in
        unsafe envp.withUnsafeMutablePointer { envpPointer in
          unsafe swift_tui_pty_fork_exec(
            handles.masterFD,
            handles.slaveFD,
            childWorkingDirectory.pointer,
            argvPointer,
            envpPointer
          )
        }
      }

      if forkedPID < 0 {
        let failureErrno = errno
        await childPair.close()
        pair = nil
        hasStarted = false
        throw .spawnFailed(errno: failureErrno)
      }

      pid = Int32(forkedPID)
      didStart = true
      installExitWatcher(pid: forkedPID)
      await Self.waitUntilProcessGroupExists(pid: forkedPID)
      if let pendingSignal {
        self.pendingSignal = nil
        // recovery-ok: a child that left needs no signal.
        try? sendSignalToStartedProcess(pendingSignal)
      }
      // The pair retains the slave until consumption drains the child's final bytes.
    }

    public func waitForExit() async -> ExitStatus {
      if let exitStatus {
        return exitStatus
      }

      return await withCheckedContinuation { continuation in
        if let exitStatus {
          continuation.resume(returning: exitStatus)
        } else {
          exitContinuations.append(continuation)
        }
        exitWaiterRegistrationHandlerForTesting?()
      }
    }

    /// Observes the registration decision for an uncached exit query. Tests use
    /// this barrier while holding the child alive, without scheduler delays.
    package func setExitWaiterRegistrationHandlerForTesting(_ handler: (@Sendable () -> Void)?) {
      exitWaiterRegistrationHandlerForTesting = handler
    }

    public func sendSignal(_ signal: Int32) throws(PTYError) {
      guard pid > 0 else {
        throw .notStarted
      }
      try sendSignalToStartedProcess(signal)
    }

    /// Delivers `signal` once startup has installed a child pid.
    ///
    /// `TerminalProcessSession` marks its lifecycle running before awaiting
    /// `start()`. A concurrent termination can therefore reach this actor before
    /// `start()` or while PTY setup is suspended. Remembering the signal closes
    /// that race without publishing a child that can outlive its session.
    public func requestSignal(_ signal: Int32) {
      guard pid > 0 else {
        pendingSignal = signal
        return
      }
      // recovery-ok: a child that left needs no signal.
      try? sendSignalToStartedProcess(signal)
    }

    private func sendSignalToStartedProcess(_ signal: Int32) throws(PTYError) {
      // Once reaped, this numeric pid may belong to another process.
      guard exitStatus == nil else { return }
      let processGroupResult = kill(-pid, signal)
      let processGroupErrno = errno
      let processResult = kill(pid, signal)
      if processGroupResult != 0 && processResult != 0 {
        throw .spawnFailed(errno: processGroupErrno)
      }
    }

    private func installExitWatcher(pid: pid_t) {
      exitTask = Task.detached(priority: .userInitiated) { [weak self] in
        let status = Self.waitForChildExit(pid: pid)
        await self?.completeExit(status)
      }
    }

    private static func waitForChildExit(pid: pid_t) -> ExitStatus {
      var status: Int32 = 0
      while true {
        let result = unsafe waitpid(pid, &status, 0)
        if result < 0 && errno == EINTR {
          continue
        }
        if result < 0 {
          return .unknown
        }
        return decodeExitStatus(status)
      }
    }

    private func completeExit(_ status: ExitStatus) async {
      guard exitStatus == nil else {
        return
      }

      // Publish retirement before the suspension so late signal requests and
      // exit observers cannot act on a reaped pid while output is draining.
      exitStatus = status
      await pair?.finishChildOutput()
      exitTask?.cancel()
      exitTask = nil
      let continuations = exitContinuations
      exitContinuations.removeAll()
      for continuation in continuations { continuation.resume(returning: status) }
    }

    private static func environmentStrings(from environment: [String: String]) -> [String] {
      environment.map { key, value in "\(key)=\(value)" }
    }

    private static func decodeExitStatus(_ status: Int32) -> ExitStatus {
      let signal = status & 0x7f
      if signal == 0 {
        return .exited(code: (status >> 8) & 0xff)
      }
      if signal != 0x7f {
        return .signalled(signal: signal)
      }
      return .unknown
    }

    private static func waitUntilProcessGroupExists(pid: pid_t) async {
      for _ in 0..<50 {
        if kill(-pid, 0) == 0 || errno != ESRCH {
          return
        }
        // recovery-ok: a cancelled start still waits, for its 50 turns.
        try? await Task.sleep(nanoseconds: 1_000_000)
      }
    }
  }

  @unsafe
  private struct CStringVector {
    private var storage: [UnsafeMutablePointer<CChar>?]

    init(_ strings: [String]) throws(PTYError) {
      guard strings.allSatisfy({ !$0.utf8.contains(0) }) else {
        throw .spawnFailed(errno: EINVAL)
      }
      var storage: [UnsafeMutablePointer<CChar>?] = unsafe []
      unsafe storage.reserveCapacity(strings.count + 1)
      for string in strings {
        guard let pointer = unsafe duplicateCString(string) else {
          unsafe storage.forEach { pointer in
            if let pointer = unsafe pointer { unsafe freeCString(pointer) }
          }
          throw .spawnFailed(errno: ENOMEM)
        }
        unsafe storage.append(pointer)
      }
      unsafe storage.append(nil)
      unsafe self.storage = storage
    }

    mutating func withUnsafeMutablePointer<R>(
      _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> R
    ) -> R {
      unsafe storage.withUnsafeMutableBufferPointer { buffer in
        unsafe body(buffer.baseAddress)
      }
    }

    mutating func deallocate() {
      unsafe storage.forEach { pointer in
        if let pointer = unsafe pointer {
          unsafe freeCString(pointer)
        }
      }
      unsafe storage.removeAll()
    }
  }

  @unsafe
  private struct CStringBox {
    var pointer: UnsafeMutablePointer<CChar>?

    init(_ string: String?) throws(PTYError) {
      guard let string else {
        unsafe pointer = nil
        return
      }

      guard !string.utf8.contains(0) else { throw .spawnFailed(errno: EINVAL) }
      guard let pointer = unsafe duplicateCString(string) else {
        throw .spawnFailed(errno: ENOMEM)
      }
      unsafe self.pointer = pointer
    }

    mutating func deallocate() {
      if let pointer = unsafe pointer {
        unsafe freeCString(pointer)
        unsafe self.pointer = nil
      }
    }
  }

  private func duplicateCString(_ string: String) -> UnsafeMutablePointer<CChar>? {
    string.withCString { cString in
      unsafe strdup(cString)
    }
  }

  private func freeCString(_ pointer: UnsafeMutablePointer<CChar>) {
    #if canImport(Darwin)
      unsafe Darwin.free(pointer)
    #elseif canImport(Glibc)
      unsafe Glibc.free(pointer)
    #endif
  }
#endif
