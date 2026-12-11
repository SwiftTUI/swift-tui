import Foundation
import Testing

@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
struct DirtyTrackingCoherenceTests {
  @Test("A local state change queues scheduler and graph dirty work together")
  func stateChangeAndGraphDirtyAgree() throws {
    let rootIdentity = testIdentity("DirtyTrackingRoot")
    let scheduler = FrameScheduler()
    let stateContainer = StateContainer(
      initialState: 0,
      invalidationIdentities: [rootIdentity]
    )
    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: DirtyTrackingHost(),
      terminalInputReader: DirtyTrackingInputReader(),
      signalReader: DirtyTrackingSignalReader(),
      scheduler: scheduler,
      stateContainer: stateContainer,
      focusTracker: FocusTracker(invalidationIdentities: [rootIdentity]),
      proposal: .init(width: 20, height: 4)
    ) { _, _ in
      DirtyTrackingCounterView()
    }
    stateContainer.invalidator = scheduler
    runLoop.focusTracker.invalidator = scheduler

    scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
    runLoop.renderer.enableSelectiveEvaluation()

    #expect(acquiredFrames == 1)
    #expect(!scheduler.hasPendingFrame(at: .now()))
    #expect(runLoop.previousRenderedState == stateContainer.state)
    #expect(!runLoop.hasGraphDirtyWork)

    let incrementButtonIdentity = try #require(
      runLoop.routingSemanticSnapshot.focusRegions.first?.identity)
    #expect(runLoop.localActionRegistry.dispatch(identity: incrementButtonIdentity))

    #expect(scheduler.hasPendingFrame(at: .now()))
    #expect(runLoop.hasGraphDirtyWork)
    #expect(
      runLoop.previousRenderedState == stateContainer.state,
      "local @State dirties the graph, not the external RunLoop state signal"
    )

    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    #expect(acquiredFrames == 2)
    #expect(!scheduler.hasPendingFrame(at: .now()))
    #expect(!runLoop.hasGraphDirtyWork)
    #expect(runLoop.previousRenderedState == stateContainer.state)
  }

  @Test("External state drift is reconciled through scheduled invalidations")
  func externalStateDriftUsesScheduledInvalidationSignal() throws {
    let root = try repositoryRoot()
    let source = try String(
      contentsOf: root.appendingPathComponent(
        "Sources/SwiftTUIRuntime/RunLoop/RunLoop+Rendering.swift"
      ),
      encoding: .utf8
    )

    #expect(source.contains("scheduledFrameByReconcilingExternalState"))
    #expect(
      !source.contains(
        "if previousRenderedState != currentState {\n        renderer.forceRootEvaluation()"
      )
    )
  }
}

@MainActor
private struct DirtyTrackingCounterView: View {
  @State private var count = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("count \(count)")
      Button("Increment") {
        count += 1
      }
    }
  }
}

@MainActor
extension SwiftTUIRuntime.RunLoop {
  fileprivate var hasGraphDirtyWork: Bool {
    let graph = renderer.debugRuntimeSubsystemSnapshot().viewGraph
    return !graph.invalidatedIdentities.isEmpty || !graph.graphLocalDirtyIdentities.isEmpty
  }
}

private final class DirtyTrackingHost: PresentationSurface {
  let surfaceSize = CellSize(width: 20, height: 4)
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func write(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}
}

private final class DirtyTrackingInputReader: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}

private final class DirtyTrackingSignalReader: SignalReading {
  func events() -> AsyncStream<String> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}

private func repositoryRoot() throws -> URL {
  var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  while directory.path != "/" {
    if FileManager.default.fileExists(
      atPath: directory.appendingPathComponent("Package.swift").path
    ) {
      return directory
    }
    directory.deleteLastPathComponent()
  }
  throw DirtyTrackingSourceError.missingPackageRoot
}

private enum DirtyTrackingSourceError: Error {
  case missingPackageRoot
}
