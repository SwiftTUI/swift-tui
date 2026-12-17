/// Captures only DECRPM 5522 and OSC 5522 envelopes found by the terminal
/// parser, outside bracketed paste and other control strings.
struct TerminalClipboardProbe: Sendable {
  private(set) var supported: Bool?
  private(set) var packets: [[UInt8]?] = []

  mutating func modeReport(_ parameters: [UInt8]) {
    guard supported == nil, parameters.count == 7, parameters.starts(with: "?5522;".utf8),
      let value = parameters.last, (0x30...0x34).contains(value)
    else { return }
    supported = (0x31...0x33).contains(value)
  }

  mutating func osc(_ bytes: ArraySlice<UInt8>, clipped: Bool) {
    guard bytes.starts(with: "5522;".utf8) else { return }
    let payload = bytes.dropFirst(5)
    if !clipped && payload.last == 0x9C {
      packets.append(Array(payload.dropLast()))
    } else if !clipped && payload.suffix(2).elementsEqual([0x1B, 0x5C]) {
      packets.append(Array(payload.dropLast(2)))
    } else {
      // Reject truncation and BEL-terminated transfers.
      packets.append(nil)
    }
  }

  mutating func takePackets() -> [[UInt8]?] {
    defer { packets = [] }
    return packets
  }
}

/// One text/plain transfer. Keep the uninterpreted bytes until DONE, since
/// a chunk boundary can split a multi-byte scalar or a composed character.
struct TerminalClipboardTransfer {
  static let maximumBytes = TerminalInputParser.maximumPasteBytes
  static let query = "\u{1B}[?5522$p"
  private static let mime = StyleTransportBase64.encode(Array("text/plain".utf8))
  private static let invalid = ClipboardFailure(.transport, detail: "Invalid OSC 5522 response.")

  enum Operation {
    case read(primary: Bool)
    case write(String)
  }

  enum Completion {
    case text(String?)
    case confirmed
    case failure(ClipboardFailure)
  }

  let operation: Operation
  private var opened = false
  private var receivedData = false
  private var data: [UInt8] = []
  private(set) var completion: Completion?

  init(_ operation: Operation) {
    self.operation = operation
  }

  private static func packet(_ body: String) -> String {
    "\u{1B}]5522;\(body)\u{1B}\\"
  }

  /// Use 4095 bytes so intermediate chunks are multiples of three. A
  /// conforming terminal decodes the concatenation of all write chunks.
  func send(_ write: (String) throws -> Void) throws {
    switch operation {
    case .read(let primary):
      try write(Self.packet("type=read\(primary ? ":loc=primary" : "");\(Self.mime)"))
    case .write(let text):
      guard text.utf8.count <= Self.maximumBytes else { throw ClipboardFailure(.overWireBudget) }
      try write(Self.packet("type=write"))
      var bytes = text.utf8[...]
      repeat {
        let chunk = Array(bytes.prefix(4095))
        let base64 = StyleTransportBase64.encode(chunk)
        try write(Self.packet("type=wdata:mime=\(Self.mime);\(base64)"))
        bytes = bytes.dropFirst(chunk.count)
      } while !bytes.isEmpty
      try write(Self.packet("type=wdata"))
    }
  }

  mutating func consume(_ packet: [UInt8]?) throws(ClipboardFailure) {
    guard completion == nil, let packet, packet.allSatisfy({ (0x21...0x7E).contains($0) })
    else { throw Self.invalid }
    let sections = packet.split(separator: 0x3B, omittingEmptySubsequences: false)
    guard sections.count <= 2, let metadata = sections.first, metadata.count <= 256
    else { throw Self.invalid }
    var fields: [Substring: Substring] = [:]
    for field in String(decoding: metadata, as: UTF8.self).split(
      separator: ":", omittingEmptySubsequences: false)
    {
      let entry = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      guard entry.count == 2, !entry[1].isEmpty, fields[entry[0]] == nil else { throw Self.invalid }
      fields[entry[0]] = entry[1]
    }
    let reading: Bool
    switch operation {
    case .read(let primary):
      guard fields.removeValue(forKey: "type") == "read" else { throw Self.invalid }
      if let location = fields.removeValue(forKey: "loc") {
        guard primary && location == "primary" else { throw Self.invalid }
      }
      reading = true
    case .write:
      guard fields.removeValue(forKey: "type") == "write" else { throw Self.invalid }
      reading = false
    }
    let status = fields.removeValue(forKey: "status")
    if status == "DATA" {
      guard reading, opened, fields.count == 1, fields["mime"] == Self.mime[...],
        sections.count == 2, sections[1].count <= 5464
      else { throw Self.invalid }
      let encoded = String(decoding: sections[1], as: UTF8.self)
      guard let bytes = StyleTransportBase64.decode(encoded), bytes.count <= 4096,
        StyleTransportBase64.encode(bytes) == encoded
      else { throw Self.invalid }
      guard data.count + bytes.count <= Self.maximumBytes else {
        throw ClipboardFailure(.overWireBudget)
      }
      receivedData = true
      data.append(contentsOf: bytes)
      return
    }
    // Permission and error replies replace the initial OK. Once data
    // delivery starts only DATA and DONE can finish a valid read.
    guard fields.isEmpty, sections.count == 1, !opened || status == "DONE"
    else { throw Self.invalid }
    switch status {
    case "OK" where reading && !opened:
      opened = true
    case "DONE" where reading && opened:
      guard let text = String(validating: data, as: UTF8.self) else { throw Self.invalid }
      completion = .text(receivedData ? text : nil)
    case "DONE" where !reading:
      completion = .confirmed
    case "EPERM":
      completion = .failure(.init(.permissionDenied))
    case "ENOSYS":
      completion = .failure(.init(.noClipboard))
    case "EFBIG":
      completion = .failure(.init(.overWireBudget))
    case "EBUSY", "EINVAL", "EIO":
      completion = .failure(.init(.transport, detail: "Terminal clipboard transfer failed."))
    default:
      throw Self.invalid
    }
  }
}
