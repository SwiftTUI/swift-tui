import SwiftTUICore
import SwiftTUIViews
import Testing

/// What an argument that SwiftTUI cannot use does to the application.
@MainActor
@Suite("Invalid arguments of an application")
struct InvalidArgumentTests {
  enum BadArgument: String, CaseIterable, Codable, Sendable {
    case color, convertedColor, meshGrid, meshColors, meshPoint
    case emptyPattern, emptyRow, unevenPattern, widePattern, nestedTile
    case tapCount, spatialTapCount, phases, triggeredPhases
    case periodicInterval, animationInterval
    case panelOutsideBody

    @MainActor
    func use() {
      switch self {
      case .color: _ = Color(red: .nan, green: 0, blue: 0)
      case .convertedColor:
        var color = Color.white
        color.red = .nan
        _ = color.oklab()
      case .meshGrid: _ = MeshGradient(width: 1, height: 2, points: [], colors: [])
      case .meshColors: _ = MeshGradient(width: 2, height: 2, points: [], colors: [.red])
      case .meshPoint:
        _ = MeshGradient(
          width: 2, height: 2,
          points: [[.nan, 0], [1, 0], [0, 1], [1, 1]],
          colors: [.red, .red, .red, .red])
      case .emptyPattern: _ = TileStyle.Pattern(rows: [])
      case .emptyRow: _ = TileStyle.Pattern(rows: [""])
      case .unevenPattern: _ = TileStyle.Pattern(rows: ["ab", "c"])
      case .widePattern: _ = TileStyle.Pattern(rows: ["\u{754C}"])
      case .nestedTile:
        let tile = TileStyle(TileStyle.Pattern(rows: ["."]), foreground: Color.red)
        _ = TileStyle.Paint(tile)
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
