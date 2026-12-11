import SwiftTUICore
import SwiftTUIViews
import Testing

@_spi(Runners) @testable import SwiftTUIRuntime

@Suite
struct RuntimeRenderPipelineTests {
  @Test("runtime pipeline models the real composed stage order")
  func runtimePipelineModelsRealStageOrder() {
    let pipeline = RuntimeRenderPipeline()

    #expect(pipeline.stageOrder == RuntimeRenderStageName.orderedComposition)
    #expect(
      pipeline.stageOrder == [
        .animationInjection,
        .layout,
        .raster,
        .commit,
      ])
  }
}

/// The async executor's stage walk, exercised on its own.
///
/// One generic executor serves both asynchronous paths — abortable and
/// cancellable — which differ only in what their stages carry. Being generic
/// makes the walk testable with trivial stand-in types: the loop's rules are
/// asserted directly, rather than inferred from whichever concrete path a
/// higher-level test happens to drive.
@MainActor
@Suite
struct AsyncRenderStageWalkTests {
  @Test("a frame finished at layout skips raster and commit")
  func finishingAtReconciliationSkipsRemainingStages() async {
    // The cancelled-before-start shape, in the abstract: the layout stage
    // reports a terminal outcome, so no later stage may run. Before the
    // executors were unified this leg existed only on the cancellable path and
    // had no test at all.
    let renderer = DefaultRenderer()
    let draft = renderer.prepareFrameHeadForCancellationTesting(
      Text("finished"),
      context: .init(identity: testIdentity("StageWalkFinished")),
      proposal: .init(width: 8, height: 1)
    )
    let reached = StageWalkReachFlags()

    let result = await RuntimeRenderPipeline().renderAsync(
      head: draft,
      handlers: AsyncRenderStageHandlers<Int, String>(
        animationInjection: { $0 },
        commitElidedFrameIfOffscreen: { _ in false },
        layout: { _ in .finished("cancelled-before-start") },
        raster: { _, _ in
          reached.raster = true
          Issue.record("raster ran after the frame finished at layout")
          fatalError("unreachable: a finished frame must skip the raster stage")
        },
        commit: { _, _ in
          reached.commit = true
          Issue.record("commit ran after the frame finished at layout")
          fatalError("unreachable: a finished frame must skip commit")
        }
      )
    )

    guard case .rendered(let outcome) = result else {
      Issue.record("expected the finished outcome to be reported as .rendered")
      renderer.abortPreparedFrameHeadForCancellationTesting(draft)
      return
    }
    #expect(outcome == "cancelled-before-start")
    #expect(!reached.raster)
    #expect(!reached.commit)

    renderer.abortPreparedFrameHeadForCancellationTesting(draft)
  }

  @Test("elision after animation injection skips layout onward")
  func elisionSkipsRemainingStages() async {
    // The same short-circuit the concrete paths rely on, asserted against the
    // shared walk rather than one path's handlers.
    let renderer = DefaultRenderer()
    let draft = renderer.prepareFrameHeadForCancellationTesting(
      Text("elided"),
      context: .init(identity: testIdentity("StageWalkElided")),
      proposal: .init(width: 8, height: 1)
    )
    let reached = StageWalkReachFlags()

    let result = await RuntimeRenderPipeline().renderAsync(
      head: draft,
      handlers: AsyncRenderStageHandlers<Int, String>(
        animationInjection: { $0 },
        commitElidedFrameIfOffscreen: { _ in true },
        layout: { _ in
          reached.latePreference = true
          Issue.record("layout ran for an elided frame")
          fatalError("unreachable: an elided frame must skip layout")
        },
        raster: { _, _ in
          reached.raster = true
          Issue.record("raster ran for an elided frame")
          fatalError("unreachable: an elided frame must skip the raster stage")
        },
        commit: { _, _ in
          reached.commit = true
          Issue.record("commit ran for an elided frame")
          fatalError("unreachable: an elided frame must skip commit")
        }
      )
    )

    guard case .elided = result else {
      Issue.record("expected the elided frame to report .elided")
      renderer.abortPreparedFrameHeadForCancellationTesting(draft)
      return
    }
    #expect(!reached.latePreference)
    #expect(!reached.raster)
    #expect(!reached.commit)

    renderer.abortPreparedFrameHeadForCancellationTesting(draft)
  }

  @Test("elision wins over a commit outcome")
  func elisionTakesPrecedenceOverAnOutcome() async {
    // Ordering guard: elision is recorded at `.animationInjection`, which
    // precedes every stage that could record an outcome, so `.elided` is the
    // only reachable result once the gate fires. Pins that the terminal
    // unwrap checks elision first.
    let renderer = DefaultRenderer()
    let draft = renderer.prepareFrameHeadForCancellationTesting(
      Text("both"),
      context: .init(identity: testIdentity("StageWalkPrecedence")),
      proposal: .init(width: 8, height: 1)
    )

    let result = await RuntimeRenderPipeline().renderAsync(
      head: draft,
      handlers: AsyncRenderStageHandlers<Int, String>(
        animationInjection: { $0 },
        commitElidedFrameIfOffscreen: { _ in true },
        layout: { _ in .finished("should not be reached") },
        raster: { _, _ in
          fatalError("unreachable: an elided frame must skip the raster stage")
        },
        commit: { _, _ in
          fatalError("unreachable: an elided frame must skip commit")
        }
      )
    )

    guard case .elided = result else {
      Issue.record("expected .elided to win once the gate fired")
      renderer.abortPreparedFrameHeadForCancellationTesting(draft)
      return
    }

    renderer.abortPreparedFrameHeadForCancellationTesting(draft)
  }
}

/// Every stage that the enum names has a handler, and each executor runs the
/// handlers in the enum's order. The frame head is not a stage: the caller
/// computes it and passes it to the executor.
@MainActor
@Suite
struct RenderStageHandlerOrderTests {
  private let stageNames = RuntimeRenderStageName.orderedComposition.map(\.rawValue)

  @Test("the one-shot executor runs one handler for each named stage, in order")
  func oneShotExecutorRunsEachNamedStage() {
    let renderer = DefaultRenderer()
    let draft = preparedDraft(renderer, name: "StageOrderOneShot")
    defer { renderer.abortPreparedFrameHeadForCancellationTesting(draft) }
    let artifacts = DefaultRenderer().renderArtifacts(Text("committed"))
    let walk = StageWalkOrder()

    let result = RuntimeRenderPipeline().renderOneShot(
      head: draft,
      handlers: OneShotRenderStageHandlers(
        animationInjection: { draft in
          walk.ran.append("animationInjection")
          return draft
        },
        commitElidedFrameIfOffscreen: { _ in false },
        layout: { draft in
          walk.ran.append("layout")
          return renderer.frameTailCoordinator.renderLayoutResolvingLatePreferences(draft)
        },
        raster: { draft, layout in
          walk.ran.append("raster")
          return renderer.frameTailCoordinator.renderRasterStage(
            draft: draft, reconciledTailLayout: layout)
        },
        commit: { _, _, _ in
          walk.ran.append("commit")
          return artifacts
        }
      )
    )

    guard case .rendered = result else {
      Issue.record("expected the walk to reach its commit stage")
      return
    }
    #expect(walk.ran == stageNames)
  }

  @Test("the async executor runs one handler for each named stage, in order")
  func asyncExecutorRunsEachNamedStage() async {
    let renderer = DefaultRenderer()
    let draft = preparedDraft(renderer, name: "StageOrderAsync")
    defer { renderer.abortPreparedFrameHeadForCancellationTesting(draft) }
    let walk = StageWalkOrder()

    let result = await RuntimeRenderPipeline().renderAsync(
      head: draft,
      handlers: AsyncRenderStageHandlers<AsyncFrameTailLayoutStageOutput, String>(
        animationInjection: { draft in
          walk.ran.append("animationInjection")
          return draft
        },
        commitElidedFrameIfOffscreen: { _ in false },
        layout: { draft in
          walk.ran.append("layout")
          switch await renderer.frameTailCoordinator.renderFrameTailLayoutStage(draft) {
          case .output(let layoutStage, _):
            return .laidOut(layoutStage)
          case .cancelledBeforeStart:
            return .finished("cancelled")
          }
        },
        raster: { draft, layoutStage in
          walk.ran.append("raster")
          return await renderer.frameTailCoordinator.renderRasterStageAsync(
            draft: draft, layoutStage: layoutStage)
        },
        commit: { _, _ in
          walk.ran.append("commit")
          return "committed"
        }
      )
    )

    guard case .rendered("committed") = result else {
      Issue.record("expected the walk to reach its commit stage")
      return
    }
    #expect(walk.ran == stageNames)
  }

  private func preparedDraft(_ renderer: DefaultRenderer, name: String) -> FrameHeadDraft {
    renderer.prepareFrameHeadForCancellationTesting(
      Text("ordered"),
      context: .init(identity: testIdentity(name)),
      proposal: .init(width: 8, height: 1)
    )
  }
}

@MainActor
private final class StageWalkOrder {
  var ran: [String] = []
}

private final class StageWalkReachFlags {
  var latePreference = false
  var raster = false
  var commit = false
}
