import Foundation
package import SwiftTUICore
package import SwiftTUIRuntime
package import SwiftTUIViews
import Testing

/// A scene on the framework's run loop, driven through raw input and inspected
/// from the inside. The suites of this package use it.
///
/// ## Which harness to choose
///
/// Use this harness to test the framework: it exposes ``runLoop``, the sizes of
/// the live registries, focus by identity, and pointer input at a text or a
/// point. It runs on the wall clock, so a test that depends on the time of a
/// frame does not belong here.
///
/// Use ``RunLoopTestHarness`` to test what a scene shows at a point in time: an
/// animation, a transition, a gesture's timer. It has a virtual clock and no
/// access to the run loop. It is also the one that a package outside this
/// repository can import.
///
/// Both harnesses drive the synchronous frame driver, one call at a time, and
/// never start `RunLoop.run()` or its event pump. A test of the event loop, the
/// asynchronous driver or the terminal needs a real session
/// (`RealTerminalJourneySupport.swift`).
///
/// Call ``shutdown()`` when the test ends: it cancels the scene's tasks.
@MainActor
package final class StressRuntimeHarness<Content: View> {
  private let terminal: StressRecordingHost
  package let runLoop: SwiftTUIRuntime.RunLoop<Int, Content>
  private let rootIdentity: Identity
  private var acquiredFrames = 0
  private var didShutdown = false

  package init(
    rootIdentity: Identity,
    size: CellSize,
    // Drag-to-pan and the scroll-takeover threshold are host-declared (see
    // `PointerInputCapabilities.supportsScrollPanning`), so a scenario that
    // exercises either has to say it is running on a touch-style host.
    pointerInputCapabilities: PointerInputCapabilities = .cellOnly,
    // `RunLoop.run` turns selective evaluation on after the first frame, and
    // so does this harness: a state write's own frame then evaluates only the
    // dirty frontier. Pass `false` only for a scenario that measures a full
    // root evaluation on purpose.
    selectiveEvaluation: Bool = true,
    @ViewBuilder content: @escaping () -> Content
  ) throws {
    let terminal = StressRecordingHost(
      surfaceSize: size,
      pointerInputCapabilities: pointerInputCapabilities
    )
    let scheduler = FrameScheduler()
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = SwiftTUIRuntime.RunLoop(
      rootIdentity: rootIdentity,
      host: terminal,
      inputReader: StressEmptyKeyReader(),
      signalReader: StressEmptySignalReader(),
      scheduler: scheduler,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [rootIdentity]),
      focusTracker: focusTracker,
      proposal: .init(width: size.width, height: size.height),
      viewBuilder: { _, _ in content() }
    )
    focusTracker.invalidator = scheduler
    self.terminal = terminal
    self.runLoop = runLoop
    self.rootIdentity = rootIdentity

    scheduler.requestInvalidation(of: [rootIdentity])
    _ = try render()
    if selectiveEvaluation {
      runLoop.renderer.enableSelectiveEvaluation()
    }
  }

  package var frame: String {
    terminal.frames.last ?? ""
  }

  package var activeTaskCount: Int {
    runLoop.lifecycleCoordinator.activeTaskCount
  }

  package var activeTaskDescriptorCount: Int {
    runLoop.lifecycleCoordinator.activeTaskDescriptors.values.reduce(0) {
      $0 + $1.count
    }
  }

  package var lifecycleRegistrationCount: Int {
    let snapshot = runLoop.liveLifecycleRegistry.snapshot()
    return snapshot.appearRegistrations.count
      + snapshot.disappearRegistrations.count
      + snapshot.changeRegistrations.count
  }

  package var actionRegistrationCount: Int {
    runLoop.liveActionRegistry.snapshot().count
  }

  package var pointerHandlerCount: Int {
    runLoop.livePointerHandlerRegistry.snapshot().count
  }

  package var pointerHoverHandlerCount: Int {
    runLoop.livePointerHandlerRegistry.snapshotHover().values.reduce(0) { $0 + $1.count }
  }

  package var gestureRecognizerCount: Int {
    runLoop.liveGestureRegistry.snapshot().count
  }

  package var gestureStateBindingCount: Int {
    runLoop.liveGestureStateRegistry.snapshot().values.reduce(0) { count, bindings in
      count + bindings.count
    }
  }

  package var defaultFocusRegistrationCount: Int {
    let snapshot = runLoop.liveDefaultFocusRegistry.snapshot()
    return snapshot.scopes.count + snapshot.candidates.count
  }

  package var focusBindingRegistrationCount: Int {
    runLoop.liveFocusBindingRegistry.snapshot().count
  }

  package var focusRegionCount: Int {
    runLoop.focusTracker.focusRegions.count
  }

  package var focusModalRestorationStackCount: Int {
    runLoop.focusTracker.modalRestorationDepth
  }

  package var preferenceObservationRegistrationCount: Int {
    runLoop.livePreferenceObservationRegistry.snapshot().count
  }

  package var terminationHandlerCount: Int {
    runLoop.liveTerminationRegistry.snapshot().values.reduce(0) {
      count,
      handlers in
      count + handlers.count
    }
  }

  package var keyPressHandlerCount: Int {
    runLoop.liveKeyHandlerRegistry.snapshotKeyPressHandlers().values.reduce(0) {
      count,
      handlers in
      count + handlers.count
    }
  }

  package var pasteHandlerCount: Int {
    runLoop.liveKeyHandlerRegistry.snapshotPasteHandlers().values.reduce(0) {
      count,
      handlers in
      count + handlers.count
    }
  }

  package var focusedValueRegistrationCount: Int {
    runLoop.liveFocusedValuesRegistry.snapshot().count
  }

  package var focusedValueDescendantIdentityCount: Int {
    runLoop.liveFocusedValuesRegistry.snapshot().reduce(0) { count, registration in
      count + registration.descendantIdentities.count
    }
  }

  package var keyCommandRegistrationCount: Int {
    runLoop.liveCommandRegistry.snapshot().keyCommandsByScope.values.reduce(0) {
      count,
      commands in
      count + commands.count
    }
  }

  package var dropDestinationRegistrationCount: Int {
    runLoop.liveDropDestinationRegistry.snapshot().handlersByScope.count
  }

  package var scrollPositionRegistrationCount: Int {
    runLoop.liveScrollPositionRegistry.snapshot().count
  }

  package var scrollRevealAnchorCount: Int {
    runLoop.liveScrollPositionRegistry.revealAnchorCount
  }

  package func shutdown() {
    guard !didShutdown else {
      return
    }
    didShutdown = true
    runLoop.lifecycleCoordinator.shutdown()
  }

  /// Renders after a mutation the graph cannot see: a probe box the fixture
  /// reads is an ordinary class property, so writing it invalidates nothing.
  /// Requesting the root's invalidation makes the observing render explicit
  /// instead of depending on a frame some earlier interaction left pending.
  ///
  /// Root invalidation disables selective evaluation for that frame
  /// (`FrameResolveState.selectiveEvaluationDecision`, `.rootInvalidated`),
  /// so this always renders a full root evaluation even on a harness created
  /// with `selectiveEvaluation: true`. After a `@State` write — which
  /// schedules its own frame — use `render()` instead: on such a harness
  /// that frame is the run loop's selective dirty-frontier frame, the shape
  /// production renders.
  @discardableResult
  package func renderAfterExternalMutation() throws -> String {
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    return try render()
  }

  @discardableResult
  package func render() throws -> String {
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
    return try #require(terminal.frames.last)
  }

  package func point(forText text: String, chooseLast: Bool = false) -> Point? {
    terminal.centerOfText(text, chooseLast: chooseLast)
  }

  @discardableResult
  package func clickText(_ label: String, chooseLast: Bool = false) throws -> String {
    let point = try #require(
      terminal.centerOfText(label, chooseLast: chooseLast),
      "could not find '\(label)' in frame:\n\(frame)"
    )
    return try click(point)
  }

  @discardableResult
  package func click(_ point: Point) throws -> String {
    #expect(
      runLoop.handle(
        RuntimeEvent.input(InputEvent.mouse(.init(kind: .down(.primary), location: point)))
      ) == nil
    )
    _ = try render()
    #expect(
      runLoop.handle(
        RuntimeEvent.input(InputEvent.mouse(.init(kind: .up(.primary), location: point)))
      ) == nil
    )
    return try render()
  }

  @discardableResult
  package func pressKey(_ keyPress: KeyPress) throws -> String {
    #expect(runLoop.handleKeyPress(keyPress) == nil)
    return try render()
  }

  @discardableResult
  package func paste(_ content: String) throws -> String {
    runLoop.handlePaste(PasteEvent(content: content))
    return try render()
  }

  @discardableResult
  package func focus(_ identity: Identity) throws -> String {
    let changed = runLoop.focusTracker.setFocus(to: identity)
    #expect(changed || runLoop.focusTracker.currentFocusIdentity == identity)
    return try render()
  }

  @discardableResult
  package func focusText(_ label: String, chooseLast: Bool = false) throws -> String {
    try focus(focusIdentity(forText: label, chooseLast: chooseLast))
  }

  package func focusIdentity(forText label: String, chooseLast: Bool = false) throws -> Identity {
    let point = try #require(
      terminal.centerOfText(label, chooseLast: chooseLast),
      "could not find focus target '\(label)' in frame:\n\(frame)"
    )
    let region = try #require(
      runLoop.focusTracker.focusRegions.last(where: { $0.rect.contains(point.containingCell) }),
      "could not find a focus region containing '\(label)' at \(point)"
    )
    return region.identity
  }

  @discardableResult
  package func requestTermination(
    _ exitReason: RunLoopExitReason
  ) throws -> (disposition: TerminationDisposition, frame: String) {
    let disposition = runLoop.terminationDisposition(for: exitReason)
    return (disposition, try render())
  }

  @discardableResult
  package func drop(paths: [DroppedPath], context: DropContext = .init()) throws -> String {
    #expect(
      runLoop.handle(
        RuntimeEvent.input(.drop(paths: paths, context: context))
      ) == nil
    )
    return try render()
  }

  @discardableResult
  package func drag(from start: Point, to end: Point) throws -> String {
    _ = try sendMouse(.down(.primary), at: start)
    _ = try sendMouse(.dragged(.primary), at: end)
    return try sendMouse(.up(.primary), at: end)
  }

  @discardableResult
  package func movePointer(to point: Point) throws -> String {
    try sendMouse(.moved, at: point)
  }

  @discardableResult
  package func scrollPointer(at point: Point, deltaX: Int = 0, deltaY: Int) throws -> String {
    try sendMouse(.scrolled(deltaX: deltaX, deltaY: deltaY), at: point)
  }

  @discardableResult
  package func sendMouse(_ kind: MouseEvent.Kind, at point: Point) throws -> String {
    #expect(
      runLoop.handle(
        RuntimeEvent.input(InputEvent.mouse(.init(kind: kind, location: point)))
      ) == nil
    )
    return try render()
  }

}

private final class StressRecordingHost: TerminalHost {
  let surfaceSize: CellSize
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  /// Defaults to the terminal paradigm; direct-manipulation scenarios pass a
  /// touch-style declaration so the scroll body claims drags at all.
  let pointerInputCapabilities: PointerInputCapabilities
  private(set) var frames: [String] = []
  private var lastPresentedSurface: RasterSurface?

  init(
    surfaceSize: CellSize,
    pointerInputCapabilities: PointerInputCapabilities = .cellOnly
  ) {
    self.surfaceSize = surfaceSize
    self.pointerInputCapabilities = pointerInputCapabilities
  }

  func enterSession() throws {}
  func exitSession() throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    let rendered = TerminalSurfaceRenderer(capabilityProfile: capabilityProfile).render(surface)
    // CRLF is one Character; strip the carriage-return scalar, not a grapheme.
    frames.append(String(String.UnicodeScalarView(rendered.unicodeScalars.filter { $0 != "\r" })))
    lastPresentedSurface = surface
    return .init(
      bytesWritten: 0,
      linesTouched: surface.size.height,
      cellsChanged: surface.size.width * surface.size.height,
      strategy: .fullRepaint
    )
  }

  func writeInvalidatingBaseline(_ output: String) throws {
    frames.append(String(String.UnicodeScalarView(output.unicodeScalars.filter { $0 != "\r" })))
  }

  func centerOfText(_ target: String, chooseLast: Bool = false) -> Point? {
    guard let surface = lastPresentedSurface else {
      return nil
    }

    let rows = chooseLast ? Array(surface.lines.indices.reversed()) : Array(surface.lines.indices)
    for row in rows {
      let line = surface.lines[row]
      let options: String.CompareOptions = chooseLast ? .backwards : []
      guard let range = line.range(of: target, options: options) else {
        continue
      }
      let column = line.distance(from: line.startIndex, to: range.lowerBound)
      return Point(CellPoint(x: column + target.count / 2, y: row))
    }
    return nil
  }
}

private final class StressEmptyKeyReader: InputReading {
  func events() -> AsyncStream<KeyPress> {
    AsyncStream { $0.finish() }
  }
}

private final class StressEmptySignalReader: SignalReading {
  func events() -> AsyncStream<String> {
    AsyncStream { $0.finish() }
  }
}
