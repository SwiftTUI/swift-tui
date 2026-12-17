import SwiftTUICore

extension TerminalInputParser {
  /// Decode an entire CSI envelope. The optional result distinguishes an
  /// unsupported key (or a release) from a malformed parameter.
  func keyboardEvent(
    final: UInt8, parameters: [UInt8]
  ) throws(TerminalInputDropReason) -> KeyPress? {
    let groups = parameters.split(separator: 0x3B, omittingEmptySubsequences: false)
    switch final {
    case 0x7E:
      return try tildeKey(groups)
    case 0x75:
      return try kittyKey(groups)
    case 0x5A where parameters.isEmpty:
      return KeyPress(.tab, modifiers: .shift)
    default:
      // Arrows, Home, End, F1...F4. A cursor position report ends in
      // the final byte of F3, but does not have this parameter shape.
      guard let key = csiTerminalKey(from: final) else { return nil }
      if parameters.isEmpty { return KeyPress(key) }
      guard groups.count == 2, groups[0] == [0x31] else { return nil }
      return try modifiedKey(key, parameter: groups[1])
    }
  }

  private func tildeKey(
    _ groups: [ArraySlice<UInt8>]
  ) throws(TerminalInputDropReason) -> KeyPress? {
    if groups.count == 3, groups[0] == [0x32, 0x37] {
      // xterm modifyOtherKeys is unambiguous even if enhanced reporting
      // is off. It does not use Kitty event types or lock bits.
      guard !groups[1].contains(0x3A),
        let key = try kittyKey(fromCodePoint: asciiInteger(from: groups[2]))
      else { return nil }
      return try modifiedKey(key, parameter: groups[1], modifyOtherKeys: true)
    }
    guard groups.count <= 2 else { return nil }
    let keyID = try asciiInteger(from: groups[0])
    let key: Key
    switch keyID {
    case 1, 7: key = .home
    case 2: key = .insert
    case 3: key = .delete
    case 4, 8: key = .end
    case 5: key = .pageUp
    case 6: key = .pageDown
    // The VT220 function-key map skips 16, 22, 27 and 30.
    case 11...15: key = .functionKey(keyID - 10)
    case 17...21: key = .functionKey(keyID - 11)
    case 23...26: key = .functionKey(keyID - 12)
    case 28...29: key = .functionKey(keyID - 13)
    case 31...34: key = .functionKey(keyID - 14)
    default: return nil
    }
    guard groups.count > 1 else { return KeyPress(key) }
    return try modifiedKey(key, parameter: groups[1])
  }

  /// Kitty CSI-u: code[:shifted[:base]] [;modifiers[:event]] [;text...].
  /// Never guess committed text from an unhandled modified chord.
  private func kittyKey(
    _ groups: [ArraySlice<UInt8>]
  ) throws(TerminalInputDropReason) -> KeyPress? {
    guard groups.count <= 3 else { throw .malformedParameter }
    let codes = groups[0].split(separator: 0x3A, omittingEmptySubsequences: false)
    guard codes.count <= 3, codes.last?.isEmpty == false else { throw .malformedParameter }
    let code = try asciiInteger(from: codes[0])
    var text: String?
    if groups.count > 2 {
      let scalars = groups[2].split(separator: 0x3A, omittingEmptySubsequences: false)
      guard scalars.count <= 64 else { throw .malformedParameter }
      var result = ""
      for token in scalars {
        let value = try asciiInteger(from: token)
        guard value >= 32, !(127...159).contains(value), let scalar = UnicodeScalar(value)
        else { throw .malformedParameter }
        result.unicodeScalars.append(scalar)
      }
      text = result
    }

    let key: Key
    if code == 0, let first = text?.first {
      // A composition may have associated text but no physical key.
      key = first == " " ? .space : .character(first)
    } else {
      guard let primary = try kittyKey(fromCodePoint: code) else { return nil }
      key = primary
    }
    var press = KeyPress(key)
    if groups.count > 1, !groups[1].isEmpty {
      guard let modified = try modifiedKey(key, parameter: groups[1], csiU: true)
      else { return nil }
      press = modified
    }
    if codes.count > 1, !codes[1].isEmpty {
      press.metadata.shiftedKey = try alternateKey(codes[1])
    }
    if codes.count > 2 { press.metadata.baseKey = try alternateKey(codes[2]) }
    press.metadata.committedText = text
    return press
  }

  private func alternateKey(
    _ bytes: ArraySlice<UInt8>
  ) throws(TerminalInputDropReason) -> Key {
    let code = try asciiInteger(from: bytes)
    guard code >= 32, !(127...159).contains(code), !(57344...63743).contains(code),
      let scalar = UnicodeScalar(code)
    else { throw .malformedParameter }
    return code == 32 ? .space : .character(Character(scalar))
  }

  /// Cursor, tilde and CSI-u events share modifier and phase handling.
  /// Ambiguous bit 8 requires a negotiated protocol or an explicit hint.
  private func modifiedKey(
    _ key: Key, parameter: ArraySlice<UInt8>,
    csiU: Bool = false, modifyOtherKeys: Bool = false
  ) throws(TerminalInputDropReason) -> KeyPress? {
    let parts = parameter.split(separator: 0x3A, omittingEmptySubsequences: false)
    guard parts.count <= 2 else { throw .malformedParameter }
    let value = try asciiInteger(from: parts[0])
    if csiU && value == 0 { throw .malformedParameter }
    let phase = try parts.count == 2 ? asciiInteger(from: parts[1]) : 1
    switch phase {
    case 1, 2: break
    case 3: return nil
    default: throw .malformedParameter
    }
    // Legacy xterm accepts 0 as the default modifier value.
    let encoded = max(1, value) - 1
    // Native Windows records carry lock state independently of the VT
    // dialect. The record pump preserves it on synthetic key envelopes.
    let mask = windowsConsole && !modifyOtherKeys ? encoded & ~0xC0 : encoded
    let keyboard = modifyOtherKeys ? .xterm : activeKeyboardProtocol
    var modifiers: EventModifiers
    switch keyboard {
    case .kitty:
      guard mask <= 255 else { return nil }
      modifiers = .init(rawValue: UInt8(mask & 63))
    case .xterm:
      guard mask <= 15 else { return nil }
      modifiers = .init(rawValue: UInt8(mask & 7))
      if mask & 8 != 0 { modifiers.insert(.meta) }
    case .classic:
      // Preserve the unambiguous CSI-u subset even when no probe ran.
      let supportedMask = csiU ? 7 | 64 | 128 : 7
      guard mask & ~supportedMask == 0 else { return nil }
      modifiers = .init(rawValue: UInt8(mask & 7))
    }
    return KeyPress(
      key, modifiers: modifiers,
      metadata: .init(
        isRepeat: phase == 2, capsLock: encoded & 64 != 0, numLock: encoded & 128 != 0)
    )
  }

  private func kittyKey(
    fromCodePoint code: Int
  ) throws(TerminalInputDropReason) -> Key? {
    switch code {
    case 9: return .tab
    case 13, 57414: return .return
    case 27: return .escape
    case 32: return .space
    case 127: return .backspace
    case 57364...57398: return .functionKey(code - 57363)
    case 57417: return .arrowLeft
    case 57418: return .arrowRight
    case 57419: return .arrowUp
    case 57420: return .arrowDown
    case 57421: return .pageUp
    case 57422: return .pageDown
    case 57423: return .home
    case 57424: return .end
    case 57425: return .insert
    case 57426: return .delete
    case 57344...63743:
      // Unknown private-use keys, including standalone modifier reports.
      return nil
    case 33...126, 160...0x10FFFF:
      guard let scalar = UnicodeScalar(code) else { throw .malformedParameter }
      return .character(Character(scalar))
    default: throw .malformedParameter
    }
  }

  /// SS3 also has a keypad Enter alias that is not a CSI key.
  func ss3Key(from byte: UInt8) -> Key? {
    byte == 0x4D ? .return : csiTerminalKey(from: byte)
  }

  private func csiTerminalKey(from byte: UInt8) -> Key? {
    switch byte {
    case 0x41: return .arrowUp
    case 0x42: return .arrowDown
    case 0x43: return .arrowRight
    case 0x44: return .arrowLeft
    case 0x48: return .home
    case 0x46: return .end
    case 0x50: return .functionKey(1)
    case 0x51: return .functionKey(2)
    case 0x52: return .functionKey(3)
    case 0x53: return .functionKey(4)
    default: return nil
    }
  }
}
