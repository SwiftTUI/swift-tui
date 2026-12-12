// The reader of a descriptor is the POSIX one; Windows reads the console.
#if !os(Windows)
  import Testing

  @testable import SwiftTUIRuntime

  #if canImport(Darwin)
    import Darwin
  #elseif canImport(Glibc)
    import Glibc
  #endif

  /// What an input reader does when a read fails.
  @MainActor
  @Suite
  struct InputReadFailureTests {
    @Test("a read that fails ends both input streams", arguments: [false, true])
    func readFailure(keysOnly: Bool) async throws {
      let descriptor = try makeResetConnection()
      defer { _ = close(descriptor) }
      let reader = InputReader(fileDescriptor: descriptor)
      var count = 0
      if keysOnly {
        for await _ in reader.events() { count += 1 }
      } else {
        for await _ in reader.inputEvents() { count += 1 }
      }
      #expect(count == 0)
      #expect(reader.liveReadSourceCount == 0)
    }
  }

  /// One end of a TCP connection whose other end was reset. Each read of it
  /// fails with `ECONNRESET`.
  private func makeResetConnection() throws -> Int32 {
    #if canImport(Darwin)
      let stream = SOCK_STREAM
    #else
      let stream = Int32(SOCK_STREAM.rawValue)
    #endif
    let listener = socket(AF_INET, stream, 0)
    try #require(listener >= 0)
    defer { _ = close(listener) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let isListening = withUnsafeMutablePointer(to: &address) { pointer in
      unsafe pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
        unsafe bind(listener, pointer, length) == 0 && listen(listener, 1) == 0
          && getsockname(listener, pointer, &length) == 0
      }
    }
    try #require(isListening)
    let client = socket(AF_INET, stream, 0)
    try #require(client >= 0)
    let isConnected = withUnsafePointer(to: &address) { pointer in
      unsafe pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
        unsafe connect(client, pointer, length) == 0
      }
    }
    try #require(isConnected)
    let accepted = unsafe accept(listener, nil, nil)
    try #require(accepted >= 0)
    var reset = linger(l_onoff: 1, l_linger: 0)
    let isSet = unsafe setsockopt(
      accepted, SOL_SOCKET, SO_LINGER, &reset, socklen_t(MemoryLayout<linger>.size))
    try #require(isSet == 0)
    _ = close(accepted)
    let flags = fcntl(client, F_GETFL)
    try #require(fcntl(client, F_SETFL, flags | O_NONBLOCK) == 0)
    return client
  }
#endif
