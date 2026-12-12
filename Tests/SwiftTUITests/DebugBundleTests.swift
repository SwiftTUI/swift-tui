import Foundation
import Testing

@_spi(Launch) @_spi(Testing) @testable import SwiftTUIRuntime

/// Units for the `--debug` / `SWIFTTUI_DEBUG_DIR` session bundle: one
/// directory that collects every armed diagnostic under a fixed name plus a
/// `manifest.txt`. These pin the arming rules (debug off ⇒ inert) and the
/// manifest written into the bundle.
@MainActor
@Suite("Debug bundle", .serialized)
struct DebugBundleTests {
  private func resetProcessState() {
    DebugBundle.resetForTesting()
    DebugLogRouter.resetInstalledDefaultDirectoryForTesting()
  }

  @Test("debug off with no explicit directory prepares nothing")
  func debugOffPreparesNothing() throws {
    resetProcessState()
    let temporary = try TemporaryRunLog()
    defer {
      temporary.remove()
      resetProcessState()
    }

    RunLog.$substitute.withValue(temporary.log) {
      DebugBundle.prepareIfNeeded(configuration: .default)
    }

    #expect(DebugBundle.preparedDirectory == nil)
    #expect(temporary.text == nil)
  }

  @Test("debug on installs a default bundle with a manifest")
  func debugOnInstallsDefaultBundle() throws {
    resetProcessState()
    let temporary = try TemporaryRunLog()
    defer {
      temporary.remove()
      resetProcessState()
    }
    func prepare() {
      RunLog.$substitute.withValue(temporary.log) {
        DebugBundle.prepareIfNeeded(configuration: RuntimeConfiguration(debug: true))
      }
    }

    prepare()

    // The bundle is beside the run log, and each names the same run.
    let directory = try #require(DebugBundle.preparedDirectory)
    let logPath = try #require(temporary.log.path)
    #expect(directory + ".log" == logPath)
    let header = try #require(temporary.text)
    #expect(header.contains("SwiftTUI \(FrameworkVersion.current) debug run\n"))
    #expect(header.contains("configuration: ") && header.contains("debug=true"))
    #expect(
      DebugLogRouter.traceFilePath(fileName: "frame-diagnostics.tsv")
        == directory + "/frame-diagnostics.tsv")

    let manifest = try String(contentsOfFile: directory + "/manifest.txt", encoding: .utf8)
    #expect(manifest.hasPrefix("SwiftTUI debug bundle manifest\n"))
    #expect(manifest.contains("configuration: ") && manifest.contains("debug=true"))
    #expect(manifest.contains("gates: SWIFTTUI_SOUNDNESS_PROBE="))
    #expect(manifest.contains("trace-selection: "))
    #expect(manifest.contains("armed: memo-emission="))
    #expect(manifest.contains("run-log: \(logPath)\n"))

    // Idempotent: a second prepare neither reinstalls nor rewrites.
    prepare()
    #expect(DebugBundle.preparedDirectory == directory)
    let unchanged = try String(contentsOfFile: directory + "/manifest.txt", encoding: .utf8)
    #expect(unchanged == manifest)
    #expect(temporary.text == header)
  }

  @Test("the version in the header is the newest release of the changelog")
  func frameworkVersionIsCurrent() throws {
    let changelog = try String(
      contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../CHANGELOG.md").standardizedFileURL, encoding: .utf8)
    let newest = changelog.firstMatch(of: /\n## \[(\d+\.\d+\.\d+)\]/)?.output.1
    #expect(newest.map(String.init) == FrameworkVersion.current)
  }
}
