import SwiftTUICore

/// Host-declared wire capabilities: what a connected host has said it can
/// accept beyond today's deployed defaults.
///
/// WASI environment keys and the WebSocket capability record populate this
/// declaration. See ``HostWireSchema/capabilityMappings``. The default
/// declaration requests full frames without extensions.
///
/// A capability permits a specific record shape. The browser separately
/// checks each record's version before accepting it.
package struct HostWireCapabilities: Equatable, Sendable {
  /// Whether the host accepts delta records (`deltaRows`). It gates the delta
  /// record shape and nothing else.
  package var acceptsDeltaFrames: Bool

  /// Whether the host applies a delta's `styles` array as an *append* onto its
  /// retained style table, keyed by `stylesBase`.
  ///
  /// This one is negotiated rather than additive because it is a record-shape
  /// change, not a new key: a delta whose `styles` array carries only entries
  /// at index ≥ `stylesBase` would mis-index every style on a decoder that
  /// replaces its table wholesale. Absence keeps the full retransmit, byte for
  /// byte.
  package var styleAppend: Bool

  /// Host accepts captured geometry revisions and the revision-zero acknowledgement.
  package var geometryRevisions: Bool
  /// Host accepts a producer-constrained grid and correlates pointer input with its revision.
  package var sharedViewport: Bool
  /// Host can reconstruct accessibility identities from relative paths.
  package var relativeAccessibilityPaths: Bool
  /// The peer understands focus-scoped key, text and clipboard records.
  package var editingInputV2: Bool
  /// Supplied by the input device, independent of the process platform.
  package var editingConvention: TextEditingConvention

  package init(
    acceptsDeltaFrames: Bool = false,
    styleAppend: Bool = false,
    geometryRevisions: Bool = false,
    sharedViewport: Bool = false,
    relativeAccessibilityPaths: Bool = false,
    editingInputV2: Bool = false,
    editingConvention: TextEditingConvention = .unknownBrowser
  ) {
    self.acceptsDeltaFrames = acceptsDeltaFrames
    self.styleAppend = styleAppend
    self.geometryRevisions = geometryRevisions
    self.sharedViewport = sharedViewport
    self.relativeAccessibilityPaths = relativeAccessibilityPaths
    self.editingInputV2 = editingInputV2
    self.editingConvention = editingConvention
  }

  /// The encoding state a host with these capabilities receives.
  ///
  /// Constructing one **always** re-anchors the delta baseline and the
  /// transmitted-image set: a declaration marks a connection epoch. That is
  /// why every transport routes both its undeclared default and its
  /// post-declaration reset through here rather than building an encoding
  /// state itself — a transport that assembles its own can, and once did,
  /// disagree with the declaration it was handed.
  ///
  /// - Parameter announcesDebugBuild: Whether full frames carry `debugBuild`.
  ///   The host decides it, and not the client.
  package func negotiatedEncodingState(
    announcesDebugBuild: Bool = false
  ) -> HostWireEncodingState {
    HostWireEncodingState(
      deltaEnabled: acceptsDeltaFrames,
      geometryRevisionsEnabled: geometryRevisions,
      sharedViewportEnabled: geometryRevisions && sharedViewport,
      relativeAccessibilityPathsEnabled: relativeAccessibilityPaths,
      editingInputV2Enabled: editingInputV2,
      styleAppendEnabled: styleAppend,
      announcesDebugBuild: announcesDebugBuild
    )
  }

  /// The same negotiated state on a caller-chosen epoch.
  ///
  /// The epoch belongs to the declaration — which is why this overload lives
  /// here rather than at a transport, and why the negotiation totality guard
  /// keeps this file the only one allowed to build an encoding state. Its one
  /// caller is the host-wire conformance oracle: the byte-frozen fixtures name
  /// an exact `epoch`, and a process-global counter cannot reproduce one.
  /// Production paths take the counter-allocated epoch above.
  package func negotiatedEncodingState(
    epochID: HostWireEpochID
  ) -> HostWireEncodingState {
    HostWireEncodingState(
      deltaEnabled: acceptsDeltaFrames,
      geometryRevisionsEnabled: geometryRevisions,
      sharedViewportEnabled: geometryRevisions && sharedViewport,
      relativeAccessibilityPathsEnabled: relativeAccessibilityPaths,
      editingInputV2Enabled: editingInputV2,
      styleAppendEnabled: styleAppend,
      epochID: epochID
    )
  }

  /// Parses the JSON object payload of a `caps:` declaration.
  ///
  /// Tolerant by policy: unknown keys are skipped (including nested
  /// containers, so future declarations can carry structured values without
  /// breaking older parsers), known keys with mistyped values are ignored,
  /// and a repeated known key or malformed payload returns `nil`. The caller keeps the
  /// defaults, which is exactly the absence-means-today contract. Hand
  /// parsed because this type ships in the WASI-compiled runtime, which
  /// carries no JSON dependency.
  ///
  /// The tolerance is load-bearing for retirement, not just for growth: the
  /// retired `maxWebSurfaceVersion` and `supportsResync` keys now fall
  /// through to the unknown-key skip, so a client still sending either one
  /// parses exactly as if it had not. That is what lets the Swift side land
  /// this collapse ahead of the clients that emit those keys.
  package static func fromDeclarationJSON(
    _ text: String
  ) -> HostWireCapabilities? {
    guard text.utf8.count <= HostWireBudget.recordBytes else { return nil }
    var scanner = CapsJSONScanner(text)
    scanner.skipWhitespace()
    guard scanner.consume("{") else {
      return nil
    }

    var capabilities = HostWireCapabilities()
    // Track only the small, fixed vocabulary. Unknown extensions can contain
    // arbitrarily many names within the record budget.
    var declared: Set<String> = []
    scanner.skipWhitespace()
    if scanner.consume("}") {
      scanner.skipWhitespace()
      return scanner.isAtEnd ? capabilities : nil
    }

    while true {
      scanner.skipWhitespace()
      guard let key = scanner.consumeString() else {
        return nil
      }
      scanner.skipWhitespace()
      guard scanner.consume(":") else {
        return nil
      }
      scanner.skipWhitespace()

      var recognized = true
      switch key {
      case "editingInputV2":
        if let value = scanner.consumeBool() {
          capabilities.editingInputV2 = value
        } else if !scanner.skipValue() {
          return nil
        }
      case "editingConvention":
        if let value = scanner.consumeString() {
          capabilities.editingConvention =
            TextEditingConvention(browserToken: value)
            ?? .unknownBrowser
        } else if !scanner.skipValue() {
          return nil
        }
      case "acceptsDeltaFrames":
        if let value = scanner.consumeBool() {
          capabilities.acceptsDeltaFrames = value
        } else {
          guard scanner.skipValue() else { return nil }
        }
      case "sharedViewport":
        if let value = scanner.consumeBool() {
          capabilities.sharedViewport = value
        } else if !scanner.skipValue() {
          return nil
        }
      case "relativeAccessibilityPaths":
        if let value = scanner.consumeBool() {
          capabilities.relativeAccessibilityPaths = value
        } else {
          guard scanner.skipValue() else { return nil }
        }
      case "geometryRevisions":
        if let value = scanner.consumeBool() {
          capabilities.geometryRevisions = value
        } else {
          guard scanner.skipValue() else { return nil }
        }
      case "styleAppend":
        if let value = scanner.consumeBool() {
          capabilities.styleAppend = value
        } else {
          guard scanner.skipValue() else { return nil }
        }
      default:
        recognized = false
        guard scanner.skipValue() else {
          return nil
        }
      }
      if recognized && !declared.insert(key).inserted { return nil }

      scanner.skipWhitespace()
      if scanner.consume(",") {
        continue
      }
      guard scanner.consume("}") else {
        return nil
      }
      scanner.skipWhitespace()
      return scanner.isAtEnd ? capabilities : nil
    }
  }
}

/// A host request to repair delivery state without creating a new negotiated
/// connection epoch.
package struct HostWireResyncRequest: Equatable, Sendable {
  package enum Scope: Equatable, Sendable {
    case keyframe
    /// An empty list requests every image payload.
    case images([ImageWireID])
  }

  package let scope: Scope

  package init(scope: Scope) {
    self.scope = scope
  }

  /// Parses the JSON object payload of a `resync:` control record.
  ///
  /// Unknown keys are ignored for additive compatibility. Known keys and the
  /// scope token are strict so malformed repair requests cannot accidentally
  /// invalidate broader encoder state.
  package static func fromRequestJSON(
    _ text: String
  ) -> HostWireResyncRequest? {
    guard text.utf8.count <= HostWireBudget.recordBytes else { return nil }
    var scanner = CapsJSONScanner(text)
    scanner.skipWhitespace()
    guard scanner.consume("{") else {
      return nil
    }

    var scope: String?
    var imageIDs: [String]?
    scanner.skipWhitespace()
    if scanner.consume("}") {
      return nil
    }

    while true {
      scanner.skipWhitespace()
      guard let key = scanner.consumeString() else {
        return nil
      }
      scanner.skipWhitespace()
      guard scanner.consume(":") else {
        return nil
      }
      scanner.skipWhitespace()

      switch key {
      case "scope":
        guard let value = scanner.consumeString() else {
          return nil
        }
        scope = value
      case "ids":
        guard
          let value = scanner.consumeStringArray(
            maximumCount: HostWireBudget.images, maximumUTF8Bytes: 1024)
        else {
          return nil
        }
        imageIDs = value
      default:
        guard scanner.skipValue() else {
          return nil
        }
      }

      scanner.skipWhitespace()
      if scanner.consume(",") {
        continue
      }
      guard scanner.consume("}") else {
        return nil
      }
      scanner.skipWhitespace()
      guard scanner.isAtEnd else {
        return nil
      }
      switch scope {
      case "keyframe":
        return HostWireResyncRequest(scope: .keyframe)
      case "images":
        return HostWireResyncRequest(
          scope: .images((imageIDs ?? []).map(ImageWireID.init(rawValue:))))
      default:
        return nil
      }
    }
  }
}

/// Minimal JSON scanner for the `caps:` and `resync:` objects. It validates
/// the full grammar of skipped values, including nested containers, so
/// unknown future keys remain additive without admitting malformed records.
struct CapsJSONScanner {
  private let scalars: [Unicode.Scalar]
  private var index = 0

  init(_ text: String) {
    scalars = Array(text.unicodeScalars)
  }

  var isAtEnd: Bool {
    index >= scalars.count
  }

  mutating func skipWhitespace() {
    while index < scalars.count {
      switch scalars[index] {
      case " ", "\t", "\n", "\r":
        index += 1
      default:
        return
      }
    }
  }

  mutating func consume(
    _ scalar: Unicode.Scalar
  ) -> Bool {
    guard index < scalars.count, scalars[index] == scalar else {
      return false
    }
    index += 1
    return true
  }

  mutating func consumeString(maximumUTF8Bytes: Int = HostWireBudget.recordBytes) -> String? {
    var value = String.UnicodeScalarView()
    guard scanString(maximumUTF8Bytes: maximumUTF8Bytes, emit: { value.append($0) }) else {
      return nil
    }
    return String(value)
  }

  /// Exact, canonical, nonnegative JSON integers representable on wasm32.
  /// The caller still has to consume the field separator or object end.
  mutating func consumeOffset() -> Int? {
    guard !isAtEnd else { return nil }
    if consume("0") { return 0 }
    var value = 0
    let start = index
    while !isAtEnd, (48...57).contains(scalars[index].value) {
      let digit = Int(scalars[index].value) - 48
      guard value <= (Int(Int32.max) - digit) / 10 else { return nil }
      value = value * 10 + digit
      index += 1
    }
    return index == start ? nil : value
  }

  // Unknown field values and nested object keys need validation, not storage.
  // Share the decoder so skipped escapes and surrogate pairs obey the same grammar.
  private mutating func skipString() -> Bool {
    scanString(maximumUTF8Bytes: HostWireBudget.recordBytes, emit: { _ in })
  }

  private mutating func scanString(
    maximumUTF8Bytes: Int, emit: (Unicode.Scalar) -> Void
  ) -> Bool {
    guard consume("\"") else {
      return false
    }
    var byteCount = 0
    func append(_ scalar: Unicode.Scalar) -> Bool {
      let bytes: Int
      switch scalar.value {
      case 0...0x7F: bytes = 1
      case 0...0x7FF: bytes = 2
      case 0...0xFFFF: bytes = 3
      default: bytes = 4
      }
      guard bytes <= maximumUTF8Bytes - byteCount else { return false }
      byteCount += bytes
      emit(scalar)
      return true
    }
    while index < scalars.count {
      let scalar = scalars[index]
      index += 1
      if scalar == "\"" {
        return true
      }
      if scalar == "\\" {
        guard index < scalars.count else {
          return false
        }
        let escaped = scalars[index]
        index += 1
        switch escaped {
        case "\"", "\\", "/":
          guard append(escaped) else { return false }
        case "b":
          guard append("\u{0008}") else { return false }
        case "f":
          guard append("\u{000C}") else { return false }
        case "n":
          guard append("\n") else { return false }
        case "t":
          guard append("\t") else { return false }
        case "r":
          guard append("\r") else { return false }
        case "u":
          guard let firstCodeUnit = consumeHexCodeUnit() else {
            return false
          }
          let scalarValue: UInt32
          if (0xD800...0xDBFF).contains(firstCodeUnit) {
            guard consume("\\"), consume("u"),
              let secondCodeUnit = consumeHexCodeUnit(),
              (0xDC00...0xDFFF).contains(secondCodeUnit)
            else {
              return false
            }
            scalarValue =
              0x1_0000
              + (UInt32(firstCodeUnit - 0xD800) << 10)
              + UInt32(secondCodeUnit - 0xDC00)
          } else {
            guard !(0xDC00...0xDFFF).contains(firstCodeUnit) else {
              return false
            }
            scalarValue = UInt32(firstCodeUnit)
          }
          guard let decoded = Unicode.Scalar(scalarValue) else {
            return false
          }
          guard append(decoded) else { return false }
        default:
          return false
        }
        continue
      }
      guard scalar.value >= 0x20 else {
        return false
      }
      guard append(scalar) else { return false }
    }
    return false
  }

  private mutating func consumeHexCodeUnit() -> UInt16? {
    guard index + 4 <= scalars.count else {
      return nil
    }
    var value: UInt16 = 0
    for _ in 0..<4 {
      let scalar = scalars[index]
      let digit: UInt16
      switch scalar.value {
      case 0x30...0x39:
        digit = UInt16(scalar.value - 0x30)
      case 0x41...0x46:
        digit = UInt16(scalar.value - 0x41 + 10)
      case 0x61...0x66:
        digit = UInt16(scalar.value - 0x61 + 10)
      default:
        return nil
      }
      value = (value << 4) | digit
      index += 1
    }
    return value
  }

  private mutating func consumeNumber() -> Bool {
    let start = index
    _ = consume("-")
    guard index < scalars.count else {
      index = start
      return false
    }

    if scalars[index] == "0" {
      index += 1
      if index < scalars.count, ("0"..."9").contains(scalars[index]) {
        index = start
        return false
      }
    } else if ("1"..."9").contains(scalars[index]) {
      repeat {
        index += 1
      } while index < scalars.count && ("0"..."9").contains(scalars[index])
    } else {
      index = start
      return false
    }

    if consume(".") {
      guard index < scalars.count, ("0"..."9").contains(scalars[index]) else {
        index = start
        return false
      }
      repeat {
        index += 1
      } while index < scalars.count && ("0"..."9").contains(scalars[index])
    }

    if index < scalars.count, scalars[index] == "e" || scalars[index] == "E" {
      index += 1
      if index < scalars.count, scalars[index] == "+" || scalars[index] == "-" {
        index += 1
      }
      guard index < scalars.count, ("0"..."9").contains(scalars[index]) else {
        index = start
        return false
      }
      repeat {
        index += 1
      } while index < scalars.count && ("0"..."9").contains(scalars[index])
    }
    return true
  }

  mutating func consumeBool() -> Bool? {
    if consumeLiteral("true") {
      return true
    }
    if consumeLiteral("false") {
      return false
    }
    return nil
  }

  mutating func consumeStringArray(maximumCount: Int, maximumUTF8Bytes: Int) -> [String]? {
    guard consume("[") else {
      return nil
    }
    skipWhitespace()
    if consume("]") {
      return []
    }

    var values: [String] = []
    while true {
      skipWhitespace()
      guard values.count < maximumCount,
        let value = consumeString(maximumUTF8Bytes: maximumUTF8Bytes),
        value.utf8.count <= maximumUTF8Bytes
      else { return nil }
      values.append(value)
      skipWhitespace()
      if consume(",") {
        continue
      }
      guard consume("]") else {
        return nil
      }
      return values
    }
  }

  private mutating func consumeLiteral(
    _ literal: String
  ) -> Bool {
    let literalScalars = Array(literal.unicodeScalars)
    guard index + literalScalars.count <= scalars.count else {
      return false
    }
    for (offset, scalar) in literalScalars.enumerated()
    where scalars[index + offset] != scalar {
      return false
    }
    index += literalScalars.count
    return true
  }

  /// Skips one well-formed JSON value of any shape. Nesting is capped so an
  /// untrusted control record cannot exhaust the native stack.
  mutating func skipValue(
    nestingDepth: Int = 0
  ) -> Bool {
    skipWhitespace()
    guard index < scalars.count else {
      return false
    }
    switch scalars[index] {
    case "\"":
      return skipString()
    case "{":
      return skipObject(nestingDepth: nestingDepth)
    case "[":
      return skipArray(nestingDepth: nestingDepth)
    default:
      if consumeBool() != nil {
        return true
      }
      if consumeLiteral("null") {
        return true
      }
      return consumeNumber()
    }
  }

  private mutating func skipObject(
    nestingDepth: Int
  ) -> Bool {
    guard nestingDepth < 128, consume("{") else {
      return false
    }
    skipWhitespace()
    if consume("}") {
      return true
    }
    while true {
      skipWhitespace()
      guard skipString() else {
        return false
      }
      skipWhitespace()
      guard consume(":") else {
        return false
      }
      guard skipValue(nestingDepth: nestingDepth + 1) else {
        return false
      }
      skipWhitespace()
      if consume(",") {
        continue
      }
      return consume("}")
    }
  }

  private mutating func skipArray(
    nestingDepth: Int
  ) -> Bool {
    guard nestingDepth < 128, consume("[") else {
      return false
    }
    skipWhitespace()
    if consume("]") {
      return true
    }
    while true {
      guard skipValue(nestingDepth: nestingDepth + 1) else {
        return false
      }
      skipWhitespace()
      if consume(",") {
        continue
      }
      return consume("]")
    }
  }
}
