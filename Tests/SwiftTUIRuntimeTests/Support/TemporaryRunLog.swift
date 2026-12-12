import Foundation

@testable import SwiftTUIRuntime

/// A run log in a directory of its own. A test that binds ``log`` as
/// `RunLog.substitute` leaves nothing in `/tmp`, and reads its reports back.
struct TemporaryRunLog {
  let log: RunLog
  private let base = NSTemporaryDirectory() + "temporary-run-log-" + UUID().uuidString

  /// - Parameter standardError: The descriptor that stands in for standard
  ///   error. By default there is none.
  init(standardError: Int32 = -1) throws {
    try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
    log = RunLog(
      files: RunFiles(
        baseDirectory: base, binaryName: "app", start: WallClockInstant(seconds: 0), processID: 7),
      standardError: standardError)
  }

  /// What the log holds, or `nil` when the run wrote no file.
  var text: String? {
    log.path.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
  }

  func remove() {
    try? FileManager.default.removeItem(atPath: base)
  }
}
