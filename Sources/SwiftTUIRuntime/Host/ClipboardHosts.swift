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
}
