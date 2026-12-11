import SwiftTUICore
import SwiftTUIViews
import Testing

@testable import SwiftTUIRuntime

@MainActor
@Suite
struct PipelineDriverParityTests {
  @Test("Sync and async renders of the same view produce equal artifacts")
  func syncAsyncParity() async {
    let proposal = ProposedSize(width: .finite(40), height: .finite(20))
    for entry in RenderDriverCharacterizationTests.matrix {
      let syncRenderer = DefaultRenderer()
      let asyncRenderer = DefaultRenderer()
      let syncArtifacts = syncRenderer.render(entry.view, proposal: proposal)
      let asyncArtifacts = await asyncRenderer.renderAsync(entry.view, proposal: proposal)
      #expect(
        syncArtifacts.rasterSurface == asyncArtifacts.rasterSurface,
        "\(entry.name): sync and async raster must match")
      #expect(
        syncArtifacts.semanticSnapshot == asyncArtifacts.semanticSnapshot,
        "\(entry.name): sync and async semantics must match")
      #expect(
        syncArtifacts.placedTree == asyncArtifacts.placedTree,
        "\(entry.name): sync and async placement must match")
    }
  }

  @Test("Async renderers place a root with safe-area insets like the synchronous renderer")
  func safeAreaRootParity() async throws {
    var environment = EnvironmentValues()
    environment.safeAreaInsets = .init(top: 1, leading: 2)
    let context = ResolveContext(
      identity: testIdentity("InsetRoot"), environmentValues: environment)
    let proposal = ProposedSize(width: 24, height: 6)
    let root = Text("inset")
    let sync = DefaultRenderer().render(root, context: context, proposal: proposal)
    let async = await DefaultRenderer().renderAsync(root, context: context, proposal: proposal)
    let outcome = await DefaultRenderer().renderAsyncCancellable(
      root, context: context, proposal: proposal,
      completedFramePolicy: .dropCompletedVisualOnly, shouldCancelQueued: { false })
    let cancellable = try #require(outcome.artifacts)
    #expect(async.placedTree == sync.placedTree)
    #expect(cancellable.placedTree == sync.placedTree)
    #expect(async.rasterSurface == sync.rasterSurface)
    #expect(cancellable.rasterSurface == sync.rasterSurface)
  }

  /// Drives one frame through the synchronous `renderPendingFramesSync` entry
  /// point and one through the asynchronous `renderPendingFramesAsync` entry
  /// point over equivalent `RunLoop`s. Both entry points delegate to the same
  /// shared per-frame body (ADR-0021); this pins that their observable
  /// committed result — the frame count and `routingSemanticSnapshot` — stays
  /// identical.
  @Test("Sync and async frame-driver entry points commit equivalent frames")
  func frameDriverEntryPointParity() async throws {
    let proposal = ProposedSize(width: .finite(40), height: .finite(20))
    for entry in RenderDriverCharacterizationTests.matrix {
      // Synchronous entry point.
      // Compare the same authored tree. Ordinary text now contributes semantic
      // identities, so different root paths describe different snapshots.
      let syncRoot = testIdentity("ParityRoot-\(entry.name)")
      let syncTerminal = ParityTestTerminalHost()
      let syncRunLoop = RunLoop<Int, AnyView>(
        rootIdentity: syncRoot,
        presentationSurface: syncTerminal,
        terminalInputReader: InjectedTerminalInputReader(),
        scheduler: FrameScheduler(),
        sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [syncRoot]),
        focusTracker: FocusTracker(invalidationIdentities: [syncRoot]),
        proposal: proposal,
        viewBuilder: ScopedMapper { _ in entry.view }
      )
      syncRunLoop.focusTracker.invalidator = syncRunLoop.scheduler
      syncRunLoop.scheduler.requestInvalidation(of: [syncRoot])
      var syncFrames = 0
      try syncRunLoop.renderPendingFramesSync(acquiredFrames: &syncFrames)

      // Asynchronous entry point.
      let asyncRoot = syncRoot
      let asyncTerminal = ParityTestTerminalHost()
      let asyncRunLoop = RunLoop<Int, AnyView>(
        rootIdentity: asyncRoot,
        presentationSurface: asyncTerminal,
        terminalInputReader: InjectedTerminalInputReader(),
        scheduler: FrameScheduler(),
        sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [asyncRoot]),
        focusTracker: FocusTracker(invalidationIdentities: [asyncRoot]),
        proposal: proposal,
        viewBuilder: ScopedMapper { _ in entry.view }
      )
      asyncRunLoop.focusTracker.invalidator = asyncRunLoop.scheduler
      asyncRunLoop.scheduler.requestInvalidation(of: [asyncRoot])
      var asyncFrames = 0
      try await asyncRunLoop.renderPendingFramesAsync(acquiredFrames: &asyncFrames)

      #expect(
        syncFrames == asyncFrames,
        "\(entry.name): sync and async entry points must commit the same frame count")
      #expect(
        syncRunLoop.routingSemanticSnapshot == asyncRunLoop.routingSemanticSnapshot,
        "\(entry.name): sync and async entry points must commit the same semantic snapshot")
    }
  }
}

/// Minimal raster-only presentation surface for driving the frame-driver
/// entry points in parity tests.
private final class ParityTestTerminalHost: PresentationSurface, DamageAwarePresentationSurface {
  let surfaceSize = CellSize(width: 40, height: 20)
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  var graphicsCapabilities: TerminalGraphicsCapabilities { .init() }
  var theme: Theme? { nil }
  private(set) var presentedSurfaces: [RasterSurface] = []

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func write(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> TerminalPresentationMetrics {
    presentedSurfaces.append(surface)
    return TerminalPresentationMetrics(
      bytesWritten: 0,
      linesTouched: surface.lines.count,
      cellsChanged: 0
    )
  }

  @discardableResult
  func present(
    _ surface: RasterSurface,
    damage _: PresentationDamage?
  ) throws -> TerminalPresentationMetrics {
    try present(surface)
  }
}
