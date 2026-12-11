@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Characterizes the first frame of a session: how many render passes run
/// before anything is presented, which bodies the second pass evaluates
/// again, which lifecycle events the frame delivers, and where focus lands.
///
/// Focus regions come from the placed tree, so the runtime learns what can
/// take focus only after a pass has resolved and laid the tree out. A tree
/// with a focusable region therefore renders twice before its first
/// presentation: once with no focus, then once more after focus adoption.
/// The tests pin that shape for both frame drivers, so a change to it is a
/// decision and not an accident.
///
/// They also show what the second pass is for. With the focused identity
/// handed to the tracker before the first pass, one pass presents the same
/// frame and delivers the same events, unless a `@FocusState` binding has to
/// follow the adoption. A session cannot know that identity when the first
/// pass evaluates a body. In three of these trees, focus does not land on the
/// first focusable view whose body runs: a later view declares the default
/// focus, or the content of a sheet takes it.
@MainActor
@Suite
struct FirstFrameFocusAdoptionTests {
  @Test(arguments: FirstFrameTree.allCases, FirstFrameDriver.allCases)
  func firstFrameShape(tree: FirstFrameTree, driver: FirstFrameDriver) async throws {
    let harness = FirstFrameHarness(tree: tree, driver: driver)
    switch driver {
    case .synchronous:
      try harness.renderFirstFrameSynchronously()
      // The frame starts the task once, although two passes committed.
      #expect(harness.runLoop.lifecycleCoordinator.activeTaskCount == 1)
    case .session:
      _ = try await harness.runLoop.run()
    }
    let observation = try harness.observation()

    let expected = tree.expected
    #expect(observation.renderPasses == expected.renderPasses)
    #expect(observation.focusSyncRerenders == expected.renderPasses - 1)
    #expect(observation.evaluationOrder == expected.evaluationOrder)
    #expect(observation.reevaluatedInPassTwo == expected.reevaluatedInPassTwo)
    #expect(observation.passTwoRepeatsPassOne)
    #expect(observation.appearEvents == expected.appearEvents)
    #expect(harness.focusLanded(on: expected.focus))
    #expect(harness.focusIsFirstRegion == expected.focusIsFirstRegion)
  }

  /// The first presented frame is already the steady-state frame: rendering
  /// the whole tree again changes nothing on screen and delivers no event.
  @Test(arguments: FirstFrameTree.allCases)
  func firstPresentedFrameIsSettled(tree: FirstFrameTree) throws {
    let harness = FirstFrameHarness(tree: tree, driver: .synchronous)
    try harness.renderFirstFrameSynchronously()
    let firstFrame = try #require(harness.surface.frames.first)

    harness.runLoop.renderer.enableSelectiveEvaluation()
    try harness.settle()
    harness.runLoop.scheduler.requestInvalidation(of: [harness.runLoop.rootIdentity])
    try harness.settle()

    #expect(harness.surface.frames.last == firstFrame)
    #expect(harness.recorder.appearEvents == tree.expected.appearEvents)
  }

  /// Hands the tracker the focus that the ordinary first frame ends with,
  /// before the first pass. One pass is then enough, except where a
  /// `@FocusState` binding is written after the pass and must be shown.
  @Test(arguments: FirstFrameTree.allCases)
  func focusKnownBeforePassOne(tree: FirstFrameTree) throws {
    let reference = FirstFrameHarness(tree: tree, driver: .synchronous)
    try reference.renderFirstFrameSynchronously()
    let ordinary = try reference.observation()
    guard let focused = reference.runLoop.focusTracker.currentFocusIdentity else {
      #expect(tree.expected.focus == .nothing)
      return
    }

    let informed = FirstFrameHarness(
      tree: tree, driver: .synchronous,
      knownFocus: (reference.runLoop.focusTracker.focusRegions, focused))
    try informed.renderFirstFrameSynchronously()
    let observation = try informed.observation()

    #expect(observation.renderPasses == tree.expected.renderPassesWithKnownFocus)
    #expect(observation.firstFrame == ordinary.firstFrame)
    #expect(observation.appearEvents == ordinary.appearEvents)
    #expect(observation.evaluationOrder == ordinary.evaluationOrder)
    #expect(informed.runLoop.focusTracker.currentFocusIdentity == focused)
    #expect(informed.runLoop.lifecycleCoordinator.activeTaskCount == 1)
  }
}

// MARK: - Cases

enum FirstFrameDriver: String, CaseIterable, Sendable {
  /// `renderPendingFramesSync`, the driver most runtime tests use.
  case synchronous
  /// `run()`, the asynchronous session that a host starts.
  case session
}

enum FirstFrameTree: String, CaseIterable, Sendable {
  case nothingFocusable
  case oneFocusableControl
  case focusStateReader
  case preferredDefaultFocus
  case defaultFocusBinding
  case scrollViewThatFits
  case focusableInLazyStack
  case lazyStackBeforeControl
  case sheetActiveAtLaunch
}

/// Where the first frame's focus lands.
enum FirstFrameFocus: Equatable {
  case nothing
  case identity(Identity)
  /// A region inside the active modal scope that is not the given identity.
  case insideModalScope(excluding: Identity)
}

struct FirstFrameExpectation {
  var renderPasses: Int
  /// Render passes when the tracker holds the focus before the first pass.
  var renderPassesWithKnownFocus: Int
  /// The probes in the order pass one first evaluates them.
  var evaluationOrder: [String]
  /// The probes whose bodies the second pass evaluates again.
  var reevaluatedInPassTwo: Set<String>
  /// `onAppear` actions, in delivery order.
  var appearEvents: [String]
  var focus: FirstFrameFocus
  /// Whether focus lands on the first focus region of the frame. It does,
  /// unless a default-focus declaration names another region.
  var focusIsFirstRegion: Bool
}

extension FirstFrameTree {
  var expected: FirstFrameExpectation {
    switch self {
    case .nothingFocusable:
      FirstFrameExpectation(
        renderPasses: 1, renderPassesWithKnownFocus: 1,
        evaluationOrder: ["root", "static"],
        reevaluatedInPassTwo: [],
        appearEvents: ["static"],
        focus: .nothing, focusIsFirstRegion: false)
    case .oneFocusableControl:
      FirstFrameExpectation(
        renderPasses: 2, renderPassesWithKnownFocus: 1,
        evaluationOrder: ["root", "static", "action"],
        reevaluatedInPassTwo: ["root", "action"],
        appearEvents: ["static", "action"],
        focus: .identity(FirstFrameIDs.action), focusIsFirstRegion: true)
    case .focusStateReader:
      // The first control takes focus, and its `@FocusState` binding is
      // written after the pass: the second pass shows the new value.
      FirstFrameExpectation(
        renderPasses: 2, renderPassesWithKnownFocus: 2,
        evaluationOrder: ["root", "static", "form"],
        reevaluatedInPassTwo: ["root", "form"],
        appearEvents: ["static"],
        focus: .identity(FirstFrameIDs.first), focusIsFirstRegion: true)
    case .preferredDefaultFocus:
      // The preference is on the second control. The first control resolves
      // before it.
      FirstFrameExpectation(
        renderPasses: 2, renderPassesWithKnownFocus: 1,
        evaluationOrder: ["root", "static", "scope", "first", "second"],
        reevaluatedInPassTwo: ["root", "scope", "first", "second"],
        appearEvents: ["static", "first", "second"],
        focus: .identity(FirstFrameIDs.second), focusIsFirstRegion: false)
    case .defaultFocusBinding:
      FirstFrameExpectation(
        renderPasses: 2, renderPassesWithKnownFocus: 2,
        evaluationOrder: ["root", "static", "form"],
        reevaluatedInPassTwo: ["root", "form"],
        appearEvents: ["static"],
        focus: .identity(FirstFrameIDs.second), focusIsFirstRegion: false)
    case .scrollViewThatFits:
      // A scroll view is a focus region whether or not its content overflows,
      // and it comes before its content in tree order.
      FirstFrameExpectation(
        renderPasses: 2, renderPassesWithKnownFocus: 1,
        evaluationOrder: ["root", "static", "inside"],
        reevaluatedInPassTwo: ["root", "inside"],
        appearEvents: ["static", "inside"],
        focus: .identity(FirstFrameIDs.fitting), focusIsFirstRegion: true)
    case .focusableInLazyStack:
      // The scroll view takes focus, not a row.
      FirstFrameExpectation(
        renderPasses: 2, renderPassesWithKnownFocus: 1,
        evaluationOrder: ["root", "static", "rows", "row"],
        reevaluatedInPassTwo: ["root", "rows", "row"],
        appearEvents: ["static"],
        focus: .identity(FirstFrameIDs.rows), focusIsFirstRegion: true)
    case .lazyStackBeforeControl:
      // The lazy rows resolve during layout, after the control that follows
      // them in the tree.
      FirstFrameExpectation(
        renderPasses: 2, renderPassesWithKnownFocus: 1,
        evaluationOrder: ["root", "static", "rows", "after", "row"],
        reevaluatedInPassTwo: ["root", "rows", "after", "row"],
        appearEvents: ["static", "after"],
        focus: .identity(FirstFrameIDs.rows), focusIsFirstRegion: true)
    case .sheetActiveAtLaunch:
      // The sheet's modal scope takes focus. The base button's body runs
      // before the sheet's content, but while the sheet is active the base
      // button is not a focus region: the frame's regions are the sheet's.
      FirstFrameExpectation(
        renderPasses: 2, renderPassesWithKnownFocus: 1,
        evaluationOrder: ["root", "static", "base", "sheet"],
        reevaluatedInPassTwo: ["root", "base", "sheet"],
        appearEvents: ["static", "base", "sheet"],
        focus: .insideModalScope(excluding: FirstFrameIDs.base), focusIsFirstRegion: true)
    }
  }
}

// MARK: - Observation

struct FirstFrameObservation {
  /// Render passes that started before the first presentation.
  var renderPasses: Int
  /// `focusSyncRerenders` of the first committed frame sample.
  var focusSyncRerenders: Int
  /// The probes in the order pass one first evaluated them.
  var evaluationOrder: [String]
  /// The probes whose bodies pass two evaluated.
  var reevaluatedInPassTwo: Set<String>
  /// Whether pass two evaluated each of those bodies as often as pass one.
  var passTwoRepeatsPassOne: Bool
  /// `onAppear` actions, in delivery order.
  var appearEvents: [String]
  var firstFrame: String
}

@MainActor
final class FirstFrameRecorder {
  var presentedFrameCount: @MainActor () -> Int = { 0 }
  private var renderPassesBeforeFirstPresentation = 0
  private var bodies: [(probe: String, pass: Int)] = []
  private(set) var appearEvents: [String] = []

  func renderPassStarted() {
    if presentedFrameCount() == 0 {
      renderPassesBeforeFirstPresentation += 1
    }
  }

  func bodyEvaluated(_ probe: String) {
    if presentedFrameCount() == 0 {
      bodies.append((probe, renderPassesBeforeFirstPresentation))
    }
  }

  func appeared(_ probe: String) {
    appearEvents.append(probe)
  }

  var renderPasses: Int {
    renderPassesBeforeFirstPresentation
  }

  var evaluationOrder: [String] {
    var order: [String] = []
    for body in bodies where body.pass == 1 && !order.contains(body.probe) {
      order.append(body.probe)
    }
    return order
  }

  func evaluations(inPass pass: Int) -> [String: Int] {
    var counts: [String: Int] = [:]
    for body in bodies where body.pass == pass {
      counts[body.probe, default: 0] += 1
    }
    return counts
  }
}

@MainActor
private final class FirstFrameSink: FrameDiagnosticSink {
  private(set) var committedSamples: [CommittedFrameSample] = []

  nonisolated init() {}

  func record(_ sample: RuntimeFrameSample) {
    if case .committed(let committed) = sample {
      committedSamples.append(committed)
    }
  }
}

// MARK: - Harness

@MainActor
final class FirstFrameHarness {
  static let surfaceSize = CellSize(width: 48, height: 12)
  static let rootIdentity = testIdentity("FirstFrame")

  let recorder = FirstFrameRecorder()
  /// A styled profile, so that a presented frame's text carries the focus
  /// highlight and two frames compare equal only when their styles do.
  let surface = RecordingPresentationSurface(
    surfaceSize: FirstFrameHarness.surfaceSize, capabilityProfile: .trueColor)
  let runLoop: RunLoop<Int, FirstFrameRoot>
  private let sink = FirstFrameSink()
  private var acquiredFrames = 0

  /// - Parameter knownFocus: The focus regions and the focused identity that
  ///   the tracker holds before the first pass. A real session cannot have
  ///   them: they come from laying the tree out.
  init(
    tree: FirstFrameTree,
    driver: FirstFrameDriver,
    knownFocus: (regions: [FocusRegion], focused: Identity)? = nil
  ) {
    let surface = surface
    let recorder = recorder
    recorder.presentedFrameCount = { surface.frames.count }

    let rootIdentity = Self.rootIdentity
    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = surface.appearance
    environmentValues.terminalSize = Self.surfaceSize
    let focusTracker = FocusTracker(
      focusRegions: knownFocus?.regions ?? [],
      invalidationIdentities: [rootIdentity])
    if let knownFocus {
      _ = focusTracker.setFocus(to: knownFocus.focused)
    }
    let viewBuilder: @MainActor (Int, Identity?) -> FirstFrameRoot = { _, _ in
      recorder.renderPassStarted()
      return FirstFrameRoot(tree: tree, recorder: recorder)
    }
    let sceneStateStore = SceneStateStore(initialState: 0, invalidationIdentities: [rootIdentity])
    let proposal = ProposedSize(width: Self.surfaceSize.width, height: Self.surfaceSize.height)
    switch driver {
    case .synchronous:
      runLoop = RunLoop(
        rootIdentity: rootIdentity,
        presentationSurface: surface,
        terminalInputReader: FinishedInputReader(),
        signalReader: ImmediateFinishSignalReader(),
        scheduler: FrameScheduler(),
        sceneStateStore: sceneStateStore,
        focusTracker: focusTracker,
        environmentValues: environmentValues,
        proposal: proposal,
        viewBuilder: viewBuilder
      )
    case .session:
      // The reader keeps the session open until the first frame is on the
      // surface, then quits.
      runLoop = RunLoop(
        rootIdentity: rootIdentity,
        presentationSurface: surface,
        terminalInputReader: ScriptedAutonomousWakeInputReader(
          frameSignal: surface.frameSignal,
          steps: [.awaitCondition { !surface.frames.isEmpty }]
        ),
        signalReader: ImmediateFinishSignalReader(),
        scheduler: FrameScheduler(),
        sceneStateStore: sceneStateStore,
        focusTracker: focusTracker,
        environmentValues: environmentValues,
        proposal: proposal,
        viewBuilder: viewBuilder
      )
    }
    focusTracker.invalidator = runLoop.scheduler
    runLoop.frameSink = sink
  }

  func renderFirstFrameSynchronously() throws {
    runLoop.scheduler.requestInvalidation(of: [runLoop.rootIdentity])
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
  }

  /// Renders until no further frame commits.
  func settle(maxDrains: Int = 5) throws {
    for _ in 0..<maxDrains {
      let before = acquiredFrames
      try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
      if acquiredFrames == before {
        return
      }
    }
  }

  func observation() throws -> FirstFrameObservation {
    let firstFrame = try #require(surface.frames.first)
    let firstSample = try #require(sink.committedSamples.first)
    let passOne = recorder.evaluations(inPass: 1)
    let passTwo = recorder.evaluations(inPass: 2)
    return FirstFrameObservation(
      renderPasses: recorder.renderPasses,
      focusSyncRerenders: firstSample.focusSyncRerenders,
      evaluationOrder: recorder.evaluationOrder,
      reevaluatedInPassTwo: Set(passTwo.keys),
      passTwoRepeatsPassOne: passTwo.allSatisfy { passOne[$0.key] == $0.value },
      appearEvents: recorder.appearEvents,
      firstFrame: firstFrame
    )
  }

  /// Whether focus rests on the first focus region of the frame.
  var focusIsFirstRegion: Bool {
    guard let focused = runLoop.focusTracker.currentFocusIdentity else {
      return false
    }
    return runLoop.routingSemanticSnapshot.focusRegions.first?.identity == focused
  }

  func focusLanded(on expected: FirstFrameFocus) -> Bool {
    let focused = runLoop.focusTracker.currentFocusIdentity
    switch expected {
    case .nothing:
      return focused == nil
    case .identity(let identity):
      return focused == identity
    case .insideModalScope(let excluded):
      guard let focused, focused != excluded,
        let scope = runLoop.routingSemanticSnapshot.activeModalScopePath?.last
      else { return false }
      return focused == scope || focused.isDescendant(of: scope)
    }
  }
}

private final class FinishedInputReader: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}

// MARK: - Trees

enum FirstFrameIDs {
  static let action = testIdentity("FirstFrame", "Action")
  static let first = testIdentity("FirstFrame", "First")
  static let second = testIdentity("FirstFrame", "Second")
  static let rows = testIdentity("FirstFrame", "Rows")
  static let fitting = testIdentity("FirstFrame", "Fitting")
  static let inside = testIdentity("FirstFrame", "Inside")
  static let after = testIdentity("FirstFrame", "After")
  static let base = testIdentity("FirstFrame", "Base")
}

struct FirstFrameRoot: View {
  let tree: FirstFrameTree
  let recorder: FirstFrameRecorder

  var body: some View {
    recorder.bodyEvaluated("root")
    return content
  }

  @ViewBuilder private var content: some View {
    switch tree {
    case .nothingFocusable:
      VStack(alignment: .leading, spacing: 0) {
        StaticProbe(recorder: recorder)
        Text("no controls")
      }
    case .oneFocusableControl:
      VStack(alignment: .leading, spacing: 0) {
        StaticProbe(recorder: recorder)
        CountedButton(title: "Action", probe: "action", recorder: recorder)
          .id(FirstFrameIDs.action)
      }
    case .focusStateReader:
      VStack(alignment: .leading, spacing: 0) {
        StaticProbe(recorder: recorder)
        FocusStateForm(defaultField: nil, recorder: recorder)
      }
    case .preferredDefaultFocus:
      VStack(alignment: .leading, spacing: 0) {
        StaticProbe(recorder: recorder)
        PreferredDefaultScope(recorder: recorder)
      }
    case .defaultFocusBinding:
      VStack(alignment: .leading, spacing: 0) {
        StaticProbe(recorder: recorder)
        FocusStateForm(defaultField: .second, recorder: recorder)
      }
    case .scrollViewThatFits:
      VStack(alignment: .leading, spacing: 0) {
        StaticProbe(recorder: recorder)
        ScrollView {
          CountedButton(title: "Inside", probe: "inside", recorder: recorder)
            .id(FirstFrameIDs.inside)
        }
        .id(FirstFrameIDs.fitting)
      }
    case .focusableInLazyStack:
      VStack(alignment: .leading, spacing: 0) {
        StaticProbe(recorder: recorder)
        LazyRows(recorder: recorder)
      }
    case .lazyStackBeforeControl:
      VStack(alignment: .leading, spacing: 0) {
        StaticProbe(recorder: recorder)
        LazyRows(recorder: recorder)
          .frame(height: 4)
        CountedButton(title: "After", probe: "after", recorder: recorder)
          .id(FirstFrameIDs.after)
      }
    case .sheetActiveAtLaunch:
      VStack(alignment: .leading, spacing: 0) {
        StaticProbe(recorder: recorder)
        CountedButton(title: "Base", probe: "base", recorder: recorder)
          .id(FirstFrameIDs.base)
      }
      .sheet(isPresented: .constant(true)) {
        CountedButton(title: "Sheet action", probe: "sheet", recorder: recorder)
      }
    }
  }
}

/// Reads no focus and stores no closure, so the second pass reuses it.
private struct StaticProbe: View {
  let recorder: FirstFrameRecorder

  var body: some View {
    recorder.bodyEvaluated("static")
    return Text("static sibling")
      .onAppear { [recorder] in recorder.appeared("static") }
      .task {}
  }
}

private struct CountedButton: View {
  let title: String
  let probe: String
  let recorder: FirstFrameRecorder

  var body: some View {
    recorder.bodyEvaluated(probe)
    return Button(title) {}
      .onAppear { [recorder, probe] in recorder.appeared(probe) }
  }
}

private enum FormField: Hashable {
  case first
  case second
}

private struct FocusStateForm: View {
  let defaultField: FormField?
  let recorder: FirstFrameRecorder
  @FocusState private var field: FormField?

  var body: some View {
    recorder.bodyEvaluated("form")
    return fields
  }

  @ViewBuilder private var fields: some View {
    let form = VStack(alignment: .leading, spacing: 0) {
      Text("field: \(field.map { "\($0)" } ?? "none")")
      Button("First") {}
        .focused($field, equals: .first)
        .id(FirstFrameIDs.first)
      Button("Second") {}
        .focused($field, equals: .second)
        .id(FirstFrameIDs.second)
    }
    if let defaultField {
      form.defaultFocus($field, defaultField)
    } else {
      form
    }
  }
}

private struct PreferredDefaultScope: View {
  let recorder: FirstFrameRecorder
  @Namespace private var namespace

  var body: some View {
    recorder.bodyEvaluated("scope")
    return VStack(alignment: .leading, spacing: 0) {
      CountedButton(title: "First", probe: "first", recorder: recorder)
        .id(FirstFrameIDs.first)
      CountedButton(title: "Second", probe: "second", recorder: recorder)
        .prefersDefaultFocus(in: namespace)
        .id(FirstFrameIDs.second)
    }
    .focusScope(namespace)
  }
}

private struct LazyRows: View {
  let recorder: FirstFrameRecorder

  var body: some View {
    recorder.bodyEvaluated("rows")
    return ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(0..<40, id: \.self) { index in
          LazyRow(index: index, recorder: recorder)
        }
      }
    }
    .id(FirstFrameIDs.rows)
  }
}

private struct LazyRow: View {
  let index: Int
  let recorder: FirstFrameRecorder

  var body: some View {
    recorder.bodyEvaluated("row")
    return Button("Row \(index)") {}
  }
}
