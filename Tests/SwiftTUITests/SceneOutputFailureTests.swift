import SwiftTUICore
import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@_spi(Host) @testable import SwiftTUIRuntime

/// What a scene does when one of its outputs fails: the scene goes on, or ends
/// in the ordinary way.
@MainActor
@Suite("A failed output of a scene")
struct SceneOutputFailureTests {
  @Test("a browser that fails takes nothing from the terminal")
  func browser() throws {
    let terminal = OutputHost()
    let browser = OutputHost()
    browser.presentFailure = .failedToWrite(errno: 5)
    let shared = SharedSceneHost(terminal: terminal, terminalIsAttached: true)
    shared.attachBrowser(browser, isConnected: { true })
    for _ in 0..<3 { _ = try shared.present(frame()) }
    #expect(terminal.presentCount == 3)
    #expect(browser.presentCount == 3)
  }

  @Test("a terminal that fails is detached, and the scene goes on")
  func terminal() throws {
    let terminal = OutputHost()
    terminal.presentFailure = .failedToWrite(errno: 28)
    let shared = SharedSceneHost(
      terminal: terminal, terminalIsAttached: true, toleratesTerminalDetach: true)
    for _ in 0..<3 { _ = try shared.present(frame()) }
    #expect(!shared.terminalIsAttached)
    #expect(terminal.presentCount == 1)
  }

  @Test("a terminal that cannot be restored does not fail the session")
  func restore() async throws {
    let host = OutputHost()
    host.exitFailure = .failedToSetAttributes(errno: 22)
    let result = try await makeLoop(host).run()
    #expect(result.exitReason == .inputEnded)
    #expect(host.exitCount == 1)
  }

  private func frame() -> SemanticFrame {
    SemanticFrame(
      sequence: 1, raster: RasterSurface(size: .init(width: 4, height: 1), lines: ["text"]),
      semantics: .init(), focusedIdentity: nil)
  }

  private func makeLoop(_ host: OutputHost) -> RunLoop<Int, Text> {
    let identity = testIdentity("SceneOutput")
    let reader = InjectedTerminalInputReader()
    reader.finish()
    return RunLoop(
      rootIdentity: identity, host: host, terminalInputReader: reader,
      signalReader: InProcessSignalReader(), scheduler: FrameScheduler(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [identity]),
      focusTracker: FocusTracker(invalidationIdentities: [identity]),
      proposal: .init(width: 10, height: 1), viewBuilder: { _, _ in Text("") })
  }
}

private final class OutputHost: TerminalHost, SemanticFrameHost {
  let surfaceSize = CellSize(width: 10, height: 1)
  let capabilityProfile = TerminalCapabilityProfile.previewUnicode
  let appearance = TerminalAppearance.fallback
  var graphicsCapabilities: TerminalGraphicsCapabilities { .init() }
  var theme: Theme? { nil }
  var presentFailure: TerminalHostError?
  var exitFailure: TerminalHostError?
  private(set) var presentCount = 0
  private(set) var exitCount = 0

  func enterSession() throws {}
  func exitSession() throws {
    exitCount += 1
    if let exitFailure { throw exitFailure }
  }
  func writeInvalidatingBaseline(_ output: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to point: CellPoint) throws {}
  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics { try present() }
  @discardableResult
  func present(_ frame: SemanticFrame) throws -> HostOutputMetrics { try present() }

  private func present() throws -> HostOutputMetrics {
    presentCount += 1
    if let presentFailure { throw presentFailure }
    return HostOutputMetrics(bytesWritten: 0, linesTouched: 0, cellsChanged: 0)
  }
}
