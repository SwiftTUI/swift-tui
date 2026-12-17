import SwiftTUICore
import SwiftTUIViews

// Runtime environment-action factories.
//
// Several `Environment` actions ship as inert placeholders so views can read
// them before a run loop exists. When the run loop assembles a frame's
// `ResolveContext` (see `resolveContext(for:)`), it swaps any still-placeholder
// action for the live runtime implementation built here: focus reset wired to
// the scheduler, and clipboard read/write wired to the host.
extension RunLoop {
  /// Live termination action. The scheduler wake lets requests from lifecycle
  /// tasks leave a run loop even when no input event is pending.
  package func runtimeRequestTerminationAction() -> RequestTerminationAction {
    RequestTerminationAction(
      snapshotLabel: "RequestTerminationAction.runtime",
      isPlaceholder: false
    ) { [weak self] in
      guard let self, isSessionActive else { return false }
      hasPendingProgrammaticTermination = true
      scheduler.requestExternalWake(reason: "programmatic-termination")
      return true
    }
  }

  package enum ExitResolution: Equatable {
    case proceed(RunLoopExitReason)
    case cancelled
  }

  /// Resolve preemption and veto before flushing or stopping owned work.
  package func resolveExit(for exitReason: RunLoopExitReason) -> ExitResolution {
    if let programmatic = consumeProgrammaticTerminationRequest() {
      lifecycleCoordinator.cancelTasksForShutdown()
      return .proceed(programmatic)
    }
    if terminationDisposition(for: exitReason) == .cancel {
      scheduler.requestInvalidation(of: [rootIdentity])
      return .cancelled
    }
    lifecycleCoordinator.cancelTasksForShutdown()
    return .proceed(exitReason)
  }

  package func consumeProgrammaticTerminationRequest() -> RunLoopExitReason? {
    guard hasPendingProgrammaticTermination else { return nil }
    hasPendingProgrammaticTermination = false
    if terminationDisposition(for: .programmatic) == .cancel {
      scheduler.requestInvalidation(of: [rootIdentity])
      return nil
    }
    return .programmatic
  }

  /// Live `resetFocus` action: clears local default-focus state for the given
  /// namespace and asks the scheduler to re-resolve the root.
  package func runtimeResetFocusAction() -> ResetFocusAction {
    ResetFocusAction(
      snapshotLabel: "ResetFocusAction.runtime",
      isPlaceholder: false,
      handler: { [weak scheduler, liveDefaultFocusRegistry, rootIdentity] namespace in
        liveDefaultFocusRegistry.requestReset(in: namespace)
        scheduler?.requestInvalidation(of: [rootIdentity])
        return true
      }
    )
  }

  /// Live `clipboardWrite` action. Returns `false` when the text did not reach
  /// the host's clipboard, and reports why.
  package func runtimeClipboardWriteAction() -> ClipboardWriteAction {
    ClipboardWriteAction { [weak self] text in
      guard let self else { return .failed }
      do {
        guard !terminalHandoffInProgress else { throw ClipboardFailure(.terminalHandoff) }
        guard let clipboardHost = host as? any ClipboardWritingHost else {
          throw ClipboardFailure(.noClipboard)
        }
        let outcome = try editorClipboardWrite(text, to: clipboardHost)
        guard outcome != .failed else {
          throw ClipboardFailure(.refused, detail: "\(text.utf8.count) bytes")
        }
        return outcome
      } catch {
        // recovery-reported: clipboard.writeFailed
        let failure = ClipboardFailure(error)
        reportRuntimeIssue(
          failure.issue(
            code: .Clipboard.writeFailed, message: "The text did not reach the clipboard."))
        return failure.editorOutcome
      }
    }
  }

  /// Live `clipboardRead` action. Returns `nil` when the clipboard has no text
  /// and when it could not be read, and reports only the second.
  package func runtimeClipboardReadAction() -> ClipboardReadAction {
    ClipboardReadAction(
      snapshotLabel: "ClipboardReadAction.runtime",
      isPlaceholder: false,
      primary: { [weak self] in
        guard case .text(let text) = self?.readClipboard(primary: true) else { return nil }
        return text
      },
      editorOutcome: { [weak self] in self?.readClipboard(primary: false) ?? .failed })
  }

  private func readClipboard(primary: Bool) -> EditorClipboardOutcome {
    do {
      guard !terminalHandoffInProgress else { throw ClipboardFailure(.terminalHandoff) }
      guard let clipboardHost = host as? any ClipboardReadingHost else {
        throw ClipboardFailure(.noClipboard)
      }
      let value = try primary ? clipboardHost.readPrimarySelection() : clipboardHost.readClipboard()
      return value.map(EditorClipboardOutcome.text) ?? .failed
    } catch {
      // recovery-reported: clipboard.readFailed
      let failure = ClipboardFailure(error)
      reportRuntimeIssue(
        failure.issue(code: .Clipboard.readFailed, message: "The clipboard could not be read."))
      return failure.editorOutcome
    }
  }

  /// Live terminal handoff action. The run loop owns suspension, terminal
  /// modes, capability synchronization, and repaint recovery; authored code
  /// supplies only the asynchronous operation to run while the shell owns the
  /// terminal.
  package func runtimeTerminalHandoffAction() -> TerminalHandoffAction {
    TerminalHandoffAction(
      snapshotLabel: "TerminalHandoffAction.runtime",
      isPlaceholder: false
    ) { [weak self] operation in
      guard let self else {
        throw TerminalHandoffError.unavailable
      }
      try await self.performTerminalHandoff(operation)
    }
  }

  package func performTerminalHandoff(
    _ operation: @escaping @MainActor @Sendable () async throws -> Void
  ) async throws {
    guard runtimeConfiguration.output == .tui,
      let terminalHost = host as? any TerminalCommandHost,
      let inputSuspender = terminalInputReader as? any TerminalInputHandoffSuspending,
      let sessionGeneration = activeTerminalHandoffSessionGeneration
    else {
      throw TerminalHandoffError.unavailable
    }
    guard !terminalHandoffInProgress else {
      throw TerminalHandoffError.alreadyInProgress
    }

    terminalHandoffInProgress = true
    var restoredTerminal = false
    defer {
      terminalHandoffInProgress = false
      if restoredTerminal {
        scheduler.requestExternalWake(reason: "terminal-handoff-restored")
      }
      // The frame driver rendered nothing during the handoff, and the run
      // loop does not keep waking itself for a frame it cannot render. A
      // frame that came due in that time is owed now. The wake above covers
      // it when the terminal came back; this one also covers the handoff
      // that could not give the terminal back and asked for no frame.
      eventPumpWake?()
    }

    await waitForTerminalRenderPassToFinish()

    try await inputSuspender.withInputSuspended {
      do {
        try terminalHost.exitSession()
      } catch let disableError {
        do {
          try restoreTerminalAfterHandoff(
            using: terminalHost,
            sessionGeneration: sessionGeneration
          )
          restoredTerminal = true
        } catch let error as TerminalHandoffError {
          throw error
        } catch {
          throw TerminalHandoffError.failedToRestoreTerminal
        }
        throw disableError
      }

      do {
        try await operation()
      } catch {
        do {
          try restoreTerminalAfterHandoff(
            using: terminalHost,
            sessionGeneration: sessionGeneration
          )
          restoredTerminal = true
        } catch let error as TerminalHandoffError {
          throw error
        } catch {
          throw TerminalHandoffError.failedToRestoreTerminal
        }
        throw error
      }

      do {
        try restoreTerminalAfterHandoff(
          using: terminalHost,
          sessionGeneration: sessionGeneration
        )
        restoredTerminal = true
      } catch let error as TerminalHandoffError {
        throw error
      } catch {
        throw TerminalHandoffError.failedToRestoreTerminal
      }
    }
  }

  private func restoreTerminalAfterHandoff(
    using terminalHost: any TerminalCommandHost,
    sessionGeneration: UInt64
  ) throws {
    // An unstructured task may outlive the run loop that injected its action.
    // Never reclaim terminal ownership after that session's shutdown, or an
    // old task could strand the shell in raw mode or steal a later session's
    // alternate screen.
    guard activeTerminalHandoffSessionGeneration == sessionGeneration else {
      throw TerminalHandoffError.unavailable
    }
    try terminalHost.enterSession()
    synchronizeInputCapabilities()

    // The external operation owned the primary screen and may have changed
    // every visible cell. Forget both output baselines and force the
    // next frame through root evaluation before requesting the wake.
    previousPresentedRasterSurface = nil
    renderer.forceRootEvaluation(reason: .terminalHandoff)
    scheduler.requestInvalidation(of: [rootIdentity])
  }

  package func activateTerminalHandoffSession() {
    nextTerminalHandoffSessionGeneration &+= 1
    activeTerminalHandoffSessionGeneration = nextTerminalHandoffSessionGeneration
  }

  package func deactivateTerminalHandoffSession() {
    activeTerminalHandoffSessionGeneration = nil
  }

  package func beginTerminalRenderPassIfAvailable() -> Bool {
    guard !terminalHandoffInProgress else {
      return false
    }
    precondition(!terminalRenderPassInProgress, "terminal render passes must not overlap")
    terminalRenderPassInProgress = true
    return true
  }

  package func endTerminalRenderPass() {
    guard terminalRenderPassInProgress else {
      return
    }
    terminalRenderPassInProgress = false
    let waiters = terminalRenderPassWaiters
    terminalRenderPassWaiters.removeAll(keepingCapacity: true)
    for waiter in waiters {
      waiter.resume()
    }
  }

  private func waitForTerminalRenderPassToFinish() async {
    guard terminalRenderPassInProgress else {
      return
    }
    await withCheckedContinuation { continuation in
      terminalRenderPassWaiters.append(continuation)
    }
  }
}
