import Testing

@testable import SwiftTUIRuntime

/// What the application gets when its host cannot use a clipboard or open a
/// link.
@MainActor
@Suite
struct HostActionFailureTests {
  private struct Broken: Error {}

  @Test("a clipboard write that the host cannot do answers false")
  func clipboardWrite() {
    for (host, _) in [
      (BareHost(), "noClipboard"),
      (ActionHost(write: .success(false)), "refused"),
      (ActionHost(write: .failure(Broken())), "transport"),
    ] as [(BareHost, String)] {
      let loop = makeLoop(host)
      #expect(loop.runtimeClipboardWriteAction()("text") == false)
    }
    let loop = makeLoop(ActionHost(write: .success(true)))
    #expect(loop.runtimeClipboardWriteAction()("text"))
    loop.terminalHandoffInProgress = true
    #expect(loop.runtimeClipboardWriteAction()("text") == false)
  }

  @Test("a clipboard read that the host cannot do answers nil")
  func clipboardRead() {
    for (host, _) in [
      (BareHost(), "noClipboard"),
      (ActionHost(read: .failure(Broken())), "transport"),
    ] as [(BareHost, String)] {
      let loop = makeLoop(host)
      #expect(loop.runtimeClipboardReadAction()() == nil)
    }
    let empty = makeLoop(ActionHost(read: .success(nil)))
    #expect(empty.runtimeClipboardReadAction()() == nil)
  }

  @Test("a link that the host does not open answers false")
  func links() throws {
    let loop = makeLoop(ActionHost(write: .success(true)))
    loop.scheduler.requestInvalidation(of: [loop.rootIdentity])
    let frame = try #require(loop.scheduler.consumeReadyFrame(at: .now()))
    let open = loop.resolveContext(for: frame).environmentValues.openLinkAction
    #expect(open("https://example.test/secret") == false)
    #expect(open("") == false)
  }

  private func makeLoop(_ host: BareHost) -> RunLoop<Int, Text> {
    let identity = testIdentity("HostActions")
    let scheduler = FrameScheduler()
    return RunLoop(
      rootIdentity: identity, host: host, terminalInputReader: InjectedTerminalInputReader(),
      signalReader: InProcessSignalReader(), scheduler: scheduler,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [identity]),
      focusTracker: FocusTracker(invalidationIdentities: [identity]),
      proposal: .init(width: 10, height: 1), viewBuilder: { _, _ in Text("") })
  }
}

private class BareHost: TerminalHost {
  let surfaceSize = CellSize(width: 10, height: 1)
  let capabilityProfile = TerminalCapabilityProfile.previewUnicode
  let appearance = TerminalAppearance.fallback
  var graphicsCapabilities: TerminalGraphicsCapabilities { .init() }
  var theme: Theme? { nil }
  func enterSession() throws {}
  func exitSession() throws {}
  func writeInvalidatingBaseline(_ output: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to point: CellPoint) throws {}
  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    HostOutputMetrics(bytesWritten: 0, linesTouched: 0, cellsChanged: 0)
  }
}

/// A host that has every capability and answers as the test says.
private final class ActionHost: BareHost, ClipboardWritingHost, ClipboardReadingHost,
  LinkOpeningHost
{
  let write: Result<Bool, any Error>
  let read: Result<String?, any Error>
  init(
    write: Result<Bool, any Error> = .success(true),
    read: Result<String?, any Error> = .success(nil)
  ) {
    self.write = write
    self.read = read
  }
  func writeClipboard(_ text: String) throws -> Bool { try write.get() }
  func readClipboard() throws -> String? { try read.get() }
  var opensLinksInHost: Bool { true }
  func openLinkInHost(_ destination: LinkDestination) -> Bool { false }
}
