import SwiftTUICore

/// Why a parser of the host wire dropped a record that the host sent.
///
/// A record that has no effect by design is not a drop: a geometry that a newer
/// one overtook, a key that the framework does not support, or a pointer fact
/// that this version does not know.
package enum HostRecordDropReason: String, DropReason, CaseIterable {
  /// The record is not UTF-8.
  case invalidUTF8
  /// A new record began before the end of this one.
  case interruptedRecord
  /// The record is longer than the wire allows.
  case oversizedRecord
  /// No record has this name.
  case unknownRecord
  /// The record states a size that the wire does not allow.
  case rejectedSize
  case malformedGeometry
  case malformedResize
  case malformedStyle
  case malformedCapabilities
  case malformedPointer
  case malformedResync
  case malformedKey
  /// The modifiers of a key or a mouse record are not a number. The record is
  /// applied without modifiers.
  case malformedModifiers
  case malformedMouse
  case malformedPaste
  case malformedAccessibilityAction
  case malformedTextInput

  package func issue(detail: String?) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning, code: .Input.unreadableHostRecord, origin: .host,
      message: self == .malformedModifiers
        ? "The host sent an input record with modifiers that are not a number. SwiftTUI "
          + "applied it without them."
        : "The host sent a record that SwiftTUI cannot read. SwiftTUI dropped it.",
      reason: .init(self), detail: detail)
  }
}

extension HostRecordDropReason {
  /// What an issue says about a dropped record: the record itself when it can
  /// hold only numbers and settings, and otherwise its name and its length. A
  /// key, a paste or an edit can hold a secret that a person typed.
  package static func detail(ofRecord bytes: some Sequence<UInt8>) -> String {
    let bytes = Array(bytes)
    let name = bytes.prefix { $0 != 0x3A }
    if recordsWithoutText.contains(String(decoding: name.prefix(32), as: UTF8.self)) {
      return RuntimeIssue.detail(ofBytes: bytes)
    }
    return "\(RuntimeIssue.detail(ofBytes: name.prefix(32))), \(bytes.count) bytes"
  }

  private static let recordsWithoutText: Set<String> = [
    "caps", "geometry", "mouse", "mouseGeometry", "mouseViewport", "pointer", "resize", "resync",
    "style",
  ]
}
