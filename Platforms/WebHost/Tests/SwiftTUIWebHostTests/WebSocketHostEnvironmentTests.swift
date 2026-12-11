import Foundation
@_spi(Runners) import SwiftTUI
import SwiftTUITestSupport
import Testing

@testable import SwiftTUIWebHost

/// What a view learns about a browser host that a server process shows.
@MainActor
@Suite struct WebSocketHostEnvironmentTests {
  @Test("a WebSocket browser host gives its style, its cell size and its pointer")
  func browserHostValues() throws {
    let host = WebSocketHostWireTransport(
      surfaceSize: .init(width: 20, height: 3), sink: DiscardingSink())
    var reading = try #require(try HostEnvironmentReading.afterOneFrame(on: host))
    #expect(reading.size == .init(width: 20, height: 3))
    #expect(reading.appearance == .fallback)
    #expect(reading.theme == nil)
    #expect(reading.cellPixelMetrics == .estimated)
    // No browser has described its pointer yet.
    #expect(reading.pointer == .cellOnly)
    #expect(reading.backgroundInk == TerminalAppearance.fallback.backgroundColor)

    let appearance = TerminalAppearance(
      foregroundColor: try .hex("#102030"), backgroundColor: try .hex("#F0E8D8"),
      tintColor: try .hex("#A01050"), source: .override)
    let theme = Theme(background: try .hex("#203040"), tint: try .hex("#FFB000"))
    host.updateStyle(.init(appearance: appearance, theme: theme))
    host.updateSurfaceSize(
      .init(width: 22, height: 4), cellPixelSize: .init(width: 9, height: 21))
    reading = try #require(try HostEnvironmentReading.afterOneFrame(on: host))
    let cells = CellPixelMetrics(width: 9, height: 21, source: .reported)
    #expect(reading.size == .init(width: 22, height: 4))
    #expect(reading.appearance == appearance)
    #expect(reading.theme == theme)
    #expect(reading.cellPixelMetrics == cells)
    #expect(
      reading.pointer
        == .init(precision: .subCell(source: .webPixels, metrics: cells), supportsHover: true))
    #expect(reading.tintInk == theme.tint)
    #expect(reading.backgroundInk == theme.background)
    #expect(!host.supportsUserExit)
  }
}

private struct DiscardingSink: WebHostByteSink {
  func send(_: [UInt8]) async throws {}
}
