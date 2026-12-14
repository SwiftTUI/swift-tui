import Foundation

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

#if os(Windows)
  import WinSDK
#endif

/// Opens an anonymous pipe with the platform's spelling: POSIX `pipe(2)`, or
/// the Windows CRT `_pipe` in binary mode with a pipe-buffer-sized reserve
/// (Windows plan, Stage 6 item 3). `descriptors` receives `[read, write]`;
/// returns 0 on success, matching `pipe(2)`.
///
/// `nonblockingRead` marks the read end `O_NONBLOCK` on POSIX — the shape
/// the dispatch-source reader arm needs. Windows CRT pipes have no
/// nonblocking mode (and the Windows polling reader never needs one), so
/// the flag is a no-op there; suites that depend on nonblocking semantics
/// at runtime are POSIX-gated separately.
@_spi(Testing) public func openTestPipe(
  _ descriptors: inout [Int32],
  nonblockingRead: Bool = false
) -> Int32 {
  #if os(Windows)
    unsafe _pipe(&descriptors, 4096, _O_BINARY)
  #else
    let result = unsafe pipe(&descriptors)
    guard result == 0 else { return result }
    if nonblockingRead {
      let flags = fcntl(descriptors[0], F_GETFL)
      guard flags >= 0, fcntl(descriptors[0], F_SETFL, flags | O_NONBLOCK) >= 0 else {
        return -1
      }
    }
    return 0
  #endif
}

/// Closes a descriptor opened by `openTestPipe`, spelled per platform: POSIX
/// `close(2)`, or the Windows CRT `_close` — the bare `close` alias is
/// deprecated in ucrt and warns on every call site (Windows plan, Stage 6
/// item 11). Returns 0 on success, matching `close(2)`.
@_spi(Testing) @discardableResult public func closeTestDescriptor(
  _ descriptor: Int32
) -> Int32 {
  #if os(Windows)
    _close(descriptor)
  #else
    close(descriptor)
  #endif
}

/// Sleeps the calling thread, spelled per platform: POSIX `usleep`, or the
/// Windows `Sleep` millisecond API (rounded up so a nonzero request never
/// becomes a zero-length yield).
@_spi(Testing) public func testSleep(microseconds: UInt32) {
  #if os(Windows)
    Sleep(testSleepMilliseconds(microseconds: microseconds))
  #else
    _ = usleep(microseconds)
  #endif
}

/// The Windows `Sleep` argument for a ``testSleep(microseconds:)`` request:
/// whole milliseconds rounded up, and at least one. Exact across the whole
/// `UInt32` range (`UInt32.max` microseconds is 4,294,968 ms). Kept outside
/// the platform branch so every platform can test it.
package func testSleepMilliseconds(microseconds: UInt32) -> UInt32 {
  let (milliseconds, remainder) = microseconds.quotientAndRemainder(dividingBy: 1000)
  return max(1, remainder == 0 ? milliseconds : milliseconds + 1)
}

/// Captures writes to a descriptor without a pipe's capacity limit.
/// Windows FileHandle cannot lend its handle as a CRT descriptor.
package final class TestOutputFile {
  private let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  package let descriptor: Int32

  package init() throws {
    #if canImport(ucrt)
      var fd: CInt = -1
      let code = url.path.withCString(encodedAs: UTF16.self) {
        unsafe _wsopen_s(
          &fd, $0, _O_WRONLY | _O_BINARY | _O_CREAT | _O_EXCL, _SH_DENYNO, _S_IREAD | _S_IWRITE)
      }
      guard code == 0 else { throw CocoaError(.fileWriteUnknown) }
    #else
      let fd = url.path.withCString { unsafe open($0, O_WRONLY | O_CREAT | O_EXCL, 0o600) }
      guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
    #endif
    descriptor = fd
  }

  package func text() throws -> String {
    try String(contentsOf: url, encoding: .utf8)
  }

  deinit {
    closeTestDescriptor(descriptor)
    // recovery-ok: the capture is closed and its unique temporary path is never reused.
    try? FileManager.default.removeItem(at: url)
  }
}
