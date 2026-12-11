@_spi(Testing) import SwiftTUITestSupport
import Synchronization
import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

// Characterization tests for keyboard activation. They pin what the code does
// today, before plan items B2 and V10 change it.
//
// Today Return or Space on a focused control sets a transient pressed identity
// (the keyboard pulse), runs the control's action, and commits two frames in
// one drain pass: the first draws the control pressed, then the run loop ends
// the pulse and a second frame draws it released. The run loop keeps two
// stored fields, `transientPressedIdentity` and `pointerPressedIdentity`, and
// `pressedIdentity` is the transient one when it is set.
//
// B2 removes the keyboard press: the action runs and one frame commits, and
// `isPressed` means only that a pointer is held down. V10 leaves one field,
// `pressedIdentity`; the transient state, its cleanup and the pointer twin go.
//
// Each test names the values it pins today and what the change turns them
// into. A recording style logs every `isPressed` value together with the
// number of frames committed since the input. Committed frames are counted
// from the run loop's progress probe.

// MARK: - Terminal bytes through RunLoop.run()

@MainActor
@Suite(
  "Keyboard activation today: terminal bytes through RunLoop.run()",
  .serialized, .timeLimit(.minutes(1)))
struct KeyboardActivationRunSessionCharacterizationTests {
  // Pinned today: a Button that writes state commits two frames for one Return
  // or Space, in one drain pass. The action runs before the first frame. The
  // first frame draws the button pressed and already shows the new state; the
  // second draws it released.
  // After B2: one frame, `count=1 | pressed=0 Go`, and the style never sees
  // `isPressed == true` for a key.
  @Test(arguments: KeyboardActivationKey.allCases)
  func buttonThatWritesStateCommitsAPressedFrameThenAReleasedFrame(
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

    #expect(response.presented == ["count=1 | pressed=1 Go", "count=1 | pressed=0 Go"])
    #expect(response.committed == 2)
    #expect(
      response.progress == [.eventDrain, .frameCommitted, .frameCommitted, .drainPassEnded])
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(session.pressFields == .none)
    // The run loop's own count for the session: the first frame and these two.
    #expect(try await session.finish() == 3)
  }

  // Pinned today: the two frames do not depend on the render mode. Both frame
  // drivers share the step that ends the pulse.
  // After B2: one frame in every mode.
  @Test(arguments: [RuntimeRenderMode.sync, .async, .asyncNoCancel, .asyncNoDrop])
  func buttonThatWritesStateCommitsTheSameTwoFramesInEveryRenderMode(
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

    #expect(response.presented == ["count=1 | pressed=1 Go", "count=1 | pressed=0 Go"])
    #expect(response.committed == 2)
    #expect(
      response.progress == [.eventDrain, .frameCommitted, .frameCommitted, .drainPassEnded])
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(try await session.finish() == 3)
  }

  // Pinned today: when the action changes something the graph does not track,
  // the pressed frame still shows the old value, because the pulse re-resolves
  // only the button. The follow-up invalidation is flushed after that commit,
  // so the second frame shows the effect and the release together.
  // After B2: no frame shows `pressed=1`. The untracked effect keeps its
  // follow-up frame, so the last frame must still show `box=1`.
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
    #expect(response.presented == ["box=0 | pressed=1 Go", "box=1 | pressed=0 Go"])
    #expect(response.committed == 2)
    #expect(
      response.progress == [.eventDrain, .frameCommitted, .frameCommitted, .drainPassEnded])
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(try await session.finish() == 3)
  }

  // Pinned today: Toggle takes the same pulse. The binding is written before
  // the first frame, which draws the toggle pressed and on; the second frame
  // draws it released.
  // After B2: one frame, `pressed=0 on Wifi`.
  @Test(arguments: KeyboardActivationKey.allCases)
  func toggleCommitsAPressedFrameThenAReleasedFrame(key: KeyboardActivationKey) async throws {
    let log = KeyboardActivationLog()
    let session = try await KeyboardActivationSession.start(named: "Toggle-\(key.rawValue)") {
      KeyboardToggleFixture(log: log)
    }
    defer { session.stop() }
    session.attach(log)
    #expect(session.frames == ["pressed=0 off Wifi"])

    let response = try await session.send(key.bytes)

    #expect(response.presented == ["pressed=1 on Wifi", "pressed=0 on Wifi"])
    #expect(response.committed == 2)
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(try await session.finish() == 3)
  }

  // Pinned today: Link takes the same pulse. A link style returns a
  // presentation and draws no text of its own, so both frames read the same
  // here; the style log shows pressed for the first and released for the
  // second. The open-link action runs before the first frame.
  // After B2: one frame, and the link style never sees `isPressed == true`
  // for a key.
  @Test(arguments: KeyboardActivationKey.allCases)
  func linkCommitsTwoFramesAndItsStyleSeesPressedThenReleased(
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

    #expect(response.presented == ["opened=1 | Docs", "opened=1 | Docs"])
    #expect(response.committed == 2)
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(try await session.finish() == 3)
  }

  // Pinned today: DisclosureGroup takes the same pulse. The binding is written
  // before the first frame, which draws the trigger pressed with the content
  // already shown; the second frame draws it released.
  // After B2: one frame, `pressed=0 expanded Details | detail`.
  @Test(arguments: KeyboardActivationKey.allCases)
  func disclosureGroupCommitsAPressedFrameThenAReleasedFrame(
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

    #expect(
      response.presented == [
        "pressed=1 expanded Details | detail", "pressed=0 expanded Details | detail",
      ])
    #expect(response.committed == 2)
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(try await session.finish() == 3)
  }

  // Pinned today: Menu takes the same pulse and commits two frames. The first
  // opens the menu and draws the trigger pressed. What the second frame draws
  // depends on focus-move narrowing, a process-wide switch that other suites
  // flip while they are suspended, so this test does not pin it. The
  // synchronous suite pins both settings: with the default setting the style
  // is not asked again and the trigger stays drawn pressed.
  // After B2: one frame that opens the menu, and the style never sees
  // `isPressed == true` for a key.
  @Test(arguments: KeyboardActivationKey.allCases)
  func menuOpensInAPressedFrameAndCommitsASecondFrame(key: KeyboardActivationKey) async throws {
    let log = KeyboardActivationLog()
    let session = try await KeyboardActivationSession.start(named: "Menu-\(key.rawValue)") {
      KeyboardMenuFixture(log: log)
    }
    defer { session.stop() }
    session.attach(log)
    #expect(session.frames == ["pressed=0 closed Options"])

    let response = try await session.send(key.bytes)

    #expect(response.committed == 2)
    #expect(response.presented.count == 2)
    #expect(response.presented.first?.hasPrefix("pressed=1 open Options | ") == true)
    #expect(response.presented.last?.contains(" open Options | ") == true)
    #expect(log.events.first == .pressed(afterFrames: 0))
    #expect(session.pressFields == .none)
    #expect(try await session.finish() == 3)
  }
}

// MARK: - Synchronous frame driver

// These tests drive the run loop without `run()`: an event goes in through
// `handle(.input(...))`, or straight to `handleKeyPress`, and the synchronous
// driver drains the frames. The whole of each test runs on the main actor with
// no suspension, so the run loop's press fields can be read between the event
// and its frames.
@MainActor
@Suite("Keyboard activation today: synchronous frame driver")
struct KeyboardActivationSynchronousDriverCharacterizationTests {
  // Pinned today: a direct `handleKeyPress` call, the way many tests send a
  // key, makes no input request. For an action with an untracked effect the
  // frame is ready only because the pulse invalidates the button. Two frames
  // commit and the last one shows the effect.
  // After B2 there is no pulse. The plan makes the handled branch request a
  // frame itself, as the accessibility path does; the last frame must still
  // show `box=1`.
  @Test func directHandleKeyPressWithAnUntrackedEffectRendersBecauseOfThePulse() throws {
    let log = KeyboardActivationLog()
    let box = KeyboardUntrackedBox()
    let driver = try KeyboardSynchronousDriver("UntrackedDirect") {
      KeyboardUntrackedButtonFixture(log: log, box: box)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)
    let button = try #require(driver.focus)
    #expect(driver.lines == ["box=0", "pressed=0 Go"])

    driver.callHandleKeyPress(KeyPress(.return))

    #expect(box.value == 1)
    #expect(log.events == [.action(afterFrames: 0)])
    #expect(
      driver.pressFields == KeyboardPressFields(transient: button, pointer: nil, pressed: button))
    #expect(driver.hasPendingFrame)

    #expect(try driver.render() == 2)
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(driver.lines == ["box=1", "pressed=0 Go"])
    #expect(driver.pressFields == .none)
  }

  // Pinned today: the dependence on the pulse, seen from the other side. While
  // a pointer is held on the button the pulse changes no field, so it
  // invalidates nothing. A direct `handleKeyPress` then runs the untracked
  // action and leaves no frame pending: the effect is not drawn. The same key
  // through `handle(.input(.key))` makes the input request and draws it.
  // After B2 every direct call is in the first position unless the handled
  // branch requests a frame, which is what the plan adds; then the direct call
  // draws `box=1` too.
  @Test func directHandleKeyPressOnAHeldButtonWithAnUntrackedEffectCommitsNoFrame() throws {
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
    #expect(!driver.hasPendingFrame)
    #expect(try driver.render() == 0)
    #expect(log.events == [.action(afterFrames: 0)])
    #expect(driver.lines == ["box=0", "pressed=1 Go"])

    log.mark()
    driver.sendKey(KeyPress(.return))

    #expect(box.value == 2)
    #expect(try driver.render() == 2)
    #expect(log.events == [.action(afterFrames: 0), .pressed(afterFrames: 1)])
    #expect(driver.lines == ["box=2", "pressed=1 Go"])
  }

  // Pinned today: for a Button that writes state, the direct call and the
  // input event give the same result: the action before any frame, then a
  // pressed frame and a released frame.
  // After B2: one frame on each path and no pressed value.
  @Test func buttonThatWritesStateCommitsTwoFramesOnBothEntryPaths() throws {
    let log = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("StateButton") {
      KeyboardStateButtonFixture(log: log)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)

    driver.callHandleKeyPress(KeyPress(.return))
    #expect(try driver.render() == 2)
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(driver.lines == ["count=1", "pressed=0 Go"])

    log.mark()
    driver.sendKey(KeyPress(.space))
    #expect(try driver.render() == 2)
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(driver.lines == ["count=2", "pressed=0 Go"])
  }

  // Pinned today: the cleanup step. The key sets the transient field before
  // the action is dispatched. The pressed frame is resolved with the pulse
  // live. After that frame commits the run loop clears the transient field,
  // which invalidates the button again, and the released frame follows in the
  // same drain pass.
  // After B2 and V10: no transient field and no cleanup step; one frame, and
  // `pressedIdentity` stays nil for a key.
  @Test func cleanupEndsThePulseAfterThePressedFrameCommits() throws {
    let log = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("Cleanup") {
      KeyboardStateButtonFixture(log: log)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)
    let button = try #require(driver.focus)
    let pulse = KeyboardPressFields(transient: button, pointer: nil, pressed: button)
    #expect(driver.pressFields == .none)

    driver.sendKey(KeyPress(.return))

    #expect(driver.pressFields == pulse)
    #expect(log.events == [.action(afterFrames: 0)])

    let eventsBefore = driver.probe.events.count
    #expect(try driver.render() == 2)
    #expect(
      log.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    #expect(log.pressFieldsAtStyleEvaluations == [pulse, .none])
    #expect(
      driver.progress(since: eventsBefore) == [.frameCommitted, .frameCommitted, .drainPassEnded])
    #expect(driver.pressFields == .none)
  }

  // Pinned today: Return on a focused view that registers no action still sets
  // the pulse. No handler consumes the key, so the run loop reaches the same
  // branch and marks the focused identity pressed before it looks for an
  // action. Two frames commit although nothing ran and nothing is drawn
  // differently.
  // After B2: no field changes for a key that nothing handles.
  @Test func returnOnAFocusableViewWithNoActionStillSetsThePulse() throws {
    let driver = try KeyboardSynchronousDriver("NoAction") {
      Text("Plain").focusable()
    }
    defer { driver.harness.shutdown() }
    let focused = try #require(driver.focus)

    driver.sendKey(KeyPress(.return))

    #expect(
      driver.pressFields
        == KeyboardPressFields(transient: focused, pointer: nil, pressed: focused))
    #expect(try driver.render() == 2)
    #expect(driver.pressFields == .none)
    #expect(driver.lines == ["Plain"])
  }

  // Pinned today: an accessibility activation runs the action with no press.
  // No field is set, the style never sees `isPressed == true`, and a Button
  // that writes state commits one frame.
  // This is the shape B2 gives a keyboard activation.
  @Test func accessibilityActivationRunsTheActionWithNoPress() throws {
    let log = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("Accessibility") {
      KeyboardStateButtonFixture(log: log)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)

    try driver.activateButtonThroughAccessibility()

    #expect(driver.pressFields == .none)
    #expect(log.events == [.action(afterFrames: 0)])
    #expect(try driver.render() == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(log.pressFieldsAtStyleEvaluations == [.none])
    #expect(driver.lines == ["count=1", "pressed=0 Go"])
  }

  // Pinned today: an accessibility activation with an untracked effect commits
  // two frames and no press. The first frame answers the input request and
  // resolves nothing in the button; the follow-up frame shows the effect.
  // After B2 a keyboard activation with an untracked effect has this shape:
  // the plan keeps the separate follow-up frame.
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
    #expect(driver.pressFields == .none)
    #expect(try driver.render() == 2)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 1)])
    #expect(driver.lines == ["box=1", "pressed=0 Go"])
  }

  // Pinned today: a held pointer press on the button survives Return. The
  // pulse and the pointer name the same identity, so the cleanup changes
  // nothing: one frame commits, not two, and the style never sees released.
  // The action runs while the pointer is held, and the pointer release runs
  // it again.
  // After B2 and V10: the same single frame, with one `pressedIdentity` field
  // that the key does not touch.
  @Test func heldPointerPressOnTheActivatedButtonSurvivesReturn() throws {
    let log = KeyboardActivationLog()
    let driver = try KeyboardSynchronousDriver("HeldSame") {
      KeyboardStateButtonFixture(log: log)
    }
    defer { driver.harness.shutdown() }
    driver.attach(log)
    let button = try #require(driver.focus)
    let point = try #require(driver.harness.point(forText: "Go"))
    let held = KeyboardPressFields(transient: nil, pointer: button, pressed: button)

    #expect(try driver.sendMouse(.down(.primary), at: point) == 1)
    #expect(log.events == [.pressed(afterFrames: 0)])
    #expect(driver.pressFields == held)
    #expect(driver.focus == button)

    log.mark()
    driver.sendKey(KeyPress(.return))
    #expect(
      driver.pressFields == KeyboardPressFields(transient: button, pointer: button, pressed: button)
    )

    #expect(try driver.render() == 1)
    #expect(log.events == [.action(afterFrames: 0), .pressed(afterFrames: 0)])
    #expect(driver.pressFields == held)
    #expect(driver.lines == ["count=1", "pressed=1 Go"])

    log.mark()
    #expect(try driver.sendMouse(.up(.primary), at: point) == 1)
    #expect(log.events == [.action(afterFrames: 0), .released(afterFrames: 0)])
    #expect(driver.pressFields == .none)
    #expect(driver.lines == ["count=2", "pressed=0 Go"])
  }

  // Pinned today (V10): a pointer held on one button while Return activates
  // another. During the pulse `pressedIdentity` names the keyboard target and
  // hides the held press, so the held button's style reads released for the
  // pressed frame and pressed again after the cleanup. `pointerPressedIdentity`
  // names the held button throughout.
  // After B2 and V10: one frame; the held button stays pressed, the activated
  // button is never pressed, and one field names the held button.
  @Test func heldPointerPressOnAnotherButtonReadsReleasedDuringThePulse() throws {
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
    #expect(driver.pressFields == KeyboardPressFields(transient: nil, pointer: hold, pressed: hold))

    driver.sendKey(KeyPress(.tab))
    _ = try driver.render()
    let go = try #require(driver.focus)
    #expect(go != hold)
    #expect(driver.pressFields == KeyboardPressFields(transient: nil, pointer: hold, pressed: hold))
    #expect(driver.lines == ["count=0", "pressed=1 Hold", "pressed=0 Go"])

    heldLog.mark()
    activatedLog.mark()
    driver.sendKey(KeyPress(.return))
    let pulse = KeyboardPressFields(transient: go, pointer: hold, pressed: go)
    #expect(driver.pressFields == pulse)

    #expect(try driver.render() == 2)
    #expect(heldLog.events == [.released(afterFrames: 0), .pressed(afterFrames: 1)])
    #expect(
      activatedLog.events == [
        .action(afterFrames: 0), .pressed(afterFrames: 0), .released(afterFrames: 1),
      ])
    let held = KeyboardPressFields(transient: nil, pointer: hold, pressed: hold)
    #expect(heldLog.pressFieldsAtStyleEvaluations == [pulse, held])
    #expect(driver.pressFields == held)
    #expect(driver.lines == ["count=1", "pressed=1 Hold", "pressed=0 Go"])
  }

  // Pinned today: with the focus wiring that `run()` installs and focus-move
  // narrowing on (the default), a Menu's style sees pressed and is not asked
  // again. Two frames commit for each Return and the run loop's fields are
  // clear afterwards, but the trigger stays drawn pressed: after the menu
  // closes, and after focus moves to another control.
  // After B2: the style never sees `isPressed == true` for a key, so there is
  // nothing to go stale.
  @Test func menuStyleStaysPressedUnderTheFocusWiringThatRunInstalls() throws {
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
    #expect(try driver.render() == 2)
    #expect(!menuLog.styleValues.isEmpty)
    #expect(menuLog.styleValues.allSatisfy { $0 })
    #expect(driver.lines.first == "pressed=1 open Options")
    #expect(driver.pressFields == .none)

    menuLog.mark()
    driver.sendKey(KeyPress(.return))
    #expect(try driver.render() == 2)
    #expect(menuLog.events == [.pressed(afterFrames: 0)])
    #expect(driver.lines == ["pressed=1 closed Options", "pressed=0 Other"])
    #expect(driver.pressFields == .none)

    menuLog.mark()
    driver.sendKey(KeyPress(.tab))
    #expect(try driver.render() == 1)
    #expect(menuLog.events == [])
    #expect(driver.focus != menu)
    #expect(driver.lines == ["pressed=1 closed Options", "pressed=0 Other"])
  }

  // Pinned today: without focus-move narrowing a Menu behaves like the other
  // controls: its style sees pressed for the first frame and released for the
  // second. Narrowing is out of play when no focus filter is installed (the
  // plain harness) or when its switch is off.
  // After B2: one frame and no pressed value.
  @Test(arguments: [false, true])
  func menuStyleSeesPressedThenReleasedWithoutFocusMoveNarrowing(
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

    #expect(try driver.render() == 2)
    #expect(log.events == [.pressed(afterFrames: 0), .released(afterFrames: 1)])
    #expect(driver.lines.first == "pressed=0 open Options")
    #expect(driver.pressFields == .none)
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

/// The run loop's press fields at one moment. `pressed` is the computed
/// `pressedIdentity`: the transient field when it is set, else the pointer one.
private struct KeyboardPressFields: Equatable, CustomStringConvertible {
  var transient: Identity?
  var pointer: Identity?
  var pressed: Identity?

  static var none: KeyboardPressFields {
    KeyboardPressFields(transient: nil, pointer: nil, pressed: nil)
  }

  var description: String {
    let transient = transient?.path ?? "nil"
    let pointer = pointer?.path ?? "nil"
    let pressed = pressed?.path ?? "nil"
    return "transient=\(transient) pointer=\(pointer) pressed=\(pressed)"
  }
}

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
  /// The run loop's press fields. Set by the driver the log is attached to.
  var pressFields: @MainActor () -> KeyboardPressFields = { .none }

  private var baseline = 0
  private(set) var events: [Event] = []
  /// The run loop's press fields at each style evaluation since `mark()`.
  private(set) var pressFieldsAtStyleEvaluations: [KeyboardPressFields] = []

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
    pressFieldsAtStyleEvaluations.removeAll()
  }

  func recordAction() {
    events.append(.action(afterFrames: committedFrames() - baseline))
  }

  func recordStyle(isPressed: Bool) {
    let frames = committedFrames() - baseline
    events.append(isPressed ? .pressed(afterFrames: frames) : .released(afterFrames: frames))
    pressFieldsAtStyleEvaluations.append(pressFields())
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

  func resolvePresentation(for configuration: LinkStyleConfiguration) -> LinkStylePresentation {
    log.recordStyle(isPressed: configuration.isPressed)
    return LinkStylePresentation()
  }
}

private struct KeyboardRecordingMenuStyle: MenuStyle {
  let log: KeyboardActivationLog

  func makeBody(configuration: MenuStyleConfiguration) -> some View {
    log.recordStyle(isPressed: configuration.isPressed)
    return configuration.portal(presentation: .init()) {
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

  var pressFields: KeyboardPressFields {
    KeyboardPressFields(
      transient: runLoop.transientPressedIdentity,
      pointer: runLoop.pointerPressedIdentity,
      pressed: runLoop.pressedIdentity)
  }

  /// The non-empty lines of the last presented frame.
  var lines: [String] {
    harness.frame.split(separator: "\n").map(String.init)
  }

  func attach(_ log: KeyboardActivationLog) {
    let probe = probe
    let runLoop = runLoop
    log.committedFrames = { probe.events.count { $0.kind == .frameCommitted } }
    log.pressFields = {
      KeyboardPressFields(
        transient: runLoop.transientPressedIdentity,
        pointer: runLoop.pointerPressedIdentity,
        pressed: runLoop.pressedIdentity)
    }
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
  private let readPressFields: @MainActor () -> KeyboardPressFields
  private var runTask: Task<Int, any Error>?

  private init(
    host: KeyboardActivationRecordingHost, input: InjectedTerminalInputReader,
    probe: RunLoopProgressProbe, scheduler: FrameScheduler, updates: MainActorConditionSignal,
    readPressFields: @escaping @MainActor () -> KeyboardPressFields
  ) {
    self.host = host
    self.input = input
    self.probe = probe
    self.scheduler = scheduler
    self.updates = updates
    self.readPressFields = readPressFields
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
      presentationSurface: host,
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
      readPressFields: {
        KeyboardPressFields(
          transient: runLoop.transientPressedIdentity,
          pointer: runLoop.pointerPressedIdentity,
          pressed: runLoop.pressedIdentity)
      })
    session.runTask = Task { try await runLoop.run().acquiredFrames }
    try await session.settle("the first frame", after: 0)
    return session
  }

  /// The text of every frame presented so far.
  var frames: [String] { host.frames }

  var pressFields: KeyboardPressFields { readPressFields() }

  func attach(_ log: KeyboardActivationLog) {
    let probe = probe
    log.committedFrames = { probe.events.count { $0.kind == .frameCommitted } }
    log.pressFields = readPressFields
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

/// A presentation surface that keeps the text of each presented frame: its
/// non-empty lines joined by " | ".
private final class KeyboardActivationRecordingHost: PresentationSurface, Sendable {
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

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func write(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> TerminalPresentationMetrics {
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
