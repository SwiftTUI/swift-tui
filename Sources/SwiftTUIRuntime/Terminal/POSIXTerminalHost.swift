import SwiftTUICore
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(WASILibc)
  import WASILibc
#elseif canImport(ucrt)
  import CRT
#endif

/// Errors thrown while configuring or writing to a terminal-backed host.
public enum TerminalHostError: Error, Equatable, Sendable, CustomStringConvertible {
  case notATTY(fileDescriptor: Int32)
  case failedToReadAttributes(errno: Int32)
  case failedToSetAttributes(errno: Int32)
  case failedToReadWindowSize(errno: Int32)
  case failedToReadFileStatusFlags(errno: Int32)
  case failedToSetFileStatusFlags(errno: Int32)
  case failedToWrite(errno: Int32)

  public var description: String {
    switch self {
    case .notATTY(let fileDescriptor):
      "file descriptor \(fileDescriptor) is not a TTY."
    case .failedToReadAttributes(let errno):
      "failed to read terminal attributes (errno \(errno))."
    case .failedToSetAttributes(let errno):
      "failed to set terminal attributes (errno \(errno))."
    case .failedToReadWindowSize(let errno):
      "failed to read terminal window size (errno \(errno))."
    case .failedToReadFileStatusFlags(let errno):
      "failed to read file status flags (errno \(errno))."
    case .failedToSetFileStatusFlags(let errno):
      "failed to set file status flags (errno \(errno))."
    case .failedToWrite(let errno):
      "failed to write to the terminal (errno \(errno))."
    }
  }
}

#if !canImport(WASILibc)
  /// Default terminal-backed host that owns the terminal session and writes the screen.
  public final class POSIXTerminalHost: TerminalHost, DamageAwareHost,
    LayoutConfigurationHost,
    ClipboardWritingHost, ClipboardReadingHost,
    TerminalInputCapabilityProviding,
    TerminalCursorFocusHost
  {
    public var surfaceSize: CellSize {
      let size: CellSize
      do {
        size = try controller.windowSize(of: outputFileDescriptor)
      } catch {
        // recovery-reported: terminal.queryFailed
        // A pipe or a file has no size, and the fallback is meant for it.
        if controller.isATTY(outputFileDescriptor) { reportFailedTerminalQuery(error) }
        return fallbackSize
      }
      guard size.width > 0, size.height > 0 else { return fallbackSize }
      return size
    }
    public let capabilityProfile: TerminalCapabilityProfile
    public private(set) var appearance: TerminalAppearance
    public var theme: Theme? { nil }
    public var graphicsCapabilities: TerminalGraphicsCapabilities {
      resolvedGraphicsCapabilities(probingProtocols: false)
    }
    public var pointerInputCapabilities: PointerInputCapabilities {
      resolvedPointerInputCapabilities
    }
    package var resolvedInputCapabilities: ResolvedTerminalInputCapabilities {
      ResolvedTerminalInputCapabilities(
        mouseCoordinateMode: activeMouseCoordinateMode,
        pointerInputCapabilities: resolvedPointerInputCapabilities,
        keyboardProtocol: activeKeyboardProtocol,
        reportsRejectedPastes: true
      )
    }

    let inputFileDescriptor: Int32
    let outputFileDescriptor: Int32
    private let fallbackSize: CellSize
    private let baseController: any TerminalControlling
    private var rawController: (any TerminalControlling)?
    var controller: any TerminalControlling {
      #if canImport(ucrt)
        if baseController is WindowsTerminalController,
          let reader = inputSuspensionGate as? InputReader
        {
          return reader.windowsController
        }
      #endif
      return rawController ?? baseController
    }
    let environment: [String: String]
    private let usesNativeAccessibilityPreferences: Bool
    package var acceptsDesktopPreferences: Bool {
      usesNativeAccessibilityPreferences && controller.isATTY(outputFileDescriptor)
        && environment["SSH_CONNECTION"] == nil && environment["SSH_CLIENT"] == nil
        && environment["REMOTEHOST"] == nil
    }
    package var accessibilityPreferences = AccessibilityPreferences()

    package func captureHostLayoutConfiguration() -> HostLayoutConfiguration {
      .init(
        size: surfaceSize, appearance: appearance, theme: theme,
        cellPixelSize: cellPixelSize, pointer: pointerInputCapabilities,
        accessibilityPreferences: accessibilityPreferences)
    }

    let mouseInputResolution: TerminalMouseInputResolution
    private let usesTerminalEditOperations: Bool
    private let imageRenderer: TerminalImageRenderer

    private var sessionState = TerminalSessionState()
    var clipboardChannel = TerminalClipboardChannel()
    var hasInteractiveSession: Bool {
      sessionState.isEnabled && !sessionState.outputAlreadyReset
        && controller.isATTY(inputFileDescriptor) && controller.isATTY(outputFileDescriptor)
    }
    /// The primary CLI scene mirrors the raw-mode plan into signal-safe storage.
    package var crashResetChanged: (([UInt8]) -> Void)? {
      get { sessionState.crashResetChanged }
      set { sessionState.crashResetChanged = newValue }
    }
    package var readerMode = false
    package var keyboardReporting: RuntimeConfiguration.KeyboardReporting = .automatic
    package var keyboardProtocolHint: TerminalKeyboardProtocol?
    package var keyboardFlags: Int? { sessionState.kittyKeyboardFlags }

    var activeKeyboardProtocol: TerminalKeyboardProtocol {
      if readerMode { return .classic }
      if keyboardFlags != nil { return .kitty }
      return keyboardProtocolHint ?? .classic
    }

    package func setReaderMode(_ enabled: Bool) throws {
      guard readerMode != enabled else { return }
      let active = sessionState.isEnabled
      if active { try exitSession() }
      readerMode = enabled
      if active { try enterSession() }
    }
    var activeMouseCoordinateMode: MouseCoordinateMode {
      // Keep the negotiated protocol fixed for the terminal session, but
      // refresh automatically detected pixel divisors after font/zoom changes.
      if sessionState.isEnabled, case .automatic = mouseInputResolution,
        case .pixels(_, let source) = sessionState.mouseCoordinateMode,
        let size = baselineGraphicsCapabilities().cellPixelSize
      {
        sessionState.mouseCoordinateMode = .pixels(
          metrics: .init(width: max(1, size.width), height: max(1, size.height), source: .reported),
          source: source)
      }
      return sessionState.mouseCoordinateMode
    }
    var capabilityProbe = TerminalCapabilityProbeState()
    private var outputSession = TerminalOutputSession()
    private var frameCursorOutput: String?
    /// Process-level kill switch for the verified scroll-region emission
    /// (`SWIFTTUI_SCROLL_REGION=0`, default on). Latched once per host: the
    /// per-present cost is a stored-Bool read, and the capability itself is
    /// still gated per-terminal by
    /// `capabilityProfile.supportsScrollRegions` inside the planner.
    private let scrollRegionEmissionEnabled =
      FeatureGate.scrollRegionEmission.initialIsEnabled()

    /// Suspends the live terminal input reader while the capability probes
    /// read the shared input descriptor, so the reader's dispatch source
    /// cannot race the probe for the terminal's reply (F42). `nil` — no
    /// reader wired (tests, non-tty runs) — probes unguarded as before.
    package var inputSuspensionGate: (any TerminalInputSuspending)?

    /// Creates a terminal host using the supplied descriptors and capability overrides.
    ///
    /// Keyboard reporting controls probing and session restoration. Use a protocol
    /// hint when a proxy already translates input into a known keyboard dialect.
    public convenience init(
      inputFileDescriptor: Int32 = 0,
      outputFileDescriptor: Int32 = 1,
      fallbackSize: CellSize = .init(width: 80, height: 24),
      capabilityProfile: TerminalCapabilityProfile? = nil,
      environment: [String: String]? = nil,
      usesTerminalEditOperations: Bool? = nil,
      mouseInputResolution: TerminalMouseInputResolution = .defaultAutomatic,
      keyboardReporting: RuntimeConfiguration.KeyboardReporting = .automatic,
      keyboardProtocolHint: TerminalKeyboardProtocol? = nil
    ) {
      self.init(
        inputFileDescriptor: inputFileDescriptor,
        outputFileDescriptor: outputFileDescriptor,
        fallbackSize: fallbackSize,
        controller: PlatformTerminalController.make(),
        usesNativeAccessibilityPreferences: true,
        capabilityProfile: capabilityProfile,
        environment: environment ?? currentProcessEnvironment(),
        usesTerminalEditOperations: usesTerminalEditOperations,
        mouseInputResolution: mouseInputResolution,
        keyboardReporting: keyboardReporting,
        keyboardProtocolHint: keyboardProtocolHint
      )
    }

    package init(
      inputFileDescriptor: Int32,
      outputFileDescriptor: Int32,
      fallbackSize: CellSize,
      controller: any TerminalControlling,
      usesNativeAccessibilityPreferences: Bool = false,
      capabilityProfile: TerminalCapabilityProfile? = nil,
      environment: [String: String]? = nil,
      usesTerminalEditOperations: Bool? = nil,
      mouseInputResolution: TerminalMouseInputResolution = .defaultAutomatic,
      keyboardReporting: RuntimeConfiguration.KeyboardReporting = .automatic,
      keyboardProtocolHint: TerminalKeyboardProtocol? = nil
    ) {
      let environment = environment ?? currentProcessEnvironment()
      self.inputFileDescriptor = inputFileDescriptor
      self.outputFileDescriptor = outputFileDescriptor
      self.fallbackSize = fallbackSize
      self.baseController = controller
      self.usesNativeAccessibilityPreferences = usesNativeAccessibilityPreferences
      self.environment = environment
      self.mouseInputResolution = mouseInputResolution
      self.keyboardReporting = keyboardReporting
      self.keyboardProtocolHint = keyboardProtocolHint
      self.usesTerminalEditOperations =
        usesTerminalEditOperations ?? controller.isATTY(outputFileDescriptor)
      imageRenderer = .init(repository: sharedImageAssetRepository)
      self.capabilityProfile =
        capabilityProfile
        ?? TerminalCapabilityProfile.detect(
          environment: environment,
          isTTY: controller.isATTY(outputFileDescriptor)
        )
      self.appearance = TerminalAppearance.detect(
        environment: environment,
        capabilityProfile: self.capabilityProfile
      )
    }

    public convenience init(
      inputFileDescriptor: Int32 = 0,
      outputFileDescriptor: Int32 = 1,
      fallbackSize: CellSize = .init(width: 80, height: 24),
      capabilityProfile: TerminalCapabilityProfile? = nil,
      environment: [String: String]? = nil,
      usesTerminalEditOperations: Bool? = nil,
      pointerPrecisionPolicy: PointerPrecisionPolicy
    ) {
      self.init(
        inputFileDescriptor: inputFileDescriptor,
        outputFileDescriptor: outputFileDescriptor,
        fallbackSize: fallbackSize,
        capabilityProfile: capabilityProfile,
        environment: environment,
        usesTerminalEditOperations: usesTerminalEditOperations,
        mouseInputResolution: pointerPrecisionPolicy.terminalMouseInputResolution
      )
    }

    package convenience init(
      inputFileDescriptor: Int32,
      outputFileDescriptor: Int32,
      fallbackSize: CellSize,
      controller: any TerminalControlling,
      capabilityProfile: TerminalCapabilityProfile? = nil,
      environment: [String: String]? = nil,
      usesTerminalEditOperations: Bool? = nil,
      pointerPrecisionPolicy: PointerPrecisionPolicy
    ) {
      self.init(
        inputFileDescriptor: inputFileDescriptor,
        outputFileDescriptor: outputFileDescriptor,
        fallbackSize: fallbackSize,
        controller: controller,
        capabilityProfile: capabilityProfile,
        environment: environment,
        usesTerminalEditOperations: usesTerminalEditOperations,
        mouseInputResolution: pointerPrecisionPolicy.terminalMouseInputResolution
      )
    }

    public func enterSession() throws {
      guard !sessionState.isEnabled else {
        return
      }
      guard controller.isATTY(inputFileDescriptor) else {
        throw TerminalHostError.notATTY(fileDescriptor: inputFileDescriptor)
      }

      // What "raw mode" means — cfmakeraw, VMIN/VTIME, O_NONBLOCK on POSIX —
      // is owned by the platform controller; this caller only holds the
      // opaque snapshot to restore (Stage 3.2 of the Windows plan).
      DiagnosticScreenOwnership.protectTerminal(of: outputFileDescriptor)
      let snapshot = try controller.enterRawMode(
        input: inputFileDescriptor,
        output: outputFileDescriptor
      )
      rawController = baseController.forRawSession(output: outputFileDescriptor)
      clipboardChannel.supported = nil
      sessionState.readerMode = readerMode
      sessionState.activate(
        snapshot: snapshot,
        mouseCoordinateMode: readerMode ? .disabled : resolvedMouseCoordinateMode(),
        inputFileDescriptor: inputFileDescriptor,
        outputFileDescriptor: outputFileDescriptor
      )
      outputSession.reset()
      synchronizeReader()

      var shouldRestoreOnFailure = true
      defer {
        if shouldRestoreOnFailure {
          if sessionState.ownsScreen {
            DiagnosticScreenOwnership.release(outputFileDescriptor)
            sessionState.ownsScreen = false
          }
          let restorePlan = sessionState.restorePlan
          outputSession.reset()
          var restoredOutput = false
          do {
            try controller.write(
              restorePlan.resetOutput, to: outputFileDescriptor,
              budget: TerminalWriteBudget(deadline: ContinuousClock.now + .milliseconds(250)))
            restoredOutput = true
            recordOutputReset()
          } catch {
            // recovery-reported: terminal.restoreFailed
            // Retain the process-exit fallback if escape cleanup also fails.
            reportFailedRestore(error)
          }
          var restoredMode = restorePlan.savedSnapshot == nil
          if let savedSnapshot = restorePlan.savedSnapshot {
            do {
              try controller.restore(
                savedSnapshot,
                input: inputFileDescriptor, output: outputFileDescriptor)
              restoredMode = true
            } catch {
              // recovery-reported: terminal.restoreFailed
              // The process-exit fallback and the next entry keep the snapshot.
              reportFailedRestore(error)
            }
          }
          // A failed entry never leaves the session enabled, so a retry or a
          // later session performs a fresh entry. The entry's own error is
          // what throws; a rollback that could not finish stays owed apart
          // from the session, in the process-exit fallback.
          sessionState.abandonFailedEntry(
            restoredOutput: restoredOutput, restoredMode: restoredMode)
          rawController = nil
        }
      }

      if readerMode {
        try writeInvalidatingBaseline(TerminalEscapeSequences.showCursor)
        try writeInvalidatingBaseline(TerminalEscapeSequences.enableBracketedPaste)
        shouldRestoreOnFailure = false
        return
      }
      refreshAppearanceIfNeeded()
      try writeInvalidatingBaseline(TerminalEscapeSequences.enterAlternateScreen)
      DiagnosticScreenOwnership.acquire(outputFileDescriptor)
      sessionState.ownsScreen = true
      try writeInvalidatingBaseline(TerminalEscapeSequences.clearScreen)
      try writeInvalidatingBaseline(TerminalEscapeSequences.cursor(to: .zero))
      try writeInvalidatingBaseline(TerminalEscapeSequences.hideCursor)
      if sessionState.mouseCoordinateMode.reportsMouseInput {
        try writeInvalidatingBaseline(
          TerminalEscapeSequences.enableMouseReporting(
            mouseCoordinateMode: sessionState.mouseCoordinateMode,
            hoverEnabled: sessionState.pointerHoverEnabled
          )
        )
      }
      try writeInvalidatingBaseline(TerminalEscapeSequences.enableBracketedPaste)
      try negotiateKeyboard()
      shouldRestoreOnFailure = false
    }

    /// Scope the complete exchange to this alternate screen and one
    /// suspension of the descriptor's regular reader. Each push changes the
    /// rollback plan before its write, which itself may fail partway through.
    private func negotiateKeyboard() throws {
      guard mayNegotiateKeyboard else { return }
      try withInputSuspensionGate {
        // A fresh scanner cannot distinguish a real reply from bytes
        // inside a paste or OSC that began during an earlier query.
        guard inputSuspensionGate?.hasIncompleteEnvelope != true else { return }
        guard readKeyboardFlags(confirmingPush: false) != nil else { return }
        for push in [
          TerminalEscapeSequences.pushKittyKeyboardEnhancements,
          TerminalEscapeSequences.pushKittyKeyboardDisambiguation,
        ] {
          guard inputSuspensionGate?.hasIncompleteEnvelope != true else { return }
          sessionState.kittyKeyboardPushed = true
          refreshProcessExitCleanupRegistration()
          try writeInvalidatingBaseline(push)
          let active = readKeyboardFlags(confirmingPush: true)
          if let active, active & 1 != 0 {
            sessionState.kittyKeyboardFlags = active
            // The next live read can race the run loop's first refresh.
            // Publish the new dialect before resuming descriptor reads.
            synchronizeReader()
            return
          }
          try writeInvalidatingBaseline(TerminalEscapeSequences.popKittyKeyboardEnhancements)
          sessionState.kittyKeyboardPushed = false
          refreshProcessExitCleanupRegistration()
          // Retry a valid but insufficient report once. Silence cannot
          // distinguish a slow connection from an unsupported readback.
          if active == nil { return }
        }
      }
    }

    private func synchronizeReader() {
      (inputSuspensionGate as? any TerminalInputCapabilityConfiguring)?
        .updateInputCapabilities(resolvedInputCapabilities)
    }

    private func readKeyboardFlags(confirmingPush: Bool) -> Int? {
      do {
        let response = try performInputCapabilityQueryOnUncontendedDescriptor(
          .kittyKeyboardFlags, confirmingKeyboardPush: confirmingPush)
        return parseKittyKeyboardFlagsReport(from: response)
      } catch {
        // recovery-reported: terminal.queryFailed
        reportFailedTerminalQuery(error)
        return nil
      }
    }

    /// An attribute restore can fail after the alternate screen was left.
    /// A retry or crash cleanup must never pop the parent shell's stack.
    private func recordOutputReset() {
      sessionState.outputAlreadyReset = true
      sessionState.kittyKeyboardPushed = false
      sessionState.kittyKeyboardFlags = nil
      refreshProcessExitCleanupRegistration()
    }

    public func exitSession() throws {
      guard sessionState.isEnabled else {
        return
      }
      let outputWriter = outputSession.writer
      let restorePlan = sessionState.restorePlan
      outputSession.reset()
      // A single deadline covers the active frame, pending frame, and reset
      // bytes. No writer survives this call to emit into the restored shell.
      let deadline = ContinuousClock.now + .milliseconds(250)
      outputWriter?.finishWithin(.milliseconds(250))
      var outputError: (any Error)?
      do {
        try outputWriter?.consumePendingError()
      } catch {
        // recovery-ok: thrown below, after the terminal is restored.
        outputError = error
      }
      do {
        if !restorePlan.outputAlreadyReset {
          let clear =
            restorePlan.readerMode
            ? ""
            : TerminalEscapeSequences.clearScreen
              + TerminalEscapeSequences.cursor(to: .zero)
          let reset = restorePlan.resetOutput(
            endingSynchronizedOutput: outputWriter?.needsSynchronizedOutputReset == true)
          try controller.write(
            clear + reset, to: outputFileDescriptor,
            budget: TerminalWriteBudget(deadline: deadline))
          recordOutputReset()
        }
      } catch {
        // recovery-ok: thrown below, unless an earlier failure is.
        if outputError == nil { outputError = error }
      }

      // All writes have joined. A partial restore can already have cleared
      // O_NONBLOCK, so a later teardown retry must use the borrowed write policy.
      rawController = nil
      if let savedSnapshot = restorePlan.savedSnapshot {
        // Keep the fallback registered if restore fails. A caller can retry;
        // process exit still has the original snapshot in the meantime.
        try controller.restore(
          savedSnapshot,
          input: inputFileDescriptor, output: outputFileDescriptor)
      }
      if sessionState.ownsScreen { DiagnosticScreenOwnership.release(outputFileDescriptor) }
      _ = sessionState.deactivate()
      if let outputError { throw outputError }
    }

    /// The failed entry throws its own error, which says nothing about a
    /// terminal that keeps the modes of the attempt.
    private func reportFailedRestore(_ error: any Error) {
      if let issue = RuntimeIssue.terminalRestoreFailed(error) { RuntimeIssueMailbox.record(issue) }
    }

    public func writeInvalidatingBaseline(_ output: String) throws {
      let deadline = ContinuousClock.now + .seconds(1)
      try drainPendingOutput(deadline: deadline)
      // Even a throwing controller may already have written a prefix.
      invalidateOutputState()
      try controller.write(
        output, to: outputFileDescriptor, budget: TerminalWriteBudget(deadline: deadline))
    }

    /// Known nonpainting commands preserve the cell baseline only when the
    /// complete command reaches the terminal. A partial escape sequence makes
    /// subsequent output, and therefore the retained screen, unknowable.
    func writeControl(
      _ output: String, deadline: ContinuousClock.Instant = .now + .seconds(1)
    ) throws {
      try drainPendingOutput(deadline: deadline)
      do {
        try controller.write(
          output, to: outputFileDescriptor, budget: TerminalWriteBudget(deadline: deadline))
      } catch {
        invalidateOutputState()
        throw error
      }
    }

    @discardableResult
    @MainActor
    public func writeClipboard(_ text: String) throws -> Bool {
      guard text.utf8.count <= TerminalClipboardTransfer.maximumBytes else {
        throw ClipboardFailure(.overWireBudget)
      }
      try writeControl(terminalClipboardSequence(for: text))
      return true
    }

    public func clearScreen() throws {
      try writeInvalidatingBaseline(TerminalEscapeSequences.clearScreen)
    }

    public func moveCursor(to point: CellPoint) throws {
      try writeControl(TerminalEscapeSequences.cursor(to: point))
    }

    package func withCursorFocus(
      at point: CellPoint?, presenting frame: () throws -> HostOutputMetrics
    ) throws -> HostOutputMetrics {
      let previous = frameCursorOutput
      frameCursorOutput = TerminalEscapeSequences.cursorFocus(to: point)
      defer { frameCursorOutput = previous }
      return try frame()
    }

    package func presentAccessibilityCursorFocus(at point: CellPoint?) throws {
      let outputWriter = outputWriterIfNeeded()
      try consumePendingErrorInvalidatingOnFailure(outputWriter)
      outputWriter.submitSupplementalOutput(
        TerminalEscapeSequences.cursorFocus(to: point)
      )
    }

    public func setPointerHoverEnabled(_ enabled: Bool) throws {
      guard sessionState.pointerHoverEnabled != enabled else {
        return
      }

      if sessionState.isEnabled, sessionState.mouseCoordinateMode.reportsMouseInput {
        let sequence =
          if enabled {
            TerminalEscapeSequences.enableMouseReporting(
              mouseCoordinateMode: sessionState.mouseCoordinateMode,
              hoverEnabled: true
            )
          } else {
            TerminalEscapeSequences.disableAllMouseMotion
              + TerminalEscapeSequences.enableMouseReporting(
                mouseCoordinateMode: sessionState.mouseCoordinateMode,
                hoverEnabled: false
              )
          }
        try writeControl(sequence)
      }
      sessionState.pointerHoverEnabled = enabled
      refreshProcessExitCleanupRegistration()
    }

    @discardableResult
    public func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
      try present(
        surface,
        damage: nil
      )
    }

    @discardableResult
    package func present(
      _ surface: RasterSurface,
      damage: HostDamage?
    ) throws -> HostOutputMetrics {
      try synchronizeOutputState()
      if !surface.imageAttachments.isEmpty, !capabilityProbe.hasProbedGraphicsCapabilities {
        try drainPendingOutput()
      }

      let graphicsCapabilities = resolvedGraphicsCapabilities(
        probingProtocols: !surface.imageAttachments.isEmpty
      )
      let preparedSurface = imageRenderer.preparedSurface(
        for: surface,
        capabilityProfile: capabilityProfile,
        graphicsCapabilities: graphicsCapabilities,
        fallbackBackground: appearance.backgroundColor
      )
      // The frame's scroll-translation candidate (R2.2), resolved through the
      // same one-shot trust latch as the damage hint and at the same point —
      // before the latch re-arms below. The planner verifies it cell-for-cell
      // against the written baseline before any scroll-region bytes exist
      // (R2.3); the latch alone already discards it on the recovery frame
      // after a writer drop.
      let translationCandidate = outputSession.outputTranslationCandidate(
        requested: PresentingScrollTranslation.current
      )
      let plan = TerminalOutputPlanner(
        capabilityProfile: capabilityProfile,
        graphicsCapabilities: graphicsCapabilities,
        terminalBackgroundColor: appearance.backgroundColor
      ).plan(
        previousSurface: outputSession.previousSurface,
        currentSurface: preparedSurface,
        damage: outputSession.hostDamage(requested: damage),
        translationCandidate: scrollRegionEmissionEnabled ? translationCandidate : nil
      )
      let cursorOutput = outputSession.cursorOutput(requested: frameCursorOutput)
      outputSession.requestedDamageTrustsBaseline = true

      let emissionBuilder = TerminalOutputEmissionBuilder(
        capabilityProfile: capabilityProfile,
        usesTerminalEditOperations: usesTerminalEditOperations,
        imageRenderer: imageRenderer,
        fallbackBackground: appearance.backgroundColor,
        terminalBackgroundColor: appearance.backgroundColor
      )
      // Bind to locals: passing two `inout` arguments both derived from
      // `outputSession` would overlap and trap on exclusive access.
      // The pre-submission values also feed the in-flight snapshot, restored
      // if this frame is later dropped without reaching the terminal.
      let transmittedKittyImagesBeforeSubmission = outputSession.transmittedKittyImages
      let residentKittyImageDataBeforeSubmission = outputSession.residentKittyImageData
      var transmittedKittyImages = transmittedKittyImagesBeforeSubmission
      var residentKittyImageData = residentKittyImageDataBeforeSubmission
      let emission = emissionBuilder.build(
        for: preparedSurface,
        plan: plan,
        graphicsCapabilities: graphicsCapabilities,
        transmittedKittyImages: &transmittedKittyImages,
        residentKittyImageData: &residentKittyImageData
      )
      outputSession.transmittedKittyImages = transmittedKittyImages
      outputSession.residentKittyImageData = residentKittyImageData
      let (bufferedOutput, usedSynchronizedOutput) = TerminalEscapeSequences.frameOutput(
        emission.output,
        cursorOutput: cursorOutput,
        plan: plan,
        capabilityProfile: capabilityProfile
      )
      if !bufferedOutput.isEmpty {
        let sequence = outputSession.nextFrameSequence
        outputSession.nextFrameSequence += 1
        outputSession.inFlightFrame = .init(
          sequence: sequence,
          surface: preparedSurface,
          transmittedKittyImagesBeforeSubmission: transmittedKittyImagesBeforeSubmission,
          residentKittyImageDataBeforeSubmission: residentKittyImageDataBeforeSubmission
        )
        outputWriterIfNeeded().submit(
          .init(
            sequence: sequence,
            output: bufferedOutput,
            frameOrdinal: PresentingFrameOrdinal.current,
            submittedAt: .now()
          )
        )
      } else {
        // Nothing was emitted, so this surface is cell-identical to the
        // written baseline — adopt it as the baseline directly.
        outputSession.lastWrittenSurface = preparedSurface
      }

      return emission.metrics(
        for: plan,
        output: bufferedOutput,
        usedSynchronizedOutput: usedSynchronizedOutput
      )
    }

    package func drainPendingOutput(deadline: ContinuousClock.Instant = .now + .seconds(1))
      throws
    {
      guard let outputWriter = outputSession.writer else {
        return
      }

      outputWriter.finishWithin(ContinuousClock.now.duration(to: deadline))
      outputSession.reconcile(
        lastCommittedSequence: outputWriter.lastCommittedSequence()
      )
      try consumePendingErrorInvalidatingOnFailure(outputWriter)
    }

    private func synchronizeOutputState() throws {
      guard let outputWriter = outputSession.writer else {
        return
      }

      outputSession.reconcile(
        lastCommittedSequence: outputWriter.reconcileBeforePlanning()
      )
      try consumePendingErrorInvalidatingOnFailure(outputWriter)
    }

    private func consumePendingErrorInvalidatingOnFailure(
      _ outputWriter: TerminalOutputWriter
    ) throws {
      do {
        try outputWriter.consumePendingError()
      } catch {
        // A failed write leaves the terminal contents unknowable; the next
        // present must rebuild from scratch.
        outputSession.invalidateRetainedState()
        throw error
      }
    }

    private func outputWriterIfNeeded() -> TerminalOutputWriter {
      if let outputWriter = outputSession.writer {
        return outputWriter
      }

      let outputWriter = TerminalOutputWriter(
        controller: controller,
        outputFileDescriptor: outputFileDescriptor,
        writeSink: ProfilingRegistry.shared.outputWriteSink
      )
      outputSession.writer = outputWriter
      return outputWriter
    }

    private func writeSynchronously(
      _ output: String
    ) throws {
      try controller.write(output, to: outputFileDescriptor)
    }

    private func invalidateOutputState() {
      outputSession.invalidateRetainedState()
    }

    private func refreshAppearanceIfNeeded() {
      guard !capabilityProbe.hasProbedAppearance else {
        return
      }
      capabilityProbe.hasProbedAppearance = true

      appearance = TerminalAppearance.detect(
        environment: environment,
        capabilityProfile: capabilityProfile,
        queryColor: { [weak self] query in
          guard let self else {
            return nil
          }
          return try self.performAppearanceQuery(query)
        }
      )
    }

    private func performAppearanceQuery(
      _ query: TerminalAppearanceQuery
    ) throws -> Color? {
      try withInputSuspensionGate {
        try performAppearanceQueryOnUncontendedDescriptor(query)
      }
    }

    private func performAppearanceQueryOnUncontendedDescriptor(
      _ query: TerminalAppearanceQuery
    ) throws -> Color? {
      try writeSynchronously(query.request)
      var buffer: [UInt8] = []
      let timeoutMilliseconds = 40

      for _ in 0..<4 {
        let bytes = try controller.read(
          from: inputFileDescriptor,
          maxBytes: 256,
          timeoutMilliseconds: timeoutMilliseconds
        )
        guard !bytes.isEmpty else {
          break
        }
        inputSuspensionGate?.replayProbeInput(bytes)
        buffer.append(contentsOf: bytes)

        if let response = query.extractResponse(from: buffer),
          let color = query.parseColor(from: response)
        {
          return color
        }
      }

      if let response = query.extractResponse(from: buffer) {
        RuntimeIssueMailbox.record(
          RuntimeIssue(
            severity: .warning, code: .Terminal.unreadableReply, origin: .terminal,
            message: "The terminal answered a color query with a value that is not a color.",
            detail: response))
      }
      noteUnansweredQuery(query, reply: buffer)
      return nil
    }

    private func refreshProcessExitCleanupRegistration() {
      sessionState.refreshProcessExitCleanupRegistration(
        inputFileDescriptor: inputFileDescriptor,
        outputFileDescriptor: outputFileDescriptor
      )
    }

  }
#endif

func fullRepaintWriteSteps(
  for surface: RasterSurface,
  capabilityProfile: TerminalCapabilityProfile,
  terminalBackgroundColor: Color? = nil
) -> [String] {
  let renderer = TerminalSurfaceRenderer(
    capabilityProfile: capabilityProfile,
    terminalBackgroundColor: terminalBackgroundColor
  )
  var writeSteps: [String] = []

  for rowIndex in 0..<max(0, surface.size.height) {
    let row = rowIndex < surface.cells.count ? surface.cells[rowIndex] : []
    let renderedRow = renderer.renderRow(Array(row.prefix(max(0, surface.size.width))))
    guard !renderedRow.isEmpty else {
      continue
    }

    if rowIndex > 0 {
      writeSteps.append(
        "\u{001B}[\(max(1, rowIndex + 1));1H"
      )
    }
    writeSteps.append(renderedRow)
  }

  return writeSteps
}

func fullRepaintBytesWritten(
  writeSteps: [String],
  origin: CellPoint
) -> Int {
  let cursorSequence = TerminalEscapeSequences.cursor(to: origin)
  return TerminalEscapeSequences.clearScreen.utf8.count
    + cursorSequence.utf8.count
    + writeSteps.reduce(0) { partial, writeStep in
      partial + writeStep.utf8.count
    }
}

package func currentProcessEnvironment() -> [String: String] {
  #if canImport(WASILibc)
    var environment: [String: String] = [:]

    for key in ["TERM", "COLORTERM", "LANG", "LC_ALL", "LC_CTYPE", "COLORFGBG"] {
      if let value = environmentValue(named: key) {
        environment[key] = value
      }
    }

    return environment
  #elseif canImport(ucrt)
    // Screen capabilities come from the console API. Keep connection
    // identity for probe policy and remote clipboard isolation.
    var environment: [String: String] = [:]
    for key in [
      "TERM", "TMUX", "STY", "SSH_CLIENT", "SSH_CONNECTION", "SSH_TTY", "REMOTEHOST",
      SwiftTUIEnvironmentVariable.kittyKeyboard.rawValue,
    ] {
      environment[key] = FeatureFlags.environmentValue(named: key)
    }
    return environment
  #else
    var environment: [String: String] = [:]
    let processEnvironment = unsafe environ
    var index = 0

    while let entry = unsafe processEnvironment[index] {
      defer { index += 1 }

      guard let assignment = unsafe String(validatingCString: entry),
        let separator = assignment.firstIndex(of: "=")
      else {
        continue
      }

      let key = String(assignment[..<separator])
      let value = String(assignment[assignment.index(after: separator)...])
      environment[key] = value
    }

    return environment
  #endif
}

#if canImport(WASILibc)
  private func environmentValue(
    named key: String
  ) -> String? {
    key.withCString { cKey in
      guard let rawValue = unsafe getenv(cKey) else {
        return nil
      }
      return unsafe String(cString: rawValue)
    }
  }
#endif
