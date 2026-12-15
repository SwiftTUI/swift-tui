import SwiftTUICore
import SwiftTUIViews
import Synchronization

package typealias ViewBuilderInput<State: Equatable & Sendable> = (
  state: State,
  focusedIdentity: Identity?
)

package typealias DeferredStateBodyBuilder<State: Equatable & Sendable, Content: View> =
  ScopedMapper<ViewBuilderInput<State>, Content>

/// Handles a key press that no focused view handled and no exit key binding
/// matched. It can change the run-loop state.
public typealias StateKeyHandler<State: Equatable & Sendable> =
  (_ keyPress: KeyPress, _ focusedIdentity: Identity?, _ sceneStateStore: SceneStateStore<State>) ->
  AppKeyHandlerResult

/// What a ``StateKeyHandler`` did with a key press.
public enum AppKeyHandlerResult: Equatable, Sendable {
  case ignored
  case handled
  case exit(RunLoopExitReason)
}

/// Why an interactive run loop stopped.
///
/// - ``programmatic``: authored content requested termination through the
///   environment's termination action.
/// - ``userExit(_:)``: a key press configured in ``ExitKeyBindings``
///   was received. The associated `KeyPress` identifies which key.
/// - ``signal(_:)``: the run loop terminated in response to an OS
///   signal (for example `SIGTERM`).
/// - ``inputEnded``: the input stream reached end-of-file.
public enum RunLoopExitReason: Equatable, Sendable {
  case programmatic
  case userExit(KeyPress)
  case signal(String)
  public static func signal(_ signal: RuntimeSignal) -> Self { .signal(signal.name) }
  case inputEnded
}

/// Final summary data produced by a completed ``RunLoop`` session.
public struct RunLoopResult<State: Equatable & Sendable>: Equatable, Sendable {
  public var finalState: State
  /// The frames that the session acquired and finished.
  ///
  /// An elided frame is in the count, although it presents nothing. An
  /// acquisition that was skipped is not.
  public var acquiredFrames: Int
  public var exitReason: RunLoopExitReason

  public init(
    finalState: State,
    acquiredFrames: Int,
    exitReason: RunLoopExitReason
  ) {
    self.finalState = finalState
    self.acquiredFrames = acquiredFrames
    self.exitReason = exitReason
  }
}

/// Produces an asynchronous stream of terminal signal names.
public protocol SignalReading: AnyObject {
  func events() -> AsyncStream<String>
  func runtimeSignals() -> AsyncStream<RuntimeSignal>
}

extension SignalReading {
  public func runtimeSignals() -> AsyncStream<RuntimeSignal> {
    let names = events()
    return makeTaskBackedAsyncStream { continuation in
      for await name in names { continuation.yield(RuntimeSignal(name: name)) }
      continuation.finish()
    }
  }
}

/// A signal reader whose OS signal sources can be installed ahead of
/// run-loop startup.
///
/// When the sources instead register lazily on the run loop's own startup
/// path, they race the first frame render; a SIGINT/SIGTERM delivered while
/// registration is still in flight is discarded by the kernel. Session
/// bootstrap arms conforming readers before rendering begins.
package protocol SignalSourceArming: SignalReading {
  /// Installs the OS signal sources and returns once they are registered
  /// with the kernel.
  func armSignalSources() async
}

/// Emits runtime signals from an in-process source.
public final class InProcessSignalReader: SignalReading, Sendable {
  private struct Sink: Sendable {
    var yield: @Sendable (RuntimeSignal) -> Void
    var finish: @Sendable () -> Void
  }
  private struct State: Sendable {
    var continuation: Sink?
    var continuationGeneration: UInt64 = 0
    // Hosted transports can publish their initial resize while the run loop
    // is still installing its event streams. Preserve that wake instead of
    // leaving the first frame at the fallback grid until unrelated input.
    var pendingSignals: [RuntimeSignal] = []
    var isFinished = false
  }

  private let state = Mutex(State())

  public init() {}

  public func events() -> AsyncStream<String> { stream { $0.name } }
  public func runtimeSignals() -> AsyncStream<RuntimeSignal> { stream { $0 } }

  private func stream<Element: Sendable>(
    _ transform: @escaping @Sendable (RuntimeSignal) -> Element
  ) -> AsyncStream<Element> {
    makeManagedAsyncStream { continuation in
      let generation = self.state.withLock { state in
        state.continuationGeneration &+= 1
        guard !state.isFinished else {
          continuation.finish()
          return state.continuationGeneration
        }
        state.continuation = Sink(
          yield: { continuation.yield(transform($0)) }, finish: { continuation.finish() })
        for signal in state.pendingSignals {
          continuation.yield(transform(signal))
        }
        state.pendingSignals.removeAll(keepingCapacity: true)
        return state.continuationGeneration
      }

      return { _ in
        self.state.withLock { state in
          guard state.continuationGeneration == generation else {
            return
          }
          state.continuation = nil
        }
      }
    }
  }

  public func send(_ name: String) { send(RuntimeSignal(name: name)) }

  public func send(_ signalName: RuntimeSignal) {
    state.withLock { state in
      guard !state.isFinished else { return }
      if let continuation = state.continuation {
        continuation.yield(signalName)
      } else {
        state.pendingSignals.append(signalName)
      }
    }
  }

  public func finish() {
    let continuation = state.withLock { state in
      let continuation = state.continuation
      state.continuation = nil
      state.pendingSignals.removeAll(keepingCapacity: false)
      state.isFinished = true
      return continuation
    }
    continuation?.finish()
  }
}

package final class RenderSuspensionDiagnostics: Sendable {
  private struct State: Sendable {
    var suspensionDepth = 0
    var inputEventsQueuedDuringSuspension = 0
  }

  private let state = Mutex(State())

  func beginSuspension() {
    state.withLock { state in
      state.suspensionDepth += 1
    }
  }

  func endSuspension() {
    state.withLock { state in
      state.suspensionDepth = max(0, state.suspensionDepth - 1)
    }
  }

  package var isSuspended: Bool {
    state.withLock { state in
      state.suspensionDepth > 0
    }
  }

  func recordInputEventQueuedIfSuspended() {
    state.withLock { state in
      if state.suspensionDepth > 0 {
        state.inputEventsQueuedDuringSuspension += 1
      }
    }
  }

  func drainInputEventsQueuedDuringSuspension() -> Int {
    state.withLock { state in
      let value = state.inputEventsQueuedDuringSuspension
      state.inputEventsQueuedDuringSuspension = 0
      return value
    }
  }
}
