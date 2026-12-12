// Excluded from Windows builds (Windows plan, Stage 6 item 3): exercises a
// POSIX-only subsystem whose modules build empty (or not at all) on Windows.
#if !os(Windows)

  import Foundation
  import SwiftTUIPlatformIO
  @_spi(Testing) import SwiftTUITestSupport
  import Testing

  @testable import SwiftTUICLIAttach
  @testable import SwiftTUITerminalCLI

  #if canImport(Darwin)
    import Darwin
  #elseif canImport(Glibc)
    import Glibc
  #endif

  @Suite(.serialized)
  struct SocketDiscoveryTests {

    #if os(Linux)
      @Test("a saturated Unix listener is discovered promptly and never unlinked")
      func fullAcceptBacklog() async throws {
        let appName = uniqueAppName()
        let server = makeServer(appName: appName, identifier: "saturated")
        let directory = (server.socketPath as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
          atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let listener = sceneSocket()
        try #require(listener >= 0)
        defer { sceneClose(listener) }
        var address = try #require(sceneSocketAddress(for: server.socketPath))
        try #require(sceneBind(listener, &address) == 0)
        try #require(sceneListen(listener, 1) == 0)
        var clients: [Int32] = []
        defer { for client in clients { sceneClose(client) } }
        var saturated = false
        for _ in 0..<32 {
          let client = sceneSocket()
          try #require(client >= 0)
          clients.append(client)
          try #require(fcntl(client, F_SETFL, O_NONBLOCK) == 0)
          if sceneConnect(client, &address) != 0 {
            #expect(errno == EAGAIN)
            saturated = true
            break
          }
        }
        try #require(saturated)
        let start = ContinuousClock.now
        let instances = SocketClient.discoverInstances(appName: appName)
        #expect(start.duration(to: .now) < .seconds(1))
        #expect(instances.map(\.identifier) == ["saturated"])
        #expect(FileManager.default.fileExists(atPath: server.socketPath))
        do {
          try await server.run()
          Issue.record("Expected occupied listener rejection")
        } catch let error as SceneDiscoveryServerError {
          guard case .identifierAlreadyInUse = error else {
            Issue.record("Unexpected error: \(error)")
            return
          }
        }
        #expect(FileManager.default.fileExists(atPath: server.socketPath))
      }
    #endif

    @Test("a server that can accept nothing more says why")
    func failedAccept() async throws {
      let server = SceneDiscoveryServer(
        appName: uniqueAppName(), identifier: "failed-accept", sceneProvider: { [] },
        attachHandler: { _ in .error("unsupported") },
        accept: { _ in
          errno = EMFILE
          return -1
        })
      let path = server.socketPath
      do {
        try await server.run(onReady: {
          let client = sceneSocket()
          defer { sceneClose(client) }
          guard var address = sceneSocketAddress(for: path) else { return }
          #expect(sceneConnect(client, &address) == 0)
        })
        Issue.record("the server ended without an error")
      } catch SceneDiscoveryServerError.failedToAccept(let failure) {
        #expect(failure == EMFILE)
      }
      #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test("companion discovery restricts bearer URLs to an owner-only socket")
    func companionURLDiscovery() async throws {
      let url = "http://127.0.0.1:9134/?token=fixture-token&renderer=canvas"
      let server = SceneDiscoveryServer(
        appName: uniqueAppName(), identifier: "companion",
        sceneProvider: { [] }, companionURL: url, attachHandler: { _ in .error("unsupported") })
      let task = await startServer(server)
      defer { task.cancel() }
      var status = stat()
      #expect(server.socketPath.withCString { unsafe lstat($0, &status) } == 0)
      #expect(status.st_mode & 0o777 == 0o600)
      #expect(
        try sendListRequest(socketPath: server.socketPath, request: "COMPANION\n") == "OK \(url)\n")
      task.cancel()
      _ = try? await task.value
      #expect(!FileManager.default.fileExists(atPath: server.socketPath))
    }

    @Test("STUI-512: discovery returns every scene in a response larger than 64 KiB")
    func largeSceneList() async throws {
      let scenes = (0..<1200).map {
        SceneInfo(
          id: .init("scene-\($0)"), title: "Scene \($0) with a descriptive title",
          ptyPath: "/dev/pts/\($0)", isAttached: false)
      }
      let server = SceneDiscoveryServer(
        appName: uniqueAppName(), identifier: "large",
        sceneProvider: { scenes }, attachHandler: { _ in .error("unsupported") })
      let task = await startServer(server)
      defer { task.cancel() }
      let response = try sendListRequest(socketPath: server.socketPath, request: "LIST\n")
      #expect(response.utf8.count > 65536)
      #expect(response.hasSuffix("\n"))
      let decoded = try JSONDecoder().decode(
        [SceneInfo].self, from: Data(response.dropFirst(3).utf8))
      #expect(decoded.map(\.id) == scenes.map(\.id))
      task.cancel()
      _ = try? await task.value
    }

    @Test("Duplicate live instance identifiers are rejected")
    func duplicateIdentifiersRejected() async throws {
      let appName = uniqueAppName()
      let identifier = "shared"

      let firstServer = makeServer(appName: appName, identifier: identifier)
      let firstTask = await startServer(firstServer)
      defer {
        firstTask.cancel()
      }

      let secondServer = makeServer(appName: appName, identifier: identifier)
      let secondTask = Task {
        try await secondServer.run()
      }

      do {
        try await secondTask.value
        Issue.record("Expected duplicate instance startup to fail")
      } catch let error as SceneDiscoveryServerError {
        switch error {
        case .identifierAlreadyInUse(let path):
          #expect(path == firstServer.socketPath)
        default:
          Issue.record("Unexpected discovery server error: \(error)")
        }
      }

      let response = try sendListRequest(
        socketPath: firstServer.socketPath,
        request: "LIST\n"
      )
      #expect(response.hasPrefix("OK "))

      firstTask.cancel()
      _ = try? await firstTask.value
    }

    @Test("Stale socket paths are replaced on startup")
    func staleSocketPathsReplaced() async throws {
      let appName = uniqueAppName()
      let identifier = "stale"
      let server = makeServer(appName: appName, identifier: identifier)

      try FileManager.default.createDirectory(
        atPath: (server.socketPath as NSString).deletingLastPathComponent,
        withIntermediateDirectories: true
      )
      let staleFD = sceneSocket()
      #expect(staleFD >= 0)

      var addr = try #require(sceneSocketAddress(for: server.socketPath))

      let bindResult = sceneBind(staleFD, &addr)
      #expect(bindResult == 0)
      sceneClose(staleFD)

      let task = await startServer(server)
      defer {
        task.cancel()
      }

      let response = try sendListRequest(
        socketPath: server.socketPath,
        request: "LIST\n"
      )
      #expect(response.hasPrefix("OK "))

      task.cancel()
      _ = try? await task.value
    }

    @Test("Most recent instance selection uses socket timestamps")
    func mostRecentSelectionUsesTimestamps() async throws {
      let appName = uniqueAppName()

      let firstServer = makeServer(appName: appName, identifier: "first")
      let firstTask = await startServer(firstServer)
      defer { firstTask.cancel() }

      let secondServer = makeServer(appName: appName, identifier: "second")
      let secondTask = await startServer(secondServer)
      defer { secondTask.cancel() }

      // Make "most recent" deterministic by stamping the socket modification
      // times explicitly, instead of relying on a wall-clock sleep between the
      // two server starts to produce distinct timestamps.
      let now = Date()
      try FileManager.default.setAttributes(
        [.modificationDate: now.addingTimeInterval(-2)],
        ofItemAtPath: firstServer.socketPath
      )
      try FileManager.default.setAttributes(
        [.modificationDate: now],
        ofItemAtPath: secondServer.socketPath
      )

      let instances = SocketClient.discoverInstances(appName: appName)
      #expect(instances.map(\.identifier) == ["first", "second"])

      let selected = try TerminalRunner.selectInstance(
        appName: appName,
        selector: .mostRecent
      )
      #expect(selected.identifier == "second")

      firstTask.cancel()
      secondTask.cancel()
      _ = try? await firstTask.value
      _ = try? await secondTask.value
    }

    @Test("Server shutdown removes its socket path")
    func shutdownRemovesSocketPath() async throws {
      let appName = uniqueAppName()
      let server = makeServer(appName: appName, identifier: "cleanup")
      let task = await startServer(server)

      #expect(FileManager.default.fileExists(atPath: server.socketPath))

      task.cancel()
      // `run()` unlinks the socket path in its `defer` before returning, so once
      // the task completes the path is already gone — no polling needed.
      _ = try? await task.value
      #expect(!FileManager.default.fileExists(atPath: server.socketPath))
    }

    @Test("Socket writes return EPIPE instead of raising SIGPIPE")
    func socketWritesReturnEPipeInsteadOfSigPipe() throws {
      var descriptors = [Int32](repeating: -1, count: 2)
      let status = descriptors.withUnsafeMutableBufferPointer { buffer in
        unsafe socketpair(AF_UNIX, streamSocketType(), 0, buffer.baseAddress)
      }
      #expect(status == 0)
      defer {
        if descriptors[0] >= 0 {
          sceneClose(descriptors[0])
        }
        if descriptors[1] >= 0 {
          sceneClose(descriptors[1])
        }
      }

      sceneClose(descriptors[1])
      descriptors[1] = -1

      errno = 0
      let bytesWritten = "LIST\n".withCString { pointer in
        unsafe sceneWrite(descriptors[0], pointer, unsafe strlen(pointer))
      }

      #expect(bytesWritten == -1)
      #expect(errno == EPIPE || errno == ECONNRESET)
    }
  }

  private func makeServer(appName: String, identifier: String) -> SceneDiscoveryServer {
    SceneDiscoveryServer(
      appName: appName,
      identifier: identifier,
      sceneProvider: {
        [
          SceneInfo(
            id: "primary",
            title: "Primary",
            ptyPath: nil,
            isAttached: true
          )
        ]
      },
      attachHandler: { _ in
        .error("unsupported")
      }
    )
  }

  private func sendListRequest(
    socketPath: String,
    request: String
  ) throws(SocketClientError) -> String {
    try SocketClient.sendRequest(
      socketPath: socketPath,
      request: request,
      timeoutMilliseconds: 5_000
    )
  }

  /// Starts `server` and returns once it is bound and listening.
  ///
  /// `run(onReady:)` fires the readiness callback at the exact instant a client
  /// connect would succeed, so the test `await`s that signal directly instead of
  /// polling the socket under a timeout.
  private func startServer(_ server: SceneDiscoveryServer) async -> Task<Void, any Error> {
    let ready = AsyncEvent()
    let task = Task {
      try await server.run(onReady: { ready.fire() })
    }
    await ready.wait()
    return task
  }

  private func uniqueAppName() -> String {
    "swifttuiscenes-tests-\(UUID().uuidString)"
  }

  private func streamSocketType() -> Int32 {
    #if canImport(Darwin)
      SOCK_STREAM
    #elseif canImport(Glibc)
      Int32(SOCK_STREAM.rawValue)
    #endif
  }

#endif
