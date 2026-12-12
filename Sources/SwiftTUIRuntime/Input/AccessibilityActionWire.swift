/// Shared typed-action command parser for browser and Android ingress.
/// Framing belongs to the host; malformed commands never become terminal keys.
package enum AccessibilityActionWire {
  package static func parseCommand(
    _ text: String
  ) throws(HostRecordDropReason) -> AccessibilityActionRequest {
    guard text.utf8.count <= HostWireBudget.recordBytes else { throw .oversizedRecord }
    var parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    var requestID: UInt64?
    if parts.count == 4 || parts.count == 6 || parts.count == 8 {
      guard let parsedID = HostContract.uint64(parts[1])
      else { throw .malformedAccessibilityAction }
      requestID = parsedID
      parts.remove(at: 1)
    }
    guard parts.count >= 3, parts[0] == "accessibility",
      let target = percentDecodedString(parts[1]), !target.isEmpty,
      let kind = AccessibilityActionKind(rawValue: parts[2])
    else { throw .malformedAccessibilityAction }
    let action: AccessibilityAction
    switch kind {
    case .focus, .activate, .increment, .decrement, .accessibilityFocus, .accessibilityBlur:
      guard parts.count == 3 else { throw .malformedAccessibilityAction }
      switch kind {
      case .accessibilityFocus: action = .accessibilityFocus
      case .accessibilityBlur: action = .accessibilityBlur
      case .focus: action = .focus
      case .activate: action = .activate
      case .increment: action = .increment
      default: action = .decrement
      }
    case .custom:
      guard parts.count == 5, parts[3] == "name",
        let name = percentDecodedString(parts[4]), !name.isEmpty
      else { throw .malformedAccessibilityAction }
      action = .custom(name)
    case .editText, .selectText:
      guard parts.count == 7, parts[3] == "text",
        let text = percentDecodedString(parts[4]),
        let anchor = Int(parts[5]), anchor >= 0,
        let head = Int(parts[6]), head >= 0
      else { throw .malformedAccessibilityAction }
      let edit = AccessibilityTextEdit(text: text, anchor: anchor, head: head)
      action = kind == .editText ? .editText(edit) : .selectText(edit)
    case .setValue:
      guard parts.count == 5, let rawValue = percentDecodedString(parts[4]) else {
        throw .malformedAccessibilityAction
      }
      switch parts[3] {
      case "text": action = .setValue(.text(rawValue))
      case "boolean":
        guard rawValue == "true" || rawValue == "false" else { throw .malformedAccessibilityAction }
        action = .setValue(.boolean(rawValue == "true"))
      case "number":
        guard let number = Double(rawValue), number.isFinite else {
          throw .malformedAccessibilityAction
        }
        action = .setValue(.number(number))
      default: throw .malformedAccessibilityAction
      }
    }
    return .init(target: target, action: action, requestID: requestID)
  }

  package static func percentDecodedString(
    _ text: String
  ) -> String? {
    var bytes: [UInt8] = []
    let source = Array(text.utf8)
    var index = 0

    while index < source.count {
      let byte = source[index]
      if byte == 0x25 {
        guard index + 2 < source.count,
          let high = hexadecimalValue(source[index + 1]),
          let low = hexadecimalValue(source[index + 2])
        else {
          return nil
        }
        bytes.append(UInt8(high * 16 + low))
        index += 3
      } else {
        bytes.append(byte)
        index += 1
      }
    }

    return String(validating: bytes, as: UTF8.self)
  }

  private static func hexadecimalValue(
    _ byte: UInt8
  ) -> Int? {
    switch byte {
    case 0x30...0x39:
      return Int(byte - 0x30)
    case 0x41...0x46:
      return Int(byte - 0x41 + 10)
    case 0x61...0x66:
      return Int(byte - 0x61 + 10)
    default:
      return nil
    }
  }
}
