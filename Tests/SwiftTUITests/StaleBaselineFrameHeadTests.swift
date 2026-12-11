import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

// Regression: a prepared (checkpointed) frame head whose baseline checkpoints
// predate a SIBLING frame's commit must not restore those checkpoints — the
// whole-index restore would rewind the sibling's committed effects, evicting
// subtrees it minted while their `@State`/task closures stay bound to the
// orphaned nodes.
//
// Production shape (the gallery Life-tab revisit freeze): with the event pump
// attached, an input frame's head is prepared, its tail suspends, and a
// sibling frame commits a tab revisit (fresh subtree + auto-tick `.task`)
// before the first frame is cancelled or dropped. The stale head's discard
// then restored its baseline, evicting the revisit's node: the running task
// stepped an orphaned `@State` box whose invalidations dirtied nothing live —
// a permanent empty-frame drop loop; the screen never repainted again.
@MainActor
@Suite(.serialized)
struct StaleBaselineFrameHeadTests {
  @Test("aborting a stale-baseline frame head preserves the sibling commit")
  func abortingStaleBaselineHeadPreservesSiblingCommit() throws {
    let scaffold = try StaleBaselineScaffold()

    // Prepare a checkpointed head against the committed value-0 frame.
    let draft = scaffold.prepareHead()

    // Sibling commit: a later frame commits value 1 while the head is
    // suspended.
    try scaffold.commitSibling(value: 1)
    #expect(scaffold.terminal.frames.last?.contains("value 1") == true)
    let committed = scaffold.renderer.viewGraph.debugTotalStateSnapshot()

    // Aborting the stale head must not touch live graph state.
    scaffold.renderer.abortPreparedFrameHeadForCancellationTesting(draft)
    #expect(
      scaffold.renderer.viewGraph.debugTotalStateSnapshot() == committed,
      "aborting a stale-baseline head rewound the sibling frame's commit"
    )

    // The graph must still render the sibling's state going forward.
    try scaffold.render()
    #expect(scaffold.terminal.frames.last?.contains("value 1") == true)
  }

  @Test("resolving a stale-baseline completed frame skips it without state effects")
  func resolvingStaleBaselineCompletedFrameSkipsIt() async throws {
    let scaffold = try StaleBaselineScaffold()

    let draft = scaffold.prepareHead()
    try scaffold.commitSibling(value: 1)
    let committed = scaffold.renderer.viewGraph.debugTotalStateSnapshot()

    // The production commit-or-drop resolution must take the stale-baseline
    // skip: committing would materialize a stale prepared checkpoint and
    // dropping would restore a stale baseline — both rewind the sibling.
    let skipped = await scaffold.renderer.resolveCompletedFrameCandidateForTesting(draft)
    #expect(skipped, "a stale-baseline completed frame was committed or dropped")
    #expect(
      scaffold.renderer.viewGraph.debugTotalStateSnapshot() == committed,
      "resolving a stale-baseline completed frame mutated live graph state"
    )

    try scaffold.render()
    #expect(scaffold.terminal.frames.last?.contains("value 1") == true)
  }

  // The cancellable path reports the skip as an ending of its own. It is not
  // a cancel before start: the tail ran, and no newer render intent asked for
  // the cancel.
  @Test("a stale-baseline skip on the cancellable path is its own frame ending")
  func staleBaselineSkipIsItsOwnFrameEnding() async throws {
    let renderer = DefaultRenderer()
    let rootIdentity = testIdentity("StaleBaselineFrameEndingRoot")
    let proposal = ProposedSize(width: 20, height: 3)
    _ = renderer.render(
      Text("value 0"),
      context: .init(identity: rootIdentity),
      proposal: proposal
    )

    let outcome = await renderer.renderAsyncCancellable(
      Text("value 1"),
      context: .init(identity: rootIdentity, invalidatedIdentities: [rootIdentity]),
      proposal: proposal,
      completedFramePolicy: .dropCompletedVisualOnly,
      awaitQueuedCancellationSignal: { _ in
        // A sibling frame commits while this frame's tail job is queued.
        _ = renderer.render(
          Text("value 2"),
          context: .init(identity: rootIdentity, invalidatedIdentities: [rootIdentity]),
          proposal: proposal
        )
      },
      shouldCancelQueued: { false }
    )

    #expect(outcome.ending == .skippedStaleBaseline)
    #expect(outcome.artifacts == nil)
    #expect(outcome.completedFrameDropDecision == nil)
    guard case .skippedStaleBaseline(let frame) = outcome else {
      return
    }
    // No newer render intent was pending, so the newest wanted generation is
    // the frame's own. A cancel before start reports the next generation.
    #expect(frame.newestDesiredGeneration == frame.renderGeneration)
  }

  @Test("aborting a fresh-baseline frame head still restores its baseline")
  func abortingFreshBaselineHeadStillRestores() throws {
    let scaffold = try StaleBaselineScaffold()

    // No sibling commit: the baseline is current, so the abort must keep the
    // existing restore semantics (state mutations made for the aborted frame
    // are rolled back).
    let before = scaffold.renderer.viewGraph.debugTotalStateSnapshot()
    scaffold.runLoop.sceneStateStore.mutate { value in
      value = 1
    }
    let draft = scaffold.prepareHead()
    scaffold.renderer.abortPreparedFrameHeadForCancellationTesting(draft)
    #expect(scaffold.renderer.viewGraph.debugTotalStateSnapshot() == before)
  }

  // Late-preference reconciliation resolves a toolbar strip into the graph
  // between the tail's layout passes. On a stale head that work would land
  // in the sibling's committed graph, built from the stale frame's items, and
  // a stale head is discarded without a restore — nothing would undo it.
  @Test("a stale-baseline frame tail does not reconcile a toolbar into the sibling commit")
  func staleBaselineTailSkipsLatePreferenceReconciliation() async throws {
    let scaffold = try StaleBaselineScaffold { value in
      StaleBaselineToolbarProbe(value: value)
    }

    let draft = scaffold.prepareHead()
    try scaffold.commitSibling(value: 1)
    #expect(scaffold.terminal.frames.last?.contains("Item 1") == true)
    let committed = scaffold.renderer.viewGraph.debugTotalStateSnapshot()

    let skipped = await scaffold.renderer.resolveCompletedFrameCandidateForTesting(draft)
    #expect(skipped, "a stale-baseline completed frame was committed or dropped")
    #expect(
      scaffold.renderer.viewGraph.debugTotalStateSnapshot() == committed,
      "a stale-baseline frame tail reconciled its toolbar into live graph state"
    )

    try scaffold.render()
    #expect(scaffold.terminal.frames.last?.contains("Item 1") == true)
    #expect(scaffold.terminal.frames.last?.contains("Item 0") == false)
  }

  // Another frame can mint nodes while a prepared head is suspended to its
  // baseline: the graph is then the baseline graph, and the head's nodes live
  // only in its prepared checkpoint.
  @Test("a frame that runs while a head is suspended mints IDs of its own")
  func siblingFrameMintsIDsOfItsOwn() throws {
    let scaffold = try StaleBaselineScaffold { value in
      StaleBaselineBranchProbe(value: value)
    }
    let baseline = nodeIDs(
      in: try #require(scaffold.renderer.viewGraph.committedRootSnapshotIfAvailable()))

    scaffold.setValue(1)
    let draft = scaffold.prepareHead()
    let mintedByHead = nodeIDs(in: draft.sampledResolved).subtracting(baseline)
    try scaffold.commitSibling(value: 2)
    let committed = nodeIDs(
      in: try #require(scaffold.renderer.viewGraph.committedRootSnapshotIfAvailable()))

    #expect(!mintedByHead.isEmpty)
    #expect(!committed.subtracting(baseline).isEmpty)
    #expect(mintedByHead.isDisjoint(with: committed))
    scaffold.renderer.abortPreparedFrameHeadForCancellationTesting(draft)
  }

  // The tail's layout stores measurements under node IDs, and a discard does
  // not take them back.
  @Test("a node does not inherit the measurements of a discarded frame's node")
  func nodeDoesNotInheritDiscardedMeasurements() async throws {
    let scaffold = try StaleBaselineScaffold { value in
      StaleBaselineBranchProbe(value: value)
    }
    let cache = try #require(scaffold.renderer.layoutEngine.cache)
    let baseline = nodeIDs(
      in: try #require(scaffold.renderer.viewGraph.committedRootSnapshotIfAvailable()))

    scaffold.setValue(1)
    let discarded = scaffold.prepareHead()
    await scaffold.renderer.renderPreparedFrameTailForCancellationTesting(discarded)
    let mintedByDiscarded = nodeIDs(in: discarded.sampledResolved).subtracting(baseline)
    #expect(mintedByDiscarded.contains { !cache.storedBaselineSizes(for: $0).isEmpty })
    scaffold.renderer.abortPreparedFrameHeadForCancellationTesting(discarded)

    scaffold.setValue(2)
    let next = scaffold.prepareHead()
    let mintedByNext = nodeIDs(in: next.sampledResolved).subtracting(baseline)
    #expect(!mintedByNext.isEmpty)
    #expect(mintedByNext.allSatisfy { cache.storedBaselineSizes(for: $0).isEmpty })
    scaffold.renderer.abortPreparedFrameHeadForCancellationTesting(next)
  }

  // The arrival record of a `.defaultFocus` goes to the live focus registry
  // during resolve, and a discard does not take it back. The record names the
  // node whose arrival it reports.
  @Test("a default focus that arrived only in a discarded frame does not move focus")
  func discardedDefaultFocusArrivalDoesNotMoveFocus() throws {
    let scaffold = try StaleBaselineScaffold { value in
      StaleBaselineArrivalProbe(value: value)
    }
    let focused = try #require(scaffold.runLoop.focusTracker.currentFocusIdentity)

    scaffold.setValue(1)
    let discarded = scaffold.prepareHead()
    scaffold.renderer.abortPreparedFrameHeadForCancellationTesting(discarded)

    try scaffold.commitSibling(value: 2)
    #expect(scaffold.terminal.frames.last?.contains("value 2") == true)
    #expect(scaffold.terminal.frames.last?.contains("plain panel") == true)
    #expect(scaffold.runLoop.focusTracker.currentFocusIdentity == focused)
  }

  @Test("a default focus that arrives in a committed frame moves focus")
  func committedDefaultFocusArrivalMovesFocus() throws {
    let scaffold = try StaleBaselineScaffold { value in
      StaleBaselineArrivalProbe(value: value)
    }
    let focused = try #require(scaffold.runLoop.focusTracker.currentFocusIdentity)
    try scaffold.commitSibling(value: 1)
    #expect(scaffold.runLoop.focusTracker.currentFocusIdentity != focused)
  }

  private func nodeIDs(in root: ResolvedNode) -> Set<ViewNodeID> {
    var ids: Set<ViewNodeID> = []
    var pending = [root]
    while let node = pending.popLast() {
      if let id = node.viewNodeID { ids.insert(id) }
      pending.append(contentsOf: node.children)
    }
    return ids
  }
}

// MARK: - Scaffold

@MainActor
private struct StaleBaselineScaffold<Content: View> {
  let rootIdentity = testIdentity("StaleBaselineFrameHeadRoot")
  let terminal = StaleBaselineTerminalHost()
  let renderer = DefaultRenderer()
  let runLoop: RunLoop<Int, Content>

  init(content: @escaping @MainActor (Int) -> Content) throws {
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    runLoop = RunLoop(
      rootIdentity: rootIdentity,
      renderer: renderer,
      presentationSurface: terminal,
      terminalInputReader: InjectedTerminalInputReader(),
      scheduler: FrameScheduler(),
      sceneStateStore: SceneStateStore(
        initialState: 0,
        invalidationIdentities: [rootIdentity]
      ),
      focusTracker: focusTracker,
      proposal: terminal.proposal,
      viewBuilder: { value, _ in
        content(value)
      }
    )
    focusTracker.invalidator = runLoop.scheduler

    // Establish the committed value-0 baseline frame.
    try render()
    guard terminal.frames.last?.contains("value 0") == true else {
      throw StaleBaselineScaffoldError.initialFrameMissing
    }
  }

  func render() throws {
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
  }

  func prepareHead() -> FrameHeadDraft {
    renderer.prepareFrameHeadForCancellationTesting(
      runLoop.viewBuilder(
        (
          state: runLoop.sceneStateStore.state,
          focusedIdentity: runLoop.focusTracker.currentFocusIdentity
        )
      ),
      context: runLoop.resolveContext(
        for: ScheduledFrame(
          causes: [.invalidation],
          invalidatedIdentities: [rootIdentity],
          signalNames: [],
          externalReasons: [],
          triggeredDeadline: nil,
          nextDeadline: nil
        )
      ),
      proposal: runLoop.proposal()
    )
  }

  func commitSibling(value: Int) throws {
    setValue(value)
    try render()
  }

  /// Writes the state value without a frame. The next head resolves at it.
  func setValue(_ value: Int) {
    runLoop.sceneStateStore.mutate { current in
      current = value
    }
  }
}

extension StaleBaselineScaffold where Content == Text {
  init() throws {
    try self.init { value in
      Text("value \(value)")
    }
  }
}

/// A toolbar scope whose one item changes with the state value, so the strip
/// a stale head would reconcile differs from the one the sibling committed.
///
/// The content nests custom layouts past the frame-tail worker's engine
/// re-entry budget. That keeps the tail on the main actor, where the
/// non-cancellable layout stage this suite drives runs late-preference
/// reconciliation; a tree it can offload skips the reconcile on that path.
private struct StaleBaselineToolbarProbe: View {
  let value: Int

  var body: some View {
    StaleBaselinePassthroughLayout {
      StaleBaselinePassthroughLayout {
        StaleBaselinePassthroughLayout {
          Text("value \(value)")
        }
      }
    }
    .toolbarItem(.init(title: "Item \(value)", action: {}))
    .panel(id: "stale-baseline-toolbar")
    .toolbar()
  }
}

/// A view whose two branches exist in one value each, so a frame at either
/// value mints nodes that the committed value-0 frame does not have.
private struct StaleBaselineBranchProbe: View {
  let value: Int

  var body: some View {
    VStack {
      Text("value \(value)")
      if value == 1 {
        Text("first branch").padding(1)
      }
      if value == 2 {
        Text("second").padding(2)
      }
    }
  }
}

/// Two focusable buttons, and a panel that asks for focus on the second one
/// when it arrives. Only a frame at value 1 has that panel.
private struct StaleBaselineArrivalProbe: View {
  let value: Int
  @FocusState private var isSecondFocused: Bool

  var body: some View {
    VStack {
      Text("value \(value)")
      Button("first", action: {})
      Button("second", action: {}).focused($isSecondFocused)
      if value == 1 {
        StaleBaselineArrivingPanel(focus: $isSecondFocused)
      }
      if value == 2 {
        StaleBaselinePlainPanel()
      }
    }
  }
}

private struct StaleBaselineArrivingPanel: View {
  let focus: FocusState<Bool>.Binding

  var body: some View {
    Text("arriving panel").padding(0).defaultFocus(focus, true)
  }
}

private struct StaleBaselinePlainPanel: View {
  var body: some View {
    Text("plain panel").padding(0)
  }
}

private struct StaleBaselinePassthroughLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache _: inout Void
  ) -> LayoutSize {
    subviews.first?.sizeThatFits(proposal) ?? .zero
  }

  func placeSubviews(
    in bounds: LayoutRect,
    proposal _: ProposedViewSize,
    subviews: LayoutSubviews,
    cache _: inout Void
  ) {
    for subview in subviews {
      subview.place(
        at: bounds.origin,
        proposal: .init(width: bounds.size.width, height: bounds.size.height)
      )
    }
  }
}

private enum StaleBaselineScaffoldError: Error {
  case initialFrameMissing
}

private final class StaleBaselineTerminalHost: PresentationSurface {
  let surfaceSize = CellSize(width: 60, height: 12)
  let proposal = ProposedSize(width: 60, height: 12)
  let capabilityProfile = TerminalCapabilityProfile.previewUnicode
  let appearance = TerminalAppearance.fallback
  private(set) var frames: [String] = []

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func write(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> TerminalPresentationMetrics {
    frames.append(surface.lines.joined(separator: "\n"))
    return .fullRepaint(
      for: surface,
      capabilityProfile: capabilityProfile
    )
  }
}
