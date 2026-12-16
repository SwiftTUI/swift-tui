@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite("Renderer ownership lifetime")
struct RendererOwnershipLifetimeTests {
  @Test("a detached author keeps its ID when rebased onto a graph-backed storage owner")
  func detachedAuthorAndStorageOwner() throws {
    let author = SwiftTUICore.ViewNode(identity: testIdentity("DetachedAuthor"))
    let original = StateOwnerScope(
      viewIdentity: author.identity, focusedValues: .init(), viewNode: author)
    #expect(original.stateOwnerHandle == nil)
    let graph = ViewGraph()
    graph.beginFrame()
    let host = graph.prepareDynamicPropertyUpdate(identity: testIdentity("RegisteredHost"))
    let scope = rebasedStateOwnerScope(original, viewNode: host)
    let handle = try #require(scope.stateOwnerHandle)
    #expect(scope.authoringNodeID == author.viewNodeID)
    #expect(handle.ownerNodeID == host.viewNodeID)
    #expect(scope.authoringNodeID != handle.ownerNodeID)
    #expect(scope.stateGraphScope == handle.graphScope)
    let restored = try #require(CapturedStateOwnerScopeSnapshot(scope)).stateOwnerScope
    #expect(restored.authoringNodeID == author.viewNodeID)
    #expect(restored.stateOwnerHandle == handle)
    #expect(restored.stateGraphScope == handle.graphScope)
    let stored = Mirror(reflecting: scope).children.compactMap(\.label)
    #expect(!stored.contains("stateGraphScope"))
  }

  @Test("borrowed context references retain independent value-copy semantics")
  func borrowedContextCopiesRemainIndependent() {
    let firstGraph = ViewGraph()
    let secondGraph = ViewGraph()
    var first = ResolveContext()
    first.viewGraph = firstGraph
    var second = first
    second.viewGraph = secondGraph
    #expect(first.viewGraph === firstGraph)
    #expect(second.viewGraph === secondGraph)
    second.viewGraph = nil
    #expect(first.viewGraph === firstGraph)

    let firstOwner = SwiftTUICore.ViewNode(identity: testIdentity("FirstOwner"))
    let secondOwner = SwiftTUICore.ViewNode(identity: testIdentity("SecondOwner"))
    let firstScope = StateOwnerScope(
      viewIdentity: firstOwner.identity, focusedValues: .init(), viewNode: firstOwner
    )
    var secondScope = firstScope
    secondScope.viewNode = secondOwner
    #expect(firstScope.viewNode === firstOwner)
    #expect(secondScope.viewNode === secondOwner)
  }

  @Test("retained parent and child contexts do not retain their borrowed graph")
  func retainedContextCopiesReleaseGraph() {
    let probe = RendererOwnershipProbe()
    let (parent, child) = makeBorrowedContextCopies(probe)
    #expect(probe.graph == nil)
    #expect(parent.viewGraph == nil)
    #expect(child.viewGraph == nil)
  }

  @Test("a graph releases after direct resolution without renderer frame state")
  func resolvedGraphIsReleased() {
    let probe = RendererOwnershipProbe()
    resolvePlainText(probe)
    #expect(probe.graph == nil)
  }

  @Test("releasing a renderer releases its graph after a plain text render")
  func plainRendererReleasesGraph() {
    let probe = RendererOwnershipProbe()
    renderPlainText(probe)
    #expect(probe.graph == nil)
  }

  @Test("retiring a sheet releases its body owner when the renderer is released")
  func retiredSheetBodyIsReleased() {
    let probe = RendererOwnershipProbe()
    renderAndRemoveSheet(probe)
    #expect(probe.owner == nil)
    #expect(probe.graph == nil)
  }

  /// A renderer is one set of frame state. Two holders of it render into the
  /// same graph, number their passes from the same sequence, and read the
  /// same counters.
  @Test("two holders of a renderer share its frame state")
  func rendererHoldersShareFrameState() {
    let first = DefaultRenderer()
    let second = first
    #expect(first === second)
    let context = ResolveContext(identity: testIdentity("SharedRenderer"))
    let proposal = ProposedSize(width: 20, height: 2)

    let one = first.renderArtifacts(Text("One"), context: context, proposal: proposal)
    let two = second.renderArtifacts(Text("Two"), context: context, proposal: proposal)
    #expect(
      two.diagnostics.timing.renderGenerations.render.rawValue
        == one.diagnostics.timing.renderGenerations.render.rawValue + 1)
    #expect(first.viewGraph === second.viewGraph)
    #expect(first.frameTailRenderer === second.frameTailRenderer)
    #expect(
      first.frameTailRenderer.retainedInput(invalidatedIdentities: []).previousRasterSurface
        == two.rasterSurface)

    second.recordElidedFrame()
    #expect(first.elidedFrameCount == 1)
  }

  /// Each render path hands closures that hold the renderer to the stage
  /// executor. None of them may outlive the frame.
  @Test(
    "a renderer is released after a frame of each path",
    arguments: RendererOwnershipPath.allCases)
  func rendererIsReleasedAfterEachPath(path: RendererOwnershipPath) async {
    let probe = RendererOwnershipProbe()
    await renderOneFrame(path, probe)
    #expect(probe.renderer == nil)
    #expect(probe.frameTail == nil)
    #expect(probe.animationController == nil)
    #expect(probe.graph == nil)
  }

  /// The run loop gives the focus tracker a filter whose closure holds the
  /// renderer. A host that keeps the tracker, the scheduler, the state
  /// container and the surface after the session must not keep the renderer.
  @Test("a finished session releases its renderer while the host keeps its parts")
  func finishedSessionReleasesRenderer() async throws {
    let probe = RendererOwnershipProbe()
    let root = testIdentity("SessionRendererOwnership")
    let surface = FrameRecordingTerminalHost(surfaceSize: .init(width: 24, height: 4))
    let scheduler = FrameScheduler()
    let state = SceneStateStore(initialState: 0, invalidationIdentities: [root])
    let focusTracker = FocusTracker(invalidationIdentities: [root])
    let exitReason = try await runSession(
      probe, root: root, surface: surface, scheduler: scheduler, state: state,
      focusTracker: focusTracker)
    #expect(exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(probe.renderer == nil)
    #expect(probe.frameTail == nil)
    #expect(probe.animationController == nil)
    #expect(probe.graph == nil)
    withExtendedLifetime((surface, scheduler, state, focusTracker)) {}
  }

  @Test("an open keyboard forwarder does not retain its creating session")
  func openKeyboardForwarderReleasesRenderer() async {
    let probe = RendererOwnershipProbe()
    let keyboard = OpenKeyboardReader()
    let pump = makeKeyboardPump(probe, keyboard: keyboard)
    defer { pump.cancel() }
    // The forwarder is still waiting for input, so this checks the session's
    // lifetime independently of when the producer task finishes unwinding.
    #expect(probe.renderer == nil)
    #expect(probe.frameTail == nil)
    #expect(probe.animationController == nil)
    #expect(probe.graph == nil)
    keyboard.keys.continuation.yield(KeyPress(.tab))
    keyboard.keys.continuation.finish()
    for await _ in pump.stream {}
    #expect(pump.drainEvents().first?.input == .key(KeyPress(.tab)))
  }

  private func makeKeyboardPump(
    _ probe: RendererOwnershipProbe, keyboard: OpenKeyboardReader
  ) -> RunLoop<Int, Text>.EventPump {
    let root = testIdentity("KeyboardForwarderOwnership")
    let session = RunLoop(
      rootIdentity: root,
      host: FrameRecordingTerminalHost(surfaceSize: .init(width: 24, height: 4)),
      inputReader: keyboard,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [root]),
      focusTracker: FocusTracker(invalidationIdentities: [root])
    ) { _, _ in Text("Content") }
    probe.record(session.renderer)
    return session.withRuntimeRegistrationScope { session.makeEventPump() }
  }

  @Test("resetting the view test renderer releases the renderer it replaces")
  func viewTestRendererResetReleasesRenderer() {
    let probe = RendererOwnershipProbe()
    let renderer = ViewTestRenderer()
    _ = renderer.render(
      RendererOwnershipBody(probe: probe), proposal: .init(width: 20, height: 2))
    #expect(probe.owner != nil)
    renderer.reset()
    #expect(probe.owner == nil)
  }

  private func renderOneFrame(
    _ path: RendererOwnershipPath, _ probe: RendererOwnershipProbe
  ) async {
    let renderer = DefaultRenderer()
    probe.record(renderer)
    let context = ResolveContext(identity: testIdentity("RendererPath", "\(path)"))
    let proposal = ProposedSize(width: 20, height: 2)
    // GeometryReader needs the prepared graph on its first layout pass.
    // Reconciliation can offload the next pass to the layout worker.
    let content = GeometryReader { _ in Text("Content") }
    switch path {
    case .oneShot:
      _ = renderer.render(content, context: context, proposal: proposal)
    case .async:
      _ = await renderer.renderAsync(content, context: context, proposal: proposal)
    case .cancellable:
      let outcome = await renderer.renderAsyncCancellable(
        content, context: context, proposal: proposal,
        completedFramePolicy: .dropCompletedVisualOnly, shouldCancelQueued: { false })
      #expect(outcome.ending == .committed)
    case .discardedHead:
      let draft = renderer.prepareFrameHeadForCancellationTesting(
        content, context: context, proposal: proposal)
      renderer.abortPreparedFrameHead(draft)
    }
  }

  private func runSession(
    _ probe: RendererOwnershipProbe, root: Identity, surface: FrameRecordingTerminalHost,
    scheduler: FrameScheduler, state: SceneStateStore<Int>, focusTracker: FocusTracker
  ) async throws -> RunLoopExitReason {
    let runLoop = RunLoop(
      rootIdentity: root, host: surface,
      inputReader: ScriptedAutonomousWakeInputReader(
        frameSignal: surface.frameSignal,
        steps: [
          .press(KeyPress(.tab)),
          .press(KeyPress(.return)),
          .awaitCondition { surface.frames.last?.contains("pressed 1") == true },
        ]),
      signalReader: ImmediateFinishSignalReader(),
      scheduler: scheduler, sceneStateStore: state, focusTracker: focusTracker,
      proposal: .init(width: 24, height: 4)
    ) { value, _ in
      VStack {
        Text("pressed \(value)")
        Button("First") { state.mutate { $0 = 1 } }
        Button("Second") { state.mutate { $0 = 1 } }
      }
    }
    probe.record(runLoop.renderer)
    return try await runLoop.run().exitReason
  }

  private func renderPlainText(_ probe: RendererOwnershipProbe) {
    let renderer = DefaultRenderer()
    probe.graph = renderer.viewGraph
    _ = renderer.render(Text("Content"), proposal: .init(width: 40, height: 10))
  }

  private func makeBorrowedContextCopies(
    _ probe: RendererOwnershipProbe
  ) -> (ResolveContext, ResolveContext) {
    let graph = ViewGraph()
    probe.graph = graph
    var parent = ResolveContext(identity: testIdentity("BorrowedParent"))
    parent.viewGraph = graph
    let child = parent.child(component: .named("Child"))
    return (parent, child)
  }

  private func resolvePlainText(_ probe: RendererOwnershipProbe) {
    let graph = ViewGraph()
    probe.graph = graph
    let identity = testIdentity("DirectOwnership")
    var context = ResolveContext(identity: identity)
    context.viewGraph = graph
    graph.beginFrame()
    _ = Resolver().resolve(Text("Content"), in: context)
    let resolved = graph.resolvedTree(rootIdentity: identity)
    _ = graph.finalizeFrame(resolved: resolved, placed: nil)
  }

  private func renderAndRemoveSheet(_ probe: RendererOwnershipProbe) {
    let renderer = DefaultRenderer()
    probe.graph = renderer.viewGraph
    let context = ResolveContext(identity: testIdentity("RendererOwnership"))
    _ = renderer.render(
      Text("Base").sheet(isPresented: .constant(true)) {
        RendererOwnershipBody(probe: probe).id(testIdentity("DepartingBody"))
      }.sheetStyle(.dropdown),
      context: context,
      proposal: .init(width: 64, height: 24)
    )
    #expect(probe.owner != nil)
    _ = renderer.render(
      Text("Removed"), context: context, proposal: .init(width: 64, height: 24)
    )
    #expect(probe.owner.flatMap { renderer.viewGraph.nodeForViewNodeID($0.viewNodeID) } == nil)
  }
}

enum RendererOwnershipPath: CaseIterable {
  case oneShot
  case async
  case cancellable
  case discardedHead
}

@MainActor
private final class RendererOwnershipProbe {
  weak var renderer: DefaultRenderer?
  weak var graph: ViewGraph?
  weak var frameTail: FrameTailRenderer?
  weak var animationController: AnimationController?
  weak var owner: SwiftTUICore.ViewNode?

  func record(_ renderer: DefaultRenderer) {
    self.renderer = renderer
    graph = renderer.viewGraph
    frameTail = renderer.frameTailRenderer
    animationController = renderer.internalAnimationController
  }
}

private final class OpenKeyboardReader: InputReading {
  let keys = AsyncStream<KeyPress>.makeStream()

  func events() -> AsyncStream<KeyPress> { keys.stream }
}

private struct RendererOwnershipBody: View {
  let probe: RendererOwnershipProbe

  var body: some View {
    let _ = probe.owner = ViewNodeContext.current
    VStack { Text("Content") }
  }
}
