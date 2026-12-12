import SwiftTUICore
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

/// What an argument that SwiftTUI cannot use does to the application.
@MainActor
@Suite("Invalid arguments of an application")
struct InvalidArgumentTests {
  enum BadArgument: String, CaseIterable, Codable, Sendable {
    case tapCount, spatialTapCount, phases, triggeredPhases
    case periodicInterval, animationInterval
    case panelOutsideBody

    @MainActor
    func use() {
      switch self {
      case .tapCount: _ = TapGesture(count: 0)
      case .spatialTapCount: _ = SpatialTapGesture(count: 0)
      case .phases: _ = PhaseAnimator([Int]()) { _ in Text("ab") }
      case .triggeredPhases: _ = PhaseAnimator([Int](), trigger: 1) { _ in Text("ab") }
      case .periodicInterval: _ = PeriodicTimelineSchedule(from: .zero, by: .zero)
      case .animationInterval: _ = AnimationTimelineSchedule(minimumInterval: .zero)
      case .panelOutsideBody: _ = Text("ab").panel()
      }
    }
  }

  @Test("an argument that cannot be used ends the process", arguments: BadArgument.allCases)
  func traps(_ argument: BadArgument) async {
    await #expect(processExitsWith: .failure) { [argument] in
      await MainActor.run { argument.use() }
    }
  }
}
