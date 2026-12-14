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
/// `/tmp` is the temporary directory on Windows and on Android. Only its user
/// can read a file of the run or open the run's directory.
///
/// Scene discovery keeps its sockets in the first two directories, and refuses
/// to offer the companion's address from a directory that another user can
/// write to. So only the user who creates them can write to them. For any
/// other user of the machine, the log cannot be written.
///
/// Naming a run creates nothing. The first write does.
package struct RunFiles: Sendable, Equatable {
  /// `<base>/swifttui`, which holds a directory for each binary.
  package let rootDirectory: String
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
    rootDirectory = base + "/swifttui"
    binaryDirectory = rootDirectory + "/" + Self.fileName(for: binaryName)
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
      return createBinaryDirectory() && Self.createDirectory(runDirectory, mode: 0o700)
    #endif
  }

  private func createBinaryDirectory() -> Bool {
    #if canImport(WASILibc)
      return false
    #else
      return Self.createDirectory(rootDirectory, mode: 0o755)
        && Self.createDirectory(binaryDirectory, mode: 0o755)
    #endif
  }

  #if !canImport(WASILibc)
    /// On POSIX, check every existing component below the temporary directory.
    /// Another user must not be able to replace a child. The run directory
    /// also excludes other users from reading or entering it.
    private static func createDirectory(_ path: String, mode: UInt16) -> Bool {
      #if canImport(ucrt)
        return path.withCString { pathPointer in
          unsafe _mkdir(pathPointer) == 0 || errno == EEXIST
        }
      #else
        return path.withCString { pathPointer in
          if unsafe mkdir(pathPointer, mode_t(mode)) == 0 { return true }
          guard errno == EEXIST else { return false }
          var info = stat()
          return unsafe lstat(pathPointer, &info) == 0
            && (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
            && info.st_uid == geteuid()
            && info.st_mode & (mode == 0o700 ? 0o077 : 0o022) == 0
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
