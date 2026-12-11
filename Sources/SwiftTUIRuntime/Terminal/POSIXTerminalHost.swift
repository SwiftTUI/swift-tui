import SwiftTUICore
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Android)
  import Android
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
  /// Default terminal-backed host that owns raw mode and screen presentation.
  public final class POSIXTerminalHost: TerminalHost, DamageAwareHost,
    LayoutConfigurationHost,
    ClipboardWritingHost, ClipboardReadingHost,
    TerminalInputCapabilityProviding,
    TerminalCursorFocusHost
  {
    public var surfaceSize: CellSize {
      guard let size = try? controller.windowSize(of: outputFileDescriptor),
        size.width > 0, size.height > 0
      else { return fallbackSize }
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
        pointerInputCapabilities: resolvedPointerInputCapabilities
      )
    }

    let inputFileDescriptor: Int32
    let outputFileDescriptor: Int32
    private let fallbackSize: CellSize
    private let baseController: any TerminalControlling
    private var rawController: (any TerminalControlling)?
    var controller: any TerminalControlling { rawController ?? baseController }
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
        size: surfaceSize, appearance: appearance, theme: theme, graphics: graphicsCapabilities,
        pointer: pointerInputCapabilities, accessibilityPreferences: accessibilityPreferences)
    }

    let mouseInputResolution: TerminalMouseInputResolution
    private let usesTerminalEditOperations: Bool
    private let imageRenderer: TerminalImageRenderer

    private var sessionState = TerminalSessionState()
    /// The primary CLI scene mirrors the raw-mode plan into signal-safe storage.
    package var crashResetChanged: (([UInt8]) -> Void)? {
      get { sessionState.crashResetChanged }
      set { sessionState.crashResetChanged = newValue }
    }
    package var readerMode = false

    package func setReaderMode(_ enabled: Bool) throws {
      guard readerMode != enabled else { return }
      let active = sessionState.isEnabled
      if active { try exitSession() }
      readerMode = enabled
      if active { try enterSession() }
    }
    var activeMouseCoordinateMode: MouseCoordinateMode {
      // Keep the negotiated protocol fixed for the raw-mode session, but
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
    private var presentationSession = TerminalPresentationSession()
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

    public convenience init(
      inputFileDescriptor: Int32 = 0,
      outputFileDescriptor: Int32 = 1,
      fallbackSize: CellSize = .init(width: 80, height: 24),
      capabilityProfile: TerminalCapabilityProfile? = nil,
      environment: [String: String]? = nil,
      usesTerminalEditOperations: Bool? = nil,
      mouseInputResolution: TerminalMouseInputResolution = .defaultAutomatic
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
        mouseInputResolution: mouseInputResolution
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
      mouseInputResolution: TerminalMouseInputResolution = .defaultAutomatic
    ) {
      let environment = environment ?? currentProcessEnvironment()
      self.inputFileDescriptor = inputFileDescriptor
      self.outputFileDescriptor = outputFileDescriptor
      self.fallbackSize = fallbackSize
      self.baseController = controller
      self.usesNativeAccessibilityPreferences = usesNativeAccessibilityPreferences
      self.environment = environment
      self.mouseInputResolution = mouseInputResolution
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
      let snapshot = try controller.enterRawMode(
        input: inputFileDescriptor,
        output: outputFileDescriptor
      )
      rawController = baseController.forRawSession(output: outputFileDescriptor)
      sessionState.readerMode = readerMode
      sessionState.activate(
        snapshot: snapshot,
        mouseCoordinateMode: readerMode ? .disabled : resolvedMouseCoordinateMode(),
        inputFileDescriptor: inputFileDescriptor,
        outputFileDescriptor: outputFileDescriptor
      )
      presentationSession.reset()

      var shouldRestoreOnFailure = true
      defer {
        if shouldRestoreOnFailure {
          if sessionState.ownsScreen {
            TerminalScreenOwnership.release(outputFileDescriptor)
            sessionState.ownsScreen = false
          }
          let restorePlan = sessionState.restorePlan
          presentationSession.reset()
          var restoredOutput = false
          do {
            try controller.write(
              restorePlan.resetOutput, to: outputFileDescriptor,
              budget: TerminalWriteBudget(deadline: ContinuousClock.now + .milliseconds(250)))
            restoredOutput = true
          } catch {
            // Retain the process-exit fallback if escape cleanup also fails.
          }
          var restoredMode = restorePlan.savedSnapshot == nil
          if let savedSnapshot = restorePlan.savedSnapshot {
            do {
              try controller.restore(
                savedSnapshot,
                input: inputFileDescriptor, output: outputFileDescriptor)
              restoredMode = true
            } catch {
              // The process-exit fallback and the next entry keep the snapshot.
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
      TerminalScreenOwnership.acquire(outputFileDescriptor)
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
      // Kitty keyboard protocol: push after entering the alternate screen
      // (the enhancement stack is per-screen, so an unclean exit can never
      // leave the user's shell in enhanced mode) and refresh the
      // process-exit cleanup so crash-path reset bytes include the pop.
      if probeKittyKeyboardSupportIfNeeded() {
        sessionState.kittyKeyboardPushed = true
        sessionState.refreshProcessExitCleanupRegistration(
          inputFileDescriptor: inputFileDescriptor,
          outputFileDescriptor: outputFileDescriptor
        )
        try writeInvalidatingBaseline(TerminalEscapeSequences.pushKittyKeyboardEnhancements)
      }
      shouldRestoreOnFailure = false
    }

    public func exitSession() throws {
      guard sessionState.isEnabled else {
        return
      }
      let presentationWriter = presentationSession.writer
      let restorePlan = sessionState.restorePlan
      presentationSession.reset()
      // A single deadline covers the active frame, pending frame, and reset
      // bytes. No writer survives this call to emit into the restored shell.
      let deadline = ContinuousClock.now + .milliseconds(250)
      presentationWriter?.finishWithin(.milliseconds(250))
      var outputError: (any Error)?
      do {
        try presentationWriter?.consumePendingError()
      } catch { outputError = error }
      do {
        let clear =
          restorePlan.readerMode
          ? ""
          : TerminalEscapeSequences.clearScreen
            + TerminalEscapeSequences.cursor(to: .zero)
        try controller.write(
          clear + restorePlan.resetOutput, to: outputFileDescriptor,
          budget: TerminalWriteBudget(deadline: deadline))
      } catch { if outputError == nil { outputError = error } }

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
      if sessionState.ownsScreen { TerminalScreenOwnership.release(outputFileDescriptor) }
      _ = sessionState.deactivate()
      if let outputError { throw outputError }
    }

    public func writeInvalidatingBaseline(_ output: String) throws {
      let deadline = ContinuousClock.now + .seconds(1)
      try drainPendingPresentation(deadline: deadline)
      // Even a throwing controller may already have written a prefix.
      invalidatePresentationState()
      try controller.write(
        output, to: outputFileDescriptor, budget: TerminalWriteBudget(deadline: deadline))
    }

    /// Known nonpainting commands preserve the cell baseline only when the
    /// complete command reaches the terminal. A partial escape sequence makes
    /// subsequent output, and therefore the retained screen, unknowable.
    private func writeControl(_ output: String) throws {
      let deadline = ContinuousClock.now + .seconds(1)
      try drainPendingPresentation(deadline: deadline)
      do {
        try controller.write(
          output, to: outputFileDescriptor, budget: TerminalWriteBudget(deadline: deadline))
      } catch {
        invalidatePresentationState()
        throw error
      }
    }

    @discardableResult
    @MainActor
    public func writeClipboard(_ text: String) throws -> Bool {
      try writeControl(terminalClipboardSequence(for: text))
      return true
    }

    package func readClipboard() throws -> String? {
      systemClipboardText()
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
      let presentationWriter = presentationWriterIfNeeded()
      try consumePendingErrorInvalidatingOnFailure(presentationWriter)
      presentationWriter.submitSupplementalOutput(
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
      damage: PresentationDamage?
    ) throws -> HostOutputMetrics {
      try synchronizePresentationState()
      if !surface.imageAttachments.isEmpty, !capabilityProbe.hasProbedGraphicsCapabilities {
        try drainPendingPresentation()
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
      let translationCandidate = presentationSession.presentationTranslationCandidate(
        requested: PresentingScrollTranslation.current
      )
      let plan = TerminalPresentationPlanner(
        capabilityProfile: capabilityProfile,
        graphicsCapabilities: graphicsCapabilities,
        terminalBackgroundColor: appearance.backgroundColor
      ).plan(
        previousSurface: presentationSession.previousSurface,
        currentSurface: preparedSurface,
        damage: presentationSession.presentationDamage(requested: damage),
        translationCandidate: scrollRegionEmissionEnabled ? translationCandidate : nil
      )
      let cursorOutput = presentationSession.cursorOutput(requested: frameCursorOutput)
      presentationSession.requestedDamageTrustsBaseline = true

      let emissionBuilder = TerminalHostPresentationEmissionBuilder(
        capabilityProfile: capabilityProfile,
        usesTerminalEditOperations: usesTerminalEditOperations,
        imageRenderer: imageRenderer,
        fallbackBackground: appearance.backgroundColor,
        terminalBackgroundColor: appearance.backgroundColor
      )
      // Bind to locals: passing two `inout` arguments both derived from
      // `presentationSession` would overlap and trap on exclusive access.
      // The pre-submission values also feed the in-flight snapshot, restored
      // if this frame is later dropped without reaching the terminal.
      let transmittedKittyImagesBeforeSubmission = presentationSession.transmittedKittyImages
      let residentKittyImageDataBeforeSubmission = presentationSession.residentKittyImageData
      var transmittedKittyImages = transmittedKittyImagesBeforeSubmission
      var residentKittyImageData = residentKittyImageDataBeforeSubmission
      let emission = emissionBuilder.build(
        for: preparedSurface,
        plan: plan,
        graphicsCapabilities: graphicsCapabilities,
        transmittedKittyImages: &transmittedKittyImages,
        residentKittyImageData: &residentKittyImageData
      )
      presentationSession.transmittedKittyImages = transmittedKittyImages
      presentationSession.residentKittyImageData = residentKittyImageData
      let (bufferedOutput, usedSynchronizedOutput) = TerminalEscapeSequences.frameOutput(
        emission.output,
        cursorOutput: cursorOutput,
        plan: plan,
        capabilityProfile: capabilityProfile
      )
      if !bufferedOutput.isEmpty {
        let sequence = presentationSession.nextFrameSequence
        presentationSession.nextFrameSequence += 1
        presentationSession.inFlightFrame = .init(
          sequence: sequence,
          surface: preparedSurface,
          transmittedKittyImagesBeforeSubmission: transmittedKittyImagesBeforeSubmission,
          residentKittyImageDataBeforeSubmission: residentKittyImageDataBeforeSubmission
        )
        presentationWriterIfNeeded().submit(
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
        presentationSession.lastWrittenSurface = preparedSurface
      }

      return emission.metrics(
        for: plan,
        output: bufferedOutput,
        usedSynchronizedOutput: usedSynchronizedOutput
      )
    }

    package func drainPendingPresentation(deadline: ContinuousClock.Instant = .now + .seconds(1))
      throws
    {
      guard let presentationWriter = presentationSession.writer else {
        return
      }

      presentationWriter.finishWithin(ContinuousClock.now.duration(to: deadline))
      presentationSession.reconcile(
        lastCommittedSequence: presentationWriter.lastCommittedSequence()
      )
      try consumePendingErrorInvalidatingOnFailure(presentationWriter)
    }

    private func synchronizePresentationState() throws {
      guard let presentationWriter = presentationSession.writer else {
        return
      }

      presentationSession.reconcile(
        lastCommittedSequence: presentationWriter.reconcileBeforePlanning()
      )
      try consumePendingErrorInvalidatingOnFailure(presentationWriter)
    }

    private func consumePendingErrorInvalidatingOnFailure(
      _ presentationWriter: TerminalPresentationWriter
    ) throws {
      do {
        try presentationWriter.consumePendingError()
      } catch {
        // A failed write leaves the terminal contents unknowable; the next
        // present must rebuild from scratch.
        presentationSession.invalidateRetainedState()
        throw error
      }
    }

    private func presentationWriterIfNeeded() -> TerminalPresentationWriter {
      if let presentationWriter = presentationSession.writer {
        return presentationWriter
      }

      let presentationWriter = TerminalPresentationWriter(
        controller: controller,
        outputFileDescriptor: outputFileDescriptor,
        writeSink: ProfilingRegistry.shared.presentationWriteSink
      )
      presentationSession.writer = presentationWriter
      return presentationWriter
    }

    private func writeSynchronously(
      _ output: String
    ) throws {
      try controller.write(output, to: outputFileDescriptor)
    }

    private func invalidatePresentationState() {
      presentationSession.invalidateRetainedState()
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

      return nil
    }

    private func refreshProcessExitCleanupRegistration() {
      sessionState.refreshProcessExitCleanupRegistration(
        inputFileDescriptor: inputFileDescriptor,
        outputFileDescriptor: outputFileDescriptor
      )
    }

  }
#else
  /// The WASI terminal surface that writes ANSI presentation to an output descriptor.
  /// This public hosting API is available when the platform supplies WASILibc.
  public final class WebTerminalHost: TerminalHost, ClipboardWritingHost,
    ClipboardReadingHost, TerminalCursorFocusHost, Sendable
  {
    public var supportsUserExit: Bool { false }

    private struct State {
      var surfaceSize: CellSize
      var renderStyle: TerminalRenderStyle
    }

    private let state: Mutex<State>
    private let outputFD: Int32
    private let writeLock = Mutex(())

    public let capabilityProfile: TerminalCapabilityProfile
    public let graphicsCapabilities: TerminalGraphicsCapabilities

    public convenience init(
      surfaceSize: CellSize,
      theme: Theme? = nil,
      capabilityProfile: TerminalCapabilityProfile = .trueColor,
      graphicsCapabilities: TerminalGraphicsCapabilities = .none,
      environment: [String: String]? = nil
    ) {
      self.init(
        surfaceSize: surfaceSize,
        outputFileDescriptor: STDOUT_FILENO,
        theme: theme,
        capabilityProfile: capabilityProfile,
        graphicsCapabilities: graphicsCapabilities,
        environment: environment
      )
    }

    public init(
      surfaceSize: CellSize,
      outputFileDescriptor: Int32,
      theme: Theme? = nil,
      capabilityProfile: TerminalCapabilityProfile = .trueColor,
      graphicsCapabilities: TerminalGraphicsCapabilities = .none,
      environment: [String: String]? = nil
    ) {
      self.outputFD = outputFileDescriptor
      self.capabilityProfile = capabilityProfile
      self.graphicsCapabilities = graphicsCapabilities
      let appearance = TerminalAppearance.detect(
        environment: environment ?? currentProcessEnvironment(),
        capabilityProfile: capabilityProfile
      )
      state = Mutex(
        State(
          surfaceSize: surfaceSize,
          renderStyle: .init(
            appearance: appearance,
            theme: theme
          )
        )
      )
    }

    public var surfaceSize: CellSize {
      state.withLock(\.surfaceSize)
    }

    public var appearance: TerminalAppearance {
      state.withLock(\.renderStyle.appearance)
    }

    public var theme: Theme? {
      state.withLock(\.renderStyle.theme)
    }

    public func updateSurfaceSize(_ surfaceSize: CellSize) {
      state.withLock { state in
        state.surfaceSize = surfaceSize
      }
    }

    public func updateTheme(
      _ theme: Theme?
    ) {
      state.withLock { state in
        state.renderStyle.theme = theme
      }
    }

    public func updateStyle(
      _ style: TerminalRenderStyle
    ) {
      state.withLock { state in
        state.renderStyle = style
      }
    }

    public func enterSession() throws {
      var setup = TerminalEscapeSequences.enterAlternateScreen
      setup += TerminalEscapeSequences.hideCursor
      if capabilityProfile.supportsMouseReporting {
        setup += TerminalEscapeSequences.enableMouseReporting(
          mouseCoordinateMode: .cells,
          hoverEnabled: false
        )
      }
      setup += TerminalEscapeSequences.enableBracketedPaste
      try writeInvalidatingBaseline(setup)
    }

    public func exitSession() throws {
      var teardown = ""
      if capabilityProfile.supportsMouseReporting {
        teardown += TerminalEscapeSequences.disableMouseReporting(
          mouseCoordinateMode: .cells,
          hoverEnabled: false
        )
      }
      teardown += TerminalEscapeSequences.disableBracketedPaste
      teardown += TerminalEscapeSequences.showCursor
      teardown += TerminalEscapeSequences.resetStyle
      teardown += TerminalEscapeSequences.exitAlternateScreen
      try writeInvalidatingBaseline(teardown)
    }

    public func writeInvalidatingBaseline(_ output: String) throws {
      let bytes = Array(output.utf8)
      try writeBytes(bytes)
    }

    @discardableResult
    @MainActor
    public func writeClipboard(_ text: String) throws -> Bool {
      try writeInvalidatingBaseline(terminalClipboardSequence(for: text))
      return true
    }

    package func readClipboard() throws -> String? {
      nil
    }

    public func clearScreen() throws {
      try writeInvalidatingBaseline(TerminalEscapeSequences.clearScreen)
    }

    public func moveCursor(to point: CellPoint) throws {
      try writeInvalidatingBaseline(TerminalEscapeSequences.cursor(to: point))
    }

    private func writeBytes(_ bytes: [UInt8]) throws {
      guard !bytes.isEmpty else {
        return
      }

      try writeLock.withLock { _ in
        var written = 0
        while written < bytes.count {
          let result = bytes.withUnsafeBytes { rawBuffer in
            let baseAddress = unsafe rawBuffer.baseAddress?.advanced(by: written)
            return unsafe terminalPlatformWrite(
              outputFD,
              baseAddress,
              bytes.count - written
            )
          }

          if result < 0 {
            let writeErrno = errno
            // EIO (PTY master closed) and EPIPE (socket-backed terminal
            // closed) both mean the far end is gone — a clean disconnect,
            // not a failure. Stop writing; the input EOF drives shutdown.
            if writeErrno == EIO || writeErrno == EPIPE {
              return
            }
            throw TerminalHostError.failedToWrite(errno: writeErrno)
          }

          written += result
        }
      }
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
  #elseif canImport(Android) || canImport(ucrt)
    // Android imports `environ` as shared mutable global state, which trips
    // strict concurrency checking in Swift 6, and Windows has no `environ`
    // convention worth honoring — console capabilities come from the console
    // API, not TERM-style variables. The empty map preserves the terminal
    // runtime's default capability detection behavior on both.
    [:]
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
