struct TerminalInputEventDecoder<Event: Sendable> {
  private var parser: TerminalInputParser
  private var lastInputAt: ContinuousClock.Instant?
  private let currentInputCapabilities: (@Sendable () -> ResolvedTerminalInputCapabilities)?
  private let updatePendingEnvelope: (@Sendable (Bool) -> Void)?
  private let issues: RuntimeIssueMailbox.Contents
  private let transform: @Sendable (inout TerminalInputParser, [UInt8]) -> [Event]
  private let flushTransform: @Sendable (inout TerminalInputParser) -> [Event]

  /// `issues` gets what the parser dropped. A decoder runs on a queue or in a
  /// task of its own, so it takes the mailbox when it is made.
  init(
    mouseCoordinateMode: MouseCoordinateMode,
    keyboardProtocol: TerminalKeyboardProtocol = .classic,
    windowsConsole: Bool = false,
    currentInputCapabilities: (@Sendable () -> ResolvedTerminalInputCapabilities)? = nil,
    updatePendingEnvelope: (@Sendable (Bool) -> Void)? = nil,
    issues: RuntimeIssueMailbox.Contents = RuntimeIssueMailbox.current,
    transform: @escaping @Sendable (inout TerminalInputParser, [UInt8]) -> [Event],
    flushTransform: @escaping @Sendable (inout TerminalInputParser) -> [Event]
  ) {
    parser = TerminalInputParser(
      mouseCoordinateMode: mouseCoordinateMode,
      keyboardProtocol: keyboardProtocol, windowsConsole: windowsConsole)
    self.currentInputCapabilities = currentInputCapabilities
    self.updatePendingEnvelope = updatePendingEnvelope
    self.issues = issues
    self.transform = transform
    self.flushTransform = flushTransform
  }

  /// True when the parser is holding a lone ESC awaiting the run loop's idle
  /// escape-timeout. See ``TerminalInputParser/isAwaitingEscapeDisambiguation``.
  var isAwaitingEscapeDisambiguation: Bool {
    parser.needsIdleFlush
  }

  mutating func decode(
    _ bytes: [UInt8], keyboardProtocol: TerminalKeyboardProtocol? = nil,
    at now: ContinuousClock.Instant = .now
  ) -> [Event] {
    if let currentInputCapabilities {
      let capabilities = currentInputCapabilities()
      parser.updateMouseCoordinateMode(capabilities.mouseCoordinateMode)
      parser.updateKeyboardProtocol(keyboardProtocol ?? capabilities.keyboardProtocol)
      parser.reportsRejectedPastes = capabilities.reportsRejectedPastes
    } else if let keyboardProtocol {
      parser.updateKeyboardProtocol(keyboardProtocol)
    }
    defer {
      updatePendingEnvelope?(parser.hasIncompleteEnvelope)
      parser.reportDrops(to: issues)
    }
    if !bytes.isEmpty { lastInputAt = now }
    return transform(&parser, bytes)
  }

  /// Drains a lingering lone ESC as an Escape event, mapped through the same
  /// projection as ``decode(_:at:)`` so keyboard-only and full input streams both
  /// receive it. Returns an empty array when no lone ESC is pending.
  mutating func flushEscape() -> [Event] {
    defer {
      updatePendingEnvelope?(parser.hasIncompleteEnvelope)
      parser.reportDrops(to: issues)
    }
    return flushTransform(&parser)
  }

  /// Polling transports use the same quiet interval as dispatch-backed
  /// readers. An empty read or a fragmented input chunk is not a timeout.
  mutating func flushEscapeIfIdle(at now: ContinuousClock.Instant = .now) -> [Event] {
    guard parser.needsIdleFlush, let lastInputAt,
      lastInputAt.duration(to: now)
        >= .milliseconds(InputReaderTiming.escapeDisambiguationDelayMilliseconds)
    else { return [] }
    return flushEscape()
  }
}
