import SwiftTUICore
import Synchronization

// Plain (internal) imports on purpose: after the Stage 3 reshape no libc
// type appears in the seam's package-visible surface — that is the point of
// ``TerminalModeSnapshot``.
#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(ucrt)
  import CRT
#endif

// Positive host test, not "not WASI": the terminal-control seam compiles
// exactly where a real terminal host exists (Stage 3.5 of the Windows plan).
#if canImport(Darwin) || canImport(Glibc) || canImport(ucrt)
  /// A shared deadline can be installed while an output write is waiting.
  package final class TerminalWriteBudget: Sendable {
    private let deadline: Mutex<ContinuousClock.Instant?>
    package init(deadline: ContinuousClock.Instant? = nil) {
      self.deadline = Mutex(deadline)
    }
    func finishWithin(_ duration: Duration) {
      deadline.withLock { $0 = min($0 ?? .now + duration, .now + duration) }
    }
    package var expired: Bool { deadline.withLock { $0.map { .now >= $0 } ?? false } }
    package func check() throws {
      if expired { throw TerminalHostError.failedToWrite(errno: ETIMEDOUT) }
    }
  }

  package protocol TerminalControlling: Sendable {
    func isATTY(_ fileDescriptor: Int32) -> Bool
    func windowSize(of fileDescriptor: Int32) throws -> CellSize
    func cellPixelSize(of fileDescriptor: Int32) throws -> PixelSize?

    /// Captures the current terminal mode, switches to raw, and returns the
    /// snapshot `restore` consumes. What "raw mode" means is owned by the
    /// platform: on POSIX, `cfmakeraw` plus `VMIN=1`/`VTIME=0` plus
    /// `O_NONBLOCK` on the input descriptor.
    func enterRawMode(input: Int32, output: Int32) throws -> TerminalModeSnapshot
    /// Restores a snapshot captured by `enterRawMode`. Idempotent.
    func restore(_ snapshot: TerminalModeSnapshot, input: Int32, output: Int32) throws

    /// Selects the write policy after raw mode has established the input flags.
    func forRawSession(output: Int32) -> any TerminalControlling

    func write(_ output: String, to fileDescriptor: Int32) throws
    /// Writes `output` before the deadline of `budget`, or throws. The POSIX
    /// controller checks the budget before each piece and while it waits for
    /// the descriptor. Windows also bounds the caller's wait for a blocking
    /// WriteFile. The default checks once before calling write.
    func write(_ output: String, to fileDescriptor: Int32, budget: TerminalWriteBudget) throws
    /// Reads at most `maxBytes` once input is ready, or returns `[]` when
    /// `timeoutMilliseconds` passes first (and at once when `maxBytes` is not
    /// positive). The POSIX arm hands the timeout to poll(2), clamped to its
    /// `int` range, so a negative value waits indefinitely there; the Windows
    /// arm treats a negative value as zero.
    func read(
      from fileDescriptor: Int32,
      maxBytes: Int,
      timeoutMilliseconds: Int
    ) throws -> [UInt8]
  }

  extension TerminalControlling {
    func forRawSession(output _: Int32) -> any TerminalControlling { self }

    func write(_ output: String, to fileDescriptor: Int32, budget: TerminalWriteBudget) throws {
      try budget.check()
      try write(output, to: fileDescriptor)
    }

    func cellPixelSize(of _: Int32) throws -> PixelSize? {
      nil
    }
  }

  /// Selects the platform's terminal controller. Every construction site goes
  /// through here so the platform difference stays invisible to callers —
  /// direct `POSIXTerminalController()` instantiation would defeat the seam
  /// on Windows.
  package enum PlatformTerminalController {
    package static func make() -> any TerminalControlling {
      #if canImport(ucrt)
        WindowsTerminalController()
      #else
        POSIXTerminalController()
      #endif
    }
  }
#endif

#if canImport(Darwin) || canImport(Glibc)
  struct POSIXTerminalController: TerminalControlling {
    private var nonblockingRawTerminal: Int32?

    init() {}

    func forRawSession(output: Int32) -> any TerminalControlling {
      // Shells and PTY hosts commonly dup the same open file description
      // onto stdin and stdout. Raw entry already made it nonblocking. A
      // worker must never set that flag again after a signal restores stdin.
      let flags = fcntl(output, F_GETFL)
      guard flags >= 0, flags & O_NONBLOCK != 0, isATTY(output) else { return self }
      var controller = self
      controller.nonblockingRawTerminal = output
      return controller
    }

    func isATTY(_ fileDescriptor: Int32) -> Bool {
      isatty(fileDescriptor) == 1
    }

    func enterRawMode(input: Int32, output _: Int32) throws -> TerminalModeSnapshot {
      var currentAttributes = termios()
      guard unsafe tcgetattr(input, &currentAttributes) == 0 else {
        throw TerminalHostError.failedToReadAttributes(errno: errno)
      }

      var rawAttributes = currentAttributes
      unsafe cfmakeraw(&rawAttributes)
      // Preserve Ctrl+S/Q and Ctrl+C/Z as input for the owning app.
      rawAttributes.c_iflag &= ~tcflag_t(IXON | IXOFF)
      // VMIN = 1, VTIME = 0 at the platform's own indices (Darwin 16/17;
      // glibc 6/5, where 16 is VEOL2). The c_cc tuple has no
      // named elements, so write through its bytes; cc_t is one byte.
      withUnsafeMutableBytes(of: &rawAttributes.c_cc) { controls in
        unsafe controls[Int(VMIN)] = 1
        unsafe controls[Int(VTIME)] = 0
      }

      // A reader switch or scene handoff can leave input on this fd.
      // Do not discard it during the transition.
      guard unsafe tcsetattr(input, TCSANOW, &rawAttributes) == 0 else {
        throw TerminalHostError.failedToSetAttributes(errno: errno)
      }

      let currentFileStatusFlags = fcntl(input, F_GETFL)
      guard currentFileStatusFlags >= 0 else {
        let flagsErrno = errno
        _ = unsafe tcsetattr(input, TCSANOW, &currentAttributes)
        throw TerminalHostError.failedToReadFileStatusFlags(errno: flagsErrno)
      }
      guard fcntl(input, F_SETFL, currentFileStatusFlags | Int32(O_NONBLOCK)) >= 0 else {
        let flagsErrno = errno
        _ = unsafe tcsetattr(input, TCSANOW, &currentAttributes)
        throw TerminalHostError.failedToSetFileStatusFlags(errno: flagsErrno)
      }

      return TerminalModeSnapshot(
        attributes: currentAttributes,
        inputFileStatusFlags: currentFileStatusFlags
      )
    }

    func restore(_ snapshot: TerminalModeSnapshot, input: Int32, output _: Int32) throws {
      guard fcntl(input, F_SETFL, snapshot.inputFileStatusFlags) >= 0 else {
        throw TerminalHostError.failedToSetFileStatusFlags(errno: errno)
      }
      var attributes = snapshot.attributes
      // TCSAFLUSH waits for output drain and can hang forever on a stalled PTY.
      guard unsafe tcsetattr(input, TCSANOW, &attributes) == 0 else {
        throw TerminalHostError.failedToSetAttributes(errno: errno)
      }
    }

    func windowSize(of fileDescriptor: Int32) throws -> CellSize {
      var windowSize = winsize()
      guard unsafe ioctl(fileDescriptor, UInt(TIOCGWINSZ), &windowSize) == 0 else {
        throw TerminalHostError.failedToReadWindowSize(errno: errno)
      }

      return CellSize(
        width: max(1, Int(windowSize.ws_col)),
        height: max(1, Int(windowSize.ws_row))
      )
    }

    func cellPixelSize(of fileDescriptor: Int32) throws -> PixelSize? {
      var windowSize = winsize()
      guard unsafe ioctl(fileDescriptor, UInt(TIOCGWINSZ), &windowSize) == 0 else {
        throw TerminalHostError.failedToReadWindowSize(errno: errno)
      }
      guard
        windowSize.ws_col > 0,
        windowSize.ws_row > 0,
        windowSize.ws_xpixel > 0,
        windowSize.ws_ypixel > 0
      else {
        return nil
      }

      return .init(
        width: max(1, Int(windowSize.ws_xpixel) / Int(windowSize.ws_col)),
        height: max(1, Int(windowSize.ws_ypixel) / Int(windowSize.ws_row))
      )
    }

    func write(_ output: String, to fileDescriptor: Int32) throws {
      try write(
        output, to: fileDescriptor,
        budget: TerminalWriteBudget(deadline: .now + .seconds(1)))
    }

    func write(_ output: String, to fileDescriptor: Int32, budget: TerminalWriteBudget) throws {
      #if !canImport(Darwin)
        var savedFlags: Int32?
        if fileDescriptor != nonblockingRawTerminal {
          let flags = fcntl(fileDescriptor, F_GETFL)
          guard flags >= 0 else { throw TerminalHostError.failedToWrite(errno: errno) }
          if flags & O_NONBLOCK == 0 {
            guard fcntl(fileDescriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else {
              throw TerminalHostError.failedToWrite(errno: errno)
            }
            savedFlags = flags
          }
        }
        defer { if let savedFlags { _ = fcntl(fileDescriptor, F_SETFL, savedFlags) } }
      #endif
      let bytes = Array(output.utf8)
      let totalBytes = bytes.count

      try bytes.withUnsafeBytes { rawBuffer in
        guard let baseAddress = rawBuffer.baseAddress else {
          return
        }

        var bytesWritten = 0
        while bytesWritten < totalBytes {
          try budget.check()
          let pointer = unsafe baseAddress.advanced(by: bytesWritten)
          #if canImport(Darwin)
            let size = min(16_384, totalBytes - bytesWritten)
            // The raw tty needs neither socket/pipe policy nor flag changes.
            // A dying process may restore its shared flags while we write.
            let result =
              if fileDescriptor == nonblockingRawTerminal {
                unsafe Darwin.write(fileDescriptor, pointer, size)
              } else {
                unsafe terminalPlatformWrite(fileDescriptor, pointer, size, nonBlocking: true)
              }
          #else
            let result = unsafe terminalPlatformWrite(
              fileDescriptor, pointer, min(16_384, totalBytes - bytesWritten))
          #endif

          if result > 0 {
            bytesWritten += result
            continue
          }

          if result == 0 {
            throw TerminalHostError.failedToWrite(errno: EIO)
          }

          switch errno {
          case EINTR:
            continue
          case EAGAIN, EWOULDBLOCK:
            try waitUntilWritable(fileDescriptor, budget: budget)
          case EIO, EPIPE:
            // The far end of the terminal has closed: EIO when a PTY master
            // is gone, EPIPE for a socket-backed terminal. That is a clean
            // disconnect, not a failure — stop writing and let the input
            // side (EOF) drive the session's orderly shutdown.
            return
          default:
            throw TerminalHostError.failedToWrite(errno: errno)
          }
        }
      }
    }

    func read(
      from fileDescriptor: Int32,
      maxBytes: Int,
      timeoutMilliseconds: Int
    ) throws -> [UInt8] {
      guard maxBytes > 0 else {
        return []
      }

      var descriptor = pollfd(
        fd: fileDescriptor,
        events: Int16(POLLIN),
        revents: 0
      )
      // poll(2) takes an int. Clamping keeps every in-range value, turns a
      // longer wait into the longest finite one and keeps a more negative
      // value negative (poll's infinite wait), instead of trapping.
      let ready = unsafe terminalPlatformPoll(
        &descriptor,
        1,
        Int32(clamping: timeoutMilliseconds)
      )

      guard ready > 0 else {
        return []
      }

      var buffer = Array(repeating: UInt8(0), count: maxBytes)
      let bytesRead = unsafe terminalPlatformRead(fileDescriptor, &buffer, maxBytes)
      guard bytesRead > 0 else {
        return []
      }

      return Array(buffer.prefix(Int(bytesRead)))
    }
  }

  extension POSIXTerminalController {
    private func waitUntilWritable(
      _ fileDescriptor: Int32,
      budget: TerminalWriteBudget
    ) throws {
      var descriptor = pollfd(
        fd: fileDescriptor,
        events: Int16(POLLOUT),
        revents: 0
      )

      while true {
        try budget.check()
        let ready = unsafe terminalPlatformPoll(&descriptor, 1, 20)
        if ready > 0 {
          return
        }
        if ready == 0 || errno == EINTR {
          continue
        }
        throw TerminalHostError.failedToWrite(errno: errno)
      }
    }
  }
#endif

#if canImport(Dispatch) && !canImport(WASILibc)
  @unsafe @preconcurrency import Dispatch

  /// Only one call may own the output at a time, even after its caller has
  /// timed out. The worker releases the slot when the actual write returns.
  final class WindowsWriteWorker: Sendable {
    private let slot = DispatchSemaphore(value: 1)
    private let queue = DispatchQueue(label: "swift-tui.windows-console-write")

    private final class Completion: Sendable {
      let finished = DispatchSemaphore(value: 0)
      let result = Mutex<Result<Void, any Error>>(.success(()))
    }

    func perform(
      budget: TerminalWriteBudget,
      cancel: @Sendable () -> Void,
      write: @escaping @Sendable () throws -> Void
    ) throws {
      try budget.check()
      while slot.wait(timeout: .now() + .milliseconds(2)) == .timedOut {
        try budget.check()
      }
      let completion = Completion()
      queue.async { [slot] in
        defer { slot.signal() }
        let result = Result {
          try budget.check()
          try write()
        }
        completion.result.withLock { $0 = result }
        completion.finished.signal()
      }

      // A drain may impose a deadline on an initially unlimited write.
      while completion.finished.wait(timeout: .now() + .milliseconds(2)) == .timedOut {
        if budget.expired {
          cancel()
          try budget.check()
        }
      }
      try budget.check()
      try completion.result.withLock { $0 }.get()
    }

    /// Conhost decodes each call separately. Keep the 8 KiB limit and avoid
    /// splitting a multi-byte UTF-8 sequence across requests.
    static func writeChunks(
      _ output: String,
      budget: TerminalWriteBudget,
      write: (ArraySlice<UInt8>) throws -> Int?
    ) throws {
      let bytes = Array(output.utf8)
      var offset = 0
      while offset < bytes.count {
        try budget.check()
        var end = offset + min(8192, bytes.count - offset)
        if end < bytes.count {
          while end > offset, bytes[end] & 0xC0 == 0x80 {
            end -= 1
          }
        }
        guard let written = try write(bytes[offset..<end]) else { return }
        guard written > 0, written <= end - offset else {
          throw TerminalHostError.failedToWrite(errno: EIO)
        }
        offset += written
      }
    }
  }
#endif
