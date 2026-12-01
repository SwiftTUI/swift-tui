import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIGraph
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
private final class T264RealizationProbe {
  var heights: [Int] = []
  var changesEveryPass = false
}

@MainActor
@Suite(.serialized)
struct PipelineContractTests {
  @Test("T264: synchronous late-preference relayout accounts for every layout pass")
  func latePreferenceWorkIncludesAllPasses() async {
    func root(_ probe: T264RealizationProbe) -> some View {
      Panel(id: "T264-panel") {
        GeometryReader { proxy in
          let _ = probe.heights.append(proxy.size.height)
          Text("body \(proxy.size.width)x\(proxy.size.height)")
            .toolbarItem(
              .init(
                title: "Size \(probe.changesEveryPass ? probe.heights.count : proxy.size.height)",
                icon: nil,
                position: .bottom, isEnabled: true, action: {}))
        }
      }
      .toolbar().toolbarStyle(DefaultBottomToolbarStyle())
      .frame(width: 30, height: 6)
    }
    let syncProbe = T264RealizationProbe()
    let asyncProbe = T264RealizationProbe()
    let sync = DefaultRenderer().render(
      root(syncProbe),
      context: .init(identity: testIdentity("T264")), proposal: .init(width: 30, height: 6))
    let async = await DefaultRenderer().renderAsync(
      root(asyncProbe),
      context: .init(identity: testIdentity("T264")), proposal: .init(width: 30, height: 6))
    #expect(Set(syncProbe.heights) == [5, 6])
    #expect(Set(asyncProbe.heights) == [5, 6])
    #expect(sync.rasterSurface == async.rasterSurface)
    // Worker realization can add asynchronous passes. Compare each stage's
    // reported work against the work actually returned by its layout calls.
    for scenario in 0..<4 {
      let useAsync = scenario % 2 == 1
      let exceedsBudget = scenario >= 2
      let renderer = DefaultRenderer()
      let probe = T264RealizationProbe()
      probe.changesEveryPass = exceedsBudget
      let draft = renderer.prepareFrameHeadForCancellationTesting(
        root(probe),
        context: .init(identity: testIdentity("T264")), proposal: .init(width: 30, height: 6))
      defer { renderer.abortPreparedFrameHeadForCancellationTesting(draft) }
      var passes = 0
      var expected = LayoutWorkMetrics()
      func render(_ input: FrameTailInput) -> FrameTailLayoutOutput {
        let output = renderer.frameTailRenderer.renderLayout(input, clock: nil)
        passes += 1
        expected.merge(output.layoutWork)
        return output
      }
      let stage = LatePreferenceReconciliationStage(policy: .toolbarHostRuntimeBound)
      let result: ReconciledFrameTailLayout?
      if useAsync {
        result = await stage.runAsync(initialInput: draft.frameTailInput) { input in
          .init(layout: render(input), suspensionDuration: .zero)
        }.layout
      } else {
        result = stage.run(initialInput: draft.frameTailInput, renderLayout: render)
      }
      #expect(passes > 1)
      #expect(result?.layout.layoutWork == expected)
      #expect(
        result?.runtimeIssues.contains {
          $0.typedCode == .LatePreference.reconciliationLimitExceeded
        }
          == exceedsBudget)
    }
  }

  @Test("a selectively rebuilt toolbar strip agrees on sync and non-cancellable async frames")
  func selectivelyRebuiltToolbar() async throws {
    func run(asynchronous: Bool) async throws -> RasterSurface {
      let renderer = DefaultRenderer()
      let scheduler = FrameScheduler()
      let updates = ToolbarTitleUpdates()
      let root = VStack {
        Panel(id: "ChangingToolbarPanel") { StatefulToolbarItem(updates: updates) }
          .toolbar().toolbarStyle(DefaultBottomToolbarStyle())
        LazyVStack {
          ForEach(0..<2) { Text("Row \($0)") }
        }
      }
      let identity = testIdentity("ChangingToolbar")
      var context = ResolveContext(identity: identity)
      context.invalidationProxy = ResolveInvalidationProxy(invalidator: scheduler)
      let proposal = ProposedSize(width: 40, height: 5)
      let initial = renderer.render(root, context: context, proposal: proposal)
      #expect(initial.rasterSurface.lines.joined().contains("Before"))
      renderer.enableSelectiveEvaluation()
      let update = try #require(updates.rename)
      update()
      let invalidation = try #require(scheduler.consumeReadyFrame())
      #expect(!invalidation.invalidatedIdentities.contains(identity))
      context.invalidatedIdentities = invalidation.invalidatedIdentities
      if asynchronous {
        let artifacts = await renderer.renderAsync(root, context: context, proposal: proposal)
        let source = try #require(
          artifacts.resolvedTree.children.compactMap(\.indexedChildSource).first)
        #expect(source.canRunOnWorker)
        #expect(source.workerResolvedChildren?.count == 2)
        return artifacts.rasterSurface
      }
      return renderer.render(root, context: context, proposal: proposal).rasterSurface
    }
    let sync = try await run(asynchronous: false)
    let async = try await run(asynchronous: true)
    #expect(async.lines.joined().contains("After"))
    #expect(async == sync)
  }

  @Test("runtime render pipeline runs the canonical composed stage order")
  func runtimeRenderPipelineRunsCanonicalStageOrder() {
    let pipeline = RuntimeRenderPipeline()

    #expect(
      pipeline.stageOrder == [
        .head,
        .animationInjection,
        .latePreferenceReconciliation,
        .fusedFrameTail,
        .commit,
      ])
  }

  @Test("sync and async artifacts stay equivalent with committed registrations")
  func syncAndAsyncArtifactsStayEquivalentWithCommittedRegistrations() async {
    let rootIdentity = testIdentity("PipelineContractParityRoot")
    let proposal = ProposedSize(width: 24, height: 5)

    @MainActor
    func root() -> some View {
      PipelineContractCommandView(value: 1)
    }

    let syncArtifacts = DefaultRenderer().render(
      root(),
      context: .init(identity: rootIdentity),
      proposal: proposal
    )
    let asyncArtifacts = await DefaultRenderer().renderAsync(
      root(),
      context: .init(identity: rootIdentity),
      proposal: proposal
    )

    #expect(syncArtifacts == asyncArtifacts)
  }

  @Test("every modeled frame-drop blocker still forces must-commit")
  func everyModeledFrameDropBlockerStillForcesMustCommit() {
    for blocker in FrameDropEligibility.Blocker.allCases {
      let artifacts = makePipelineContractArtifacts(dropEligibilityBlockers: [blocker])
      let eligibility = FrameDropEligibility.classify(
        .init(
          artifacts: artifacts,
          hasCompleteBarrierSignals: true
        ))

      #expect(eligibility.decision == .mustCommit(blockers: [blocker]))
      #expect(eligibility.canDrop == false)
    }
  }

  @Test("surface composition stable keys participate in topology equality")
  func surfaceCompositionStableKeysParticipateInTopologyEquality() {
    let first = SurfaceCompositionMetadata(
      role: .detachedOverlayEntry,
      stableKey: "surface-key-32879",
      invalidationScope: .compositedBounds
    )
    let second = SurfaceCompositionMetadata(
      role: .detachedOverlayEntry,
      stableKey: "surface-key-41464",
      invalidationScope: .compositedBounds
    )

    #expect(first.stableKey == "surface-key-32879")
    #expect(second.stableKey == "surface-key-41464")
    #expect(first != second)

    let bounds = CellRect(
      origin: .init(x: 0, y: 0),
      size: .init(width: 8, height: 2)
    )
    let firstEntry = SurfaceTopologyEntry(
      role: first.role,
      stableKey: first.stableKey,
      invalidationScope: first.invalidationScope,
      bounds: bounds,
      zIndex: 0
    )
    let secondEntry = SurfaceTopologyEntry(
      role: second.role,
      stableKey: second.stableKey,
      invalidationScope: second.invalidationScope,
      bounds: bounds,
      zIndex: 0
    )

    #expect(firstEntry.stableKey == "surface-key-32879")
    #expect(secondEntry.stableKey == "surface-key-41464")
    #expect(firstEntry != secondEntry)
  }

  @Test("surface topology entry ordering distinguishes nil and empty stable keys")
  func surfaceTopologyEntryOrderingDistinguishesNilAndEmptyStableKeys() {
    let bounds = CellRect(
      origin: .init(x: 0, y: 0),
      size: .init(width: 8, height: 2)
    )
    let nilKeyEntry = SurfaceTopologyEntry(
      role: .detachedOverlayEntry,
      stableKey: nil,
      invalidationScope: .compositedBounds,
      bounds: bounds,
      zIndex: 0
    )
    let emptyKeyEntry = SurfaceTopologyEntry(
      role: .detachedOverlayEntry,
      stableKey: "",
      invalidationScope: .compositedBounds,
      bounds: bounds,
      zIndex: 0
    )

    #expect(nilKeyEntry != emptyKeyEntry)
    #expect([emptyKeyEntry, nilKeyEntry].sorted() == [nilKeyEntry, emptyKeyEntry])
  }

  @Test("semantic host frames keep contiguous sequence and current frame payload")
  func semanticHostFramesKeepContiguousSequenceAndCurrentPayload() throws {
    let rootIdentity = testIdentity("PipelineContractSemanticHostRoot")
    let surface = PipelineContractSemanticSurface()
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: surface,
      terminalInputReader: EmptyPipelineContractInputReader(),
      signalReader: EmptyPipelineContractSignalReader(),
      stateContainer: StateContainer(initialState: 0, invalidationIdentities: [rootIdentity]),
      focusTracker: focusTracker
    ) { _, _ in
      PipelineContractSemanticHostView()
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var renderedFrames = 0
    try runLoop.renderPendingFrames(renderedFrames: &renderedFrames)
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    try runLoop.renderPendingFrames(renderedFrames: &renderedFrames)

    #expect(surface.rasterOnlyPresentations == 0)
    #expect(surface.rasterDamagePresentations == 0)
    #expect(surface.semanticFrames.count == 2)
    #expect(
      surface.semanticFrames.enumerated().allSatisfy { index, frame in
        frame.sequence == UInt64(index)
      })
    for frame in surface.semanticFrames {
      #expect(frame.raster.lines.joined(separator: "\n").contains("Run"))
      #expect(
        frame.semantics.focusRegions.map(\.identity)
          .contains(testIdentity("PipelineContractSemanticHostButton")))
      #expect(frame.focusedIdentity == testIdentity("PipelineContractSemanticHostButton"))
    }
  }

  @Test("focus convergence uses current semantic snapshot after target churn")
  func focusConvergenceUsesCurrentSemanticSnapshotAfterTargetChurn() throws {
    let rootIdentity = testIdentity("PipelineContractDefaultFocusRoot")
    let stateContainer = StateContainer(
      initialState: PipelineContractFocusState(showsSecond: true),
      invalidationIdentities: [rootIdentity]
    )
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let surface = PipelineContractSemanticSurface()
    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: surface,
      terminalInputReader: EmptyPipelineContractInputReader(),
      signalReader: EmptyPipelineContractSignalReader(),
      stateContainer: stateContainer,
      focusTracker: focusTracker
    ) { state, _ in
      PipelineContractDefaultFocusView(showsSecond: state.showsSecond)
    }

    stateContainer.invalidator = runLoop.scheduler
    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var renderedFrames = 0
    try runLoop.renderPendingFrames(renderedFrames: &renderedFrames)

    #expect(focusTracker.currentFocusIdentity == testIdentity("PipelineContractFocus", "Second"))
    #expect(
      runLoop.latestSemanticSnapshot.focusRegions.map(\.identity)
        .contains(testIdentity("PipelineContractFocus", "Second")))

    stateContainer.replace(with: PipelineContractFocusState(showsSecond: false))
    try runLoop.renderPendingFrames(renderedFrames: &renderedFrames)

    let focusRegionIDs = runLoop.latestSemanticSnapshot.focusRegions.map(\.identity)
    #expect(focusRegionIDs.contains(testIdentity("PipelineContractFocus", "First")))
    #expect(!focusRegionIDs.contains(testIdentity("PipelineContractFocus", "Second")))
    #expect(focusTracker.currentFocusIdentity == testIdentity("PipelineContractFocus", "First"))
    #expect(surface.semanticFrames.last?.focusedIdentity == focusTracker.currentFocusIdentity)
  }

  @Test("retained placement refreshes semantic metadata in renderer path")
  func retainedPlacementRefreshesSemanticMetadataInRendererPath() throws {
    let renderer = DefaultRenderer()
    let rootIdentity = testIdentity("PipelineContractRetainedMetadataRoot")
    let buttonIdentity = testIdentity("PipelineContractRetainedMetadataButton")

    _ = renderer.render(
      PipelineContractAccessibilityView(label: "First", identity: buttonIdentity),
      context: .init(identity: rootIdentity),
      proposal: ProposedSize(width: 24, height: 4)
    )
    let updated = renderer.render(
      PipelineContractAccessibilityView(label: "Second", identity: buttonIdentity),
      context: .init(identity: rootIdentity),
      proposal: ProposedSize(width: 24, height: 4)
    )
    let accessibilityNode = try #require(
      updated.semanticSnapshot.accessibilityNodes.first { $0.identity == buttonIdentity }
    )

    #expect(accessibilityNode.label == "Second")
    #expect(updated.rasterSurface.lines.joined(separator: "\n").contains("Action"))
  }

  @Test("renderer derives raster damage for broad state updates")
  func rendererDerivesRasterDamageForBroadStateUpdates() {
    let renderer = DefaultRenderer()
    let rootIdentity = testIdentity("PipelineContractRasterDamageRoot")
    let proposal = ProposedSize(width: 24, height: 3)

    let initial = renderer.render(
      PipelineContractCommandView(value: 1),
      context: .init(identity: rootIdentity),
      proposal: proposal
    )
    let updated = renderer.render(
      PipelineContractCommandView(value: 2),
      context: .init(identity: rootIdentity),
      proposal: proposal
    )

    let damage = updated.presentationDamage
    #expect(
      damage
        == RasterSurfaceDamageDiff.diff(
          previous: initial.rasterSurface,
          current: updated.rasterSurface
        )
    )
    #expect(damage != nil)
    #expect(damage?.requiresFullTextRepaint == false)
    #expect(damage?.requiresFullGraphicsReplay == false)
    #expect(damage?.textRows.isEmpty == false)

    let diagnostics = damage.map {
      PresentationDamageDiagnostics(
        damage: $0,
        surfaceWidth: updated.rasterSurface.size.width
      )
    }
    #expect(
      (diagnostics?.textCellCount ?? 0) < updated.rasterSurface.size.width
        * updated.rasterSurface.size.height)
  }

  @Test("incremental raster reuse matches fresh raster for mutation matrix")
  func incrementalRasterReuseMatchesFreshRasterForMutationMatrix() {
    let rasterizer = Rasterizer()
    let mutations: [PipelineRasterReuseMutation] = [
      .init(
        name: "single row text edit",
        previous: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "value", row: 0, text: "Value 1", width: 10)
          ]),
        current: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "value", row: 0, text: "Value 2", width: 10)
          ]),
        damage: .init(textRows: [.init(row: 0, columnRanges: [0..<10])])
      ),
      .init(
        name: "text shrink clears trailing cells",
        previous: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "shrinking", row: 0, text: "ABCD", width: 4)
          ]),
        current: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "shrinking", row: 0, text: "ABX", width: 4)
          ]),
        damage: .init(textRows: [.init(row: 0, columnRanges: [2..<4])])
      ),
      .init(
        name: "moved row clears old bounds and paints new bounds",
        previous: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "moving", row: 0, text: "MOVE", width: 6)
          ]),
        current: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "moving", row: 2, text: "MOVE", width: 6)
          ]),
        damage: .init(
          textRows: [
            .init(row: 0, columnRanges: [0..<6]),
            .init(row: 2, columnRanges: [0..<6]),
          ])
      ),
      .init(
        name: "clean sibling outside dirty rows is retained",
        previous: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "dirty", row: 0, text: "old", width: 6),
            pipelineRasterTextNode(id: "clean", row: 2, text: "keep", width: 6),
          ]),
        current: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "dirty", row: 0, text: "new", width: 6),
            pipelineRasterTextNode(id: "clean", row: 2, text: "keep", width: 6),
          ]),
        damage: .init(textRows: [.init(row: 0, columnRanges: [0..<6])])
      ),
      .init(
        name: "image attachment outside dirty rows is retained",
        previous: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "dirtyImageSibling", row: 0, text: "old", width: 6),
            pipelineRasterImageNode(id: "image", row: 2, source: "demo.png"),
          ]),
        current: pipelineRasterRoot(
          children: [
            pipelineRasterTextNode(id: "dirtyImageSibling", row: 0, text: "new", width: 6),
            pipelineRasterImageNode(id: "image", row: 2, source: "demo.png"),
          ]),
        damage: .init(textRows: [.init(row: 0, columnRanges: [0..<6])])
      ),
    ]

    for mutation in mutations {
      let previousSurface = rasterizer.rasterize(
        mutation.previous,
        minimumSize: mutation.minimumSize
      )
      let fresh = rasterizer.rasterizeCollectingVisibleIdentities(
        mutation.current,
        minimumSize: mutation.minimumSize,
        previousSurface: nil,
        damage: nil
      )
      let incremental = rasterizer.rasterizeCollectingVisibleIdentities(
        mutation.current,
        minimumSize: mutation.minimumSize,
        previousSurface: previousSurface,
        damage: mutation.damage
      )

      #expect(
        incremental.surface == fresh.surface,
        "incremental raster output differed from fresh output for \(mutation.name)"
      )
    }
  }

  @Test("frame drop classification is closed over committed effects")
  func frameDropClassificationIsClosedOverCommittedEffects() {
    for blocker in FrameDropEligibility.Blocker.allCases {
      let artifacts = makePipelineContractArtifacts(dropEligibilityBlockers: [blocker])
      let eligibility = FrameDropEligibility.classify(
        .init(
          artifacts: artifacts,
          hasCompleteBarrierSignals: true
        ))

      #expect(
        eligibility.decision != .canDropVisualOnly,
        "\(blocker) must force a completed frame to commit or reconcile"
      )
      #expect(!eligibility.impact.isVisualOnly)
    }

    let visualOnly = FrameDropEligibility.classify(
      .init(
        artifacts: makePipelineContractArtifacts(dropEligibilityBlockers: []),
        hasCompleteBarrierSignals: true
      ))
    #expect(visualOnly.decision == .canDropVisualOnly)
    #expect(visualOnly.impact.isVisualOnly)
  }

  @Test("an identity-scoped animation segment blocks completed-frame dropping")
  func animationSegmentBlocksCompletedFrameDrop() {
    let rootIdentity = testIdentity("PipelineContractSegmentDropRoot")
    let childIdentity = testIdentity("PipelineContractSegmentDropRoot", "Child")
    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: PipelineContractSemanticSurface(),
      terminalInputReader: EmptyPipelineContractInputReader(),
      stateContainer: StateContainer(initialState: 0, invalidationIdentities: [rootIdentity]),
      focusTracker: FocusTracker(invalidationIdentities: [rootIdentity])
    ) { _, _ in
      Text("Ready")
    }
    let frame = ScheduledFrame(
      causes: [.invalidation],
      invalidatedIdentities: [childIdentity],
      signals: [],
      externalReasons: [],
      triggeredDeadline: nil,
      nextDeadline: nil,
      animationSegments: [
        AnimationInvalidationSegment(
          identities: [childIdentity],
          animationRequest: .disabled
        )
      ]
    )

    let blockers = runLoop.frameDropEligibilityBlockers(
      artifacts: makePipelineContractArtifacts(dropEligibilityBlockers: []),
      scheduledFrame: frame,
      focusGraphChanged: false,
      focusBindingChanged: false,
      focusedValuesChanged: false,
      scrollPositionChanged: false,
      preferenceObservationChanged: false
    )

    #expect(blockers == [.animationTransaction])
  }

}

private struct PipelineContractCommandView: View {
  var value: Int

  var body: some View {
    Panel(id: "pipeline-contract-command") {
      Text("value \(value)")
        .focusable(true)
    }
    .keyCommand("Commit", key: .character("k"), modifiers: .ctrl) {}
  }
}

private struct PipelineContractSemanticHostView: View {
  var body: some View {
    Button("Run") {}
      .id(testIdentity("PipelineContractSemanticHostButton"))
  }
}

private struct PipelineContractFocusState: Equatable, Sendable {
  var showsSecond: Bool
}

private enum PipelineContractFocusField: Hashable {
  case first
  case second
}

private struct PipelineContractDefaultFocusView: View {
  @FocusState private var focusedField: PipelineContractFocusField?

  var showsSecond: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Button("First") {}
        .id(testIdentity("PipelineContractFocus", "First"))
        .focused($focusedField, equals: .first)
      if showsSecond {
        Button("Second") {}
          .id(testIdentity("PipelineContractFocus", "Second"))
          .focused($focusedField, equals: .second)
      }
    }
    .defaultFocus($focusedField, showsSecond ? .second : .first)
  }
}

private struct PipelineContractAccessibilityView: View {
  var label: String
  var identity: Identity

  var body: some View {
    Button("Action") {}
      .id(identity)
      .accessibilityLabel(label)
  }
}

private struct PipelineRasterReuseMutation {
  var name: String
  var previous: DrawNode
  var current: DrawNode
  var damage: PresentationDamage
  var minimumSize = CellSize(width: 12, height: 4)
}

private func pipelineRasterRoot(
  children: [DrawNode]
) -> DrawNode {
  DrawNode(
    identity: testIdentity("PipelineContractRasterRoot"),
    bounds: .init(origin: .zero, size: .init(width: 12, height: 4)),
    children: children
  )
}

private func pipelineRasterTextNode(
  id: String,
  row: Int,
  text: String,
  width: Int
) -> DrawNode {
  let bounds = CellRect(
    origin: .init(x: 0, y: row),
    size: .init(width: width, height: 1)
  )
  return DrawNode(
    identity: testIdentity("PipelineContractRaster", id),
    bounds: bounds,
    commands: [
      .text(
        bounds: bounds,
        content: text,
        style: .init(),
        lineLimit: nil,
        truncationMode: .tail,
        wrappingStrategy: .wordBoundary
      )
    ]
  )
}

private func pipelineRasterImageNode(
  id: String,
  row: Int,
  source: String
) -> DrawNode {
  let bounds = CellRect(
    origin: .init(x: 0, y: row),
    size: .init(width: 4, height: 1)
  )
  let identity = testIdentity("PipelineContractRaster", id)
  return DrawNode(
    identity: identity,
    bounds: bounds,
    commands: [
      .image(
        bounds: bounds,
        identity: identity,
        payload: .init(source: .path(source))
      )
    ]
  )
}

private final class PipelineContractSemanticSurface:
  PresentationSurface, DamageAwarePresentationSurface, SemanticHostFramePresentationSurface
{
  let surfaceSize = CellSize(width: 24, height: 6)
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  let semanticHostFrameCapabilities: SemanticHostFrameCapabilities = .standard
  private(set) var semanticFrames: [SemanticHostFrame] = []
  private(set) var rasterOnlyPresentations = 0
  private(set) var rasterDamagePresentations = 0

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func write(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> TerminalPresentationMetrics {
    rasterOnlyPresentations += 1
    return TerminalPresentationMetrics.rasterHostMetrics(for: surface, damage: nil)
  }

  @discardableResult
  func present(
    _ surface: RasterSurface,
    damage: PresentationDamage?
  ) throws -> TerminalPresentationMetrics {
    rasterDamagePresentations += 1
    return TerminalPresentationMetrics.rasterHostMetrics(for: surface, damage: damage)
  }

  @discardableResult
  func present(_ frame: SemanticHostFrame) throws -> PresentationMetrics {
    semanticFrames.append(frame)
    return TerminalPresentationMetrics.rasterHostMetrics(
      for: frame.raster,
      damage: frame.rasterDamage
    )
  }
}

private final class EmptyPipelineContractInputReader: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}

private final class EmptyPipelineContractSignalReader: SignalReading {
  func events() -> AsyncStream<String> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}

private func makePipelineContractArtifacts(
  dropEligibilityBlockers: Set<FrameDropEligibility.Blocker>
) -> FrameArtifacts {
  let identity = testIdentity("PipelineContractDrop")
  let resolved = ResolvedNode(identity: identity, kind: .root)
  let measured = MeasuredNode(
    identity: identity,
    proposal: .unspecified,
    measuredSize: .zero
  )
  let placed = PlacedNode(
    identity: identity,
    bounds: .init(origin: .zero, size: .zero)
  )
  let draw = DrawNode(identity: identity, bounds: .init(origin: .zero, size: .zero))
  let diagnostics = FrameDiagnostics(
    drop: .init(eligibilityBlockers: dropEligibilityBlockers)
  )

  return FrameArtifacts(
    resolvedTree: resolved,
    measuredTree: measured,
    placedTree: placed,
    semanticSnapshot: .init(),
    drawTree: draw,
    rasterSurface: .init(),
    presentationDamage: nil,
    commitPlan: .init(transaction: .init(), semanticSnapshot: .init()),
    diagnostics: diagnostics
  )
}

@MainActor
private final class ToolbarTitleUpdates {
  var rename: (() -> Void)?
}

private struct StatefulToolbarItem: View {
  let updates: ToolbarTitleUpdates
  @State private var renamed = false

  var body: some View {
    let _ = updates.rename = { renamed = true }
    Text("Body").toolbarItem(
      .init(
        title: renamed ? "After" : "Before", icon: nil, position: .bottom,
        isEnabled: true, action: {}))
  }
}
