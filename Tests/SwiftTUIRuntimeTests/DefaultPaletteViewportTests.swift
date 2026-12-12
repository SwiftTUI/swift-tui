import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
struct DefaultPaletteViewportTests {
  @Test("native palette keeps every keyboard selection visible", arguments: [8, 12, 30])
  func selectionStaysVisible(height: Int) throws {
    let probe = PaletteViewportProbe()
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PaletteViewport", String(height)),
      size: CellSize(width: 72, height: height)
    ) { PaletteViewportFixture(probe: probe) }
    defer { harness.shutdown() }

    #expect(harness.frame.contains("> Command 00"))
    for index in 1..<20 {
      _ = try harness.pressKey(KeyPress(.arrowDown))
      #expect(harness.frame.contains("> \(commandName(index))"), "\(harness.frame)")
    }
    for index in (0..<19).reversed() {
      _ = try harness.pressKey(KeyPress(.arrowUp))
      #expect(harness.frame.contains("> \(commandName(index))"), "\(harness.frame)")
    }
    _ = try harness.pressKey(KeyPress(.tab))
    _ = try harness.pressKey(KeyPress(.tab, modifiers: .shift))
    #expect(harness.frame.contains("> Command 00"))
    _ = try harness.pressKey(KeyPress(.return))
    #expect(probe.activated == [0])
    #expect(!harness.frame.contains("Command "))
  }

  @Test("native palette shows and invokes a command beyond a short viewport")
  func activatesVisibleSelection() throws {
    let probe = PaletteViewportProbe()
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PaletteViewportActivation"),
      size: CellSize(width: 72, height: 12)
    ) { PaletteViewportFixture(probe: probe) }
    defer { harness.shutdown() }
    for _ in 0..<8 { _ = try harness.pressKey(KeyPress(.arrowDown)) }
    #expect(harness.frame.contains("> Command 08"), "\(harness.frame)")
    _ = try harness.pressKey(KeyPress(.return))
    #expect(probe.activated == [8])
    #expect(!harness.frame.contains("Command "))
  }

  @Test("an open native palette preserves selection and filtering across host resize")
  func liveResize() throws {
    let probe = PaletteViewportProbe()
    let host = PaletteViewportSurface()
    let identity = testIdentity("PaletteViewportResize")
    let loop = SwiftTUIRuntime.RunLoop(
      rootIdentity: identity, host: host,
      terminalInputReader: PaletteViewportInput(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [identity]),
      focusTracker: FocusTracker(invalidationIdentities: [identity])
    ) { _, _ in PaletteViewportFixture(probe: probe) }
    defer { loop.lifecycleCoordinator.shutdown() }
    var rendered = 0
    loop.scheduler.requestSignal(named: "SIGWINCH")
    try loop.renderPendingFramesSync(acquiredFrames: &rendered)
    loop.renderer.enableSelectiveEvaluation()
    for _ in 0..<8 {
      #expect(loop.handleKeyPress(KeyPress(.arrowDown)) == nil)
      try loop.renderPendingFramesSync(acquiredFrames: &rendered)
    }
    #expect(host.frame.contains("> Command 08"))
    for height in [12, 30, 12] {
      host.size = CellSize(width: 72, height: height)
      loop.scheduler.requestSignal(named: "SIGWINCH")
      try loop.renderPendingFramesSync(acquiredFrames: &rendered)
      #expect(host.frame.contains("> Command 08"), "height \(height):\n\(host.frame)")
    }
    loop.handlePaste(PasteEvent(content: "Command 1"))
    try loop.renderPendingFramesSync(acquiredFrames: &rendered)
    #expect(host.frame.contains("> Command 10"), "\(host.frame)")
    for _ in 0..<9 {
      #expect(loop.handleKeyPress(KeyPress(.arrowDown)) == nil)
      try loop.renderPendingFramesSync(acquiredFrames: &rendered)
    }
    #expect(host.frame.contains("> Command 19"), "\(host.frame)")
    host.size = CellSize(width: 72, height: 30)
    loop.scheduler.requestSignal(named: "SIGWINCH")
    try loop.renderPendingFramesSync(acquiredFrames: &rendered)
    // A cleared query with Command 19 still selected would show commands 08
    // and 09 too. Check the complete result window, not text shared by the
    // filter field and command labels. Command 01 is also a fuzzy match.
    let visibleCommands = (0..<20).filter { host.frame.contains(commandName($0)) }
    #expect(visibleCommands == [1] + Array(10..<20), "\(host.frame)")
    #expect(host.frame.contains("> Command 19"))
    #expect(loop.handleKeyPress(KeyPress(.return)) == nil)
    try loop.renderPendingFramesSync(acquiredFrames: &rendered)
    #expect(probe.activated == [19])
    #expect(!host.frame.contains("Command "))
  }

  @Test("native palette keeps no-match feedback visible", arguments: [8, 9, 10, 11, 12, 20, 30])
  func noMatchesStaysVisible(height: Int) throws {
    let probe = PaletteViewportProbe()
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PaletteNoMatches", String(height)),
      size: CellSize(width: 72, height: height)
    ) { PaletteViewportFixture(probe: probe) }
    defer { harness.shutdown() }

    _ = try harness.paste("zzz")
    #expect(harness.frame.contains("No matches."), "\(harness.frame)")
    _ = try harness.pressKey(KeyPress(.return))
    #expect(probe.activated.isEmpty)
    #expect(harness.frame.contains("No matches."))

    for _ in 0..<3 { _ = try harness.pressKey(KeyPress(.backspace)) }
    #expect(harness.frame.contains("> Command 00"), "\(harness.frame)")
    _ = try harness.pressKey(KeyPress(.return))
    #expect(probe.activated == [0])
    #expect(!harness.frame.contains("Command "))
  }

  @Test(
    "native palette keeps an empty command scope visible", arguments: [8, 9, 10, 11, 12, 20, 30])
  func emptyScopeStaysVisible(height: Int) throws {
    let probe = PaletteViewportProbe()
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PaletteEmptyScope", String(height)),
      size: CellSize(width: 72, height: height)
    ) { PaletteViewportFixture(probe: probe, commandCount: 0) }
    defer { harness.shutdown() }

    #expect(harness.frame.contains("No commands in the current scope."), "\(harness.frame)")
    _ = try harness.pressKey(KeyPress(.return))
    #expect(probe.activated.isEmpty)
    #expect(harness.frame.contains("No commands in the current scope."))
    _ = try harness.pressKey(KeyPress(.escape))
    #expect(!harness.frame.contains("No commands in the current scope."))
  }
}

private func commandName(_ index: Int) -> String {
  "Command " + String(("00" + String(index)).suffix(2))
}

@MainActor
private final class PaletteViewportProbe {
  var activated: [Int] = []
}

@MainActor
private struct PaletteViewportFixture: View {
  let probe: PaletteViewportProbe
  var commandCount = 20
  @State private var isPresented = true

  var body: some View {
    Panel(id: "commands") {
      ForEach(0..<commandCount, id: \.self) { index in
        Panel(id: index) { EmptyView() }
          .paletteCommand(name: commandName(index), action: { probe.activated.append(index) })
      }
    }
    .paletteSheet("Commands", isPresented: $isPresented)
  }
}

private final class PaletteViewportSurface: TerminalHost {
  var size = CellSize(width: 72, height: 30)
  var surfaceSize: CellSize { size }
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  private(set) var frame = ""

  func enterSession() throws {}
  func exitSession() throws {}
  func writeInvalidatingBaseline(_ output: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to point: CellPoint) throws {}

  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    frame = surface.lines.joined(separator: "\n")
    return HostOutputMetrics(
      linesTouched: surface.size.height,
      cellsChanged: surface.size.width * surface.size.height, strategy: .fullRepaint)
  }
}

private final class PaletteViewportInput: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> { AsyncStream { $0.finish() } }
}
