import Foundation
import Testing

@testable import SwiftTUIGraph

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

@Suite("Wall clock text")
struct WallClockInstantTests {
  @Test("the text of an instant agrees with Foundation over two centuries")
  func textAgreesWithFoundation() {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    // A prime number of seconds apart, so each field takes many values.
    for seconds in stride(from: Int64(-1_000_000_000), through: 6_000_000_000, by: 7_368_787) {
      let expected = formatter.string(from: Date(timeIntervalSince1970: Double(seconds)))
      let instant = WallClockInstant(seconds: seconds)
      #expect(instant.timestamp == expected.dropLast() + ".000Z")
      #expect(
        instant.fileNameStamp
          == expected.replacingOccurrences(of: "-", with: "").replacingOccurrences(
            of: ":", with: "")
      )
    }
  }

  @Test(
    "leap days and the turn of a century",
    arguments: [
      (951_782_400, "2000-02-29T00:00:00.007Z"), (4_107_542_399, "2100-02-28T23:59:59.007Z"),
      (4_107_542_400, "2100-03-01T00:00:00.007Z"), (0, "1970-01-01T00:00:00.007Z"),
      (-1, "1969-12-31T23:59:59.007Z"),
    ] as [(Int64, String)])
  func calendarEdges(seconds: Int64, text: String) {
    #expect(WallClockInstant(seconds: seconds, milliseconds: 7).timestamp == text)
  }

  @Test("the current instant is the one that Foundation reads")
  func nowIsCurrent() {
    let before = Date().timeIntervalSince1970
    let now = WallClockInstant.now()
    let after = Date().timeIntervalSince1970
    let value = Double(now.seconds) + Double(now.milliseconds) / 1_000
    #expect(value >= before - 0.002 && value <= after + 0.002)
  }
}

#if canImport(Darwin) || canImport(Glibc)
  @Suite("The files of a run")
  struct RunFilesTests {
    /// 2026-12-11T19:36:42Z.
    private static let start = WallClockInstant(seconds: 1_797_017_802)

    private static func withBase(_ body: (String) throws -> Void) throws {
      let base = NSTemporaryDirectory() + "run-files-" + UUID().uuidString
      try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(atPath: base) }
      try body(base)
    }

    private static func mode(of path: String) throws -> mode_t {
      var info = stat()
      try #require(unsafe lstat(path, &info) == 0, "nothing at \(path)")
      return info.st_mode & 0o7777
    }

    @Test("a run is named by its binary, its start and its process")
    func names() {
      let files = RunFiles(
        baseDirectory: "/tmp/", binaryName: "gallery", start: Self.start, processID: 42)
      #expect(files.logPath == "/tmp/swifttui/gallery/20261211T193642Z-42.log")
      #expect(files.runDirectory == "/tmp/swifttui/gallery/20261211T193642Z-42")
      #expect(files.latestLogPath == "/tmp/swifttui/gallery/latest.log")
    }

    @Test(
      "a binary's name cannot leave its directory",
      arguments: [
        ("..", "unnamed"), ("", "unnamed"), ("a/b", "a_b"), ("my app", "my_app"), (".x", ".x"),
      ])
    func binaryNames(name: String, directory: String) {
      let files = RunFiles(
        baseDirectory: "/tmp", binaryName: name, start: Self.start, processID: 1)
      #expect(files.binaryDirectory == "/tmp/swifttui/" + directory)
    }

    @Test("the process has files, and naming them creates nothing")
    func processFiles() throws {
      let files = try #require(RunFiles.process)
      #expect(files.rootDirectory == "/tmp/swifttui")
      #expect(files.runName.hasSuffix("-\(getpid())"))
      try Self.withBase { base throws in
        _ = RunFiles(baseDirectory: base, binaryName: "app", start: Self.start, processID: 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: base).isEmpty)
      }
    }

    @Test("the log is private to its user, and no other user can write beside it")
    func modes() throws {
      let previous = umask(0)
      defer { _ = umask(previous) }
      try Self.withBase { base throws in
        let files = RunFiles(
          baseDirectory: base, binaryName: "app", start: Self.start, processID: 1)
        #expect(files.createLog())
        #expect(files.createRunDirectory())
        #expect(try Self.mode(of: files.rootDirectory) == 0o755)
        #expect(try Self.mode(of: files.binaryDirectory) == 0o755)
        #expect(try Self.mode(of: files.runDirectory) == 0o700)
        #expect(try Self.mode(of: files.logPath) == 0o600)
      }
    }

    @Test("latest.log points to the newest run, by a name that survives a move")
    func latestLink() throws {
      try Self.withBase { base throws in
        for processID in Int32(1)...2 {
          let files = RunFiles(
            baseDirectory: base, binaryName: "app", start: Self.start, processID: processID)
          #expect(files.createLog())
          #expect(
            try FileManager.default.destinationOfSymbolicLink(atPath: files.latestLogPath)
              == "20261211T193642Z-\(processID).log")
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: base + "/swifttui/app")
        #expect(
          Set(names) == ["20261211T193642Z-1.log", "20261211T193642Z-2.log", "latest.log"])
      }
    }

    @Test("a link that someone planted at the log's path is not followed")
    func plantedLink() throws {
      try Self.withBase { base throws in
        let files = RunFiles(
          baseDirectory: base, binaryName: "app", start: Self.start, processID: 1)
        let target = base + "/target"
        try Data("mine\n".utf8).write(to: URL(fileURLWithPath: target))
        try FileManager.default.createDirectory(
          atPath: files.binaryDirectory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
          atPath: files.logPath, withDestinationPath: target)
        #expect(!files.createLog())
        #expect(!DebugLogRouter.appendToPrivateFile("report\n", at: files.logPath))
        #expect(try String(contentsOfFile: target, encoding: .utf8) == "mine\n")
      }
    }

    @Test("an existing run directory must stay private to the user")
    func looseRunDirectory() throws {
      try Self.withBase { base throws in
        let files = RunFiles(
          baseDirectory: base, binaryName: "app", start: Self.start, processID: 1)
        try #require(files.createRunDirectory())
        #expect(files.createRunDirectory())
        try FileManager.default.setAttributes(
          [.posixPermissions: 0o750], ofItemAtPath: files.runDirectory)
        #expect(!files.createRunDirectory())
      }
    }

    @Test("a bundle log refuses a symbolic link")
    func linkedBundleFile() throws {
      try Self.withBase { base throws in
        let path = base + "/manifest.txt"
        let target = base + "/target"
        try Data("saved".utf8).write(to: URL(fileURLWithPath: target))
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
        #expect(!DebugLogRouter.appendToFile("extra", at: path))
        #expect(try String(contentsOfFile: target, encoding: .utf8) == "saved")
      }
    }

    @Test("a link in the place of a directory is refused")
    func plantedDirectory() throws {
      try Self.withBase { base throws in
        let files = RunFiles(
          baseDirectory: base, binaryName: "app", start: Self.start, processID: 1)
        try FileManager.default.createDirectory(
          atPath: base + "/elsewhere", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
          atPath: files.rootDirectory, withDestinationPath: base + "/elsewhere")
        #expect(!files.createLog())
        #expect(try FileManager.default.contentsOfDirectory(atPath: base + "/elsewhere").isEmpty)
      }
    }
  }
#endif
