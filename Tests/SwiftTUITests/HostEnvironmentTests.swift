import SwiftTUICore
import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@_spi(Runners) @testable import SwiftTUIRuntime

/// What a view learns about each kind of host: the colours, the theme, the cell
/// pixel size and the pointer input.
///
/// A terminal host has a colour profile and graphics protocols. A native or a web
/// host has neither, but its colours, its cell size and its pointer reach the
/// view the same way.
@MainActor
@Suite struct HostEnvironmentTests {
  private nonisolated static let paper = TerminalAppearance(
    foregroundColor: try! .hex("#102030"),
    backgroundColor: try! .hex("#F0E8D8"),
    tintColor: try! .hex("#A01050"),
    source: .override)
  private nonisolated static let night = TerminalAppearance(
    foregroundColor: try! .hex("#E0E0F0"),
    backgroundColor: try! .hex("#101018"),
    tintColor: try! .hex("#60C0FF"),
    source: .override)
  private nonisolated static let brand = Theme(
    background: try! .hex("#203040"), tint: try! .hex("#FFB000"))
  private nonisolated static let finePointer = PointerInputCapabilities(
    precision: .subCell(
      source: .nativePixels, metrics: .init(width: 9, height: 21, source: .reported)),
    supportsHover: true, supportsPreciseScroll: true)

  private func reading(on host: any PresentationSurfaceMetricsProvider) throws
    -> HostEnvironmentReading
  {
    try #require(try HostEnvironmentReading.afterOneFrame(on: host))
  }

  // MARK: - Terminal hosts

  @Test("a POSIX terminal gives its detected colours and its reported cell size")
  func posixTerminal() throws {
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0, outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: FixedTerminalController(),
      environment: ["TERM": "xterm-256color", "COLORFGBG": "0;15"])
    let reading = try reading(on: host)
    #expect(reading.size == .init(width: 30, height: 4))
    #expect(reading.appearance == host.appearance)
    #expect(reading.appearance.source == .environmentHeuristics)
    #expect(reading.theme == nil)
    #expect(reading.cellPixelMetrics == .init(width: 7, height: 15, source: .reported))
    #expect(reading.pointer == host.pointerInputCapabilities)
    #expect(reading.backgroundInk == host.appearance.backgroundColor)
    // The ink of a light terminal is not its synthesized tint: it is the ink of
    // any terminal host that states the same colours.
    let stated = try self.reading(
      on: StatedTerminal(capabilityProfile: host.capabilityProfile, appearance: host.appearance))
    #expect(reading.tintInk == stated.tintInk)
    #expect(reading.backgroundInk == stated.backgroundInk)
  }

  @Test("a terminal host's own values reach the view")
  func terminalWithStatedValues() throws {
    let host = StatedTerminal(
      capabilityProfile: .trueColor, appearance: Self.paper, theme: Self.brand,
      graphicsCapabilities: .init(
        supportedProtocols: [.kitty], cellPixelSize: .init(width: 11, height: 23)),
      pointerInputCapabilities: Self.finePointer)
    let reading = try reading(on: host)
    #expect(reading.appearance == Self.paper)
    #expect(reading.theme == Self.brand)
    #expect(reading.cellPixelMetrics == .init(width: 11, height: 23, source: .reported))
    #expect(reading.pointer == Self.finePointer)
    #expect(reading.tintInk == Self.brand.tint)
    #expect(reading.backgroundInk == Self.brand.background)
  }

  @Test("a terminal host writes colours at the level of its profile")
  func terminalColourOutput() throws {
    func output(_ profile: TerminalCapabilityProfile) throws -> String {
      let host = StatedTerminal(capabilityProfile: profile, appearance: Self.paper)
      _ = try reading(on: host)
      return host.output
    }
    let trueColor = try output(.trueColor)
    #expect(trueColor.contains("38;2;160;16;80"))
    let ansi256 = try output(.ansi256)
    #expect(ansi256.contains("38;5;"))
    #expect(!ansi256.contains("38;2;"))
    let plain = try output(.previewUnicode)
    #expect(!plain.contains("38;"))
  }

  // MARK: - The native raster host

  @Test("a native raster host gives its style, its cell size and its pointer")
  func nativeRasterHost() throws {
    let host = HostedRasterSurface(
      surfaceSize: .init(width: 20, height: 3), appearance: Self.paper, theme: Self.brand,
      onFrame: { _ in })
    var reading = try reading(on: host)
    #expect(reading.size == .init(width: 20, height: 3))
    #expect(reading.appearance == Self.paper)
    #expect(reading.theme == Self.brand)
    #expect(reading.cellPixelMetrics == .estimated)
    #expect(reading.pointer == .cellOnly)
    #expect(reading.tintInk == Self.brand.tint)
    #expect(reading.backgroundInk == Self.brand.background)

    host.updateSurfaceCapabilities(
      cellPixelSize: .init(width: 9, height: 21), pointerInputCapabilities: Self.finePointer)
    host.updateAppearance(Self.night)
    host.updateTheme(nil)
    reading = try self.reading(on: host)
    #expect(reading.appearance == Self.night)
    #expect(reading.theme == nil)
    #expect(reading.cellPixelMetrics == .init(width: 9, height: 21, source: .reported))
    #expect(reading.pointer == Self.finePointer)
    #expect(reading.tintInk == Self.night.synthesizedTheme().tint)
    #expect(reading.backgroundInk == Self.night.backgroundColor)
  }

  @Test("a native raster host states no geometry and no accessibility preference")
  func nativeRasterHostLayoutConfiguration() {
    let host = HostedRasterSurface(
      surfaceSize: .init(width: 20, height: 3), appearance: Self.paper, onFrame: { _ in })
    let configuration = host.hostLayoutConfiguration()
    #expect(configuration.geometry == nil)
    #expect(configuration.reduceMotion == nil)
    #expect(configuration.accessibilityPreferences == .init())
    #expect(configuration.paragraphSpacing == 0)
    #expect(!host.supportsUserExit)
  }

  // MARK: - A terminal with a browser companion

  @Test("a shared host takes colours and pointer from a connected browser, cells from its terminal")
  func sharedHost() throws {
    let terminal = StatedTerminal(
      capabilityProfile: .trueColor, appearance: Self.paper,
      graphicsCapabilities: .init(cellPixelSize: .init(width: 11, height: 23)))
    let browser = HostedRasterSurface(
      surfaceSize: .init(width: 20, height: 3), appearance: Self.night, theme: Self.brand,
      onFrame: { _ in })
    browser.updateSurfaceCapabilities(
      cellPixelSize: .init(width: 9, height: 21), pointerInputCapabilities: Self.finePointer)
    let shared = SharedSceneSurface(terminal: terminal, terminalIsAttached: true)
    var connected = false
    shared.attachBrowser(BrowserStandIn(browser), isConnected: { connected })

    let terminalCells = CellPixelMetrics(width: 11, height: 23, source: .reported)
    let browserCells = CellPixelMetrics(width: 9, height: 21, source: .reported)

    // Attached terminal, no browser: the terminal states everything.
    var reading = try reading(on: shared)
    #expect(reading.appearance == Self.paper)
    #expect(reading.theme == nil)
    #expect(reading.cellPixelMetrics == terminalCells)
    #expect(reading.pointer == .cellOnly)

    // Both: one frame for two screens. Colours and pointer are the browser's.
    connected = true
    reading = try self.reading(on: shared)
    #expect(reading.appearance == Self.night)
    #expect(reading.theme == Self.brand)
    #expect(reading.cellPixelMetrics == terminalCells)
    #expect(reading.pointer == Self.finePointer)

    // The browser alone.
    try shared.setTerminalAttached(false)
    reading = try self.reading(on: shared)
    #expect(reading.appearance == Self.night)
    #expect(reading.theme == Self.brand)
    #expect(reading.cellPixelMetrics == browserCells)
    #expect(reading.pointer == Self.finePointer)

    // Neither: the detached terminal's values stay.
    connected = false
    reading = try self.reading(on: shared)
    #expect(reading.appearance == Self.paper)
    #expect(reading.cellPixelMetrics == terminalCells)
    #expect(reading.pointer == .cellOnly)
  }

  // MARK: - The sequential reader

  @Test("a reader gives its terminal's values", arguments: [false, true])
  func readerHost(isReading: Bool) throws {
    let terminal = StatedTerminal(
      capabilityProfile: .trueColor, appearance: Self.paper, theme: Self.brand,
      graphicsCapabilities: .init(
        supportedProtocols: [.kitty], cellPixelSize: .init(width: 11, height: 23)),
      pointerInputCapabilities: Self.finePointer)
    let reading = try reading(on: TerminalReaderSurface(terminal: terminal, enabled: isReading))
    #expect(reading.appearance == Self.paper)
    #expect(reading.theme == Self.brand)
    #expect(reading.cellPixelMetrics == .init(width: 11, height: 23, source: .reported))
    #expect(reading.pointer == Self.finePointer)
  }

  // MARK: - A host that states only its size

  @Test("a host that states only its size gets the fallback colours and the estimated cell")
  func sizeOnlyHost() throws {
    let host = SizeOnlyHost()
    let reading = try reading(on: host)
    #expect(reading.size == .init(width: 12, height: 2))
    #expect(reading.appearance == .fallback)
    #expect(reading.theme == nil)
    #expect(reading.cellPixelMetrics == .estimated)
    #expect(reading.pointer == .cellOnly)
    #expect(reading.backgroundInk == TerminalAppearance.fallback.backgroundColor)
    #expect(!host.supportsUserExit)
  }

  // MARK: - A scene session

  @Test("the first frame of a scene session has the host's values")
  func sceneSession() async throws {
    let host = StatedTerminal(
      capabilityProfile: .trueColor, appearance: Self.paper, theme: Self.brand,
      graphicsCapabilities: .init(cellPixelSize: .init(width: 11, height: 23)))
    var readings: [HostEnvironmentReading] = []
    _ = try await runTestSceneSession(
      scene: WindowGroup("Probe") { HostEnvironmentProbe { readings.append($0) } },
      sessionName: "probe", presentationSurface: host, inputReader: ClosedKeyboard())
    let first = try #require(readings.first)
    #expect(first.appearance == Self.paper)
    #expect(first.theme == Self.brand)
    #expect(first.cellPixelMetrics == .init(width: 11, height: 23, source: .reported))
    #expect(readings.allSatisfy { $0 == first })
  }
}

private final class StatedTerminal: PresentationSurface {
  let surfaceSize = CellSize(width: 24, height: 4)
  let capabilityProfile: TerminalCapabilityProfile
  let appearance: TerminalAppearance
  let theme: Theme?
  let graphicsCapabilities: TerminalGraphicsCapabilities
  let pointerInputCapabilities: PointerInputCapabilities
  private(set) var output = ""

  init(
    capabilityProfile: TerminalCapabilityProfile, appearance: TerminalAppearance,
    theme: Theme? = nil, graphicsCapabilities: TerminalGraphicsCapabilities = .none,
    pointerInputCapabilities: PointerInputCapabilities = .cellOnly
  ) {
    self.capabilityProfile = capabilityProfile
    self.appearance = appearance
    self.theme = theme
    self.graphicsCapabilities = graphicsCapabilities
    self.pointerInputCapabilities = pointerInputCapabilities
  }

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func write(_ output: String) throws { self.output += output }
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}
}

/// A native raster host in the role that a browser transport has.
private final class BrowserStandIn: SemanticHostFramePresentationSurface {
  private let host: HostedRasterSurface

  init(_ host: HostedRasterSurface) { self.host = host }

  var surfaceSize: CellSize { host.surfaceSize }
  var capabilityProfile: TerminalCapabilityProfile { host.capabilityProfile }
  var appearance: TerminalAppearance { host.appearance }
  var theme: Theme? { host.theme }
  var graphicsCapabilities: TerminalGraphicsCapabilities { host.graphicsCapabilities }
  var pointerInputCapabilities: PointerInputCapabilities { host.pointerInputCapabilities }

  func present(_ frame: SemanticHostFrame) throws -> PresentationMetrics {
    .rasterHostMetrics(for: frame.raster, damage: frame.rasterDamage)
  }
}

private final class SizeOnlyHost: SemanticHostFramePresentationSurface {
  let surfaceSize = CellSize(width: 12, height: 2)
  let capabilityProfile = TerminalCapabilityProfile.trueColor
  let appearance = TerminalAppearance.fallback

  func present(_ frame: SemanticHostFrame) throws -> PresentationMetrics {
    .rasterHostMetrics(for: frame.raster, damage: frame.rasterDamage)
  }
}

private struct FixedTerminalController: TerminalControlling {
  func isATTY(_: Int32) -> Bool { true }
  func enterRawMode(input _: Int32, output _: Int32) throws -> TerminalModeSnapshot {
    TerminalModeSnapshot()
  }
  func restore(_: TerminalModeSnapshot, input _: Int32, output _: Int32) throws {}
  func windowSize(of _: Int32) throws -> CellSize { CellSize(width: 30, height: 4) }
  func cellPixelSize(of _: Int32) throws -> PixelSize? { PixelSize(width: 7, height: 15) }
  func write(_: String, to _: Int32) throws {}
  func read(from _: Int32, maxBytes _: Int, timeoutMilliseconds _: Int) throws -> [UInt8] { [] }
}

private final class ClosedKeyboard: InputReading {
  func events() -> AsyncStream<KeyPress> { AsyncStream { $0.finish() } }
}
