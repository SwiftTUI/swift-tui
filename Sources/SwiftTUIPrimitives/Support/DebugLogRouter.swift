import Synchronization

#if canImport(Darwin)
  import Darwin
  import SwiftTUIPlatformIO
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Android)
  import Android
#elseif canImport(Musl)
  import Musl
#elseif canImport(WASILibc)
  import WASILibc
#elseif canImport(ucrt)
  import CRT
#endif

/// Central router for the framework's env-gated debug output.
///
/// Every diagnostic stream (graph traces, the frame-pipeline trace, the frame
/// diagnostics table, profiling sinks) resolves its destination and writes its
/// bytes through this one type, so the append-file plumbing, the stderr
/// fallback, and the WASI compile-out seam exist in exactly one place.
///
/// Destination resolution, most-specific first:
/// 1. an explicit per-stream file override (`SWIFTTUI_*_FILE`),
/// 2. `SWIFTTUI_DEBUG_DIR/<bundleFileName>` — the debug-bundle directory,
/// 3. for an armed trace, the run's directory beside the run log
///    (``RunFiles/runDirectory``); see ``emitTrace(_:override:fileName:)``.
///
/// Output with no file, as on WASI, goes to standard error, and never to a
/// terminal that the application draws on.
///
/// The bundle directory comes from `SWIFTTUI_DEBUG_DIR`, or from
/// ``installDefaultDebugDirectory(_:)`` when the runtime arms a default
/// bundle for `--debug` / `SWIFTTUI_DEBUG=1`. The explicit variable always
/// wins over an installed default. The directory is created (best-effort,
/// recursive) the first time a stream resolves into it. On failure an armed
/// trace uses the run's directory, and every other stream has no file.
package enum DebugLogRouter {
  package static let debugDirectoryEnvironmentVariableName = SwiftTUIEnvironmentVariable.debugDir
    .rawValue

  /// `SWIFTTUI_DEBUG_DIR` as read from the process environment (latched,
  /// trailing slashes trimmed, empty treated as unset).
  package static let environmentDebugDirectory: String? = normalizedDirectory(
    FeatureFlags.environmentValue(named: debugDirectoryEnvironmentVariableName)
  )

  private static let installedDefaultDirectory = Mutex<String?>(nil)

  /// Installs a session-default bundle directory (the `--debug` umbrella).
  /// A no-op when `SWIFTTUI_DEBUG_DIR` is set — the explicit variable wins —
  /// or when a default was already installed. Returns the directory that is
  /// active after the call, or `nil` when none could be resolved.
  @discardableResult
  package static func installDefaultDebugDirectory(_ path: String) -> String? {
    if let environmentDebugDirectory {
      return environmentDebugDirectory
    }
    guard let normalized = normalizedDirectory(path) else {
      return activeDebugDirectory()
    }
    installedDefaultDirectory.withLock { installed in
      if installed == nil {
        installed = normalized
      }
    }
    return activeDebugDirectory()
  }

  /// The bundle directory debug streams resolve into, or `nil` when neither
  /// `SWIFTTUI_DEBUG_DIR` nor a runtime default is active.
  package static func activeDebugDirectory() -> String? {
    environmentDebugDirectory ?? installedDefaultDirectory.withLock { $0 }
  }

  /// Test seam: clears an installed session-default directory so router tests
  /// leave no process-global state behind. The `SWIFTTUI_DEBUG_DIR` latch is
  /// unaffected (it is unset in test processes).
  package static func resetInstalledDefaultDirectoryForTesting() {
    installedDefaultDirectory.withLock { installed in
      installed = nil
    }
  }

  /// Resolves where a diagnostic stream writes: explicit `override` file,
  /// else `<debug dir>/<bundleFileName>` (creating the directory on first
  /// use), else `nil`.
  package static func resolvedFilePath(
    override: String?,
    bundleFileName: String
  ) -> String? {
    if let override, !override.isEmpty {
      return override
    }
    guard let directory = activeDebugDirectory(), ensureDirectoryExists(directory) else {
      return nil
    }
    return directory + "/" + bundleFileName
  }

  /// Resolves where an armed trace writes: as ``resolvedFilePath(override:bundleFileName:)``
  /// does, else in the run's directory. `nil` on WASI, which has no files at a
  /// path, and when the directory cannot be made.
  package static func traceFilePath(override: String? = nil, fileName: String) -> String? {
    if let path = resolvedFilePath(override: override, bundleFileName: fileName) { return path }
    guard let files = RunFiles.process, files.createRunDirectory() else { return nil }
    return files.runDirectory + "/" + fileName
  }

  /// Emits the output of an armed trace to the file that
  /// ``traceFilePath(override:fileName:)`` resolves.
  package static func emitTrace(_ message: String, override: String? = nil, fileName: String) {
    emit(message, toFileAt: traceFilePath(override: override, fileName: fileName))
  }

  /// Emits `message` to the file at `filePath` (created if missing) when one
  /// is configured and writable, otherwise to standard error. Returns whether
  /// the message was delivered.
  ///
  /// Never waits for a slow reader, and never writes to a terminal that the
  /// application draws on.
  @discardableResult
  package static func emit(
    _ message: String, toFileAt filePath: String?, standardErrorDescriptor: Int32 = 2
  ) -> Bool {
    #if !canImport(WASILibc)
      if let filePath, !filePath.isEmpty, appendToFile(message, at: filePath, nonblocking: true) {
        return true
      }
    #endif
    guard DiagnosticScreenOwnership.allowsReport(to: standardErrorDescriptor) else {
      return false
    }
    return writeDiagnostic(message, to: standardErrorDescriptor)
  }

  /// Appends `message` to `path`, returning `false` on any open/write
  /// failure. Compiled out on WASI, whose capability model makes path-based
  /// `open` a no-op (see `Standard.File`).
  @discardableResult
  package static func appendToFile(_ message: String, at path: String) -> Bool {
    appendToFile(message, at: path, nonblocking: false)
  }

  @discardableResult
  private static func appendToFile(_ message: String, at path: String, nonblocking: Bool) -> Bool {
    #if canImport(WASILibc)
      return false
    #elseif canImport(ucrt)
      // `open`/`_open` are variadic in ucrt and un-importable; `_sopen_s` is
      // the non-variadic form. `_O_BINARY` keeps appended bytes faithful —
      // the CRT's default text mode rewrites "\n" as "\r\n" on every `_write`.
      var descriptor: CInt = -1
      let openError = path.withCString { pathPointer in
        unsafe _sopen_s(
          &descriptor,
          pathPointer,
          _O_WRONLY | _O_CREAT | _O_APPEND | _O_BINARY,
          _SH_DENYNO,
          _S_IREAD | _S_IWRITE
        )
      }
      guard openError == 0, descriptor >= 0 else {
        return false
      }
      defer { _ = _close(descriptor) }
      var message = message
      return message.withUTF8 { buffer in
        guard let base = buffer.baseAddress, buffer.count > 0 else {
          return true
        }
        var offset = 0
        while offset < buffer.count {
          let written = unsafe _write(
            descriptor,
            base.advanced(by: offset),
            UInt32(buffer.count - offset)
          )
          guard written > 0 else {
            return false
          }
          offset += Int(written)
        }
        return true
      }
    #else
      let descriptor = path.withCString { pathPointer in
        unsafe open(
          pathPointer,
          O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC
            | (nonblocking ? O_NONBLOCK : 0), 0o600)
      }
      guard descriptor >= 0 else {
        return false
      }
      defer { _ = close(descriptor) }
      if nonblocking {
        if isatty(descriptor) == 1, !DiagnosticScreenOwnership.allowsReport(to: descriptor) {
          return false
        }
        return writeDiagnostic(message, to: descriptor)
      }
      return appendAll(of: message, to: descriptor)
    #endif
  }

  /// Appends `message` to a file in a directory that the users of the machine
  /// share, creating it private to this user. Refuses a link and a file of
  /// another user: someone else may have put either there.
  package static func appendToPrivateFile(_ message: String, at path: String) -> Bool {
    #if canImport(WASILibc)
      return false
    #elseif canImport(ucrt)
      return appendToFile(message, at: path)
    #else
      let descriptor = path.withCString { pathPointer in
        unsafe open(
          pathPointer, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
      }
      guard descriptor >= 0 else { return false }
      defer { _ = close(descriptor) }
      var info = stat()
      guard unsafe fstat(descriptor, &info) == 0,
        (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), info.st_uid == geteuid()
      else { return false }
      return appendAll(of: message, to: descriptor)
    #endif
  }

  #if !canImport(WASILibc) && !canImport(ucrt)
    private static func appendAll(of message: String, to descriptor: Int32) -> Bool {
      var message = message
      return message.withUTF8 { buffer in
        guard let base = buffer.baseAddress, buffer.count > 0 else {
          return true
        }
        var offset = 0
        while offset < buffer.count {
          let written = unsafe write(
            descriptor,
            base.advanced(by: offset),
            buffer.count - offset
          )
          if written > 0 {
            offset += written
          } else if written == -1, errno == EINTR {
            continue
          } else {
            return false
          }
        }
        return true
      }
    }
  #endif

  private static let diagnosticWriteLock = Mutex<Void>(())

  /// Best-effort delivery without waiting for a slow/disconnected viewer.
  /// Temporarily uses O_NONBLOCK, restoring the descriptor's flags; no change
  /// to process-wide signal dispositions. Callers retain/count failed output.
  ///
  /// A pipe takes a short message whole or not at all, and refuses a longer
  /// one. A caller that keeps the text elsewhere passes `false` for
  /// `isWholeOrNothing`: a reader that stalls can then see a cut line.
  package static func writeDiagnostic(
    _ message: String, to descriptor: Int32, isWholeOrNothing: Bool = true
  ) -> Bool {
    // Direct callers such as the closing line can have no standard error.
    guard descriptor >= 0 else { return false }
    return diagnosticWriteLock.withLock { _ in
      #if canImport(Darwin) || canImport(Glibc) || canImport(Android) || canImport(Musl)
        var info = stat()
        guard unsafe fstat(descriptor, &info) == 0 else { return false }
        if isWholeOrNothing, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFIFO) {
          // A nonblocking pipe write at most PIPE_BUF bytes is all-or-none.
          // Drop oversized diagnostics instead of leaving a JSONL fragment.
          let atomicBytes = fpathconf(descriptor, Int32(_PC_PIPE_BUF))
          guard atomicBytes > 0, message.utf8.count <= atomicBytes else { return false }
        }
        #if !canImport(Darwin)
          let flags = fcntl(descriptor, F_GETFL)
          guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else {
            return false
          }
          defer { _ = fcntl(descriptor, F_SETFL, flags) }
          var blocked = sigset_t()
          var original = sigset_t()
          var pending = sigset_t()
          _ = unsafe sigemptyset(&blocked)
          _ = unsafe sigaddset(&blocked, SIGPIPE)
          guard unsafe pthread_sigmask(SIG_BLOCK, &blocked, &original) == 0 else { return false }
          _ = unsafe sigpending(&pending)
          let wasPending = unsafe sigismember(&pending, SIGPIPE) == 1
          defer {
            // Consume a newly generated SIGPIPE before restoring the mask.
            if !wasPending {
              _ = unsafe sigpending(&pending)
              if unsafe sigismember(&pending, SIGPIPE) == 1 {
                var timeout = timespec(tv_sec: 0, tv_nsec: 0)
                _ = unsafe sigtimedwait(&blocked, nil, &timeout)
              }
            }
            _ = unsafe pthread_sigmask(SIG_SETMASK, &original, nil)
          }
        #endif
        var message = message
        return message.withUTF8 { bytes in
          guard let base = bytes.baseAddress else { return true }
          var offset = 0
          var interruptions = 0
          while offset < bytes.count {
            #if canImport(Darwin)
              let count = unsafe DarwinOutput.write(
                descriptor, base.advanced(by: offset), bytes.count - offset, nonBlocking: true)
            #else
              let count = unsafe write(descriptor, base.advanced(by: offset), bytes.count - offset)
            #endif
            if count > 0 {
              offset += count
            } else if count == -1, errno == EINTR, interruptions < 3 {
              interruptions += 1
            } else {
              return false
            }
          }
          return true
        }
      #elseif canImport(WASILibc)
        // WASI fd_write is the host's stderr bridge, never frame stdout.
        var message = message
        return message.withUTF8 { bytes in
          guard let base = bytes.baseAddress else { return true }
          return unsafe WASILibc.write(descriptor, base, bytes.count) == bytes.count
        }
      #elseif canImport(ucrt)
        var message = message
        return message.withUTF8 { bytes in
          guard let base = bytes.baseAddress else { return true }
          return unsafe _write(descriptor, base, UInt32(bytes.count)) == bytes.count
        }
      #else
        return false
      #endif
    }
  }

  /// Best-effort recursive `mkdir` for the bundle directory. Recheck the leaf
  /// on each resolution: a previously prepared directory can have been removed
  /// between sessions. Compiled out on WASI (no path-based file sink).
  private static func ensureDirectoryExists(_ path: String) -> Bool {
    #if canImport(WASILibc)
      return false
    #else
      // The directory of the run has parents that other users share.
      if let files = RunFiles.process, path == files.runDirectory {
        return files.createRunDirectory()
      }
      let leafResult = path.withCString { pathPointer in
        #if canImport(ucrt)
          unsafe _mkdir(pathPointer)
        #else
          unsafe mkdir(pathPointer, 0o700)
        #endif
      }
      if leafResult == 0 || errno == EEXIST { return true }
      guard errno == ENOENT else { return false }
      var partial = path.hasPrefix("/") ? "/" : ""
      for component in path.split(separator: "/") {
        partial += (partial.isEmpty || partial == "/") ? String(component) : "/" + component
        #if canImport(ucrt)
          // A bare drive designator ("C:") is not creatable — skip to its
          // children.
          if component.hasSuffix(":") {
            continue
          }
        #endif
        let result = partial.withCString { pathPointer in
          #if canImport(ucrt)
            unsafe _mkdir(pathPointer)
          #else
            unsafe mkdir(pathPointer, 0o700)
          #endif
        }
        if result != 0, errno != EEXIST {
          return false
        }
      }
      return true
    #endif
  }

  private static func normalizedDirectory(_ raw: String?) -> String? {
    guard var value = raw, !value.isEmpty else {
      return nil
    }
    while value.count > 1, value.hasSuffix("/") {
      value.removeLast()
    }
    return value.isEmpty ? nil : value
  }
}
