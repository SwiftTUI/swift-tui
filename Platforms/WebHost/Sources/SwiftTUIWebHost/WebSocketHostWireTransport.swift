@_spi(Host) import SwiftTUIRuntime
import Synchronization

package protocol WebHostByteSink: Sendable {
  func send(_ bytes: [UInt8]) async throws
  func send(_ bytes: [UInt8], connectionToken: UInt64?) async throws
  func disconnect(connectionToken: UInt64?) async
}

extension WebHostByteSink {
  package func send(_ bytes: [UInt8], connectionToken: UInt64?) async throws {
    try await send(bytes)
  }

  package func disconnect(connectionToken: UInt64?) async {}
}

package enum WebHostByteSinkError: Error, Equatable, Sendable, CustomStringConvertible {
  case sendFailed(String)
  /// Another client took the place of the one that the record was for.
  case connectionReplaced
  case sendDidNotComplete
  case sendTimedOut
  case outboundBacklogExceeded

  package var description: String {
    switch self {
    case .sendFailed(let message):
      return "WebHost byte sink failed: \(message)"
    case .connectionReplaced:
      return "WebHost connection was replaced."
    case .sendDidNotComplete:
      return "WebHost byte sink did not complete."
    case .sendTimedOut:
      return "WebHost byte sink timed out."
    case .outboundBacklogExceeded:
      return
        "WebHost outbound backlog exceeded 32 records or \(WebHostOutboundBudget.byteLimit) bytes; reconnect required."
    }
  }
}

package final class WebSocketHostWireTransport: LayoutConfigurationHost, BrowserEditingHost,
  RasterHost,
  ClipboardWritingHost,
  SemanticFrameHost, Sendable
{
  private struct State: Sendable {
    var isConnected = false
    var geometryRevision: HostGeometryRevision = 0
    var geometrySessionToken: UInt64 = 0
    var surfaceSize: CellSize
    var renderStyle: TerminalRenderStyle
    var cellPixelSize: PixelSize?
    var pointerInputCapabilities: PointerInputCapabilities
    var encodingState: HostWireEncodingState
    var wireCapabilities: HostWireCapabilities
    var connectionToken: UInt64?
    var inputLease: InputConnectionLease?
    var encodingGeneration: UInt64 = 0
    /// The most recent frame presented to this transport, retained so a
    /// reconnecting client can be given a keyframe without waiting for the app
    /// to produce one. An idle app produces none, and the pre-capabilities
    /// session deliberately drops everything sent before the declaration, so
    /// without this the reconnecting client would stay blank.
    var lastPresentedFrame: RetainedFrame?
    /// The client's last `pointer:panning=` declaration, kept apart from
    /// `pointerInputCapabilities` so a resize (which recomputes precision from
    /// fresh cell metrics) cannot discard it.
    var supportsScrollPanning = false
  }

  private enum RetainedFrame: Sendable {
    case raster(RasterSurface)
    case semantic(SemanticFrame)
  }

  private let state: Mutex<State>
  private let pump: ByteSinkPump
  private let announcesDebugBuild: Bool

  /// - Parameter announcesDebugBuild: Whether the page learns that the
  ///   application is a debug build, and so shows its runtime issues.
  package init(
    surfaceSize: CellSize,
    sink: any WebHostByteSink,
    renderStyle: TerminalRenderStyle = .init(appearance: .fallback),
    announcesDebugBuild: Bool = false,
    sendTimeoutNanoseconds: UInt64 = 10_000_000_000
  ) {
    self.announcesDebugBuild = announcesDebugBuild
    self.pump = ByteSinkPump(sink: sink, sendTimeoutNanoseconds: sendTimeoutNanoseconds)
    state = Mutex(
      State(
        surfaceSize: HostWireBudget.initialSize(surfaceSize),
        renderStyle: renderStyle,
        cellPixelSize: nil,
        pointerInputCapabilities: .cellOnly,
        encodingState: HostWireCapabilities().negotiatedEncodingState(
          announcesDebugBuild: announcesDebugBuild),
        wireCapabilities: HostWireCapabilities(),
        lastPresentedFrame: nil
      )
    )
  }

  /// The client's declared wire capabilities (`caps:` control record;
  /// absence keeps the defaults — today's bytes).
  package var wireCapabilities: HostWireCapabilities {
    state.withLock(\.wireCapabilities)
  }

  package var browserEditingConnection: BrowserEditingConnection? {
    state.withLock { state in
      guard state.isConnected, state.wireCapabilities.editingInputV2,
        let lease = state.inputLease, lease.isCurrent
      else { return nil }
      return .init(lease: lease, convention: state.wireCapabilities.editingConvention)
    }
  }

  /// Declaring capabilities marks a fresh client connection: the browser
  /// client sends `caps:` exactly once, first, per socket, so its arrival
  /// re-anchors the cross-connection encoding state — the next frame is a
  /// full keyframe with image payloads re-transmitted (the F55 reload
  /// defect), and delta emission is negotiated from the declaration (a
  /// client that declares delta acceptance receives `deltaRows` records
  /// for steady frames; undeclared clients keep today's full frames, byte
  /// for byte).
  ///
  /// Ingress lifecycle: once per connection, before any surface record is
  /// deliverable. `WebHostSceneChannel.applyCapabilities` owns the gate — it
  /// accepts a declaration only from the current connection while that
  /// connection is still pre-capabilities, then re-anchors here, marks the
  /// session surface-active, and requests a refresh. A second declaration on
  /// the same connection is not a new epoch.
  package func declareCapabilities(
    _ capabilities: HostWireCapabilities,
    connectionToken: UInt64? = nil,
    inputLease: InputConnectionLease? = nil
  ) {
    state.withLock { state in
      state.isConnected = true
      state.wireCapabilities = capabilities
      state.encodingState = capabilities.negotiatedEncodingState(
        announcesDebugBuild: announcesDebugBuild)
      state.connectionToken = connectionToken
      state.inputLease = inputLease
      state.geometryRevision = 0
      state.geometrySessionToken = connectionToken ?? 0
      pump.beginConnection(connectionToken: connectionToken)
      state.encodingGeneration = pump.generation
    }
  }

  /// Retire queued pointer events as soon as a new socket opens, before its caps arrive.
  /// Returns whether a previous editor session needs a retirement wake.
  @discardableResult
  package func beginGeometrySession(_ token: UInt64) -> Bool {
    state.withLock { state in
      let retiredEditor = state.isConnected && state.wireCapabilities.editingInputV2
      state.isConnected = false
      state.inputLease = nil
      state.geometrySessionToken = token
      state.geometryRevision = 0
      state.supportsScrollPanning = false
      state.pointerInputCapabilities = Self.pointerInputCapabilities(
        for: state.cellPixelSize, supportsScrollPanning: false)
      return retiredEditor
    }
  }

  package var isConnected: Bool { state.withLock(\.isConnected) }

  @discardableResult
  package func endGeometrySession(_ token: UInt64) -> Bool {
    state.withLock { state in
      guard state.geometrySessionToken == token else { return false }
      let retiredEditor = state.isConnected && state.wireCapabilities.editingInputV2
      state.isConnected = false
      state.inputLease = nil
      state.geometrySessionToken = 0
      state.geometryRevision = 0
      return retiredEditor
    }
  }

  package func requestResync(
    _ request: HostWireResyncRequest
  ) {
    state.withLock { state in
      state.encodingState.requestResync(request)
    }
  }

  /// Re-encodes and sends the most recently presented frame, if there is one.
  ///
  /// Called by the channel immediately after a capability declaration
  /// re-anchors the encoding state, so the record produced here is a full
  /// keyframe in the new epoch — the first surface record the reconnecting
  /// client is allowed to receive. A no-op before the first present.
  package func requestSurfaceRefresh() {
    state.withLock { state in
      guard let retained = state.lastPresentedFrame else {
        return
      }
      guard prepareEncoding(&state) else { return }
      let background = state.renderStyle.appearance.backgroundColor
      let bytes: [UInt8]
      switch retained {
      case .raster(let surface):
        bytes = Array(
          HostWireFrameEncoder.encode(
            surface,
            damage: nil,
            fallbackBackground: background,
            state: &state.encodingState
          ).utf8)
      case .semantic(var frame):
        Self.scopeToConnection(&frame, token: state.connectionToken, lease: state.inputLease)
        bytes = Array(
          HostWireFrameEncoder.encode(
            frame,
            fallbackBackground: background,
            state: &state.encodingState
          ).utf8)
      }
      pump.enqueue(
        bytes, connectionToken: state.connectionToken, generation: state.encodingGeneration,
        isSurface: true)
    }
  }

  package var surfaceSize: CellSize {
    state.withLock(\.surfaceSize)
  }

  package var appearance: TerminalAppearance {
    state.withLock(\.renderStyle.appearance)
  }

  package var theme: Theme? {
    state.withLock(\.renderStyle.theme)
  }

  package var cellPixelSize: PixelSize? {
    state.withLock(\.cellPixelSize)
  }

  package var pointerInputCapabilities: PointerInputCapabilities {
    state.withLock(\.pointerInputCapabilities)
  }

  package func captureHostLayoutConfiguration() -> HostLayoutConfiguration {
    state.withLock { state in
      HostLayoutConfiguration(
        size: state.surfaceSize, appearance: state.renderStyle.appearance,
        theme: state.renderStyle.theme, cellPixelSize: state.cellPixelSize,
        pointer: state.pointerInputCapabilities,
        geometry: HostGeometryStamp(
          session: state.geometrySessionToken, revision: state.geometryRevision),
        reduceMotion: state.renderStyle.reduceMotion,
        accessibilityPreferences: state.renderStyle.accessibilityPreferences
      )
    }
  }

  /// Refuse delayed, repeated or undeclared requests without mutating any layout input.
  @discardableResult
  package func updateGeometry(_ request: HostGeometryRequest, connectionToken: UInt64) -> Bool {
    state.withLock { state in
      guard state.wireCapabilities.geometryRevisions, request.revision > state.geometryRevision,
        state.connectionToken == connectionToken
      else { return false }
      state.geometryRevision = request.revision
      state.surfaceSize = request.size
      state.cellPixelSize = request.cellPixelSize
      state.pointerInputCapabilities = Self.pointerInputCapabilities(
        for: request.cellPixelSize, supportsScrollPanning: state.supportsScrollPanning
      )
      return true
    }
  }

  package func updateSurfaceSize(
    _ surfaceSize: CellSize,
    cellPixelSize: PixelSize? = nil
  ) {
    guard HostWireBudget.admits(surfaceSize) else { return }
    state.withLock { state in
      guard state.geometryRevision == 0 else { return }
      state.surfaceSize = surfaceSize
      state.cellPixelSize = cellPixelSize
      state.pointerInputCapabilities = Self.pointerInputCapabilities(
        for: cellPixelSize,
        supportsScrollPanning: state.supportsScrollPanning
      )
    }
  }

  /// Applies the client's `pointer:` paradigm declaration.
  ///
  /// Held apart from the wire capabilities on purpose: `caps:` describes what
  /// the *decoder* accepts and is a once-per-connection epoch marker, whereas
  /// this describes what the *device* is and may be re-declared at any time
  /// (a tablet docked to a mouse). See
  /// ``PointerInputCapabilities/supportsScrollPanning``.
  package func updatePointerCapabilities(
    supportsScrollPanning: Bool
  ) {
    state.withLock { state in
      state.supportsScrollPanning = supportsScrollPanning
      state.pointerInputCapabilities = Self.pointerInputCapabilities(
        for: state.cellPixelSize,
        supportsScrollPanning: supportsScrollPanning
      )
    }
  }

  package func updateStyle(
    _ style: TerminalRenderStyle
  ) {
    state.withLock { state in
      state.renderStyle = style
    }
  }

  @discardableResult
  @MainActor
  package func writeClipboard(_ text: String) throws -> Bool {
    let output = HostWireFrameEncoder.encodeClipboard(text)
    guard output != HostWireBudget.rejectionRecord else {
      throw ClipboardFailure(.overWireBudget, detail: "\(text.utf8.count) bytes")
    }
    return sendBytes(Array(output.utf8))
  }

  package func notifyRuntimeIssue(_ issue: RuntimeIssue) throws {
    if !sendBytes(Array(try HostWireFrameEncoder.encodeRuntimeIssue(issue).utf8)) {
      throw WebHostByteSinkError.outboundBacklogExceeded
    }
  }

  @discardableResult
  package func present(
    _ surface: RasterSurface
  ) throws -> HostOutputMetrics {
    let bytes = state.withLock { state -> [UInt8] in
      state.lastPresentedFrame = .raster(surface)
      guard prepareEncoding(&state) else { return [] }
      let bytes = Array(
        HostWireFrameEncoder.encode(
          surface,
          damage: nil,
          fallbackBackground: state.renderStyle.appearance.backgroundColor,
          state: &state.encodingState
        ).utf8
      )
      return pump.enqueue(
        bytes, connectionToken: state.connectionToken, generation: state.encodingGeneration,
        isSurface: true)
        ? bytes : []
    }
    return .rasterHostMetrics(
      for: surface,
      damage: nil,
      bytesWritten: bytes.count
    )
  }

  @discardableResult
  package func present(_ frame: SemanticFrame) throws -> HostOutputMetrics {
    let bytes = state.withLock { state -> [UInt8] in
      var frame = frame
      Self.scopeToConnection(&frame, token: state.connectionToken, lease: state.inputLease)
      state.lastPresentedFrame = .semantic(frame)
      guard prepareEncoding(&state) else { return [] }
      let bytes = Array(
        HostWireFrameEncoder.encode(
          frame,
          fallbackBackground: state.renderStyle.appearance.backgroundColor,
          state: &state.encodingState
        ).utf8
      )
      return pump.enqueue(
        bytes, connectionToken: state.connectionToken, generation: state.encodingGeneration,
        isSurface: true)
        ? bytes : []
    }
    return .rasterHostMetrics(
      for: frame.raster,
      damage: frame.rasterDamage,
      bytesWritten: bytes.count
    )
  }

  /// Strips the session-scoped parts of a frame acquired for another
  /// connection. The geometry stamp and the accessibility acknowledgement
  /// both answer one connection: a reloaded page restarts its request IDs,
  /// so a previous page's acknowledgement would mark the new page's pending
  /// requests as already answered. The run loop drops its acknowledgement
  /// when it observes the new session; this covers frames acquired before
  /// that, including the retained frame a reconnect replays.
  private static func scopeToConnection(
    _ frame: inout SemanticFrame, token: UInt64?, lease: InputConnectionLease?
  ) {
    // Editing is negotiated independently of geometry. A geometry stamp may
    // be absent, and a new channel can reuse the same numeric session token.
    if lease?.isCurrent != true || frame.semantics.browserEditing?.client !== lease?.editingClient {
      frame.semantics.browserEditing = nil
    }
    guard frame.hostGeometryStamp?.session != token else { return }
    frame.hostGeometryStamp = nil
    frame.semantics.accessibilityActionResponse = nil
  }

  /// Suspends until every byte batch handed to the transport has been sent.
  ///
  /// Throws the most recent send failure not yet cleared by a successful
  /// send, if any. This is the awaitable completion signal callers use
  /// instead of blocking inside `present`.
  package func drain() async throws {
    await pump.waitUntilIdle()
    if let error = pump.currentError() {
      throw error
    }
  }

  package var outboundBacklog: WebHostOutboundBudget { pump.backlog }

  private static func pointerInputCapabilities(
    for cellPixelSize: PixelSize?,
    supportsScrollPanning: Bool
  ) -> PointerInputCapabilities {
    guard let cellPixelSize else {
      return PointerInputCapabilities(supportsScrollPanning: supportsScrollPanning)
    }
    return PointerInputCapabilities(
      precision: .subCell(
        source: .webPixels,
        metrics: CellPixelMetrics(
          width: cellPixelSize.width,
          height: cellPixelSize.height,
          source: .reported
        )
      ),
      supportsHover: true,
      supportsScrollPanning: supportsScrollPanning
    )
  }

  private func prepareEncoding(_ state: inout State) -> Bool {
    guard pump.canEnqueue(connectionToken: state.connectionToken) else { return false }
    let generation = pump.generation
    if state.encodingGeneration != generation {
      state.encodingState = state.wireCapabilities.negotiatedEncodingState(
        announcesDebugBuild: announcesDebugBuild)
      state.encodingGeneration = generation
    }
    return true
  }

  private func sendBytes(
    _ bytes: [UInt8]
  ) -> Bool {
    state.withLock { state in
      pump.enqueue(bytes, connectionToken: state.connectionToken)
    }
  }
}

/// A bounded FIFO. Capacity includes the active send. Overflow closes the
/// connection and refuses publication until a new capability declaration;
/// it never splices a newer delta into a stream with missing records.
private final class ByteSinkPump: Sendable {
  private struct Batch {
    var bytes: [UInt8]
    var connectionToken: UInt64?
    var generation: UInt64
    var isSurface: Bool
  }

  private enum DrainStep {
    case batch(Batch)
    case finished([CheckedContinuation<Void, Never>])
  }

  private struct State {
    var pending: [Batch] = []
    var budget = WebHostOutboundBudget()
    var generation: UInt64 = 0
    var overflowed = false
    var isDraining = false
    var lastError: WebHostByteSinkError?
    var idleWaiters: [CheckedContinuation<Void, Never>] = []
  }

  private let sink: any WebHostByteSink
  private let issues = WebHostIssues()
  private let sendTimeoutNanoseconds: UInt64
  private let state = Mutex(State())

  init(sink: any WebHostByteSink, sendTimeoutNanoseconds: UInt64) {
    self.sink = sink
    self.sendTimeoutNanoseconds = sendTimeoutNanoseconds
  }

  /// The most recent send failure not yet cleared by a successful send.
  func currentError() -> WebHostByteSinkError? {
    state.withLock(\.lastError)
  }

  var generation: UInt64 { state.withLock(\.generation) }

  var backlog: WebHostOutboundBudget { state.withLock(\.budget) }

  func beginConnection(connectionToken: UInt64?) {
    state.withLock { state in
      state.generation += 1
      // Unsent controls have no decoder baseline and have never reached a
      // socket. Preserve them across a capability boundary, including the
      // first declaration, instead of silently discarding clipboard/issues.
      state.pending = state.pending.compactMap { batch in
        if batch.isSurface {
          state.budget.release(batch.bytes.count)
          return nil
        }
        var retained = batch
        retained.connectionToken = connectionToken
        retained.generation = state.generation
        return retained
      }
      state.overflowed = false
      state.lastError = nil
    }
  }

  /// Check the record budget before encoding; byte admission follows once
  /// the encoded size is known. Presenting stays synchronous and does not block.
  func canEnqueue(connectionToken: UInt64?) -> Bool {
    let result = state.withLock { state -> (allowed: Bool, disconnect: Bool) in
      guard !state.overflowed else { return (false, false) }
      guard state.budget.records < WebHostOutboundBudget.recordLimit else {
        overflow(&state)
        return (false, true)
      }
      return (true, false)
    }
    if result.disconnect {
      issues.reportRejection(.outputBacklog)
      Task { await sink.disconnect(connectionToken: connectionToken) }
    }
    return result.allowed
  }

  @discardableResult
  func enqueue(
    _ bytes: [UInt8], connectionToken: UInt64?, generation: UInt64? = nil,
    isSurface: Bool = false
  ) -> Bool {
    var accepted = false
    var disconnect = false
    let shouldStartDrain = state.withLock { state -> Bool in
      guard !state.overflowed else { return false }
      if let generation, generation != state.generation { return false }
      guard state.budget.admit(bytes.count) else {
        overflow(&state)
        disconnect = true
        return false
      }
      accepted = true
      state.pending.append(
        Batch(
          bytes: bytes, connectionToken: connectionToken, generation: state.generation,
          isSurface: isSurface))
      guard !state.isDraining else { return false }
      state.isDraining = true
      return true
    }
    if shouldStartDrain {
      Task { await self.drain() }
    }
    if disconnect {
      issues.reportRejection(.outputBacklog)
      Task { await sink.disconnect(connectionToken: connectionToken) }
    }
    return accepted
  }

  private func discardPending(_ state: inout State) {
    for batch in state.pending { state.budget.release(batch.bytes.count) }
    state.pending.removeAll(keepingCapacity: false)
  }

  private func overflow(_ state: inout State) {
    state.overflowed = true
    state.lastError = .outboundBacklogExceeded
    discardPending(&state)
  }

  /// Suspends until the send queue is fully drained.
  func waitUntilIdle() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let isIdle = state.withLock { state -> Bool in
        if !state.isDraining, state.pending.isEmpty {
          return true
        }
        state.idleWaiters.append(continuation)
        return false
      }
      if isIdle {
        continuation.resume()
      }
    }
  }

  private func drain() async {
    while true {
      let step = state.withLock { state -> DrainStep in
        guard !state.pending.isEmpty else {
          state.isDraining = false
          defer { state.idleWaiters = [] }
          return .finished(state.idleWaiters)
        }
        return .batch(state.pending.removeFirst())
      }

      switch step {
      case .batch(let batch):
        do {
          try await sendWithTimeout(batch.bytes, connectionToken: batch.connectionToken)
          state.withLock { state in
            if batch.generation == state.generation, !state.overflowed {
              state.lastError = nil
            }
          }
        } catch let error as WebHostByteSinkError {
          // recovery-reported: webHost.sendFailed
          recordFailure(error, generation: batch.generation)
          await sink.disconnect(connectionToken: batch.connectionToken)
        } catch {
          // recovery-reported: webHost.sendFailed
          recordFailure(.sendFailed(String(describing: error)), generation: batch.generation)
          await sink.disconnect(connectionToken: batch.connectionToken)
        }
        state.withLock { $0.budget.release(batch.bytes.count) }
      case .finished(let waiters):
        for waiter in waiters {
          waiter.resume()
        }
        return
      }
    }
  }

  /// Records the failure and drops the queued batches behind it: they extend
  /// the encoding epoch the failed record broke, so delivering them would
  /// hand the decoder deltas against a baseline it never received. The next
  /// enqueue starts a fresh attempt.
  private func recordFailure(_ error: WebHostByteSinkError, generation: UInt64) {
    switch error {
    case .sendFailed(let cause): issues.reportFailedSend(cause)
    case .sendTimedOut: issues.reportRejection(.stalled)
    case .outboundBacklogExceeded: issues.reportRejection(.outputBacklog)
    // A browser leaves in the middle of a record when its page is closed.
    case .sendDidNotComplete, .connectionReplaced: break
    }
    state.withLock { state in
      guard generation == state.generation, !state.overflowed else { return }
      state.lastError = error
      discardPending(&state)
      state.generation += 1
    }
  }

  private func sendWithTimeout(_ bytes: [UInt8], connectionToken: UInt64?) async throws {
    let sink = self.sink
    let timeoutNanoseconds = sendTimeoutNanoseconds
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask {
        try await sink.send(bytes, connectionToken: connectionToken)
      }
      group.addTask {
        try await Task.sleep(nanoseconds: timeoutNanoseconds)
        throw WebHostByteSinkError.sendTimedOut
      }
      defer { group.cancelAll() }
      try await group.next()
    }
  }
}
