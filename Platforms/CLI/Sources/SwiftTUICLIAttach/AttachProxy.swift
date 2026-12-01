#if !canImport(WASILibc) && !os(Windows)

  import SwiftTUIPlatformIO
  import SwiftTUIVendorUnixSignals

  #if canImport(Darwin)
    import Darwin
  #elseif canImport(Glibc)
    import Glibc
  #endif

  enum AttachProxyError: Error, CustomStringConvertible {
    case failedToOpenSlave(path: String, errno: Int32)
    case failedToSetRawMode(errno: Int32)

    var description: String {
      switch self {
      case .failedToOpenSlave(let path, let errno):
        "Failed to open pty slave \(path): \(unsafe String(cString: strerror(errno)))"
      case .failedToSetRawMode(let errno):
        "Failed to set raw mode: \(unsafe String(cString: strerror(errno)))"
      }
    }
  }

  package enum AttachProxy {
    /// Proxy the current terminal's stdio to a pty slave.
    ///
    /// This puts the current terminal into raw mode, forwards stdin to the slave,
    /// forwards slave output to stdout, and relays SIGWINCH.
    /// Returns when the slave closes or the task is cancelled.
    @MainActor
    package static func run(slavePath: String) async throws {
      let slaveFD = sceneOpen(slavePath, O_RDWR | O_NOCTTY | O_NONBLOCK)
      guard slaveFD >= 0 else {
        throw AttachProxyError.failedToOpenSlave(
          path: slavePath,
          errno: errno
        )
      }
      defer { sceneClose(slaveFD) }

      // Reopening a Darwin PTY slave can restore canonical defaults. Configure
      // the remote transport endpoint before the scene starts emitting bytes;
      // JSON mode deliberately does not acquire terminal screen ownership.
      var slaveAttributes = termios()
      guard unsafe tcgetattr(slaveFD, &slaveAttributes) == 0 else {
        throw AttachProxyError.failedToSetRawMode(errno: errno)
      }
      unsafe cfmakeraw(&slaveAttributes)
      guard unsafe tcsetattr(slaveFD, TCSANOW, &slaveAttributes) == 0 else {
        throw AttachProxyError.failedToSetRawMode(errno: errno)
      }

      sceneConfigureNoSigPipe(STDOUT_FILENO)

      // Set the slave's window size to match the current terminal
      syncWindowSize(from: STDOUT_FILENO, to: slaveFD)

      // Save current terminal attributes and enter raw mode
      var savedAttrs = termios()
      guard unsafe tcgetattr(STDIN_FILENO, &savedAttrs) == 0 else {
        throw AttachProxyError.failedToSetRawMode(errno: errno)
      }

      let signals = await UnixSignalsSequence(trapping: [
        .sigwinch, .sigterm, .sighup, .sigint, .sigquit,
      ])
      let reset =
        "\u{1B}[?2026l\u{1B}[?1003l\u{1B}[?1002l\u{1B}[?1016l\u{1B}[?1006l"
        + "\u{1B}[<u\u{1B}[?2004l\u{1B}[?25h\u{1B}[0m\u{1B}[?1049l"
      CrashSignalHandler.install(
        for: CrashSignalHandler.fatalSignals,
        reset: .init(
          outputFileDescriptor: STDOUT_FILENO, resetBytes: Array(reset.utf8),
          termiosFileDescriptor: STDIN_FILENO, savedTermios: savedAttrs))
      defer { CrashSignalHandler.uninstall() }

      let flags = fcntl(STDOUT_FILENO, F_GETFL)
      guard flags >= 0, fcntl(STDOUT_FILENO, F_SETFL, flags | O_NONBLOCK) == 0 else {
        throw AttachProxyError.failedToSetRawMode(errno: errno)
      }
      defer { _ = fcntl(STDOUT_FILENO, F_SETFL, flags) }
      var rawAttrs = savedAttrs
      unsafe cfmakeraw(&rawAttrs)
      guard unsafe tcsetattr(STDIN_FILENO, TCSANOW, &rawAttrs) == 0 else {
        throw AttachProxyError.failedToSetRawMode(errno: errno)
      }
      defer { _ = unsafe tcsetattr(STDIN_FILENO, TCSANOW, &savedAttrs) }

      let interrupted = await withTaskGroup(of: Bool.self) { group in
        group.addTask {
          forward(from: STDIN_FILENO, to: slaveFD)
          return false
        }
        group.addTask {
          forward(from: slaveFD, to: STDOUT_FILENO)
          return false
        }
        group.addTask {
          for await signal in signals {
            guard signal == .sigwinch else { return true }
            syncWindowSize(from: STDOUT_FILENO, to: slaveFD)
          }
          return false
        }
        let interrupted = await group.next() ?? false
        group.cancelAll()
        return interrupted
      }
      if interrupted || Task.isCancelled {
        reset.utf8CString.withUnsafeBufferPointer { buffer in
          _ = unsafe sceneWrite(STDOUT_FILENO, buffer.baseAddress!, buffer.count - 1)
        }
      }
    }

    /// Nonblocking writes let a termination signal join both pumps even if the
    /// remote PTY or the local terminal stops accepting output.
    private static func forward(from input: Int32, to output: Int32) {
      var buffer = [UInt8](repeating: 0, count: 4096)
      var offset = 0
      var count = 0
      while !Task.isCancelled {
        let reading = offset == count
        var fd = pollfd(
          fd: reading ? input : output, events: Int16(reading ? POLLIN : POLLOUT), revents: 0)
        let ready = unsafe poll(&fd, 1, 100)
        if ready < 0, errno != EINTR { return }
        guard ready > 0 else { continue }
        let transferred: Int
        if reading {
          transferred = unsafe sceneRead(input, &buffer, buffer.count)
          if transferred > 0 {
            offset = 0
            count = transferred
          }
        } else {
          transferred = buffer.withUnsafeBufferPointer { bytes in
            unsafe sceneWrite(output, bytes.baseAddress!.advanced(by: offset), count - offset)
          }
          if transferred > 0 { offset += transferred }
        }
        if transferred == 0 { return }
        if transferred < 0, errno != EINTR, errno != EAGAIN, errno != EWOULDBLOCK { return }
      }
    }

    private static func syncWindowSize(
      from sourceFD: Int32,
      to targetFD: Int32
    ) {
      var ws = winsize()
      guard unsafe ioctl(sourceFD, UInt(TIOCGWINSZ), &ws) == 0 else {
        return
      }
      _ = unsafe ioctl(targetFD, UInt(TIOCSWINSZ), &ws)
    }
  }
#endif
