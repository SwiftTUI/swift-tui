public enum TerminalControlMessage: Equatable, Sendable {
  case resize(CellSize)
  case style(TerminalRenderStyle)
}

package struct ControlMessageParser {
  private static let introducer: UInt8 = 0x1E
  private var bufferedCommand: [UInt8]? = nil
  private var isPasting = false
  private var pasteBoundaryOffset = 0
  private static let pasteStart: [UInt8] = [0x1B, 0x5B, 0x32, 0x30, 0x30, 0x7E]
  private static let pasteEnd: [UInt8] = [0x1B, 0x5B, 0x32, 0x30, 0x31, 0x7E]
  /// The records that the parser dropped and its owner did not report yet.
  package private(set) var drops = DropTally<HostRecordDropReason>()

  package init() {}

  /// Hands what the parser dropped to `mailbox`. The owner of a parser calls
  /// this after each feed.
  package mutating func reportDrops(to mailbox: RuntimeIssueMailbox.Contents) {
    drops.report(to: mailbox)
  }

  /// The byte decoder has resolved a pending paste at an idle/EOF boundary.
  /// Its framing observer must leave the same transaction at that boundary.
  package mutating func endPendingPaste() {
    isPasting = false
    pasteBoundaryOffset = 0
  }

  package mutating func feed(
    _ bytes: [UInt8]
  ) -> (payload: [UInt8], messages: [TerminalControlMessage]) {
    var payload: [UInt8] = []
    payload.reserveCapacity(bytes.count)
    var messages: [TerminalControlMessage] = []

    for byte in bytes {
      if bufferedCommand != nil {
        if byte == 0x0A {
          let command = bufferedCommand ?? []
          bufferedCommand = nil
          switch parse(command) {
          case .success(let message): messages.append(message)
          case .failure(let reason): drop(command, reason)
          }
        } else if byte == Self.introducer {
          drop(bufferedCommand ?? [], .interruptedRecord)
          bufferedCommand = []
        } else {
          bufferedCommand?.append(byte)
        }
        continue
      }

      if !isPasting, byte == Self.introducer {
        bufferedCommand = []
        continue
      }

      payload.append(byte)
      // Bracketed paste is an opaque payload even on an armed transport.
      // Match on the bytes we forward, retaining partial delimiters across
      // reads; a nested paste start inside the payload has no special role.
      let boundary = isPasting ? Self.pasteEnd : Self.pasteStart
      if byte == boundary[pasteBoundaryOffset] {
        pasteBoundaryOffset += 1
        if pasteBoundaryOffset == boundary.count {
          isPasting.toggle()
          pasteBoundaryOffset = 0
        }
      } else {
        pasteBoundaryOffset = byte == boundary[0] ? 1 : 0
      }
    }

    return (payload, messages)
  }

  private mutating func drop(_ record: [UInt8], _ reason: HostRecordDropReason) {
    drops.add(reason, detail: HostRecordDropReason.detail(ofRecord: record))
  }

  private func parse(
    _ command: [UInt8]
  ) -> Result<TerminalControlMessage, HostRecordDropReason> {
    let text = String(decoding: command, as: UTF8.self)
    if text.hasPrefix("resize:") {
      return Result { () throws(HostRecordDropReason) in try parseResize(text) }
    }
    if text.hasPrefix("style:") {
      let style = TerminalRenderStyleCodec.decodeBase64(String(text.dropFirst("style:".count)))
      return style.map { .success(.style($0)) } ?? .failure(.malformedStyle)
    }
    return .failure(.unknownRecord)
  }

  private func parseResize(
    _ text: String
  ) throws(HostRecordDropReason) -> TerminalControlMessage {
    let components = text.split(separator: ":")
    guard components.count == 3,
      let width = Int(components[1]),
      let height = Int(components[2])
    else {
      throw .malformedResize
    }

    return .resize(
      .init(
        width: max(1, width),
        height: max(1, height)
      )
    )
  }
}
