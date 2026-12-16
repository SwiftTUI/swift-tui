import SwiftTUICore
import Synchronization

/// An in-memory scene host for testing frame output and input handling.
@_spi(Testing)
public final class NativeRasterHost:
  LayoutConfigurationHost, RasterHost, ClipboardWritingHost, Sendable
{
  private let imageBlendCompositor = ImageBlendCompositor()
  private let frameHistoryLimit: Int
  private let state: Mutex<NativeRasterHostState>
  private let frameHandler: @Sendable (SemanticFrame) -> Void
  private let clipboardWriter: (@MainActor @Sendable (String) -> Bool)?

  public var surfaceSize: CellSize {
    state.withLock(\.surfaceSize)
  }

  public var appearance: TerminalAppearance {
    state.withLock(\.renderStyle.appearance)
  }

  public var theme: Theme? {
    state.withLock(\.renderStyle.theme)
  }

  public var cellPixelSize: PixelSize? {
    state.withLock(\.cellPixelSize)
  }

  public var pointerInputCapabilities: PointerInputCapabilities {
    state.withLock(\.pointerInputCapabilities)
  }

  package func captureHostLayoutConfiguration() -> HostLayoutConfiguration {
    state.withLock { state in
      HostLayoutConfiguration(
        size: state.surfaceSize, appearance: state.renderStyle.appearance,
        theme: state.renderStyle.theme, cellPixelSize: state.cellPixelSize,
        pointer: state.pointerInputCapabilities
      )
    }
  }

  /// Frame waiters can match output delivered before they attach. Increase
  /// the history limit for tests that inspect longer frame sequences.
  public init(
    surfaceSize: CellSize,
    appearance: TerminalAppearance,
    theme: Theme? = nil,
    frameHistoryLimit: Int = 32,
    onFrame: @escaping @MainActor @Sendable (SemanticFrame) -> Void,
    onClipboardWrite: (@MainActor @Sendable (String) -> Bool)? = nil
  ) {
    self.frameHistoryLimit = max(1, frameHistoryLimit)
    frameHandler = { frame in
      Task { @MainActor in
        onFrame(frame)
      }
    }
    clipboardWriter = onClipboardWrite
    state = Mutex(
      NativeRasterHostState(
        surfaceSize: surfaceSize,
        renderStyle: .init(
          appearance: appearance,
          theme: theme
        ),
        cellPixelSize: nil,
        pointerInputCapabilities: .cellOnly,
        nextFrameSequence: 0
      )
    )
  }

  public func updateSurfaceSize(
    _ surfaceSize: CellSize
  ) {
    state.withLock { state in
      state.surfaceSize = surfaceSize
    }
  }

  public func updateAppearance(
    _ appearance: TerminalAppearance
  ) {
    state.withLock { state in
      state.renderStyle.appearance = appearance
    }
  }

  public func updateTheme(
    _ theme: Theme?
  ) {
    state.withLock { state in
      state.renderStyle.theme = theme
    }
  }

  public func updateStyle(
    _ style: TerminalRenderStyle
  ) {
    state.withLock { state in
      state.renderStyle = style
    }
  }

  public func updateSurfaceCapabilities(
    cellPixelSize: PixelSize?,
    pointerInputCapabilities: PointerInputCapabilities
  ) {
    state.withLock { state in
      state.cellPixelSize = cellPixelSize
      state.pointerInputCapabilities = pointerInputCapabilities
    }
  }

  @discardableResult
  @MainActor
  public func writeClipboard(_ text: String) throws -> Bool {
    guard let clipboardWriter else { throw ClipboardFailure(.noClipboard) }
    return clipboardWriter(text)
  }

  public func waitForFrame(
    matching predicate: @escaping @Sendable (SemanticFrame) -> Bool = { _ in true }
  ) async -> SemanticFrame {
    if let frame = state.withLock({ state in state.frames.first(where: predicate) }) {
      return frame
    }

    return await withCheckedContinuation { continuation in
      let immediate = state.withLock { state -> SemanticFrame? in
        if let frame = state.frames.first(where: predicate) {
          return frame
        }
        state.frameWaiters.append(
          HostedFrameWaiter(
            predicate: predicate,
            continuation: continuation
          )
        )
        return nil
      }
      if let immediate {
        continuation.resume(returning: immediate)
      }
    }
  }

  public func waitForSurface(
    matching predicate: @escaping @Sendable (RasterSurface) -> Bool = { _ in true }
  ) async -> RasterSurface {
    let frame = await waitForFrame { frame in
      predicate(frame.raster)
    }
    return frame.raster
  }

  public func waitForFrames(
    matching predicate: @escaping @Sendable ([SemanticFrame]) -> Bool
  ) async -> [SemanticFrame] {
    if let frames = state.withLock({ state -> [SemanticFrame]? in
      predicate(state.frames) ? state.frames : nil
    }) {
      return frames
    }

    return await withCheckedContinuation { continuation in
      let immediate = state.withLock { state -> [SemanticFrame]? in
        if predicate(state.frames) {
          return state.frames
        }
        state.frameSequenceWaiters.append(
          HostedFrameSequenceWaiter(
            predicate: predicate,
            continuation: continuation
          )
        )
        return nil
      }
      if let immediate {
        continuation.resume(returning: immediate)
      }
    }
  }

  @discardableResult
  public func present(
    _ surface: RasterSurface
  ) throws -> HostOutputMetrics {
    let sequence = state.withLock { state in
      let sequence = state.nextFrameSequence
      state.nextFrameSequence = sequence.next
      return sequence
    }
    return try present(
      SemanticFrame(
        sequence: sequence,
        raster: surface,
        semantics: .init(),
        focusedIdentity: nil
      )
    )
  }

  private func submit(
    _ frame: SemanticFrame
  ) {
    let (frameContinuations, sequenceContinuations, framesSnapshot) = state.withLock { state in
      if frame.sequence >= state.nextFrameSequence {
        state.nextFrameSequence = frame.sequence.next
      }
      state.frames.append(frame)
      if state.frames.count > frameHistoryLimit {
        state.frames.removeFirst(state.frames.count - frameHistoryLimit)
      }

      var frameContinuations: [CheckedContinuation<SemanticFrame, Never>] = []
      var sequenceContinuations: [CheckedContinuation<[SemanticFrame], Never>] = []
      state.frameWaiters.removeAll { waiter in
        guard waiter.predicate(frame) else {
          return false
        }
        frameContinuations.append(waiter.continuation)
        return true
      }
      state.frameSequenceWaiters.removeAll { waiter in
        guard waiter.predicate(state.frames) else {
          return false
        }
        sequenceContinuations.append(waiter.continuation)
        return true
      }
      return (frameContinuations, sequenceContinuations, state.frames)
    }
    for continuation in frameContinuations {
      continuation.resume(returning: frame)
    }
    for continuation in sequenceContinuations {
      continuation.resume(returning: framesSnapshot)
    }
    frameHandler(frame)
  }
}

@_spi(Testing)
extension NativeRasterHost: SemanticFrameHost {
  @discardableResult
  public func present(_ frame: SemanticFrame) throws -> HostOutputMetrics {
    var prepared = frame
    prepared.raster.imageAttachments = imageBlendCompositor.orderedAttachments(
      in: frame.raster, fallbackBackground: appearance.backgroundColor)
    submit(prepared)
    return HostOutputMetrics.rasterHostMetrics(
      for: frame.raster,
      damage: frame.rasterDamage
    )
  }
}
