@_spi(Testing) import SwiftTUITestSupport
import Synchronization
import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Testing) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

// Characterization tests for keyboard activation.
//
// Return or Space on a focused control runs the control's action and commits
// one frame. The key presses nothing: `pressedIdentity` names the control that
// a pointer holds, so `isPressed` on a style configuration is never true for a
// key. An action whose effect the graph does not track keeps its follow-up
// frame, as an accessibility activation does.
//
// A recording style logs every `isPressed` value together with the number of
// frames committed since the input. Committed frames are counted from the run
// loop's progress probe.

// MARK: - Terminal bytes through RunLoop.run()

@MainActor
@Suite(
  "Keyboard activation: terminal bytes through RunLoop.run()",
  .serialized, .timeLimit(.minutes(1)))
struct KeyboardActivationRunSessionCharacterizationTests {
  // A Button that writes state commits one frame for one Return or Space. The
  // action runs before the frame, which draws the new state. The style never
  // sees `isPressed == true` for a key.
  @Test(arguments: KeyboardActivationKey.allCases)
  func buttonThatWritesStateCommitsOneFrameAndNoPress(
    key: KeyboardActivationKey
  ) async throws {
    let log = KeyboardActivationLog()
    let session = try await KeyboardActivationSession.start(named: "StateButton-\(key.rawValue)") {
      KeyboardStateButtonFixture(log: log)
    }
    defer { session.stop() }
    session.attach(log)
    #expect(session.frames == ["count=0 | pressed=0 Go"])

    let response = try await session.send(key.bytes)

    #expect(response.presented == ["count=1 | pressed=0 Go"])
    #expect(response.committed == 1)
    #expect(response.progress == [.eventDrain, .frameCommitted, .drainPassEnded])
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(session.pressedIdentity == nil)
    // The run loop's own count for the session: the first frame and this one.
    #expect(try await session.finish() == 2)
  }

  // The one frame does not depend on the render mode.
  @Test(arguments: [RuntimeRenderMode.sync, .async, .asyncNoCancel, .asyncNoDrop])
  func buttonThatWritesStateCommitsOneFrameInEveryRenderMode(
    mode: RuntimeRenderMode
  ) async throws {
    let log = KeyboardActivationLog()
    let session = try await KeyboardActivationSession.start(
      named: "StateButton-\(mode.rawValue)", renderMode: mode
    ) {
      KeyboardStateButtonFixture(log: log)
    }
    defer { session.stop() }
    session.attach(log)

    let response = try await session.send(KeyboardActivationKey.returnKey.bytes)

    #expect(response.presented == ["count=1 | pressed=0 Go"])
    #expect(response.committed == 1)
    #expect(response.progress == [.eventDrain, .frameCommitted, .drainPassEnded])
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(try await session.finish() == 2)
  }

  // When the action changes something the graph does not track, the first frame
  // answers the input and resolves nothing in the button, so it still shows
  // the old value. The follow-up invalidation is flushed after that commit,
  // and the second frame shows the effect.
  @Test(arguments: KeyboardActivationKey.allCases)
  func buttonWithAnUntrackedEffectShowsItInTheSecondFrame(
    key: KeyboardActivationKey
  ) async throws {
    let log = KeyboardActivationLog()
    let box = KeyboardUntrackedBox()
    let session = try await KeyboardActivationSession.start(
      named: "UntrackedButton-\(key.rawValue)"
    ) {
      KeyboardUntrackedButtonFixture(log: log, box: box)
    }
    defer { session.stop() }
    session.attach(log)
    #expect(session.frames == ["box=0 | pressed=0 Go"])

    let response = try await session.send(key.bytes)

    #expect(box.value == 1)
    #expect(response.presented == ["box=0 | pressed=0 Go", "box=1 | pressed=0 Go"])
    #expect(response.committed == 2)
    #expect(
      response.progress == [.eventDrain, .frameCommitted, .frameCommitted, .drainPassEnded])
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 1)])
    #expect(try await session.finish() == 3)
  }

  // Toggle: the binding is written before the one frame, which draws the toggle
  // on and not pressed.
  @Test(arguments: KeyboardActivationKey.allCases)
  func toggleCommitsOneFrameAndNoPress(key: KeyboardActivationKey) async throws {
    let log = KeyboardActivationLog()
    let session = try await KeyboardActivationSession.start(named: "Toggle-\(key.rawValue)") {
      KeyboardToggleFixture(log: log)
    }
    defer { session.stop() }
    session.attach(log)
    #expect(session.frames == ["pressed=0 off Wifi"])

    let response = try await session.send(key.bytes)

    #expect(response.presented == ["pressed=0 on Wifi"])
    #expect(response.committed == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(try await session.finish() == 2)
  }

  // Link: the open-link action runs before the one frame. A link style returns
  // a resolved style and draws no text of its own, so the style log shows that
  // the link was not pressed.
  @Test(arguments: KeyboardActivationKey.allCases)
  func linkCommitsOneFrameAndItsStyleSeesNoPress(
    key: KeyboardActivationKey
  ) async throws {
    let log = KeyboardActivationLog()
    let session = try await KeyboardActivationSession.start(named: "Link-\(key.rawValue)") {
      KeyboardLinkFixture(log: log)
    }
    defer { session.stop() }
    session.attach(log)
    #expect(session.frames == ["opened=0 | Docs"])

    let response = try await session.send(key.bytes)

    #expect(response.presented == ["opened=1 | Docs"])
    #expect(response.committed == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(try await session.finish() == 2)
  }

  // DisclosureGroup: the binding is written before the one frame, which draws
  // the content and a trigger that is not pressed.
  @Test(arguments: KeyboardActivationKey.allCases)
  func disclosureGroupCommitsOneFrameAndNoPress(
    key: KeyboardActivationKey
  ) async throws {
    let log = KeyboardActivationLog()
    let session = try await KeyboardActivationSession.start(named: "Disclosure-\(key.rawValue)") {
      KeyboardDisclosureFixture(log: log)
    }
    defer { session.stop() }
    session.attach(log)
    #expect(session.frames == ["pressed=0 collapsed Details"])

    let response = try await session.send(key.bytes)

    #expect(response.presented == ["pressed=0 expanded Details | detail"])
    #expect(response.committed == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(try await session.finish() == 2)
  }

  // Menu: one frame opens the menu. The style never sees `isPressed == true`
  // for a key.
  @Test(arguments: KeyboardActivationKey.allCases)
  func menuOpensInOneFrameAndNoPress(key: KeyboardActivationKey) async throws {
    let log = KeyboardActivationLog()
    let session = try await KeyboardActivationSession.start(named: "Menu-\(key.rawValue)") {
      KeyboardMenuFixture(log: log)
    }
    defer { session.stop() }
    session.attach(log)
    #expect(session.frames == ["pressed=0 closed Options"])

    let response = try await session.send(key.bytes)

    #expect(response.committed == 1)
    #expect(response.presented.count == 1)
    #expect(response.presented.first?.hasPrefix("pressed=0 open Options | ") == true)
    #expect(!log.styleValues.contains(true))
    #expect(session.pressedIdentity == nil)
    #expect(try await session.finish() == 2)
  }
}

// MARK: - Synchronous frame driver

// These tests drive the run loop without `run()`: an event goes in through
// `handle(.input(...))`, or straight to `handleKeyPress`, and the synchronous
// driver drains the frames. The whole of each test runs on the main actor with
// no suspension, so the run loop's `pressedIdentity` can be read between the
// event and its frames.
@MainActor
@Suite("Keyboard activation: synchronous frame driver")
struct KeyboardActivationSynchronousDriverCharacterizationTests {
  // A direct `handleKeyPress` call, the way many tests send a key, skips the
  // input request that an input event makes. The branch that handles the key
  // requests a frame itself, as the accessibility path does, so an untracked
  // effect is drawn on this path too.
  @Test func directHandleKeyPressWithAnUntrackedEffectRequestsItsOwnFrame() throws {
    let log = KeyboardActivationLog()
    let box = KeyboardUntrackedBox()
    let driver = try KeyboardSynchronousDriver("UntrackedDirect") {
      KeyboardUntrackedButtonFixture(log: log, box: box)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)
    #expect(driver.lines == ["box=0", "pressed=0 Go"])

    driver.callHandleKeyPress(KeyPress(.return))

    #expect(box.value == 1)
    #expect(log.events == [.action(afterFrames: 0)])
    #expect(driver.pressedIdentity == nil)
    #expect(driver.hasPendingFrame)

    #expect(try driver.render() == 2)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 1)])
    #expect(driver.lines == ["box=1", "pressed=0 Go"])
    #expect(driver.pressedIdentity == nil)
  }

  // A pointer that is held on the button changes nothing about a key: a direct
  // `handleKeyPress` and an input event both run the action and draw its
  // untracked effect, and the button stays pressed.
  @Test func keyOnAHeldButtonWithAnUntrackedEffectDrawsItOnBothEntryPaths() throws {
    let log = KeyboardActivationLog()
    let box = KeyboardUntrackedBox()
    let driver = try KeyboardSynchronousDriver("UntrackedHeld") {
      KeyboardUntrackedButtonFixture(log: log, box: box)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)
    let point = try #require(driver.harness.point(forText: "Go"))
    _ = try driver.harness.sendMouse(.down(.primary), at: point)
    #expect(driver.lines == ["box=0", "pressed=1 Go"])

    log.mark()
    driver.callHandleKeyPress(KeyPress(.return))

    #expect(box.value == 1)
    #expect(driver.hasPendingFrame)
    #expect(try driver.render() == 2)
    #expect(log.events == [.action(afterFrames: 0), .pressed(afterFrames: 1)])
    #expect(driver.lines == ["box=1", "pressed=1 Go"])

    log.mark()
    driver.sendKey(KeyPress(.return))

    #expect(box.value == 2)
    #expect(try driver.render() == 2)
    #expect(log.events == [.action(afterFrames: 0), .pressed(afterFrames: 1)])
    #expect(driver.lines == ["box=2", "pressed=1 Go"])
  }

  // For a Button that writes state, the direct call and the input event give
  // the same result: the action before any frame, then one frame.
  @Test func buttonThatWritesStateCommitsOneFrameOnBothEntryPaths() throws {
    let log = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("StateButton") {
      KeyboardStateButtonFixture(log: log)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)

    driver.callHandleKeyPress(KeyPress(.return))
    #expect(try driver.render() == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(driver.lines == ["count=1", "pressed=0 Go"])

    log.mark()
    driver.sendKey(KeyPress(.space))
    #expect(try driver.render() == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(driver.lines == ["count=2", "pressed=0 Go"])
  }

  // A key sets no pressed identity: not between the key and its frame, not
  // while the frame resolves, and not after it commits. The frame needs no
  // cleanup, so the drain pass ends after it.
  @Test func keySetsNoPressedIdentityAndNeedsNoCleanupFrame() throws {
    let log = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("Cleanup") {
      KeyboardStateButtonFixture(log: log)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)
    #expect(driver.focus != nil)
    #expect(driver.pressedIdentity == nil)

    driver.sendKey(KeyPress(.return))

    #expect(driver.pressedIdentity == nil)
    #expect(log.events == [.action(afterFrames: 0)])

    let eventsBefore = driver.probe.events.count
    #expect(try driver.render() == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(log.pressedIdentityAtStyleEvaluations == [nil])
    #expect(driver.progress(since: eventsBefore) == [.frameCommitted, .drainPassEnded])
    #expect(driver.pressedIdentity == nil)
  }

  // Return on a focused view that registers no action presses nothing. The
  // input request still commits one frame.
  @Test func returnOnAFocusableViewWithNoActionPressesNothing() throws {
    let driver = try KeyboardSynchronousDriver("NoAction") {
      Text("Plain").focusable()
    }
    defer { driver.harness.shutdown() }
    #expect(driver.focus != nil)

    driver.sendKey(KeyPress(.return))

    #expect(driver.pressedIdentity == nil)
    #expect(try driver.render() == 1)
    #expect(driver.pressedIdentity == nil)
    #expect(driver.lines == ["Plain"])
  }

  // An accessibility activation runs the action with no press, as a key does:
  // the style never sees `isPressed == true`, and a Button that writes state
  // commits one frame.
  @Test func accessibilityActivationRunsTheActionWithNoPress() throws {
    let log = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("Accessibility") {
      KeyboardStateButtonFixture(log: log)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)

    try driver.activateButtonThroughAccessibility()

    #expect(driver.pressedIdentity == nil)
    #expect(log.events == [.action(afterFrames: 0)])
    #expect(try driver.render() == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(log.pressedIdentityAtStyleEvaluations == [nil])
    #expect(driver.lines == ["count=1", "pressed=0 Go"])
  }

  // An accessibility activation with an untracked effect commits two frames and
  // no press, as a key does. The first frame answers the input request and
  // resolves nothing in the button; the follow-up frame shows the effect.
  @Test func accessibilityActivationWithAnUntrackedEffectCommitsTwoFramesAndNoPress() throws {
    let log = KeyboardActivationLog()
    let box = KeyboardUntrackedBox()
    let driver = try KeyboardSynchronousDriver("AccessibilityUntracked") {
      KeyboardUntrackedButtonFixture(log: log, box: box)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)

    try driver.activateButtonThroughAccessibility()

    #expect(box.value == 1)
    #expect(driver.pressedIdentity == nil)
    #expect(try driver.render() == 2)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 1)])
    #expect(driver.lines == ["box=1", "pressed=0 Go"])
  }

  // A pointer press that is held on the button survives Return: one frame
  // commits and the style never sees released. The action runs while the
  // pointer is held, and the pointer release runs it again.
  @Test func heldPointerPressOnTheActivatedButtonSurvivesReturn() throws {
    let log = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("HeldSame") {
      KeyboardStateButtonFixture(log: log)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)
    let button = try #require(driver.focus)
    let point = try #require(driver.harness.point(forText: "Go"))

    #expect(try driver.sendMouse(.down(.primary), at: point) == 1)
    #expect(log.events == [.pressed(afterFrames: 0)])
    #expect(driver.pressedIdentity == button)
    #expect(driver.focus == button)

    log.mark()
    driver.sendKey(KeyPress(.return))
    #expect(driver.pressedIdentity == button)

    #expect(try driver.render() == 1)
    #expect(log.events == [.action(afterFrames: 0), .pressed(afterFrames: 0)])
    #expect(driver.pressedIdentity == button)
    #expect(driver.lines == ["count=1", "pressed=1 Go"])

    log.mark()
    #expect(try driver.sendMouse(.up(.primary), at: point) == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(driver.pressedIdentity == nil)
    #expect(driver.lines == ["count=2", "pressed=0 Go"])
  }

  // A pointer held on one button while Return activates another: one frame
  // commits, the held button stays pressed, and the activated button is never
  // pressed.
  @Test func heldPointerPressOnAnotherButtonSurvivesReturn() throws {
    let heldLog = KeyboardActivationLog()
    let activatedLog = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("HeldOther") {
      KeyboardTwoButtonFixture(held: heldLog, activated: activatedLog)
    }
    defer { driver.harness.shutdown() }
    driver.attach(heldLog)
    driver.attach(activatedLog)
    let point = try #require(driver.harness.point(forText: "Hold"))

    _ = try driver.sendMouse(.down(.primary), at: point)
    let hold = try #require(driver.focus)
    #expect(driver.pressedIdentity == hold)

    driver.sendKey(KeyPress(.tab))
    _ = try driver.render()
    #expect(driver.focus != hold)
    #expect(driver.pressedIdentity == hold)
    #expect(driver.lines == ["count=0", "pressed=1 Hold", "pressed=0 Go"])

    heldLog.mark()
    activatedLog.mark()
    driver.sendKey(KeyPress(.return))
    #expect(driver.pressedIdentity == hold)

    #expect(try driver.render() == 1)
    #expect(heldLog.events == [.pressed(afterFrames: 0)])
    #expect(activatedLog.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(heldLog.pressedIdentityAtStyleEvaluations == [hold])
    #expect(driver.pressedIdentity == hold)
    #expect(driver.lines == ["count=1", "pressed=1 Hold", "pressed=0 Go"])
  }

  // The move filter only visits a control and its ancestors. A child
  // reading on behalf of the control would leave that path empty.
  @Test func controlsRecordFocusOnThePathOfTheComparisonTarget() throws {
    func check<Control: View>(
      _ name: String, @ViewBuilder control: @escaping () -> Control
    ) throws {
      let driver = try KeyboardSynchronousDriver(name, installsFocusFilter: true, content: control)
      defer { driver.harness.shutdown() }
      let focus = try #require(driver.focus, "\(name) needs a focus target")
      #expect(driver.runLoop.renderer.hasRuntimeFocusReaderOnPath(to: focus), "\(name)")
    }

    try check("Button") { Button("Other") {} }
    try check("Menu") { Menu("Options") { Button("One") {} } }
    try check("DisclosureGroup") {
      DisclosureGroup("Group", isExpanded: .constant(false)) { Text("Content") }
    }
    try check("Toggle") { Toggle("Toggle", isOn: .constant(false)) }
    try check("Slider") { Slider("Volume", value: .constant(5), in: 0...10) }
    try check("Stepper") { Stepper("Count", value: .constant(5), in: 0...10) }
    try check("Link") { Link("Docs", destination: "https://example.com") }
    try check("Picker") {
      Picker("Mode", selection: .constant("one")) { Text("One").tag("one") }
    }
    try check("TextField") { TextField("Name", text: .constant("")) }
    try check("SecureField") { SecureField("Password", text: .constant("")) }
    try check("TextEditor") { TextEditor(text: .constant("")) }
  }

  @Test(arguments: [true, false])
  func menuRepaintsFocusOnEntryAndExitIncludingAfterDismissal(narrowing: Bool) throws {
    let wasEnabled = FocusMoveInvalidationNarrowing.isEnabled
    FocusMoveInvalidationNarrowing.isEnabled = narrowing
    defer { FocusMoveInvalidationNarrowing.isEnabled = wasEnabled }
    let driver = try KeyboardSynchronousDriver("MenuFocus", installsFocusFilter: true) {
      VStack(alignment: .leading, spacing: 0) {
        Button("Other") {}
        Menu("Options") { Button("One") {} }
      }
    }
    defer { driver.harness.shutdown() }
    let other = try #require(driver.focus)
    #expect(!driver.lines.contains(where: { $0.hasPrefix("▌ Options") }))
    for shouldOpen in [false, true] {
      driver.sendKey(KeyPress(.tab))
      #expect(try driver.render() == 1)
      #expect(driver.focus != other)
      #expect(driver.lines.contains(where: { $0.hasPrefix("▌ Options") }))
      if shouldOpen {
        driver.sendKey(KeyPress(.return))
        #expect(try driver.render() == 1)
        #expect(driver.lines.contains { $0.contains("One") })
        driver.sendKey(KeyPress(.return))
        #expect(try driver.render() == 1)
        #expect(!driver.lines.contains { $0.contains("One") })
        #expect(driver.lines.contains(where: { $0.hasPrefix("▌ Options") }))
      }
      driver.sendKey(KeyPress(.tab))
      #expect(try driver.render() == 1)
      #expect(driver.focus == other)
      #expect(!driver.lines.contains(where: { $0.hasPrefix("▌ Options") }))
    }
    #expect(driver.committed == 6)
  }

  // With the focus wiring that `run()` installs and focus-move narrowing on
  // (the default), a Menu's trigger is not drawn pressed while the menu opens,
  // after it closes, or after focus moves to another control.
  @Test func menuStyleSeesNoPressUnderTheFocusWiringThatRunInstalls() throws {
    let wasEnabled = FocusMoveInvalidationNarrowing.isEnabled
    FocusMoveInvalidationNarrowing.isEnabled = true
    defer { FocusMoveInvalidationNarrowing.isEnabled = wasEnabled }
    let menuLog = KeyboardActivationLog()
    let otherLog = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("MenuNarrowed", installsFocusFilter: true) {
      KeyboardMenuAndButtonFixture(menu: menuLog, other: otherLog)
    }
    defer { driver.harness.shutdown() }
    driver.attach(menuLog)
    driver.attach(otherLog)
    let menu = try #require(driver.focus)
    #expect(driver.lines == ["pressed=0 closed Options", "pressed=0 Other"])

    driver.sendKey(KeyPress(.return))
    #expect(try driver.render() == 1)
    #expect(!menuLog.styleValues.isEmpty)
    #expect(!menuLog.styleValues.contains(true))
    #expect(driver.lines.first == "pressed=0 open Options")
    #expect(driver.pressedIdentity == nil)

    menuLog.mark()
    driver.sendKey(KeyPress(.return))
    #expect(try driver.render() == 1)
    #expect(menuLog.events == [.released(afterFrames: 0)])
    #expect(driver.lines == ["pressed=0 closed Options", "pressed=0 Other"])
    #expect(driver.pressedIdentity == nil)

    menuLog.mark()
    driver.sendKey(KeyPress(.tab))
    #expect(try driver.render() == 1)
    #expect(menuLog.events == [.released(afterFrames: 0)])
    #expect(driver.focus != menu)
    #expect(driver.lines == ["pressed=0 closed Options", "pressed=0 Other"])
  }

  // The same without focus-move narrowing: no focus filter is installed (the
  // plain harness), or its switch is off.
  @Test(arguments: [false, true])
  func menuStyleSeesNoPressWithoutFocusMoveNarrowing(
    installsFocusFilter: Bool
  ) throws {
    let wasEnabled = FocusMoveInvalidationNarrowing.isEnabled
    FocusMoveInvalidationNarrowing.isEnabled = !installsFocusFilter
    defer { FocusMoveInvalidationNarrowing.isEnabled = wasEnabled }
    let log = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver(
      "MenuPlain-\(installsFocusFilter)", installsFocusFilter: installsFocusFilter
    ) {
      KeyboardMenuFixture(log: log)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)
    #expect(driver.lines == ["pressed=0 closed Options"])

    driver.sendKey(KeyPress(.return))

    #expect(try driver.render() == 1)
    #expect(log.events == [.released(afterFrames: 0)])
    #expect(driver.lines.first == "pressed=0 open Options")
    #expect(driver.pressedIdentity == nil)
  }
}

// MARK: - Keys

enum KeyboardActivationKey: String, CaseIterable, Sendable, CustomTestStringConvertible {
  case returnKey = "Return"
  case space = "Space"

  /// The bytes a terminal sends for the key.
  var bytes: [UInt8] {
    switch self {
    case .returnKey: [0x0D]
    case .space: [0x20]
    }
  }

  var testDescription: String { rawValue }
}

// MARK: - Recording

/// Records, in order, each run of a control's action and each `isPressed`
/// value its style was asked to draw, with the number of frames committed
/// since `mark()`.
@MainActor
private final class KeyboardActivationLog {
  enum Event: Equatable, CustomStringConvertible {
    case action(afterFrames: Int)
    case pressed(afterFrames: Int)
    case released(afterFrames: Int)

    var description: String {
      switch self {
      case .action(let frames): "action@\(frames)"
      case .pressed(let frames): "pressed@\(frames)"
      case .released(let frames): "released@\(frames)"
      }
    }
  }

  /// Frames committed so far. Set by the driver the log is attached to.
  var committedFrames: @MainActor () -> Int = { 0 }
  /// The run loop's `pressedIdentity`. Set by the driver the log is attached to.
  var pressedIdentity: @MainActor () -> Identity? = { nil }

  private var baseline = 0
  private(set) var events: [Event] = []
  /// The run loop's `pressedIdentity` at each style evaluation since `mark()`.
  private(set) var pressedIdentityAtStyleEvaluations: [Identity?] = []

  /// Every `isPressed` value since `mark()`, in order.
  var styleValues: [Bool] {
    events.compactMap { event in
      switch event {
      case .action: nil
      case .pressed: true
      case .released: false
      }
    }
  }

  func mark() {
    baseline = committedFrames()
    events.removeAll()
    pressedIdentityAtStyleEvaluations.removeAll()
  }

  func recordAction() {
    events.append(.action(afterFrames: committedFrames() - baseline))
  }

  func recordStyle(isPressed: Bool) {
    let frames = committedFrames() - baseline
    events.append(isPressed ? .pressed(afterFrames: frames) : .released(afterFrames: frames))
    pressedIdentityAtStyleEvaluations.append(pressedIdentity())
  }
}

/// State the graph does not track: a plain reference the view reads.
@MainActor
private final class KeyboardUntrackedBox {
  var value = 0
}

// MARK: - Styles

private struct KeyboardRecordingButtonStyle: ButtonStyle {
  let log: KeyboardActivationLog

  func makeBody(configuration: ButtonStyleConfiguration) -> some View {
    log.recordStyle(isPressed: configuration.isPressed)
    return HStack(spacing: 1) {
      Text("pressed=\(configuration.isPressed ? 1 : 0)")
      configuration.label
    }
  }
}

private struct KeyboardRecordingToggleStyle: ToggleStyle {
  let log: KeyboardActivationLog

  func makeBody(configuration: ToggleStyleConfiguration) -> some View {
    log.recordStyle(isPressed: configuration.isPressed)
    return HStack(spacing: 1) {
      Text("pressed=\(configuration.isPressed ? 1 : 0)")
      Text(configuration.isOn ? "on" : "off")
      configuration.label
    }
  }
}

private struct KeyboardRecordingLinkStyle: LinkStyle {
  let log: KeyboardActivationLog

  func resolveStyle(for configuration: LinkStyleConfiguration) -> ResolvedLinkStyle {
    log.recordStyle(isPressed: configuration.isPressed)
    return ResolvedLinkStyle()
  }
}

private struct KeyboardRecordingMenuStyle: MenuStyle {
  let log: KeyboardActivationLog

  func makeBody(configuration: MenuStyleConfiguration) -> some View {
    log.recordStyle(isPressed: configuration.isPressed)
    return configuration.portal(resolvedStyle: .init()) {
      configuration.trigger {
        HStack(spacing: 1) {
          Text("pressed=\(configuration.isPressed ? 1 : 0)")
          Text(configuration.isPresented ? "open" : "closed")
          configuration.label
        }
      }
    }
  }
}

private struct KeyboardRecordingDisclosureGroupStyle: DisclosureGroupStyle {
  let log: KeyboardActivationLog

  func makeBody(configuration: DisclosureGroupStyleConfiguration) -> some View {
    log.recordStyle(isPressed: configuration.isPressed)
    return VStack(alignment: .leading, spacing: 0) {
      configuration.trigger {
        HStack(spacing: 1) {
          Text("pressed=\(configuration.isPressed ? 1 : 0)")
          Text(configuration.isExpanded ? "expanded" : "collapsed")
          configuration.label
        }
      }
      if configuration.isExpanded {
        configuration.content
      }
    }
  }
}

// MARK: - Fixtures

/// A Button whose action writes `@State` that the view draws.
private struct KeyboardStateButtonFixture: View {
  let log: KeyboardActivationLog
  @State private var count = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("count=\(count)")
      Button("Go") {
        log.recordAction()
        count += 1
      }
      .buttonStyle(KeyboardRecordingButtonStyle(log: log))
    }
  }
}

/// A Button whose action changes only a plain reference box that the view
/// reads, so the graph sees no write.
private struct KeyboardUntrackedButtonFixture: View {
  let log: KeyboardActivationLog
  let box: KeyboardUntrackedBox

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("box=\(box.value)")
      Button("Go") {
        log.recordAction()
        box.value += 1
      }
      .buttonStyle(KeyboardRecordingButtonStyle(log: log))
    }
  }
}

private struct KeyboardTwoButtonFixture: View {
  let held: KeyboardActivationLog
  let activated: KeyboardActivationLog
  @State private var count = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("count=\(count)")
      Button("Hold") {
        held.recordAction()
      }
      .buttonStyle(KeyboardRecordingButtonStyle(log: held))
      Button("Go") {
        activated.recordAction()
        count += 1
      }
      .buttonStyle(KeyboardRecordingButtonStyle(log: activated))
    }
  }
}

private struct KeyboardToggleFixture: View {
  let log: KeyboardActivationLog
  @State private var isOn = false

  var body: some View {
    let log = log
    let isOn = $isOn
    Toggle(
      "Wifi",
      isOn: Binding(
        get: { isOn.wrappedValue },
        set: { value in
          log.recordAction()
          isOn.wrappedValue = value
        })
    )
    .toggleStyle(KeyboardRecordingToggleStyle(log: log))
  }
}

/// A Link whose open-link action is replaced, so no program is started.
private struct KeyboardLinkFixture: View {
  let log: KeyboardActivationLog
  @State private var opened = 0

  var body: some View {
    let log = log
    let opened = $opened
    VStack(alignment: .leading, spacing: 0) {
      Text("opened=\(opened.wrappedValue)")
      Link("Docs", destination: "https://example.invalid/docs")
        .linkStyle(KeyboardRecordingLinkStyle(log: log))
    }
    .environment(
      \.openLinkAction,
      OpenLinkAction { _ in
        log.recordAction()
        opened.wrappedValue += 1
        return true
      })
  }
}

/// A Menu. Its expansion is the control's own state, so the log has no action
/// entry: the open or closed word in the trigger shows that the action ran.
private struct KeyboardMenuFixture: View {
  let log: KeyboardActivationLog

  var body: some View {
    Menu("Options") {
      Button("First") {}
    }
    .menuStyle(KeyboardRecordingMenuStyle(log: log))
  }
}

private struct KeyboardMenuAndButtonFixture: View {
  let menu: KeyboardActivationLog
  let other: KeyboardActivationLog

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Menu("Options") {
        Button("First") {}
      }
      .menuStyle(KeyboardRecordingMenuStyle(log: menu))
      Button("Other") {}
        .buttonStyle(KeyboardRecordingButtonStyle(log: other))
    }
  }
}

private struct KeyboardDisclosureFixture: View {
  let log: KeyboardActivationLog
  @State private var isExpanded = false

  var body: some View {
    let log = log
    let isExpanded = $isExpanded
    DisclosureGroup(
      "Details",
      isExpanded: Binding(
        get: { isExpanded.wrappedValue },
        set: { value in
          log.recordAction()
          isExpanded.wrappedValue = value
        })
    ) {
      Text("detail")
    }
    .disclosureGroupStyle(KeyboardRecordingDisclosureGroupStyle(log: log))
  }
}

// MARK: - Synchronous driver

/// `StressRuntimeHarness` with a progress probe, so a test can count the frames
/// that commit for one event.
@MainActor
private struct KeyboardSynchronousDriver<Content: View> {
  let harness: StressRuntimeHarness<Content>
  let probe: RunLoopProgressProbe

  /// `installsFocusFilter` installs the focus-tracker filter that `run()`
  /// installs and the plain harness leaves out.
  init(
    _ name: String,
    installsFocusFilter: Bool = false,
    @ViewBuilder content: @escaping () -> Content
  ) throws {
    harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("KeyboardActivation", name),
      size: CellSize(width: 40, height: 8),
      content: content)
    probe = RunLoopProgressProbe()
    harness.runLoop.progressProbe = probe
    if installsFocusFilter {
      harness.runLoop.installFocusTrackerInvalidator()
    }
  }

  var runLoop: SwiftTUIRuntime.RunLoop<Int, Content> { harness.runLoop }

  var committed: Int {
    probe.events.count { $0.kind == .frameCommitted }
  }

  var hasPendingFrame: Bool {
    runLoop.scheduler.hasPendingFrame(at: .now())
  }

  var focus: Identity? { runLoop.focusTracker.currentFocusIdentity }

  var pressedIdentity: Identity? { runLoop.pressedIdentity }

  /// The non-empty lines of the last presented frame.
  var lines: [String] {
    harness.frame.split(separator: "\n").map(String.init)
  }

  func attach(_ log: KeyboardActivationLog) {
    let probe = probe
    let runLoop = runLoop
    log.committedFrames = { probe.events.count { $0.kind == .frameCommitted } }
    log.pressedIdentity = { runLoop.pressedIdentity }
    log.mark()
  }

  /// Sends a key as an input event. `handle(.input(.key))` makes the input
  /// request, as the event loop does for a real key.
  func sendKey(_ key: KeyPress) {
    #expect(runLoop.handle(.input(.key(key))) == nil)
  }

  /// Calls `handleKeyPress` directly, as many existing tests do. This skips
  /// the input request.
  func callHandleKeyPress(_ key: KeyPress) {
    #expect(runLoop.handleKeyPress(key) == nil)
  }

  /// Drains the pending frames and returns how many committed.
  func render() throws -> Int {
    let before = committed
    _ = try harness.render()
    return committed - before
  }

  /// Sends a mouse event, drains the frames and returns how many committed.
  func sendMouse(_ kind: MouseEvent.Kind, at point: Point) throws -> Int {
    let before = committed
    _ = try harness.sendMouse(kind, at: point)
    return committed - before
  }

  /// Frame commits and drain-pass ends recorded after the first `count` events.
  func progress(since count: Int) -> [RunLoopProgressEvent.Kind] {
    probe.events.dropFirst(count).map(\.kind).filter {
      $0 == .frameCommitted || $0 == .drainPassEnded
    }
  }

  /// Activates the fixture's button the way an accessibility client does.
  func activateButtonThroughAccessibility() throws {
    let node = try #require(
      runLoop.presentedSemanticSnapshot.accessibilityNodes.first { $0.role == .button })
    let target = try #require(node.actionTarget)
    #expect(runLoop.handle(.input(.accessibility(.init(target: target, action: .activate)))) == nil)
  }
}

// MARK: - Session

/// A real `RunLoop.run()` session. Input goes in as the bytes a terminal
/// sends, through the terminal input parser and the event loop.
@MainActor
private final class KeyboardActivationSession {
  struct Response {
    /// The text of each frame presented for the input, oldest first.
    var presented: [String]
    /// Frames the run loop committed for the input.
    var committed: Int
    /// The run loop's progress for the input, reduced to event drains, frame
    /// commits and the end of each drain pass.
    var progress: [RunLoopProgressEvent.Kind]
  }

  private let host: KeyboardActivationRecordingHost
  private let input: InjectedTerminalInputReader
  private let probe: RunLoopProgressProbe
  private let scheduler: FrameScheduler
  private let updates: MainActorConditionSignal
  private let readPressedIdentity: @MainActor () -> Identity?
  private var runTask: Task<Int, any Error>?

  private init(
    host: KeyboardActivationRecordingHost, input: InjectedTerminalInputReader,
    probe: RunLoopProgressProbe, scheduler: FrameScheduler, updates: MainActorConditionSignal,
    readPressedIdentity: @escaping @MainActor () -> Identity?
  ) {
    self.host = host
    self.input = input
    self.probe = probe
    self.scheduler = scheduler
    self.updates = updates
    self.readPressedIdentity = readPressedIdentity
  }

  /// Starts the session and waits for its first frame. `renderMode` nil keeps
  /// the run loop's default.
  static func start<Root: View>(
    named name: String,
    renderMode: RuntimeRenderMode? = nil,
    @ViewBuilder root: @escaping @MainActor () -> Root
  ) async throws -> KeyboardActivationSession {
    let size = CellSize(width: 40, height: 8)
    let rootIdentity = testIdentity("KeyboardActivationSession", name)
    var environment = EnvironmentValues()
    environment.terminalSize = size
    let updates = MainActorConditionSignal()
    let host = KeyboardActivationRecordingHost(size: size, updates: updates)
    let input = InjectedTerminalInputReader()
    let probe = RunLoopProgressProbe()
    let scheduler = FrameScheduler()
    let runLoop = SwiftTUIRuntime.RunLoop(
      rootIdentity: rootIdentity,
      host: host,
      terminalInputReader: input,
      scheduler: scheduler,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [rootIdentity]),
      focusTracker: FocusTracker(invalidationIdentities: [rootIdentity]),
      environmentValues: environment,
      proposal: .init(width: size.width, height: size.height),
      viewBuilder: { _, _ in root() }
    )
    if let renderMode {
      runLoop.renderMode = renderMode
    }
    runLoop.progressProbe = probe
    let session = KeyboardActivationSession(
      host: host, input: input, probe: probe, scheduler: scheduler, updates: updates,
      readPressedIdentity: { runLoop.pressedIdentity })
    session.runTask = Task { try await runLoop.run().acquiredFrames }
    try await session.settle("the first frame", after: 0)
    return session
  }

  /// The text of every frame presented so far.
  var frames: [String] { host.frames }

  var pressedIdentity: Identity? { readPressedIdentity() }

  func attach(_ log: KeyboardActivationLog) {
    let probe = probe
    log.committedFrames = { probe.events.count { $0.kind == .frameCommitted } }
    log.pressedIdentity = readPressedIdentity
    log.mark()
  }

  /// Sends terminal bytes and waits until the run loop has presented the
  /// frames they cause and is idle again.
  func send(_ bytes: [UInt8]) async throws -> Response {
    let presentedBefore = host.presentedCount
    let eventsBefore = probe.events.count
    input.send(bytes)
    try await settle("the frames for the input", after: presentedBefore)
    let kinds = probe.events.dropFirst(eventsBefore).map(\.kind)
    return Response(
      presented: Array(host.frames.dropFirst(presentedBefore)),
      committed: kinds.count { $0 == .frameCommitted },
      progress: kinds.filter {
        $0 == .eventDrain || $0 == .frameCommitted || $0 == .drainPassEnded
      })
  }

  /// Ends the input, waits for the session to return, and gives the number of
  /// frames the run loop reports for the whole session. The suite's time limit
  /// bounds the wait: cancelling the test cancels the session.
  @discardableResult
  func finish() async throws -> Int {
    input.finish()
    let task = try #require(runTask)
    runTask = nil
    return try await withTaskCancellationHandler {
      try await task.value
    } onCancel: {
      task.cancel()
    }
  }

  /// Ends the session if a test left it running.
  func stop() {
    input.finish()
    runTask?.cancel()
  }

  /// True when the last drain pass has ended and nothing is scheduled. The run
  /// loop records `runLoopIdle` after the pass, before it waits for the next
  /// event, so either event can be the last one when a waiter wakes.
  private var isQuiescent: Bool {
    let now = MonotonicInstant.now()
    let lastKind = probe.events.last?.kind
    return (lastKind == .drainPassEnded || lastKind == .runLoopIdle)
      && !scheduler.hasPendingFrame(at: now)
      && scheduler.nextWakeInstant(after: now) == nil
  }

  /// Waits, without polling, until at least one frame after `presented` has
  /// been presented and the run loop is idle. The host notifies on each
  /// presentation. The run loop does not suspend between a drain pass's last
  /// presentation and the end of that pass, so a waiter that wakes after the
  /// last frame sees the pass ended.
  ///
  /// The wait is bounded in presented frames, as the other session harnesses
  /// bound theirs. No short wall-clock timeout applies, so a busy main actor
  /// does not fail it; the stage budget's own wall-clock backstop ends a wait
  /// on a run loop that has stalled.
  private func settle(_ label: String, after presented: Int) async throws {
    var seen = presented
    while true {
      let target = seen
      let host = host
      try await updates.wait(
        until: { host.presentedCount > target }, for: label,
        within: ProgressBudget(stages: 8), on: host.presentedFrames)
      if isQuiescent {
        return
      }
      seen = host.presentedCount
    }
  }
}

/// A host that keeps the text of each presented frame: its
/// non-empty lines joined by " | ".
private final class KeyboardActivationRecordingHost: TerminalHost, Sendable {
  let surfaceSize: CellSize
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  /// One stage per presented frame: the budget every session wait is held to.
  let presentedFrames = ManualStageClock()
  private let presented = Mutex<[String]>([])
  private let updates: MainActorConditionSignal

  init(size: CellSize, updates: MainActorConditionSignal) {
    surfaceSize = size
    self.updates = updates
  }

  var frames: [String] { presented.withLock { $0 } }
  var presentedCount: Int { presented.withLock { $0.count } }

  func enterSession() throws {}
  func exitSession() throws {}
  func writeInvalidatingBaseline(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    let text = surface.lines.filter { !$0.isEmpty }.joined(separator: " | ")
    presented.withLock { $0.append(text) }
    presentedFrames.advance()
    let updates = updates
    MainActor.assumeIsolated {
      updates.notify()
    }
    return .init(bytesWritten: 0, linesTouched: 0, cellsChanged: 0, strategy: .fullRepaint)
  }
}
