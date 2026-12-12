#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Android)
  import Android
#elseif canImport(Musl)
  import Musl
#elseif canImport(ucrt)
  import CRT
#endif

/// Where one run of the process keeps what it reports.
///
/// ```
/// /tmp/swifttui/<binary>/<date>-<process ID>.log     the run log
/// /tmp/swifttui/<binary>/<date>-<process ID>/        the debug bundle and the traces
/// /tmp/swifttui/<binary>/latest.log                  a link to the newest run log
/// ```
///
/// `/tmp` is the temporary directory on Windows and on Android. The first two
/// directories are shared between the users of a machine, as `/tmp` is. Each
/// file, and the directory of the run, is private to its user.
///
/// Naming a run creates nothing. The first write does.
package struct RunFiles: Sendable, Equatable {
  /// `<base>/swifttui`, which holds a directory for each binary.
  package let sharedDirectory: String
  /// The directory of this binary's runs.
  package let binaryDirectory: String
  /// `<date>-<process ID>`, the name that the files of this run begin with.
  package let runName: String

  package var logPath: String { binaryDirectory + "/" + runName + ".log" }
  package var runDirectory: String { binaryDirectory + "/" + runName }
  package var latestLogPath: String { binaryDirectory + "/latest.log" }

  package init(
    baseDirectory: String, binaryName: String, start: WallClockInstant, processID: Int32
  ) {
    var base = baseDirectory
    while base.count > 1, base.hasSuffix("/") { base.removeLast() }
    sharedDirectory = base + "/swifttui"
    binaryDirectory = sharedDirectory + "/" + Self.fileName(for: binaryName)
    runName = start.fileNameStamp + "-" + String(processID)
  }

  /// The files of this process, or `nil` on WASI, which has no files at a
  /// path.
  package static let process: RunFiles? = {
    #if canImport(WASILibc)
      return nil
    #else
      #if canImport(ucrt)
        let processID = _getpid()
      #else
        let processID = getpid()
      #endif
      let executable = CommandLine.arguments.first ?? ""
      let name = executable.split { $0 == "/" || $0 == "\\" }.last.map(String.init)
      return RunFiles(
        baseDirectory: temporaryDirectory, binaryName: name ?? "", start: .now(),
        processID: processID)
    #endif
  }()

  private static var temporaryDirectory: String {
    #if os(Windows)
      return FeatureFlags.environmentValue(named: "TEMP")
        ?? FeatureFlags.environmentValue(named: "TMP") ?? "C:/Windows/Temp"
    #elseif os(Android)
      return FeatureFlags.environmentValue(named: "TMPDIR") ?? "/data/local/tmp"
    #else
      return "/tmp"
    #endif
  }

  /// A name that cannot leave its directory or hide in it.
  private static func fileName(for binary: String) -> String {
    let name = String(
      binary.map { character in
        character.isLetter || character.isNumber || "-_.".contains(character) ? character : "_"
      })
    return name.isEmpty || name.allSatisfy { $0 == "." } ? "unnamed" : name
  }

  // MARK: Creating the files

  /// Creates the log of this run, empty and readable by its user only, and
  /// points `latest.log` at it. Returns whether the log can be written to.
  package func createLog() -> Bool {
    #if canImport(WASILibc)
      return false
    #else
      guard createBinaryDirectory(), DebugLogRouter.appendToPrivateFile("", at: logPath) else {
        return false
      }
      linkLatestLog()
      return true
    #endif
  }

  /// Creates the directory of this run, which only its user can open.
  package func createRunDirectory() -> Bool {
    #if canImport(WASILibc)
      return false
    #else
      return createBinaryDirectory() && Self.createDirectory(runDirectory, isShared: false)
    #endif
  }

  private func createBinaryDirectory() -> Bool {
    #if canImport(WASILibc)
      return false
    #else
      return Self.createDirectory(sharedDirectory, isShared: true)
        && Self.createDirectory(binaryDirectory, isShared: true)
    #endif
  }

  #if !canImport(WASILibc)
    /// Creates `path` when nothing is there, and returns whether it is a
    /// directory. A link in its place is refused: another user of the machine
    /// could have put it there.
    private static func createDirectory(_ path: String, isShared: Bool) -> Bool {
      #if canImport(ucrt)
        return path.withCString { pathPointer in
          unsafe _mkdir(pathPointer) == 0 || errno == EEXIST
        }
      #else
        // Sticky and writable by all, like `/tmp`: each user can add files and
        // can remove only their own.
        let mode: mode_t = isShared ? 0o1777 : 0o700
        return path.withCString { pathPointer in
          if unsafe mkdir(pathPointer, mode) == 0 {
            // The process's umask cut the mode.
            return unsafe chmod(pathPointer, mode) == 0
          }
          guard errno == EEXIST else { return false }
          var info = stat()
          return unsafe lstat(pathPointer, &info) == 0
            && (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        }
      #endif
    }

    /// Replaces `latest.log` in one step, so a reader never finds it missing.
    /// Best effort: in a directory that another user created first, the link
    /// is theirs. Windows gets no link, because making one needs a privilege.
    private func linkLatestLog() {
      #if !canImport(ucrt)
        let temporary = binaryDirectory + "/." + runName + ".latest"
        (runName + ".log").withCString { target in
          temporary.withCString { temporaryPointer in
            guard unsafe symlink(target, temporaryPointer) == 0 else { return }
            let isReplaced = latestLogPath.withCString { latest in
              unsafe rename(temporaryPointer, latest) == 0
            }
            if !isReplaced { _ = unsafe unlink(temporaryPointer) }
          }
        }
      #endif
    }
  #endif
}
