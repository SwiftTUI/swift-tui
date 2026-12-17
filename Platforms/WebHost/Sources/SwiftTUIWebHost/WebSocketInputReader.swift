import SwiftTUIRuntime
import SwiftTUIWASIHostWireBridge
import Synchronization

package protocol WebHostByteSource: Sendable {
  /// Inbound client bytes, tagged with the connection that produced them.
  func inboundEvents() -> AsyncStream<WebHostInboundEvent>
  /// The connection whose bytes may still be parsed and applied.
  func currentConnectionToken() async -> UInt64?
  func inputLease(for token: UInt64) async -> InputConnectionLease?
  func recordDiscardedInboundChunk(_ chunk: WebHostDiscardedInboundChunk) async
  func inputOverloaded(token: UInt64) async
}

/// Deterministic observation and barrier points for the reader's connection
/// isolation. Internal, `nil` by default in production, and reachable only by
/// constructing a reader directly — no parser or transport protocol grows a
/// testing requirement.
package struct WebSocketInputReaderTestHooks: Sendable {
  package enum ParsedRecordKind: Sendable {
    case caps
    case terminalInput
  }

  /// Reports the reader's actual parser ownership after every change.
  package var parserStateDidChange: (@Sendable (UInt64?, Int) -> Void)?
  /// Holds a parsed record immediately before its application-time token
  /// check, so a test can retire that connection in the gap.
  package var beforeApplyParsedRecord: (@Sendable (UInt64, ParsedRecordKind) async -> Void)?

  package init(
    parserStateDidChange: (@Sendable (UInt64?, Int) -> Void)? = nil,
    beforeApplyParsedRecord: (@Sendable (UInt64, ParsedRecordKind) async -> Void)? = nil
  ) {
    self.parserStateDidChange = parserStateDidChange
    self.beforeApplyParsedRecord = beforeApplyParsedRecord
  }
}

package struct WebSocketInputReaderLifecycle: Sendable {
  package var connectionOpened: @Sendable (UInt64) -> Void
  package var connectionClosed: @Sendable (UInt64) -> Void = { _ in }
  package var inputAllowed: @Sendable () -> Bool = { true }
}

/// Reads client bytes into scene input, owning parser state for exactly one
/// connection at a time.
///
/// Three refusals make a reconnect safe, and each is separately observable:
///
/// - **Before parsing.** A queued chunk whose connection is no longer current
///   is discarded rather than fed to the parser, so a chunk that was still in
///   flight when its client was replaced can never combine with the new
///   client's bytes.
/// - **At a connection boundary.** Opening a connection resets parser
///   fragments; a partial record left by the previous connection is discarded,
///   not completed by the successor's first chunk.
/// - **Before applying.** The token is checked again immediately before a
///   parsed capability declaration is applied or a parsed input event is
///   yielded, because the connection can retire while a record is in hand.
package final class WebSocketInputReader: ScopedInputReading, Sendable {
  private struct ReaderState {
    var parser = HostWireInputParser()
    /// The connection whose partial record the parser holds.
    var parserToken: UInt64?
    /// The most recently opened connection in the replayed event stream. This
    /// is what separates "was current when it arrived" from "was already
    /// superseded when it arrived" for a chunk that is stale by now.
    var streamToken: UInt64?
    var idleGeneration: UInt64 = 0
    var idleTask: Task<Void, Never>?
  }

  private let source: any WebHostByteSource
  private let controlHandler: @Sendable (HostWireInputControlMessage, UInt64) async -> Void
  private let connectionOpened: @Sendable (UInt64) -> Void
  private let connectionClosed: @Sendable (UInt64) -> Void
  private let inputAllowed: @Sendable () -> Bool
  private let hooks: WebSocketInputReaderTestHooks?
  private let sharedViewportRequired: Bool
  private let state = Mutex(ReaderState())
  private let issues = RuntimeIssueMailbox.current
  // Byte parsing and timeout delivery share one ordered lane. Connection
  // retirement remains independent so a suspended delivery cannot pin a lease.
  private let inputTail = Mutex<Task<Void, Never>?>(nil)

  private func enqueueInput(_ operation: @escaping @Sendable () async -> Void) async {
    let task = inputTail.withLock { tail in
      let previous = tail
      let next = Task {
        await previous?.value
        await operation()
      }
      tail = next
      return next
    }
    await task.value
  }

  private func cancelIdleFlush() {
    state.withLock { state in
      state.idleGeneration &+= 1
      state.idleTask?.cancel()
      state.idleTask = nil
    }
  }

  private func scheduleIdleFlush(
    token: UInt64, yielding yield: @escaping @Sendable (RuntimeEvent) -> Bool
  ) {
    state.withLock { state in
      guard state.parserToken == token, state.parser.hasPendingTerminalInput else { return }
      let generation = state.idleGeneration
      state.idleTask = Task { [weak self] in
        do {
          try await Task.sleep(
            for: .milliseconds(InputReaderTiming.escapeDisambiguationDelayMilliseconds))
        } catch {
          // recovery-ok: cancelled, because more input arrived.
          return
        }
        guard let self else { return }
        await self.enqueueInput {
          let records = self.state.withLock { state -> [HostWireInputRecord] in
            guard state.idleGeneration == generation, state.parserToken == token else { return [] }
            defer { state.parser.reportDrops(to: self.issues) }
            return state.parser.flushIdleInput()
          }
          await self.apply(records, token: token, yielding: yield)
        }
      }
    }
  }
  private let admissionBudget = WebHostInputAdmissionBudget()
  package var admittedInputSnapshot: WebHostInputAdmissionBudget.Snapshot {
    admissionBudget.snapshot
  }
  private let scopedQueue = WebHostIngressQueue<RuntimeEvent>()
  private let inputQueue = WebHostIngressQueue<InputEvent>()

  /// Internal because `HostWireInputControlMessage` reaches this module
  /// through an internal import; the package-visible entry point is the
  /// `channel:transport:` convenience initializer below.
  init(
    source: any WebHostByteSource,
    sharedViewportRequired: Bool = false,
    hooks: WebSocketInputReaderTestHooks? = nil,
    lifecycle: WebSocketInputReaderLifecycle? = nil,
    controlHandler: @escaping @Sendable (HostWireInputControlMessage, UInt64) async -> Void = {
      _, _ in
    }
  ) {
    self.source = source
    self.sharedViewportRequired = sharedViewportRequired
    if let lifecycle {
      self.inputAllowed = lifecycle.inputAllowed
      self.connectionClosed = lifecycle.connectionClosed
      self.connectionOpened = lifecycle.connectionOpened
    } else {
      self.inputAllowed = { true }
      self.connectionClosed = { (_: UInt64) in }
      self.connectionOpened = { (_: UInt64) in }
    }
    self.hooks = hooks
    self.controlHandler = controlHandler
  }

  /// The production wiring: control records reach the transport, and a
  /// capability declaration is applied through the channel so the re-anchor,
  /// the activation, and the automatic refresh happen in one atomic step
  /// against the connection that sent it.
  package convenience init(
    channel: WebHostSceneChannel,
    transport: WebSocketHostWireTransport,
    signalReader: InProcessSignalReader? = nil,
    hooks: WebSocketInputReaderTestHooks? = nil,
    sharedViewportRequired: Bool = false
  ) {
    self.init(
      source: channel, sharedViewportRequired: sharedViewportRequired, hooks: hooks,
      lifecycle: .init(
        connectionOpened: {
          // Replacing a live connection need not deliver a separate close.
          // Even an idle scene has to retire its old editor and panel.
          let retiredEditor = transport.beginGeometrySession($0)
          if sharedViewportRequired || retiredEditor { signalReader?.send(.windowChange) }
        },
        connectionClosed: {
          let retiredEditor = transport.endGeometrySession($0)
          if sharedViewportRequired || retiredEditor { signalReader?.send(.windowChange) }
        },
        inputAllowed: {
          !sharedViewportRequired
            || (transport.isConnected && transport.wireCapabilities.sharedViewport)
        })
    ) { message, token in
      switch message {
      case .geometry(let request):
        if transport.updateGeometry(request, connectionToken: token) {
          signalReader?.send(.windowChange)
        }
      case .resize(let size, let cellPixelSize):
        transport.updateSurfaceSize(size, cellPixelSize: cellPixelSize)
        signalReader?.send(.windowChange)
      case .style(let style):
        transport.updateStyle(style)
        signalReader?.send(.windowChange)
      case .pointerCapabilities(let supportsScrollPanning):
        transport.updatePointerCapabilities(
          supportsScrollPanning: supportsScrollPanning
        )
        signalReader?.send(.windowChange)
      case .capabilities(let capabilities):
        guard
          !sharedViewportRequired
            || (capabilities.geometryRevisions && capabilities.sharedViewport)
        else {
          let issue = RuntimeIssue(
            severity: .error, code: .Companion.clientOutdated, origin: .host,
            message:
              "This shared terminal session requires its matching browser assets. Reload the companion URL with the browser cache cleared."
          )
          // recovery-ok: the issue is about a client that is gone when this fails.
          try? await channel.send(
            Array(try HostWireFrameEncoder.encodeRuntimeIssue(issue).utf8), connectionToken: token)
          return
        }
        let lease = await channel.inputLease(for: token)
        await channel.applyCapabilities(
          token: token,
          reanchor: {
            transport.declareCapabilities(capabilities, connectionToken: token, inputLease: lease)
          },
          requestRefresh: {
            transport.requestSurfaceRefresh()
            if sharedViewportRequired || capabilities.editingInputV2 {
              signalReader?.send(.windowChange)
            }
          }
        )
      case .resync(let request):
        transport.requestResync(request)
        transport.requestSurfaceRefresh()
      }
    }
  }

  package func inputEvents() -> AsyncStream<InputEvent> {
    let task = Task {
      for await event in self.source.inboundEvents() {
        await self.processScoped(
          event,
          yielding: { scoped in
            guard let input = scoped.input else { return true }
            if self.inputQueue.offer(input, bytes: Self.inputByteCost(input)) {
              return true
            }
            self.inputQueue.discardBuffered()
            return false
          }, finish: { self.inputQueue.finish() })
        await Task.yield()
      }
      self.inputQueue.finish()
    }
    return inputQueue.stream(onCancel: { task.cancel() })
  }

  package func scopedInputEvents() -> AsyncStream<RuntimeEvent> {
    let task = Task {
      for await event in self.source.inboundEvents() {
        await self.processScoped(
          event,
          yielding: { scoped in
            if self.scopedQueue.offer(scoped, bytes: Self.byteCost(scoped)) {
              return true
            }
            self.scopedQueue.discardBuffered()
            return false
          }, finish: { self.scopedQueue.finish() })
        await Task.yield()
      }
      self.scopedQueue.finish()
    }
    return scopedQueue.stream(onCancel: { task.cancel() })
  }

  /// The queue cost of an event of this reader, which is always an input.
  private static func byteCost(_ event: RuntimeEvent) -> Int {
    if case .editing(let record) = event.payload {
      return MemoryLayout<RuntimeEvent>.stride + record.byteCount
    }
    return event.input.map(inputByteCost) ?? MemoryLayout<RuntimeEvent>.stride
  }

  private static func inputByteCost(_ event: InputEvent) -> Int {
    let base = MemoryLayout<RuntimeEvent>.stride
    switch event {
    case .key(let key):
      if case .character(let value) = key.key { return base + String(value).utf8.count }
      return base
    case .mouse: return base
    case .paste(let paste): return base + paste.content.utf8.count
    case .drop(let paths, _):
      return base
        + paths.reduce(0) { $0 + MemoryLayout<DroppedPath>.stride + $1.rawValue.utf8.count }
    case .accessibility(let request):
      var bytes = base + request.target.utf8.count
      switch request.action {
      case .custom(let text), .setValue(.text(let text)): bytes += text.utf8.count
      case .editText(let edit), .selectText(let edit): bytes += edit.text.utf8.count
      default: break
      }
      return bytes
    }
  }

  /// One reader step. The production stream loop and every deterministic
  /// harness go through here, so no test exercises a private copy of it.
  package func process(
    _ event: WebHostInboundEvent,
    yielding continuation: AsyncStream<InputEvent>.Continuation
  ) async {
    await processScoped(
      event,
      yielding: {
        guard let input = $0.input else { return true }
        if case .enqueued = continuation.yield(input) { return true }
        return false
      },
      finish: { continuation.finish() })
  }

  private func processScoped(
    _ event: WebHostInboundEvent,
    yielding yield: @escaping @Sendable (RuntimeEvent) -> Bool,
    finish: @Sendable () -> Void
  ) async {
    switch event {
    case .shutdown:
      cancelIdleFlush()
      await resetParser(for: nil)
      finish()
    case .connectionOpened(let token):
      cancelIdleFlush()
      connectionOpened(token)
      await resetParser(for: token)
    case .connectionClosed(let token):
      connectionClosed(token)
      if state.withLock(\.parserToken) == token {
        cancelIdleFlush()
        await resetParser(for: nil)
      }
    case .bytes(let token, let bytes):
      cancelIdleFlush()
      await enqueueInput {
        await self.processBytes(token: token, bytes: bytes, yielding: yield)
      }
    }
  }

  /// Clear fragments on loss of the lease, even if no successor connects.
  private func resetParser(for token: UInt64?) async {
    let abandoned = state.withLock { state -> (token: UInt64, bytes: [UInt8])? in
      let leftover = state.parser.bufferedCommandBytes
      let previousToken = state.parserToken
      state.parser = HostWireInputParser(
        session: token ?? 0, requiresSharedViewport: sharedViewportRequired)
      state.parserToken = token
      if let token { state.streamToken = token }
      guard !leftover.isEmpty, let previousToken, previousToken != token else {
        return nil
      }
      return (previousToken, leftover)
    }
    if let abandoned {
      await source.recordDiscardedInboundChunk(
        .init(token: abandoned.token, bytes: abandoned.bytes, reason: .connectionBoundary))
    }
    hooks?.parserStateDidChange?(token, 0)
  }

  private func processBytes(
    token: UInt64,
    bytes: [UInt8],
    yielding yield: @escaping @Sendable (RuntimeEvent) -> Bool
  ) async {
    guard await source.currentConnectionToken() == token else {
      let wasCurrentOnArrival = state.withLock(\.streamToken) == token
      await source.recordDiscardedInboundChunk(
        .init(
          token: token,
          bytes: bytes,
          reason: wasCurrentOnArrival ? .staleAtConsumption : .staleAtIngress
        ))
      return
    }

    for offset in stride(from: 0, to: bytes.count, by: 4096) {
      guard !Task.isCancelled else { return }
      let parsed = state.withLock { state in
        state.parserToken = token
        defer { state.parser.reportDrops(to: issues) }
        return state.parser.feedRecords(Array(bytes[offset..<min(offset + 4096, bytes.count)]))
      }
      hooks?.parserStateDidChange?(token, state.withLock(\.parser.bufferedCommandBytes).count)

      await apply(parsed, token: token, yielding: yield)
    }
    scheduleIdleFlush(token: token, yielding: yield)
  }

  private func apply(
    _ records: [HostWireInputRecord], token: UInt64,
    yielding yield: @escaping @Sendable (RuntimeEvent) -> Bool
  ) async {
    for record in records {
      switch record {
      case .control(let message):
        if case .capabilities = message {
          await hooks?.beforeApplyParsedRecord?(token, .caps)
        }
        guard await source.currentConnectionToken() == token else { continue }
        await controlHandler(message, token)
      case .editing(let input):
        await hooks?.beforeApplyParsedRecord?(token, .terminalInput)
        guard inputAllowed(), let lease = await source.inputLease(for: token), lease.isCurrent
        else { continue }
        guard
          let admission = admissionBudget.reserve(
            MemoryLayout<RuntimeEvent>.stride + input.byteCount),
          yield(.editing(input, lease: lease, admission: admission))
        else {
          await source.inputOverloaded(token: token)
          return
        }
      case .input(let event):
        await hooks?.beforeApplyParsedRecord?(token, .terminalInput)
        guard await source.currentConnectionToken() == token else { continue }
        var scopedEvent = event
        if case .accessibility(var request) = scopedEvent {
          request.hostSession = token
          scopedEvent = .accessibility(request)
        }
        guard inputAllowed(), let lease = await source.inputLease(for: token) else { continue }
        guard let admission = admissionBudget.reserve(Self.inputByteCost(scopedEvent)) else {
          await source.inputOverloaded(token: token)
          return
        }
        guard
          yield(
            .input(
              scopedEvent, origin: .browser, lease: lease,
              admission: admission))
        else {
          await source.inputOverloaded(token: token)
          return
        }
      }
    }
  }
}

/// Unlike the stream queue budget, this reservation survives dequeue and follows
/// the scoped event through the runtime pump and dispatch.
package final class WebHostInputAdmissionBudget: Sendable {
  package struct Snapshot: Sendable {
    package var records = 0
    package var bytes = 0
    package var highWaterRecords = 0
    package var highWaterBytes = 0
    package var refused = 0
  }
  private let state = Mutex(Snapshot())
  package var snapshot: Snapshot { state.withLock { $0 } }
  func reserve(_ bytes: Int) -> InputAdmission? {
    let admitted = state.withLock { state in
      guard state.records < WebHostIngressQueue<RuntimeEvent>.recordLimit,
        bytes <= WebHostIngressQueue<RuntimeEvent>.byteLimit - state.bytes
      else {
        state.refused += 1
        return false
      }
      state.records += 1
      state.bytes += bytes
      state.highWaterRecords = max(state.highWaterRecords, state.records)
      state.highWaterBytes = max(state.highWaterBytes, state.bytes)
      return true
    }
    guard admitted else { return nil }
    return InputAdmission { [self] in
      state.withLock {
        $0.records -= 1
        $0.bytes -= bytes
      }
    }
  }
}
