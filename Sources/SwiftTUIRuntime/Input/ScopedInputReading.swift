import SwiftTUICore
import Synchronization

/// A connection can retire after parsing while its input is still in the pump.
/// The lease survives that queue and is checked immediately before dispatch.
package final class InputConnectionLease: Sendable {
  private let live = Mutex(true)
  package let editingClipboard = TextEditingClipboard()
  package let editingClient = BrowserEditingSnapshot.Client()

  package init() {}
  package var isCurrent: Bool { live.withLock { $0 } }
  package func retire() {
    live.withLock { $0 = false }
    editingClipboard.retire()
  }
}

package enum InputOrigin: Sendable {
  case terminal
  case browser
}

/// An ingress reservation follows an event through the pump, releasing capacity
/// only when the final queued/dispatched copy is gone.
package final class InputAdmission: Sendable {
  private let release: @Sendable () -> Void
  package init(release: @escaping @Sendable () -> Void) { self.release = release }
  deinit { release() }
}

/// Internal ingress keeps provenance without changing public input payloads.
/// Each event of the stream is an input with its origin set.
package protocol ScopedInputReading: TerminalInputReading {
  func scopedInputEvents() -> AsyncStream<RuntimeEvent>
}

package enum InputDispatchContext {
  @TaskLocal package static var origin: InputOrigin?
}
