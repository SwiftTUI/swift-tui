import SwiftTUICore
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@testable import SwiftTUIRuntime

/// What an argument that SwiftTUI cannot use does to the application: SwiftTUI
/// uses another value and reports it.
@MainActor
@Suite("Invalid arguments of an application")
struct InvalidArgumentTests {
  @Test("a tap count below 1 is a single tap", arguments: [0, -3])
  func tapCount(_ count: Int) throws {
    let taps = Taps()
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 4, height: 1), expecting: [.Argument.invalidValue]
    ) {
      Text("ab").gesture(TapGesture(count: count).onEnded { taps.total += 1 })
    }
    try tap(harness)
    #expect(taps.total == 1)
    expectIssue(.tapCount, detail: "\(count)", in: harness)
    #expect(harness.runtimeIssues.first?.identity != nil)
  }

  @Test("a spatial tap count below 1 is a single tap")
  func spatialTapCount() throws {
    let taps = Taps()
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 4, height: 1), expecting: [.Argument.invalidValue]
    ) {
      Text("ab").gesture(SpatialTapGesture(count: 0).onEnded { _ in taps.total += 1 })
    }
    try tap(harness)
    #expect(taps.total == 1)
    expectIssue(.tapCount, detail: "0", in: harness)
  }

  @Test("an animator without phases draws nothing", arguments: [false, true])
  func phases(hasTrigger: Bool) throws {
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 4, height: 2), expecting: [.Argument.invalidValue]
    ) {
      VStack(alignment: .leading, spacing: 0) {
        if hasTrigger {
          PhaseAnimator([Int](), trigger: 1) { _ in Text("cd") }
        } else {
          PhaseAnimator([Int]()) { _ in Text("cd") }
        }
        Text("ab")
      }
    }
    #expect(harness.frame.lines.first?.hasPrefix("ab") == true)
    #expect(harness.nextWake == nil)
    expectIssue(.phases, detail: nil, in: harness)
  }

  @Test("a timeline with an interval that is not above 0 stands still")
  func intervals() throws {
    let start = MonotonicInstant.zero
    for interval in [Duration.zero, .seconds(-1)] {
      let periodic = PeriodicTimelineSchedule(from: start, by: interval)
      let animation = AnimationTimelineSchedule(minimumInterval: interval)
      for mode in [TimelineScheduleMode.normal, .lowFrequency] {
        #expect(Array(periodic.entries(from: start, mode: mode).prefix(3)) == [start])
        #expect(Array(animation.entries(from: start, mode: mode).prefix(3)) == [start])
      }
    }
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 4, height: 2), expecting: [.Argument.invalidValue]
    ) {
      VStack(alignment: .leading, spacing: 0) {
        TimelineView(.periodic(by: .zero)) { _ in Text("ab") }
        TimelineView(.animation(minimumInterval: .zero)) { _ in Text("cd") }
      }
    }
    #expect(harness.frame.lines.map { $0.prefix(2) } == ["ab", "cd"])
    // One line stands for both, because the same view made them.
    expectIssue(.timelineInterval, detail: "0.0 seconds", in: harness)
    #expect(harness.nextWake == nil)
  }

  @Test("a panel that is made outside a body shows its content")
  func panelOutsideBody() throws {
    let mailbox = RuntimeIssueMailbox.Contents()
    let panel = RuntimeIssueMailbox.$substitute.withValue(mailbox) { Text("ab").panel() }
    let issues = mailbox.drain()
    #expect(issues.map(\.typedCode) == [.Panel.missingAuthoringScope])
    #expect(issues.map(\.origin) == [.app])
    let harness = try RunLoopTestHarness(size: CellSize(width: 4, height: 1)) { panel }
    #expect(harness.frame.lines.first?.hasPrefix("ab") == true)
  }

  private func tap<Content: View>(_ harness: RunLoopTestHarness<Content>) throws {
    let location = Point(CellPoint(x: 0, y: 0))
    try harness.send(MouseEvent(kind: .down(.primary), location: location))
    try harness.send(MouseEvent(kind: .up(.primary), location: location))
  }

  private func expectIssue<Content: View>(
    _ argument: InvalidArgument, detail: String?, in harness: RunLoopTestHarness<Content>
  ) {
    let issues = harness.runtimeIssues
    #expect(issues.map(\.typedCode) == [.Argument.invalidValue])
    #expect(issues.map(\.reason) == [.init(argument)])
    #expect(issues.map(\.detail) == [detail])
  }
}

@MainActor
private final class Taps {
  var total = 0
}
