/// Host capability for clipboard writes initiated by authored views or embedded clients.
public protocol ClipboardWritingHost: AnyObject {
  @discardableResult
  @MainActor
  func writeClipboard(_ text: String) throws -> Bool
}

package protocol ClipboardReadingHost: AnyObject {
  @MainActor
  func readClipboard() throws -> String?
}
