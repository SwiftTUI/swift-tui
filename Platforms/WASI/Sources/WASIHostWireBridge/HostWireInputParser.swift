@_spi(Launch) package import SwiftTUIRuntime

// The host wire input parser.
//
// `HostWireInputParser` is the incremental byte parser for the host
// wire's input protocol: it separates the raw terminal-input byte stream
// from newline-terminated control commands introduced by a `0x1E` byte.
// docs/HOST-WIRE-CONTRACT.md lists the commands. The parser is stateful — it
// buffers a partial command across `feed` calls and tracks the most recent
// reported cell-pixel size so pointer locations can be resolved to sub-cell
// precision.
//
// Split out of `HostWireInput.swift` so that file stays focused on the
// `HostWireInputReader` async stream and its event coalescing.

package struct HostWireInputParser {
  private static let introducer: UInt8 = 0x1E

  private var bufferedCommand: [UInt8]?
  private var discardingCommand = false
  private var terminalInputParser = TerminalInputParser()
  private var cellPixelSize: PixelSize?
  private var latestGeometryRevision: HostGeometryRevision = 0

  private let session: UInt64
  private let fixedCapabilities: HostWireCapabilities?
  private var geometryRevisions: Bool
  private var editingInputV2: Bool
  private var editingConvention: TextEditingConvention
  private var hasDeclaredCapabilities = false
  private let requiresSharedViewport: Bool
  private var lastInputAt: ContinuousClock.Instant?
  /// The records that the parser dropped and its owner did not report yet.
  package private(set) var drops = DropTally<HostRecordDropReason>()

  package init(
    session: UInt64 = 0, fixedCapabilities: HostWireCapabilities? = nil,
    requiresSharedViewport: Bool = false
  ) {
    self.session = session
    self.requiresSharedViewport = requiresSharedViewport
    self.fixedCapabilities = fixedCapabilities
    self.geometryRevisions = fixedCapabilities?.geometryRevisions ?? false
    self.editingInputV2 = fixedCapabilities?.editingInputV2 ?? false
    self.editingConvention = fixedCapabilities?.editingConvention ?? .unknownBrowser
  }

  /// Hands what the parser dropped, of the records and of the terminal input
  /// between them, to `mailbox`. The owner of a parser calls this after each
  /// feed and each flush.
  package mutating func reportDrops(to mailbox: RuntimeIssueMailbox.Contents) {
    drops.report(to: mailbox)
    terminalInputParser.reportDrops(to: mailbox)
  }

  package var hasPendingTerminalInput: Bool {
    terminalInputParser.isAwaitingEscapeDisambiguation
  }

  /// A read chunk is never a completion boundary. Readers call this after a
  /// quiet period, at EOF, or before a protocol control barrier.
  package mutating func flushTerminalInput() -> [HostWireInputRecord] {
    terminalInputParser.flush().map(HostWireInputRecord.input)
  }

  package mutating func flushIdleInput() -> [HostWireInputRecord] {
    guard let lastInputAt,
      lastInputAt.duration(to: .now)
        >= .milliseconds(InputReaderTiming.escapeDisambiguationDelayMilliseconds)
    else { return [] }
    return flushTerminalInput()
  }

  /// The bytes of a control record the parser is still holding, waiting for
  /// its terminating newline. Empty when nothing is buffered.
  ///
  /// Exposed because parser fragments belong to exactly one connection: the
  /// WebHost reader has to be able to see, and discard, a fragment left behind
  /// when a client is replaced. Raw terminal fragments are also connection-owned
  /// and survive ordinary read boundaries.
  package var bufferedCommandBytes: [UInt8] {
    bufferedCommand ?? []
  }

  /// Compatibility projection for callers that inspect record kinds separately.
  /// Production readers use `feedRecords` to retain controls as queue barriers.
  package mutating func feed(
    _ bytes: [UInt8]
  ) -> (events: [InputEvent], controlMessages: [HostWireInputControlMessage]) {
    let records = feedRecords(bytes)
    return (
      records.compactMap { if case .input(let event) = $0 { event } else { nil } },
      records.compactMap { if case .control(let message) = $0 { message } else { nil } }
    )
  }

  package mutating func feedRecords(_ bytes: [UInt8]) -> [HostWireInputRecord] {
    if !bytes.isEmpty { lastInputAt = .now }
    var payload: [UInt8] = []
    payload.reserveCapacity(min(bytes.count, 4096))
    var records: [HostWireInputRecord] = []
    for byte in bytes {
      if discardingCommand {
        if byte == 0x0A { discardingCommand = false }
        continue
      }
      if bufferedCommand != nil {
        if byte == Self.introducer {
          // A fresh introducer abandons an orphaned, otherwise admitted record.
          // Overflow discard still runs through LF to preserve the byte budget.
          drop(bufferedCommand ?? [], .interruptedRecord)
          bufferedCommand = []
        } else if byte == 0x0A {
          if let record = parseRecord(bufferedCommand ?? []) { records.append(record) }
          bufferedCommand = nil
        } else if (bufferedCommand?.count ?? 0) >= HostWireBudget.recordBytes - 1 {
          drop(bufferedCommand ?? [], .oversizedRecord)
          bufferedCommand = nil
          discardingCommand = true
        } else {
          bufferedCommand?.append(byte)
        }
        continue
      }
      if byte == Self.introducer {
        if !payload.isEmpty {
          records.append(
            contentsOf: terminalInputParser.feed(payload).map(HostWireInputRecord.input))
          payload.removeAll(keepingCapacity: true)
        }
        // An escape before a control belongs before it, including at chunk boundaries.
        records.append(contentsOf: terminalInputParser.flush().map(HostWireInputRecord.input))
        bufferedCommand = []
      } else {
        payload.append(byte)
      }
    }
    if !payload.isEmpty {
      records.append(contentsOf: terminalInputParser.feed(payload).map(HostWireInputRecord.input))
    }
    return records
  }

  private mutating func drop(_ record: [UInt8], _ reason: HostRecordDropReason) {
    drops.add(reason, detail: HostRecordDropReason.detail(ofRecord: record))
  }

  /// The effect of one record, or `nil` when it has none. ``drops`` has the
  /// records that cannot be read. The others without an effect have none by
  /// design, as their parsers say.
  private mutating func parseRecord(_ bytes: [UInt8]) -> HostWireInputRecord? {
    let record = Result { () throws(HostRecordDropReason) -> HostWireInputRecord? in
      guard let text = String(validating: bytes, as: UTF8.self) else { throw .invalidUTF8 }
      return try parseRecord(text)
    }
    switch record {
    case .success(let record): return record
    case .failure(let reason):
      drop(bytes, reason)
      return nil
    }
  }

  private mutating func parseRecord(
    _ text: String
  ) throws(HostRecordDropReason) -> HostWireInputRecord? {
    let name = text.utf8.prefix { $0 != 0x3A }
    /// What follows the first colon.
    func payload() -> String {
      String(decoding: text.utf8.dropFirst(name.count + 1), as: UTF8.self)
    }
    switch String(decoding: name, as: UTF8.self) {
    case "geometry": return try parseGeometry(text).map { .control(.geometry($0)) }
    case "resize": return .control(try parseResize(text))
    case "style":
      guard let style = TerminalRenderStyleCodec.decodeBase64(payload()) else {
        throw .malformedStyle
      }
      return .control(.style(style))
    case "caps": return .control(.capabilities(try parseCapabilities(payload())))
    case "pointer": return try parsePointer(text).map(HostWireInputRecord.control)
    case "resync":
      guard let request = HostWireResyncRequest.fromRequestJSON(payload()) else {
        throw .malformedResync
      }
      return .control(.resync(request))
    case "accessibility":
      return .input(.accessibility(try AccessibilityActionWire.parseCommand(text)))
    case "key": return try parseKey(text).map { .input(.key($0)) }
    case "key2", "textEdit2", "clipboardResult2":
      guard editingInputV2,
        let input = BrowserEditingInput(
          recordName: String(decoding: name, as: UTF8.self), json: payload(),
          convention: editingConvention)
      else { throw .malformedEditingInput }
      return .editing(input)
    case "mouse2":
      guard editingInputV2 else { throw .malformedMouse }
      return .input(.mouse(try parseMouse(text)))
    case "mouse", "mouseGeometry", "mouseViewport": return .input(.mouse(try parseMouse(text)))
    case "paste":
      guard let content = percentDecodedString(payload()) else { throw .malformedPaste }
      return .input(.paste(.init(content: content)))
    default: throw .unknownRecord
    }
  }

  /// A geometry that a newer one overtook lost its race, and has no effect.
  private mutating func parseGeometry(
    _ text: String
  ) throws(HostRecordDropReason) -> HostGeometryRequest? {
    let parts = splitCommand(text)
    guard parts.count == 6,
      let revision = UInt64(parts[1]), let width = Int(parts[2]), let height = Int(parts[3]),
      let cellWidth = Int(parts[4]), let cellHeight = Int(parts[5]),
      let request = HostGeometryRequest(
        revision: HostGeometryRevision(rawValue: revision),
        size: .init(width: width, height: height),
        cellPixelSize: .init(width: cellWidth, height: cellHeight)
      )
    else { throw .malformedGeometry }
    if geometryRevisions {
      guard request.revision > latestGeometryRevision else { return nil }
      latestGeometryRevision = request.revision
      cellPixelSize = request.cellPixelSize
    }
    return request
  }

  private mutating func parseResize(
    _ text: String
  ) throws(HostRecordDropReason) -> HostWireInputControlMessage {
    let components = splitCommand(text)
    guard components.count == 3 || components.count == 5,
      let width = Int(components[1]),
      let height = Int(components[2])
    else {
      throw .malformedResize
    }
    guard width > 0, height > 0, HostWireBudget.admits(.init(width: width, height: height)) else {
      throw .rejectedSize
    }

    let cellPixelSize: PixelSize?
    if components.count == 5 {
      guard let cellWidth = Int(components[3]), let cellHeight = Int(components[4]),
        (1...HostGeometryRequest.maximumCellPitch).contains(cellWidth),
        (1...HostGeometryRequest.maximumCellPitch).contains(cellHeight)
      else { throw .malformedResize }
      cellPixelSize = .init(width: cellWidth, height: cellHeight)
    } else {
      cellPixelSize = nil
    }
    if latestGeometryRevision == 0 { self.cellPixelSize = cellPixelSize }

    return .resize(
      .init(width: width, height: height),
      cellPixelSize: cellPixelSize
    )
  }

  /// A malformed declaration is dropped and the session keeps the defaults:
  /// a record that is absent means the bytes of today, and never a failure.
  private mutating func parseCapabilities(
    _ json: String
  ) throws(HostRecordDropReason) -> HostWireCapabilities {
    guard let capabilities = HostWireCapabilities.fromDeclarationJSON(json) else {
      throw .malformedCapabilities
    }
    if fixedCapabilities == nil, !hasDeclaredCapabilities,
      !requiresSharedViewport || (capabilities.geometryRevisions && capabilities.sharedViewport)
    {
      hasDeclaredCapabilities = true
      geometryRevisions = capabilities.geometryRevisions
      editingInputV2 = capabilities.editingInputV2
      editingConvention = capabilities.editingConvention
      latestGeometryRevision = 0
    }
    return capabilities
  }

  /// Parses `pointer:<key>=<value>[:<key>=<value>…]`.
  ///
  /// Key/value tokens rather than positional fields so the page can add a
  /// pointer fact later without changing this record's arity: an unrecognized
  /// key is skipped, and a record carrying only unrecognized keys has no
  /// effect. `panning` is the only key today.
  private func parsePointer(
    _ text: String
  ) throws(HostRecordDropReason) -> HostWireInputControlMessage? {
    let components = splitCommand(text)
    guard components.count >= 2 else { throw .malformedPointer }

    for token in components.dropFirst() {
      let field = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      guard field.count == 2, field[0] == "panning" else {
        continue
      }
      return .pointerCapabilities(supportsScrollPanning: field[1] == "1")
    }
    return nil
  }

  /// A key name that this version does not know has no effect, so an older
  /// page and a newer framework, or the reverse, lose the key and deliver no
  /// other one.
  private mutating func parseKey(_ text: String) throws(HostRecordDropReason) -> KeyPress? {
    let components = splitCommand(text)
    let key: Key
    if components.count == 4, components[1] == "character" {
      // Legacy key records consume the first grapheme of a decoded string.
      // key2 requires a single grapheme and rejects any suffix.
      guard let character = percentDecodedString(components[2])?.first else { throw .malformedKey }
      key = .character(character)
    } else {
      guard components.count == 3, components[1] != "character" else { throw .malformedKey }
      guard let decoded = Key(hostName: components[1]) else { return nil }
      key = decoded
    }
    return KeyPress(
      key, modifiers: try modifiers(components[components.count - 1]),
      metadata: .init(convention: editingConvention, transport: .browser))
  }

  private mutating func parseMouse(
    _ text: String
  ) throws(HostRecordDropReason) -> MouseEvent {
    var components = splitCommand(text)
    var stamp: HostGeometryStamp? =
      session == 0 ? nil : HostGeometryStamp(session: session, revision: 0)
    let versioned = components.first == "mouse2"
    var pointerID = 0
    var clickCount = 0
    var isTouch = false
    if versioned {
      guard components.count == 13,
        let revision = UInt64(components[1]), revision <= HostGeometryRequest.maximumRevision,
        let viewport = UInt64(components[2]), viewport <= HostGeometryRequest.maximumRevision,
        let id = Int(components[3]), (0...Int(Int32.max)).contains(id),
        let count = Int(components[4]), (0...255).contains(count),
        components[5] == "0" || components[5] == "1"
      else { throw .malformedMouse }
      stamp = .init(
        session: session, revision: .init(rawValue: revision),
        viewportRevision: viewport == 0 ? nil : viewport)
      pointerID = id
      clickCount = count
      isTouch = components[5] == "1"
      components.removeSubrange(1...5)
    } else if components.first == "mouseViewport" {
      guard components.count == 10,
        let revision = UInt64(components[1]),
        revision <= HostGeometryRequest.maximumRevision,
        let viewport = UInt64(components[2]), viewport > 0,
        viewport <= HostGeometryRequest.maximumRevision
      else { throw .malformedMouse }
      stamp = HostGeometryStamp(
        session: session, revision: HostGeometryRevision(rawValue: revision),
        viewportRevision: viewport)
      components.removeSubrange(1...2)
      components[0] = "mouse"
    } else if components.first == "mouseGeometry" {
      guard components.count == 9, let revision = UInt64(components[1]),
        revision > 0, revision <= HostGeometryRequest.maximumRevision
      else { throw .malformedMouse }
      stamp = HostGeometryStamp(
        session: session, revision: HostGeometryRevision(rawValue: revision))
      components.remove(at: 1)
      components[0] = "mouse"
    }
    guard components.count == 8,
      let x = pointerCoordinate(components[2]),
      let y = pointerCoordinate(components[3]),
      let deltaX = wheelDelta(components[5]),
      let deltaY = wheelDelta(components[6])
    else {
      throw .malformedMouse
    }

    let button = mouseButton(named: components[4])
    let kind: MouseEvent.Kind
    switch components[1] {
    case "down":
      guard let button else { throw .malformedMouse }
      kind = .down(button)
    case "up":
      guard let button else { throw .malformedMouse }
      kind = .up(button)
    case "cancelled":
      kind = .cancelled
    case "moved":
      kind = .moved
    case "dragged":
      guard let button else { throw .malformedMouse }
      kind = .dragged(button)
    case "scrolled":
      kind = .scrolled(deltaX: deltaX, deltaY: deltaY)
    default:
      throw .malformedMouse
    }

    var event = MouseEvent(
      kind: kind, location: pointerLocation(x: x, y: y),
      modifiers: try modifiers(components[7], maximum: versioned ? 63 : 7)
    )
    event.pointerID = pointerID
    event.clickCount = clickCount
    event.isTouch = isTouch
    event.hostGeometryStamp = stamp
    return event
  }

  /// A wire coordinate: a decimal number (`[+-]digits[.digits][(e|E)[+-]digits]`,
  /// no hexadecimal, infinity or NaN spelling) of magnitude at most
  /// `HostWireBudget.pointerMagnitude` cells. Anything else drops the record.
  private func pointerCoordinate(_ text: String) -> Double? {
    guard Self.isDecimalNumber(text.utf8), let value = Double(text), value.isFinite,
      value.magnitude <= Double(HostWireBudget.pointerMagnitude)
    else {
      return nil
    }
    return value
  }

  /// A wire wheel delta: a decimal integer of magnitude at most
  /// `HostWireBudget.pointerMagnitude`, on every platform's `Int` width.
  private func wheelDelta(_ text: String) -> Int? {
    guard let value = Int(text), value.magnitude <= UInt(HostWireBudget.pointerMagnitude) else {
      return nil
    }
    return value
  }

  private static func isDecimalNumber(_ bytes: String.UTF8View) -> Bool {
    var index = bytes.startIndex
    func skipDigits() -> Int {
      var count = 0
      while index < bytes.endIndex, (0x30...0x39).contains(bytes[index]) {
        count += 1
        index = bytes.index(after: index)
      }
      return count
    }
    func skipSign() {
      if index < bytes.endIndex, bytes[index] == 0x2B || bytes[index] == 0x2D {
        index = bytes.index(after: index)
      }
    }
    skipSign()
    var mantissaDigits = skipDigits()
    if index < bytes.endIndex, bytes[index] == 0x2E {
      index = bytes.index(after: index)
      mantissaDigits += skipDigits()
    }
    guard mantissaDigits > 0 else {
      return false
    }
    if index < bytes.endIndex, bytes[index] == 0x45 || bytes[index] == 0x65 {
      index = bytes.index(after: index)
      skipSign()
      guard skipDigits() > 0 else {
        return false
      }
    }
    return index == bytes.endIndex
  }

  private func pointerLocation(
    x: Double,
    y: Double
  ) -> PointerLocation {
    let location = Point(x: x, y: y)
    guard let cellPixelSize else {
      return .subCell(
        location: location,
        source: .webPixels,
        metrics: .estimated
      )
    }
    return .subCell(
      location: location,
      source: .webPixels,
      metrics: CellPixelMetrics(
        width: cellPixelSize.width,
        height: cellPixelSize.height,
        source: .reported
      ),
      rawPixel: PixelPoint(
        x: x * Double(cellPixelSize.width),
        y: y * Double(cellPixelSize.height)
      )
    )
  }

  private func splitCommand(
    _ text: String
  ) -> [String] {
    text.utf8.split(separator: 0x3A, omittingEmptySubsequences: false)
      .map { String(decoding: $0, as: UTF8.self) }
  }

  private func mouseButton(
    named name: String
  ) -> MouseButton? {
    switch name {
    case "primary":
      return .primary
    case "middle":
      return .middle
    case "secondary":
      return .secondary
    case "none":
      return nil
    default:
      return nil
    }
  }

  /// Legacy masks are exactly three bits. Silently stripping a new bit can
  /// turn an unrecognized chord into text or an unmodified activation.
  private func modifiers(
    _ text: String, maximum: UInt8 = 7
  ) throws(HostRecordDropReason) -> EventModifiers {
    guard let value = UInt8(text), value <= maximum, String(value) == text
    else { throw .malformedModifiers }
    return EventModifiers(rawValue: value)
  }

  private func percentDecodedString(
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

  private func hexadecimalValue(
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
