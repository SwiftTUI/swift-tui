import SwiftTUIViews

#if os(Android)
  @_spi(MainActorUtilities) import _Concurrency
#endif

public enum HostedSceneSessionError: Error, Equatable, Sendable, CustomStringConvertible {
  case sceneNotFound(WindowIdentifier)

  public var description: String {
    switch self {
    case .sceneNotFound(let identifier):
      return "No scene found for identifier \(identifier.rawValue)."
    }
  }
}

package typealias HostedSceneRunner =
  (
    SceneSessionResources,
    SceneStateStore<SceneSessionState>,
    FocusTracker
  ) async throws -> RunLoopResult<SceneSessionState>

@MainActor
public final class HostedSceneSession {
  public let descriptor: SceneDescriptor
  public let surface: HostedRasterSurface
  public private(set) var currentFocusPresentation: FocusPresentation = .none

  private let sessionName: String
  private var inputReader: InjectedTerminalInputReader
  private var signalReader: InProcessSignalReader
  private let scheduler: any FrameScheduling
  private let sceneStateStore: SceneStateStore<SceneSessionState>
  private let focusTracker: FocusTracker
  private let runScene: HostedSceneRunner
  private let renderMode: RuntimeRenderMode?
  private let onFocusPresentationChange: (@MainActor @Sendable (FocusPresentation) -> Void)?
  private let runtimeIssueSink: RuntimeIssueSink?
  private var acceptsFocusPresentation = false
  private var runGeneration: UInt64 = 0
  private var runTask: Task<RunLoopExitReason, any Error>?
  private var activeRunGeneration: UInt64?

  public convenience init<A: App>(
    for app: A,
    sceneID: WindowIdentifier,
    surface: HostedRasterSurface,
    runtimeIssueSink: RuntimeIssueSink? = nil,
    onFocusPresentationChange:
      (@MainActor @Sendable (FocusPresentation) -> Void)? = nil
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

    self.init(
      descriptor: selection.descriptor,
      rootIdentity: selection.rootIdentity,
      sessionName: sessionName,
      surface: surface,
      runScene: { resources, sceneStateStore, focusTracker in
        try await selection.run(
          sessionName: sessionName,
          resources: resources,
          sceneStateStore: sceneStateStore,
          focusTracker: focusTracker
        )
      },
      renderMode: nil,
      runtimeIssueSink: runtimeIssueSink,
      onFocusPresentationChange: onFocusPresentationChange
    )
  }

  @_spi(Runners)
  public convenience init<A: App>(
    for app: A,
    sceneID: WindowIdentifier,
    surface: HostedRasterSurface,
    renderMode: RuntimeRenderMode?,
    runtimeIssueSink: RuntimeIssueSink? = nil,
    onFocusPresentationChange:
      (@MainActor @Sendable (FocusPresentation) -> Void)? = nil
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

    self.init(
      descriptor: selection.descriptor,
      rootIdentity: selection.rootIdentity,
      sessionName: sessionName,
      surface: surface,
      runScene: { resources, sceneStateStore, focusTracker in
        try await selection.run(
          sessionName: sessionName,
          resources: resources,
          sceneStateStore: sceneStateStore,
          focusTracker: focusTracker
        )
      },
      renderMode: renderMode,
      runtimeIssueSink: runtimeIssueSink,
      onFocusPresentationChange: onFocusPresentationChange
    )
  }

  package init(
    descriptor: SceneDescriptor,
    rootIdentity: Identity,
    sessionName: String,
    surface: HostedRasterSurface,
    runScene: @escaping HostedSceneRunner,
    renderMode: RuntimeRenderMode? = nil,
    runtimeIssueSink: RuntimeIssueSink? = nil,
    onFocusPresentationChange:
      (@MainActor @Sendable (FocusPresentation) -> Void)? = nil
  ) {
    self.descriptor = descriptor
    self.sessionName = sessionName
    self.runScene = runScene
    self.renderMode = renderMode
    signalReader = InProcessSignalReader()
    self.surface = surface
    inputReader = Self.makeInputReader(signalReader: signalReader, surface: surface)
    scheduler = FrameScheduler()
    sceneStateStore = SceneStateStore(
      initialState: SceneSessionState(),
      invalidationIdentities: [rootIdentity]
    )
    focusTracker = FocusTracker(
      invalidationIdentities: [rootIdentity]
    )
    self.runtimeIssueSink = runtimeIssueSink
    self.onFocusPresentationChange = onFocusPresentationChange
  }

  public func start() async throws -> RunLoopExitReason {
    if let runTask, let generation = activeRunGeneration {
      defer { finishRun(generation: generation) }
      return try await runTask.value
    }

    runGeneration &+= 1
    let generation = runGeneration
    activeRunGeneration = generation
    acceptsFocusPresentation = true
    let resources = SceneSessionResources(
      presentationSurface: surface,
      terminalInputReader: inputReader,
      signalReader: signalReader,
      scheduler: scheduler,
      sceneSurface: .hosted(descriptor.id),
      renderMode: renderMode,
      focusPresentationHandler: { [weak self] presentation in
        guard let self, self.acceptsFocusPresentation, self.runGeneration == generation else {
          return
        }
        self.updateCurrentFocusPresentation(presentation)
      }
    )
    resources.runtimeIssueSink = runtimeIssueSink

    #if os(Android)
      let task = Task.immediate {
        @MainActor [runScene, sceneStateStore, focusTracker, resources] in
        let result = try await runScene(
          resources,
          sceneStateStore,
          focusTracker
        )
        return result.exitReason
      }
    #else
      let task = Task {
        @MainActor [runScene, sceneStateStore, focusTracker, resources] in
        let result = try await runScene(
          resources,
          sceneStateStore,
          focusTracker
        )
        return result.exitReason
      }
    #endif

    runTask = task

    do {
      let exitReason = try await task.value
      finishRun(generation: generation)
      return exitReason
    } catch {
      finishRun(generation: generation)
      throw error
    }
  }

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

  @_spi(Runners) @discardableResult public func flushPendingInputEventsForTesting()
    -> [InputEvent]
  {
    inputReader.flushPendingCoalescedMouseEvents()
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
}

extension HostedSceneSession {
  private func beginStop() -> Task<RunLoopExitReason, any Error>? {
    acceptsFocusPresentation = false
    inputReader.finish()
    signalReader.finish()
    updateCurrentFocusPresentation(.none)
    guard let runTask else {
      finishRun(generation: nil)
      return nil
    }
    return runTask
  }
}

extension HostedSceneSession {
  private static func makeInputReader(
    signalReader: InProcessSignalReader, surface: HostedRasterSurface
  ) -> InjectedTerminalInputReader {
    InjectedTerminalInputReader { message in
      switch message {
      case .resize(let size): surface.updateSurfaceSize(size)
      case .style(let style): surface.updateStyle(style)
      }
      signalReader.send(.windowChange)
    }
  }

  /// Readers belong to one run. Finishing them is irreversible; the next
  /// run gets fresh ingress, which also buffers input sent before start.
  private func finishRun(generation: UInt64?) {
    guard activeRunGeneration == generation else { return }
    activeRunGeneration = nil
    acceptsFocusPresentation = false
    inputReader.finish()
    signalReader.finish()
    signalReader = InProcessSignalReader()
    inputReader = Self.makeInputReader(signalReader: signalReader, surface: surface)
    runTask = nil
    updateCurrentFocusPresentation(.none)
  }

  private func updateCurrentFocusPresentation(
    _ presentation: FocusPresentation
  ) {
    guard currentFocusPresentation != presentation else {
      return
    }

    currentFocusPresentation = presentation
    onFocusPresentationChange?(presentation)
  }
}
