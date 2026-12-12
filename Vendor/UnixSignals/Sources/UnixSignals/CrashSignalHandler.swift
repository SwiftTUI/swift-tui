// © OPTIONAL.DEV
//
// Synchronous crash signal handler for terminal reset on fatal signals.
// Unlike UnixSignalsSequence (which uses Dispatch for async delivery),
// this installs raw sigaction handlers that fire synchronously when
// the process is dying — the only way to clean up terminal state on
// crashes like SIGABRT, SIGSEGV, etc.

#if canImport(Darwin)
  public import Darwin
#elseif canImport(Glibc)
  public import Glibc
#elseif canImport(Musl)
  public import Musl
#elseif canImport(Android)
  public import Android
#endif

#if !os(Windows) && !os(WASI)
  import SwiftTUITerminalCrashSupport

  // ---------------------------------------------------------------------------
  // MARK: - Global state for the signal handler
  // ---------------------------------------------------------------------------
  //
  // Signal handlers are C function pointers — they cannot capture context.
  // All state must be file-scope globals. This is safe because:
  //   - Writes happen only from install()/uninstall() on the calling thread.
  //     updateResetBytes() writes too, but not to these globals: the reset
  //     bytes are in SwiftTUITerminalCrashSupport, which fills a spare slot and
  //     then publishes it with an atomic store
  //   - The signal handler only reads these globals, and runs after the writing
  //     thread has completed installation (the sigaction call is the barrier)
  //   - SA_RESETHAND ensures the handler fires at most once

  /// Maximum number of signals we track for save/restore of previous handlers.
  private let crashMaxSignals = 16

  /// The fd to write the reset sequence to.
  nonisolated(unsafe) private var crashResetFD: Int32 = -1

  /// File-status flags captured before raw-mode entry.
  nonisolated(unsafe) private var crashInputFlags: Int32 = -1
  nonisolated(unsafe) private var crashOutputFlags: Int32 = -1

  /// Whether to attempt termios restoration.
  nonisolated(unsafe) private var crashRestoreTermios = false

  /// The termios to restore (only meaningful when crashRestoreTermios is true).
  ///
  /// Heap storage on purpose. Swift 6.4 lays out a *global* of an imported C
  /// struct with interior padding — `termios` has four bytes between `c_cc`
  /// and `c_ispeed` on Darwin, three on Linux — as a packed
  /// storage type without that padding (68 bytes here), while every copy in
  /// and out uses the struct's real size (72). An inline global was therefore
  /// written four bytes past its end on install and read back with its
  /// neighbour's bytes in `c_ospeed` on restore; AddressSanitizer reported
  /// the write as a global-buffer-overflow (STUI-1382). An allocation is
  /// sized by stride, which is right.
  nonisolated(unsafe) private var crashSavedTermios: UnsafeMutablePointer<termios> = {
    let storage = UnsafeMutablePointer<termios>.allocate(capacity: 1)
    unsafe storage.initialize(to: termios())
    return unsafe storage
  }()

  /// The fd to restore termios on (may differ from the output fd).
  nonisolated(unsafe) private var crashTermiosFD: Int32 = -1

  /// Whether the crash guard is currently installed.
  nonisolated(unsafe) private var crashGuardActive = false

  /// Signal numbers we installed handlers for, so we can restore them.
  nonisolated(unsafe) private var crashHandledSignals =
    UnsafeMutableBufferPointer<Int32>.allocate(capacity: 16)

  /// Previous sigaction values, parallel to crashHandledSignals.
  nonisolated(unsafe) private var crashPreviousActions =
    UnsafeMutableBufferPointer<sigaction>.allocate(capacity: 16)

  /// Number of signals currently handled.
  nonisolated(unsafe) private var crashHandledSignalCount: Int = 0

  /// Alternate signal stack buffer (allocated once, freed on uninstall).
  nonisolated(unsafe) private var crashAltStackBuffer: UnsafeMutableRawPointer? = nil
  private let crashAltStackSize = Int(SIGSTKSZ) * 2

  // ---------------------------------------------------------------------------
  // MARK: - The signal handler (async-signal-safe only)
  // ---------------------------------------------------------------------------

  /// The actual signal handler invoked by the kernel.
  ///
  /// Only async-signal-safe functions may be called here. The handler calls
  /// tcsetattr(3), signal(2), raise(2) and fcntl(2) itself. Its C helper, which
  /// writes the reset bytes, calls write(2), fcntl(2), poll(2) and
  /// clock_gettime(2).
  private func crashSignalHandler(_ sig: Int32) {
    stui_crash_write_reset(unsafe crashResetFD)
    if unsafe crashOutputFlags >= 0 {
      _ = fcntl(unsafe crashResetFD, F_SETFL, unsafe crashOutputFlags)
    }
    if unsafe crashInputFlags >= 0, unsafe crashTermiosFD >= 0 {
      _ = fcntl(unsafe crashTermiosFD, F_SETFL, unsafe crashInputFlags)
    }

    // Attempt to restore termios.
    if unsafe crashRestoreTermios, unsafe crashTermiosFD >= 0 {
      // POSIX lists tcsetattr as async-signal-safe.
      _ = unsafe tcsetattr(crashTermiosFD, TCSANOW, crashSavedTermios)
    }

    // Re-raise with the default handler so the process terminates normally
    // (producing a core dump if applicable).
    signal(sig, SIG_DFL)
    raise(sig)
  }

  // ---------------------------------------------------------------------------
  // MARK: - Public API
  // ---------------------------------------------------------------------------

  /// Installs synchronous signal handlers that reset terminal state on fatal
  /// signals.
  ///
  /// This is designed for crash recovery: when a process dies from SIGABRT
  /// (Swift fatalError, precondition failure), SIGSEGV (null pointer, stack
  /// overflow), SIGBUS, SIGILL, SIGFPE, or SIGTRAP, the handler writes a
  /// terminal reset sequence and optionally restores termios before the
  /// process terminates.
  ///
  /// The handler is process-global. Calling `install` again replaces the
  /// previous registration.
  ///
  /// - Important: The signal handler only uses async-signal-safe functions.
  public enum CrashSignalHandler {

    /// Describes the terminal reset to perform when a crash signal fires.
    public struct ResetAction: Sendable {
      /// The file descriptor to write the reset escape sequence to.
      public var outputFileDescriptor: Int32

      /// The pre-encoded bytes of the terminal reset escape sequence.
      public var resetBytes: [UInt8]

      /// The file descriptor to restore termios on, if any.
      public var termiosFileDescriptor: Int32?

      /// The saved termios to restore, if any.
      public var savedTermios: termios?

      public init(
        outputFileDescriptor: Int32,
        resetBytes: [UInt8],
        termiosFileDescriptor: Int32? = nil,
        savedTermios: termios? = nil
      ) {
        self.outputFileDescriptor = outputFileDescriptor
        self.resetBytes = resetBytes
        self.termiosFileDescriptor = termiosFileDescriptor
        self.savedTermios = savedTermios
      }
    }

    /// Installs crash signal handlers for the given signals.
    ///
    /// - Parameters:
    ///   - signals: The signals to handle (e.g. `.sigabrt`, `.sigsegv`).
    ///   - reset: The terminal reset action to perform in the handler.
    public static func install(
      for signals: [UnixSignal],
      reset: ResetAction
    ) {
      // If already active, uninstall first to restore previous handlers.
      if unsafe crashGuardActive {
        uninstall()
      }

      unsafe installImpl(for: signals, reset: reset)
    }

    @unsafe
    private static func installImpl(
      for signals: [UnixSignal],
      reset: ResetAction
    ) {
      // Store reset state in globals.
      unsafe crashResetFD = reset.outputFileDescriptor
      reset.resetBytes.withUnsafeBufferPointer {
        unsafe stui_crash_begin_reset($0.baseAddress, $0.count)
      }
      unsafe crashOutputFlags = fcntl(reset.outputFileDescriptor, F_GETFL)
      unsafe crashInputFlags = reset.termiosFileDescriptor.map { fcntl($0, F_GETFL) } ?? -1

      if let savedTermios = reset.savedTermios,
        let termiosFD = reset.termiosFileDescriptor
      {
        unsafe crashSavedTermios.pointee = savedTermios
        unsafe crashTermiosFD = termiosFD
        unsafe crashRestoreTermios = true
      } else {
        unsafe crashRestoreTermios = false
        unsafe crashTermiosFD = -1
      }

      // Set up alternate signal stack for SIGSEGV from stack overflow.
      unsafe installAlternateStack()

      // Install sigaction handlers.
      let uniqueSignals = Array(Set(signals.map(\.rawValue)))
      let signalCount = min(uniqueSignals.count, crashMaxSignals)
      unsafe crashHandledSignalCount = signalCount

      for i in 0..<signalCount {
        let sig = uniqueSignals[i]
        (unsafe crashHandledSignals)[i] = sig

        var action = sigaction()
        #if canImport(Darwin)
          // __sigaction_u is a C union; assigning into one of its members has
          // no static type-safety guarantee, so this read is genuinely unsafe.
          unsafe action.__sigaction_u.__sa_handler = crashSignalHandler
        #elseif canImport(Glibc) || canImport(Musl) || canImport(Android)
          // The Glibc/Musl/Android shape is a typed struct, no `unsafe` needed.
          action.__sigaction_handler = .init(sa_handler: crashSignalHandler)
        #endif
        // SA_RESETHAND/SA_ONSTACK Swift-import types differ across platforms
        // (Glibc surfaces SA_RESETHAND as UInt32 because 0x80000000 overflows
        // Int32). Normalize through UInt32 so the OR is well-typed everywhere.
        let saFlags =
          UInt32(truncatingIfNeeded: SA_RESETHAND)
          | UInt32(truncatingIfNeeded: SA_ONSTACK)
        action.sa_flags = Int32(truncatingIfNeeded: saFlags)
        unsafe sigemptyset(&action.sa_mask)

        var previousAction = sigaction()
        unsafe sigaction(sig, &action, &previousAction)
        (unsafe crashPreviousActions)[i] = previousAction
      }

      unsafe crashGuardActive = true
    }

    /// Publishes complete reset bytes for the current terminal session.
    /// Call on the same serialized owner as install and uninstall.
    package static func updateResetBytes(_ bytes: [UInt8]) {
      bytes.withUnsafeBufferPointer { unsafe stui_crash_update_reset($0.baseAddress, $0.count) }
    }

    /// Removes the crash signal handlers and restores the previous handlers.
    public static func uninstall() {
      guard unsafe crashGuardActive else {
        return
      }

      unsafe uninstallImpl()
    }

    @unsafe
    private static func uninstallImpl() {
      // Restore previous signal handlers.
      for i in 0..<(unsafe crashHandledSignalCount) {
        let sig = (unsafe crashHandledSignals)[i]
        var previousAction = (unsafe crashPreviousActions)[i]
        unsafe sigaction(sig, &previousAction, nil)
      }
      unsafe crashHandledSignalCount = 0

      // Tear down alternate stack.
      unsafe uninstallAlternateStack()

      // Clear global state.
      unsafe crashResetFD = -1
      unsafe crashInputFlags = -1
      unsafe crashRestoreTermios = false
      unsafe crashTermiosFD = -1
      unsafe crashGuardActive = false
    }

    /// Whether the crash guard is currently installed.
    public static var isInstalled: Bool {
      unsafe crashGuardActive
    }

    // -------------------------------------------------------------------------
    // MARK: - Alternate signal stack
    // -------------------------------------------------------------------------

    @unsafe
    private static func installAlternateStack() {
      guard unsafe crashAltStackBuffer == nil else {
        return
      }

      let buffer = UnsafeMutableRawPointer.allocate(
        byteCount: crashAltStackSize,
        alignment: 16
      )
      unsafe crashAltStackBuffer = unsafe buffer

      var stack = unsafe stack_t()
      unsafe stack.ss_sp = unsafe buffer
      unsafe stack.ss_size = crashAltStackSize
      unsafe stack.ss_flags = 0
      unsafe sigaltstack(&stack, nil)
    }

    @unsafe
    private static func uninstallAlternateStack() {
      guard let buffer = unsafe crashAltStackBuffer else {
        return
      }

      var stack = unsafe stack_t()
      unsafe stack.ss_flags = Int32(SS_DISABLE)
      unsafe stack.ss_size = crashAltStackSize
      unsafe stack.ss_sp = unsafe buffer
      unsafe sigaltstack(&stack, nil)

      unsafe buffer.deallocate()
      unsafe crashAltStackBuffer = nil
    }
  }

  // ---------------------------------------------------------------------------
  // MARK: - Convenience: default fatal signals
  // ---------------------------------------------------------------------------

  extension CrashSignalHandler {
    /// The default set of fatal signals that should trigger terminal reset.
    public static let fatalSignals: [UnixSignal] = [
      .sigabrt,
      .sigsegv,
      .sigbus,
      .sigill,
      .sigfpe,
      .sigtrap,
    ]
  }

#endif
