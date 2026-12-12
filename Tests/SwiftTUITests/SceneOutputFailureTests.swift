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
    let mailbox = try present(3, on: shared)
    #expect(terminal.presentCount == 3)
    #expect(browser.presentCount == 3)
    #expect(mailbox.drain().map(\.typedCode) == [.Companion.presentFailed])
    #expect(mailbox.takeRepeats().map(\.repeatCount) == [2], "one issue, and a count")
  }

  @Test("a terminal that fails is detached, and the scene goes on", arguments: [28, 5] as [Int32])
  func terminal(errno: Int32) throws {
    let terminal = OutputHost()
    terminal.presentFailure = .failedToWrite(errno: errno)
    let shared = SharedSceneHost(
      terminal: terminal, terminalIsAttached: true, toleratesTerminalDetach: true)
    let mailbox = try present(3, on: shared)
    #expect(!shared.terminalIsAttached)
    #expect(terminal.presentCount == 1)
    // EIO says that the window was closed, which is an ordinary end.
    let issues = mailbox.drain()
    #expect(issues.map(\.typedCode) == (errno == 5 ? [] : [.Terminal.outputFailed]))
    #expect(
      issues.map(\.reason) == (errno == 5 ? [] : [.init(TerminalOutputFailure.present)]))
  }

  @Test("a terminal that cannot be restored does not fail the session")
  func restore() async throws {
    let host = OutputHost()
    host.exitFailure = .failedToSetAttributes(errno: 22)
    let loop = makeLoop(host)
    loop.runtimeIssueSink = RuntimeIssueSink { _ in }
    let result = try await loop.run()
    #expect(result.exitReason == .inputEnded)
    #expect(host.exitCount == 1)
    let issues = loop.reportedRuntimeIssues.issues
    #expect(issues.map(\.typedCode) == [.Terminal.restoreFailed])
    #expect(issues.first?.detail?.contains("errno 22") == true)
  }

  private func present(
    _ count: Int, on shared: SharedSceneHost
  ) throws -> RuntimeIssueMailbox.Contents {
    let mailbox = RuntimeIssueMailbox.Contents()
    try RuntimeIssueMailbox.$substitute.withValue(mailbox) {
      for _ in 0..<count { _ = try shared.present(frame()) }
    }
    return mailbox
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
