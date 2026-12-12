struct TerminalInputDecodedBatch<Event: Sendable> {
  var controlMessages: [TerminalControlMessage]
  var events: [Event]
}

struct TerminalInputEventDecoder<Event: Sendable> {
  private var parser: TerminalInputParser
  private var controlParser = ControlMessageParser()
  private var lastInputAt: ContinuousClock.Instant?
  private let controlChannelEnabled: Bool
  private let currentMouseCoordinateMode: (@Sendable () -> MouseCoordinateMode)?
  private let issues: RuntimeIssueMailbox.Contents
  private let transform: @Sendable (inout TerminalInputParser, [UInt8]) -> [Event]
  private let flushTransform: @Sendable (inout TerminalInputParser) -> [Event]

  /// `controlChannelEnabled` gates the in-band 0x1E control-message channel
  /// (F138). The only writers are embedded-host transports (the WebHost
  /// browser transport's stdin records, hosted-session injection) — a real
  /// interactive terminal never emits the introducer, but leaving the parser
  /// armed there lets a typed Ctrl+^ silently divert ALL input into the
  /// control buffer until the next newline. Off, bytes flow straight to the
  /// key/mouse parser.
  ///
  /// `issues` gets what the parsers dropped. A decoder runs on a queue or in a
  /// task of its own, so it takes the mailbox when it is made.
  init(
    mouseCoordinateMode: MouseCoordinateMode,
    currentMouseCoordinateMode: (@Sendable () -> MouseCoordinateMode)? = nil,
    controlChannelEnabled: Bool = true,
    issues: RuntimeIssueMailbox.Contents = RuntimeIssueMailbox.current,
    transform: @escaping @Sendable (inout TerminalInputParser, [UInt8]) -> [Event],
    flushTransform: @escaping @Sendable (inout TerminalInputParser) -> [Event]
  ) {
    parser = TerminalInputParser(mouseCoordinateMode: mouseCoordinateMode)
    self.currentMouseCoordinateMode = currentMouseCoordinateMode
    self.controlChannelEnabled = controlChannelEnabled
    self.issues = issues
    self.transform = transform
    self.flushTransform = flushTransform
  }

  /// True when the parser is holding a lone ESC awaiting the run loop's idle
  /// escape-timeout. See ``TerminalInputParser/isAwaitingEscapeDisambiguation``.
  var isAwaitingEscapeDisambiguation: Bool {
    parser.isAwaitingEscapeDisambiguation
  }

  mutating func decode(
    _ bytes: [UInt8], at now: ContinuousClock.Instant = .now
  ) -> TerminalInputDecodedBatch<Event> {
    refreshMouseCoordinateMode()
    defer { parser.reportDrops(to: issues) }
    if !bytes.isEmpty { lastInputAt = now }
    guard controlChannelEnabled else {
      return TerminalInputDecodedBatch(
        controlMessages: [],
        events: transform(&parser, bytes)
      )
    }
    let filtered = controlParser.feed(bytes)
    controlParser.reportDrops(to: issues)
    return TerminalInputDecodedBatch(
      controlMessages: filtered.messages,
      events: transform(&parser, filtered.payload)
    )
  }

  /// Drains a lingering lone ESC as an Escape event, mapped through the same
  /// projection as ``decode(_:at:)`` so keyboard-only and full input streams both
  /// receive it. Returns an empty array when no lone ESC is pending.
  mutating func flushEscape() -> [Event] {
    refreshMouseCoordinateMode()
    defer { parser.reportDrops(to: issues) }
    controlParser.endPendingPaste()
    return flushTransform(&parser)
  }

  /// Polling transports use the same quiet interval as dispatch-backed
  /// readers. An empty read or a fragmented input chunk is not a timeout.
  mutating func flushEscapeIfIdle(at now: ContinuousClock.Instant = .now) -> [Event] {
    guard let lastInputAt,
      lastInputAt.duration(to: now)
        >= .milliseconds(InputReaderTiming.escapeDisambiguationDelayMilliseconds)
    else { return [] }
    return flushEscape()
  }

  private mutating func refreshMouseCoordinateMode() {
    if let currentMouseCoordinateMode {
      parser.updateMouseCoordinateMode(currentMouseCoordinateMode())
    }
  }
}
