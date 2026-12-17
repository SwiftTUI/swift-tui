// periphery:ignore - used by the Windows-only body below
import SwiftTUICore

#if canImport(ucrt)
  import CRT
  import Synchronization
  import WinSDK

  /// Win32 console implementation of ``TerminalControlling`` (Stage 4 of the
  /// Windows plan).
  ///
  /// Input is read as `INPUT_RECORD`s via `ReadConsoleInputW` and re-linearized
  /// into the UTF-8/VT byte stream `TerminalInputParser` already understands —
  /// never via the byte-oriented `ReadFile` path, whose CP-65001 handling has
  /// been broken since Windows 10 shipped (microsoft/terminal#4551): non-ASCII
  /// arrives as 0x00 bytes there, so a hotkey-only smoke test false-greens
  /// while every non-English text field is broken. The record-filtering rules
  /// below are the set every production implementation converges on (libuv's
  /// `src/win/tty.c` is the reference).
  final class WindowsTerminalController: TerminalControlling, Sendable {
    /// Pump state that must survive across `read` calls: the console stores
    /// one `KEY_EVENT` per UTF-16 code unit, so a surrogate pair spans two
    /// records (and may span two reads); synthesized bytes beyond `maxBytes`
    /// wait here for the next call; mouse press/release detection needs the
    /// previous button state.
    private struct PumpState {
      var pendingHighSurrogate: UInt16?
      var pendingBytes: [UInt8] = []
      var lastMouseButtonState: DWORD = 0
    }

    private let pumpState = Mutex(PumpState())

    /// Invoked by the pump when it consumes a `WINDOW_BUFFER_SIZE_EVENT`.
    /// Resize shares the console input queue with keystrokes — a second
    /// reader on the handle is unsupported and loses input — so the single
    /// pump dispatches resize out-of-band instead of surfacing it as bytes.
    /// The launch path points this at the session's injectable signal
    /// reader (the same "SIGWINCH" send the hosted sessions already use).
    let resizeObserver = Mutex<(@Sendable () -> Void)?>(nil)

    func isATTY(_ fileDescriptor: Int32) -> Bool {
      // GetConsoleMode failing is the reliable console test; _isatty alone
      // returns true for character devices that are not consoles.
      guard let handle = unsafe win32Handle(for: fileDescriptor) else { return false }
      var mode: DWORD = 0
      return unsafe GetConsoleMode(handle, &mode)
    }

    func windowSize(of fileDescriptor: Int32) throws -> CellSize {
      guard let handle = unsafe win32Handle(for: fileDescriptor) else {
        throw TerminalHostError.failedToReadWindowSize(errno: lastWin32Errno())
      }
      var info = CONSOLE_SCREEN_BUFFER_INFO()
      guard unsafe GetConsoleScreenBufferInfo(handle, &info) else {
        throw TerminalHostError.failedToReadWindowSize(errno: lastWin32Errno())
      }
      // srWindow is the visible viewport; dwSize is the scrollback buffer
      // (typically 9,001 rows tall) and must not be reported as the terminal.
      return CellSize(
        width: max(1, Int(info.srWindow.Right - info.srWindow.Left) + 1),
        height: max(1, Int(info.srWindow.Bottom - info.srWindow.Top) + 1)
      )
    }

    func enterRawMode(input: Int32, output: Int32) throws -> TerminalModeSnapshot {
      guard let inputHandle = unsafe win32Handle(for: input),
        let outputHandle = unsafe win32Handle(for: output)
      else {
        throw TerminalHostError.notATTY(fileDescriptor: input)
      }
      var inputMode: DWORD = 0
      var outputMode: DWORD = 0
      guard unsafe GetConsoleMode(inputHandle, &inputMode),
        unsafe GetConsoleMode(outputHandle, &outputMode)
      else {
        throw TerminalHostError.notATTY(fileDescriptor: input)
      }
      let snapshot = TerminalModeSnapshot(
        consoleInputMode: inputMode,
        consoleOutputMode: outputMode,
        inputCodePage: GetConsoleCP(),
        outputCodePage: GetConsoleOutputCP()
      )
      try unsafe Self.applyRawMode(snapshot, input: inputHandle, output: outputHandle)
      return snapshot
    }

    /// A console can disconnect between the mode queries and the writes.
    /// No exit cleanup owns this snapshot until startup succeeds.
    static func applyRawMode(
      _ snapshot: TerminalModeSnapshot, input: HANDLE?, output: HANDLE?
    ) throws {
      // ENABLE_VIRTUAL_TERMINAL_INPUT makes the console translate special
      // keys into the VT sequences TerminalInputParser already understands.
      // Clearing ENABLE_PROCESSED_INPUT delivers Ctrl+C as byte 0x03, which
      // is exactly what a POSIX raw-mode TUI expects. Clearing QuickEdit
      // (or mouse input is swallowed by the selection UI) requires
      // ENABLE_EXTENDED_FLAGS to be set in the same call.
      let rawInputMode =
        (snapshot.consoleInputMode
          & ~DWORD(
            ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_PROCESSED_INPUT
              | ENABLE_QUICK_EDIT_MODE))
        | DWORD(
          ENABLE_VIRTUAL_TERMINAL_INPUT | ENABLE_WINDOW_INPUT | ENABLE_MOUSE_INPUT
            | ENABLE_EXTENDED_FLAGS)
      // ENABLE_PROCESSED_OUTPUT must stay set alongside VT processing or the
      // C0 controls (BS/TAB/CR/LF/BEL) are not interpreted.
      // DISABLE_NEWLINE_AUTO_RETURN is deferred end-of-line wrap (the xterm
      // "pending wrap"), which makes the bottom-right cell paintable.
      let rawOutputMode =
        snapshot.consoleOutputMode
        | DWORD(
          ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING
            | DISABLE_NEWLINE_AUTO_RETURN)

      guard unsafe SetConsoleMode(input, rawInputMode) else {
        throw TerminalHostError.failedToSetAttributes(errno: lastWin32Errno())
      }
      guard unsafe SetConsoleMode(output, rawOutputMode) else {
        let code = lastWin32Errno()
        _ = unsafe SetConsoleMode(input, snapshot.consoleInputMode)
        throw TerminalHostError.failedToSetAttributes(errno: code)
      }
      // Code pages are a property of the console object, not the process:
      // they outlive us and leak into the parent shell unless restored.
      guard SetConsoleCP(UINT(CP_UTF8)), SetConsoleOutputCP(UINT(CP_UTF8)) else {
        let code = lastWin32Errno()
        _ = unsafe SetConsoleMode(input, snapshot.consoleInputMode)
        _ = unsafe SetConsoleMode(output, snapshot.consoleOutputMode)
        if snapshot.inputCodePage != 0 { SetConsoleCP(snapshot.inputCodePage) }
        throw TerminalHostError.failedToSetAttributes(errno: code)
      }
    }

    func restore(_ snapshot: TerminalModeSnapshot, input: Int32, output: Int32) throws {
      try Self.restoreConsole(snapshot, input: input, output: output)
    }

    static func restoreConsole(_ snapshot: TerminalModeSnapshot, input: Int32, output: Int32) throws
    {
      guard let inputHandle = unsafe win32Handle(for: input),
        let outputHandle = unsafe win32Handle(for: output)
      else {
        throw TerminalHostError.failedToSetAttributes(errno: lastWin32Errno())
      }
      var failed = false
      if unsafe !SetConsoleMode(inputHandle, snapshot.consoleInputMode) { failed = true }
      if unsafe !SetConsoleMode(outputHandle, snapshot.consoleOutputMode) { failed = true }
      if snapshot.inputCodePage != 0 {
        SetConsoleCP(snapshot.inputCodePage)
      }
      if snapshot.outputCodePage != 0 {
        SetConsoleOutputCP(snapshot.outputCodePage)
      }
      if failed {
        throw TerminalHostError.failedToSetAttributes(errno: lastWin32Errno())
      }
    }

    // MARK: - Write path

    private let writer = WindowsWriteWorker()

    func write(_ output: String, to fileDescriptor: Int32) throws {
      try write(output, to: fileDescriptor, budget: .init(deadline: .now + .seconds(1)))
    }

    func write(_ output: String, to fileDescriptor: Int32, budget: TerminalWriteBudget) throws {
      try budget.check()
      guard !output.isEmpty else { return }
      let operation = try ConsoleWrite(fileDescriptor)
      try writer.perform(budget: budget, cancel: { operation.cancel() }) {
        try operation.run(output, budget: budget)
      }
    }

    /// A timed-out call can outlive its caller. Own the handle and UTF-8
    /// storage until WriteFile returns, even if cancellation loses the race.
    private final class ConsoleWrite: Sendable {
      private let handleBits: UInt
      private let threadID = Mutex<DWORD?>(nil)

      init(_ descriptor: Int32) throws {
        guard let source = unsafe win32Handle(for: descriptor) else {
          throw TerminalHostError.failedToWrite(errno: Int32(ERROR_INVALID_HANDLE))
        }
        var duplicate: HANDLE?
        guard
          unsafe DuplicateHandle(
            GetCurrentProcess(), source, GetCurrentProcess(), &duplicate, 0,
            false, DWORD(DUPLICATE_SAME_ACCESS)), let duplicate = unsafe duplicate
        else {
          throw TerminalHostError.failedToWrite(errno: lastWin32Errno())
        }
        handleBits = UInt(bitPattern: duplicate)
      }

      deinit {
        _ = unsafe CloseHandle(HANDLE(bitPattern: handleBits))
      }

      func cancel() {
        // The pool may recycle this thread. It cannot leave run() while the
        // ID is locked. CancelSynchronousIo requests cancellation without
        // waiting for completion. The caller's timeout also covers a driver
        // that ignores that request.
        threadID.withLock { id in
          guard let id,
            let thread = unsafe OpenThread(DWORD(THREAD_TERMINATE), false, id)
          else { return }
          defer { _ = unsafe CloseHandle(thread) }
          _ = unsafe CancelSynchronousIo(thread)
        }
      }

      func run(_ output: String, budget: TerminalWriteBudget) throws {
        threadID.withLock { $0 = GetCurrentThreadId() }
        defer { threadID.withLock { $0 = nil } }
        try WindowsWriteWorker.writeChunks(output, budget: budget) { bytes in
          try bytes.withUnsafeBytes { buffer -> Int? in
            var written: DWORD = 0
            guard
              unsafe WriteFile(
                HANDLE(bitPattern: handleBits), buffer.baseAddress, DWORD(buffer.count), &written,
                nil
              )
            else {
              let code = GetLastError()
              // A disconnected terminal ends through input EOF.
              if code == DWORD(ERROR_NO_DATA) || code == DWORD(ERROR_BROKEN_PIPE) { return nil }
              throw TerminalHostError.failedToWrite(errno: Int32(bitPattern: code))
            }
            return Int(written)
          }
        }
      }
    }

    // MARK: - The input pump

    func read(
      from fileDescriptor: Int32,
      maxBytes: Int,
      timeoutMilliseconds: Int
    ) throws(WindowsConsoleReadError) -> [UInt8] {
      guard maxBytes > 0 else { return [] }

      // Serve bytes synthesized past a previous call's maxBytes first.
      let buffered = pumpState.withLock { state -> [UInt8] in
        guard !state.pendingBytes.isEmpty else { return [] }
        let served = Array(state.pendingBytes.prefix(maxBytes))
        state.pendingBytes.removeFirst(served.count)
        return served
      }
      if !buffered.isEmpty {
        return buffered
      }

      guard let handle = unsafe win32Handle(for: fileDescriptor) else {
        throw WindowsConsoleReadError(code: DWORD(ERROR_INVALID_HANDLE))
      }
      // WaitForSingleObject takes a DWORD in which DWORD.max is INFINITE.
      // Clamping keeps every in-range value, treats a negative value as zero
      // and turns a longer wait into the longest finite one, instead of
      // trapping (the POSIX arm clamps to poll(2)'s int the same way).
      let wait = min(DWORD(clamping: timeoutMilliseconds), DWORD.max - 1)
      let status = unsafe WaitForSingleObject(handle, wait)
      if status == WAIT_TIMEOUT {
        // FreeConsole can leave a handle that still waits but no longer
        // belongs to a console. Only a live input buffer is idle.
        var mode: DWORD = 0
        guard unsafe GetConsoleMode(handle, &mode) else {
          throw WindowsConsoleReadError(code: GetLastError())
        }
        return []
      }
      guard status == WAIT_OBJECT_0 else {
        let code = status == WAIT_FAILED ? GetLastError() : status
        throw WindowsConsoleReadError(code: code)
      }

      var records = [INPUT_RECORD](repeating: INPUT_RECORD(), count: 128)
      var recordCount: DWORD = 0
      let failure = records.withUnsafeMutableBufferPointer { buffer -> DWORD? in
        guard
          unsafe ReadConsoleInputW(handle, buffer.baseAddress, DWORD(buffer.count), &recordCount)
        else { return GetLastError() }
        return nil
      }
      if let failure { throw WindowsConsoleReadError(code: failure) }

      var bytes: [UInt8] = []
      var resized = false
      pumpState.withLock { state in
        for index in 0..<Int(recordCount) {
          let record = records[index]
          switch Int32(record.EventType) {
          case KEY_EVENT:
            unsafe appendKeyEventBytes(record.Event.KeyEvent, state: &state, into: &bytes)
          case WINDOW_BUFFER_SIZE_EVENT:
            resized = true
          case MOUSE_EVENT:
            unsafe appendSyntheticSGR(record.Event.MouseEvent, state: &state, into: &bytes)
          default:
            // FOCUS_EVENT / MENU_EVENT are documented as internal-use.
            break
          }
        }
        if bytes.count > maxBytes {
          state.pendingBytes.append(contentsOf: bytes[maxBytes...])
          bytes.removeLast(bytes.count - maxBytes)
        }
      }
      if resized {
        resizeObserver.withLock { $0 }?()
      }
      // A signaled wait that produced no bytes is a spurious wakeup, never
      // EOF — conhost had exactly this bug under Windows Terminal until
      // December 2024 (microsoft/terminal#18228). Callers poll again.
      return bytes
    }

    /// The record-filtering rules every production implementation converges
    /// on (libuv `tty.c`): key-downs only, except an Alt key-up carrying a
    /// character (the Alt+numpad composition result); surrogate pairs are
    /// combined across records; `wRepeatCount` expands.
    private func appendKeyEventBytes(
      _ key: KEY_EVENT_RECORD,
      state: inout PumpState,
      into bytes: inout [UInt8]
    ) {
      let isKeyDown = key.bKeyDown.boolValue
      let unit = unsafe key.uChar.UnicodeChar
      if !isKeyDown {
        guard key.wVirtualKeyCode == WORD(VK_MENU), unit != 0 else {
          return
        }
      }
      if isKeyDown, appendConsoleChord(key, unit: unit, into: &bytes) {
        state.pendingHighSurrogate = nil
        return
      }
      // Ignore bare modifier records. VT control runs, Alt+numpad and
      // layout-resolved Unicode continue through the ordinary byte stream.
      guard unit != 0 else { return }

      if (0xD800...0xDBFF).contains(unit) {
        state.pendingHighSurrogate = unit
        return
      }
      let scalar: Unicode.Scalar?
      if let high = state.pendingHighSurrogate {
        state.pendingHighSurrogate = nil
        if unit >= 0xDC00, unit <= 0xDFFF {
          let combined = 0x10000 + (UInt32(high - 0xD800) << 10) + UInt32(unit - 0xDC00)
          scalar = Unicode.Scalar(combined)
        } else {
          // Unpaired high surrogate: drop it, keep the new unit.
          scalar = Unicode.Scalar(UInt32(unit))
        }
      } else {
        scalar = Unicode.Scalar(UInt32(unit))
      }

      guard let scalar else { return }
      let encoded = String(scalar).utf8
      for _ in 0..<max(1, Int(key.wRepeatCount)) {
        bytes.append(contentsOf: encoded)
      }
    }

    private func modifierMask(_ flags: DWORD) -> Int {
      var mask = 0
      if flags & DWORD(SHIFT_PRESSED) != 0 { mask |= 1 }
      if flags & DWORD(LEFT_ALT_PRESSED | RIGHT_ALT_PRESSED) != 0 { mask |= 2 }
      if flags & DWORD(LEFT_CTRL_PRESSED | RIGHT_CTRL_PRESSED) != 0 { mask |= 4 }
      return mask
    }

    /// Some consoles deliver a native record instead of translating a key
    /// into VT. Keep the extra information in one unambiguous envelope.
    /// Runs translated already (zero VK or nonzero arrow characters) must
    /// pass through byte for byte, with no duplicate synthetic key.
    private func appendConsoleChord(
      _ key: KEY_EVENT_RECORD, unit: UInt16, into bytes: inout [UInt8]
    ) -> Bool {
      let vk = Int32(key.wVirtualKeyCode)
      guard vk != 0, vk != VK_PACKET, !(0xD800...0xDFFF).contains(unit) else { return false }
      let state = key.dwControlKeyState
      let mask = modifierMask(state)
      let printable = unit >= 32 && !(127...159).contains(unit)
      // AltGr commonly appears as synthetic Left Ctrl + Right Alt. Its
      // printable result is a text commit, never an application shortcut.
      if printable && state & DWORD(RIGHT_ALT_PRESSED) != 0 && state & DWORD(LEFT_CTRL_PRESSED) != 0
      {
        return false
      }
      let code: String
      var final = "u"
      switch vk {
      case VK_BACK: code = "127"
      case VK_TAB: code = "9"
      case VK_RETURN: code = "13"
      case VK_ESCAPE: code = "27"
      case VK_SPACE where mask & 6 != 0: code = "32"
      case 0x41...0x5A where mask & 6 != 0:
        // Ctrl+I and Ctrl+M can share their Unicode units with Tab and
        // Return. A native VK identifies the actual chord.
        let base = vk + 32
        if printable && unit > 127 {
          code = "\(unit)::\(base)"
        } else {
          code = String(base)
        }
      case 0x30...0x39 where mask & 6 != 0:
        code = String(vk)
      default:
        guard unit == 0 else { return false }
        switch vk {
        case VK_LEFT:
          code = "1"
          final = "D"
        case VK_RIGHT:
          code = "1"
          final = "C"
        case VK_UP:
          code = "1"
          final = "A"
        case VK_DOWN:
          code = "1"
          final = "B"
        case VK_HOME:
          code = "1"
          final = "H"
        case VK_END:
          code = "1"
          final = "F"
        case VK_INSERT:
          code = "2"
          final = "~"
        case VK_DELETE:
          code = "3"
          final = "~"
        case VK_PRIOR:
          code = "5"
          final = "~"
        case VK_NEXT:
          code = "6"
          final = "~"
        case VK_F1...VK_F24: code = String(57364 + vk - VK_F1)
        default: return false
        }
      }
      var encoded = mask
      if state & DWORD(CAPSLOCK_ON) != 0 { encoded |= 64 }
      if state & DWORD(NUMLOCK_ON) != 0 { encoded |= 128 }
      let prefix = "\u{1B}[\(code);\(encoded + 1)"
      bytes.append(contentsOf: (prefix + final).utf8)
      if key.wRepeatCount > 1 {
        let repeated = (prefix + ":2" + final).utf8
        for _ in 1..<Int(key.wRepeatCount) { bytes.append(contentsOf: repeated) }
      }
      return true
    }

    /// Legacy conhost delivers mouse input as `MOUSE_EVENT_RECORD`s (Windows
    /// Terminal translates to VT itself); translate records into synthetic
    /// SGR sequences so `TerminalInputParser` stays the single decoder for
    /// both encodings — the libuv approach. A host that translates to VT
    /// does not also post records for the same event, so no deduplication.
    private func appendSyntheticSGR(
      _ mouse: MOUSE_EVENT_RECORD,
      state: inout PumpState,
      into bytes: inout [UInt8]
    ) {
      let column = Int(mouse.dwMousePosition.X) + 1
      let row = Int(mouse.dwMousePosition.Y) + 1
      let flags = mouse.dwEventFlags
      let buttons = mouse.dwButtonState

      func emit(_ code: Int, pressed: Bool) {
        let modified = code | (modifierMask(mouse.dwControlKeyState) << 2)
        let sequence = "\u{1B}[<\(modified);\(column);\(row)\(pressed ? "M" : "m")"
        bytes.append(contentsOf: Array(sequence.utf8))
      }

      if flags & DWORD(MOUSE_WHEELED) != 0 {
        // Wheel delta rides the high word; positive scrolls up (SGR 64).
        let delta = Int16(truncatingIfNeeded: Int32(bitPattern: buttons) >> 16)
        emit(delta > 0 ? 64 : 65, pressed: true)
        return
      }
      if flags & DWORD(MOUSE_HWHEELED) != 0 {
        let delta = Int16(truncatingIfNeeded: Int32(bitPattern: buttons) >> 16)
        emit(delta > 0 ? 67 : 66, pressed: true)
        return
      }

      let previous = state.lastMouseButtonState
      state.lastMouseButtonState = buttons
      let changed = previous ^ buttons
      if changed != 0 {
        // Lowest three bits are left/right/middle in record order; SGR
        // numbers them left=0, middle=1, right=2.
        let recordToSGR: [(mask: DWORD, code: Int)] = [
          (DWORD(FROM_LEFT_1ST_BUTTON_PRESSED), 0),
          (DWORD(FROM_LEFT_2ND_BUTTON_PRESSED), 1),
          (DWORD(RIGHTMOST_BUTTON_PRESSED), 2),
        ]
        for entry in recordToSGR where changed & entry.mask != 0 {
          emit(entry.code, pressed: buttons & entry.mask != 0)
        }
        return
      }
      if flags & DWORD(MOUSE_MOVED) != 0 {
        // Motion reports: 32 + button (or 3 when no button is held).
        let held: Int
        if buttons & DWORD(FROM_LEFT_1ST_BUTTON_PRESSED) != 0 {
          held = 0
        } else if buttons & DWORD(FROM_LEFT_2ND_BUTTON_PRESSED) != 0 {
          held = 1
        } else if buttons & DWORD(RIGHTMOST_BUTTON_PRESSED) != 0 {
          held = 2
        } else {
          held = 3
        }
        emit(32 + held, pressed: true)
      }
    }
  }

  @inline(__always)
  func win32Handle(for fileDescriptor: Int32) -> HANDLE? {
    // A negative descriptor invokes the CRT invalid-parameter handler.
    guard fileDescriptor >= 0 else { return nil }
    // _get_osfhandle returns INVALID_HANDLE_VALUE (-1) or -2 ("fd not
    // associated with a stream") — the shape swift-testing and
    // swift-corelibs-foundation use.
    let raw = _get_osfhandle(fileDescriptor)
    guard raw != -1, raw != -2 else { return nil }
    return unsafe HANDLE(bitPattern: raw)
  }

  @inline(__always)
  private func lastWin32Errno() -> Int32 {
    Int32(bitPattern: GetLastError())
  }
#endif
