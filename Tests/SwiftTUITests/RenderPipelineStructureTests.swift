import Foundation
import SwiftTUICore
import SwiftTUIViews
import Testing

@_spi(Runners) @testable import SwiftTUIRuntime

/// Structural guards for the composed runtime render pipeline (F1, F12).
///
/// `RuntimeRenderPipeline` is a sequenced executor: each `render*` entry point
/// iterates `RuntimeRenderStageName.orderedComposition` and dispatches every
/// stage through an exhaustive `switch`. Stage order is therefore enforced by
/// the executor loop, not by prose or a `precondition`. These tests pin that
/// structural property and the wall-clock time cost of the composed path.
@MainActor
@Suite
struct RenderPipelineStructureTests {
  /// A 20-row VStack/ForEach view rendered into an 80×40 proposal — the frame
  /// shape used to measure the executor's per-frame cost.
  private struct BenchmarkView: View {
    var body: some View {
      VStack {
        ForEach(0..<20) { index in
          Text("row \(index)")
        }
      }
    }
  }

  /// Baseline wall-clock time for 1000 composed renders of `BenchmarkView`.
  ///
  /// Captured by running this test once before the Option B refactor (the
  /// sequenced-executor rewrite) with the constant at `.zero`, reading the
  /// printed elapsed time, and pinning it here. The assertion allows 2× the
  /// baseline so the executor rewrite cannot silently regress the hot path.
  ///
  /// Pre-refactor measurement: 1000 frames in ~4.45s in a debug build on the
  /// reference machine. Pinned at 4.5s to absorb run-to-run jitter.
  private static let renderTimeBaseline: Duration = .milliseconds(4500)

  /// Stage order is structural, not configurable.
  ///
  /// The executor reads `RuntimeRenderStageName.orderedComposition` and
  /// `RuntimeRenderPipeline` exposes no initializer parameter that could hold a
  /// different order — `RuntimeRenderPipeline()` is the only way to build one.
  /// There is therefore no run-time path by which the pipeline could execute
  /// stages in any sequence other than the canonical composition (F1).
  @Test("pipeline stage order is structural, not a configurable parameter")
  func stageOrderIsStructural() {
    let pipeline = RuntimeRenderPipeline()

    #expect(pipeline.stageOrder == RuntimeRenderStageName.orderedComposition)
    #expect(
      RuntimeRenderStageName.orderedComposition == [
        .head,
        .animationInjection,
        .layout,
        .raster,
        .commit,
      ])
    // `RuntimeRenderPipeline` has a single, parameterless initializer: the only
    // expressible pipeline runs the canonical order. If a `stageOrder:` (or any
    // other) initializer parameter were re-introduced, this call site would
    // still compile, but the executor would no longer guarantee a fixed order —
    // see the design note in `RuntimeRenderPipeline`. The F1/F12
    // Definition-of-Done grep guard (`precondition(stageOrder` and
    // `RuntimeFrameHeadStage` must print nothing) backs this at source level.
    #expect(type(of: pipeline) == RuntimeRenderPipeline.self)
  }

  @Test("completed-frame preview does not finalize the live graph")
  func completedFramePreviewDoesNotFinalizeLiveGraph() throws {
    let source = try String(
      contentsOf: Self.sourceURL(
        "Sources/SwiftTUIRuntime/Rendering/DefaultRenderer+CompletedFrameCandidates.swift"
      ),
      encoding: .utf8
    )
    let body = try Self.functionBody(
      named: "previewCompletedFrameCommit",
      in: source
    )

    #expect(!body.contains("finalizeFrame("))
  }

  @Test("render-tail strategy entry surface is shared")
  func renderTailStrategyEntrySurfaceIsShared() throws {
    let source = try String(
      contentsOf: Self.sourceURL("Sources/SwiftTUIRuntime/DefaultRenderer.swift"),
      encoding: .utf8
    )
    let completedFrameSource = try String(
      contentsOf: Self.sourceURL(
        "Sources/SwiftTUIRuntime/Rendering/DefaultRenderer+CompletedFrameCandidates.swift"
      ),
      encoding: .utf8
    )
    let tailCoordinatorSource = try String(
      contentsOf: Self.sourceURL(
        "Sources/SwiftTUIRuntime/Rendering/DefaultRendererFrameTailCoordinator.swift"
      ),
      encoding: .utf8
    )
    let combinedSource = [
      source,
      completedFrameSource,
      tailCoordinatorSource,
    ].joined(separator: "\n")

    #expect(combinedSource.contains("renderFrameTailLayoutStage("))
    #expect(combinedSource.contains("renderRasterStageAsync("))
    #expect(combinedSource.contains("resolveCompletedFrameCandidate("))
    #expect(!combinedSource.contains("renderFrameTailAsync("))
    #expect(!combinedSource.contains("renderAsyncFrameTailLayoutStage("))
    #expect(!combinedSource.contains("renderCancellableFrameTailLayoutStage("))
    #expect(!combinedSource.contains("renderAsyncFusedFrameTail("))
    #expect(!combinedSource.contains("renderCancellableFusedFrameTail("))

    // The cancellable strategy's commit-or-drop logic lives in the shared
    // `renderCancellableExecution` core (the public `renderAsyncCancellable`
    // and elision-aware `renderAsyncCancellableEliding` are thin wrappers over
    // it). Pin the core so the strategy keeps routing through the shared
    // `resolveCompletedFrameCandidate` rather than the lower-level candidate
    // helpers.
    let cancellableBody = try Self.functionBody(
      named: "renderCancellableExecution",
      in: source
    )
    #expect(!cancellableBody.contains("makeCompletedFrameCandidate("))
    #expect(!cancellableBody.contains("commitCompletedFrameCandidate("))
    #expect(cancellableBody.contains("resolveCompletedFrameCandidate("))

    let asyncBody = try Self.functionBody(
      named: "renderViewAsync",
      in: source
    )
    #expect(!asyncBody.contains("makeCompletedFrameCandidate("))
    #expect(!asyncBody.contains("commitCompletedFrameCandidate("))
    #expect(asyncBody.contains("resolveCompletedFrameCandidate("))
  }

  /// Each caller states the completed-frame policy. A default gives an absent
  /// policy a meaning, and two defaults need not agree: an optional parameter
  /// that reads `nil` as "drop" beside an initializer that defaults to
  /// "ordered commit" is the pair this guards against.
  @Test("the completed-frame policy is always stated")
  func completedFramePolicyIsAlwaysStated() throws {
    let sources = try [
      "Sources/SwiftTUIRuntime/DefaultRenderer.swift",
      "Sources/SwiftTUIRuntime/Rendering/DefaultRenderer+CompletedFrameCandidates.swift",
      "Sources/SwiftTUIRuntime/Rendering/DefaultRenderer+TestingHooks.swift",
      "Sources/SwiftTUIRuntime/RunLoop/RunLoop+FrameAcquisition.swift",
      "Sources/SwiftTUIRuntime/RunLoop/SkippedFrameReconciliation.swift",
    ].map { try String(contentsOf: Self.sourceURL($0), encoding: .utf8) }
      .joined(separator: "\n")

    #expect(!sources.contains("CompletedFramePolicy?"))
    #expect(!sources.contains("completedFramePolicy ??"))
    #expect(!sources.contains("init(mode: Mode ="))
    #expect(sources.contains("package init(mode: Mode)"))
  }

  /// F11: how a frame ended (`FrameEnding`) and the state of a tail job's
  /// cancellation token (`FrameTailJobState`) are two things. The diagnostics
  /// print the ending. When they printed the token's state, a stale-baseline
  /// skip had to travel as a cancel before start with a reason beside it.
  @Test("the diagnostics print the frame's ending, not the token's state")
  func diagnosticsPrintTheFrameEnding() throws {
    let sources = try [
      "Sources/SwiftTUIRuntime/Diagnostics/RuntimeFrameSample.swift",
      "Sources/SwiftTUIRuntime/Diagnostics/FrameRecordDerivation.swift",
      "Sources/SwiftTUIRuntime/Diagnostics/EnvFrameTraceSink.swift",
      "Sources/SwiftTUIRuntime/RunLoop/RunLoopProgressProbe.swift",
      "Sources/SwiftTUIRuntime/RunLoop/RunLoop+FrameDiagnostics.swift",
      "Sources/SwiftTUIRuntime/RunLoop/RunLoop+FrameAcquisitionOutcome.swift",
    ].map { try String(contentsOf: Self.sourceURL($0), encoding: .utf8) }
      .joined(separator: "\n")

    #expect(!sources.contains("FrameTailJobState"))
    #expect(sources.contains("FrameEnding"))

    // The token has no state for an ending that only the commit stage decides.
    let token = try String(
      contentsOf: Self.sourceURL(
        "Sources/SwiftTUIRuntime/Rendering/FrameTailJobCancellation.swift"),
      encoding: .utf8)
    let tokenStates = try #require(
      token.range(of: "package enum FrameTailJobState").map { start in
        token[start.lowerBound...].prefix { $0 != "}" }
      })
    #expect(!tokenStates.contains("droppedCompleted"))
    #expect(!tokenStates.contains("staleBaseline"))
  }

  /// Each internal frame counter is stored as a type of its own, so the
  /// compiler refuses to compare one counter with another or to assign one to
  /// another. A bare integer in one of these declarations would let two
  /// counters mix again.
  @Test("each internal frame counter is stored as its own type")
  func frameCountersHaveTheirOwnTypes() throws {
    func source(_ path: String) throws -> String {
      try String(contentsOf: Self.sourceURL(path), encoding: .utf8)
    }
    let runLoop = try source("Sources/SwiftTUIRuntime/RunLoop/RunLoop.swift")
    #expect(runLoop.contains("var nextRenderIntentGeneration: RenderIntentOrdinal"))
    let driver = try source("Sources/SwiftTUIRuntime/RunLoop/RunLoop+RenderDriverSupport.swift")
    #expect(driver.contains("package var desiredGeneration: RenderIntentOrdinal"))
    let head = try source("Sources/SwiftTUIRuntime/Rendering/FrameHeadDraftTransaction.swift")
    #expect(head.contains("baselineCommitSequence: FrameCommitSequence.Reading"))
    let geometry = try source("Sources/SwiftTUIRuntime/Terminal/HostGeometry.swift")
    #expect(geometry.contains("package let revision: HostGeometryRevision"))
    #expect(!geometry.contains("revision: UInt64"))
    let wire = try source("Sources/SwiftTUIRuntime/Terminal/HostWireFrameModel.swift")
    #expect(wire.contains("package let epochID: HostWireEpochID"))
    #expect(wire.contains("package let geometryRevision: HostGeometryRevision?"))
    #expect(wire.contains("func nextGen() -> HostWireGeneration"))
  }

  /// The wire counters go into record text. Each prints as its bare number,
  /// so an interpolation of the wrapper cannot change the bytes on the wire.
  @Test("the counter types print as their number")
  func counterTypesPrintAsTheirNumber() {
    #expect("\(HostWireEpochID(rawValue: 7))" == "7")
    #expect("\(HostWireGeneration(rawValue: 8))" == "8")
    #expect("\(HostGeometryRevision(rawValue: 9))" == "9")
    #expect("\(RenderIntentOrdinal(rawValue: 10))" == "10")
    #expect(RenderIntentOrdinal(rawValue: 1).next == 2)
    #expect(RenderIntentOrdinal(rawValue: .max).next == 0)
  }

  /// A reading of the commit sequence changes with each commit and with
  /// nothing else.
  @Test("a commit sequence reading changes only when a frame commits")
  func commitSequenceReadingChangesOnCommit() {
    let sequence = FrameCommitSequence()
    let baseline = sequence.value
    #expect(sequence.value == baseline)
    sequence.bump()
    #expect(sequence.value != baseline)
    let afterOne = sequence.value
    sequence.bump()
    #expect(sequence.value != afterOne)
    #expect(sequence.value != baseline)
  }

  /// Wall-clock budget assertions are inherently flaky on shared CI runners:
  /// a starved core inflates the measured time with no real regression. This
  /// blunder-detector is therefore opt-in — set `SWIFTTUI_RUN_WALLCLOCK_PERF` to
  /// run it locally or in a dedicated perf job; the repo gate skips it.
  @Test(
    "composed render path stays within 2x the pre-refactor time budget",
    .enabled(if: ProcessInfo.processInfo.environment["SWIFTTUI_RUN_WALLCLOCK_PERF"] != nil)
  )
  func composedRenderTimeBudget() {
    let proposal = ProposedSize(width: .finite(80), height: .finite(40))
    let iterations = 1000

    // Warm caches so the measurement reflects steady-state cost.
    _ = DefaultRenderer().render(BenchmarkView(), proposal: proposal)

    let clock = ContinuousClock()
    let elapsed = clock.measure {
      for _ in 0..<iterations {
        _ = DefaultRenderer().render(BenchmarkView(), proposal: proposal)
      }
    }

    // This is a coarse blunder-detector: the 2× headroom over a
    // machine-specific wall-clock baseline catches only gross O(n) regressions,
    // not subtle ones. Do not tighten the multiplier — wall-clock on a
    // shared or CI machine would become flaky.
    print("composedRenderTimeBudget: \(iterations) frames in \(elapsed)")

    let budget = Self.renderTimeBaseline * 2
    #expect(
      elapsed <= budget,
      "composed render path took \(elapsed); budget is \(budget) (2x baseline)")
  }

  private static func sourceURL(_ relativePath: String) throws -> URL {
    var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    while directory.path != "/" {
      let sourceURL = directory.appendingPathComponent(relativePath)
      if FileManager.default.fileExists(atPath: sourceURL.path) {
        return sourceURL
      }
      directory.deleteLastPathComponent()
    }
    throw RenderPipelineStructureSourceError.missingRendererSource
  }

  private static func functionBody(
    named name: String,
    in source: String
  ) throws -> String {
    guard let declaration = source.range(of: "func \(name)") else {
      throw RenderPipelineStructureSourceError.missingFunction(name)
    }
    var signatureIndex = declaration.upperBound
    var parameterDepth = 0
    var sawParameterList = false
    var openingBrace: String.Index?
    while signatureIndex < source.endIndex {
      let character = source[signatureIndex]
      if character == "(" {
        parameterDepth += 1
        sawParameterList = true
      } else if character == ")" {
        parameterDepth -= 1
      } else if character == "{", sawParameterList, parameterDepth == 0 {
        openingBrace = signatureIndex
        break
      }
      signatureIndex = source.index(after: signatureIndex)
    }
    guard let openingBrace else {
      throw RenderPipelineStructureSourceError.missingOpeningBrace(name)
    }

    var depth = 0
    var index = openingBrace
    while index < source.endIndex {
      let character = source[index]
      if character == "{" {
        depth += 1
      } else if character == "}" {
        depth -= 1
        if depth == 0 {
          let bodyStart = source.index(after: openingBrace)
          return String(source[bodyStart..<index])
        }
      }
      index = source.index(after: index)
    }
    throw RenderPipelineStructureSourceError.missingClosingBrace(name)
  }
}

private enum RenderPipelineStructureSourceError: Error {
  case missingRendererSource
  case missingFunction(String)
  case missingOpeningBrace(String)
  case missingClosingBrace(String)
}
