import Foundation
@_spi(Runners) import SwiftTUIRuntime
import Testing

@testable import SwiftTUIWebHost

/// The issues of the web host go to the run log: a listener has no scene, and
/// the connection that failed cannot carry the report.
@Suite("The issues of the web host", .serialized)
struct WebHostIssueTests {
  @Test("a refused request is reported once for each reason, without the token")
  func requests() async throws {
    let log = try await reports {
      try await withServer { session in
        for _ in 0..<3 {
          let (_, response) = try await serverData(
            from: session.url(path: "/", includeToken: false))
          #expect(try statusCode(from: response) == 403)
        }
        let (_, upgrade) = try await serverData(from: session.url(path: "/ws/scene/main"))
        #expect(try statusCode(from: upgrade) == 400)
        let (_, missing) = try await serverData(from: session.url(path: "/favicon.ico"))
        #expect(try statusCode(from: missing) == 404)
        #expect(
          try WebSocketTestClient.requestUpgradeStatus(
            to: session.webSocketURL, headers: [("Origin", "http://elsewhere.test")]) == 403)
        #expect(
          try WebSocketTestClient.requestUpgradeStatus(
            to: session.webSocketURL, headers: [("Host", "second")]) == 400)
      }
    }
    #expect(log.reasons == ["wrongToken", "malformedUpgrade", "foreignOrigin", "duplicateHeader"])
    #expect(!log.text.contains("test-token"))
    #expect(log.text.contains("occurred 2 more times"), "\(log.text)")
  }

  @Test("a connection that breaks the protocol is closed and reported")
  func connections() async throws {
    let log = try await reports {
      try await withServer { session in
        let large = try WebSocketTestClient.connect(to: session.webSocketURL)
        try large.sendFrameHeaderClaiming(
          declaredLength: UInt64(WebHostLoopbackServer.maxMessageBytes) + 1, opcode: 0x2)
        #expect(try large.receiveFrame().opcode == 0x8)
        large.close()
        let broken = try WebSocketTestClient.connect(to: session.webSocketURL)
        try broken.sendFrame(opcode: 0x3, fin: true, payload: [])
        #expect(try broken.receiveFrame().opcode == 0x8)
        broken.close()
      }
    }
    #expect(log.reasons == ["oversizedMessage", "protocolViolation"])
  }

  @Test("a client that only connects, or closes as it should, is not an issue")
  func ordinaryClients() async throws {
    let log = try await reports {
      try await withServer { session in
        let webSocket = try WebSocketTestClient.connect(to: session.webSocketURL)
        try webSocket.sendFrame(opcode: 0x8, fin: true, payload: [0x03, 0xE8])
        #expect(try webSocket.receiveFrame().opcode == 0x8)
        webSocket.close()
      }
    }
    #expect(log.text.isEmpty, "\(log.text)")
  }

  @Test("the head parser says why it refuses")
  func heads() {
    func reason(_ text: String) -> WebHostRejection? {
      do throws(WebHostRejection) {
        _ = try WebHostHTTPRequestHead.parse(headBytes: Array(text.utf8))
        return nil
      } catch { return error }
    }
    #expect(reason("GET / HTTP/1.1\r\nHost: a\r\n\r\n") == nil)
    #expect(reason("GET / HTTP/2\r\nHost: a\r\n\r\n") == .malformedRequest)
    #expect(reason("GET / HTTP/1.1\r\nHost a\r\n\r\n") == .malformedHeader)
    #expect(reason("GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n") == .duplicateHeader)
    #expect(reason("GET / HTTP/1.1\r\n\r\n") == .missingHost)
  }
}

struct WebHostReports {
  var text: String

  /// The reasons of the first reports, in order.
  var reasons: [String] {
    text.split(separator: "\n").compactMap { line in
      guard line.contains("[webHost."), !line.contains(" more time"),
        let reason = line.firstMatch(of: /\(([A-Za-z]+)\)/)
      else { return nil }
      return String(reason.1)
    }
  }
}

/// What `body` reports to the run log, with the repeat counts.
func reports(of body: () async throws -> Void) async throws -> WebHostReports {
  let pipe = Pipe()
  let log = RunLog(files: nil, standardError: pipe.fileHandleForWriting.fileDescriptor)
  try await RunLog.$substitute.withValue(log) { try await body() }
  log.finishRun()
  try pipe.fileHandleForWriting.close()
  return WebHostReports(
    text: String(
      decoding: try pipe.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self))
}
