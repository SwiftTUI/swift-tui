@_spi(Runners) package import SwiftTUIRuntime

// The web-surface input parser.
//
// `WebSurfaceInputParser` is the incremental byte parser for the WASI web
// surface's input protocol: it separates the raw terminal-input byte stream
// from newline-terminated control commands introduced by a `0x1E` byte
// (`resize`, `style`, `key`, `mouse`, `paste`). The parser is stateful — it
// buffers a partial command across `feed` calls and tracks the most recent
// reported cell-pixel size so pointer locations can be resolved to sub-cell
// precision.
//
// Split out of `WebSurfaceInput.swift` so that file stays focused on the
// `WebSurfaceInputReader` async stream and its event coalescing.

package struct WebSurfaceInputParser {
  private static let introducer: UInt8 = 0x1E

  private var bufferedCommand: [UInt8]?
  private var discardingCommand = false
  private var terminalInputParser = TerminalInputParser()
  private var cellPixelSize: PixelSize?
  private var latestGeometryRevision: HostGeometryRevision = 0

  private let session: UInt64
  private let fixedCapabilities: HostWireCapabilities?
  private var geometryRevisions: Bool
  private var hasDeclaredCapabilities = false
  private let requiresSharedViewport: Bool
  private var lastInputAt: ContinuousClock.Instant?

  package init(
    session: UInt64 = 0, fixedCapabilities: HostWireCapabilities? = nil,
    requiresSharedViewport: Bool = false
  ) {
    self.session = session
    self.requiresSharedViewport = requiresSharedViewport
    self.fixedCapabilities = fixedCapabilities
    self.geometryRevisions = fixedCapabilities?.geometryRevisions ?? false
  }

  package var hasPendingTerminalInput: Bool {
    terminalInputParser.isAwaitingEscapeDisambiguation
  }

  /// A read chunk is never a completion boundary. Readers call this after a
  /// quiet period, at EOF, or before a protocol control barrier.
  package mutating func flushTerminalInput() -> [WebSurfaceInputRecord] {
    terminalInputParser.flush().map(WebSurfaceInputRecord.input)
  }

  package mutating func flushIdleInput() -> [WebSurfaceInputRecord] {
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
  ) -> (events: [InputEvent], controlMessages: [WebSurfaceInputControlMessage]) {
    let records = feedRecords(bytes)
    return (
      records.compactMap { if case .input(let event) = $0 { event } else { nil } },
      records.compactMap { if case .control(let message) = $0 { message } else { nil } }
    )
  }

  package mutating func feedRecords(_ bytes: [UInt8]) -> [WebSurfaceInputRecord] {
    if !bytes.isEmpty { lastInputAt = .now }
    var payload: [UInt8] = []
    payload.reserveCapacity(min(bytes.count, 4096))
    var records: [WebSurfaceInputRecord] = []
    for byte in bytes {
      if discardingCommand {
        if byte == 0x0A { discardingCommand = false }
        continue
      }
      if bufferedCommand != nil {
        if byte == Self.introducer {
          // A fresh introducer abandons an orphaned, otherwise admitted record.
          // Overflow discard still runs through LF to preserve the byte budget.
          bufferedCommand = []
        } else if byte == 0x0A {
          if let text = String(validating: bufferedCommand ?? [], as: UTF8.self) {
            let parsed = parseCommand(text)
            records.append(contentsOf: parsed.controlMessages.map(WebSurfaceInputRecord.control))
            records.append(contentsOf: parsed.events.map(WebSurfaceInputRecord.input))
          }
          bufferedCommand = nil
        } else if (bufferedCommand?.count ?? 0) >= HostWireBudget.recordBytes - 1 {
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
            contentsOf: terminalInputParser.feed(payload).map(WebSurfaceInputRecord.input))
          payload.removeAll(keepingCapacity: true)
        }
        // An escape before a control belongs before it, including at chunk boundaries.
        records.append(contentsOf: terminalInputParser.flush().map(WebSurfaceInputRecord.input))
        bufferedCommand = []
      } else {
        payload.append(byte)
      }
    }
    if !payload.isEmpty {
      records.append(contentsOf: terminalInputParser.feed(payload).map(WebSurfaceInputRecord.input))
    }
    return records
  }

  private mutating func parseCommand(
    _ text: String
  ) -> (events: [InputEvent], controlMessages: [WebSurfaceInputControlMessage]) {
    if let geometry = parseGeometryCommand(text) {
      return ([], [.geometry(geometry)])
    }
    if let resize = parseResizeCommand(text) {
      return ([], [resize])
    }
    if let style = parseStyleCommand(text) {
      return ([], [style])
    }
    if let capabilities = parseCapsCommand(text) {
      return ([], [capabilities])
    }
    if let pointerCapabilities = parsePointerCommand(text) {
      return ([], [pointerCapabilities])
    }
    if let resync = parseResyncCommand(text) {
      return ([], [resync])
    }
    if let event = parseAccessibilityCommand(text) ?? parseKeyCommand(text) ?? parseMouseCommand(
      text) ?? parsePasteCommand(text)
    {
      return ([event], [])
    }
    return ([], [])
  }

  private mutating func parseGeometryCommand(_ text: String) -> HostGeometryRequest? {
    let parts = splitCommand(text)
    guard parts.count == 6 || parts.count == 7, parts[0] == "geometry",
      let revision = UInt64(parts[1]), let width = Int(parts[2]), let height = Int(parts[3]),
      let cellWidth = Int(parts[4]), let cellHeight = Int(parts[5]),
      let paragraphSpacing = parts.count == 7 ? Int(parts[6]) : 0,
      let request = HostGeometryRequest(
        revision: HostGeometryRevision(rawValue: revision),
        size: .init(width: width, height: height),
        cellPixelSize: .init(width: cellWidth, height: cellHeight),
        paragraphSpacing: paragraphSpacing
      )
    else { return nil }
    if geometryRevisions {
      guard request.revision > latestGeometryRevision else { return nil }
      latestGeometryRevision = request.revision
      cellPixelSize = request.cellPixelSize
    }
    return request
  }

  private mutating func parseResizeCommand(
    _ text: String
  ) -> WebSurfaceInputControlMessage? {
    let components = splitCommand(text)
    guard components.count == 3 || components.count == 5,
      components[0] == "resize",
      let width = Int(components[1]),
      let height = Int(components[2]),
      width > 0, height > 0,
      HostWireBudget.admits(.init(width: width, height: height))
    else {
      return nil
    }

    let cellPixelSize: PixelSize?
    if components.count == 5 {
      guard let cellWidth = Int(components[3]), let cellHeight = Int(components[4]),
        (1...HostGeometryRequest.maximumCellPitch).contains(cellWidth),
        (1...HostGeometryRequest.maximumCellPitch).contains(cellHeight)
      else { return nil }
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

  private func parseStyleCommand(
    _ text: String
  ) -> WebSurfaceInputControlMessage? {
    let prefix = "style:"
    guard text.hasPrefix(prefix) else {
      return nil
    }

    let encoded = String(text.dropFirst(prefix.count))
    guard let style = TerminalRenderStyleCodec.decodeBase64(encoded) else {
      return nil
    }
    return .style(style)
  }

  private mutating func parseCapsCommand(
    _ text: String
  ) -> WebSurfaceInputControlMessage? {
    let prefix = "caps:"
    guard text.hasPrefix(prefix) else {
      return nil
    }

    // A malformed declaration falls through to the unknown-command drop and
    // the session keeps the defaults — absence-means-today, never a failure.
    guard
      let capabilities = HostWireCapabilities.fromDeclarationJSON(
        String(text.dropFirst(prefix.count))
      )
    else {
      return nil
    }
    if fixedCapabilities == nil, !hasDeclaredCapabilities,
      !requiresSharedViewport || (capabilities.geometryRevisions && capabilities.sharedViewport)
    {
      hasDeclaredCapabilities = true
      geometryRevisions = capabilities.geometryRevisions
      latestGeometryRevision = 0
    }
    return .capabilities(capabilities)
  }

  /// Parses `pointer:<key>=<value>[:<key>=<value>…]`.
  ///
  /// Key/value tokens rather than positional fields so the page can add a
  /// pointer fact later without changing this record's arity: an unrecognized
  /// key is skipped, and a record carrying only unrecognized keys is dropped
  /// entirely (no message, no state change). `panning` is the only key today.
  private func parsePointerCommand(
    _ text: String
  ) -> WebSurfaceInputControlMessage? {
    let components = splitCommand(text)
    guard components.count >= 2, components[0] == "pointer" else {
      return nil
    }

    for token in components.dropFirst() {
      let field = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      guard field.count == 2, field[0] == "panning" else {
        continue
      }
      return .pointerCapabilities(supportsScrollPanning: field[1] == "1")
    }
    return nil
  }

  private func parseResyncCommand(
    _ text: String
  ) -> WebSurfaceInputControlMessage? {
    let prefix = "resync:"
    guard text.hasPrefix(prefix),
      let request = HostWireResyncRequest.fromRequestJSON(
        String(text.dropFirst(prefix.count))
      )
    else {
      return nil
    }
    return .resync(request)
  }

  private func parseKeyCommand(
    _ text: String
  ) -> InputEvent? {
    let components = splitCommand(text)
    guard components.count >= 3, components[0] == "key" else {
      return nil
    }

    let modifiers = parseModifiers(components.last ?? "0")
    if components[1] == "character", components.count == 4,
      let decoded = percentDecodedString(components[2]),
      let character = decoded.first
    {
      return .key(KeyPress(.character(character), modifiers: modifiers))
    }

    guard components.count == 3,
      let key = keyEvent(named: components[1])
    else {
      return nil
    }
    return .key(KeyPress(key, modifiers: modifiers))
  }

  private func parseMouseCommand(
    _ text: String
  ) -> InputEvent? {
    var components = splitCommand(text)
    var stamp: HostGeometryStamp? =
      session == 0 ? nil : HostGeometryStamp(session: session, revision: 0)
    if components.first == "mouseViewport" {
      guard components.count == 10,
        let revision = UInt64(components[1]),
        revision <= HostGeometryRequest.maximumRevision,
        let viewport = UInt64(components[2]), viewport > 0,
        viewport <= HostGeometryRequest.maximumRevision
      else { return nil }
      stamp = HostGeometryStamp(
        session: session, revision: HostGeometryRevision(rawValue: revision),
        viewportRevision: viewport)
      components.removeSubrange(1...2)
      components[0] = "mouse"
    } else if components.first == "mouseGeometry" {
      guard components.count == 9, let revision = UInt64(components[1]),
        revision > 0, revision <= HostGeometryRequest.maximumRevision
      else { return nil }
      stamp = HostGeometryStamp(
        session: session, revision: HostGeometryRevision(rawValue: revision))
      components.remove(at: 1)
      components[0] = "mouse"
    }
    guard components.count == 8,
      components[0] == "mouse",
      let x = pointerCoordinate(components[2]),
      let y = pointerCoordinate(components[3]),
      let deltaX = wheelDelta(components[5]),
      let deltaY = wheelDelta(components[6])
    else {
      return nil
    }

    let button = mouseButton(named: components[4])
    let kind: MouseEvent.Kind
    switch components[1] {
    case "down":
      guard let button else { return nil }
      kind = .down(button)
    case "up":
      guard let button else { return nil }
      kind = .up(button)
    case "cancelled":
      kind = .cancelled
    case "moved":
      kind = .moved
    case "dragged":
      guard let button else { return nil }
      kind = .dragged(button)
    case "scrolled":
      kind = .scrolled(deltaX: deltaX, deltaY: deltaY)
    default:
      return nil
    }

    var event = MouseEvent(
      kind: kind, location: pointerLocation(x: x, y: y),
      modifiers: parseModifiers(components[7])
    )
    event.hostGeometryStamp = stamp
    return .mouse(event)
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

  private func parseAccessibilityCommand(_ text: String) -> InputEvent? {
    AccessibilityActionWire.parseCommand(text).map(InputEvent.accessibility)
  }

  private func parsePasteCommand(
    _ text: String
  ) -> InputEvent? {
    let prefix = "paste:"
    guard text.hasPrefix(prefix),
      let content = percentDecodedString(String(text.dropFirst(prefix.count)))
    else {
      return nil
    }

    return .paste(.init(content: content))
  }

  private func splitCommand(
    _ text: String
  ) -> [String] {
    text.utf8.split(separator: 0x3A, omittingEmptySubsequences: false)
      .map { String(decoding: $0, as: UTF8.self) }
  }

  private func keyEvent(
    named name: String
  ) -> KeyEvent? {
    switch name {
    case "return":
      return .return
    case "space":
      return .space
    case "tab":
      return .tab
    case "arrowLeft":
      return .arrowLeft
    case "arrowRight":
      return .arrowRight
    case "arrowUp":
      return .arrowUp
    case "arrowDown":
      return .arrowDown
    case "backspace":
      return .backspace
    case "escape":
      return .escape
    case "home":
      return .home
    case "end":
      return .end
    case "insert":
      return .insert
    case "delete":
      return .delete
    case "pageUp":
      return .pageUp
    case "pageDown":
      return .pageDown
    default:
      // Function keys arrive as "f1"…"f24" (mirroring DOM `key` values
      // lowercased into this wire's naming convention). Unknown names keep
      // falling through to nil, so an older page bundle degrades to dropping
      // the key rather than misdelivering it.
      if name.count >= 2, name.hasPrefix("f"),
        let number = Int(name.dropFirst()), (1...24).contains(number)
      {
        return .functionKey(number)
      }
      return nil
    }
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

  private func parseModifiers(
    _ text: String
  ) -> EventModifiers {
    guard let rawValue = Int(text) else {
      return []
    }
    return EventModifiers(rawValue: UInt8(max(0, rawValue) & 0b111))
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
