import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph

@Test("TileStyle stores pattern, foreground, and optional background")
func tileStyleStoresFields() {
  let style = TileStyle(.lightShade, foreground: .red, background: .black)
  #expect(style.pattern == .lightShade)
  #expect(style.foreground.style == .color(.red))
  #expect(style.background?.style == .color(.black))
}

@Test("TileStyle default pattern is checker shade and background is nil")
func tileStyleDefaultPattern() {
  let style = TileStyle(foreground: .white)
  #expect(style.pattern == .checkerShade)
  #expect(style.background == nil)
}

@Test("TileStyle accepts terminal chrome foreground styles")
func tileStyleAcceptsTerminalChromeForeground() {
  let style = TileStyle(foreground: .terminalTile(.info))
  #expect(style.pattern == .checkerShade)
  #expect(style.foreground.style == .terminalChrome(.init(.tile(tone: .info))))
}

@Test("TileStyle erases to .tileStyle AnyShapeStyle")
func tileStyleErases() {
  let style = TileStyle(.mediumShade, foreground: .blue)
  let any = AnyShapeStyle(style)
  if case .tileStyle(let inner) = any {
    #expect(inner.pattern == .mediumShade)
  } else {
    Issue.record("expected .tileStyle case")
  }
}

@Test("TileStyle.Pattern.checkerShade uses the canonical default tile pattern")
func tileStyleCheckerShade() {
  #expect(TileStyle.Pattern.checkerShade.cell(atX: 0, y: 0).character == "░")
  #expect(TileStyle.Pattern.checkerShade.cell(atX: 1, y: 0).character == "▒")
  #expect(TileStyle.Pattern.checkerShade.cell(atX: 0, y: 1).character == "▒")
  #expect(TileStyle.Pattern.checkerShade.cell(atX: 1, y: 1).character == "░")
}

@Test("TileStyle.Pattern shade and dot presets use expected glyphs")
func tileStylePatternPresets() {
  #expect(TileStyle.Pattern.lightShade.cell(atX: 0, y: 0).character == "░")
  #expect(TileStyle.Pattern.mediumShade.cell(atX: 0, y: 0).character == "▒")
  #expect(TileStyle.Pattern.heavyShade.cell(atX: 0, y: 0).character == "▓")
  #expect(TileStyle.Pattern.dots.cell(atX: 0, y: 0).character == "·")
}

@Test("TileStyle is Equatable")
func tileStyleEquatable() {
  let a = TileStyle(.lightShade, foreground: .red)
  let b = TileStyle(.lightShade, foreground: .red)
  let c = TileStyle(.mediumShade, foreground: .red)
  let d = TileStyle(.lightShade, foreground: .blue)
  #expect(a == b)
  #expect(a != c)
  #expect(a != d)
}

@Test("TileStyle opacity fades foreground and background")
func tileStyleOpacity() {
  let style = TileStyle(.lightShade, foreground: .red, background: .black)
  let faded = style.opacity(0.5)
  if case .tileStyle(let inner) = faded {
    if case .color(let foreground) = inner.foreground.style {
      #expect(foreground.alpha < 1)
    } else {
      Issue.record("expected faded foreground to remain a color")
    }

    if case .color(let background) = inner.background?.style {
      #expect(background.alpha < 1)
    } else {
      Issue.record("expected faded background to remain a color")
    }

    #expect(inner.pattern == .lightShade)
  } else {
    Issue.record("expected .tileStyle case")
  }
}

@Test("TileStyle accepts a linear gradient as its foreground paint")
func tileStyleLinearGradientForeground() {
  let gradient = LinearGradient(
    colors: [.red, .blue],
    startPoint: .leading,
    endPoint: .trailing
  )
  let style = TileStyle(.lightShade, foreground: gradient)
  #expect(style.foreground.style == .linearGradient(gradient))
  #expect(style.background == nil)
  #expect(style.foreground.representativeColor == .red)
}

@Test("TileStyle accepts a radial gradient as its background paint")
func tileStyleRadialGradientBackground() {
  let background = RadialGradient(
    colors: [.black, .white],
    center: .center,
    startRadius: 0,
    endRadius: 10
  )
  let style = TileStyle(
    .mediumShade,
    foreground: .red,
    background: background
  )
  #expect(style.foreground.style == .color(.red))
  #expect(style.background?.style == .radialGradient(background))
  #expect(style.background?.representativeColor == .black)
}

@Test("TileStyle.Paint opacity fades gradient stops uniformly")
func tileStylePaintOpacityFadesGradient() {
  let gradient = LinearGradient(
    colors: [.red, .blue],
    startPoint: .leading,
    endPoint: .trailing
  )
  let faded = TileStyle.Paint(gradient).opacity(0.5)
  if case .linearGradient(let out) = faded.style {
    #expect(out.gradient.stops.count == 2)
    for stop in out.gradient.stops {
      #expect(stop.color.alpha < 1)
    }
  } else {
    Issue.record("expected faded paint to remain a linear gradient")
  }
}

@Test("Cell patterns wrap both axes and compare by glyph and color")
func tileStyleCellPattern() {
  let first = CellContent(character: ".", foreground: .red)
  let second = CellContent(background: .blue)
  let pattern = TileStyle.Pattern(cells: [[first, second], [second, first]])
  #expect(pattern.size == CellSize(width: 2, height: 2))
  #expect(pattern.rows == [Array(". "), Array(" .")])
  #expect(pattern.cell(atX: -1, y: 2) == second)
  #expect(pattern.cell(atX: 3, y: -1) == first)
  #expect(pattern != TileStyle.Pattern(rows: [". ", " ."]))
  #expect(TileStyle.Pattern(cells: [[.init(character: "·")]]) == .dots)
  let other = CellContent(character: ".", foreground: .green)
  #expect(pattern != TileStyle.Pattern(cells: [[other, second], [second, first]]))
}

@Test("Tile snapshots identify each overridden channel by coordinate")
func tileStyleCellSnapshot() {
  let printer = ArtifactTextPrinter()
  let fg = Color.white.hexString(format: .rrggbbaa)
  let red = Color.red.hexString(format: .rrggbbaa)
  let blue = Color.blue.hexString(format: .rrggbbaa)
  let tile = TileStyle(
    .init(cells: [[.init(foreground: .red), .init(background: .blue)]]),
    foreground: .white)
  #expect(
    printer.describe(.tileStyle(tile))
      == "tileStyle(rows=  ,fg=\(fg),fg[0,0]=\(red),bg[1,0]=\(blue))")
  #expect(
    printer.describe(.tileStyle(.init(.dots, foreground: .white))) == "tileStyle(rows=·,fg=\(fg))")
}

@Test("Clipped tiles preserve the phase of cell overrides and shape-wide gradients")
func tileStyleClippedCellOverrides() throws {
  let bounds = CellRect(origin: .init(x: 1, y: 0), size: .init(width: 7, height: 1))
  let clip = CellRect(origin: .init(x: 2, y: 0), size: .init(width: 5, height: 1))
  let gradient = LinearGradient(
    colors: [.black, .white], startPoint: .leading, endPoint: .trailing)
  func render(_ pattern: TileStyle.Pattern, clip: CellRect?) -> RasterSurface {
    let tile = TileStyle(pattern, foreground: gradient, background: gradient)
    return Rasterizer().rasterize(
      DrawNode(
        identity: testIdentity("clipped-tile"), bounds: bounds, clipBounds: clip,
        commands: [
          .fill(
            bounds: bounds, geometry: .rectangle, insetAmount: 0, style: .tileStyle(tile),
            mode: .full)
        ]))
  }
  let defaults = render(.dots, clip: nil)
  let pattern = TileStyle.Pattern(cells: [[.init(foreground: .red), .init(background: .blue)]])
  let result = render(pattern, clip: clip)
  for x in 2...6 {
    let cell = result.cells[0][x]
    let style = try #require(cell.style)
    let reference = try #require(defaults.cells[0][x].style)
    #expect(cell.character == " ")
    #expect(style.foregroundColor == (x.isMultiple(of: 2) ? reference.foregroundColor : .red))
    #expect(style.backgroundColor == (x.isMultiple(of: 2) ? .blue : reference.backgroundColor))
  }
}
