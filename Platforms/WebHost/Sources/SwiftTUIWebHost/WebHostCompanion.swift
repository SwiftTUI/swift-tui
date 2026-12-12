import Foundation
@_spi(Launch) import SwiftTUIRuntime

/// Attaches transport to existing scene owners; never constructs app state.
package enum WebHostCompanion {
  @MainActor
  package static func start(
    endpoints: [SharedSceneEndpoint], configuration: RuntimeConfiguration,
    server: any WebHostServer = WebHostLoopbackServer(), token: WebHostToken = WebHostToken()
  ) async throws -> SharedSceneCompanionSession {
    let session = try await server.start(
      configuration: WebHostConfig(
        bind: "127.0.0.1", port: configuration.companionPort,
        browserAssetsPath: configuration.browserAssetsPath),
      token: token,
      scenes: endpoints.enumerated().map { index, endpoint in
        .init(
          id: endpoint.descriptor.id, title: endpoint.descriptor.title,
          isDefault: index == 0)
      })
    for endpoint in endpoints {
      let channel = session.channels[endpoint.descriptor.id]!
      let transport = WebSocketHostWireTransport(
        surfaceSize: endpoint.host.surfaceSize, sink: channel,
        announcesDebugBuild: RunLog.isDebugBuild)
      endpoint.host.attachBrowser(transport, isConnected: { transport.isConnected })
      endpoint.input.attachBrowser(
        WebSocketInputReader(
          channel: channel, transport: transport, signalReader: endpoint.browserSignals,
          sharedViewportRequired: true))
      endpoint.resources.runtimeIssueSink = endpoint.resources.runtimeIssueSink.combined(
        with: RuntimeIssueSink { issue in
          // recovery-ok: the run log has the issue, and the transport reports
          // a connection that takes no more records.
          if transport.isConnected { try? transport.notifyRuntimeIssue(issue) }
        })
    }
    return SharedSceneCompanionSession(
      url: session.url(path: "/").absoluteString, stop: { await session.stop() })
  }
}
