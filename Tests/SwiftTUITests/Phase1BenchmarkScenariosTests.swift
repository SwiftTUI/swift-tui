import Foundation
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

@MainActor
@Suite
struct Phase1BenchmarkScenariosTests {
  @Test("idle rerender reuses all layout work and writes nothing on the second frame")
  @MainActor
  func idleRerenderScenario() throws {
    let harness = BenchmarkHarness()

    let first = try harness.render(
      IdleBenchmarkView(),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )
    let second = try harness.render(
      IdleBenchmarkView(),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )

    #expect(first.presentation.strategy == .fullRepaint)
    #expect(second.presentation.strategy == .incremental)
    #expect(first.presentation.cellsChanged > 0)
    #expect(second.presentation.bytesWritten == 0)
    #expect(second.presentation.linesTouched == 0)
    #expect(second.presentation.cellsChanged == 0)
    #expect(second.diagnostics.work.measuredNodesComputed == 0)
    #expect(second.diagnostics.work.placedNodesComputed == 0)
    #expect(second.diagnostics.work.measuredNodesReused == second.diagnostics.counts.measuredNodes)
    #expect(second.diagnostics.work.placedNodesReused == second.diagnostics.counts.placedNodes)
  }

  @Test("toolbar strip rerender reuses resolved strip work without changing output")
  @MainActor
  func toolbarStripRerenderScenario() throws {
    let harness = BenchmarkHarness()

    let first = try harness.render(
      ToolbarStripBenchmarkView(),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )
    let second = try harness.render(
      ToolbarStripBenchmarkView(),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )

    #expect(first.presentation.strategy == .fullRepaint)
    #expect(second.presentation.strategy == .incremental)
    #expect(second.presentation.bytesWritten == 0)
    #expect(second.presentation.linesTouched == 0)
    #expect(second.presentation.cellsChanged == 0)
    #expect(second.diagnostics.work.resolvedNodesReused > 0)
    #expect(
      second.diagnostics.work.resolvedNodesComputed < first.diagnostics.work.resolvedNodesComputed)
  }

  @Test("late-bubbled toolbar strip reuse reduces resolved work without changing output")
  @MainActor
  func lateBubbledToolbarPerfABScenario() throws {
    let optimizedHarness = BenchmarkHarness()
    let suppressedHarness = BenchmarkHarness()

    _ = try optimizedHarness.render(
      LateBubbledToolbarBenchmarkView(),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )
    optimizedHarness.forceRootEvaluation()
    let optimizedSecond = try optimizedHarness.render(
      LateBubbledToolbarBenchmarkView(),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )

    _ = try suppressedHarness.render(
      LateBubbledToolbarBenchmarkView(),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )
    suppressedHarness.forceRootEvaluation()
    suppressedHarness.suppressRetainedReuseForNextFrame(
      at: Phase1BenchmarkIdentity.toolbarStrip
    )
    let suppressedSecond = try suppressedHarness.render(
      LateBubbledToolbarBenchmarkView(),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )

    #expect(optimizedSecond.presentation == suppressedSecond.presentation)
    #expect(optimizedSecond.presentation.strategy == .incremental)
    #expect(optimizedSecond.presentation.bytesWritten == 0)
    #expect(optimizedSecond.presentation.linesTouched == 0)
    #expect(optimizedSecond.presentation.cellsChanged == 0)
    #expect(
      optimizedSecond.diagnostics.work.resolvedNodesComputed
        < suppressedSecond.diagnostics.work.resolvedNodesComputed)
    #expect(
      optimizedSecond.diagnostics.work.resolvedNodesReused
        > suppressedSecond.diagnostics.work.resolvedNodesReused)
    #expect(
      optimizedSecond.diagnostics.work.layoutDependentRealizations
        == suppressedSecond.diagnostics.work.layoutDependentRealizations)
    #expect(
      optimizedSecond.diagnostics.counts.resolvedNodes
        == suppressedSecond.diagnostics.counts.resolvedNodes)
  }

  @Test("focused button press only recomputes the changing counter row")
  @MainActor
  func focusedButtonPressScenario() throws {
    let harness = BenchmarkHarness()
    let counter = CounterBox()

    let first = try harness.render(
      FocusedButtonPressView(counter: counter),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.incrementButton
      )
    )

    counter.count = 1

    let second = try harness.render(
      FocusedButtonPressView(counter: counter),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.incrementButton
      )
    )

    #expect(first.presentation.strategy == .fullRepaint)
    #expect(second.presentation.strategy == .incremental)
    #expect(second.presentation.bytesWritten < first.presentation.bytesWritten)
    #expect(second.presentation.linesTouched < first.presentation.linesTouched)
    #expect(second.presentation.cellsChanged < first.presentation.cellsChanged)
    #expect(
      second.diagnostics.work.measuredNodesComputed < first.diagnostics.work.measuredNodesComputed)
    #expect(
      second.diagnostics.work.placedNodesComputed < first.diagnostics.work.placedNodesComputed)
    #expect(second.diagnostics.work.measuredNodesReused > 0)
    #expect(second.diagnostics.work.placedNodesReused > 0)
  }

  @Test("single-character text input produces a narrow incremental update")
  @MainActor
  func singleCharacterTextInputScenario() throws {
    let harness = BenchmarkHarness()
    let text = TextBox()

    let first = try harness.render(
      TextInputBenchmarkView(text: text),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.inputField
      )
    )

    text.value = "A"

    let second = try harness.render(
      TextInputBenchmarkView(text: text),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.inputField
      )
    )

    #expect(first.presentation.strategy == .fullRepaint)
    #expect(second.presentation.strategy == .incremental)
    #expect(second.presentation.bytesWritten < first.presentation.bytesWritten)
    #expect(second.presentation.linesTouched < first.presentation.linesTouched)
    #expect(second.presentation.cellsChanged < first.presentation.cellsChanged)
    #expect(
      second.diagnostics.work.measuredNodesComputed < first.diagnostics.work.measuredNodesComputed)
    #expect(
      second.diagnostics.work.placedNodesComputed < first.diagnostics.work.placedNodesComputed)
    #expect(second.diagnostics.work.measuredNodesReused > 0)
    #expect(second.diagnostics.work.placedNodesReused > 0)
  }

  @Test("single-cell row edit preserves a one-line one-cell incremental update")
  @MainActor
  func singleCellRowEditScenario() throws {
    let harness = BenchmarkHarness()
    let row = TextBox()

    row.value = "same"
    let first = try harness.render(
      SingleRowEditBenchmarkView(text: row),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )

    row.value = "sXme"
    let second = try harness.render(
      SingleRowEditBenchmarkView(text: row),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )

    #expect(first.presentation.strategy == .fullRepaint)
    #expect(second.presentation.strategy == .incremental)
    #expect(second.presentation.linesTouched == 1)
    #expect(second.presentation.cellsChanged == 1)
    #expect(second.presentation.bytesWritten > 0)
    #expect(second.presentation.bytesWritten < first.presentation.bytesWritten)
    #expect(second.presentation.graphicsReplayScope == .none)
    #expect(second.presentation.editOperationLowering == .none)
    #expect(second.presentation.editOperationCount == 0)
  }

  @Test(
    "single-step scroll movement reuses measurement work and translates eager placement incrementally"
  )
  @MainActor
  func singleStepScrollMovementScenario() throws {
    let harness = BenchmarkHarness()
    let position = ScrollBox()

    let first = try harness.render(
      ScrollBenchmarkView(position: position),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )

    position.position.scrollBy(y: 1)

    let second = try harness.render(
      ScrollBenchmarkView(position: position),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )

    #expect(first.presentation.strategy == .fullRepaint)
    #expect(second.presentation.strategy == .incremental)
    #expect(second.presentation.bytesWritten > 0)
    #expect(second.presentation.bytesWritten < first.presentation.bytesWritten)
    #expect(second.diagnostics.work.measuredNodesComputed == 0)
    #expect(
      second.diagnostics.work.placedNodesComputed < first.diagnostics.work.placedNodesComputed)
    #expect(second.diagnostics.work.measuredNodesReused > 0)
    #expect(second.diagnostics.work.placedNodesReused > 0)
  }

  @Test("lazy scroll movement reduces placement work on viewport shifts")
  @MainActor
  func lazyScrollMovementScenario() throws {
    let eagerHarness = BenchmarkHarness()
    let lazyHarness = BenchmarkHarness()
    let eagerPosition = ScrollBox()
    let lazyPosition = ScrollBox()

    _ = try eagerHarness.render(
      ScrollBenchmarkView(position: eagerPosition),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )
    _ = try lazyHarness.render(
      LazyScrollBenchmarkView(position: lazyPosition),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )

    eagerPosition.position.scrollBy(y: 1)
    lazyPosition.position.scrollBy(y: 1)

    let eagerSecond = try eagerHarness.render(
      ScrollBenchmarkView(position: eagerPosition),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )
    let lazySecond = try lazyHarness.render(
      LazyScrollBenchmarkView(position: lazyPosition),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )

    #expect(eagerSecond.presentation.strategy == .incremental)
    #expect(lazySecond.presentation.strategy == .incremental)
    // The data set exceeds the viewport plus overscan; remeasuring that band
    // must remain cheaper than walking every row.
    #expect(lazySecond.diagnostics.work.measuredNodesComputed < 16)
    #expect(lazySecond.diagnostics.work.measuredNodesReused > 0)
    #expect(lazySecond.diagnostics.counts.placedNodes < eagerSecond.diagnostics.counts.placedNodes)
    #expect(lazySecond.presentation.bytesWritten <= eagerSecond.presentation.bytesWritten)
  }

  @Test("static and ForEach lazy scroll movement share bounded window products")
  @MainActor
  func lazyForEachScrollMovementScenario() throws {
    let stableHarness = BenchmarkHarness()
    let lazyHarness = BenchmarkHarness()
    let stablePosition = ScrollBox()
    let lazyPosition = ScrollBox()

    _ = try stableHarness.render(
      LazyScrollBenchmarkView(position: stablePosition),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )
    _ = try lazyHarness.render(
      LazyForEachScrollBenchmarkView(position: lazyPosition),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )

    stablePosition.position.scrollBy(y: 1)
    lazyPosition.position.scrollBy(y: 1)

    let stableSecond = try stableHarness.render(
      LazyScrollBenchmarkView(position: stablePosition),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )
    let lazySecond = try lazyHarness.render(
      LazyForEachScrollBenchmarkView(position: lazyPosition),
      context: benchmarkContext(
        focusedIdentity: Phase1BenchmarkIdentity.scrollRegion
      )
    )

    #expect(lazySecond.presentation.strategy == .incremental)
    #expect(
      lazySecond.diagnostics.counts.resolvedNodes == stableSecond.diagnostics.counts.resolvedNodes)
    #expect(
      lazySecond.diagnostics.counts.measuredNodes == stableSecond.diagnostics.counts.measuredNodes)
    #expect(lazySecond.diagnostics.counts.resolvedNodes < 8)
    #expect(lazySecond.diagnostics.counts.measuredNodes < 8)
  }

  @Test("trailing tail shrink lowers through erase-to-end-of-line without widening the damage")
  @MainActor
  func trailingTailShrinkScenario() throws {
    let harness = BenchmarkHarness()
    let row = TextBox()

    row.value = "alphabet"
    let first = try harness.render(
      FixedWidthSingleRowEditBenchmarkView(
        text: row,
        width: 8
      ),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )

    row.value = "alph"
    let second = try harness.render(
      FixedWidthSingleRowEditBenchmarkView(
        text: row,
        width: 8
      ),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )

    #expect(first.presentation.strategy == .fullRepaint)
    #expect(second.presentation.strategy == .incremental)
    #expect(second.presentation.linesTouched == 1)
    #expect(second.presentation.cellsChanged == 4)
    #expect(second.presentation.bytesWritten > 0)
    #expect(second.presentation.bytesWritten < first.presentation.bytesWritten)
    #expect(second.presentation.graphicsReplayScope == .none)
    #expect(second.presentation.editOperationLowering == .eraseToEndOfLine)
    #expect(second.presentation.editOperationCount == 1)
  }

  @Test("large static tree exposes tail phase timings for off-main characterization")
  @MainActor
  func largeStaticTreePhaseTimingScenario() throws {
    let harness = BenchmarkHarness()

    let frame = try harness.render(
      LargeStaticTreeBenchmarkView(rowCount: 160),
      context: .init(identity: Phase1BenchmarkIdentity.root)
    )
    let timings = try #require(frame.diagnostics.timing.phaseTimings)

    #expect(frame.presentation.strategy == .fullRepaint)
    #expect(frame.diagnostics.counts.resolvedNodes > 160)
    #expect(frame.diagnostics.counts.measuredNodes > 160)
    #expect(frame.diagnostics.counts.placedNodes > 160)
    #expect(frame.diagnostics.counts.drawNodes > 160)
    #expect(timings.total >= timings.resolve)
    #expect(timings.total >= timings.measure)
    #expect(timings.total >= timings.place)
    #expect(timings.total >= timings.semantics)
    #expect(timings.total >= timings.draw)
    #expect(timings.total >= timings.raster)
    #expect(timings.total >= timings.commit)
  }
}

private struct BenchmarkFrame {
  let diagnostics: FrameDiagnostics
  let presentation: TerminalPresentationMetrics
}

@MainActor
private final class BenchmarkHarness {
  private let renderer = DefaultRenderer(
    layoutEngine: .init(cache: MeasurementCache())
  )
  private let host = POSIXTerminalHost(
    inputFileDescriptor: 0,
    outputFileDescriptor: 1,
    fallbackSize: .init(width: 80, height: 24),
    controller: BenchmarkPresentationController(),
    capabilityProfile: .previewUnicode
  )

  func render<V: View>(
    _ view: V,
    context: ResolveContext
  ) throws -> BenchmarkFrame {
    let artifacts = renderer.render(view, context: context)
    let presentation = try host.present(
      artifacts.rasterSurface,
      damage: artifacts.presentationDamage
    )
    try host.drainPendingPresentation()
    return BenchmarkFrame(
      diagnostics: artifacts.diagnostics,
      presentation: presentation
    )
  }

  func forceRootEvaluation() {
    renderer.forceRootEvaluation(reason: .unattributed)
  }

  func suppressRetainedReuseForNextFrame(at identity: Identity) {
    renderer.suppressRetainedReuseForNextFrame(.init(identities: [identity]))
  }
}

private final class BenchmarkPresentationController: TerminalControlling {
  func isATTY(_: Int32) -> Bool {
    true
  }

  func enterRawMode(input _: Int32, output _: Int32) throws -> TerminalModeSnapshot {
    TerminalModeSnapshot()
  }

  func restore(_: TerminalModeSnapshot, input _: Int32, output _: Int32) throws {}

  func windowSize(of _: Int32) throws -> CellSize {
    .init(width: 80, height: 24)
  }

  func write(_: String, to _: Int32) throws {}

  func read(
    from _: Int32,
    maxBytes _: Int,
    timeoutMilliseconds _: Int
  ) throws -> [UInt8] {
    []
  }
}

private final class CounterBox: Sendable {
  private let countStorage = LockedBox(0)

  var count: Int {
    get { countStorage.value }
    set { countStorage.value = newValue }
  }
}

private final class TextBox: Sendable {
  private let valueStorage = LockedBox("")

  var value: String {
    get { valueStorage.value }
    set { valueStorage.value = newValue }
  }
}

private final class ScrollBox: Sendable {
  private let positionStorage = LockedBox(ScrollCellOffset.zero)

  var position: ScrollCellOffset {
    get { positionStorage.value }
    set { positionStorage.value = newValue }
  }
}

private enum Phase1BenchmarkIdentity {
  static let root = testIdentity("Phase1Benchmark", "root")
  static let toolbarStrip =
    root
    .child(.named("content"))
    .child(.named("toolbar-strip"))
  static let incrementButton = testIdentity("Phase1Benchmark", "button")
  static let inputField = testIdentity("Phase1Benchmark", "input")
  static let scrollRegion = testIdentity("Phase1Benchmark", "scroll")
}

private struct IdleBenchmarkView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text("Phase 1")
      Text("Idle rerender")
    }
  }
}

private struct ToolbarStripBenchmarkView: View {
  var body: some View {
    Panel(id: "toolbar-benchmark") {
      Text("Toolbar benchmark body")
        .toolbarItem(
          .init(title: "Save", position: .top, isEnabled: true, action: {})
        )
        .toolbarItem(
          .init(title: "Reset", position: .top, isEnabled: true, action: {})
        )
    }
    .toolbar().toolbarStyle(DefaultTopToolbarStyle())
    .frame(width: 40, height: 6)
  }
}

private struct LateBubbledToolbarBenchmarkView: View {
  var body: some View {
    Panel(id: "late-toolbar-benchmark") {
      GeometryReader { proxy in
        VStack(alignment: .leading, spacing: 0) {
          Text("Late toolbar benchmark")
          Text("Body \(proxy.size.width)x\(proxy.size.height)")
        }
        .toolbarItem(
          .init(
            title: "Size \(proxy.size.width)x\(proxy.size.height)",
            position: .bottom,
            isEnabled: true,
            action: {}
          )
        )
        .toolbarItem(
          .init(title: "Reset", position: .bottom, isEnabled: true, action: {})
        )
      }
    }
    .toolbar().toolbarStyle(DefaultBottomToolbarStyle())
    .frame(width: 44, height: 8)
  }
}

private struct FocusedButtonPressView: View {
  let counter: CounterBox

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text("Phase 1")
      Text("Count: \(counter.count)")
      Button("Increment") {
        counter.count += 1
      }
      .id(Phase1BenchmarkIdentity.incrementButton)
    }
  }
}

private struct TextInputBenchmarkView: View {
  let text: TextBox

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text("Phase 1")
      TextField(
        "Name",
        text: Binding(
          get: { text.value },
          set: { text.value = $0 }
        )
      )
      .id(Phase1BenchmarkIdentity.inputField)
      Text("Echo: \(text.value)")
    }
  }
}

private struct SingleRowEditBenchmarkView: View {
  let text: TextBox

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(text.value)
    }
  }
}

private struct FixedWidthSingleRowEditBenchmarkView: View {
  let text: TextBox
  let width: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(text.value)
        .frame(width: width, alignment: .leading)
    }
  }
}

private struct ScrollBenchmarkView: View {
  let position: ScrollBox

  var body: some View {
    ScrollView(
      .vertical,
      position: Binding(
        get: { position.position },
        set: { position.position = $0 }
      )
    ) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Row 0")
        Text("Row 1")
        Text("Row 2")
        Text("Row 3")
        Text("Row 4")
        Text("Row 5")
        Text("Row 6")
        Text("Row 7")
        Text("Row 8")
        Text("Row 9")
        Text("Row 10")
        Text("Row 11")
        Text("Row 12")
        Text("Row 13")
        Text("Row 14")
        Text("Row 15")
      }
    }
    .id(Phase1BenchmarkIdentity.scrollRegion)
    .frame(width: 12, height: 3, alignment: .topLeading)
  }
}

private struct LazyScrollBenchmarkView: View {
  let position: ScrollBox

  var body: some View {
    ScrollView(
      .vertical,
      position: Binding(
        get: { position.position },
        set: { position.position = $0 }
      )
    ) {
      LazyVStack(alignment: .leading, spacing: 0) {
        Text("Row 0")
        Text("Row 1")
        Text("Row 2")
        Text("Row 3")
        Text("Row 4")
        Text("Row 5")
        Text("Row 6")
        Text("Row 7")
        Text("Row 8")
        Text("Row 9")
        Text("Row 10")
        Text("Row 11")
        Text("Row 12")
        Text("Row 13")
        Text("Row 14")
        Text("Row 15")
      }
    }
    .id(Phase1BenchmarkIdentity.scrollRegion)
    .frame(width: 12, height: 3, alignment: .topLeading)
  }
}

private struct LazyForEachScrollBenchmarkView: View {
  let position: ScrollBox

  var body: some View {
    ScrollView(
      .vertical,
      position: Binding(
        get: { position.position },
        set: { position.position = $0 }
      )
    ) {
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(0..<16) { index in
          Text("Row \(index)")
        }
      }
    }
    .id(Phase1BenchmarkIdentity.scrollRegion)
    .frame(width: 12, height: 3, alignment: .topLeading)
  }
}

private struct LargeStaticTreeBenchmarkView: View {
  let rowCount: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(0..<rowCount) { index in
        HStack(spacing: 1) {
          Text("Row \(index)")
            .frame(width: 10, alignment: .leading)
          Text("value \(index * 17)")
            .foregroundStyle(.muted)
          Text(index.isMultiple(of: 3) ? "alpha" : "beta")
            .foregroundStyle(.muted)
        }
      }
    }
  }
}

private func benchmarkContext(
  focusedIdentity: Identity?
) -> ResolveContext {
  var environmentValues = EnvironmentValues()
  environmentValues.focusedIdentity = focusedIdentity
  return .init(
    identity: Phase1BenchmarkIdentity.root,
    environmentValues: environmentValues
  )
}
