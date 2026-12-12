import Synchronization

// Plain (internal) imports: with the reset action holding an opaque
// TerminalModeSnapshot, no libc type appears in this file's package surface.
#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Android)
  import Android
#elseif canImport(ucrt)
  import CRT
#endif

// Positive host test, not "not WASI" (Stage 3.5 of the Windows plan).
#if canImport(Darwin) || canImport(Glibc) || canImport(Android) || canImport(ucrt)
  package struct TerminalProcessExitResetAction: Sendable {
    package let inputFileDescriptor: Int32
    package let outputFileDescriptor: Int32
    package let savedSnapshot: TerminalModeSnapshot
    package let resetBytes: [UInt8]

    package func perform() {
      // Exit cleanup must not wait on an output peer that stopped reading.
      // If nonblocking mode cannot be installed, skip reset bytes and still
      // restore input attributes. No asynchronous writer survives this action.
      #if canImport(Darwin) || canImport(ucrt)
        let canWriteReset = true
      #else
        let outputFlags = fcntl(outputFileDescriptor, F_GETFL)
        let canWriteReset =
          outputFlags >= 0
          && fcntl(outputFileDescriptor, F_SETFL, outputFlags | O_NONBLOCK) >= 0
      #endif
      if canWriteReset, !resetBytes.isEmpty {
        resetBytes.withUnsafeBytes { bytes in
          guard let baseAddress = bytes.baseAddress else {
            return
          }

          var offset = 0
          while offset < bytes.count {
            #if canImport(Darwin)
              let written = unsafe terminalPlatformWrite(
                outputFileDescriptor, unsafe baseAddress.advanced(by: offset),
                bytes.count - offset, nonBlocking: true)
            #else
              let written = unsafe terminalPlatformWrite(
                outputFileDescriptor, unsafe baseAddress.advanced(by: offset), bytes.count - offset)
            #endif
            guard written > 0 else {
              break
            }
            offset += written
          }
        }
      }

      #if !canImport(Darwin) && !canImport(ucrt)
        if canWriteReset { _ = fcntl(outputFileDescriptor, F_SETFL, outputFlags) }
      #endif

      // Restores inline rather than through a controller: this runs from an
      // `atexit` handler, which must finish before the process ends and cannot
      // wait for an actor. It is ordinary code otherwise. The registry that calls
      // it locks a mutex and allocates.
      //
      // A fatal signal does not come here. Its handler must do neither, so it
      // uses only what was stored before the signal: the reset bytes that
      // `TerminalCrash.c` holds, and the saved terminal modes.
      #if canImport(ucrt)
        // recovery-ok: the process is at its end, and nobody is left to tell.
        try? WindowsTerminalController.restoreConsole(
          savedSnapshot, input: inputFileDescriptor, output: outputFileDescriptor)
      #else
        _ = fcntl(inputFileDescriptor, F_SETFL, savedSnapshot.inputFileStatusFlags)
        var attributes = savedSnapshot.attributes
        _ = unsafe tcsetattr(inputFileDescriptor, TCSANOW, &attributes)
      #endif
    }
  }

  package enum TerminalProcessExitCleanupRegistry {
    private struct State {
      var didInstallHandler = false
      var nextToken: UInt64 = 0
      var actions: [(token: UInt64, action: TerminalProcessExitResetAction)] = []
    }

    private static let state = Mutex(State())

    package static func register(
      _ action: TerminalProcessExitResetAction
    ) -> UInt64? {
      state.withLock { state in
        if !state.didInstallHandler {
          guard atexit(runTerminalProcessExitCleanup) == 0 else {
            return nil
          }
          state.didInstallHandler = true
        }

        let token = state.nextToken
        state.nextToken += 1
        state.actions.append((token: token, action: action))
        return token
      }
    }

    package static func unregister(
      _ token: UInt64?
    ) {
      guard let token else {
        return
      }

      state.withLock { state in
        state.actions.removeAll { $0.token == token }
      }
    }

    package static func runForTesting() {
      let actions = state.withLock { state in
        let actions = state.actions
          .sorted { lhs, rhs in lhs.token > rhs.token }
          .map(\.action)
        state.actions.removeAll()
        return actions
      }

      for action in actions {
        action.perform()
      }
    }
  }

  private func runTerminalProcessExitCleanup() {
    TerminalProcessExitCleanupRegistry.runForTesting()
  }
#endif
