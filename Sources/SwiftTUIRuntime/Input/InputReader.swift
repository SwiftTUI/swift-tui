import SwiftTUICore
// periphery:ignore - `POSIXReadinessSource` is used only in the Linux branch
import SwiftTUIPlatformIO
import Synchronization

#if canImport(Dispatch)
  @unsafe @preconcurrency import Dispatch
#endif

/// Reads terminal input from a file descriptor.
public final class InputReader: InputReading, TerminalInputReading,
  TerminalInputCapabilityConfiguring
{
  private let fileDescriptor: Int32
  private let inputCapabilities: Mutex<ResolvedTerminalInputCapabilities>
  private struct ProbeInput: Sendable {
    var bytes: [UInt8]
    var keyboardProtocol: TerminalKeyboardProtocol
  }
  private let probeInput = Mutex<[ProbeInput]>([])
  private let pendingEnvelope = Mutex(false)

  package var hasIncompleteEnvelope: Bool {
    if pendingEnvelope.withLock({ $0 }) { return true }
    // Before the reader starts, earlier probes can already have queued
    // complete replies, or the first half of a paste or control string.
    // Check framing without draining any bytes or delivering events.
    let queued = probeInput.withLock { $0 }
    guard !queued.isEmpty else { return false }
    var scanner = TerminalInputParser()
    for batch in queued {
      scanner.updateKeyboardProtocol(batch.keyboardProtocol)
      _ = scanner.feed(batch.bytes)
    }
    return scanner.hasIncompleteEnvelope
  }

  private func takeProbeInput() -> ProbeInput? {
    probeInput.withLock { $0.isEmpty ? nil : $0.removeFirst() }
  }

  private var windowsConsole: Bool {
    #if canImport(ucrt)
      windowsController.isATTY(fileDescriptor)
    #else
      false
    #endif
  }

  #if canImport(WASILibc) || canImport(ucrt)
    private let pollGate = TerminalInputPollGate()

    private func readNext(
      _ read: () -> TerminalInputReadResult
    ) -> (TerminalInputReadResult, TerminalKeyboardProtocol)? {
      pollGate.read {
        if let replay = takeProbeInput() { return (.bytes(replay.bytes), replay.keyboardProtocol) }
        let keyboardProtocol = inputCapabilities.withLock { $0.keyboardProtocol }
        return (read(), keyboardProtocol)
      }
    }
  #endif

  #if !canImport(WASILibc) && !canImport(ucrt)
    private let automaticEscapeFlush = Mutex(true)

    /// A replay fixture controls parser chunks, so its continuation must not
    /// race the normal 25 ms idle recovery. EOF still flushes pending input.
    package convenience init(fileDescriptor: Int32, automaticEscapeFlushForTesting: Bool) {
      self.init(fileDescriptor: fileDescriptor)
      automaticEscapeFlush.withLock { $0 = automaticEscapeFlushForTesting }
    }

    #if canImport(Darwin)
      private typealias ReadSource = any DispatchSourceRead
    #else
      private typealias ReadSource = POSIXReadinessSource
    #endif
    /// Live dispatch read-sources, registered so ``withInputSuspended(_:)``
    /// can pause them around a capability probe's reads of the shared input
    /// descriptor (F42).
    private struct SuspendableSourceRegistry {
      var nextID: UInt64 = 0
      var drainedHandlerForTesting: (@Sendable () -> Void)?
      var sources:
        [UInt64: (
          source: ReadSource, queue: DispatchQueue,
          replay: any DispatchSourceUserDataAdd
        )] = [:]
    }

    private let suspendableSources = PlatformLock(
      uncheckedState: SuspendableSourceRegistry()
    )

    private func registerSuspendableSource(
      _ source: ReadSource,
      queue: DispatchQueue,
      replay: any DispatchSourceUserDataAdd
    ) -> UInt64 {
      suspendableSources.withLockUnchecked { registry in
        registry.nextID += 1
        registry.sources[registry.nextID] = (source, queue, replay)
        return registry.nextID
      }
    }

    private func unregisterSuspendableSource(_ id: UInt64) {
      let drainedHandler = suspendableSources.withLockUnchecked { registry in
        _ = registry.sources.removeValue(forKey: id)
        guard registry.sources.isEmpty else { return nil as (@Sendable () -> Void)? }
        defer { registry.drainedHandlerForTesting = nil }
        return registry.drainedHandlerForTesting
      }
      drainedHandler?()
    }

    /// Read sources still registered on the descriptor. Zero once every
    /// stream this reader produced has finished, because a source is
    /// unregistered from its cancel handler before its stream finishes.
    package var liveReadSourceCount: Int {
      suspendableSources.withLockUnchecked { registry in registry.sources.count }
    }

    /// Installs one one-shot test observer for the live-source registry becoming empty.
    /// The last source invokes it outside the registry lock, after libdispatch has
    /// deregistered the descriptor but before the stream completes. An empty registry
    /// invokes it immediately. Passing `nil` clears a pending observer.
    package func setReadSourcesDrainedHandlerForTesting(_ handler: (@Sendable () -> Void)?) {
      let immediate = suspendableSources.withLockUnchecked { registry in
        if registry.sources.isEmpty {
          registry.drainedHandlerForTesting = nil
          return handler
        }
        registry.drainedHandlerForTesting = handler
        return nil
      }
      immediate?()
    }
  #endif

  #if canImport(ucrt)
    /// The single reader of the console input queue: a second concurrent
    /// reader on one console handle is unsupported and loses input. Holds
    /// the record pump's cross-read state (pending surrogate, queued bytes).
    // Capability queries and the normal reader share this pump. Otherwise
    // a split surrogate pair or queued tail of a VT run can be stranded
    // on the controller that performed the last synchronous query.
    let windowsController = WindowsTerminalController()
    /// Points the pump's WINDOW_BUFFER_SIZE_EVENT dispatch at the session's
    /// injectable signal reader — resize on Windows arrives in the console
    /// input queue, and the run loop already listens for "SIGWINCH" strings.
    package func setWindowsResizeObserver(_ observer: (@Sendable () -> Void)?) {
      windowsController.resizeObserver.withLock { $0 = observer }
    }
  #endif

  /// Creates an input reader bound to `fileDescriptor`.
  public init(
    fileDescriptor: Int32 = 0,
    pointerPrecisionPolicy: PointerPrecisionPolicy = .cellOnly,
    cellPixelMetrics: CellPixelMetrics? = nil,
    keyboardProtocol: TerminalKeyboardProtocol = .classic
  ) {
    self.fileDescriptor = fileDescriptor
    self.inputCapabilities = Mutex(
      .init(
        mouseCoordinateMode: .resolving(
          policy: pointerPrecisionPolicy, metrics: cellPixelMetrics),
        keyboardProtocol: keyboardProtocol))
  }

  package func updateInputCapabilities(
    _ capabilities: ResolvedTerminalInputCapabilities
  ) {
    inputCapabilities.withLock { $0 = capabilities }
  }

  /// Reads keyboard-only events.
  public func events() -> AsyncStream<KeyPress> {
    makeEventStream(
      transform: { parser, input in
        parser.feed(input).compactMap {
          guard case .key(let keyPress) = $0 else {
            return nil
          }
          return keyPress
        }
      },
      flushTransform: { parser in
        parser.flush().compactMap {
          guard case .key(let keyPress) = $0 else {
            return nil
          }
          return keyPress
        }
      }
    )
  }

  /// Reads keyboard and mouse events.
  public func inputEvents() -> AsyncStream<InputEvent> {
    makeTerminalInputEventStream()
  }
}

extension InputReader {
  #if canImport(WASILibc)
    private func makeTerminalInputEventStream() -> AsyncStream<InputEvent> {
      let fileDescriptor = self.fileDescriptor
      let capabilities = self.inputCapabilities.withLock { $0 }
      let issues = RuntimeIssueMailbox.current

      return makeTaskBackedAsyncStream(
        launch: { operation in
          Task.detached {
            await operation()
          }
        }
      ) { [self] continuation in
        var decoder = TerminalInputEventDecoder<InputEvent>(
          mouseCoordinateMode: capabilities.mouseCoordinateMode,
          keyboardProtocol: capabilities.keyboardProtocol,
          windowsConsole: self.windowsConsole,
          currentInputCapabilities: { [weak self] in
            self?.inputCapabilities.withLock { $0 } ?? capabilities
          },
          updatePendingEnvelope: { [weak self] pending in
            self?.pendingEnvelope.withLock { $0 = pending }
          },
          issues: issues,
          transform: { parser, input in parser.feed(input) },
          flushTransform: { parser in parser.flush() }
        )
        var pendingMouseEvents: [InputEvent] = []

        func flushPendingMouseEvents() {
          guard !pendingMouseEvents.isEmpty else {
            return
          }

          let flushedEvents = coalescedInputEvents(pendingMouseEvents)
          pendingMouseEvents.removeAll(keepingCapacity: true)
          for event in flushedEvents {
            continuation.yield(event)
          }
        }

        var backoff = InputPollBackoff()

        while !Task.isCancelled {
          guard
            let (result, keyboardProtocol) = readNext({
              readTerminalInputChunk(from: fileDescriptor, maxBytes: 512)
            })
          else {
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: 2_000_000)
            continue
          }
          switch result {
          case .bytes(let chunk):
            backoff.recordInput()
            for event in decoder.decode(chunk, keyboardProtocol: keyboardProtocol) {
              switch event {
              case .mouse(let mouseEvent) where mouseEvent.isCoalescible:
                pendingMouseEvents.append(.mouse(mouseEvent))
              default:
                flushPendingMouseEvents()
                continuation.yield(event)
              }
            }
            continue
          case .wouldBlock:
            if !pendingMouseEvents.isEmpty {
              flushPendingMouseEvents()
            }
            // A read would-block is not itself an escape timeout. Keep
            // fragmented input until the shared quiet interval expires.
            for event in decoder.flushEscapeIfIdle() {
              continuation.yield(event)
            }
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: backoff.delayNanoseconds)
            backoff.recordIdlePoll()
            continue
          case .endOfFile, .failure:
            issues.recordInputReadFailure(errno: result.failureErrno)
            flushPendingMouseEvents()
            for event in decoder.flushEscape() {
              continuation.yield(event)
            }
            continuation.finish()
            return
          }
        }
      }
    }

    private func makeEventStream<Event: Sendable>(
      transform: @escaping @Sendable (inout TerminalInputParser, [UInt8]) -> [Event],
      flushTransform: @escaping @Sendable (inout TerminalInputParser) -> [Event]
    ) -> AsyncStream<Event> {
      let fileDescriptor = self.fileDescriptor
      let capabilities = self.inputCapabilities.withLock { $0 }
      let issues = RuntimeIssueMailbox.current

      return makeTaskBackedAsyncStream(
        launch: { operation in
          Task.detached {
            await operation()
          }
        }
      ) { [self] continuation in
        var decoder = TerminalInputEventDecoder<Event>(
          mouseCoordinateMode: capabilities.mouseCoordinateMode,
          keyboardProtocol: capabilities.keyboardProtocol,
          windowsConsole: self.windowsConsole,
          currentInputCapabilities: { [weak self] in
            self?.inputCapabilities.withLock { $0 } ?? capabilities
          },
          updatePendingEnvelope: { [weak self] pending in
            self?.pendingEnvelope.withLock { $0 = pending }
          },
          issues: issues,
          transform: transform,
          flushTransform: flushTransform
        )
        var backoff = InputPollBackoff()

        while !Task.isCancelled {
          guard
            let (result, keyboardProtocol) = readNext({
              readTerminalInputChunk(from: fileDescriptor, maxBytes: 512)
            })
          else {
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: 2_000_000)
            continue
          }
          switch result {
          case .bytes(let chunk):
            backoff.recordInput()
            for event in decoder.decode(chunk, keyboardProtocol: keyboardProtocol) {
              continuation.yield(event)
            }
            await Task.yield()
            continue
          case .wouldBlock:
            // A poll only commits pending input after the shared quiet
            // interval; read boundaries never truncate fragmented envelopes.
            for event in decoder.flushEscapeIfIdle() {
              continuation.yield(event)
            }
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: backoff.delayNanoseconds)
            backoff.recordIdlePoll()
            continue
          case .endOfFile, .failure:
            issues.recordInputReadFailure(errno: result.failureErrno)
            for event in decoder.flushEscape() {
              continuation.yield(event)
            }
            continuation.finish()
            return
          }
        }
      }
    }
  #elseif canImport(ucrt)
    private func makeTerminalInputEventStream() -> AsyncStream<InputEvent> {
      let controller = self.windowsController
      let fileDescriptor = self.fileDescriptor
      let capabilities = self.inputCapabilities.withLock { $0 }
      let issues = RuntimeIssueMailbox.current

      return makeTaskBackedAsyncStream(
        launch: { operation in
          Task.detached {
            await operation()
          }
        }
      ) { [self] continuation in
        var decoder = TerminalInputEventDecoder<InputEvent>(
          mouseCoordinateMode: capabilities.mouseCoordinateMode,
          keyboardProtocol: capabilities.keyboardProtocol,
          windowsConsole: self.windowsConsole,
          currentInputCapabilities: { [weak self] in
            self?.inputCapabilities.withLock { $0 } ?? capabilities
          },
          updatePendingEnvelope: { [weak self] pending in
            self?.pendingEnvelope.withLock { $0 = pending }
          },
          issues: issues,
          transform: { parser, input in parser.feed(input) },
          flushTransform: { parser in parser.flush() }
        )
        var pendingMouseEvents: [InputEvent] = []

        func flushPendingMouseEvents() {
          guard !pendingMouseEvents.isEmpty else {
            return
          }

          let flushedEvents = coalescedInputEvents(pendingMouseEvents)
          pendingMouseEvents.removeAll(keepingCapacity: true)
          for event in flushedEvents {
            continuation.yield(event)
          }
        }

        var backoff = InputPollBackoff()

        while !Task.isCancelled {
          guard
            let (result, keyboardProtocol) = readNext({
              Self.readWindowsInput(controller: controller, fileDescriptor: fileDescriptor)
            })
          else {
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: 2_000_000)
            continue
          }
          switch result {
          case .bytes(let chunk):
            backoff.recordInput()
            for event in decoder.decode(chunk, keyboardProtocol: keyboardProtocol) {
              switch event {
              case .mouse(let mouseEvent) where mouseEvent.isCoalescible:
                pendingMouseEvents.append(.mouse(mouseEvent))
              default:
                flushPendingMouseEvents()
                continuation.yield(event)
              }
            }
            continue
          case .endOfFile, .failure:
            result.reportWindowsReadFailure(to: issues)
            flushPendingMouseEvents()
            for event in decoder.flushEscape() { continuation.yield(event) }
            continuation.finish()
            return
          case .wouldBlock:
            break
          }
          // A timeout or filtered record is idle. Detachment ended the stream above.
          if !pendingMouseEvents.isEmpty {
            flushPendingMouseEvents()
          }
          for event in decoder.flushEscapeIfIdle() {
            continuation.yield(event)
          }
          // recovery-ok: cancelled, and the loop asks for that.
          try? await Task.sleep(nanoseconds: backoff.delayNanoseconds)
          backoff.recordIdlePoll()
        }
      }
    }

    private func makeEventStream<Event: Sendable>(
      transform: @escaping @Sendable (inout TerminalInputParser, [UInt8]) -> [Event],
      flushTransform: @escaping @Sendable (inout TerminalInputParser) -> [Event]
    ) -> AsyncStream<Event> {
      let controller = self.windowsController
      let fileDescriptor = self.fileDescriptor
      let capabilities = self.inputCapabilities.withLock { $0 }
      let issues = RuntimeIssueMailbox.current

      return makeTaskBackedAsyncStream(
        launch: { operation in
          Task.detached {
            await operation()
          }
        }
      ) { [self] continuation in
        var decoder = TerminalInputEventDecoder<Event>(
          mouseCoordinateMode: capabilities.mouseCoordinateMode,
          keyboardProtocol: capabilities.keyboardProtocol,
          windowsConsole: self.windowsConsole,
          currentInputCapabilities: { [weak self] in
            self?.inputCapabilities.withLock { $0 } ?? capabilities
          },
          updatePendingEnvelope: { [weak self] pending in
            self?.pendingEnvelope.withLock { $0 = pending }
          },
          issues: issues,
          transform: transform,
          flushTransform: flushTransform
        )
        var backoff = InputPollBackoff()

        while !Task.isCancelled {
          guard
            let (result, keyboardProtocol) = readNext({
              Self.readWindowsInput(controller: controller, fileDescriptor: fileDescriptor)
            })
          else {
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: 2_000_000)
            continue
          }
          switch result {
          case .bytes(let chunk):
            backoff.recordInput()
            for event in decoder.decode(chunk, keyboardProtocol: keyboardProtocol) {
              continuation.yield(event)
            }
            await Task.yield()
            continue
          case .endOfFile, .failure:
            result.reportWindowsReadFailure(to: issues)
            for event in decoder.flushEscape() { continuation.yield(event) }
            continuation.finish()
            return
          case .wouldBlock:
            break
          }
          for event in decoder.flushEscapeIfIdle() {
            continuation.yield(event)
          }
          // recovery-ok: cancelled, and the loop asks for that.
          try? await Task.sleep(nanoseconds: backoff.delayNanoseconds)
          backoff.recordIdlePoll()
        }
      }
    }
    private static func readWindowsInput(
      controller: WindowsTerminalController,
      fileDescriptor: Int32
    ) -> TerminalInputReadResult {
      guard controller.isATTY(fileDescriptor) else {
        return readWindowsRedirectedInputChunk(from: fileDescriptor, maxBytes: 512)
      }
      return .windowsConsole { () throws(WindowsConsoleReadError) in
        try controller.read(from: fileDescriptor, maxBytes: 512, timeoutMilliseconds: 0)
      }
    }
  #else
    private func startReading<Event: Sendable>(
      on queue: DispatchQueue,
      issues: RuntimeIssueMailbox.Contents,
      continuation: AsyncStream<Event>.Continuation,
      consumeInput: @escaping ([UInt8], TerminalKeyboardProtocol?) -> Void,
      onEOF: @escaping () -> Void,
      onCancel: @escaping () -> Void
    ) -> @Sendable (AsyncStream<Event>.Continuation.Termination) -> Void {
      let fileDescriptor = self.fileDescriptor
      #if canImport(Darwin)
        let source = DispatchSource.makeReadSource(fileDescriptor: fileDescriptor, queue: queue)
      #else
        let source = POSIXReadinessSource(fileDescriptor: fileDescriptor, queue: queue)
      #endif
      let replaySource = DispatchSource.makeUserDataAddSource(queue: queue)
      let suspendableID = registerSuspendableSource(source, queue: queue, replay: replaySource)

      // The handlers run on one serial queue. Share one strong reference so a
      // stream can outlive its caller, then drop it before finish wakes the
      // consumer. Dispatch may keep any of these closures past that wake.
      var reader: InputReader? = self
      let replay = {
        while let replay = reader?.takeProbeInput() {
          consumeInput(replay.bytes, replay.keyboardProtocol)
        }
      }
      replaySource.setEventHandler(handler: replay)
      source.setEventHandler {
        replay()
        let drain = drainAvailableTerminalInput(
          from: fileDescriptor, maxBytesPerRead: 256, maxBytesPerDrain: 64 * 1024
        )
        consumeInput(drain.bytes, nil)
        if drain.shouldFinish {
          issues.recordInputReadFailure(errno: drain.failureErrno)
          onEOF()
          source.cancel()
        }
      }

      // Only the cancel handler knows the descriptor has been deregistered.
      // Finishing in the event handler would race a consumer closing the FD.
      source.setCancelHandler {
        reader?.unregisterSuspendableSource(suspendableID)
        reader = nil
        replaySource.cancel()
        onCancel()
        continuation.finish()
      }

      replaySource.resume()
      replaySource.add(data: 1)
      source.resume()
      return { _ in source.cancel() }
    }

    private func makeTerminalInputEventStream() -> AsyncStream<InputEvent> {
      makeManagedAsyncStream { [self] continuation in
        let automaticEscapeFlush = self.automaticEscapeFlush.withLock { $0 }
        let fileDescriptor = self.fileDescriptor
        let capabilities = self.inputCapabilities.withLock { $0 }
        let issues = RuntimeIssueMailbox.current
        let queue = DispatchQueue(label: "InputReader.\(fileDescriptor)")
        var decoder = TerminalInputEventDecoder<InputEvent>(
          mouseCoordinateMode: capabilities.mouseCoordinateMode,
          keyboardProtocol: capabilities.keyboardProtocol,
          windowsConsole: self.windowsConsole,
          currentInputCapabilities: { [weak self] in
            self?.inputCapabilities.withLock { $0 } ?? capabilities
          },
          updatePendingEnvelope: { [weak self] pending in
            self?.pendingEnvelope.withLock { $0 = pending }
          },
          issues: issues,
          transform: { parser, input in parser.feed(input) },
          flushTransform: { parser in parser.flush() }
        )
        let coalescingState = MouseEventCoalescingState()
        var scheduledFlush: DispatchWorkItem?
        var scheduledEscapeFlush: DispatchWorkItem?

        let flushPendingMouseEvents = {
          scheduledFlush?.cancel()
          scheduledFlush = nil

          let drained = coalescingState.drain()
          guard !drained.isEmpty else {
            return
          }

          let flushedEvents = coalescedInputEvents(drained)
          for event in flushedEvents {
            continuation.yield(event)
          }
        }

        // Escape-disambiguation timer (vim `ttimeoutlen`): a lone ESC is
        // buffered by the parser because byte-wise it is indistinguishable from
        // the start of an escape sequence. Arm a short idle timer whenever the
        // decoder is holding one; a continuation byte arriving first cancels it
        // (see `reconcileEscapeDisambiguation`), otherwise it fires and commits
        // the bare Escape. Both closures run on `queue`, so the shared `decoder`
        // and `scheduledEscapeFlush` need no extra synchronization.
        let flushPendingEscape = {
          flushPendingMouseEvents()
          scheduledEscapeFlush?.cancel()
          scheduledEscapeFlush = nil
          for event in decoder.flushEscape() {
            continuation.yield(event)
          }
        }

        let reconcileEscapeDisambiguation = {
          guard automaticEscapeFlush && decoder.isAwaitingEscapeDisambiguation else {
            scheduledEscapeFlush?.cancel()
            scheduledEscapeFlush = nil
            return
          }
          scheduledEscapeFlush?.cancel()
          let workItem = DispatchWorkItem {
            flushPendingEscape()
          }
          scheduledEscapeFlush = workItem
          queue.asyncAfter(
            deadline: .now()
              + .milliseconds(InputReaderTiming.escapeDisambiguationDelayMilliseconds),
            execute: workItem
          )
        }

        let appendMouseEventAndArmFlushIfNeeded = { (event: InputEvent) in
          // The coalescing state implements the
          // schedule-once-per-cluster invariant.  See its docs for
          // why this matters — TL;DR: rescheduling on every event
          // pushes the flush deadline forward indefinitely under a
          // continuous burst, which is the gallery's "scroll does
          // nothing until I click" bug.
          guard coalescingState.append(event) else {
            return
          }
          let workItem = DispatchWorkItem {
            flushPendingMouseEvents()
          }
          scheduledFlush = workItem
          queue.asyncAfter(
            deadline: .now() + .milliseconds(InputReaderTiming.mouseEventFlushDelayMilliseconds),
            execute: workItem
          )
        }

        let consumeInput = { (bytes: [UInt8], keyboardProtocol: TerminalKeyboardProtocol?) in
          if !bytes.isEmpty {
            for event in decoder.decode(bytes, keyboardProtocol: keyboardProtocol) {
              switch event {
              case .mouse(let mouseEvent) where mouseEvent.isCoalescible:
                appendMouseEventAndArmFlushIfNeeded(.mouse(mouseEvent))
              default:
                flushPendingMouseEvents()
                continuation.yield(event)
              }
            }
            reconcileEscapeDisambiguation()
          }
        }
        return startReading(
          on: queue, issues: issues, continuation: continuation, consumeInput: consumeInput,
          onEOF: {
            flushPendingMouseEvents()
            flushPendingEscape()
          },
          onCancel: {
            scheduledFlush?.cancel()
            scheduledEscapeFlush?.cancel()
            flushPendingMouseEvents()
          }
        )
      }
    }

    private func makeEventStream<Event: Sendable>(
      transform: @escaping @Sendable (inout TerminalInputParser, [UInt8]) -> [Event],
      flushTransform: @escaping @Sendable (inout TerminalInputParser) -> [Event]
    ) -> AsyncStream<Event> {
      makeManagedAsyncStream { [self] continuation in
        let automaticEscapeFlush = self.automaticEscapeFlush.withLock { $0 }
        let fileDescriptor = self.fileDescriptor
        let capabilities = self.inputCapabilities.withLock { $0 }
        let issues = RuntimeIssueMailbox.current
        let queue = DispatchQueue(label: "InputReader.\(fileDescriptor)")
        var decoder = TerminalInputEventDecoder<Event>(
          mouseCoordinateMode: capabilities.mouseCoordinateMode,
          keyboardProtocol: capabilities.keyboardProtocol,
          windowsConsole: self.windowsConsole,
          currentInputCapabilities: { [weak self] in
            self?.inputCapabilities.withLock { $0 } ?? capabilities
          },
          updatePendingEnvelope: { [weak self] pending in
            self?.pendingEnvelope.withLock { $0 = pending }
          },
          issues: issues,
          transform: transform,
          flushTransform: flushTransform
        )
        var scheduledEscapeFlush: DispatchWorkItem?

        // Escape-disambiguation timer (vim `ttimeoutlen`): commit a lone
        // buffered ESC to a bare Escape after a quiet window unless a
        // continuation byte completes the sequence first. Both closures run on
        // `queue`, so the shared `decoder`/`scheduledEscapeFlush` need no lock.
        let reconcileEscapeDisambiguation = {
          guard automaticEscapeFlush && decoder.isAwaitingEscapeDisambiguation else {
            scheduledEscapeFlush?.cancel()
            scheduledEscapeFlush = nil
            return
          }
          scheduledEscapeFlush?.cancel()
          let workItem = DispatchWorkItem {
            scheduledEscapeFlush = nil
            for event in decoder.flushEscape() {
              continuation.yield(event)
            }
          }
          scheduledEscapeFlush = workItem
          queue.asyncAfter(
            deadline: .now()
              + .milliseconds(InputReaderTiming.escapeDisambiguationDelayMilliseconds),
            execute: workItem
          )
        }

        let consumeInput = { (bytes: [UInt8], keyboardProtocol: TerminalKeyboardProtocol?) in
          if !bytes.isEmpty {
            for event in decoder.decode(bytes, keyboardProtocol: keyboardProtocol) {
              continuation.yield(event)
            }
            reconcileEscapeDisambiguation()
          }
        }
        return startReading(
          on: queue, issues: issues, continuation: continuation, consumeInput: consumeInput,
          onEOF: {
            scheduledEscapeFlush?.cancel()
            scheduledEscapeFlush = nil
            for event in decoder.flushEscape() {
              continuation.yield(event)
            }
          },
          onCancel: {
            scheduledEscapeFlush?.cancel()
          }
        )
      }
    }
  #endif
}

extension InputReader: TerminalInputHandoffSuspending {
  package func replayProbeInput(_ bytes: [UInt8]) {
    replayProbeInput(bytes, keyboardProtocol: inputCapabilities.withLock { $0.keyboardProtocol })
  }

  package func replayProbeInput(_ bytes: [UInt8], keyboardProtocol: TerminalKeyboardProtocol) {
    guard !bytes.isEmpty else { return }
    probeInput.withLock { pending in
      if pending.last?.keyboardProtocol == keyboardProtocol {
        pending[pending.count - 1].bytes.append(contentsOf: bytes)
      } else {
        pending.append(.init(bytes: bytes, keyboardProtocol: keyboardProtocol))
      }
    }
    #if !canImport(WASILibc) && !canImport(ucrt)
      let entries = suspendableSources.withLockUnchecked { registry in
        Array(registry.sources.values)
      }
      for entry in entries { entry.replay.add(data: 1) }
    #endif
  }

  /// Suspends every live read source, barriers their queues so no in-flight
  /// drain can still consume the probe's reply, runs `body`, then resumes.
  /// Called from the main-actor capability probe; not reentrant.
  package func withInputSuspended<T>(_ body: () throws -> T) rethrows -> T {
    #if canImport(WASILibc) || canImport(ucrt)
      pollGate.suspend()
      defer { pollGate.resume() }
      return try body()
    #else
      let entries = suspendableSources.withLockUnchecked { registry in
        Array(registry.sources.values)
      }
      for entry in entries {
        entry.source.suspend()
        entry.replay.suspend()
      }
      for entry in entries {
        entry.queue.sync {}
      }
      defer {
        for entry in entries {
          entry.replay.resume()
          entry.source.resume()
        }
      }
      return try body()
    #endif
  }

  /// Suspends every live read source for an awaited terminal handoff, then
  /// balances every source on success, failure, and cooperative cancellation.
  @MainActor
  package func withInputSuspended<T: Sendable>(
    _ body: @MainActor @Sendable () async throws -> T
  ) async rethrows -> T {
    #if canImport(WASILibc) || canImport(ucrt)
      pollGate.suspend()
      defer { pollGate.resume() }
      return try await body()
    #else
      let entries = suspendableSources.withLockUnchecked { registry in
        Array(registry.sources.values)
      }
      for entry in entries {
        entry.source.suspend()
        entry.replay.suspend()
      }
      for entry in entries {
        entry.queue.sync {}
      }
      defer {
        for entry in entries {
          entry.replay.resume()
          entry.source.resume()
        }
      }
      return try await body()
    #endif
  }
}
