import Foundation
import Testing

@testable import SwiftTUIGraph

#if canImport(ucrt)
  import CRT
#endif

/// Direct units for the central debug router (F123 lineage): `DebugLogRouter`
/// is the repo's WASI/POSIX model file and the durable-artifact path every
/// trace subsystem (`[REUSE-TRACE]`, `[MEMO-TRACE]`, `[SOUNDNESS]`, the frame
/// trace, the frame diagnostics table) rides — a silent break here costs future
/// debugging sessions.
@MainActor
@Suite("Debug log router")
struct DebugLogRouterTests {
  @Test("emitting to a file path creates the file and appends across emits")
  func fileSinkCreatesAndAppends() throws {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("trace-sink-\(UUID().uuidString).log").path
    defer { try? FileManager.default.removeItem(atPath: path) }

    DebugLogRouter.emit("first line\n", toFileAt: path)
    DebugLogRouter.emit("second line\n", toFileAt: path)

    let content = try String(contentsOfFile: path, encoding: .utf8)
    #expect(content == "first line\nsecond line\n")
  }

  @Test("an absent diagnostic descriptor is never queried or written")
  func absentDescriptor() {
    #expect(!DiagnosticScreenOwnership.allowsReport(to: -1))
    #expect(!DebugLogRouter.writeDiagnostic("no destination", to: -1))
  }

  @Test("output without a writable file goes to standard error")
  func standardErrorIsTheFallback() throws {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("router-fallback-\(UUID().uuidString).log").path
    try "".write(toFile: path, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }
    #if canImport(ucrt)
      // FileHandle cannot lend its Windows handle as a CRT descriptor.
      var descriptor: CInt = -1
      let result = path.withCString(encodedAs: UTF16.self) {
        unsafe _wsopen_s(&descriptor, $0, _O_WRONLY | _O_BINARY, _SH_DENYNO, 0)
      }
      try #require(result == 0)
      defer { _ = _close(descriptor) }
    #else
      let standardError = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
      defer { try? standardError.close() }
      let descriptor = standardError.fileDescriptor
    #endif

    for unwritable in [nil, "", "/nonexistent-root-dir-\(UUID().uuidString)/trace.log"] {
      #expect(
        DebugLogRouter.emit(
          "fallback\n", toFileAt: unwritable,
          standardErrorDescriptor: descriptor))
    }
    #expect(
      try String(contentsOfFile: path, encoding: .utf8) == "fallback\nfallback\nfallback\n")
  }

  @Test("an explicit per-stream override always wins over the bundle directory")
  func overrideWinsOverBundle() {
    #expect(
      DebugLogRouter.resolvedFilePath(override: "/tmp/explicit.log", bundleFileName: "memo.log")
        == "/tmp/explicit.log"
    )
  }

  @Test("without an override or bundle directory, resolution is nil")
  func noBundleResolvesToNil() {
    DebugLogRouter.resetInstalledDefaultDirectoryForTesting()
    #expect(DebugLogRouter.resolvedFilePath(override: nil, bundleFileName: "memo.log") == nil)
    #expect(DebugLogRouter.resolvedFilePath(override: "", bundleFileName: "memo.log") == nil)
  }

  @Test("a trace with no file named writes beside the run log, else where it is told to")
  func tracesWriteIntoTheRunDirectory() throws {
    DebugLogRouter.resetInstalledDefaultDirectoryForTesting()
    let files = try #require(RunFiles.process)
    let name = "router-\(UUID().uuidString).log"
    let expected = files.runDirectory + "/" + name
    defer { try? FileManager.default.removeItem(atPath: expected) }

    #expect(DebugLogRouter.traceFilePath(fileName: name) == expected)
    #expect(DebugLogRouter.traceFilePath(override: "", fileName: name) == expected)
    #expect(
      DebugLogRouter.traceFilePath(override: "/tmp/named.log", fileName: name) == "/tmp/named.log")
    DebugLogRouter.emitTrace("a line\n", fileName: name)
    #expect(try String(contentsOfFile: expected, encoding: .utf8) == "a line\n")

    let bundle = FileManager.default.temporaryDirectory
      .appendingPathComponent("router-bundle-\(UUID().uuidString)").path
    defer {
      DebugLogRouter.resetInstalledDefaultDirectoryForTesting()
      try? FileManager.default.removeItem(atPath: bundle)
    }
    DebugLogRouter.installDefaultDebugDirectory(bundle)
    #expect(DebugLogRouter.traceFilePath(fileName: name) == bundle + "/" + name)
  }

  @Test("an installed default directory routes bundle files and is created on demand")
  func installedDefaultRoutesAndCreates() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("swifttui-router-\(UUID().uuidString)/nested").path
    defer {
      DebugLogRouter.resetInstalledDefaultDirectoryForTesting()
      try? FileManager.default.removeItem(atPath: directory)
    }

    DebugLogRouter.installDefaultDebugDirectory(directory + "/")
    let resolved = DebugLogRouter.resolvedFilePath(override: nil, bundleFileName: "memo.log")

    #expect(resolved == directory + "/memo.log")
    // The write-probe doubles as the directory-creation assertion: the append
    // can only land if the nested directory now exists.
    DebugLogRouter.emit("bundle probe\n", toFileAt: resolved)
    let content = try String(contentsOfFile: directory + "/memo.log", encoding: .utf8)
    #expect(content == "bundle probe\n")

    // A second install is a no-op: the first default wins for the session.
    DebugLogRouter.installDefaultDebugDirectory("/tmp/other-\(UUID().uuidString)")
    #expect(DebugLogRouter.activeDebugDirectory() == directory)
  }
}

@Suite("Debug trace selection")
struct DebugTraceSelectionTests {
  @Test("parses names and per-trace samples")
  func parsesNamesAndSamples() {
    let selection = DebugTraceSelection.parse("memo@256, reuse,frames")
    #expect(selection.isArmed(.memo))
    #expect(selection.entry(named: .memo)?.sampleEveryNFrames == 256)
    #expect(selection.isArmed(.reuse))
    #expect(selection.entry(named: .reuse)?.sampleEveryNFrames == nil)
    #expect(selection.isArmed(.frames))
    #expect(!selection.isArmed(.inval))
  }

  @Test("unset or empty input is an empty selection")
  func unsetIsEmpty() {
    #expect(DebugTraceSelection.parse(nil) == DebugTraceSelection())
    #expect(DebugTraceSelection.parse("") == DebugTraceSelection())
    #expect(DebugTraceSelection.parse("   ") == DebugTraceSelection())
  }

  @Test("the two frame traces are separate values")
  func frameTracesAreSeparate() {
    #expect(DebugTraceSelection.parse("frames").entries.map(\.name) == [.frames])
    #expect(
      DebugTraceSelection.parse("frame-diagnostics").entries.map(\.name) == [.frameDiagnostics])
  }

  @Test("input that no trace understands is kept for the report")
  func unrecognizedInputIsKept() {
    #expect(DebugTraceSelection.parse("memo@, reuse").unrecognized == ["memo@, reuse"])
    #expect(
      DebugTraceSelection.parse("hologram,reuse,Smell").unrecognized == ["hologram", "smell"])
    #expect(DebugTraceSelection.parse("memo@8,reuse").unrecognized.isEmpty)
  }

  @Test("a trace's own file arms it, and its own switch decides when it is set")
  func fileVariableArmsItsTrace() {
    func isArmed(_ environment: [String: String], selection: String? = nil) -> Bool {
      DebugTraceSelection.parse(selection).isArmed(
        .reuse, switch: .reuseTrace, file: .reuseTraceFile, environmentValue: { environment[$0] })
    }
    let file = ["SWIFTTUI_REUSE_TRACE_FILE": "/tmp/reuse.log"]
    #expect(!isArmed([:]))
    #expect(!isArmed(["SWIFTTUI_REUSE_TRACE_FILE": ""]))
    #expect(isArmed(file))
    #expect(isArmed([:], selection: "reuse"))
    #expect(isArmed(["SWIFTTUI_REUSE_TRACE": "1"]))
    #expect(!isArmed(file.merging(["SWIFTTUI_REUSE_TRACE": "0"]) { $1 }, selection: "reuse"))
    #expect(isArmed(file.merging(["SWIFTTUI_REUSE_TRACE": "perhaps"]) { $1 }))
    #expect(
      DebugTraceSelection().isArmed(
        .cutoff, file: .measureCutoffTraceFile,
        environmentValue: { ["SWIFTTUI_MEASURE_CUTOFF_TRACE_FILE": "/tmp/cutoff.log"][$0] }))
  }

  @Test("malformed input fails closed to an empty selection")
  func malformedFailsClosed() {
    #expect(DebugTraceSelection.parse("memo@").entries.isEmpty)
    #expect(DebugTraceSelection.parse("memo@0").entries.isEmpty)
    #expect(DebugTraceSelection.parse("memo@abc").entries.isEmpty)
    #expect(DebugTraceSelection.parse("memo@1@2").entries.isEmpty)
    #expect(DebugTraceSelection.parse("memo,,reuse").entries.isEmpty)
  }

  @Test("unknown names are ignored, not fatal")
  func unknownNamesIgnored() {
    let selection = DebugTraceSelection.parse("hologram,reuse")
    #expect(selection.entries.map(\.name) == [.reuse])
  }

  @Test("names are case-normalized")
  func caseNormalized() {
    #expect(DebugTraceSelection.parse("MEMO@8").entry(named: .memo)?.sampleEveryNFrames == 8)
  }
}
