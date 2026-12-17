#if os(macOS) || os(iOS) || os(Linux)
  @_exported public import SwiftTUIPlatformIO
  import SwiftTUIVendorUnixSignals
  import Synchronization
  import SwiftTUIRuntime
  #if os(macOS)
    import Darwin
  #elseif os(Linux)
    import Glibc
  #endif

  /// Reads Unix signals for the runtime, as values (``runtimeSignals()``) or as
  /// text (``events()``).
  public final class SignalReader: SignalReading {
    private let signals: [TerminalSignal]
    // Sources installed ahead of run-loop startup by armSignalSources();
    // consumed by the next events() call. Signals delivered in between are
    // buffered by the sequence's own stream.
    private let armedSequence = Mutex<UnixSignalsSequence?>(nil)

    /// Creates a signal reader for the supplied signals.
    public init(signals: [TerminalSignal]? = nil) {
      self.signals = signals ?? Self.defaults
    }

    private static var defaults: [TerminalSignal] {
      // Treat both hangup and an externally delivered quit as orderly exits.
      var defaults: [TerminalSignal] = [.sigint, .sigterm, .sighup, .sigquit, .sigwinch]
      #if DEBUG && (os(macOS) || os(Linux))
        if let spool = FeatureFlags.environmentValue(.hotReloadSpool),
          !spool.isEmpty
        {
          defaults.append(.sigusr1)
        }
      #endif
      return defaults
    }

    /// Only the primary, interactive terminal owns process job control.
    /// Explicit signal readers retain the caller's signal policy.
    package static func interactiveTerminal() -> SignalReader {
      SignalReader(signals: defaults + [.sigtstp, .sigcont])
    }

    public func events() -> AsyncStream<String> { stream { $0.description } }
    public func runtimeSignals() -> AsyncStream<RuntimeSignal> { stream { $0.runtimeSignal } }

    private func stream<Element: Sendable>(
      _ transform: @escaping @Sendable (TerminalSignal) -> Element
    ) -> AsyncStream<Element> {
      let armed = armedSequence.withLock { sequence in
        let taken = sequence
        sequence = nil
        return taken
      }
      let signals = self.signals
      // Capture the run loop's action before creating the forwarding task.
      // Browser and injected runtime signals never reach this Unix source.
      #if os(macOS) || os(Linux)
        let handoff = signals.contains(.sigtstp) ? TerminalHandoffAction.current : nil
      #endif
      return makeTaskBackedAsyncStream { continuation in
        let sequence: UnixSignalsSequence
        if let armed {
          sequence = armed
        } else {
          sequence = await UnixSignalsSequence(trapping: signals)
        }
        #if os(macOS) || os(Linux)
          var awaitingContinue = false
        #endif
        for await signal in sequence {
          #if os(macOS) || os(Linux)
            if let handoff {
              if signal == .sigcont {
                awaitingContinue = false
                continue
              }
              if signal == .sigtstp {
                // Signal registration may replay the initial receipt. A
                // duplicate must not stop the app again as it wakes up.
                guard !awaitingContinue else { continue }
                do {
                  try await handoff {
                    try Task.checkCancellation()
                    // The handoff has already restored cooked mode and left
                    // the screen. Stop only this process. SIGCONT returns
                    // here and the handoff re-enters, probes and redraws.
                    guard raise(SIGSTOP) == 0 else { throw JobControlFailure.stop }
                  }
                  awaitingContinue = true
                  continue
                } catch TerminalHandoffError.alreadyInProgress {
                  // recovery-ok: an external operation already owns the terminal.
                  continue
                } catch is CancellationError {
                  // recovery-ok: the terminal session is finishing.
                  return
                } catch {
                  // recovery-ok: preserve the normal signal exit policy if the
                  // handoff could not establish a safe stop or restore the TTY.
                }
              }
            }
          #endif
          continuation.yield(transform(signal))
        }
        continuation.finish()
      }
    }

    private enum JobControlFailure: Error { case stop }
  }

  extension TerminalSignal {
    fileprivate var runtimeSignal: RuntimeSignal {
      switch self {
      case .sigabrt: .abort
      case .sighup: .hangup
      case .sigill: .illegalInstruction
      case .sigint: .interrupt
      case .sigsegv: .segmentationFault
      case .sigterm: .terminate
      case .sigusr1: .user1
      case .sigusr2: .user2
      case .sigalrm: .alarm
      case .sigquit: .quit
      case .sigwinch: .windowChange
      case .sigbus: .busError
      case .sigfpe: .floatingPointException
      case .sigtrap: .trap
      case .sigcont: .resume
      case .sigpipe: .brokenPipe
      default: .other(description)
      }
    }
  }

  extension SignalReader: SignalSourceArming {
    package func armSignalSources() async {
      if armedSequence.withLock({ $0 != nil }) {
        return
      }
      let sequence = await UnixSignalsSequence(trapping: signals)
      armedSequence.withLock { armed in
        if armed == nil {
          armed = sequence
        }
      }
    }
  }
#endif

@_spi(Launch) public func defaultSignalReader() -> (any SignalReading)? {
  #if os(macOS) || os(iOS) || os(Linux)
    SignalReader()
  #else
    nil
  #endif
}
