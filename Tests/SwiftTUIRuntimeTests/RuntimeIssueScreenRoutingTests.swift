import Foundation
import Testing

@testable import SwiftTUIRuntime

/// Who owns the screen, and that an issue stays off it. Concrete PTY, alias,
/// pipe, bundle and failure paths are covered in DebugDestinationTests and
/// RunLogTests.
@MainActor
@Suite("Runtime issue screen-aware routing", .serialized)
struct RuntimeIssueScreenRoutingTests {
  private func resetProcessState() {
    while DiagnosticScreenOwnership.isScreenOwned {
      DiagnosticScreenOwnership.release()
    }
    DebugLogRouter.resetInstalledDefaultDirectoryForTesting()
  }

  private func makeIssue(code: String) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning,
      code: code, origin: .app,
      message: "screen-routing test issue"
    )
  }

  @Test("ownership latch counts nested sessions and clamps at zero")
  func ownershipLatchCountsAndClamps() {
    resetProcessState()
    defer { resetProcessState() }

    #expect(!DiagnosticScreenOwnership.isScreenOwned)

    DiagnosticScreenOwnership.acquire()
    DiagnosticScreenOwnership.acquire()
    #expect(DiagnosticScreenOwnership.isScreenOwned)

    DiagnosticScreenOwnership.release()
    #expect(DiagnosticScreenOwnership.isScreenOwned)

    DiagnosticScreenOwnership.release()
    #expect(!DiagnosticScreenOwnership.isScreenOwned)

    // An unbalanced release must not push the count negative and swallow the
    // next session's acquire.
    DiagnosticScreenOwnership.release()
    DiagnosticScreenOwnership.acquire()
    #expect(DiagnosticScreenOwnership.isScreenOwned)
  }

  @Test("issues go to the run log while the screen is owned, and not into a debug bundle")
  func ownedScreenWritesIssuesToTheRunLog() throws {
    resetProcessState()
    let bundle = NSTemporaryDirectory() + "swifttui-screen-routing-" + UUID().uuidString
    let temporary = try TemporaryRunLog()
    defer {
      temporary.remove()
      try? FileManager.default.removeItem(atPath: bundle)
      resetProcessState()
    }

    DebugLogRouter.installDefaultDebugDirectory(bundle)
    DiagnosticScreenOwnership.acquire()
    RunLog.$substitute.withValue(temporary.log) {
      RuntimeIssueSink.runLog.report(makeIssue(code: "test.ownedIssue"))
      RuntimeIssueSink.runLog.report(makeIssue(code: "test.ownedIssue.second"))
    }
    DiagnosticScreenOwnership.release()

    let lines = try #require(temporary.text).split(separator: "\n")
    #expect(lines.count == 2)
    #expect(lines.first?.contains("[test.ownedIssue] ") == true)
    #expect(lines.last?.contains("[test.ownedIssue.second] ") == true)
    #expect(!FileManager.default.fileExists(atPath: bundle + "/runtime-issues.log"))
  }
}
