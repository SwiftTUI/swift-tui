// Excluded from Windows builds: `FileHandle.fileDescriptor` is unavailable
// there, and this transport never ships on Windows.
#if !os(Windows)

  import Foundation
  @_spi(Runners) import SwiftTUI
  import SwiftTUITestSupport
  import Testing

  @testable import SwiftTUIWASIHostWireBridge

  /// What a view learns about a browser host that runs in the page.
  @MainActor
  @Suite struct HostWireTransportEnvironmentTests {
    @Test("a WASI browser host gives its style, its cell size and its pointer")
    func browserHostValues() throws {
      let pipe = Pipe()
      defer {
        pipe.fileHandleForWriting.closeFile()
        pipe.fileHandleForReading.closeFile()
      }
      let first = TerminalRenderStyle(
        appearance: .init(
          foregroundColor: try .hex("#102030"), backgroundColor: try .hex("#F0E8D8"),
          tintColor: try .hex("#A01050"), source: .override))
      let host = HostWireTransport(
        surfaceSize: .init(width: 20, height: 3),
        outputFileDescriptor: pipe.fileHandleForWriting.fileDescriptor, renderStyle: first)

      var reading = try #require(try HostEnvironmentReading.afterOneFrame(on: host))
      #expect(reading.size == .init(width: 20, height: 3))
      #expect(reading.appearance == first.appearance)
      #expect(reading.theme == nil)
      #expect(reading.cellPixelMetrics == .estimated)
      #expect(
        reading.pointer
          == .init(
            precision: .subCell(source: .webPixels, metrics: .estimated), supportsHover: true))
      #expect(reading.backgroundInk == first.appearance.backgroundColor)

      let theme = Theme(background: try .hex("#203040"), tint: try .hex("#FFB000"))
      host.updateStyle(.init(appearance: .fallback, theme: theme))
      host.updateSurfaceSize(
        .init(width: 22, height: 4), cellPixelSize: .init(width: 9, height: 21))
      reading = try #require(try HostEnvironmentReading.afterOneFrame(on: host))
      let cells = CellPixelMetrics(width: 9, height: 21, source: .reported)
      #expect(reading.size == .init(width: 22, height: 4))
      #expect(reading.appearance == .fallback)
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

#endif
