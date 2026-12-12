import SwiftTUICore
import Synchronization

/// The log of one run of the process: a file that each runtime issue is
/// appended to, as it arrives.
///
/// The log belongs to the process and not to a session, so a part of the
/// framework that runs before any scene exists can report to it. It can be
/// written from any thread. ``RunFiles`` names the file.
///
/// - The file is created at the first report, so a clean run leaves nothing.
///   `--debug` creates it at launch, with a header.
/// - Standard error receives each report too, unless it is a terminal that an
///   application of this process draws on, or drew on.
/// - WASI has no files at a path. There the log is standard error alone.
package final class RunLog: Sendable {
  private enum File {
    case notCreated
    case open
    /// The file could not be created or written. Standard error still gets
    /// the reports, and the closing line says what happened.
    case failed
  }

  private struct State {
    var file = File.notCreated
    var isDebugRun = false
    /// How many distinct issues application code raised.
    var appIssueCount = 0
    /// The issues that were reported with no scene to count their repeats.
    var tally = RuntimeIssueTally()
  }

  /// The files of the run, or `nil` on WASI.
  package let files: RunFiles?
  private let standardError: Int32
  private let state = Mutex(State())

  package init(files: RunFiles?, standardError: Int32 = 2) {
    self.files = files
    self.standardError = standardError
  }

  private static let process = RunLog(files: RunFiles.process)

  /// A log that stands in for the process's own in the current task. A test
  /// binds it to keep its reports out of `/tmp` and to read them back.
  @TaskLocal package static var substitute: RunLog?

  package static var current: RunLog { substitute ?? process }

  /// The path of the file, or `nil` on WASI. Nothing is there until the first
  /// report.
  package var path: String? { files?.logPath }

  /// Whether the application is a debug build. SwiftPM and Xcode build this
  /// package with the configuration of the application that uses it.
  package static var isDebugBuild: Bool {
    #if DEBUG
      true
    #else
      false
    #endif
  }

  // MARK: Reports

  package func report(_ issue: RuntimeIssue) {
    if issue.origin == .app {
      state.withLock { $0.appIssueCount += 1 }
    }
    write(issue.description)
  }

  /// Reports an issue that no scene is there to take, such as one of a
  /// listener that runs before any scene exists. The first issue with a given
  /// code and reason is written; a later one only adds to a count.
  package func reportWithoutScene(_ issue: RuntimeIssue) {
    if state.withLock({ $0.tally.record(issue) }) {
      report(issue)
    }
  }

  /// Writes how often the issues of a finished session occurred again.
  package func reportRepeats(_ entries: [RuntimeIssueTally.Entry]) {
    for entry in entries where entry.repeatCount > 0 {
      let issue = entry.issue
      var text = "SwiftTUI runtime repeat [\(issue.code)]"
      if let identity = issue.identity {
        text += " at \(identity.path.isEmpty ? "$root" : identity.path)"
      }
      if let viewType = issue.viewType { text += " in \(viewType)" }
      if let reason = issue.reason { text += " (\(reason))" }
      write(text + " occurred \(entry.repeatCount) more time\(entry.repeatCount == 1 ? "" : "s")")
    }
  }

  // MARK: The debug header

  /// Creates the file at launch, with `lines` as its header. Only the first
  /// call of a run writes one.
  package func beginDebugRun(header lines: @autoclosure () -> [String]) {
    let isFirst = state.withLock { state in
      defer { state.isDebugRun = true }
      return !state.isDebugRun
    }
    guard isFirst else { return }
    for line in lines() { write(line, copiesToStandardError: false) }
  }

  /// Adds to the header of a debug run what the launch found out later. Writes
  /// nothing in any other run: the fact is not an issue.
  package func noteForDebugRun(_ line: @autoclosure () -> String) {
    guard state.withLock({ $0.isDebugRun }) else { return }
    write(line(), copiesToStandardError: false)
  }

  // MARK: The end of a run

  /// Ends a run in a terminal, once the terminal shows the shell again. Writes
  /// the issues that arrived after the last session, and the repeat counts that
  /// no session wrote. A debug build then writes
  /// ``closingLine`` to standard error. A release build writes nothing.
  package func finishRun() {
    for issue in RuntimeIssueMailbox.drain() { reportWithoutScene(issue) }
    reportRepeats(state.withLock { $0.tally.takeRepeated() })
    if Self.isDebugBuild, let closingLine {
      _ = DebugLogRouter.writeDiagnostic(closingLine, to: standardError)
    }
  }

  /// What a debug build tells its developer at the end, or `nil` when
  /// application code raised no issue. Issues of any other origin are left
  /// out, so that a developer's own mistakes are not buried under a
  /// terminal's quirks.
  package var closingLine: String? {
    let (count, file) = state.withLock { ($0.appIssueCount, $0.file) }
    guard count > 0 else { return nil }
    let issues = "SwiftTUI: application code raised \(count) runtime issue\(count == 1 ? "" : "s")."
    switch (file, path) {
    case (.open, .some(let path)): return issues + " See \(path)\n"
    case (_, .some(let path)): return issues + " The log \(path) could not be written.\n"
    case (_, nil): return issues + "\n"
    }
  }

  // MARK: Writing

  private func write(_ text: String, copiesToStandardError: Bool = true) {
    let line = WallClockInstant.now().timestamp + " " + RuntimeIssue.singleLine(text) + "\n"
    if let files {
      // The lock covers the write, so two threads cannot both create the file.
      state.withLock { state in
        if state.file == .notCreated {
          state.file = files.createLog() ? .open : .failed
        }
        if state.file == .open, !DebugLogRouter.appendToPrivateFile(line, at: files.logPath) {
          state.file = .failed
        }
      }
      guard copiesToStandardError else { return }
    }
    if DiagnosticScreenOwnership.allowsReport(to: standardError) {
      _ = DebugLogRouter.writeDiagnostic(line, to: standardError, isWholeOrNothing: false)
    }
  }
}

extension RuntimeIssueSink {
  /// Reports to the log of this run of the process, the default destination of
  /// every session.
  ///
  /// The log is the file `/tmp/swifttui/<binary>/<date>-<process ID>.log`, in
  /// the temporary directory on Windows and on Android. The link `latest.log`
  /// beside it points to the newest run:
  ///
  /// ```sh
  /// tail -F /tmp/swifttui/<binary>/latest.log
  /// ```
  ///
  /// The file is created at the first report. Only its user can read it.
  ///
  /// Standard error receives each report too when it is a file, a pipe or
  /// another terminal. A report never goes to a terminal that the application
  /// draws on. On WASI, which has no files at a path, the destination is
  /// standard error alone.
  public static var runLog: RuntimeIssueSink {
    RuntimeIssueSink { issue in
      RunLog.current.report(issue)
    } repeats: { entries in
      RunLog.current.reportRepeats(entries)
    }
  }
}
