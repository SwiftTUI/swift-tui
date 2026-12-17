import Testing

@testable import SwiftTUIRuntime

/// What the application gets when its host cannot use a clipboard or open a
/// link.
@MainActor
@Suite
struct HostActionFailureTests {
  private struct Broken: Error {}

  @Test("The editor distinguishes permission, timeout, text and primary selection outcomes")
  func editorClipboardResults() {
    let denied = makeLoop(
      ActionHost(
        write: .failure(ClipboardFailure(.permissionDenied)),
        read: .failure(ClipboardFailure(.timedOut))))
    #expect(denied.runtimeClipboardWriteAction().editorOutcome("keep") == .denied)
    #expect(denied.runtimeClipboardReadAction().editorOutcome() == .timeout)
    let local = makeLoop(ActionHost(read: .success("local")))
    #expect(local.runtimeClipboardReadAction().editorOutcome() == .text("local"))
    #expect(local.runtimeClipboardReadAction().primary() == "primary")
    #expect(local.reportedRuntimeIssues.isEmpty)
  }

  @Test("a clipboard write that the host cannot do answers false")
  func clipboardWrite() {
    for (host, reason) in [
      (BareHost(), .noClipboard),
      (ActionHost(write: .success(false)), .refused),
      (ActionHost(write: .failure(Broken())), .transport),
      (ActionHost(write: .failure(ClipboardFailure(.overWireBudget))), .overWireBudget),
    ] as [(BareHost, ClipboardFailure.Reason)] {
      let loop = makeLoop(host)
      for _ in 0..<3 { #expect(loop.runtimeClipboardWriteAction()("secret") == false) }
      expectIssue(of: loop, .Clipboard.writeFailed, .init(reason), repeats: 2)
    }
    let loop = makeLoop(ActionHost(write: .success(true)))
    #expect(loop.runtimeClipboardWriteAction()("text"))
    #expect(loop.reportedRuntimeIssues.isEmpty)
    loop.terminalHandoffInProgress = true
    #expect(loop.runtimeClipboardWriteAction()("text") == false)
    expectIssue(
      of: loop, .Clipboard.writeFailed, .init(ClipboardFailure.Reason.terminalHandoff))
  }

  @Test("a clipboard read that the host cannot do answers nil")
  func clipboardRead() {
    for (host, reason) in [
      (BareHost(), .noClipboard),
      (ActionHost(read: .failure(Broken())), .transport),
    ] as [(BareHost, ClipboardFailure.Reason)] {
      let loop = makeLoop(host)
      #expect(loop.runtimeClipboardReadAction()() == nil)
      expectIssue(of: loop, .Clipboard.readFailed, .init(reason))
    }
    let empty = makeLoop(ActionHost(read: .success(nil)))
    #expect(empty.runtimeClipboardReadAction()() == nil)
    #expect(empty.reportedRuntimeIssues.isEmpty, "a clipboard without text is not an issue")
  }

  #if os(macOS)
    @Test("the command that reads the system's clipboard says why it failed")
    func clipboardCommand() throws {
      let missing = "/nonexistent/swifttui-clipboard"
      #expect(throws: ClipboardFailure.self) { try readCommandOutput(missing) }
      #expect(throws: ClipboardFailure.self) { try readCommandOutput("/usr/bin/false") }
      #expect(try readCommandOutput("/usr/bin/true") == "")
      do { _ = try readCommandOutput(missing) } catch {
        #expect(error.reason == .commandFailed)
        #expect(error.detail?.hasPrefix(missing) == true)
      }
    }
  #endif

  @Test("a link that the host does not open answers false")
  func links() throws {
    let loop = makeLoop(ActionHost(write: .success(true)))
    loop.scheduler.requestInvalidation(of: [loop.rootIdentity])
    let frame = try #require(loop.scheduler.consumeReadyFrame(at: .now()))
    let open = loop.resolveContext(for: frame).environmentValues.openLinkAction
    for _ in 0..<3 { #expect(open("https://example.test/secret") == false) }
    #expect(open("") == false)
    let entries = loop.reportedRuntimeIssues.entries
    #expect(entries.map(\.issue.typedCode) == [.Link.notOpened, .Link.notOpened])
    #expect(
      entries.map(\.issue.reason) == [
        .init(LinkOpeningFailure.Reason.refused), .init(LinkOpeningFailure.Reason.emptyDestination),
      ])
    #expect(entries.map(\.issue.detail) == ["https:", nil], "a destination can hold a secret")
    #expect(entries.map(\.repeatCount) == [2, 0])
  }

  /// Expects that `loop` reported this issue and no other, and that the report
  /// does not hold what the application wrote.
  private func expectIssue(
    of loop: RunLoop<Int, Text>, _ code: RuntimeIssue.Code, _ reason: RuntimeIssue.Reason,
    repeats: Int = 0, sourceLocation: SourceLocation = #_sourceLocation
  ) {
    let entries = loop.reportedRuntimeIssues.entries
    #expect(entries.map(\.issue.typedCode) == [code], sourceLocation: sourceLocation)
    #expect(entries.map(\.issue.reason) == [reason], sourceLocation: sourceLocation)
    #expect(entries.map(\.repeatCount) == [repeats], sourceLocation: sourceLocation)
    #expect(
      !entries.contains { $0.issue.description.contains("secret") }, sourceLocation: sourceLocation)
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
  private let write: Result<Bool, any Error>
  private let read: Result<String?, any Error>
  init(
    write: Result<Bool, any Error> = .success(true),
    read: Result<String?, any Error> = .success(nil)
  ) {
    self.write = write
    self.read = read
  }
  func writeClipboard(_ text: String) throws -> Bool { try write.get() }
  func readClipboard() throws -> String? { try read.get() }
  func readPrimarySelection() throws -> String? { "primary" }
  func openLinkInHost(_ destination: LinkDestination) -> Bool { false }
}
