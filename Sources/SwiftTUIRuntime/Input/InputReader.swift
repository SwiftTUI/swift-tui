import SwiftTUICore
// periphery:ignore - `POSIXReadinessSource` is used only in the Linux and Android branches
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
  private let mouseCoordinateMode: Mutex<MouseCoordinateMode>
  private let controlHandler: @Sendable (TerminalControlMessage) -> Void
  private let controlChannelEnabled: Bool
  private let probeInput = Mutex<[UInt8]>([])

  private func takeProbeInput() -> [UInt8] {
    probeInput.withLock { bytes in
      let result = bytes
      bytes.removeAll(keepingCapacity: true)
      return result
    }
  }
  #if canImport(WASILibc) || canImport(ucrt)
    private let pollGate = TerminalInputPollGate()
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
    private let windowsController = WindowsTerminalController()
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
    controlHandler: @escaping @Sendable (TerminalControlMessage) -> Void = { _ in }
  ) {
    self.fileDescriptor = fileDescriptor
    self.mouseCoordinateMode = Mutex(
      .resolving(
        policy: pointerPrecisionPolicy,
        metrics: cellPixelMetrics
      )
    )
    self.controlHandler = controlHandler
    // The in-band 0x1E control channel is written only by embedded-host
    // transports (the WebHost browser transport feeding a hosted binary's
    // stdin, WASI stdin records). A real interactive TTY never emits the
    // introducer — but with the channel armed, a typed Ctrl+^ silently
    // diverts all input into the control buffer until the next newline
    // (F138). Gate on the descriptor itself: TTY → off, pipe/WASI → on
    // (the pre-F138 behavior, which hosted transports rely on for resize).
    #if canImport(WASILibc)
      self.controlChannelEnabled = true
    #else
      self.controlChannelEnabled = !PlatformTerminalController.make().isATTY(fileDescriptor)
    #endif
  }

  package func updateInputCapabilities(
    _ capabilities: ResolvedTerminalInputCapabilities
  ) {
    mouseCoordinateMode.withLock { mode in
      mode = capabilities.mouseCoordinateMode
    }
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
      let pollGate = self.pollGate
      let fileDescriptor = self.fileDescriptor
      let controlHandler = self.controlHandler
      let controlChannelEnabled = self.controlChannelEnabled
      let mouseCoordinateMode = self.mouseCoordinateMode.withLock { $0 }
      let issues = RuntimeIssueMailbox.current

      return makeTaskBackedAsyncStream(
        launch: { operation in
          Task.detached {
            await operation()
          }
        }
      ) { [self] continuation in
        var decoder = TerminalInputEventDecoder<InputEvent>(
          mouseCoordinateMode: mouseCoordinateMode,
          currentMouseCoordinateMode: { [weak self] in
            self?.mouseCoordinateMode.withLock { $0 } ?? mouseCoordinateMode
          },
          controlChannelEnabled: controlChannelEnabled,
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
            let result = pollGate.read({
              let replay = takeProbeInput()
              return replay.isEmpty
                ? readTerminalInputChunk(from: fileDescriptor, maxBytes: 512) : .bytes(replay)
            })
          else {
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: 2_000_000)
            continue
          }
          switch result {
          case .bytes(let chunk):
            backoff.recordInput()
            let decoded = decoder.decode(chunk)

            for message in decoded.controlMessages {
              flushPendingMouseEvents()
              controlHandler(message)
            }

            for event in decoded.events {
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
      let pollGate = self.pollGate
      let fileDescriptor = self.fileDescriptor
      let controlHandler = self.controlHandler
      let controlChannelEnabled = self.controlChannelEnabled
      let mouseCoordinateMode = self.mouseCoordinateMode.withLock { $0 }
      let issues = RuntimeIssueMailbox.current

      return makeTaskBackedAsyncStream(
        launch: { operation in
          Task.detached {
            await operation()
          }
        }
      ) { [self] continuation in
        var decoder = TerminalInputEventDecoder<Event>(
          mouseCoordinateMode: mouseCoordinateMode,
          currentMouseCoordinateMode: { [weak self] in
            self?.mouseCoordinateMode.withLock { $0 } ?? mouseCoordinateMode
          },
          controlChannelEnabled: controlChannelEnabled,
          issues: issues,
          transform: transform,
          flushTransform: flushTransform
        )
        var backoff = InputPollBackoff()

        while !Task.isCancelled {
          guard
            let result = pollGate.read({
              let replay = takeProbeInput()
              return replay.isEmpty
                ? readTerminalInputChunk(from: fileDescriptor, maxBytes: 512) : .bytes(replay)
            })
          else {
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: 2_000_000)
            continue
          }
          switch result {
          case .bytes(let chunk):
            backoff.recordInput()
            let decoded = decoder.decode(chunk)

            for message in decoded.controlMessages {
              controlHandler(message)
            }

            for event in decoded.events {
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
      let pollGate = self.pollGate
      let controller = self.windowsController
      let fileDescriptor = self.fileDescriptor
      let controlHandler = self.controlHandler
      let controlChannelEnabled = self.controlChannelEnabled
      let mouseCoordinateMode = self.mouseCoordinateMode.withLock { $0 }
      let issues = RuntimeIssueMailbox.current

      return makeTaskBackedAsyncStream(
        launch: { operation in
          Task.detached {
            await operation()
          }
        }
      ) { [self] continuation in
        var decoder = TerminalInputEventDecoder<InputEvent>(
          mouseCoordinateMode: mouseCoordinateMode,
          currentMouseCoordinateMode: { [weak self] in
            self?.mouseCoordinateMode.withLock { $0 } ?? mouseCoordinateMode
          },
          controlChannelEnabled: controlChannelEnabled,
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
            let result = pollGate.read({
              let replay = takeProbeInput()
              return replay.isEmpty
                ? Self.readWindowsInput(
                  controller: controller, fileDescriptor: fileDescriptor, issues: issues)
                : .bytes(replay)
            })
          else {
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: 2_000_000)
            continue
          }
          switch result {
          case .bytes(let chunk):
            backoff.recordInput()
            let decoded = decoder.decode(chunk)

            for message in decoded.controlMessages {
              flushPendingMouseEvents()
              controlHandler(message)
            }

            for event in decoded.events {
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
            issues.recordInputReadFailure(errno: result.failureErrno)
            flushPendingMouseEvents()
            for event in decoder.flushEscape() { continuation.yield(event) }
            continuation.finish()
            return
          case .wouldBlock:
            break
          }
          // Console input has no EOF: an empty poll is idle (or a spurious
          // wakeup after a filtered record run), never end-of-stream.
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
      let pollGate = self.pollGate
      let controller = self.windowsController
      let fileDescriptor = self.fileDescriptor
      let controlHandler = self.controlHandler
      let controlChannelEnabled = self.controlChannelEnabled
      let mouseCoordinateMode = self.mouseCoordinateMode.withLock { $0 }
      let issues = RuntimeIssueMailbox.current

      return makeTaskBackedAsyncStream(
        launch: { operation in
          Task.detached {
            await operation()
          }
        }
      ) { [self] continuation in
        var decoder = TerminalInputEventDecoder<Event>(
          mouseCoordinateMode: mouseCoordinateMode,
          currentMouseCoordinateMode: { [weak self] in
            self?.mouseCoordinateMode.withLock { $0 } ?? mouseCoordinateMode
          },
          controlChannelEnabled: controlChannelEnabled,
          issues: issues,
          transform: transform,
          flushTransform: flushTransform
        )
        var backoff = InputPollBackoff()

        while !Task.isCancelled {
          guard
            let result = pollGate.read({
              let replay = takeProbeInput()
              return replay.isEmpty
                ? Self.readWindowsInput(
                  controller: controller, fileDescriptor: fileDescriptor, issues: issues)
                : .bytes(replay)
            })
          else {
            // recovery-ok: cancelled, and the loop asks for that.
            try? await Task.sleep(nanoseconds: 2_000_000)
            continue
          }
          switch result {
          case .bytes(let chunk):
            backoff.recordInput()
            let decoded = decoder.decode(chunk)

            for message in decoded.controlMessages {
              controlHandler(message)
            }

            for event in decoded.events {
              continuation.yield(event)
            }
            await Task.yield()
            continue
          case .endOfFile, .failure:
            issues.recordInputReadFailure(errno: result.failureErrno)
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
      fileDescriptor: Int32,
      issues: RuntimeIssueMailbox.Contents
    ) -> TerminalInputReadResult {
      guard controller.isATTY(fileDescriptor) else {
        return readWindowsRedirectedInputChunk(from: fileDescriptor, maxBytes: 512)
      }
      do {
        let bytes = try controller.read(
          from: fileDescriptor, maxBytes: 512, timeoutMilliseconds: 0)
        return bytes.isEmpty ? .wouldBlock : .bytes(bytes)
      } catch {
        // The console has no end of input, so the next poll tries again.
        // recovery-reported: input.readFailed
        issues.record(
          RuntimeIssue(
            severity: .error, code: .Input.readFailed, origin: .system,
            message: "A read of the console's input failed. SwiftTUI tries again.",
            detail: String(describing: error)))
        return .wouldBlock
      }
    }
  #else
    private func makeTerminalInputEventStream() -> AsyncStream<InputEvent> {
      makeManagedAsyncStream { [self] continuation in
        let automaticEscapeFlush = self.automaticEscapeFlush.withLock { $0 }
        let fileDescriptor = self.fileDescriptor
        let controlHandler = self.controlHandler
        let controlChannelEnabled = self.controlChannelEnabled
        let mouseCoordinateMode = self.mouseCoordinateMode.withLock { $0 }
        let issues = RuntimeIssueMailbox.current
        let queue = DispatchQueue(label: "InputReader.\(fileDescriptor)")
        #if canImport(Darwin)
          let source = DispatchSource.makeReadSource(fileDescriptor: fileDescriptor, queue: queue)
        #else
          let source = POSIXReadinessSource(fileDescriptor: fileDescriptor, queue: queue)
        #endif
        var decoder = TerminalInputEventDecoder<InputEvent>(
          mouseCoordinateMode: mouseCoordinateMode,
          currentMouseCoordinateMode: { [weak self] in
            self?.mouseCoordinateMode.withLock { $0 } ?? mouseCoordinateMode
          },
          controlChannelEnabled: controlChannelEnabled,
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

        let consumeInput = { (bytes: [UInt8]) in
          if !bytes.isEmpty {
            let decoded = decoder.decode(bytes)
            for message in decoded.controlMessages {
              flushPendingMouseEvents()
              controlHandler(message)
            }

            for event in decoded.events {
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
        let replaySource = DispatchSource.makeUserDataAddSource(queue: queue)
        replaySource.setEventHandler { consumeInput(self.takeProbeInput()) }
        let suspendableID = self.registerSuspendableSource(
          source, queue: queue, replay: replaySource)
        source.setEventHandler {
          consumeInput(self.takeProbeInput())
          let drainResult = drainAvailableTerminalInput(
            from: fileDescriptor,
            maxBytesPerRead: 256
          )
          consumeInput(drainResult.bytes)
          if drainResult.shouldFinish {
            issues.recordInputReadFailure(errno: drainResult.failureErrno)
            flushPendingMouseEvents()
            flushPendingEscape()
            source.cancel()
          }
        }

        // The stream finishes only here, once libdispatch has deregistered
        // the descriptor and no event handler can run again. A consumer that
        // closes the descriptor after its loop ends is then safe; finishing
        // from the event handler let that close race the manager thread's
        // deregistration and crash it (Linux release soundness lane).
        source.setCancelHandler {
          self.unregisterSuspendableSource(suspendableID)
          replaySource.cancel()
          scheduledFlush?.cancel()
          scheduledEscapeFlush?.cancel()
          flushPendingMouseEvents()
          continuation.finish()
        }

        replaySource.resume()
        replaySource.add(data: 1)
        source.resume()

        return { _ in
          source.cancel()
        }
      }
    }

    private func makeEventStream<Event: Sendable>(
      transform: @escaping @Sendable (inout TerminalInputParser, [UInt8]) -> [Event],
      flushTransform: @escaping @Sendable (inout TerminalInputParser) -> [Event]
    ) -> AsyncStream<Event> {
      makeManagedAsyncStream { [self] continuation in
        let automaticEscapeFlush = self.automaticEscapeFlush.withLock { $0 }
        let fileDescriptor = self.fileDescriptor
        let controlHandler = self.controlHandler
        let controlChannelEnabled = self.controlChannelEnabled
        let mouseCoordinateMode = self.mouseCoordinateMode.withLock { $0 }
        let issues = RuntimeIssueMailbox.current
        let queue = DispatchQueue(label: "InputReader.\(fileDescriptor)")
        #if canImport(Darwin)
          let source = DispatchSource.makeReadSource(fileDescriptor: fileDescriptor, queue: queue)
        #else
          let source = POSIXReadinessSource(fileDescriptor: fileDescriptor, queue: queue)
        #endif
        var decoder = TerminalInputEventDecoder<Event>(
          mouseCoordinateMode: mouseCoordinateMode,
          currentMouseCoordinateMode: { [weak self] in
            self?.mouseCoordinateMode.withLock { $0 } ?? mouseCoordinateMode
          },
          controlChannelEnabled: controlChannelEnabled,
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

        let consumeInput = { (bytes: [UInt8]) in
          if !bytes.isEmpty {
            let decoded = decoder.decode(bytes)
            for message in decoded.controlMessages {
              controlHandler(message)
            }

            for event in decoded.events {
              continuation.yield(event)
            }
            reconcileEscapeDisambiguation()
          }
        }
        let replaySource = DispatchSource.makeUserDataAddSource(queue: queue)
        replaySource.setEventHandler { consumeInput(self.takeProbeInput()) }
        let suspendableID = self.registerSuspendableSource(
          source, queue: queue, replay: replaySource)
        source.setEventHandler {
          consumeInput(self.takeProbeInput())
          let drainResult = drainAvailableTerminalInput(
            from: fileDescriptor,
            maxBytesPerRead: 256
          )
          consumeInput(drainResult.bytes)
          if drainResult.shouldFinish {
            issues.recordInputReadFailure(errno: drainResult.failureErrno)
            scheduledEscapeFlush?.cancel()
            scheduledEscapeFlush = nil
            for event in decoder.flushEscape() {
              continuation.yield(event)
            }
            source.cancel()
          }
        }

        // Finish only after deregistration; see the input-event stream above.
        source.setCancelHandler {
          self.unregisterSuspendableSource(suspendableID)
          replaySource.cancel()
          scheduledEscapeFlush?.cancel()
          continuation.finish()
        }

        replaySource.resume()
        replaySource.add(data: 1)
        source.resume()

        return { _ in
          source.cancel()
        }
      }
    }
  #endif
}

extension InputReader: TerminalInputHandoffSuspending {
  package func replayProbeInput(_ bytes: [UInt8]) {
    guard !bytes.isEmpty else { return }
    probeInput.withLock { $0.append(contentsOf: bytes) }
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
      }
      for entry in entries {
        entry.queue.sync {}
      }
      defer {
        for entry in entries {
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
      }
      for entry in entries {
        entry.queue.sync {}
      }
      defer {
        for entry in entries {
          entry.source.resume()
        }
      }
      return try await body()
    #endif
  }
}
