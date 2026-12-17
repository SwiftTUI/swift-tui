import SwiftTUICore

/// A browser editing record keeps its target and generation until dispatch.
/// Dropping that information would turn a stale shortcut into a key for
/// whatever view happened to own focus when the pump drained.
package struct BrowserEditingInput: Sendable, Equatable {
  package enum Operation: Sendable, Equatable {
    case key(KeyPress)
    case edit(HostTextEdit)
    case command(HostEditingCommand, revision: UInt64)
    case clipboard(id: UInt64, outcome: EditorClipboardOutcome)
  }

  package let sequence: UInt64
  package let target: String
  package let generation: UInt64
  package let operation: Operation
  /// Charge the original, bounded record to the socket admission queue.
  package let byteCount: Int

  package init?(
    recordName: String, json: String, convention: TextEditingConvention
  ) {
    let fields: Set<String>
    switch recordName {
    case "key2": fields = HostContract.key2Fields
    case "textEdit2": fields = HostContract.textEdit2Fields
    case "clipboardResult2": fields = HostContract.clipboardResult2Fields
    default: return nil
    }
    guard let body = EditingRecord(json, fields: fields),
      let sequence = body.counter("sequence"), sequence > 0,
      let target = body.strings["target"], !target.isEmpty,
      let generation = body.counter("generation"), generation > 0
    else { return nil }

    let operation: Operation?
    switch recordName {
    case "key2": operation = body.key(convention: convention)
    case "textEdit2": operation = body.edit()
    default: operation = body.clipboard()
    }
    guard let operation else { return nil }
    self.sequence = sequence
    self.target = target
    self.generation = generation
    self.operation = operation
    self.byteCount = json.utf8.count + recordName.utf8.count + 3
  }
}

/// Only flat, typed fields. No implicit null, truncation, duplicate names,
/// lossy number conversion, or fallback to another record shape.
private struct EditingRecord {
  var strings: [String: String] = [:]
  var numbers: [String: Int] = [:]
  var flags: [String: Bool] = [:]

  init?(_ json: String, fields: Set<String>) {
    guard json.utf8.count <= HostWireBudget.recordBytes else { return nil }
    var scanner = CapsJSONScanner(json)
    scanner.skipWhitespace()
    guard scanner.consume("{") else { return nil }
    var remaining = fields
    repeat {
      scanner.skipWhitespace()
      guard let key = scanner.consumeString(maximumUTF8Bytes: 24),
        remaining.remove(key) != nil
      else { return nil }
      scanner.skipWhitespace()
      guard scanner.consume(":") else { return nil }
      scanner.skipWhitespace()
      switch key {
      case "start", "end", "anchor", "head", "modifiers", "dropX", "dropY":
        guard let number = scanner.consumeOffset() else { return nil }
        numbers[key] = number
      case "capsLock", "numLock":
        guard let flag = scanner.consumeBool() else { return nil }
        flags[key] = flag
      default:
        let bound =
          switch key {
          case "text", "replacement": HostContract.editingTextBytes
          case "target": HostContract.editingTargetBytes
          case "character", "alternate": HostContract.cellTextBytes
          default: 32
          }
        guard let string = scanner.consumeString(maximumUTF8Bytes: bound) else { return nil }
        strings[key] = string
      }
      scanner.skipWhitespace()
    } while scanner.consume(",")
    guard scanner.consume("}") else { return nil }
    scanner.skipWhitespace()
    guard scanner.isAtEnd else { return nil }
  }

  func counter(_ field: String) -> UInt64? {
    guard let value = strings[field], value == "0" || !value.hasPrefix("0") else { return nil }
    return HostContract.uint64(value)
  }

  func key(convention: TextEditingConvention) -> BrowserEditingInput.Operation? {
    guard let name = strings["key"], let mask = numbers["modifiers"], mask <= 63,
      let phase = strings["phase"], phase == "press" || phase == "repeat",
      let key = Key(hostName: name, character: strings["character"])
    else { return nil }
    var alternate: Key?
    if let text = strings["alternate"] {
      guard case .character = key, let base = Key(hostName: "character", character: text) else {
        return nil
      }
      alternate = base
    }
    return .key(
      .init(
        key, modifiers: .init(rawValue: UInt8(mask)),
        metadata: .init(
          convention: convention, baseKey: alternate, isRepeat: phase == "repeat",
          capsLock: flags["capsLock"] ?? false, numLock: flags["numLock"] ?? false,
          transport: .browser)))
  }

  func edit() -> BrowserEditingInput.Operation? {
    guard let revision = counter("revision") else { return nil }
    if let command = strings["command"] {
      guard numbers.isEmpty, strings.count == 5,
        let command = HostEditingCommand(rawValue: command)
      else { return nil }
      return .command(command, revision: revision)
    }
    guard let start = numbers["start"], let end = numbers["end"], start <= end,
      let replacement = strings["replacement"],
      let anchor = numbers["anchor"], let head = numbers["head"]
    else { return nil }
    let phase: HostTextEdit.Phase
    switch strings["phase"] {
    case "selection" where start == 0 && end == 0 && replacement.isEmpty: phase = .selection
    case "insert" where !replacement.isEmpty: phase = .insert
    case "paste": phase = .paste
    case "commit": phase = .commit
    default: return nil
    }
    var dropLocation: CellPoint?
    if numbers["dropX"] != nil || numbers["dropY"] != nil {
      guard phase == .paste, !replacement.isEmpty, start == 0, end == 0, anchor == 0, head == 0,
        let x = numbers["dropX"], x < HostContract.gridDimension,
        let y = numbers["dropY"], y < HostContract.gridDimension
      else { return nil }
      dropLocation = .init(x: x, y: y)
    }
    return .edit(
      .init(
        revision: revision, range: start..<end, replacement: replacement,
        anchor: anchor, head: head, phase: phase, dropLocation: dropLocation))
  }

  func clipboard() -> BrowserEditingInput.Operation? {
    guard let id = counter("requestID") else { return nil }
    let outcome: EditorClipboardOutcome
    switch (strings["outcome"], strings["text"]) {
    case ("confirmed", nil): outcome = .confirmed
    case ("denied", nil): outcome = .denied
    case ("failed", nil): outcome = .failed
    case ("timeout", nil): outcome = .timeout
    case ("text", let text?): outcome = .text(text)
    default: return nil
    }
    return .clipboard(id: id, outcome: outcome)
  }
}

extension TextEditingConvention {
  package init?(browserToken: String) {
    guard HostContract.editingConventionTokens.contains(browserToken) else { return nil }
    self.init(rawValue: browserToken)
  }
}

extension Key {
  /// Shared by legacy key input, versioned input and captured shortcuts.
  package init?(hostName name: String, character: String? = nil) {
    if name == "character" {
      guard let character, character.utf8.count <= HostContract.cellTextBytes,
        let first = character.first, character.count == 1,
        !first.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
      else { return nil }
      self = .character(first)
      return
    }
    guard character == nil else { return nil }
    switch name {
    case "return": self = .return
    case "space": self = .space
    case "tab": self = .tab
    case "arrowLeft": self = .arrowLeft
    case "arrowRight": self = .arrowRight
    case "arrowUp": self = .arrowUp
    case "arrowDown": self = .arrowDown
    case "backspace": self = .backspace
    case "escape": self = .escape
    case "home": self = .home
    case "end": self = .end
    case "insert": self = .insert
    case "delete": self = .delete
    case "pageUp": self = .pageUp
    case "pageDown": self = .pageDown
    default:
      guard HostContract.editingKeyTokens.contains(name), let number = Int(name.dropFirst()) else {
        return nil
      }
      self = .functionKey(number)
    }
  }

  var hostName: String {
    switch self {
    case .character: "character"
    case .return: "return"
    case .space: "space"
    case .tab: "tab"
    case .arrowLeft: "arrowLeft"
    case .arrowRight: "arrowRight"
    case .arrowUp: "arrowUp"
    case .arrowDown: "arrowDown"
    case .backspace: "backspace"
    case .escape: "escape"
    case .home: "home"
    case .end: "end"
    case .insert: "insert"
    case .delete: "delete"
    case .pageUp: "pageUp"
    case .pageDown: "pageDown"
    case .functionKey(let number): "f\(number)"
    }
  }
}
