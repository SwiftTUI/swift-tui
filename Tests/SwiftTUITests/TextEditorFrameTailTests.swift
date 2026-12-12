@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Where the frames of a `TextEditor` and of a `GeometryReader` run their
/// layout stage, and which width the editor's caret map wraps at.
@MainActor
@Suite
struct TextEditorFrameTailTests {
  // MARK: - Where layout runs

  @Test(
    "a text editor lays out every async frame on the worker",
    arguments: EditorSurroundings.allCases)
  func textEditorLaysOutOnTheWorker(in surroundings: EditorSurroundings) async throws {
    let fixture = EditorFrameFixture(surroundings)
    for width in [30, 30, 12] {
      let artifacts = await fixture.render(width: width)
      let workerTimings = try #require(artifacts.diagnostics.timing.workerTimings)
      #expect(artifacts.diagnostics.work.layoutDependentRealizations == 0)
      #expect(artifacts.diagnostics.work.layoutDependentMainActorFallbacks == 0)
      #expect(workerTimings.layoutCompute != .zero)
    }
  }

  /// The content closure runs after the reader is placed, and it resolves
  /// views into the graph, so the first layout of each frame stays on the main
  /// actor. The result has no closure, and the worker lays that tree out again.
  @Test(
    "a geometry reader lays out every async frame on the main actor and again on the worker",
    arguments: [1, 3])
  func geometryReaderLaysOutTwice(rowCount: Int) async throws {
    let renderer = DefaultRenderer()
    let identity = testIdentity("GeometryReaderFrameTail")
    for width in [24, 24, 12] {
      let artifacts = await renderer.renderAsync(
        GeometryReader { proxy in
          ForEach(0..<rowCount, id: \.self) { row in
            Text("row \(row) of \(proxy.size.width)")
          }
        },
        context: .init(identity: identity, invalidatedIdentities: [identity]),
        proposal: .init(width: width, height: 5)
      )
      let workerTimings = try #require(artifacts.diagnostics.timing.workerTimings)
      #expect(artifacts.diagnostics.work.layoutDependentRealizations == 1)
      #expect(artifacts.diagnostics.work.layoutDependentMainActorFallbacks == 1)
      #expect(workerTimings.layoutCompute != .zero)
      #expect(artifacts.rasterSurface.lines.contains { $0.contains("of \(width)") })
    }
  }

  @Test("a text editor beside a geometry reader leaves the second layout to the worker")
  func textEditorBesideAGeometryReader() async throws {
    let fixture = EditorFrameFixture()
    let artifacts = await fixture.renderBesideGeometryReader(width: 30)
    let workerTimings = try #require(artifacts.diagnostics.timing.workerTimings)
    #expect(artifacts.diagnostics.work.layoutDependentRealizations == 1)
    #expect(artifacts.diagnostics.work.layoutDependentMainActorFallbacks == 1)
    #expect(workerTimings.layoutCompute != .zero)
  }

  // MARK: - The width of the caret map

  // The text is one word. At 30 cells it is one visual line, and Up goes to its
  // start. At 12 cells it wraps, and Up stops on the row above.
  @Test(
    "Up after an async frame wraps at the width of that frame",
    arguments: [
      (first: 30, second: 12, wraps: true),
      (first: 12, second: 30, wraps: false),
      (first: 12, second: 12, wraps: true),
    ])
  func upUsesTheWidthOfTheLastFrame(first: Int, second: Int, wraps: Bool) async throws {
    let fixture = EditorFrameFixture()
    _ = await fixture.render(width: first)
    _ = await fixture.render(width: second)
    #expect(try (fixture.offsetAfterUp() > 0) == wraps)
  }

  @Test(
    "the width of a frame that does not commit never moves the caret",
    arguments: UncommittedFrame.allCases)
  func uncommittedFrameWidth(_ kind: UncommittedFrame) async throws {
    let fixture = EditorFrameFixture()
    _ = await fixture.render(width: 30)

    let draft = fixture.prepareHead(width: 12)
    switch kind {
    case .inFlight, .aborted:
      await fixture.renderer.renderPreparedFrameTailForCancellationTesting(draft)
    case .dropped:
      let discarded = await fixture.renderer.discardPreparedFrameTailForReconciliationTesting(
        draft,
        decision: .dropVisualOnly(
          eligibility: FrameDropEligibility(decision: .canDropVisualOnly)))
      try #require(discarded)
    }
    if kind == .aborted {
      fixture.renderer.abortPreparedFrameHeadForCancellationTesting(draft)
    }
    #expect(try fixture.offsetAfterUp() == 0)
    if kind == .inFlight {
      fixture.renderer.abortPreparedFrameHeadForCancellationTesting(draft)
    }
  }

  // MARK: - In the run loop

  @Test("the first Up after a terminal resize wraps at the new width")
  func firstUpAfterATerminalResize() async throws {
    let session = try await EditorSession(width: 30)
    defer { session.shutdown() }
    try await session.resize(width: 12)
    try await session.press(.arrowUp)
    let offset = try session.insertionOffset()
    #expect(offset > 0 && offset < EditorSession.text.count)

    try await session.resize(width: 30)
    try await session.press(.arrowUp)
    #expect(try session.insertionOffset() == 0)
  }

  // The screen still shows the frame before the resize when the key is
  // handled, so the caret moves by the lines of that frame.
  @Test("an Up in the same batch as a resize moves by the lines on the screen")
  func upInTheSameBatchAsAResize() async throws {
    let session = try await EditorSession(width: 30)
    defer { session.shutdown() }
    session.host.surfaceSize.width = 12
    session.handle(.signal(.windowChange))
    session.handle(.input(.key(KeyPress(.arrowUp))))
    try await session.render()
    #expect(try session.insertionOffset() == 0)
  }
}

/// What holds the editor of an ``EditorFrameFixture``.
enum EditorSurroundings: CaseIterable {
  case stack
  /// A scroll view calls the layout engine again, as the editor's own scroll
  /// view does, and the worker permits two such levels.
  case scrollView
}

/// A frame whose layout ran and whose result never reaches the screen.
enum UncommittedFrame: CaseIterable {
  /// The tail ran and the frame has not committed yet.
  case inFlight
  /// The head was abandoned after the tail ran.
  case aborted
  /// The finished frame was dropped because a newer one supersedes it.
  case dropped
}

/// One focused editor that a renderer draws without a run loop.
@MainActor
private final class EditorFrameFixture {
  private static let rootIdentity = testIdentity("TextEditorFrameTail")
  private static let editorIdentity = testIdentity("TextEditorFrameTail", "Editor")

  let renderer = DefaultRenderer()
  private let surroundings: EditorSurroundings
  private let keys = KeyHandlerRegistry()
  private var text = "abcdefghijklmnopqr"

  init(_ surroundings: EditorSurroundings = .stack) {
    self.surroundings = surroundings
  }

  func render(width: Int) async -> RenderResult {
    await renderer.renderAsync(
      content(width: width), context: context, proposal: .init(width: 40, height: 10))
  }

  func renderBesideGeometryReader(width: Int) async -> RenderResult {
    await renderer.renderAsync(
      VStack(alignment: .leading, spacing: 0) {
        content(width: width)
        GeometryReader { proxy in Text("width \(proxy.size.width)") }
      },
      context: context, proposal: .init(width: 40, height: 10))
  }

  func prepareHead(width: Int) -> FrameHeadDraft {
    renderer.prepareFrameHeadForCancellationTesting(
      content(width: width), context: context, proposal: .init(width: 40, height: 10))
  }

  /// Presses Up with the caret after the last character, and returns the
  /// offset where the caret stops.
  func offsetAfterUp() throws -> Int {
    try #require(keys.dispatch(identity: Self.editorIdentity, keyPress: KeyPress(.arrowUp)))
    try #require(
      keys.dispatch(identity: Self.editorIdentity, keyPress: KeyPress(.character("X"))))
    let index = try #require(text.firstIndex(of: "X"))
    return text.distance(from: text.startIndex, to: index)
  }

  @ViewBuilder
  private func content(width: Int) -> some View {
    switch surroundings {
    case .stack: editor(width: width)
    case .scrollView: ScrollView { editor(width: width) }
    }
  }

  private func editor(width: Int) -> some View {
    TextEditor(text: Binding(get: { self.text }, set: { self.text = $0 }))
      .id(Self.editorIdentity)
      .frame(width: width, height: 6)
  }

  private var context: ResolveContext {
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = Self.editorIdentity
    return ResolveContext(
      identity: Self.rootIdentity,
      environmentValues: environmentValues,
      invalidatedIdentities: [Self.rootIdentity],
      draftKeyHandlerRegistry: keys,
      applyEnvironmentValues: true)
  }
}

/// One focused editor that fills the screen of a run loop, whose frames go
/// through the asynchronous renderer.
@MainActor
private final class EditorSession {
  static let text = "abcdefghijklmnopqr"
  let host: ResizableHost
  private let runLoop: SwiftTUIRuntime.RunLoop<Int, TextEditor>

  init(width: Int) async throws {
    let root = testIdentity("TextEditorFrameTailSession")
    let host = ResizableHost(surfaceSize: .init(width: width, height: 8))
    let scheduler = FrameScheduler()
    let focusTracker = FocusTracker(invalidationIdentities: [root])
    runLoop = SwiftTUIRuntime.RunLoop(
      rootIdentity: root, host: host,
      inputReader: NoKeys(), signalReader: ImmediateFinishSignalReader(),
      scheduler: scheduler,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [root]),
      focusTracker: focusTracker,
      viewBuilder: { _, _ in TextEditor(text: .constant(Self.text)) })
    self.host = host
    focusTracker.invalidator = scheduler
    scheduler.requestInvalidation(of: [root])
    try await render()
    let editor = try #require(focusTracker.focusRegions.first)
    _ = focusTracker.setFocus(to: editor.identity)
    try await render()
  }

  func shutdown() { runLoop.lifecycleCoordinator.shutdown() }

  func handle(_ event: RuntimeEvent) {
    #expect(runLoop.withRuntimeRegistrationScope { runLoop.handle(event) } == nil)
  }

  func render() async throws {
    var acquiredFrames = 0
    _ = try await runLoop.renderPendingFramesAsync(acquiredFrames: &acquiredFrames)
  }

  func press(_ key: Key) async throws {
    handle(.input(.key(KeyPress(key))))
    try await render()
  }

  func resize(width: Int) async throws {
    host.surfaceSize.width = width
    handle(.signal(.windowChange))
    try await render()
    try #require(host.presentedWidth == width)
  }

  func insertionOffset() throws -> Int {
    let editor = try #require(
      runLoop.presentedSemanticSnapshot.accessibilityNodes.first { $0.role == .textEditor })
    return try #require(editor.textInput?.insertionOffset)
  }
}

private final class ResizableHost: TerminalHost {
  var surfaceSize: CellSize
  let capabilityProfile = TerminalCapabilityProfile.previewUnicode
  let appearance = TerminalAppearance.fallback
  private(set) var presentedWidth: Int?

  init(surfaceSize: CellSize) { self.surfaceSize = surfaceSize }
  func enterSession() throws {}
  func exitSession() throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}
  func writeInvalidatingBaseline(_: String) throws {}
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    presentedWidth = surface.size.width
    return .fullRepaint(for: surface, capabilityProfile: capabilityProfile)
  }
}

private final class NoKeys: InputReading {
  func events() -> AsyncStream<KeyPress> { AsyncStream { $0.finish() } }
}
