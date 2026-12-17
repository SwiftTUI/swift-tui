import SwiftTUICore

extension HostWireFrameEncoder {
  /// Both frame shapes repeat the acknowledgement. A browser can coalesce
  /// frames without losing the state of its one outstanding transaction.
  static func encodeBrowserEditing(_ value: BrowserEditingSnapshot) throws -> String {
    guard !value.target.isEmpty, value.target.utf8.count <= HostContract.editingTargetBytes,
      value.generation > 0
    else { throw HostWireBudget.Exceeded.limit }
    var json = HostWireRecord(",\"editingInputV2\":{")
    json += "\"target\":\(jsonString(value.target)),\"generation\":\"\(value.generation)\""
    json += ",\"revision\":\"\(value.revision)\",\"acknowledged\":\"\(value.acknowledged)\""
    json += ",\"accepted\":\(value.accepted),\"capture\":["
    let shortcuts = value.capture.prefix(HostContract.editingCaptures)
    json += try HostWireBudget.joined(shortcuts.lazy.compactMap(encodeCapture))
    json += "]"
    if let role = value.editor {
      json += ",\"editor\":\(jsonString(role.wireToken)),\"editable\":\(value.editable)"
      if value.panelActive { json += ",\"panelActive\":true" }
      if value.typingTransformed { json += ",\"typingTransformed\":true" }
      if role != .secureField, let placement = value.placement {
        if let anchor = placement.anchorBounds { json += ",\"anchorBounds\":\(encodeRect(anchor))" }
        if let caret = placement.caretBounds { json += ",\"caret\":\(encodeRect(caret))" }
        if let range = placement.visibleRange {
          json += ",\"visibleRange\":[\(range.lowerBound),\(range.upperBound)]"
        }
        if !placement.selectionRects.isEmpty {
          guard placement.selectionRects.count <= HostWireBudget.metadataEntries else {
            throw HostWireBudget.Exceeded.limit
          }
          json += ",\"selectionRects\":["
          json += try HostWireBudget.joined(placement.selectionRects.lazy.map(encodeRect))
          json += "]"
        }
      }
      if let request = value.clipboard,
        request.operation == .read || (role != .secureField && request.text != nil)
      {
        json += ",\"clipboard\":{\"id\":\"\(request.id)\""
        json += ",\"operation\":\(jsonString(request.operation.rawValue))"
        if request.operation != .read, let text = request.text {
          guard text.utf8.count <= HostContract.editingTextBytes else {
            throw HostWireBudget.Exceeded.limit
          }
          _ = try HostWireBudget.jsonStringBytes(text)
          json += ",\"text\":\(jsonString(text))"
        }
        json += "}"
      }
    }
    json += "}"
    return try json.finish()
  }

  private static func encodeCapture(_ key: KeyPress) -> String? {
    let name = key.key.hostName
    guard key.modifiers.rawValue <= 63, HostContract.editingKeyTokens.contains(name) else {
      return nil
    }
    var json = "{\"key\":\(jsonString(name)),\"modifiers\":\(key.modifiers.rawValue)"
    if case .character(let character) = key.key {
      let text = String(character)
      guard Key(hostName: "character", character: text) != nil else { return nil }
      json += ",\"character\":\(jsonString(text))"
    }
    return json + "}"
  }
}
