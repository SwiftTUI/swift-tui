import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite
struct LayoutAndRenderingPipelineTests {
  @Test("vertical stack measures and places children top-down with spacing")
  func verticalStackMeasuresAndPlacesChildren() {
    let root = VStack(alignment: .leading, spacing: 1) {
      Text("Hello")
      Text("Yo")
    }
    let resolved = root.resolve(in: .init(identity: testIdentity("Root")))
    let layoutEngine = LayoutEngine()
    let measured = layoutEngine.measure(resolved)
    let placed = layoutEngine.place(resolved, measured: measured)

    #expect(measured.measuredSize == .init(width: 5, height: 3))
    #expect(placed.children.count == 2)
    #expect(placed.children[0].bounds.origin == .init(x: 0, y: 0))
    #expect(placed.children[0].bounds.size == .init(width: 5, height: 1))
    #expect(placed.children[1].bounds.origin == .init(x: 0, y: 2))
    #expect(placed.children[1].bounds.size == .init(width: 2, height: 1))
  }

  @Test("horizontal stack measures and places children left-to-right with spacing")
  func horizontalStackMeasuresAndPlacesChildren() {
    let root = HStack(spacing: 2) {
      Text("One")
      Text("Two")
    }
    let resolved = root.resolve(in: .init(identity: testIdentity("Root")))
    let layoutEngine = LayoutEngine()
    let measured = layoutEngine.measure(resolved)
    let placed = layoutEngine.place(resolved, measured: measured)

    #expect(measured.measuredSize == .init(width: 8, height: 1))
    #expect(placed.children[0].bounds.origin == .init(x: 0, y: 0))
    #expect(placed.children[1].bounds.origin == .init(x: 5, y: 0))
  }

  @Test("Spacer minLength contributes only on its enclosing stack axis")
  func spacerMinimumIsStackAxisOnly() throws {
    let horizontal = DefaultRenderer().render(
      HStack(spacing: 0) {
        Spacer(minLength: 5)
      },
      context: .init(identity: testIdentity("HorizontalSpacer")),
      proposal: .init(width: 10, height: 8)
    )
    let vertical = DefaultRenderer().render(
      VStack(spacing: 0) {
        Spacer(minLength: 5)
      },
      context: .init(identity: testIdentity("VerticalSpacer")),
      proposal: .init(width: 10, height: 8)
    )

    let horizontalSpacer = try #require(horizontal.measuredTree.childMeasurements.first)
    let verticalSpacer = try #require(vertical.measuredTree.childMeasurements.first)
    #expect(horizontal.measuredTree.measuredSize == .init(width: 10, height: 0))
    #expect(horizontalSpacer.measuredSize == .init(width: 10, height: 0))
    #expect(vertical.measuredTree.measuredSize == .init(width: 0, height: 8))
    #expect(verticalSpacer.measuredSize == .init(width: 0, height: 8))
  }

  @Test("default renderer builds geometry, semantics, draw tree, raster output, and commit effects")
  func defaultRendererBuildsEndToEndArtifacts() {
    let root = VStack(alignment: .leading, spacing: 1) {
      Text("Hello")
      Text("Tap").focusable()
    }

    let artifacts = DefaultRenderer().render(
      root,
      context: .init(identity: testIdentity("Root"))
    )

    #expect(artifacts.measuredTree.measuredSize == .init(width: 5, height: 3))
    #expect(artifacts.placedTree.children[1].identity == testIdentity("Root", "VStack[1]"))
    #expect(artifacts.semanticSnapshot.focusRegions.count == 1)
    #expect(artifacts.semanticSnapshot.interactionRegions.count == 1)
    // Key (not exact) matches: pipeline-minted routes carry the producing
    // node's `ownerNodeID`; the test addresses them by identity + kind.
    #expect(
      artifacts.semanticSnapshot.interactionRegions[0].routeID.key
        == testRoute("Root", "VStack[1]").key)
    #expect(artifacts.drawTree.children.count == 2)
    #expect(artifacts.rasterSurface.lines == ["Hello", "", "Tap"])
    #expect(artifacts.commitEffects.handlerInstallations.count == 1)
    #expect(
      artifacts.commitEffects.handlerInstallations.first?.handlerID.key
        == testRoute("Root", "VStack[1]").key)
  }

  @Test("overlay layout places children at the same origin and raster keeps last draw visible")
  func overlayLayoutPlacesChildrenAtSameOrigin() {
    let root = ZStack(alignment: .topLeading) {
      Text("Base")
      Text("Top")
    }

    let artifacts = DefaultRenderer().render(
      root,
      context: .init(identity: testIdentity("Overlay"))
    )

    #expect(artifacts.placedTree.children[0].bounds.origin == .zero)
    #expect(artifacts.placedTree.children[1].bounds.origin == .zero)
    #expect(artifacts.rasterSurface.lines.first == "Tope")
  }

  @Test("Spacer inside ZStack is layout-neutral while greedy children stretch")
  func zStackSpacerIsLayoutNeutralWhileGreedyChildrenStretch() throws {
    let spacerSurface = DefaultRenderer().render(
      zStackSizingProbe {
        Spacer()
        Text("[X]")
      },
      context: .init(identity: testIdentity("ZStackSpacerProbe")),
      proposal: .init(width: 80, height: 10)
    ).rasterSurface
    let greedySurface = DefaultRenderer().render(
      zStackSizingProbe {
        Rectangle().fill(Color.blue)
        Text("[X]")
      },
      context: .init(identity: testIdentity("ZStackGreedyProbe")),
      proposal: .init(width: 80, height: 10)
    ).rasterSurface

    let spacerWidth = try #require(firstPaintedRowWidth(in: spacerSurface))
    let greedyWidth = try #require(firstPaintedRowWidth(in: greedySurface))
    let spacerTextRow = try #require(spacerSurface.lines.firstIndex { $0.contains("[X]") })
    let greedyTextRow = try #require(greedySurface.lines.firstIndex { $0.contains("[X]") })

    #expect(spacerWidth <= 10)
    #expect(greedyWidth > spacerWidth + 20)
    #expect(spacerTextRow == greedyTextRow)
  }

  @Test("clipped interaction regions are reduced to the visible clip bounds")
  func clippedInteractionRegionsRespectVisibleBounds() throws {
    let artifacts = DefaultRenderer().render(
      Text("ABCDEFG")
        .semanticMetadata(.init(isFocusable: true, participatesInPointerHitTesting: true))
        .frame(width: 3, height: 1, alignment: .leading)
        .clipped(),
      context: .init(identity: testIdentity("Root"))
    )

    let region = try #require(artifacts.semanticSnapshot.interactionRegions.first)
    #expect(region.rect == .init(origin: .zero, size: .init(width: 3, height: 1)))
  }

  @Test("offset moves clipped focus and interaction regions")
  func offsetTranslatesClippedSemanticRegions() throws {
    let artifacts = DefaultRenderer().render(
      Text("Tap")
        .semanticMetadata(.init(isFocusable: true, participatesInPointerHitTesting: true))
        .frame(width: 3, height: 1, alignment: .leading)
        .clipped()
        .offset(x: 2, y: 1)
        .frame(width: 6, height: 3, alignment: .topLeading),
      context: .init(identity: testIdentity("Root"))
    )

    let interactionRegion = try #require(artifacts.semanticSnapshot.interactionRegions.first)
    let focusRegion = try #require(artifacts.semanticSnapshot.focusRegions.first)

    #expect(
      interactionRegion.rect == .init(origin: .init(x: 2, y: 1), size: .init(width: 3, height: 1)))
    #expect(focusRegion.rect == .init(origin: .init(x: 2, y: 1), size: .init(width: 3, height: 1)))
  }

  @Test("render registers lifecycle work in the commit effects without executing it during resolve")
  func renderRegistersLifecycleWorkWithoutExecutingItDuringResolve() async throws {
    final class CounterBox: Sendable {
      private struct State: Sendable {
        var appearCount = 0
        var disappearCount = 0
        var taskCount = 0
      }

      private let state = LockedBox(State())

      var appearCount: Int {
        get { state.value.appearCount }
        set { state.withLock { $0.appearCount = newValue } }
      }

      var disappearCount: Int {
        get { state.value.disappearCount }
        set { state.withLock { $0.disappearCount = newValue } }
      }

      var taskCount: Int {
        get { state.value.taskCount }
        set { state.withLock { $0.taskCount = newValue } }
      }
    }

    let counters = CounterBox()
    let lifecycleRegistry = LifecycleRegistry()
    let taskRegistry = TaskRegistry()

    let artifacts = DefaultRenderer().render(
      Text("Load")
        .onAppear { counters.appearCount += 1 }
        .onDisappear { counters.disappearCount += 1 }
        .task(priority: .userInitiated) { counters.taskCount += 1 },
      context: .init(
        identity: testIdentity("Root"),
        draftLifecycleRegistry: lifecycleRegistry,
        draftTaskRegistry: taskRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(counters.appearCount == 0)
    #expect(counters.disappearCount == 0)
    #expect(counters.taskCount == 0)
    #expect(
      artifacts.commitEffects.lifecycle.map(\.identity) == [
        testIdentity("Root"),
        testIdentity("Root"),
      ])
    let taskRegistration = try #require(taskRegistry.registration(for: testIdentity("Root")))
    #expect(
      artifacts.commitEffects.lifecycle.map(\.operation.displayLabels) == [
        .appear(handlerIDs: ["Root#appear[0]"]),
        .taskStart(taskRegistration.descriptor.labelOnly),
      ]
    )
    #expect(
      artifacts.commitEffects.lifecycle.last?.operation
        == .taskStart(taskRegistration.descriptor))
    #expect(artifacts.commitEffects.lifecycle.map { $0.viewNodeID != nil } == [false, true])
    #expect(lifecycleRegistry.appearHandler(for: "Root#appear[0]") != nil)
    #expect(lifecycleRegistry.disappearHandler(for: "Root#disappear[0]") != nil)

    #expect(taskRegistration.descriptor.owner == testIdentity("Root"))
    #expect(taskRegistration.descriptor.priority == .userInitiated)

    await MainActor.run {
      lifecycleRegistry.appearHandler(for: "Root#appear[0]")?()
      lifecycleRegistry.disappearHandler(for: "Root#disappear[0]")?()
    }
    await taskRegistration.run()

    #expect(counters.appearCount == 1)
    #expect(counters.disappearCount == 1)
    #expect(counters.taskCount == 1)
  }

  @Test("lifecycle coordinator replays change handlers from committed frames")
  func lifecycleCoordinatorReplaysChangeHandlers() {
    final class CounterBox {
      var changeCount = 0
    }

    let counters = CounterBox()
    let lifecycleRegistry = LifecycleRegistry()
    let changeHandlerID = lifecycleRegistry.registerChange(
      identity: testIdentity("Root"),
      ordinal: 0
    ) {
      counters.changeCount += 1
    }

    LifecycleCoordinator().applyCommittedFrame(
      plan: .init(
        lifecycle: [
          .init(
            identity: testIdentity("Root"),
            operation: .change(handlerIDs: [changeHandlerID])
          )
        ]
      ),
      currentLifecycleRegistry: lifecycleRegistry,
      currentTaskRegistry: TaskRegistry()
    )

    #expect(counters.changeCount == 1)
  }
}

@MainActor
@ViewBuilder
private func zStackSizingProbe<Content: View>(
  @ViewBuilder content: () -> Content
) -> some View {
  VStack(alignment: .leading, spacing: 0) {
    ZStack(alignment: .topLeading) {
      content()
    }
    // The painted ring is this probe's only evidence of the ZStack's
    // allocation, so the border must be layout-bearing. The default
    // placement is `.inset`, which paints into the content's own cells.
    .border(.separator, placement: .outset)
  }
  .padding(1)
}

private func firstPaintedRowWidth(
  in surface: RasterSurface
) -> Int? {
  for row in surface.cells {
    guard let first = row.firstIndex(where: isPaintedCell),
      let last = row.lastIndex(where: isPaintedCell)
    else {
      continue
    }
    return last - first + 1
  }
  return nil
}

private func isPaintedCell(
  _ cell: RasterCell
) -> Bool {
  cell.character != " " || cell.style != nil
}

extension LifecycleCommitOperation {
  /// The operation with each handler ID and each task replaced by its label, so
  /// that a rendering test can write the expected value. The registry tests
  /// exercise owner identity, and `TaskLifecycleDiffTests` the equality of tasks.
  var displayLabels: Self {
    switch self {
    case .appear(let ids): .appear(handlerIDs: ids.map { .legacy($0.description) })
    case .disappear(let ids): .disappear(handlerIDs: ids.map { .legacy($0.description) })
    case .change(let ids): .change(handlerIDs: ids.map { .legacy($0.description) })
    case .taskStart(let task): .taskStart(task.labelOnly)
    case .taskCancel(let task): .taskCancel(task.labelOnly)
    case .taskTransfer(let source, let task):
      .taskTransfer(from: source, descriptor: task.labelOnly)
    }
  }
}

extension TaskDescriptor {
  /// A descriptor whose key is the label of this one.
  var labelOnly: Self { Self(id: displayLabel, priority: priority) }
}
