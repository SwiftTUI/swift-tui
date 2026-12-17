import SwiftTUICore

/// Host capability for clipboard writes initiated by authored views or embedded clients.
public protocol ClipboardWritingHost: AnyObject {
  /// Returns `false` when the host did not take the text.
  @discardableResult
  @MainActor
  func writeClipboard(_ text: String) throws -> Bool
}

package protocol ClipboardReadingHost: AnyObject {
  /// The text of the clipboard, or `nil` when it holds none. A clipboard that
  /// cannot be read throws a ``ClipboardFailure``.
  @MainActor
  func readClipboard() throws -> String?

  /// Reads the platform primary selection only. Hosts without one leave
  /// middle-click paste unavailable and never substitute the clipboard.
  @MainActor
  func readPrimarySelection() throws -> String?
}

extension ClipboardReadingHost {
  package func readPrimarySelection() throws -> String? { nil }
}

/// Send-only hosts must distinguish an emitted control sequence from a
/// confirmed transfer. Bool-based custom clipboard actions confirm success.
@MainActor
package protocol EditorClipboardWritingHost: AnyObject {
  func writeEditorClipboard(_ text: String) throws -> EditorClipboardOutcome
}

@MainActor
func editorClipboardWrite(
  _ text: String, to host: any ClipboardWritingHost
) throws -> EditorClipboardOutcome {
  if let writer = host as? any EditorClipboardWritingHost {
    return try writer.writeEditorClipboard(text)
  }
  return try host.writeClipboard(text) ? .confirmed : .failed
}
