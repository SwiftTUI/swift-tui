import SwiftTUICore

/// Incrementally parses terminal bytes into normalized keyboard and mouse
/// events.
public struct TerminalInputParser: Sendable {
  private var bufferedBytes: [UInt8] = []
  private var mouseCoordinateMode: MouseCoordinateMode
  private var keyboardProtocol: TerminalKeyboardProtocol
  private var envelopeProtocol: TerminalKeyboardProtocol?
  private(set) var windowsConsole = false
  private var discardingCSI = false
  private var discardingPaste = false
  // Only a runtime consumer can dispatch rejection feedback to an editor.
  // Standalone parsers and keyboard-only projections never see a sentinel.
  var reportsRejectedPastes = false
  private var pasteSearchOffset = 0
  private var controlSearchOffset = 0
  private var clippedControl = false

  // Keep retained storage bounded even when a terminator never arrives.
  static let maximumPasteBytes = 8 * 1024 * 1024
  private static let maximumControlBytes = 8 * 1024
  private static let maximumParameterBytes = 1024

  /// Only a probe parser asks for reports. Other readers always consume
  /// private replies without interpreting them as input, even after a timeout.
  var collectsKeyboardReplies = false
  private(set) var keyboardFlagsReply: Int?
  private(set) var receivedDeviceAttributes = false
  // The live reader never stores OSC contents. A synchronous clipboard
  // query opts into capturing its own packets, using the same framing.
  var clipboardProbe: TerminalClipboardProbe?

  var hasIncompleteEnvelope: Bool { !bufferedBytes.isEmpty || discardingCSI }

  var activeKeyboardProtocol: TerminalKeyboardProtocol {
    envelopeProtocol ?? keyboardProtocol
  }

  /// What the parser dropped and its owner did not report yet.
  package private(set) var drops = DropTally<TerminalInputDropReason>()

  /// Decode UTF-8, VT keys and unambiguous enhanced keys without probing.
  public init() {
    self.init(keyboardProtocol: .classic)
  }

  /// Decode bytes under a known protocol. Does not send any terminal commands.
  public init(keyboardProtocol: TerminalKeyboardProtocol) {
    self.init(mouseCoordinateMode: .cells, keyboardProtocol: keyboardProtocol)
  }

  package init(
    mouseCoordinateMode: MouseCoordinateMode,
    keyboardProtocol: TerminalKeyboardProtocol = .classic,
    windowsConsole: Bool = false
  ) {
    self.mouseCoordinateMode = mouseCoordinateMode
    self.keyboardProtocol = keyboardProtocol
    self.windowsConsole = windowsConsole
  }

  /// A mode change only applies to envelopes that begin after it.
  mutating func updateKeyboardProtocol(_ mode: TerminalKeyboardProtocol) {
    keyboardProtocol = mode
  }

  /// Refreshes interpretation without discarding an incomplete input sequence.
  mutating func updateMouseCoordinateMode(_ mode: MouseCoordinateMode) {
    mouseCoordinateMode = mode
  }

  /// Hands what the parser dropped to `mailbox`. The owner of a parser calls
  /// this after each feed and each flush.
  package mutating func reportDrops(to mailbox: RuntimeIssueMailbox.Contents) {
    drops.report(to: mailbox)
  }

  /// Feeds raw bytes into the parser and returns any completed input events.
  public mutating func feed(_ bytes: [UInt8]) -> [InputEvent] {
    var events: [InputEvent] = []
    var remaining = bytes[...]
    while !remaining.isEmpty {
      // Chunk bulk input so neither discarded payloads nor a long run of
      // ordinary keystrokes materialize an unbounded working buffer.
      let batch = remaining.prefix(4096)
      bufferedBytes.append(contentsOf: batch)
      remaining = remaining.dropFirst(batch.count)
      parsing: while !bufferedBytes.isEmpty {
        switch parseNextStep() {
        case .event(let event):
          events.append(withSource(event))
        case .unsupported, .dropped:
          break
        case .incomplete:
          envelopeProtocol = activeKeyboardProtocol
          break parsing
        }
        envelopeProtocol = nil
      }
    }
    return events
  }

  private func withSource(_ event: InputEvent) -> InputEvent {
    guard case .key(var press) = event else { return event }
    if windowsConsole {
      press.metadata.convention = .desktop
      press.metadata.transport = .windows
    } else {
      switch activeKeyboardProtocol {
      case .classic: press.metadata.transport = .classic
      case .xterm: press.metadata.transport = .xterm
      case .kitty: press.metadata.transport = .kitty
      }
    }
    return .key(press)
  }

  /// The short idle timer resolves *ambiguous* Alt chords and a lone Escape.
  /// A complete introducer with parameters is already unambiguous. In particular,
  /// a slow paste or an OSC reply must not turn into keystrokes after a pause.
  var needsIdleFlush: Bool {
    bufferedBytes.count <= 2 && bufferedBytes.first == 0x1B
      // A clipboard reply can pause immediately after the OSC introducer.
      // Resolving it as Alt+] would turn the entire payload into input.
      && bufferedBytes.last != 0x5D
      && isAwaitingEscapeDisambiguation && !discardingCSI
  }

  /// A pending envelope that an explicit flush can resolve or discard.
  /// The live reader times out only ambiguous prefixes. Complete paste
  /// and control introducers stay framed until their terminator or EOF.
  package var isAwaitingEscapeDisambiguation: Bool {
    if bufferedBytes.count == 1 && bufferedBytes[0] == 0x1B {
      return true
    }
    return isIncompleteSS3 || bufferedBytes.first == 0x9B
      || bufferedBytes.starts(with: [0x1B, 0x5B])
      || unterminatedControlStringIntroducer != nil
  }

  private var isIncompleteSS3: Bool { bufferedBytes == [0x1B, 0x4F] }

  /// The control-string introducer byte when the buffer holds an
  /// unterminated OSC/DCS/PM/APC prefix, else `nil`.
  private var unterminatedControlStringIntroducer: UInt8? {
    if let first = bufferedBytes.first, [0x90, 0x98, 0x9D, 0x9E, 0x9F].contains(first) {
      return controlStringEnd(prefixLength: 1, terminatesWithBEL: first == 0x9D) == nil
        ? first : nil
    }
    guard bufferedBytes.count >= 2, bufferedBytes[0] == 0x1B else {
      return nil
    }
    let introducer = bufferedBytes[1]
    switch introducer {
    case 0x5D:
      return controlStringEnd(prefixLength: 2, terminatesWithBEL: true) == nil
        ? introducer : nil
    case 0x50, 0x58, 0x5E, 0x5F:
      return controlStringEnd(prefixLength: 2, terminatesWithBEL: false) == nil
        ? introducer : nil
    default:
      return nil
    }
  }

  /// Resolves incomplete escape input at an explicit idle timeout or EOF.
  ///
  /// A bare ESC stays buffered by `parseNextStep()` because it is
  /// byte-identical to the first byte of a real Escape keypress and of every
  /// escape sequence. The input reader calls this on a short idle timeout (the vim
  /// `ttimeoutlen` model) to commit a bare Escape once no continuation byte has
  /// followed. If a lone ESC was pending, this function returns `[.key(.escape)]`.
  /// Bare CSI, SS3 and seven-bit control introducers resolve to Alt chords;
  /// incomplete control payloads are discarded and unfinished paste text is recovered.
  public mutating func flush() -> [InputEvent] {
    guard isAwaitingEscapeDisambiguation else {
      return []
    }
    defer {
      envelopeProtocol = nil
      controlSearchOffset = 0
      clippedControl = false
      pasteSearchOffset = 0
    }
    let csi: [UInt8] = bufferedBytes.first == 0x9B ? [0x9B] : [0x1B, 0x5B]
    if bufferedBytes.starts(with: csi + [0x32, 0x30, 0x30, 0x7E]) {
      // A paste can hold a secret, so the issue has its length and not its text.
      guard !discardingPaste else { return [] }
      defer { bufferedBytes.removeAll() }
      let payload = bufferedBytes.dropFirst(csi.count + 4)
      guard payload.count <= Self.maximumPasteBytes else {
        drops.add(.oversizedPaste, detail: nil)
        return reportsRejectedPastes ? [.paste(.oversized)] : []
      }
      guard let content = String(validating: payload, as: UTF8.self) else {
        drops.add(.invalidUTF8, detail: "\(payload.count) paste bytes")
        return []
      }
      drops.add(.unterminatedPaste, detail: "\(payload.count) bytes")
      return [.paste(PasteEvent(content: content))]
    }
    if isIncompleteSS3 || bufferedBytes == [0x1B, 0x5B] {
      let character = Character(UnicodeScalar(bufferedBytes[1]))
      bufferedBytes.removeAll(keepingCapacity: true)
      return [withSource(.key(KeyPress(.character(character), modifiers: .alt)))]
    }
    if bufferedBytes.first == 0x9B || bufferedBytes.starts(with: [0x1B, 0x5B]) {
      drops.add(.unterminatedSequence, detail: "\(bufferedBytes.count) CSI bytes")
      bufferedBytes.removeAll(keepingCapacity: true)
      return []
    }
    if let introducer = unterminatedControlStringIntroducer {
      // At an explicit timeout/EOF, ESC + introducer resolves to Alt+letter.
      // C1 introducers never represent an Alt chord. Anything longer
      // is a control string whose terminator never arrived: discard it
      // whole rather than typing the payload as literal text (F139).
      let isBareChord = bufferedBytes.count == 2 && bufferedBytes[0] == 0x1B
      defer { bufferedBytes.removeAll(keepingCapacity: true) }
      guard isBareChord else {
        // Keep only a complete numeric OSC opcode. A malformed header,
        // DCS, PM or APC may contain user data directly after the prefix.
        let prefixLength = bufferedBytes.first == 0x1B ? 2 : 1
        var command = bufferedBytes.prefix(prefixLength)
        if introducer == 0x5D || introducer == 0x9D {
          let header = bufferedBytes.dropFirst(prefixLength).prefix(6)
          let digits = header.prefix { (0x30...0x39).contains($0) }
          if header.dropFirst(digits.count).first == 0x3B {
            command = bufferedBytes.prefix(prefixLength + digits.count)
          }
        }
        drops.add(
          .unterminatedSequence,
          detail: "\(RuntimeIssue.detail(ofBytes: command)), \(bufferedBytes.count) bytes")
        return []
      }
      let character = Character(UnicodeScalar(introducer))
      return [withSource(.key(KeyPress(.character(character), modifiers: .alt)))]
    }
    bufferedBytes.removeFirst()
    return [withSource(.key(KeyPress(.escape)))]
  }
}

/// A keyboard-only view of ``TerminalInputParser``.
public struct KeyParser: Sendable {
  private var parser: TerminalInputParser

  /// Read the unambiguous subset of terminal key sequences.
  public init() { self.init(keyboardProtocol: .classic) }

  /// Use a known modifier encoding without writing to the terminal.
  public init(keyboardProtocol: TerminalKeyboardProtocol) {
    parser = .init(keyboardProtocol: keyboardProtocol)
  }

  /// Feeds raw bytes into the parser and returns only keyboard events.
  public mutating func feed(_ bytes: [UInt8]) -> [KeyPress] {
    Self.keys(from: parser.feed(bytes))
  }

  /// Resolve a pending Escape after a timeout or discard unfinished input at EOF.
  public mutating func flush() -> [KeyPress] {
    Self.keys(from: parser.flush())
  }

  private static func keys(from events: [InputEvent]) -> [KeyPress] {
    events.compactMap {
      guard case .key(let keyPress) = $0 else {
        return nil
      }
      return keyPress
    }
  }
}

extension TerminalInputParser {
  /// What the parser made of the head of its buffer. Every step but
  /// ``incomplete`` took its bytes off the buffer.
  private enum Step {
    case event(InputEvent)
    /// A complete sequence that has no event by design.
    case unsupported
    /// Bytes that have no meaning. They are in ``TerminalInputParser/drops``.
    case dropped
    /// The buffer ends before the sequence does. Nothing left the buffer.
    case incomplete
  }

  /// What a complete sequence means.
  private enum Meaning {
    case event(InputEvent)
    case unsupported
  }

  /// Takes the `count` bytes of a complete sequence off the buffer. Those of a
  /// sequence without a meaning go to ``drops``.
  private mutating func consume(
    _ count: Int, as meaning: Result<Meaning, TerminalInputDropReason>
  ) -> Step {
    defer { bufferedBytes.removeFirst(count) }
    switch meaning {
    case .success(.event(let event)): return .event(event)
    case .success(.unsupported): return .unsupported
    case .failure(let reason):
      // CSI-u and modifyOtherKeys can contain the entire committed text.
      // Never put their scalar values into the issue mailbox.
      let csi = bufferedBytes.first == 0x9B || bufferedBytes.starts(with: [0x1B, 0x5B])
      let detail =
        csi ? "\(count) CSI bytes" : RuntimeIssue.detail(ofBytes: bufferedBytes.prefix(count))
      drops.add(reason, detail: detail)
      return .dropped
    }
  }

  private mutating func drop(_ count: Int, _ reason: TerminalInputDropReason) -> Step {
    consume(count, as: .failure(reason))
  }

  private mutating func parseNextStep() -> Step {
    guard let firstByte = bufferedBytes.first else {
      return .incomplete
    }

    if discardingCSI {
      let excess = bufferedBytes.prefix { (0x20...0x3F).contains($0) }.count
      bufferedBytes.removeFirst(excess)
      guard let next = bufferedBytes.first else { return .incomplete }
      discardingCSI = false
      if (0x40...0x7E).contains(next) { bufferedBytes.removeFirst() }
      return .unsupported
    }
    switch firstByte {
    case 0x00:
      bufferedBytes.removeFirst()
      return .event(.key(KeyPress(.space, modifiers: .ctrl)))
    case 0x1C...0x1F:
      bufferedBytes.removeFirst()
      return .event(
        .key(
          KeyPress(.character(Character(UnicodeScalar(firstByte + 0x40))), modifiers: .ctrl)))
    case 0x08, 0x7F:
      // 0x08 (Ctrl+H) and 0x7F (DEL) both map to backspace. This must be
      // matched before the Ctrl-letter range so 0x08 is not swallowed as Ctrl+H.
      bufferedBytes.removeFirst()
      return .event(.key(KeyPress(.backspace)))
    case 0x01...0x02, 0x04...0x07, 0x0B...0x0C, 0x0E...0x1A:
      // Ctrl+A through Ctrl+Z (excluding 0x03=Ctrl+C, 0x08=backspace,
      // 0x09=Tab, 0x0A/0x0D=Return).
      bufferedBytes.removeFirst()
      let letter = Character(UnicodeScalar(Int(firstByte) + 0x60)!)
      return .event(.key(KeyPress(.character(letter), modifiers: .ctrl)))
    case 0x03:
      bufferedBytes.removeFirst()
      return .event(.key(KeyPress(.character("c"), modifiers: .ctrl)))
    case 0x09:
      bufferedBytes.removeFirst()
      return .event(.key(KeyPress(.tab)))
    case 0x0A, 0x0D:
      bufferedBytes.removeFirst()
      return .event(.key(KeyPress(.return)))
    case 0x1B:
      return parseEscapeSequence()
    case 0x9B:
      return parseCSI(prefixLength: 1)
    case 0x90, 0x98, 0x9D, 0x9E, 0x9F:
      return discardControlString(prefixLength: 1, terminatesWithBEL: firstByte == 0x9D)
    case 0x20:
      bufferedBytes.removeFirst()
      return .event(.key(KeyPress(.space)))
    case 0x21...0x7E:
      bufferedBytes.removeFirst()
      let scalar = UnicodeScalar(Int(firstByte))!
      return .event(.key(KeyPress(.character(Character(scalar)))))
    default:
      return parseUTF8Character()
    }
  }

  /// Parses a multibyte UTF-8 scalar at the head of the buffer. Terminals
  /// transmit typed non-ASCII text (IME input, dead-key composition,
  /// unbracketed pastes) as raw UTF-8, and a read boundary can split a
  /// sequence anywhere — a sequence whose continuation bytes have not
  /// arrived yet stays buffered instead of being dropped byte-by-byte.
  private mutating func parseUTF8Character(prefixLength: Int = 0) -> Step {
    let leadByte = bufferedBytes[prefixLength]
    let sequenceLength: Int
    switch leadByte {
    case 0xC2...0xDF: sequenceLength = 2
    case 0xE0...0xEF: sequenceLength = 3
    case 0xF0...0xF4: sequenceLength = 4
    default:
      return drop(prefixLength + 1, .invalidUTF8)
    }
    let available = bufferedBytes.dropFirst(prefixLength).prefix(sequenceLength)
    guard available.dropFirst().allSatisfy({ (0x80...0xBF).contains($0) }) else {
      return drop(prefixLength + 1, .invalidUTF8)
    }
    guard available.count == sequenceLength else { return .incomplete }
    guard let decoded = String(validating: available, as: UTF8.self),
      decoded.unicodeScalars.count == 1
    else { return drop(prefixLength + sequenceLength, .invalidUTF8) }
    bufferedBytes.removeFirst(prefixLength + sequenceLength)
    return .event(
      .key(KeyPress(.character(Character(decoded)), modifiers: prefixLength == 0 ? [] : .alt)))
  }

  private mutating func parseEscapeSequence() -> Step {
    guard bufferedBytes.count > 1 else {
      // Lone ESC — byte-identical to the first byte of a real Escape keypress
      // AND of every escape sequence (arrows, function keys, bracketed paste).
      // Byte-wise the parser cannot yet tell them apart, so keep the ESC
      // buffered like every other incomplete prefix instead of committing it
      // to Escape early (which byte-wise leaked bracketed-paste framing as key
      // events). Disambiguation lives out of band: the input reader arms a short
      // idle "escape timeout" — the vim `ttimeoutlen` model — and calls
      // ``flush()`` to commit a bare Escape once no continuation byte follows.
      // See ``isAwaitingEscapeDisambiguation``.
      return .incomplete
    }

    switch bufferedBytes[1] {
    case 0x5D:
      return discardControlString(prefixLength: 2, terminatesWithBEL: true)
    case 0x50, 0x58, 0x5E, 0x5F:
      // DCS/PM/APC control strings buffer until their ST terminator
      // arrives, exactly like OSC (F139). The old fall-through parsed a
      // split-read introducer as an Alt+letter chord and then typed the
      // entire late payload (a kitty graphics reply, a tmux passthrough)
      // into the focused field. A genuinely TYPED Alt+P/Alt+^/Alt+_ chord
      // ends its read at two bytes and is committed by the idle
      // escape-timeout ``flush()`` — the same out-of-band disambiguation
      // the lone ESC uses.
      return discardControlString(prefixLength: 2, terminatesWithBEL: false)
    default:
      break
    }

    // SS3 sequences: ESC O <final>. xterm-family terminals send F1–F4 this
    // way (and arrows/Home/End in application-cursor mode). This must be
    // matched before the Alt+key fall-through: without it, ESC O P parsed as
    // Alt+O followed by a literal 'P' — actively corrupting focused text
    // fields on every F1–F4 press.
    if bufferedBytes[1] == 0x4F {
      guard bufferedBytes.count > 2 else {
        // Read boundaries do not disambiguate Alt+O from SS3. An explicit
        // idle timeout or EOF commits the chord through flush().
        return .incomplete
      }
      let finalByte = bufferedBytes[2]
      bufferedBytes.removeFirst(3)
      guard let key = ss3Key(from: finalByte) else {
        // Unknown SS3 final: the envelope is consumed whole so the final
        // byte is never inserted as literal text. Keep draining the buffer.
        return .unsupported
      }
      return .event(.key(KeyPress(key)))
    }

    guard bufferedBytes[1] == 0x5B else {
      if bufferedBytes[1] >= 0x80 {
        return parseUTF8Character(prefixLength: 1)
      }
      // Alt+key: ESC followed by a printable byte
      if (0x20...0x7E).contains(bufferedBytes[1]) {
        let byte = bufferedBytes[1]
        bufferedBytes.removeFirst(2)
        let character = Character(UnicodeScalar(Int(byte))!)
        let key: Key
        switch byte {
        case 0x20:
          key = .space
        default:
          key = .character(character)
        }
        return .event(.key(KeyPress(key, modifiers: .alt)))
      }
      // Alt+control: ESC followed by a C0 byte the bare parser maps to a
      // key (Alt+Return, Alt+Backspace, Alt+Tab, Alt+Ctrl+letter). Emitting
      // a bare `.escape` here and re-parsing the control byte as a literal
      // leaked BOTH a modal-dismissing Escape AND a stray activation from
      // one chord (F165). ESC ESC deliberately stays on the fall-through:
      // some terminals prefix arrow chords with a second ESC, and consuming
      // it as Alt+Escape would strand the sequence tail as literal text.
      switch bufferedBytes[1] {
      case 0x00:
        bufferedBytes.removeFirst(2)
        return .event(.key(KeyPress(.space, modifiers: [.ctrl, .alt])))
      case 0x1C...0x1F:
        let character = Character(UnicodeScalar(bufferedBytes[1] + 0x40))
        bufferedBytes.removeFirst(2)
        return .event(.key(KeyPress(.character(character), modifiers: [.ctrl, .alt])))
      case 0x0A, 0x0D:
        bufferedBytes.removeFirst(2)
        return .event(.key(KeyPress(.return, modifiers: .alt)))
      case 0x08, 0x7F:
        bufferedBytes.removeFirst(2)
        return .event(.key(KeyPress(.backspace, modifiers: .alt)))
      case 0x09:
        bufferedBytes.removeFirst(2)
        return .event(.key(KeyPress(.tab, modifiers: .alt)))
      case 0x01...0x07, 0x0B...0x0C, 0x0E...0x1A:
        let controlByte = bufferedBytes[1]
        bufferedBytes.removeFirst(2)
        let letter = Character(UnicodeScalar(Int(controlByte) + 0x60)!)
        return .event(.key(KeyPress(.character(letter), modifiers: [.ctrl, .alt])))
      default:
        bufferedBytes.removeFirst()
        return .event(.key(KeyPress(.escape)))
      }
    }

    return parseCSI(prefixLength: 2)
  }

  /// Scan one complete CSI envelope before interpreting any parameters.
  /// Unsupported replies and intermediate-byte commands stay atomic too.
  private mutating func discardOversizedCSI(_ count: Int) -> Step {
    discardingCSI = true
    drops.add(.malformedParameter, detail: "oversized CSI")
    bufferedBytes.removeFirst(count)
    return .dropped
  }

  private mutating func parseCSI(prefixLength: Int) -> Step {
    guard bufferedBytes.count > prefixLength else { return .incomplete }
    if bufferedBytes.dropFirst(prefixLength).starts(with: [0x32, 0x30, 0x30, 0x7E]) {
      return parseBracketedPaste(prefixLength: prefixLength)
    }
    if bufferedBytes[prefixLength] == 0x3C {
      return parseSGRMouseSequence(prefixLength: prefixLength)
    }
    if bufferedBytes[prefixLength] == 0x4D {
      // X10 carries exactly three binary report bytes after CSI M. This host
      // negotiates SGR mouse, but unsolicited legacy reports must not type.
      guard bufferedBytes.count >= prefixLength + 4 else { return .incomplete }
      bufferedBytes.removeFirst(prefixLength + 4)
      return .unsupported
    }
    var index = prefixLength
    while index < bufferedBytes.count, (0x30...0x3F).contains(bufferedBytes[index]) {
      index += 1
    }
    if index - prefixLength > Self.maximumParameterBytes { return discardOversizedCSI(index) }
    let parameters = Array(bufferedBytes[prefixLength..<index])
    let parameterEnd = index
    while index < bufferedBytes.count, (0x20...0x2F).contains(bufferedBytes[index]) {
      index += 1
    }
    if index - prefixLength > Self.maximumParameterBytes { return discardOversizedCSI(index) }
    guard index < bufferedBytes.count else { return .incomplete }
    // A non-numeric event type followed by the CSI-u final is a single
    // malformed report. A valid repeat/release must complete immediately.
    if parameters.last == 0x3A, bufferedBytes[index] != 0x75 {
      guard index + 1 < bufferedBytes.count else { return .incomplete }
      if bufferedBytes[index + 1] == 0x75 {
        return drop(index + 2, .malformedParameter)
      }
    }
    let final = bufferedBytes[index]
    guard (0x40...0x7E).contains(final) else {
      // Drop the malformed prefix, then reconsider the offending byte as a
      // new envelope or key instead of leaking the parameter bytes.
      return drop(index, .malformedSequence)
    }
    // An intermediate byte makes a command or a reply, and so does a private
    // marker (`<`, `=`, `>` or `?`). A key has neither.
    guard index == parameterEnd, !(0x3C...0x3F).contains(parameters.first ?? 0) else {
      if clipboardProbe != nil, final == 0x79, index == parameterEnd + 1,
        bufferedBytes[parameterEnd] == 0x24
      {
        clipboardProbe?.modeReport(parameters)
      }
      if collectsKeyboardReplies, index == parameterEnd, parameters.first == 0x3F {
        let body = parameters.dropFirst()
        if final == 0x75, keyboardFlagsReply == nil, !body.isEmpty,
          body.allSatisfy({ (0x30...0x39).contains($0) })
        {
          keyboardFlagsReply = Int(String(decoding: body, as: UTF8.self))
        } else if final == 0x63, !body.isEmpty,
          body.allSatisfy({ (0x30...0x39).contains($0) || $0 == 0x3B })
        {
          receivedDeviceAttributes = true
        }
      }
      bufferedBytes.removeFirst(index + 1)
      return .unsupported
    }
    let meaning = Result { () throws(TerminalInputDropReason) -> Meaning in
      guard let key = try keyboardEvent(final: final, parameters: parameters) else {
        return .unsupported
      }
      return .event(.key(key))
    }
    return consume(index + 1, as: meaning)
  }

  /// Takes a control string off the buffer. The host asks for some of them, and
  /// reads a reply where it asks; here a reply is late, and is ignored.
  private mutating func discardControlString(
    prefixLength: Int,
    terminatesWithBEL: Bool
  ) -> Step {
    guard
      let end = controlStringEnd(
        prefixLength: prefixLength,
        terminatesWithBEL: terminatesWithBEL
      )
    else {
      if bufferedBytes.count > Self.maximumControlBytes {
        // The payload is opaque. Retain the introducer, the command and
        // enough trailing bytes for a split UTF-8 scalar or ESC-backslash.
        bufferedBytes = Array(bufferedBytes.prefix(8)) + bufferedBytes.suffix(4)
        clippedControl = true
      }
      controlSearchOffset = max(prefixLength, bufferedBytes.count - 1)
      return .incomplete
    }
    if clipboardProbe != nil && terminatesWithBEL {
      clipboardProbe?.osc(
        bufferedBytes[prefixLength..<end],
        clipped: clippedControl || end > Self.maximumControlBytes)
    }
    clippedControl = false
    controlSearchOffset = 0
    bufferedBytes.removeFirst(end)
    return .unsupported
  }

  private func controlStringEnd(
    prefixLength: Int,
    terminatesWithBEL: Bool
  ) -> Int? {
    var index = max(controlSearchOffset, prefixLength)
    while index < bufferedBytes.count {
      if terminatesWithBEL, bufferedBytes[index] == 0x07 {
        return index + 1
      }
      if bufferedBytes[index] == 0x9C, !isUTF8Continuation(at: index) {
        return index + 1
      }
      if bufferedBytes[index] == 0x1B {
        guard index + 1 < bufferedBytes.count else {
          return nil
        }
        if bufferedBytes[index + 1] == 0x5C {
          return index + 2
        }
      }
      index += 1
    }
    return nil
  }

  /// Only a prefix of the end marker needs to be examined again on the next
  /// read. Keep that prefix and the opener when discarding an oversized paste
  /// so its entire suffix remains data, including Return or embedded escapes.
  private mutating func parseBracketedPaste(prefixLength: Int) -> Step {
    let start = prefixLength + 4
    let marker: [UInt8] = [0x1B, 0x5B, 0x32, 0x30, 0x31, 0x7E]
    let c1Marker: [UInt8] = [0x9B, 0x32, 0x30, 0x31, 0x7E]
    var index = max(start, pasteSearchOffset)
    while index < bufferedBytes.count {
      let byte = bufferedBytes[index]
      if byte == 0x1B || (byte == 0x9B && !isUTF8Continuation(at: index)) {
        let end = byte == 0x1B ? marker : c1Marker
        if bufferedBytes[index...].starts(with: end) {
          defer {
            if index > 4096 {
              bufferedBytes = Array(bufferedBytes.dropFirst(index + end.count))
            } else {
              bufferedBytes.removeFirst(index + end.count)
            }
            pasteSearchOffset = 0
            discardingPaste = false
          }
          guard !discardingPaste else { return .unsupported }
          guard index - start <= Self.maximumPasteBytes else {
            drops.add(.oversizedPaste, detail: nil)
            return reportsRejectedPastes ? .event(.paste(.oversized)) : .dropped
          }
          guard let content = String(validating: bufferedBytes[start..<index], as: UTF8.self) else {
            drops.add(.invalidUTF8, detail: "\(index - start) paste bytes")
            return .dropped
          }
          return .event(.paste(PasteEvent(content: content)))
        }
      }
      index += 1
    }
    let alreadyDiscarding = discardingPaste
    if discardingPaste || bufferedBytes.count - start > Self.maximumPasteBytes + marker.count - 1 {
      if !discardingPaste { drops.add(.oversizedPaste, detail: nil) }
      discardingPaste = true
      // Include three bytes before any split C1 marker to rule out a
      // continuation byte inside a valid UTF-8 scalar.
      let tail = marker.count - 1 + 3
      if bufferedBytes.count - start > tail {
        bufferedBytes = Array(bufferedBytes.prefix(start)) + bufferedBytes.suffix(tail)
      }
    }
    pasteSearchOffset = max(start, bufferedBytes.count - (marker.count - 1))
    if reportsRejectedPastes && !alreadyDiscarding && discardingPaste {
      return .event(.paste(.oversized))
    }
    return .incomplete
  }

  /// 0x9B and 0x9C introduce and terminate eight-bit controls only at
  /// scalar boundaries. For example, U+00DB contains 0x9B in UTF-8.
  private func isUTF8Continuation(at index: Int) -> Bool {
    for distance in 1...3 where index >= distance {
      let byte = bufferedBytes[index - distance]
      switch byte {
      case 0x80...0xBF: continue
      case 0xC2...0xDF: return distance == 1
      case 0xE0...0xEF: return distance <= 2
      case 0xF0...0xF4: return true
      default: return false
      }
    }
    return false
  }

  private mutating func parseSGRMouseSequence(prefixLength: Int) -> Step {
    var index = prefixLength + 1
    while index < bufferedBytes.count,
      bufferedBytes[index] != 0x4D,
      bufferedBytes[index] != 0x6D
    {
      let byte = bufferedBytes[index]
      guard (0x30...0x39).contains(byte) || byte == 0x2D || byte == 0x3B else {
        return drop(index + 1, .malformedSequence)
      }
      index += 1
    }

    if index - prefixLength > Self.maximumParameterBytes { return discardOversizedCSI(index) }
    guard index < bufferedBytes.count else {
      return .incomplete
    }

    let terminator = bufferedBytes[index]
    let parameterBytes = Array(bufferedBytes[(prefixLength + 1)..<index])
    let meaning = Result { () throws(TerminalInputDropReason) -> Meaning in
      try mouseEvent(terminator: terminator, parameterBytes: parameterBytes)
    }
    return consume(index + 1, as: meaning)
  }

  private func mouseEvent(
    terminator: UInt8, parameterBytes: [UInt8]
  ) throws(TerminalInputDropReason) -> Meaning {
    let parameters = parameterBytes.split(separator: 0x3B)
    guard parameters.count == 3 else { throw .malformedParameter }
    let encodedButton = try asciiInteger(from: parameters[0])
    let encodedX = try asciiSignedInteger(from: parameters[1])
    let encodedY = try asciiSignedInteger(from: parameters[2])

    // SGR extended buttons 8-11 (back/forward and beyond) set bit 128. The
    // framework's MouseButton vocabulary has no back/forward, and masking
    // only the low bits made button 8 masquerade as a PRIMARY click
    // (128 & 0b11 == 0) — a back-button press activated the focused control
    // (F78). Reject the whole family explicitly.
    guard encodedButton & 128 == 0 else {
      return .unsupported
    }

    let location = pointerLocation(encodedX: encodedX, encodedY: encodedY)
    let modifiers = mouseModifiers(from: encodedButton)
    let baseCode = encodedButton & 0b11
    let isMotion = (encodedButton & 32) != 0
    let isWheel = (encodedButton & 64) != 0

    if isWheel {
      let delta: (x: Int, y: Int)?
      switch baseCode {
      case 0:
        delta = (0, -1)
      case 1:
        delta = (0, 1)
      case 2:
        delta = (-1, 0)
      case 3:
        delta = (1, 0)
      default:
        delta = nil
      }

      guard let delta else {
        return .unsupported
      }

      return .event(
        .mouse(
          MouseEvent(
            kind: .scrolled(deltaX: delta.x, deltaY: delta.y),
            location: location,
            modifiers: modifiers
          )
        )
      )
    }

    if isMotion {
      let kind: MouseEvent.Kind
      switch baseCode {
      case 0:
        kind = .dragged(.primary)
      case 1:
        kind = .dragged(.middle)
      case 2:
        kind = .dragged(.secondary)
      case 3:
        kind = .moved
      default:
        return .unsupported
      }

      return .event(
        .mouse(
          MouseEvent(
            kind: kind,
            location: location,
            modifiers: modifiers
          )
        )
      )
    }

    guard let button = mouseButton(from: baseCode) else {
      return .unsupported
    }

    let kind: MouseEvent.Kind =
      terminator == 0x6D
      ? .up(button)
      : .down(button)

    return .event(
      .mouse(
        MouseEvent(
          kind: kind,
          location: location,
          modifiers: modifiers
        )
      )
    )
  }

  func asciiInteger(
    from bytes: ArraySlice<UInt8>
  ) throws(TerminalInputDropReason) -> Int {
    guard !bytes.isEmpty else {
      throw .malformedParameter
    }

    var value = 0
    for byte in bytes {
      guard (0x30...0x39).contains(byte) else {
        throw .malformedParameter
      }
      // Overflow-safe accumulation. A malformed or adversarial sequence with an
      // absurdly long numeric parameter must not trap the process: the previous
      // checked `value * 10 + digit` arithmetic crashed on overflow (SIGILL).
      // An overflow drops the whole sequence. This is especially load-bearing on wasm32
      // (WebHost), where Int is 32-bit and overflows after ~10 digits of
      // attacker-controlled input.
      let (scaled, mulOverflow) = value.multipliedReportingOverflow(by: 10)
      let (sum, addOverflow) = scaled.addingReportingOverflow(Int(byte - 0x30))
      guard !mulOverflow, !addOverflow else {
        throw .numberOutOfRange
      }
      value = sum
    }
    return value
  }

  private func asciiSignedInteger(
    from bytes: ArraySlice<UInt8>
  ) throws(TerminalInputDropReason) -> Int {
    guard !bytes.isEmpty else {
      throw .malformedParameter
    }

    // Avoid shadowing a `var ArraySlice<UInt8>` parameter and reassigning
    // it through `dropFirst()`. Under -Osize that pattern crashed the
    // OwnershipModelEliminator SIL pass on the wasm target in
    // Swift 6.3.1. Computing the digit subslice as a `let` once
    // sidesteps the bug and is also clearer.
    let isNegative = bytes.first == 0x2D
    let digits = isNegative ? bytes.dropFirst() : bytes

    let value = try asciiInteger(from: digits)
    return isNegative ? -value : value
  }

  /// No terminal reports a pointer coordinate this large, in pixels or cells.
  /// Clamping before any conversion keeps the pixel division and the cell
  /// arithmetic that follows far inside a 32-bit `Int` (wasm32).
  private static let maximumEncodedCoordinate = 1 << 24

  private func pointerLocation(
    encodedX: Int,
    encodedY: Int
  ) -> PointerLocation {
    let bound = Self.maximumEncodedCoordinate
    let encodedX = min(max(encodedX, -bound), bound)
    let encodedY = min(max(encodedY, -bound), bound)
    switch mouseCoordinateMode {
    case .disabled, .cells:
      return .cellFallback(
        CellPoint(
          x: max(0, encodedX - 1),
          y: max(0, encodedY - 1)
        )
      )
    case .pixels(let metrics, let source):
      let pixelX = encodedX - 1
      let pixelY = encodedY - 1
      let cellWidth = max(1, metrics.width)
      let cellHeight = max(1, metrics.height)
      return .subCell(
        location: Point(
          x: Double(pixelX) / Double(cellWidth),
          y: Double(pixelY) / Double(cellHeight)
        ),
        source: source,
        metrics: metrics,
        rawPixel: PixelPoint(x: Double(pixelX), y: Double(pixelY))
      )
    }
  }

  private func mouseButton(
    from baseCode: Int
  ) -> MouseButton? {
    switch baseCode {
    case 0:
      .primary
    case 1:
      .middle
    case 2:
      .secondary
    default:
      nil
    }
  }

  private func mouseModifiers(
    from encodedButton: Int
  ) -> MouseEvent.Modifiers {
    var modifiers: MouseEvent.Modifiers = []
    if (encodedButton & 4) != 0 {
      modifiers.insert(.shift)
    }
    if (encodedButton & 8) != 0 {
      modifiers.insert(.alt)
    }
    if (encodedButton & 16) != 0 {
      modifiers.insert(.ctrl)
    }
    return modifiers
  }
}
