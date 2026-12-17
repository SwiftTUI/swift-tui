import SwiftTUICore

#if !canImport(WASILibc)
  /// A timeout or malformed response leaves no way to identify late
  /// completions on this connection. Keep it quarantined for this host's
  /// lifetime, even across a reader switch or a terminal handoff.
  struct TerminalClipboardChannel {
    var supported: Bool?
    var inFlight = false
    var quarantined = false
  }

  extension POSIXTerminalHost: EditorClipboardWritingHost {
    @MainActor
    package func writeEditorClipboard(_ text: String) throws -> EditorClipboardOutcome {
      guard text.utf8.count <= TerminalClipboardTransfer.maximumBytes else {
        throw ClipboardFailure(.overWireBudget)
      }
      guard hasInteractiveSession else { throw ClipboardFailure(.noClipboard) }
      if let completion = try exchangeClipboard(.write(text)) {
        switch completion {
        case .confirmed: return .confirmed
        case .failure(let error): throw error
        case .text: throw ClipboardFailure(.transport)
        }
      }
      if canUseLocalClipboard, let adapter = LocalClipboard.adapter(for: .write, in: environment) {
        try adapter.write(text)
        return .confirmed
      }
      // OSC 52 has no acknowledgement. In particular a cut must retain
      // the source selection when only the transport accepted its bytes.
      return try writeClipboard(text) ? .sent : .failed
    }

    @MainActor
    package func readClipboard() throws -> String? {
      try readTerminalClipboard(primary: false)
    }

    @MainActor
    package func readPrimarySelection() throws -> String? {
      try readTerminalClipboard(primary: true)
    }

    private var canUseLocalClipboard: Bool {
      acceptsDesktopPreferences && inputFileDescriptor == 0 && outputFileDescriptor == 1
        && !isInsideTerminalMultiplexer && LocalClipboard.isLocal(environment)
    }

    @MainActor
    private func readTerminalClipboard(primary: Bool) throws -> String? {
      guard hasInteractiveSession else { throw ClipboardFailure(.noClipboard) }
      if let completion = try exchangeClipboard(.read(primary: primary)) {
        switch completion {
        case .text(let text): return text
        case .failure(let error): throw error
        case .confirmed: throw ClipboardFailure(.transport)
        }
      }
      if canUseLocalClipboard,
        let adapter = LocalClipboard.adapter(
          for: .read(primary: primary), in: environment)
      {
        return try adapter.read()
      }
      if primary { return nil }
      throw ClipboardFailure(.noClipboard)
    }

    /// A nil result means no transfer started. Only this case permits a
    /// different provider. Never bypass a denial, error or timeout.
    @MainActor
    private func exchangeClipboard(
      _ operation: TerminalClipboardTransfer.Operation
    ) throws -> TerminalClipboardTransfer.Completion? {
      guard !clipboardChannel.inFlight else { throw ClipboardFailure(.refused) }
      guard !clipboardChannel.quarantined else { throw ClipboardFailure(.timedOut) }
      guard !readerMode, environment["TERM"]?.lowercased() != "dumb",
        clipboardChannel.supported != false, let gate = inputSuspensionGate
      else { return nil }

      clipboardChannel.inFlight = true
      defer { clipboardChannel.inFlight = false }
      return try gate.withInputSuspended {
        guard !gate.hasIncompleteEnvelope else { throw ClipboardFailure(.refused) }
        var scanner = TerminalInputParser(keyboardProtocol: activeKeyboardProtocol)
        scanner.clipboardProbe = TerminalClipboardProbe()
        if clipboardChannel.supported == nil {
          let deadline = ContinuousClock.now + .milliseconds(120)
          try writeControl(TerminalClipboardTransfer.query, deadline: deadline)
          for _ in 0..<32 {
            guard try readClipboardReply(into: &scanner, deadline: deadline, gate: gate) > 0
            else { break }
            if scanner.clipboardProbe?.supported != nil { break }
          }
          // A premature packet must not confirm a later operation. It also
          // invalidates a negative capability reply, which would otherwise
          // allow a fallback provider on this connection.
          guard scanner.clipboardProbe?.packets.isEmpty == true else {
            clipboardChannel.quarantined = true
            throw ClipboardFailure(.transport)
          }
          clipboardChannel.supported = scanner.clipboardProbe?.supported == true
          guard clipboardChannel.supported == true else { return nil }
          guard !scanner.hasIncompleteEnvelope else { throw ClipboardFailure(.refused) }
        }

        var transfer = TerminalClipboardTransfer(operation)
        let deadline = ContinuousClock.now + .seconds(3)
        var completed = false
        defer { if !completed { clipboardChannel.quarantined = true } }
        try transfer.send { try writeControl($0, deadline: deadline) }
        // Bound bytes, time, and the count of empty console wakeups. An
        // interleaved key or a packet split at every byte is still valid.
        var received = 0
        var empty = 0
        while received < 2 * TerminalClipboardTransfer.maximumBytes, ContinuousClock.now < deadline
        {
          let count = try readClipboardReply(into: &scanner, deadline: deadline, gate: gate)
          if count == 0 {
            empty += 1
            if empty >= 4 { break }
            continue
          }
          received += count
          empty = 0
          for packet in scanner.clipboardProbe?.takePackets() ?? [] {
            try transfer.consume(packet)
          }
          if let completion = transfer.completion {
            completed = true
            return completion
          }
        }
        throw ClipboardFailure(
          received >= 2 * TerminalClipboardTransfer.maximumBytes
            ? .overWireBudget : .timedOut)
      }
    }

    @MainActor
    private func readClipboardReply(
      into scanner: inout TerminalInputParser, deadline: ContinuousClock.Instant,
      gate: any TerminalInputSuspending
    ) throws -> Int {
      let remaining = ContinuousClock.now.duration(to: deadline)
      guard remaining > .zero else { return 0 }
      let parts = remaining.components
      let milliseconds = Int(parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000)
      let bytes = try controller.read(
        from: inputFileDescriptor, maxBytes: 8_192, timeoutMilliseconds: max(1, milliseconds))
      guard !bytes.isEmpty else { return 0 }
      // The live parser consumes replies silently and preserves any text,
      // mouse reports or partial paste on either side, in original order.
      gate.replayProbeInput(bytes, keyboardProtocol: activeKeyboardProtocol)
      _ = scanner.feed(bytes)
      return bytes.count
    }
  }
#endif
