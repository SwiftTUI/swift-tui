import SwiftTUICore

// Mouse coordinate-mode resolution for the terminal host.
//
// A terminal can report pointer positions either in character cells or in
// pixels (the SGR-pixels extension, DEC private mode 1016). Pixel reporting is
// only safe to enable when we trust the terminal both supports it and knows
// its own cell pixel metrics. This file owns that decision: the trust-policy
// ladder, the live DEC-1016 probe, and the terminal-identity heuristics that
// back it. Graphics-protocol probing (Kitty/Sixel) lives separately in
// `TerminalCapabilities.swift`.
#if !canImport(WASILibc)
  extension POSIXTerminalHost {
    func resolvedMouseCoordinateMode() -> MouseCoordinateMode {
      guard capabilityProfile.supportsMouseReporting else {
        return .disabled
      }

      switch mouseInputResolution {
      case .preResolved(let mode):
        return mouseCoordinateMode(for: mode)
      case .automatic(let policy):
        return automaticMouseCoordinateMode(policy: policy)
      }
    }

    var resolvedPointerInputCapabilities: PointerInputCapabilities {
      var capabilities = activeMouseCoordinateMode.pointerInputCapabilities
      capabilities.supportsHover = activeMouseCoordinateMode.reportsMouseInput
      return capabilities
    }

    private func mouseCoordinateMode(
      for mode: TerminalMouseInputMode
    ) -> MouseCoordinateMode {
      switch mode {
      case .disabled:
        return .disabled
      case .cell:
        return .cells
      case .sgrPixels(let metrics):
        return .pixels(metrics: metrics, source: .terminalPixels)
      }
    }

    private func automaticMouseCoordinateMode(
      policy: TerminalMouseInputTrustPolicy
    ) -> MouseCoordinateMode {
      guard let metrics = trustedCellPixelMetrics() else {
        return .cells
      }

      if policy == .assumeWhenCellMetricsKnown {
        return .pixels(metrics: metrics, source: .terminalPixels)
      }

      if let liveSupport = probeSGRPixelsModeSupport() {
        return liveSupport ? .pixels(metrics: metrics, source: .terminalPixels) : .cells
      }

      switch policy {
      case .liveProbeOnly:
        return .cells
      case .liveProbeOrDocumentedSupport:
        guard documentedMatrixSupportsSGRPixels(includingKnownCompatible: false) else {
          return .cells
        }
        return .pixels(metrics: metrics, source: .terminalPixels)
      case .liveProbeOrKnownTerminalIdentity:
        guard documentedMatrixSupportsSGRPixels(includingKnownCompatible: true) else {
          return .cells
        }
        return .pixels(metrics: metrics, source: .terminalPixels)
      case .roughTerminalIdentityHeuristics:
        guard roughTerminalIdentitySupportsSGRPixels else {
          return .cells
        }
        return .pixels(metrics: metrics, source: .terminalPixels)
      case .assumeWhenCellMetricsKnown:
        return .pixels(metrics: metrics, source: .terminalPixels)
      }
    }

    // Visibility note: shared with the kitty keyboard probe in
    // `TerminalCapabilities.swift`, so file-internal rather than private.
    var isInsideTerminalMultiplexer: Bool {
      if environment["TMUX"] != nil || environment["STY"] != nil {
        return true
      }
      guard let term = environment["TERM"]?.lowercased() else {
        return false
      }
      return term.hasPrefix("screen") || term.hasPrefix("tmux")
    }

    private func documentedMatrixSupportsSGRPixels(
      includingKnownCompatible: Bool
    ) -> Bool {
      guard !isInsideTerminalMultiplexer else {
        return false
      }
      let matrix =
        includingKnownCompatible
        ? TerminalMouseInputCompatibilityMatrix.knownCompatible
        : TerminalMouseInputCompatibilityMatrix.documentedSupport
      return matrix.supportingSGRPixels(
        environment: environment,
        includingKnownCompatible: includingKnownCompatible
      ) != nil
    }

    private var roughTerminalIdentitySupportsSGRPixels: Bool {
      if documentedMatrixSupportsSGRPixels(includingKnownCompatible: true) {
        return true
      }
      guard !isInsideTerminalMultiplexer else {
        return false
      }
      let identityValues = [
        environment["TERM"],
        environment["TERM_PROGRAM"],
        environment["LC_TERMINAL"],
        environment["COLORTERM"],
      ]
      .compactMap { $0?.lowercased() }
      return identityValues.contains(where: TerminalFamily.roughPixelMatch)
    }

    private func trustedCellPixelMetrics() -> CellPixelMetrics? {
      guard let cellPixelSize = baselineGraphicsCapabilities().cellPixelSize else {
        return nil
      }
      return CellPixelMetrics(
        width: max(1, cellPixelSize.width),
        height: max(1, cellPixelSize.height),
        source: .reported
      )
    }

    private func probeSGRPixelsModeSupport() -> Bool? {
      if capabilityProbe.hasProbedSGRPixelsMode {
        return capabilityProbe.cachedSGRPixelsModeSupport
      }
      capabilityProbe.hasProbedSGRPixelsMode = true

      guard controller.isATTY(outputFileDescriptor) else {
        capabilityProbe.cachedSGRPixelsModeSupport = nil
        return nil
      }

      let response = inputCapabilityReply(to: .decPrivateMode(mode: 1016))
      guard let state = parseDECPrivateModeReport(from: response, mode: 1016) else {
        capabilityProbe.cachedSGRPixelsModeSupport = nil
        return nil
      }

      let supported = state.canEnable
      capabilityProbe.cachedSGRPixelsModeSupport = supported
      return supported
    }

    // Visibility note: shared with the kitty keyboard probe in
    // `TerminalCapabilities.swift`, so file-internal rather than private.
    /// What the terminal replied, or nothing when the query failed. The
    /// capability then counts as not supported.
    func inputCapabilityReply(to query: TerminalInputCapabilityQuery) -> [UInt8] {
      do {
        // Same shared-descriptor race as the graphics probes (F42): suspend the
        // live input reader for the whole write→read cycle when a gate is wired.
        return try withInputSuspensionGate {
          try performInputCapabilityQueryOnUncontendedDescriptor(query)
        }
      } catch {
        // recovery-reported: terminal.queryFailed
        reportFailedTerminalQuery(error)
        return []
      }
    }

    func performInputCapabilityQueryOnUncontendedDescriptor(
      _ query: TerminalInputCapabilityQuery, confirmingKeyboardPush: Bool = false
    ) throws -> [UInt8] {
      try controller.write(query.request, to: outputFileDescriptor)
      var buffer: [UInt8] = []
      var scanner = TerminalInputParser()
      scanner.collectsKeyboardReplies = true
      // The consumer may start after the entire handshake. Preserve the
      // mode in which interleaved keys arrived, even on an I/O failure.
      defer {
        if !buffer.isEmpty {
          // Match the host's strict reply validation. A corrupt readback
          // cannot promote an ambiguous user key to a Command shortcut.
          let enhanced =
            confirmingKeyboardPush && (scanner.keyboardFlagsReply ?? 0) & 1 != 0
            && String(validating: buffer, as: UTF8.self) != nil
          inputSuspensionGate?.replayProbeInput(
            buffer, keyboardProtocol: enhanced ? .kitty : activeKeyboardProtocol)
        }
      }
      let waitsForLateReply: Bool
      switch query {
      case .decPrivateMode: waitsForLateReply = true
      case .kittyKeyboardFlags: waitsForLateReply = false
      }

      // A reply can be split at every byte. Limit elapsed time as well as
      // bytes. The DEC-mode query retains its 310ms four-poll budget.
      let deadline = ContinuousClock.now + .milliseconds(120)
      for iteration in 0..<(waitsForLateReply ? 4 : 32) {
        if !waitsForLateReply && ContinuousClock.now >= deadline { break }
        let timeoutMilliseconds = iteration == 0 ? (waitsForLateReply ? 250 : 60) : 20
        let bytes = try controller.read(
          from: inputFileDescriptor,
          maxBytes: 512,
          timeoutMilliseconds: timeoutMilliseconds
        )
        if bytes.isEmpty {
          if waitsForLateReply { continue }
          break
        }
        buffer.append(contentsOf: bytes)

        switch query {
        case .decPrivateMode(let mode):
          if parseDECPrivateModeReport(from: buffer, mode: mode) != nil {
            return buffer
          }
        case .kittyKeyboardFlags:
          // The piggybacked device-attributes report is the terminator:
          // it always arrives, and the flags report (when the terminal
          // supports the protocol) is ordered before it. Waiting for the
          // flags report alone would stall on unsupporting terminals.
          _ = scanner.feed(bytes)
          if scanner.receivedDeviceAttributes { return buffer }
        }
      }

      noteUnansweredQuery(query, reply: buffer)
      return buffer
    }
  }
#endif
