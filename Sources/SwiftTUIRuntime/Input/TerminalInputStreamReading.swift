#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(WASILibc)
  import WASILibc
#elseif canImport(ucrt)
  import CRT
#endif

#if canImport(Darwin)
  private func platformRead(
    _ fileDescriptor: Int32,
    _ buffer: UnsafeMutableRawPointer?,
    _ count: Int
  ) -> Int {
    unsafe Darwin.read(fileDescriptor, buffer, count)
  }
#elseif canImport(Glibc)
  private func platformRead(
    _ fileDescriptor: Int32,
    _ buffer: UnsafeMutableRawPointer?,
    _ count: Int
  ) -> Int {
    unsafe Glibc.read(fileDescriptor, buffer, count)
  }
#elseif canImport(ucrt)
  private func platformRead(
    _ fileDescriptor: Int32,
    _ buffer: UnsafeMutableRawPointer?,
    _ count: Int
  ) -> Int {
    Int(unsafe _read(fileDescriptor, buffer, UInt32(count)))
  }
#elseif canImport(WASILibc)
  private func platformRead(
    _ fileDescriptor: Int32,
    _ buffer: UnsafeMutableRawPointer?,
    _ count: Int
  ) -> Int {
    Int(unsafe WASILibc.read(fileDescriptor, buffer, count))
  }
#endif

package enum TerminalInputReadResult: Equatable, Sendable {
  case bytes([UInt8])
  case wouldBlock
  case endOfFile
  case failure(errno: Int32)
}

extension TerminalInputReadResult {
  /// The `errno` of a read that failed, or `nil` for every other result.
  package var failureErrno: Int32? {
    if case .failure(let code) = self { code } else { nil }
  }
}

extension RuntimeIssueMailbox.Contents {
  /// Reports a read that failed, after which the reader ends its stream.
  ///
  /// A terminal whose other end hung up gives `EIO`. That is the end of the
  /// input and not a failure: an attached client that leaves causes it on Linux.
  package func recordInputReadFailure(errno code: Int32?) {
    guard let code, code != EIO else { return }
    record(
      RuntimeIssue(
        severity: .error, code: .Input.readFailed, origin: .system,
        message: "A read of the input failed, so the input of the scene ended.",
        detail: "errno \(code)"))
  }
}

package struct TerminalInputDrainResult: Equatable, Sendable {
  package var bytes: [UInt8]
  package var shouldFinish: Bool
  package var failureErrno: Int32?

  package init(
    bytes: [UInt8],
    shouldFinish: Bool,
    failureErrno: Int32? = nil
  ) {
    self.bytes = bytes
    self.shouldFinish = shouldFinish
    self.failureErrno = failureErrno
  }
}

/// Reads one chunk. Zero bytes from a nonzero request is end of file; a
/// request for no bytes transfers nothing and is not (POSIX read(2): nbyte 0
/// "shall return zero and have no other results"), so it returns `.bytes([])`
/// without reading.
package func readTerminalInputChunk(
  from fileDescriptor: Int32,
  maxBytes: Int
) -> TerminalInputReadResult {
  guard maxBytes > 0 else {
    return .bytes([])
  }
  var bytesRead = 0
  let buffer = unsafe [UInt8](unsafeUninitializedCapacity: maxBytes) { buf, count in
    bytesRead = unsafe platformRead(fileDescriptor, buf.baseAddress, maxBytes)
    count = bytesRead > 0 ? bytesRead : 0
  }

  if bytesRead > 0 {
    return .bytes(buffer)
  }

  if bytesRead == 0 {
    return .endOfFile
  }

  if bytesRead < 0, errno == EAGAIN || errno == EWOULDBLOCK {
    return .wouldBlock
  }

  return .failure(errno: errno)
}

package func drainAvailableTerminalInput(
  from fileDescriptor: Int32,
  maxBytesPerRead: Int,
  maxBytesPerDrain: Int = .max
) -> TerminalInputDrainResult {
  // A non-positive budget can drain nothing; it neither finishes the stream
  // nor repeats empty reads.
  guard maxBytesPerRead > 0, maxBytesPerDrain > 0 else {
    return TerminalInputDrainResult(bytes: [], shouldFinish: false)
  }
  var input: [UInt8] = []

  // Yield to the decoder and suspension gate even under a continuous
  // paste. A readable descriptor causes another readiness callback.
  while input.count < maxBytesPerDrain {
    switch readTerminalInputChunk(
      from: fileDescriptor,
      maxBytes: min(maxBytesPerRead, maxBytesPerDrain - input.count)
    ) {
    case .bytes(let bytes):
      input.append(contentsOf: bytes)
    case .wouldBlock:
      return TerminalInputDrainResult(
        bytes: input,
        shouldFinish: false
      )
    case .endOfFile:
      return TerminalInputDrainResult(
        bytes: input,
        shouldFinish: true
      )
    case .failure(let failureErrno):
      return TerminalInputDrainResult(
        bytes: input,
        shouldFinish: true,
        failureErrno: failureErrno
      )
    }
  }
  return TerminalInputDrainResult(bytes: input, shouldFinish: false)
}

/// A Win32 code is unsigned. In particular, access denied (5) has the same
/// numeric value as POSIX EIO and must not be swallowed as a hangup.
struct WindowsConsoleReadError: Error, Equatable {
  let code: UInt32

  var result: TerminalInputReadResult {
    switch code {
    // INVALID_HANDLE, HANDLE_EOF, BROKEN_PIPE, NO_DATA, PIPE_NOT_CONNECTED,
    // DEVICE_NOT_CONNECTED.
    case 6, 38, 109, 232, 233, 1167: return .endOfFile
    default: return .failure(errno: Int32(bitPattern: code))
    }
  }
}

extension TerminalInputReadResult {
  static func windowsConsole(
    _ read: () throws(WindowsConsoleReadError) -> [UInt8]
  ) -> Self {
    do {
      let bytes = try read()
      return bytes.isEmpty ? .wouldBlock : .bytes(bytes)
    } catch {
      // recovery-reported: input.readFailed
      return error.result
    }
  }

  func reportWindowsReadFailure(to issues: RuntimeIssueMailbox.Contents) {
    guard case .failure(let code) = self else { return }
    issues.record(
      RuntimeIssue(
        severity: .error, code: .Input.readFailed, origin: .system,
        message: "A read of the input failed, so the input of the scene ended.",
        detail: "Win32 error \(UInt32(bitPattern: code))"))
  }
}
