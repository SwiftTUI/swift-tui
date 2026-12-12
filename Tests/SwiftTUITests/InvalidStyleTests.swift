import Foundation
import SwiftTUICore
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@_spi(Host) @testable import SwiftTUIRuntime

/// A colour, a gradient, a mesh and a tile take any value. The rasterizer
/// repairs one that cannot be used where it draws it, and reports it there.
@MainActor
@Suite("Style values that cannot be used")
struct InvalidStyleTests {
  nonisolated private static let broken = Color(red: .nan, green: 1, blue: 0.5)
  nonisolated private static let repaired = Color(red: 0, green: 1, blue: 0.5)

  enum Argument: String, CaseIterable, Sendable {
    case color, changedColor, gradientColor, meshColor, tileColor
    case emptyGradient, meshGrid, meshColors, meshPoint
    case emptyPattern, emptyRow, unevenPattern, widePattern, nestedTile

    var style: AnyShapeStyle {
      switch self {
      case .color: AnyShapeStyle(broken)
      case .changedColor:
        AnyShapeStyle(
          {
            var color = repaired
            color.red = .infinity
            return color
          }())
      case .gradientColor: gradient([broken, broken])
      case .meshColor: mesh(colors: [broken, broken, broken, broken])
      case .tileColor: tile(["."], foreground: Color.white, background: broken)
      case .emptyGradient: gradient([])
      case .meshGrid: AnyShapeStyle(MeshGradient(width: 1, height: 2, points: [], colors: []))
      case .meshColors: mesh(colors: [.red])
      case .meshPoint: mesh(points: [[.nan, 0], [1, 0], [0, 1], [1, 1]])
      case .emptyPattern: tile([])
      case .emptyRow: tile([""])
      case .unevenPattern: tile(["ab", "c"])
      case .widePattern: tile(["\u{754C}"])
      case .nestedTile:
        AnyShapeStyle(
          TileStyle(
            TileStyle.Pattern(rows: ["."]),
            foreground: TileStyle(TileStyle.Pattern(rows: ["."]), foreground: Color.red)))
      }
    }

    var reason: InvalidArgument {
      switch self {
      case .color, .changedColor, .gradientColor, .meshColor, .tileColor: .colorChannel
      case .emptyGradient: .gradientStops
      case .meshGrid, .meshColors, .meshPoint: .meshGradient
      case .emptyPattern, .emptyRow, .unevenPattern, .widePattern: .tilePattern
      case .nestedTile: .tilePaint
      }
    }

    private func gradient(_ colors: [Color]) -> AnyShapeStyle {
      AnyShapeStyle(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
    }

    private func mesh(
      points: [SIMD2<Float>] = [[0, 0], [1, 0], [0, 1], [1, 1]],
      colors: [Color] = [.red, .red, .red, .red]
    ) -> AnyShapeStyle {
      AnyShapeStyle(MeshGradient(width: 2, height: 2, points: points, colors: colors))
    }

    private func tile(
      _ rows: [String], foreground: Color = .red, background: Color? = nil
    ) -> AnyShapeStyle {
      let pattern = TileStyle.Pattern(rows: rows)
      return AnyShapeStyle(
        background.map { TileStyle(pattern, foreground: foreground, background: $0) }
          ?? TileStyle(pattern, foreground: foreground))
    }
  }

  @Test("a style is repaired where it is drawn, and reported", arguments: Argument.allCases)
  func styles(_ argument: Argument) throws {
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 4, height: 2), expecting: [.Argument.invalidValue]
    ) {
      Rectangle().fill(argument.style)
    }
    #expect(harness.frameCount == 1)
    let issues = harness.runtimeIssues
    #expect(issues.map(\.typedCode) == [.Argument.invalidValue])
    #expect(issues.map(\.reason) == [.init(argument.reason)])
    let drawn = Set(colors(of: harness.frame))
    if argument.reason == .colorChannel {
      #expect(drawn.allSatisfy { $0.hasFiniteChannels }, "\(drawn)")
      #expect(
        drawn.contains { nearlyEqual($0, Self.repaired) }, "\(drawn)")
    } else {
      #expect(drawn.isEmpty, "an unusable style draws nothing")
    }
  }

  enum Place: String, CaseIterable, Sendable {
    case text, mixture, background, border, figure, canvas
  }

  @Test("each place that draws a color repairs it", arguments: Place.allCases)
  func places(_ place: Place) throws {
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 12, height: 8), expecting: [.Argument.invalidValue]
    ) {
      switch place {
      case .text: Text("ab").foregroundStyle(Self.broken)
      case .mixture: Text("ab").foregroundStyle(Self.broken.mixed(with: .white, amount: 0.5))
      case .background: Text("ab").background(Self.broken)
      case .border: Text("ab").padding(1).border(Self.broken)
      case .figure: TextFigure("a").foregroundStyle(Self.broken)
      case .canvas:
        Canvas { context in
          context.foreground = Self.broken
          context.fillRect(Rect(origin: .zero, size: Size(width: 4, height: 2)))
        }
        .frame(width: 4, height: 2)
      }
    }
    #expect(harness.runtimeIssues.map(\.reason) == [.init(InvalidArgument.colorChannel)])
    let drawn = Set(colors(of: harness.frame))
    #expect(drawn.allSatisfy { $0.hasFiniteChannels }, "\(drawn)")
    // A mixture is computed in a space where each channel depends on the others.
    let expected = place == .mixture ? Color(red: 0, green: 0, blue: 0) : Self.repaired
    #expect(drawn.contains { nearlyEqual($0, expected) }, "\(drawn)")
  }

  @Test("a style that refers to itself has no color, and is reported")
  func nesting() throws {
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 4, height: 1), expecting: [.Argument.invalidValue]
    ) {
      VStack { Text("ab") }.foregroundStyle(.tint).tint(.foreground)
    }
    #expect(harness.frame.lines.first?.hasPrefix("ab") == true)
    #expect(harness.runtimeIssues.map(\.reason) == [.init(InvalidArgument.styleNesting)])
    #expect(colors(of: harness.frame).isEmpty)
  }

  @Test("a value that is not drawn is not reported")
  func unused() {
    let mailbox = RuntimeIssueMailbox.Contents()
    RuntimeIssueMailbox.$substitute.withValue(mailbox) {
      for argument in Argument.allCases { _ = argument.style }
      #expect(TileStyle.Pattern(rows: []).cell(atX: 3, y: 1).character == " ")
    }
    #expect(mailbox.pending.isEmpty)
  }

  @Test("color arithmetic keeps a channel that is not a number")
  func arithmetic() {
    let methods: [MixingMethod] = [
      .perceptual, .perceptualPolar(), .linearLight, .encodedRGB, .lab,
    ]
    for method in methods {
      for mixed in [
        Self.broken.mixed(with: .white, amount: 0.5, method: method),
        Color.white.mixed(with: Self.broken, amount: 0.5, method: method),
      ] { #expect(!mixed.hasFiniteChannels, "\(method) \(mixed)") }
    }
    for policy in [GamutMappingPolicy.clip, .compressLightness, .compressPerceptual] {
      let converted = Self.broken.converted(to: .displayP3, gamutMapping: policy)
      #expect(!converted.hasFiniteChannels, "\(policy) \(converted)")
    }
    for edited in [
      Self.broken.lightened(by: 0.5), Self.broken.saturated(by: 0.5),
      Self.broken.rotatedHue(by: 90), Self.broken.composited(over: .white),
    ] { #expect(!edited.hasFiniteChannels, "\(edited)") }
    #expect((1...21).contains(Self.broken.contrastRatio(to: .white)))
    #expect(!Self.broken.isInGamut(for: .sRGB))
    #expect(Self.broken.hexString() == Self.repaired.hexString())
  }

  @Test("a decoded color with a channel that is not a number is an error")
  func decoding() throws {
    let data = try JSONEncoder().encode(Color(red: 0.25, green: 1, blue: 0.5))
    let text = String(decoding: data, as: UTF8.self)
      .replacing("\"red\":0.25", with: "\"red\":\"NaN\"")
    let decoder = JSONDecoder()
    decoder.nonConformingFloatDecodingStrategy = .convertFromString(
      positiveInfinity: "inf", negativeInfinity: "-inf", nan: "NaN")
    #expect(throws: ColorError.self) { try decoder.decode(Color.self, from: Data(text.utf8)) }
  }

  @Test("a view that stays wrong for many frames gives one line and a count")
  func flood() async throws {
    let temporary = try TemporaryRunLog()
    defer { temporary.remove() }
    let host = SteppedHost(frames: 24)
    let identity = testIdentity("InvalidStyleFlood")
    let loop = SwiftTUIRuntime.RunLoop(
      rootIdentity: identity, host: host, terminalInputReader: host.input,
      signalReader: InProcessSignalReader(), scheduler: FrameScheduler(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [identity]),
      focusTracker: FocusTracker(invalidationIdentities: [identity]),
      proposal: .init(width: 10, height: 1), viewBuilder: { _, _ in Flood(color: Self.broken) })
    _ = try await RunLog.$substitute.withValue(temporary.log) { try await loop.run() }
    #expect(host.presented >= 24)
    let lines = try #require(temporary.text).split(separator: "\n")
      .filter { $0.contains("argument.invalidValue") }
    #expect(lines.count == 2, "\(lines)")
    #expect(lines.first?.contains("(colorChannel)") == true)
    let count = try #require(lines.last?.firstMatch(of: /occurred (\d+) more times/))
    #expect(try #require(Int(count.1)) >= 23)
  }

  private func colors(of surface: RasterSurface) -> [Color] {
    surface.cells.joined().flatMap { cell in
      [cell.style?.foregroundColor, cell.style?.backgroundColor].compactMap(\.self)
    }
  }

  private func nearlyEqual(_ lhs: Color, _ rhs: Color) -> Bool {
    abs(lhs.red - rhs.red) < 0.02 && abs(lhs.green - rhs.green) < 0.02
      && abs(lhs.blue - rhs.blue) < 0.02
  }
}

/// A button whose text changes with each press, so that each press draws the
/// color again.
private struct Flood: View {
  let color: Color
  @State private var presses = 0

  var body: some View {
    Button("\(presses)") { presses += 1 }.buttonStyle(.plain).foregroundStyle(color)
  }
}

/// A terminal whose user presses Return at each frame, and leaves after the last.
private final class SteppedHost: TerminalHost, SemanticFrameHost {
  let surfaceSize = CellSize(width: 10, height: 1)
  let capabilityProfile = TerminalCapabilityProfile.previewUnicode
  let appearance = TerminalAppearance.fallback
  var graphicsCapabilities: TerminalGraphicsCapabilities { .init() }
  var theme: Theme? { nil }
  let input = InjectedTerminalInputReader()
  private let frames: Int
  private(set) var presented = 0

  init(frames: Int) { self.frames = frames }

  func enterSession() throws {}
  func exitSession() throws {}
  func writeInvalidatingBaseline(_ output: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to point: CellPoint) throws {}
  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics { step() }
  @discardableResult
  func present(_ frame: SemanticFrame) throws -> HostOutputMetrics { step() }

  private func step() -> HostOutputMetrics {
    presented += 1
    if presented < frames { input.send([0x0D]) } else { input.finish() }
    return HostOutputMetrics(bytesWritten: 0, linesTouched: 0, cellsChanged: 0)
  }
}
