import SwiftTUIRuntime

/// A tagged inbound event from the client side of a WebHost scene channel.
///
/// A raw `[UInt8]` chunk stream lost the one fact the reader needs: *which
/// connection* produced each chunk. Without it, a reconnecting client's bytes
/// could be appended onto the previous client's partial record inside the
/// parser, and a callback arriving late from a closed client could mutate the
/// session that replaced it.
package enum WebHostInboundEvent: Sendable {
  case connectionOpened(token: UInt64)
  case bytes(token: UInt64, [UInt8])
  case connectionClosed(token: UInt64)
  case shutdown
}

/// One inbound chunk that was refused, and why.
package struct WebHostDiscardedInboundChunk: Equatable, Sendable {
  package enum Reason: String, Equatable, Sendable {
    /// The chunk's connection had already been superseded when it arrived.
    case staleAtIngress = "stale-at-ingress"
    /// The chunk arrived on the then-current connection but was still queued
    /// when that connection was superseded.
    case staleAtConsumption = "stale-at-consumption"
    /// A partial record the parser still held when a new connection opened.
    case connectionBoundary = "connection-boundary"
    /// The channel had already shut down.
    case terminal
  }

  package var token: UInt64
  package var bytes: [UInt8]
  package var reason: Reason

  package init(
    token: UInt64,
    bytes: [UInt8],
    reason: Reason
  ) {
    self.token = token
    self.bytes = bytes
    self.reason = reason
  }
}

/// The channel's observable state, consumed as an interval by tests and the
/// conformance oracle: counters and record logs reset on read, gauges do not.
package struct WebHostChannelObservations: Sendable {
  package var suppressedSurfaceRecords: [[UInt8]]
  package var discardedInboundChunks: [WebHostDiscardedInboundChunk]
  package var detachedNonSurfaceBacklogCount: Int
  package var detachedNonSurfaceBacklogBytes: Int
  package var refreshRequestCount: Int
  package var capsProcessedCount: Int
  package var ignoredStaleCallbackCount: Int
  package var currentToken: UInt64?
  package var lastIssuedToken: UInt64
  package var phase: WebHostSceneChannel.Phase
  package var sceneInputFinished: Bool
}

/// The scene's byte channel: one long-lived scene input stream, and a client
/// connection that comes and goes beneath it.
///
/// Three properties are load-bearing and each replaced a defect:
///
/// 1. **Detached output drops surface records.** A surface record buffered
///    while no client is attached is worthless to whoever attaches next — a
///    delta names a baseline the fresh decoder does not have, and even a full
///    frame belongs to the encoding epoch that ended with the old client. The
///    backlog therefore retains only non-surface records (clipboard, runtime
///    issues), bounded, and is flushed in order on attach. Blank beats stale.
/// 2. **A client close is connection-local.** It transitions the channel to
///    detached but must never finish the scene-wide input continuation:
///    finishing it terminates `WebSocketInputReader` for good, so a
///    reattaching client's capability declaration could never be read and the
///    session could never leave its pre-capabilities phase. Only
///    `shutdown()` finishes scene input.
/// 3. **Every connection carries a monotonically increasing token.** Input,
///    close, and capability callbacks are accepted only while their token
///    still names the current connection, so a late callback from a replaced
///    client cannot detach, activate, or inject input into its successor.
package actor WebHostSceneChannel: WebHostByteSink, WebHostByteSource {
  /// Where a connection stands relative to its capability declaration.
  ///
  /// A newly attached client is *pre-capabilities*: it receives non-surface
  /// records immediately, but every surface record is dropped until its
  /// declaration re-anchors the encoder, because anything sent earlier belongs
  /// to the previous epoch.
  package enum Phase: String, Equatable, Sendable {
    case detached
    case preCapabilities = "pre-capabilities"
    case active
    case terminal
  }

  /// Cap on records retained while detached. Surface records never enter this
  /// backlog, so it bounds clipboard and runtime-issue records only. At the
  /// cap a new record is refused explicitly; accepted controls stay FIFO.
  package static let detachedNonSurfaceBacklogLimit = 32

  private static let surfaceRecordPrefix = Array("\u{001E}surface:".utf8)

  private nonisolated let inboundQueue = WebHostIngressQueue<WebHostInboundEvent>()
  private let issues = WebHostIssues()
  package nonisolated var ingressSnapshot: WebHostIngressQueue<WebHostInboundEvent>.Snapshot {
    inboundQueue.snapshot
  }
  package private(set) var socketIngressSnapshot:
    WebHostIngressQueue<WebHostSocketMessage>.Snapshot?
  package struct IngressObservation: Sendable {
    package var currentToken: UInt64?
    package var activeReceiveTasks: Int
    package var socket: WebHostIngressQueue<WebHostSocketMessage>.Snapshot?
  }
  private var ingressObserver: (@Sendable (IngressObservation) -> Void)?
  package func observeIngress(_ observer: (@Sendable (IngressObservation) -> Void)?) {
    ingressObserver = observer
    publishIngressObservation()
  }
  private func publishIngressObservation() {
    ingressObserver?(
      .init(
        currentToken: currentToken, activeReceiveTasks: receiveTasks.count,
        socket: socketIngressSnapshot))
  }

  package func recordSocketIngress(_ snapshot: WebHostIngressQueue<WebHostSocketMessage>.Snapshot) {
    socketIngressSnapshot = snapshot
    publishIngressObservation()
  }

  private var outputContinuation: AsyncStream<WebHostSocketMessage>.Continuation?
  private var waitsForSocketWrites = false
  private var closeSocket: (@Sendable () -> Void)?
  private var outputBudget = WebHostOutboundBudget()
  private var outputWaiters: [CheckedContinuation<Void, any Error>?] = []
  private var detachedBudget = WebHostOutboundBudget()
  private var detachedNonSurfaceBacklog: [[UInt8]] = []
  private var phase: Phase = .detached
  private var currentLease: InputConnectionLease?
  private var currentToken: UInt64?
  private var lastIssuedToken: UInt64 = 0
  private var sceneInputFinished = false
  private var receiveTasks: [UInt64: Task<Void, Never>] = [:]
  private var processedInboundCallbacks: UInt64 = 0
  private var yieldedInboundEvents: UInt64 = 0
  private var yieldedOutputRecords: UInt64 = 0
  private var inboundCallbackWaiters:
    [(target: UInt64, continuation: CheckedContinuation<Void, Never>)] = []

  /// Only the deterministic conformance harnesses need byte-level evidence.
  /// Discarded fragments can contain passwords even without a record prefix.
  private let capturesTestRecords: Bool
  private var suppressedSurfaceRecords: [[UInt8]] = []
  private var suppressionBudget = WebHostOutboundBudget()
  private var discardedInboundChunks: [WebHostDiscardedInboundChunk] = []
  private var discardedInboundBudget = WebHostOutboundBudget()
  private var refreshRequestCount = 0
  private var capsProcessedCount = 0
  private var ignoredStaleCallbackCount = 0

  package init(capturesTestRecords: Bool = false) {
    self.capturesTestRecords = capturesTestRecords
  }

  package nonisolated func inboundEvents() -> AsyncStream<WebHostInboundEvent> {
    inboundQueue.stream()
  }

  package func inputLease(for token: UInt64) -> InputConnectionLease? {
    token == currentToken ? currentLease : nil
  }

  package func currentConnectionToken() -> UInt64? {
    currentToken
  }

  /// Non-consuming: reading a gauge must not clear the interval counters
  /// `consumeObservations()` owns.
  package func lastIssuedConnectionToken() -> UInt64 {
    lastIssuedToken
  }

  /// Monotonic count of client messages this channel has handled.
  ///
  /// A deterministic synchronization point for tests: a client message travels
  /// a real receive task, so "has it been handled yet" cannot be answered by a
  /// fixed number of task yields — under load that budget is a coin flip. Read
  /// this to capture a baseline, then await `waitForProcessedInboundCallbacks`.
  package func processedInboundCallbackCount() -> UInt64 {
    processedInboundCallbacks
  }

  /// Suspends until this channel has handled at least `target` client messages.
  ///
  /// The signal half of the gauge above, and the reason no caller has to poll:
  /// a waiter is resumed by `receive` itself. Polling would be worse than slow,
  /// it would be wrong — `Task.yield()` re-enqueues the waiter without freeing
  /// its thread, so a turn budget can expire while the receive task has not run
  /// once, and the caller would conclude "not handled" about a live message.
  ///
  /// `shutdown()` resumes every outstanding waiter: after it, no further
  /// callback can arrive, so suspending on one would strand the caller.
  package func waitForProcessedInboundCallbacks(
    atLeast target: UInt64
  ) async {
    guard processedInboundCallbacks < target, phase != .terminal else {
      return
    }
    await withCheckedContinuation { continuation in
      inboundCallbackWaiters.append((target: target, continuation: continuation))
    }
  }

  private func resumeMaturedInboundCallbackWaiters() {
    guard !inboundCallbackWaiters.isEmpty else {
      return
    }
    let matured = inboundCallbackWaiters.filter { processedInboundCallbacks >= $0.target }
    inboundCallbackWaiters.removeAll { processedInboundCallbacks >= $0.target }
    for waiter in matured {
      waiter.continuation.resume()
    }
  }

  /// Monotonic count of tagged events yielded onto the scene input stream.
  ///
  /// The second half of the same deterministic story as
  /// `processedInboundCallbackCount()`: a consumer that buffers this stream can
  /// tell whether an event it has not seen yet is still in flight, instead of
  /// guessing from a turn budget.
  package func yieldedInboundEventCount() -> UInt64 {
    yieldedInboundEvents
  }

  /// Monotonic count of data records yielded onto a client's output stream.
  ///
  /// The output-direction twin of `yieldedInboundEventCount()`. A consumer that
  /// records deliveries on its own task cannot otherwise distinguish "nothing
  /// was delivered" from "the delivery has not been picked up yet", and a turn
  /// budget is not a bound on that: `Task.yield()` re-enqueues without freeing
  /// the thread, so thousands of turns can pass in milliseconds while the
  /// consuming task never runs. This gauge is the condition to wait on instead.
  ///
  /// Counts data records only. Close messages are transport framing, and
  /// suppressed or detached-dropped surface records are never yielded at all.
  package func yieldedOutputRecordCount() -> UInt64 {
    yieldedOutputRecords
  }

  package func recordDiscardedInboundChunk(
    _ chunk: WebHostDiscardedInboundChunk
  ) {
    guard capturesTestRecords else { return }
    if discardedInboundBudget.admit(chunk.bytes.count) { discardedInboundChunks.append(chunk) }
  }

  package func send(
    _ bytes: [UInt8]
  ) async throws {
    try await send(bytes, connectionToken: nil)
  }

  package func send(_ bytes: [UInt8], connectionToken: UInt64?) async throws {
    if let connectionToken, connectionToken != currentToken {
      throw WebHostByteSinkError.connectionReplaced
    }
    switch phase {
    case .terminal:
      return
    case .detached:
      guard !Self.isSurfaceRecord(bytes) else {
        return
      }
      guard detachedBudget.admit(bytes.count) else {
        throw WebHostByteSinkError.outboundBacklogExceeded
      }
      detachedNonSurfaceBacklog.append(bytes)
    case .preCapabilities:
      guard !Self.isSurfaceRecord(bytes) else {
        // Observed as suppression, never as delivery: the record belongs to
        // the epoch that ended with the previous client.
        // Diagnostics must not become another unbounded outbound byte queue.
        if capturesTestRecords, suppressionBudget.admit(bytes.count) {
          suppressedSurfaceRecords.append(bytes)
        }
        return
      }
      try await sendOutput(bytes)
    case .active:
      // Untagged pre-declaration frames must not enter a newly active socket.
      if waitsForSocketWrites, connectionToken == nil, Self.isSurfaceRecord(bytes) { return }
      try await sendOutput(bytes)
    }
  }

  private func sendOutput(_ bytes: [UInt8]) async throws {
    guard waitsForSocketWrites, let token = currentToken else {
      guard yieldOutput(bytes) else { throw WebHostByteSinkError.outboundBacklogExceeded }
      return
    }
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      try await withCheckedThrowingContinuation { continuation in
        guard yieldOutput(bytes, waiter: continuation) else {
          continuation.resume(throwing: WebHostByteSinkError.outboundBacklogExceeded)
          return
        }
      }
    } onCancel: {
      Task { await self.disconnect(connectionToken: token) }
    }
  }

  /// Acknowledged only after the socket writer completes the whole record.
  /// A stale writer cannot release a successor connection's budget/waiter.
  package func completeOutput(token: UInt64, byteCount: Int, succeeded: Bool) {
    guard token == currentToken, waitsForSocketWrites, !outputWaiters.isEmpty else { return }
    let waiter = outputWaiters.removeFirst()
    outputBudget.release(byteCount)
    if succeeded {
      waiter?.resume()
    } else {
      waiter?.resume(throwing: WebHostByteSinkError.sendDidNotComplete)
      disconnectCurrentConnection(token: token)
    }
  }

  package func disconnect(connectionToken: UInt64?) async {
    disconnectCurrentConnection(token: connectionToken)
  }

  package func inputOverloaded(token: UInt64) {
    guard token == currentToken else { return }
    issues.reportRejection(.inputFlood)
    inboundQueue.discardBuffered()
    disconnectCurrentConnection(token: token)
  }

  private func disconnectCurrentConnection(token: UInt64?) {
    guard let token, token == currentToken else { return }
    outputContinuation?.yield(.close(code: 1013, reason: "Connection backlog or write failure."))
    // A write may already be partial. Abort the descriptor before any new
    // record can be written; finishing only the AsyncStream cannot wake it.
    closeSocket?()
    detachCurrentConnection(token: token)
  }

  /// The one place a data record reaches a client, so the delivery gauge cannot
  /// drift from what was actually yielded.
  @discardableResult
  private func yieldOutput(
    _ bytes: [UInt8],
    waiter: CheckedContinuation<Void, any Error>? = nil
  ) -> Bool {
    guard let outputContinuation else {
      return false
    }
    guard bytes.count <= WebHostOutboundBudget.byteLimit,
      !waitsForSocketWrites || outputBudget.admit(bytes.count)
    else {
      disconnectCurrentConnection(token: currentToken)
      return false
    }
    if waitsForSocketWrites { outputWaiters.append(waiter) }
    if case .enqueued = outputContinuation.yield(.data(bytes)) {
      yieldedOutputRecords += 1
      return true
    } else {
      // Refused or terminated: never drop an admitted delta and keep going.
      if waitsForSocketWrites {
        _ = outputWaiters.popLast()
        outputBudget.release(bytes.count)
      }
      disconnectCurrentConnection(token: currentToken)
      return false
    }
  }

  package func attach(
    client: AsyncStream<WebHostSocketMessage>,
    waitsForSocketWrites: Bool = false
  ) -> AsyncStream<WebHostSocketMessage> {
    guard phase != .terminal else {
      return AsyncStream { $0.finish() }
    }

    if let previous = outputContinuation {
      previous.yield(.normalClose)
      previous.finish()
      outputContinuation = nil
    }
    failOutputWaiters()
    // Stop a replaced socket's reader too; already queued callbacks retain
    // their old token and are still refused by the reader.
    closeSocket?()
    closeSocket = nil
    self.waitsForSocketWrites = waitsForSocketWrites

    lastIssuedToken += 1
    let token = lastIssuedToken
    currentLease?.retire()
    currentLease = InputConnectionLease()
    currentToken = token
    phase = .preCapabilities

    return AsyncStream(bufferingPolicy: .bufferingOldest(WebHostOutboundBudget.recordLimit)) {
      continuation in
      outputContinuation = continuation
      yieldInbound(.connectionOpened(token: token))
      for bytes in detachedNonSurfaceBacklog {
        yieldOutput(bytes)
      }
      detachedNonSurfaceBacklog.removeAll(keepingCapacity: true)
      detachedBudget = WebHostOutboundBudget()

      // The receive loop deliberately outlives detachment. Bytes already in
      // flight when a client is replaced still have to reach the reader tagged
      // with their originating connection, or they vanish silently instead of
      // being refused — and "refused, with a reason" is the whole point of the
      // tagged stream. The task ends when the client stream finishes, and
      // `shutdown()` cancels whatever is left.
      // This `Task` inherits the channel's actor isolation, so both calls are
      // same-actor and take no `await`. The `onTermination` closure below is a
      // different story: it is not isolated, so its call does.
      let task = Task {
        for await message in client {
          self.receive(message, token: token)
        }
        self.connectionDidEnd(token: token)
        self.receiveTasks.removeValue(forKey: token)
        self.publishIngressObservation()
      }
      receiveTasks[token] = task
      publishIngressObservation()

      continuation.onTermination = { _ in
        Task {
          await self.connectionDidEnd(token: token)
        }
      }
    }
  }

  package func attachSocket(
    client: AsyncStream<WebHostSocketMessage>,
    onDisconnect: @escaping @Sendable () -> Void
  ) -> (output: AsyncStream<WebHostSocketMessage>, token: UInt64?) {
    let output = attach(client: client, waitsForSocketWrites: true)
    if currentToken != nil {
      closeSocket = onDisconnect
    } else {
      // Admission can fail during attach itself, before the callback exists.
      onDisconnect()
    }
    return (output, currentToken)
  }

  /// Applies a client's capability declaration, or refuses it.
  ///
  /// One atomic actor step, in this order: the token must still name the
  /// current connection and that connection must still be pre-capabilities;
  /// then the encoder re-anchors, the session becomes surface-active, and a
  /// refresh is requested so the first deliverable surface record is a
  /// post-declaration keyframe. Because `send` is isolated to the same actor,
  /// no surface record can slip between the re-anchor and the activation.
  @discardableResult
  package func applyCapabilities(
    token: UInt64,
    reanchor: @Sendable () -> Void,
    requestRefresh: @Sendable () -> Void
  ) -> Bool {
    guard token == currentToken else {
      ignoredStaleCallbackCount += 1
      return false
    }
    guard phase == .preCapabilities else {
      // A second declaration on the same connection is not an epoch: the
      // client declares once, before any surface record is deliverable.
      return false
    }
    reanchor()
    phase = .active
    capsProcessedCount += 1
    requestRefresh()
    refreshRequestCount += 1
    return true
  }

  /// The sole terminal transition, and idempotent.
  ///
  /// Every `WebHostServerSession.stop()` path must reach this before or with
  /// the server stop, or the reader and output tasks outlive the session.
  package func shutdown() {
    guard phase != .terminal else {
      return
    }
    phase = .terminal
    currentLease?.retire()
    currentLease = nil
    currentToken = nil
    outputContinuation?.yield(.normalClose)
    outputContinuation?.finish()
    outputContinuation = nil
    failOutputWaiters()
    closeSocket?()
    closeSocket = nil
    detachedNonSurfaceBacklog.removeAll(keepingCapacity: true)
    detachedBudget = WebHostOutboundBudget()
    for task in receiveTasks.values {
      task.cancel()
    }
    receiveTasks.removeAll(keepingCapacity: true)
    publishIngressObservation()
    yieldInbound(.shutdown)
    inboundQueue.finish()
    sceneInputFinished = true
    let stranded = inboundCallbackWaiters
    inboundCallbackWaiters.removeAll()
    for waiter in stranded {
      waiter.continuation.resume()
    }
  }

  package func consumeObservations() -> WebHostChannelObservations {
    let observations = WebHostChannelObservations(
      suppressedSurfaceRecords: suppressedSurfaceRecords,
      discardedInboundChunks: discardedInboundChunks,
      detachedNonSurfaceBacklogCount: detachedNonSurfaceBacklog.count,
      detachedNonSurfaceBacklogBytes: detachedNonSurfaceBacklog.reduce(0) { $0 + $1.count },
      refreshRequestCount: refreshRequestCount,
      capsProcessedCount: capsProcessedCount,
      ignoredStaleCallbackCount: ignoredStaleCallbackCount,
      currentToken: currentToken,
      lastIssuedToken: lastIssuedToken,
      phase: phase,
      sceneInputFinished: sceneInputFinished
    )
    suppressedSurfaceRecords.removeAll(keepingCapacity: true)
    suppressionBudget = WebHostOutboundBudget()
    discardedInboundChunks.removeAll(keepingCapacity: true)
    discardedInboundBudget = WebHostOutboundBudget()
    refreshRequestCount = 0
    capsProcessedCount = 0
    ignoredStaleCallbackCount = 0
    return observations
  }

  private func receive(
    _ message: WebHostSocketMessage,
    token: UInt64
  ) {
    processedInboundCallbacks += 1
    defer { resumeMaturedInboundCallbackWaiters() }
    guard phase != .terminal else {
      if case .data(let bytes) = message {
        recordDiscardedInboundChunk(.init(token: token, bytes: bytes, reason: .terminal))
      }
      return
    }

    switch message {
    case .text(let text):
      // Stale bytes are still yielded, tagged: the reader is the one place
      // that knows whether a chunk was current when it arrived, and refusing
      // here would erase the distinction between the two staleness reasons.
      yieldInbound(.bytes(token: token, Array(text.utf8)))
    case .data(let bytes):
      yieldInbound(.bytes(token: token, bytes))
    case .close(let code, let reason):
      guard token == currentToken else {
        // A late close from a replaced client must not detach its successor.
        ignoredStaleCallbackCount += 1
        return
      }
      outputContinuation?.yield(.close(code: code, reason: reason))
      detachCurrentConnection(token: token)
    }
  }

  /// The connection's receive loop ended (stream finished or output
  /// terminated). Unlike an explicit close message this is ordinary teardown,
  /// so retiring an already-retired token is silent rather than an ignored
  /// stale callback.
  private func connectionDidEnd(
    token: UInt64
  ) {
    guard phase != .terminal, token == currentToken else {
      return
    }
    detachCurrentConnection(token: token)
  }

  private func detachCurrentConnection(
    token: UInt64
  ) {
    currentLease?.retire()
    currentLease = nil
    currentToken = nil
    phase = .detached
    publishIngressObservation()
    outputContinuation?.finish()
    outputContinuation = nil
    failOutputWaiters()
    closeSocket = nil
    yieldInbound(.connectionClosed(token: token))
  }

  private func failOutputWaiters() {
    for waiter in outputWaiters {
      waiter?.resume(throwing: WebHostByteSinkError.sendDidNotComplete)
    }
    outputWaiters.removeAll()
    outputBudget = WebHostOutboundBudget()
  }

  private func yieldInbound(
    _ event: WebHostInboundEvent
  ) {
    yieldedInboundEvents += 1
    let bytes: Int
    if case .bytes(_, let payload) = event { bytes = payload.count } else { bytes = 0 }
    guard inboundQueue.offer(event, bytes: bytes) else {
      // Overload retires the lease before clearing queued input. Nothing from
      // this connection can reach the runtime after reconnect.
      if !inboundQueue.isFinished { issues.reportRejection(.inputFlood) }
      inboundQueue.discardBuffered()
      disconnectCurrentConnection(token: currentToken)
      return
    }
  }

  private static func isSurfaceRecord(
    _ bytes: [UInt8]
  ) -> Bool {
    bytes.count >= surfaceRecordPrefix.count
      && bytes.starts(with: surfaceRecordPrefix)
  }
}
