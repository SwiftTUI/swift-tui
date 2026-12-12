import SwiftTUICore
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@testable import SwiftTUIRuntime

/// An issue that the rasterizer raises belongs to the frame that it draws. The
/// frame takes the issues of the mailbox before it draws, so a second look is
/// what brings these into the frame.
@MainActor
@Suite("Issues that the rasterizer raises")
struct RasterIssueReportingTests {
  private nonisolated static let code: RuntimeIssue.Code = "test.raster"

  private var picture: some View {
    Canvas { _ in
      RuntimeIssueMailbox.record(
        RuntimeIssue(severity: .warning, code: Self.code, origin: .app, message: "raster"))
    }
    .frame(width: 2, height: 1)
  }

  @Test("the first frame reports them")
  func firstFrame() throws {
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 4, height: 1), expecting: [Self.code]
    ) { picture }
    #expect(harness.frameCount == 1)
    #expect(harness.runtimeIssues.map(\.typedCode) == [Self.code])
  }

  @Test("a frame that a worker draws reports them, to the mailbox of its task")
  func worker() async {
    let mailbox = RuntimeIssueMailbox.Contents()
    let frame = await RuntimeIssueMailbox.$substitute.withValue(mailbox) {
      await DefaultRenderer().renderAsync(picture, proposal: .init(width: 4, height: 1))
    }
    #expect(frame.diagnostics.runtime.issues.map(\.typedCode) == [Self.code])
    #expect(mailbox.pending.isEmpty)
  }
}
