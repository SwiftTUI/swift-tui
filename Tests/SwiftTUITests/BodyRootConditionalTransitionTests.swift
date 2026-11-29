@_spi(Testing) import SwiftTUITestSupport
import Synchronization
import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

// STUI-1350: a view whose body root is an `if`/`else` produces the active
// branch as its own output, so both branches are the output of one graph
// node. A branch switch then keeps the node and changes only the identity it
// answers to. The animation controller read that as a view that moved, and
// played neither the insertion of the branch that arrived nor, when that
// branch carried a transition too, the removal of the one that left. A
// `.transition(_:)` in the arriving branch also resolved without the curve of
// the write that switched to it. The same conditional inside a `VStack`
// always animated, so the stack is the twin every shape is compared with.

/// Which branch of the switch carries `.transition(.opacity)`.
enum SwitchedBranchMarks: String, CaseIterable, Sendable {
  case old, new, both, neither

  var marksOld: Bool { self == .old || self == .both }
  var marksNew: Bool { self == .new || self == .both }
}

/// Where the conditional sits in the view that owns the switched state.
enum SwitchedBranchHost: String, CaseIterable, Sendable {
  /// The conditional is the body root.
  case bodyRoot
  /// The body root is a lone `Group` around the conditional.
  case group
  /// The conditional is the child of a `VStack`: the twin.
  case stack
}

@MainActor
private final class BranchSwitchLog {
  var isSwitched: Binding<Bool>?
}

private let branchSwitchCurve = Animation.linear(duration: .milliseconds(800))
private let oldBranchText = "OLD"
private let newBranchText = "ARRIVED"

/// One branch of the switch. A builder function is no view boundary, so the
/// branch content stays the output of the view that calls it.
@MainActor
@ViewBuilder
private func switchedBranch(_ text: String, marked: Bool) -> some View {
  if marked {
    Text(text).transition(.opacity)
  } else {
    Text(text)
  }
}

private struct BodyRootSwitch: View {
  @State private var isSwitched = false
  let marks: SwitchedBranchMarks
  let log: BranchSwitchLog

  var body: some View {
    let _ = capture()
    if isSwitched {
      switchedBranch(newBranchText, marked: marks.marksNew)
    } else {
      switchedBranch(oldBranchText, marked: marks.marksOld)
    }
  }

  private func capture() { log.isSwitched = $isSwitched }
}

private struct GroupedSwitch: View {
  @State private var isSwitched = false
  let marks: SwitchedBranchMarks
  let log: BranchSwitchLog

  var body: some View {
    let _ = capture()
    Group {
      if isSwitched {
        switchedBranch(newBranchText, marked: marks.marksNew)
      } else {
        switchedBranch(oldBranchText, marked: marks.marksOld)
      }
    }
  }

  private func capture() { log.isSwitched = $isSwitched }
}

private struct StackedSwitch: View {
  @State private var isSwitched = false
  let marks: SwitchedBranchMarks
  let log: BranchSwitchLog

  var body: some View {
    let _ = capture()
    VStack(alignment: .leading, spacing: 0) {
      if isSwitched {
        switchedBranch(newBranchText, marked: marks.marksNew)
      } else {
        switchedBranch(oldBranchText, marked: marks.marksOld)
      }
    }
  }

  private func capture() { log.isSwitched = $isSwitched }
}

/// The example of the issue, written out: only the first branch is marked.
private struct LiteralBodyRootSwitch: View {
  @State private var flag = true
  let log: BranchSwitchLog

  var body: some View {
    let _ = capture()
    if flag {
      Text("A").transition(.opacity)
    } else {
      Text("B")
    }
  }

  private func capture() {
    let flag = $flag
    log.isSwitched = Binding(get: { !flag.wrappedValue }, set: { flag.wrappedValue = !$0 })
  }
}

/// An overlay or a background whose content is the conditional, with both
/// branches marked: the slot keeps its node across the switch.
private struct DecorationSwitch: View {
  @State private var isSwitched = false
  let isBackground: Bool
  let log: BranchSwitchLog

  var body: some View {
    let _ = capture()
    if isBackground {
      Text("BASE-BASE").background { decoration }
    } else {
      Text("BASE-BASE").overlay { decoration }
    }
  }

  @ViewBuilder private var decoration: some View {
    if isSwitched {
      Text(newBranchText).transition(.opacity)
    } else {
      Text(oldBranchText).transition(.opacity)
    }
  }

  private func capture() { log.isSwitched = $isSwitched }
}

/// A view with a transition and an explicit identity that changes parents: a
/// node that moved. It plays no transition.
private struct ReparentedEntity: View {
  @State private var isSwitched = false
  let log: BranchSwitchLog

  var body: some View {
    let _ = capture()
    HStack {
      VStack {
        Text("L")
        if !isSwitched { Text("ENTITY").transition(.opacity).id("entity") }
      }
      VStack {
        Text("R")
        if isSwitched { Text("ENTITY").transition(.opacity).id("entity") }
      }
    }
  }

  private func capture() { log.isSwitched = $isSwitched }
}

private final class SwitchedBranchTransactions: Sendable {
  private let storage = Mutex<[Bool]>([])
  /// Whether each resolve of the transform saw an animation.
  var sawAnimation: [Bool] { storage.withLock { $0 } }
  func record(_ value: Bool) { storage.withLock { $0.append(value) } }
}

/// A body-root conditional whose second branch reads its transaction under a
/// `.transition(_:)`.
private struct TransformUnderTransitionSwitch: View {
  @State private var isSwitched = false
  let log: BranchSwitchLog
  let seen: SwitchedBranchTransactions

  var body: some View {
    let _ = capture()
    if isSwitched {
      Text(newBranchText)
        .transaction { [seen] in seen.record($0.animation != nil) }
        .transition(.opacity)
    } else {
      Text(oldBranchText)
    }
  }

  private func capture() { log.isSwitched = $isSwitched }
}

/// Hosts the view under test one container down, beside the key target that
/// switches it. The write is to the hosted view's own state, from the scene.
private struct BranchSwitchScene<Subject: View>: View {
  let log: BranchSwitchLog
  let subject: Subject

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("keys")
        .focusable()
        .onKeyPress(.character("s")) { _ in
          withAnimation(branchSwitchCurve) { log.isSwitched?.wrappedValue.toggle() }
          return .handled
        }
      subject
    }
    .frame(width: 24, height: 4, alignment: .topLeading)
  }
}

/// One scene on the virtual-clock harness, with its subject's type erased.
@MainActor
private struct BranchSwitchRun {
  let lines: () -> [String]
  let now: () -> MonotonicInstant
  let pressSwitch: () throws -> Void
  let advanceToNextWake: () throws -> Bool
  let advance: (Duration) throws -> Void
  let shutdown: () -> Void

  init<Subject: View>(_ subject: (BranchSwitchLog) -> Subject) throws {
    let log = BranchSwitchLog()
    let view = subject(log)
    let harness = try RunLoopTestHarness(size: CellSize(width: 24, height: 4)) {
      BranchSwitchScene(log: log, subject: view)
    }
    lines = { harness.lines }
    now = { harness.now }
    pressSwitch = { try harness.press(KeyPress(.character("s"))) }
    advanceToNextWake = { try harness.advanceToNextWake() }
    advance = { _ = try harness.advance(by: $0) }
    shutdown = { harness.shutdown() }
  }

  init(_ host: SwitchedBranchHost, _ marks: SwitchedBranchMarks) throws {
    switch host {
    case .bodyRoot: try self.init { BodyRootSwitch(marks: marks, log: $0) }
    case .group: try self.init { GroupedSwitch(marks: marks, log: $0) }
    case .stack: try self.init { StackedSwitch(marks: marks, log: $0) }
    }
  }

  func shows(_ text: String) -> Bool {
    lines().contains { $0.contains(text) }
  }
}

@MainActor
@Suite("STUI-1350: a body-root conditional switch plays its transitions", .serialized)
struct BodyRootConditionalTransitionTests {
  @Test(
    "a switch draws the frames its VStack twin draws",
    arguments: [SwitchedBranchHost.bodyRoot, .group], SwitchedBranchMarks.allCases)
  func switchDrawsTheFramesOfItsStackTwin(
    host: SwitchedBranchHost, marks: SwitchedBranchMarks
  ) throws {
    let subject = try BranchSwitchRun(host, marks)
    let twin = try BranchSwitchRun(.stack, marks)
    defer {
      subject.shutdown()
      twin.shutdown()
    }
    #expect(subject.lines() == twin.lines())
    #expect(subject.shows(oldBranchText))

    try subject.pressSwitch()
    try twin.pressSwitch()
    // The frame of the switch: the branch that left is still drawn, and the
    // one that arrived has not faded in.
    #expect(subject.lines() == twin.lines())
    #expect(subject.shows(oldBranchText))
    #expect(!subject.shows(newBranchText))

    var frames = 1
    var sawBothBranches = false
    while try subject.advanceToNextWake() {
      #expect(try twin.advanceToNextWake())
      #expect(subject.now() == twin.now())
      #expect(subject.lines() == twin.lines(), "frame \(frames) at \(subject.now())")
      sawBothBranches = sawBothBranches || subject.shows(newBranchText)
      frames += 1
    }
    #expect(try !twin.advanceToNextWake())
    // The transition took the frames of its curve, and both rest alike.
    #expect(frames > 2)
    #expect(sawBothBranches)
    #expect(subject.shows(newBranchText))
    #expect(!subject.shows(oldBranchText))
    #expect(subject.lines() == twin.lines())
  }

  @Test(
    "a switch back in flight draws the frames its VStack twin draws",
    arguments: [SwitchedBranchHost.bodyRoot, .group], SwitchedBranchMarks.allCases)
  func switchBackInFlightDrawsTheFramesOfItsStackTwin(
    host: SwitchedBranchHost, marks: SwitchedBranchMarks
  ) throws {
    let subject = try BranchSwitchRun(host, marks)
    let twin = try BranchSwitchRun(.stack, marks)
    defer {
      subject.shutdown()
      twin.shutdown()
    }
    try subject.pressSwitch()
    try twin.pressSwitch()
    try subject.advance(.milliseconds(400))
    try twin.advance(.milliseconds(400))
    #expect(subject.lines() == twin.lines())

    try subject.pressSwitch()
    try twin.pressSwitch()
    #expect(subject.lines() == twin.lines())
    var frames = 1
    while try subject.advanceToNextWake() {
      #expect(try twin.advanceToNextWake())
      #expect(subject.lines() == twin.lines(), "frame \(frames) at \(subject.now())")
      frames += 1
    }
    #expect(try !twin.advanceToNextWake())
    #expect(frames > 2)
    #expect(subject.shows(oldBranchText))
    #expect(!subject.shows(newBranchText))
  }

  /// The controller's state one render after an animated switch.
  private func stateAfterSwitch<Subject: View>(
    _ name: String, times: Int = 1, _ subject: (BranchSwitchLog) -> Subject
  ) throws -> AnimationController.DebugStateSnapshot {
    let log = BranchSwitchLog()
    let view = subject(log)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("BodyRootConditionalTransition", name),
      size: .init(width: 24, height: 4)
    ) { view }
    defer { harness.shutdown() }
    let controller = harness.runLoop.renderer.internalAnimationController
    let isSwitched = try #require(log.isSwitched, "the view under test appeared")
    return try withAnimationSinks(controller) {
      for _ in 0..<times {
        withAnimation(.linear(duration: .seconds(4))) { isSwitched.wrappedValue.toggle() }
        _ = try harness.render()
      }
      return controller.debugStateSnapshot()
    }
  }

  private func opacityInsertions(
    in snapshot: AnimationController.DebugStateSnapshot
  ) -> [AnimationKey] {
    snapshot.activeAnimationKeys.filter { $0.scope == .property(.opacity) }
  }

  @Test("the issue's example plays a removal and an insertion on each switch", arguments: [1, 2])
  func literalExamplePlaysBothTransitions(switches: Int) throws {
    // One switch takes the marked branch out and fades the unmarked one in.
    // The switch back, while that is in flight, does the reverse.
    let snapshot = try stateAfterSwitch("literal-\(switches)", times: switches) { log in
      VStack(alignment: .leading, spacing: 0) {
        Text("header")
        LiteralBodyRootSwitch(log: log)
      }
    }
    #expect(snapshot.removingIdentities.count == 1)
    #expect(opacityInsertions(in: snapshot).count == 1)
  }

  @Test(
    "an overlay or background slot whose branches both carry a transition plays both",
    arguments: [false, true])
  func decorationSlotWithTwoMarkedBranchesPlaysBoth(isBackground: Bool) throws {
    let snapshot = try stateAfterSwitch("decoration-\(isBackground)") {
      DecorationSwitch(isBackground: isBackground, log: $0)
    }
    #expect(snapshot.removingIdentities.count == 1)
    #expect(opacityInsertions(in: snapshot).count == 1)
  }

  @Test("a view with a transition that changes parents plays no transition")
  func reparentedEntityPlaysNoTransition() throws {
    let snapshot = try stateAfterSwitch("reparent") { ReparentedEntity(log: $0) }
    #expect(snapshot.removingIdentities.isEmpty)
    #expect(snapshot.activeAnimationKeys.isEmpty)
  }

  @Test("a transform under a transition in the arriving branch sees the write's curve")
  func transformUnderTransitionInArrivingBranchSeesTheCurve() throws {
    let seen = SwitchedBranchTransactions()
    let snapshot = try stateAfterSwitch("transform") {
      TransformUnderTransitionSwitch(log: $0, seen: seen)
    }
    #expect(!seen.sawAnimation.isEmpty)
    #expect(seen.sawAnimation.allSatisfy { $0 }, "\(seen.sawAnimation)")
    #expect(opacityInsertions(in: snapshot).count == 1)
  }
}
