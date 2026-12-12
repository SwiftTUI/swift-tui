import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite("TileStyle rendering")
struct TileStyleRenderingTests {
  @Test("Rectangle filled with TileStyle light shade writes ░ at every cell")
  func rectangleTileStyleLight() {
    let view =
      Rectangle()
      .fill(TileStyle(.lightShade, foreground: .white))
      .frame(width: 4, height: 2)
    let artifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("TileStyleLight"))
    )
    for y in 0..<2 {
      for x in 0..<4 {
        #expect(artifacts.rasterSurface.cells[y][x].character == "░")
      }
    }
  }

  @Test("TileStyle with custom glyph and background")
  func tileStyleCustomGlyphAndBackground() {
    let view =
      Rectangle()
      .fill(TileStyle(.dots, foreground: .red, background: .black))
      .frame(width: 3, height: 1)
    let artifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("TileStyleCustom"))
    )
    for x in 0..<3 {
      let cell = artifacts.rasterSurface.cells[0][x]
      #expect(cell.character == "·")
      #expect(cell.style?.foregroundColor == Color.red)
      #expect(cell.style?.backgroundColor == Color.black)
    }
  }

  @Test("TileStyle on rounded rectangle respects the shape mask")
  func tileStyleRoundedRectangle() {
    let view =
      RoundedRectangle(cornerRadius: 1)
      .fill(TileStyle(.mediumShade, foreground: .white))
      .frame(width: 5, height: 3)
    let artifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("TileStyleRounded"))
    )
    #expect(artifacts.rasterSurface.cells[1][2].character == "▒")
    let topLeft = artifacts.rasterSurface.cells[0][0]
    #expect(topLeft.character == " ")
    #expect(topLeft.style == nil)
  }

  @Test("TileStyle on Circle writes its glyph at cells inside the disc")
  func tileStyleOnCircleRendersGlyph() {
    let view =
      Circle()
      .fill(TileStyle(.lightShade, foreground: .red))
      .frame(width: 10, height: 5)
    let artifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("TileStyleCircleRenders"))
    )
    let cells = artifacts.rasterSurface.cells
    #expect(cells[2][5].character == "░")
    #expect(cells[2][5].style?.foregroundColor == Color.red)

    var litCount = 0
    for row in cells {
      for cell in row where cell.character == "░" {
        litCount += 1
      }
    }
    #expect(litCount > 0)
    #expect(cells[0][0].character != "░")
    #expect(cells[0][9].character != "░")
  }

  @Test("TileStyle on Ellipse writes its glyph at cells inside the ellipse")
  func tileStyleOnEllipseRendersGlyph() {
    let view =
      Ellipse()
      .fill(TileStyle(.mediumShade, foreground: .blue))
      .frame(width: 12, height: 5)
    let artifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("TileStyleEllipseRenders"))
    )
    let cells = artifacts.rasterSurface.cells
    #expect(cells[2][6].character == "▒")
    #expect(cells[2][6].style?.foregroundColor == Color.blue)
    #expect(cells[0][0].character != "▒")
    #expect(cells[0][11].character != "▒")
  }

  @Test("TileStyle on Capsule writes its glyph at cells inside the pill")
  func tileStyleOnCapsuleRendersGlyph() {
    let view =
      Capsule()
      .fill(TileStyle(.heavyShade, foreground: .green))
      .frame(width: 12, height: 5)
    let artifacts = DefaultRenderer().render(
      view,
      context: .init(identity: testIdentity("TileStyleCapsuleRenders"))
    )
    let cells = artifacts.rasterSurface.cells
    #expect(cells[2][6].character == "▓")
    #expect(cells[2][6].style?.foregroundColor == Color.green)
    #expect(cells[0][0].character != "▓")
  }

  @Test("Space glyphs carry independent background colors on every repeat")
  func tileStyleBackgroundChecks() {
    let light = CellContent(background: .white)
    let dark = CellContent(background: .black)
    let tile = TileStyle(.init(cells: [[light, dark], [dark, light]]), foreground: .clear)
    let cells = DefaultRenderer().render(
      Rectangle().fill(tile).frame(width: 5, height: 3),
      context: .init(identity: testIdentity("background-checks"))
    ).rasterSurface.cells
    for y in 0..<3 {
      for x in 0..<5 {
        #expect(cells[y][x].character == " ")
        #expect(cells[y][x].style?.backgroundColor == ((x + y).isMultiple(of: 2) ? .white : .black))
      }
    }
  }

  @Test("Tile overrides and default paints follow the same opacity and accessibility policies")
  func tileStyleCellColorPolicies() throws {
    let ink = Color.red.opacity(0.6)
    let paper = Color.blue.opacity(0.8)
    let pattern = TileStyle.Pattern(cells: [
      [
        .init(character: "X", foreground: ink, background: paper),
        .init(character: "X"),
        .init(character: "X", foreground: .clear, background: .clear),
      ]
    ])
    let tile = TileStyle(pattern, foreground: ink, background: paper)
    for style in [tile.opacity(0.5), AnyShapeStyle.opacity(.tileStyle(tile), 0.5)] {
      for palette in [AccessibilityPalette.standard, .monochrome] {
        for enabled in [true, false] {
          for reduced in [true, false] {
            var env = EnvironmentValues()
            env.isEnabled = enabled
            env.accessibilityPreferences = .init(
              reduceTransparency: reduced, accessibilityPalette: palette)
            let cells = DefaultRenderer().render(
              Rectangle().fill(style).frame(width: 3, height: 1),
              context: .init(identity: testIdentity("tile-color-policies"), environmentValues: env)
            ).rasterSurface.cells[0]
            #expect(cells[0] == cells[1])
            #expect(cells[0].character == "X")
            #expect(cells[2].style == nil)
            #expect(cells[2].character == " ")
            if palette == .standard && enabled {
              let result = try #require(cells[0].style)
              #expect(result.foregroundColor == (reduced ? .red : ink.opacity(0.5)))
              #expect(result.backgroundColor == (reduced ? .blue : paper.opacity(0.5)))
            }
          }
        }
      }
    }
  }
}
