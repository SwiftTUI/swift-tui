import Synchronization

/// One private, bounded clipboard per scene and input connection. Retiring
/// the lease closes the channel even if an asynchronous task retains it.
package final class TextEditingClipboard: Sendable {
  private struct State {
    var isCurrent = true
    var text: String?
  }

  private let state = Mutex(State())

  package init() {}

  package var isCurrent: Bool { state.withLock { $0.isCurrent } }

  package func read() -> String? { state.withLock { $0.text } }

  package func write(_ text: String) -> Bool {
    guard text.utf8.count <= 8 * 1024 * 1024 else { return false }
    return state.withLock {
      guard $0.isCurrent else { return false }
      $0.text = text
      return true
    }
  }

  package func retire() {
    state.withLock {
      $0.text = nil
      $0.isCurrent = false
    }
  }
}

/// This input's client only. No process-wide "last keyboard" or clipboard.
package struct TextEditingClient: Sendable {
  @TaskLocal package static var current: Self?

  package let id: ObjectIdentifier?
  package let isBrowser: Bool
  package let clipboard: TextEditingClipboard
  package let convention: TextEditingConvention?

  package init(
    id: ObjectIdentifier?, isBrowser: Bool, clipboard: TextEditingClipboard,
    convention: TextEditingConvention? = nil
  ) {
    self.id = id
    self.isBrowser = isBrowser
    self.clipboard = clipboard
    self.convention = convention
  }
}
