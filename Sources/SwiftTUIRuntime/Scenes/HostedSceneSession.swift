import SwiftTUIViews

@_spi(Testing)
public enum HostedSceneSessionError: Error, Equatable, Sendable, CustomStringConvertible {
  case sceneNotFound(WindowIdentifier)

  public var description: String {
    switch self {
    case .sceneNotFound(let identifier):
      return "No scene found for identifier \(identifier.rawValue)."
    }
  }
}

/// Runs a window scene with an in-memory host and injected input for tests.
@_spi(Testing)
@MainActor
public final class HostedSceneSession {
  public let host: NativeRasterHost

  private let sessionName: String
  private var inputReader: InjectedTerminalInputReader
  private var signalReader: InProcessSignalReader
  private let scheduler: any FrameScheduling
  private let sceneStateStore: SceneStateStore<SceneSessionState>
  private let focusTracker: FocusTracker
  private let selection: SelectedWindowScene
  private let runtimeIssueSink: RuntimeIssueSink
  private var runGeneration: UInt64 = 0
  private var runTask: Task<RunLoopExitReason, any Error>?
  private var activeRunGeneration: UInt64?

  public init<A: App>(
    for app: A,
    sceneID: WindowIdentifier,
    host: NativeRasterHost,
    runtimeIssueSink: RuntimeIssueSink = .runLog
  ) throws {
    let sessionName = "\(String(reflecting: A.self)).\(sceneID.rawValue)"
    let selections = collectWindowSceneSelections(from: app.body)
    guard !selections.isEmpty else { throw AppLaunchError.noScenes }
    try validateWindowSceneIdentifiers(selections.map(\.descriptor))
    guard
      let selection = selections.first(where: {
        $0.identifier == sceneID
      })
    else {
      throw HostedSceneSessionError.sceneNotFound(sceneID)
    }

    self.selection = selection
    self.sessionName = sessionName
    signalReader = InProcessSignalReader()
    self.host = host
    inputReader = InjectedTerminalInputReader()
    scheduler = FrameScheduler()
    sceneStateStore = SceneStateStore(
      initialState: SceneSessionState(),
      invalidationIdentities: [selection.rootIdentity]
    )
    focusTracker = FocusTracker(
      invalidationIdentities: [selection.rootIdentity]
    )
    self.runtimeIssueSink = runtimeIssueSink
  }

  public func start() async throws -> RunLoopExitReason {
    if let runTask, let generation = activeRunGeneration {
      defer { finishRun(generation: generation) }
      return try await runTask.value
    }

    runGeneration &+= 1
    let generation = runGeneration
    activeRunGeneration = generation
    let resources = SceneSessionResources(
      host: host,
      terminalInputReader: inputReader,
      signalReader: signalReader,
      scheduler: scheduler,
      sceneHostKind: .custom("test-\(selection.identifier.rawValue)")
    )
    resources.runtimeIssueSink = runtimeIssueSink

    let task = Task {
      @MainActor [selection, sessionName, sceneStateStore, focusTracker, resources] in
      let result = try await selection.run(
        sessionName: sessionName,
        resources: resources,
        sceneStateStore: sceneStateStore,
        focusTracker: focusTracker
      )
      return result.exitReason
    }

    runTask = task
    defer { finishRun(generation: generation) }
    return try await task.value
  }

  /// Sends terminal input bytes. To resize or restyle the surface, update
  /// the test host and call ``requestSurfaceRefresh()``.
  public func sendInput(
    _ bytes: [UInt8]
  ) {
    inputReader.send(bytes)
  }

  public func send(
    _ event: InputEvent
  ) {
    inputReader.send(event)
  }

  public func send(
    _ events: [InputEvent]
  ) {
    inputReader.send(events)
  }

  public func requestSurfaceRefresh() {
    signalReader.send(.windowChange)
  }

  public func stop() {
    _ = beginStop()
  }

  public func stopAndWait() async throws -> RunLoopExitReason? {
    let generation = activeRunGeneration
    guard let runTask = beginStop() else { return nil }
    // Every waiter settles the same generation idempotently before returning.
    // A late waiter from an old run cannot retire a newer run's readers.
    defer { finishRun(generation: generation) }
    return try await runTask.value
  }

  private func beginStop() -> Task<RunLoopExitReason, any Error>? {
    inputReader.finish()
    signalReader.finish()
    guard let runTask else {
      finishRun(generation: nil)
      return nil
    }
    return runTask
  }

  /// Each run owns readers that buffer input sent before start. Once closed,
  /// replace them so the next run can accept input.
  private func finishRun(generation: UInt64?) {
    guard activeRunGeneration == generation else { return }
    activeRunGeneration = nil
    inputReader.finish()
    signalReader.finish()
    signalReader = InProcessSignalReader()
    inputReader = InjectedTerminalInputReader()
    runTask = nil
  }
}
