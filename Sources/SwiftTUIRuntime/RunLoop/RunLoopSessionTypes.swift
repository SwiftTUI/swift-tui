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
    var directHandler: (@Sendable (RuntimeSignal) -> Void)?
    var directFinishHandler: (@Sendable () -> Void)?
    /// Advances on every install and clear, so a pending flush can tell that
    /// the handler it started for is no longer the installed one.
    var directHandlerGeneration: UInt64 = 0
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
    // The direct handler is arbitrary code: the Android direct pump
    // dispatches run-loop event processing synchronously from it, and that
    // processing can re-enter send() (a host callback requesting a surface
    // refresh). The Mutex is not recursive, so the handler must be invoked
    // OUTSIDE the lock. Continuation yields stay in-lock — AsyncStream's
    // yield is non-blocking and runs no consumer code inline. A handler
    // invocation that races clearDirectHandler()/finish() can still deliver
    // one in-flight signal after the clear, matching the pre-buffering
    // behavior of this type.
    let directHandler = state.withLock { state -> (@Sendable (RuntimeSignal) -> Void)? in
      guard !state.isFinished else {
        return nil
      }
      if let directHandler = state.directHandler {
        return directHandler
      }
      if let continuation = state.continuation {
        continuation.yield(signalName)
      } else {
        state.pendingSignals.append(signalName)
      }
      return nil
    }
    directHandler?(signalName)
  }

  public func finish() {
    let (continuation, directFinishHandler) = state.withLock { state in
      let continuation = state.continuation
      state.continuation = nil
      state.directHandler = nil
      let directFinishHandler = state.directFinishHandler
      state.directFinishHandler = nil
      state.pendingSignals.removeAll(keepingCapacity: false)
      state.isFinished = true
      return (continuation, directFinishHandler)
    }
    continuation?.finish()
    directFinishHandler?()
  }

  /// Routes signals to `handler` instead of the ``events()`` stream, and
  /// reports the reader's end to `onFinish` exactly once: from ``finish()``,
  /// or right away when the reader has already finished. This is the direct
  /// path's counterpart of the stream finishing. ``clearDirectHandler()``
  /// detaches both. Signals buffered before the install reach `handler`
  /// first, and their flush stops once the handler is finished, cleared or
  /// replaced, so no buffered signal follows the end notification.
  package func installDirectHandler(
    _ handler: @escaping @Sendable (String) -> Void,
    onFinish: @escaping @Sendable () -> Void
  ) {
    installRuntimeSignalHandler({ handler($0.name) }, onFinish: onFinish)
  }

  package func installRuntimeSignalHandler(
    _ handler: @escaping @Sendable (RuntimeSignal) -> Void,
    onFinish: @escaping @Sendable () -> Void
  ) {
    let generation = state.withLock { state -> UInt64? in
      guard !state.isFinished else {
        return nil
      }
      state.directHandlerGeneration &+= 1
      state.directHandler = handler
      state.directFinishHandler = onFinish
      return state.directHandlerGeneration
    }
    guard let generation else {
      onFinish()
      return
    }
    // Flush outside the lock for the same re-entrancy reason as send(): a
    // buffered signal's synchronous handling can send follow-up signals, or
    // finish, clear or replace this handler. The buffer stays in reader state
    // and each signal is taken under the lock, so the flush stops as soon as
    // this install is no longer current: finish() discards the remainder
    // before reporting end, so no buffered signal follows the end
    // notification; a clear keeps the remainder for the next consumer; a
    // replacement's own install flushes it (the STUI-1054 ordering shape).
    while let signalName = state.withLock({ state -> RuntimeSignal? in
      guard !state.isFinished,
        state.directHandlerGeneration == generation,
        !state.pendingSignals.isEmpty
      else {
        return nil
      }
      return state.pendingSignals.removeFirst()
    }) {
      handler(signalName)
    }
  }

  package func clearDirectHandler() {
    state.withLock { state in
      state.directHandlerGeneration &+= 1
      state.directHandler = nil
      state.directFinishHandler = nil
    }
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
