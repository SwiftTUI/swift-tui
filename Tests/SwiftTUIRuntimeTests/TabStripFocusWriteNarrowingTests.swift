@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Strip-focus state writes: a Tab/arrow key dispatched to a focused
/// `TabView` writes `storedFocusedTabIndex`, whose reader is the TabView body
/// itself — so reader attribution invalidates the near-root container identity
/// and conflict-denies the whole cone, recomputing the content subtree and
/// every unchanged strip item on each keypress.
///
/// The narrowing: the write certifies its value-impact cone (the flipped strip
/// items plus the overflow trigger), which replaces reader-derived invalidation
/// when every certified identity resolves onto live graph work. The body
/// re-run itself rides the dirty ledger, so only reuse denial narrows.
/// Custom styles keep reader attribution even when every route is live.
@MainActor
@Suite(.serialized)
struct TabStripFocusWriteNarrowingTests {
  @Test(
    "Built-in strips spare the selected content on an arrow keypress",
    arguments: [AnyTabViewStyle.automatic, .underline, .literalTabs, .powerline])
  func builtInStylesSpareContent(_ style: AnyTabViewStyle) throws {
    let harness = try StripWriteHarness(rootLabel: "BuiltInStripRoot") { counter in
      StripWriteTabRoot(contentCounter: counter, style: style)
    }
    defer { harness.tearDown() }
    let control = try #require(harness.focusedIdentity)
    let before = try #require(harness.lastFrame)
    try #require(before.contains("content probe"))
    let evaluations = harness.contentCounter.count
    let invalidated = try harness.press(KeyPress(.arrowRight))
    #expect(
      invalidated == [
        tabItemIdentity(for: control, index: 0), tabItemIdentity(for: control, index: 1),
      ])
    #expect(harness.contentCounter.count == evaluations)
    #expect(try #require(harness.lastFrame).contains("content probe"))
    try harness.press(KeyPress(.space))
    #expect(try #require(harness.lastFrame).contains("second tab content"))
  }

  @Test("A routed custom style updates its separate indicators and spares unchanged content")
  func stripArrowKeypressSparesContent() throws {
    let harness = try StripWriteHarness(
      rootLabel: "StripWriteSpareRoot"
    ) { counter in
      StripWriteTabRoot(contentCounter: counter)
    }
    defer { harness.tearDown() }

    // Initial adoption focuses the TabView container itself: the fixture's
    // content deliberately hosts no focusables, bindings, or key handlers, so
    // the only recompute pressure on the probe is the write's invalidation.
    let focusedBefore = try #require(harness.focusedIdentity)
    let frameBefore = try #require(harness.lastFrame)
    #expect(frameBefore.contains(">One"))
    #expect(frameBefore.contains("direct:0"))
    #expect(frameBefore.contains("child:0"))
    let evaluationsBefore = harness.contentCounter.count

    // Arrow keys move the strip's focused item through the stored-focus-index
    // state slot without moving tracker focus. Both focus labels change,
    // while the authored content and selection stay the same.
    let invalidated = try harness.press(KeyPress(.arrowRight))
    #expect(invalidated.contains(focusedBefore))
    #expect(harness.focusedIdentity == focusedBefore)
    #expect(
      harness.contentCounter.count == evaluationsBefore,
      """
      the tab content probe re-evaluated \
      \(harness.contentCounter.count - evaluationsBefore) time(s) during an \
      arrow-key strip focus move
      """
    )
    // The strip chrome itself must still update: the focused-item marker
    // moved, so the committed frame shows it on the next item.
    let frameAfterArrow = try #require(harness.lastFrame)
    #expect(frameAfterArrow.contains(">Two"))
    #expect(!frameAfterArrow.contains(">One"))
    #expect(frameAfterArrow.contains("direct:1"))
    #expect(frameAfterArrow.contains("child:1"))

    // A second move and the move back stay spared.
    try harness.press(KeyPress(.arrowRight))
    try harness.press(KeyPress(.arrowLeft))
    #expect(harness.contentCounter.count == evaluationsBefore)

    // Space commits the focused tab through the selection binding. That is a
    // genuine data write (the content payload changes), so the content MUST
    // recompute — the narrowing only covers the strip-focus slot, never the
    // selection axis.
    try harness.press(KeyPress(.space))
    let frameAfterCommit = try #require(harness.lastFrame)
    #expect(frameAfterCommit.contains("second tab content"))
  }

  @Test("a custom style without route stamps keeps the strip fresh")
  func customStyleWithoutRouteStampsKeepsStripFresh() throws {
    let harness = try StripWriteHarness(
      rootLabel: "StripWriteFallbackRoot"
    ) { counter in
      StripWriteUnroutedStyleTabRoot(contentCounter: counter)
    }
    defer { harness.tearDown() }

    // Omitting the pointer targets must not affect keyboard navigation.
    let frameBefore = try #require(harness.lastFrame)
    #expect(frameBefore.contains(">One"))
    try harness.press(KeyPress(.arrowRight))
    let frameAfter = try #require(harness.lastFrame)
    #expect(
      frameAfter.contains(">Two"),
      """
      the custom style's focused-item marker did not move after an arrow \
      keypress with no live routes
      """
    )
  }
}

// MARK: - Fixtures

@MainActor
private final class EvaluationCounter {
  private(set) var count = 0

  func record() {
    count += 1
  }
}

private struct ContentEvaluationProbe: View {
  let counter: EvaluationCounter

  var body: some View {
    counter.record()
    return Text("content probe")
  }
}

/// Binding-free and handler-free, with no focusables: initial focus adoption
/// lands on the TabView container, so arrow keypresses dispatch to its key
/// handler and the probe measures only the write's invalidation cone.
private struct StripWriteTabRoot: View {
  let contentCounter: EvaluationCounter
  var style = AnyTabViewStyle(MarkerTabViewStyle(routesItems: true))
  @State private var selection = 0

  var body: some View {
    TabView(selection: $selection) {
      Tab("One", value: 0) {
        VStack {
          Text("first tab content")
          ContentEvaluationProbe(counter: contentCounter)
        }
      }
      Tab("Two", value: 1) {
        Text("second tab content")
      }
      Tab("Three", value: 2) {
        Text("third tab content")
      }
    }
    .tabViewStyle(style)
  }
}

/// The focus indicators outside the pointer targets must track the item markers.
private struct MarkerTabViewStyle: TabViewStyle, Equatable {
  var routesItems: Bool

  var snapshotLabel: String {
    "MarkerTabViewStyle"
  }

  @MainActor
  func resolveStyle(
    for configuration: TabViewStyleConfiguration
  ) -> ResolvedTabViewStyle {
    .init(
      stripHeight: 1,
      visibleOptionIndices: Array(configuration.options.indices),
      overflowMenu: nil
    )
  }

  @MainActor
  func makeBody(
    configuration: TabViewStyleBodyConfiguration
  ) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 1) {
        ForEach(Array(configuration.items.indices), id: \.self) { index in
          let item = configuration.items[index]
          if routesItems {
            item.route {
              markerText(for: item)
            }
          } else {
            markerText(for: item)
          }
        }
      }
      Text("direct:\(configuration.focusedIndex ?? -1)")
      StripFocusLabel(index: configuration.focusedIndex)
      configuration.content
    }
  }

  @MainActor
  private func markerText(for item: TabViewStyleItemConfiguration) -> Text {
    Text(item.isFocused ? ">\(item.label.displayText)" : " \(item.label.displayText)")
  }
}

private struct StripFocusLabel: View {
  let index: Int?

  var body: some View {
    Text("child:\(index ?? -1)")
  }
}

private struct StripWriteUnroutedStyleTabRoot: View {
  let contentCounter: EvaluationCounter
  @State private var selection = 0

  var body: some View {
    TabView(selection: $selection) {
      Tab("One", value: 0) {
        ContentEvaluationProbe(counter: contentCounter)
      }
      Tab("Two", value: 1) {
        Text("second tab content")
      }
    }
    .tabViewStyle(MarkerTabViewStyle(routesItems: false))
  }
}

// MARK: - Harness

@MainActor
private final class StripWriteHarness<Root: View> {
  let contentCounter = EvaluationCounter()
  private let terminal: FrameRecordingTerminalHost
  private let runLoop: RunLoop<Int, Root>
  private var acquiredFrames = 0

  init(
    rootLabel: String,
    viewBuilder: @escaping @MainActor (EvaluationCounter) -> Root
  ) throws {
    let terminalSize = CellSize(width: 72, height: 16)
    let terminal = FrameRecordingTerminalHost(surfaceSize: terminalSize)
    let rootIdentity = testIdentity(rootLabel)
    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = terminal.appearance
    environmentValues.terminalSize = terminalSize
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let counter = contentCounter
    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      host: terminal,
      terminalInputReader: StripWriteInputReader(),
      signalReader: ImmediateFinishSignalReader(),
      scheduler: FrameScheduler(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [rootIdentity]),
      focusTracker: focusTracker,
      environmentValues: environmentValues,
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in viewBuilder(counter) }
    )
    runLoop.installFocusTrackerInvalidator()
    // Far-future readiness: every scheduled follow-up frame is consumable in
    // the same drain, so `settle()` reaches a true steady state.
    runLoop.frameClock = { .now().advanced(by: .seconds(3600)) }
    self.terminal = terminal
    self.runLoop = runLoop

    runLoop.scheduler.requestInvalidation(of: [runLoop.rootIdentity])
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
    runLoop.renderer.enableSelectiveEvaluation()
    // Drain focus-adoption follow-up frames, then render once more from the
    // root so the steady-state frame includes the adopted focus indicator
    // (the assertions below compare focused-item markers).
    try settle()
    runLoop.scheduler.requestInvalidation(of: [runLoop.rootIdentity])
    try settle()
  }

  func tearDown() {}

  var focusedIdentity: Identity? {
    runLoop.focusTracker.currentFocusIdentity
  }

  var lastFrame: String? {
    terminal.frames.last
  }

  /// Renders until no further frames commit (bounded, in case a fixture
  /// schedules unexpectedly).
  func settle(maxDrains: Int = 5) throws {
    for _ in 0..<maxDrains {
      let before = acquiredFrames
      try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
      if acquiredFrames == before {
        return
      }
    }
  }

  @discardableResult
  func press(_ keyPress: KeyPress) throws -> Set<Identity> {
    #expect(runLoop.handleKeyPress(keyPress) == nil)
    let invalidated = runLoop.schedulerPendingInvalidations()
    try settle()
    return invalidated
  }
}

private final class StripWriteInputReader: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}
