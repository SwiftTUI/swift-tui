#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

package func terminalClipboardSequence(for text: String) -> String {
  "\u{1B}]52;c;\(StyleTransportBase64.encode(Array(text.utf8)))\u{07}"
}

#if os(macOS) || os(Linux)
  func readCommandOutput(
    _ command: String, arguments: [String] = []
  ) throws(ClipboardFailure) -> String {
    try runClipboardCommand(command, arguments: arguments, input: nil)
  }

  /// Use an absolute executable and explicit argv. Text travels only on a
  /// pipe. No child inherits the terminal as stdin, stdout or stderr.
  @discardableResult
  func runClipboardCommand(
    _ command: String, arguments: [String], input: String?,
    timeout: Duration = .seconds(3)
  ) throws(ClipboardFailure) -> String {
    let writing = input != nil
    let deadline = ContinuousClock.now + timeout
    if let input, input.utf8.count > TerminalClipboardTransfer.maximumBytes {
      throw ClipboardFailure(.overWireBudget)
    }

    var descriptors = [Int32](repeating: -1, count: 2)
    guard unsafe pipe(&descriptors) == 0 else {
      throw ClipboardFailure(.commandFailed, detail: "pipe: errno \(errno)")
    }
    var parent = descriptors[writing ? 1 : 0]
    var child = descriptors[writing ? 0 : 1]
    defer {
      if parent >= 0 { _ = close(parent) }
      if child >= 0 { _ = close(child) }
    }
    guard parent > STDERR_FILENO, child > STDERR_FILENO else {
      throw ClipboardFailure(.commandFailed)
    }
    let flags = fcntl(parent, F_GETFL)
    guard flags >= 0, fcntl(parent, F_SETFL, flags | O_NONBLOCK) == 0,
      fcntl(parent, F_SETFD, FD_CLOEXEC) == 0, fcntl(child, F_SETFD, FD_CLOEXEC) == 0
    else { throw ClipboardFailure(.commandFailed, detail: "fcntl: errno \(errno)") }

    #if canImport(Darwin)
      var actions: posix_spawn_file_actions_t?
    #else
      var actions = unsafe posix_spawn_file_actions_t()
    #endif
    let initialization = unsafe posix_spawn_file_actions_init(&actions)
    guard initialization == 0 else {
      throw ClipboardFailure(.commandFailed, detail: "posix_spawn: errno \(initialization)")
    }
    defer { _ = unsafe posix_spawn_file_actions_destroy(&actions) }
    let target = writing ? STDIN_FILENO : STDOUT_FILENO
    guard unsafe posix_spawn_file_actions_addclose(&actions, parent) == 0,
      unsafe posix_spawn_file_actions_adddup2(&actions, child, target) == 0,
      unsafe posix_spawn_file_actions_addclose(&actions, child) == 0
    else { throw ClipboardFailure(.commandFailed) }
    for descriptor in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] where descriptor != target {
      let result = "/dev/null".withCString { path in
        unsafe posix_spawn_file_actions_addopen(
          &actions, descriptor, path, descriptor == STDIN_FILENO ? O_RDONLY : O_WRONLY, 0)
      }
      guard result == 0 else { throw ClipboardFailure(.commandFailed) }
    }

    var argv: [UnsafeMutablePointer<CChar>?] = unsafe ([command] + arguments).map { argument in
      argument.withCString { unsafe strdup($0) }
    }
    unsafe argv.append(nil)
    defer {
      for index in 0..<(unsafe argv.count) {
        if let pointer = unsafe argv[index] { unsafe free(pointer) }
      }
    }
    var pid = pid_t()
    let result = argv.withUnsafeMutableBufferPointer { buffer -> Int32 in
      guard let base = buffer.baseAddress, let executable = unsafe base[0] else { return ENOENT }
      return unsafe posix_spawn(&pid, executable, &actions, nil, base, environ)
    }
    guard result == 0 else {
      throw ClipboardFailure(.commandFailed, detail: "\(command): posix_spawn: errno \(result)")
    }
    _ = close(child)
    child = -1
    var reaped = false
    defer {
      if !reaped {
        _ = kill(pid, SIGKILL)
        while waitpid(pid, nil, 0) < 0 && errno == EINTR {}
      }
    }
    let output = try transferClipboardBytes(parent, input: input, deadline: deadline)
    _ = close(parent)
    parent = -1

    var status: Int32 = 0
    while true {
      let waited = unsafe waitpid(pid, &status, WNOHANG)
      if waited == pid {
        reaped = true
        break
      }
      if waited < 0 && errno != EINTR {
        if errno == ECHILD { reaped = true }
        throw ClipboardFailure(.commandFailed, detail: "\(command): waitpid: errno \(errno)")
      }
      guard ContinuousClock.now < deadline else { throw ClipboardFailure(.timedOut) }
      _ = poll(nil, 0, 5)
    }
    guard status == 0 else {
      throw ClipboardFailure(.commandFailed, detail: "\(command): wait status \(status)")
    }
    return output
  }

  private func transferClipboardBytes(
    _ descriptor: Int32, input: String?, deadline: ContinuousClock.Instant
  ) throws(ClipboardFailure) -> String {
    let writing = input != nil
    var bytes = input.map { Array($0.utf8) } ?? []
    var offset = 0
    var buffer = [UInt8](repeating: 0, count: 8192)
    var readiness = pollfd(fd: descriptor, events: Int16(writing ? POLLOUT : POLLIN), revents: 0)
    while !writing || offset < bytes.count {
      guard ContinuousClock.now < deadline else { throw ClipboardFailure(.timedOut) }
      let ready = unsafe poll(&readiness, 1, 20)
      if ready == 0 || (ready < 0 && errno == EINTR) { continue }
      guard ready > 0 else { throw ClipboardFailure(.commandFailed) }
      let count: Int
      if writing {
        count = bytes.withUnsafeBytes { raw in
          unsafe terminalPlatformWrite(
            descriptor, raw.baseAddress?.advanced(by: offset), raw.count - offset)
        }
      } else {
        count = unsafe read(descriptor, &buffer, buffer.count)
        if count == 0 { break }
      }
      if count < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) { continue }
      guard count > 0 else { throw ClipboardFailure(.commandFailed) }
      offset += count
      guard offset <= TerminalClipboardTransfer.maximumBytes else {
        throw ClipboardFailure(.overWireBudget)
      }
      if !writing { bytes.append(contentsOf: buffer.prefix(count)) }
    }
    if writing { return "" }
    guard let text = String(validating: bytes, as: UTF8.self) else {
      throw ClipboardFailure(.transport, detail: "Clipboard was not valid UTF-8.")
    }
    return text
  }
#endif
