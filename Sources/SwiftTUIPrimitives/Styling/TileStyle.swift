/// A fill style that paints a repeated terminal-cell tile inside a shape's
/// fill region.
///
/// Each covered cell uses its pattern glyph and samples the tile's foreground
/// and background paints at its position in the shape. A pattern can also
/// supply either color directly, including a background for a space glyph.
///
/// For example, this pattern alternates two background colors:
///
/// ```swift
/// let dark = CellContent(background: .black)
/// let light = CellContent(background: .gray)
/// let checks = TileStyle.Pattern(cells: [[dark, light], [light, dark]])
/// let fill = TileStyle(checks, foreground: .white)
/// ```
public struct TileStyle: ShapeStyle, Equatable, Sendable {
  /// A repeated pattern of terminal cells.
  ///
  /// A pattern needs at least one row, rows of one width, and glyphs that are
  /// one cell wide. A tile with another pattern draws nothing and raises the
  /// runtime issue `argument.invalidValue`.
  public struct Pattern: Equatable, Sendable {
    /// The glyphs in the tile, in row-major order.
    public let rows: [[Character]]
    /// The pattern size in terminal cells: its first row, and its row count.
    public let size: CellSize
    /// Whether the pattern has what it needs. The rasterizer draws nothing
    /// without it.
    package let isDrawable: Bool

    private struct Colors: Equatable, Sendable {
      let foreground: Color?
      let background: Color?
    }

    // Glyph-only patterns need no per-cell color storage.
    private var overrides: [Colors]?

    /// Creates a pattern from nonempty, equal-width rows of single-cell glyphs.
    public init(rows sourceRows: [String]) {
      self.init(glyphRows: sourceRows.map(Array.init))
    }

    /// Creates a pattern from nonempty, equal-width rows of single-cell glyphs.
    ///
    /// A nil foreground or background samples the corresponding tile paint.
    /// An explicit clear color overrides that paint with transparency.
    public init(cells: [[CellContent]]) {
      self.init(glyphRows: cells.map { $0.map(\.character) })
      if cells.joined().contains(where: { $0.foreground != nil || $0.background != nil }) {
        overrides = cells.joined().map {
          Colors(foreground: $0.foreground, background: $0.background)
        }
      }
    }

    private init(glyphRows: [[Character]]) {
      let width = glyphRows.first?.count ?? 0
      rows = glyphRows
      size = CellSize(width: width, height: glyphRows.count)
      isDrawable =
        width > 0
        && glyphRows.allSatisfy { row in
          row.count == width && row.allSatisfy { cellWidth(of: $0) == 1 }
        }
    }

    /// Creates a one-cell tile pattern.
    public init(glyph: Character) {
      self.init(glyphRows: [[glyph]])
    }

    /// The canonical checker-shade tile pattern.
    public static let checkerShade = Pattern(rows: ["░▒", "▒░"])

    /// Light shade block `░` (U+2591), roughly 25% density.
    public static let lightShade = Pattern(glyph: "░")

    /// Medium shade block `▒` (U+2592), roughly 50% density.
    public static let mediumShade = Pattern(glyph: "▒")

    /// Heavy shade block `▓` (U+2593), roughly 75% density.
    public static let heavyShade = Pattern(glyph: "▓")

    /// Middle-dot dot pattern `·` (U+00B7).
    public static let dots = Pattern(glyph: "·")

    /// Returns the authored cell at a pattern-local coordinate, repeating in both directions.
    ///
    /// The result is a space when the pattern cannot be drawn.
    public func cell(atX x: Int, y: Int) -> CellContent {
      guard isDrawable else { return CellContent(character: " ") }
      let row = wrappedIndex(y, count: size.height)
      let column = wrappedIndex(x, count: size.width)
      let colors = overrides?[row * size.width + column]
      return CellContent(
        character: rows[row][column], foreground: colors?.foreground, background: colors?.background
      )
    }

    package var hasColorOverrides: Bool { overrides != nil }

    /// Whether each color of the pattern itself can be drawn as it is.
    package var hasFiniteColors: Bool {
      overrides?.allSatisfy {
        ($0.foreground?.hasFiniteChannels ?? true) && ($0.background?.hasFiniteChannels ?? true)
      } ?? true
    }

    package func mapColors(_ transform: (Color) -> Color) -> Self {
      guard let overrides else { return self }
      var result = self
      result.overrides = overrides.map {
        Colors(foreground: $0.foreground.map(transform), background: $0.background.map(transform))
      }
      return result
    }

    fileprivate func isInterpolable(to other: Self) -> Bool {
      guard rows == other.rows else { return false }
      switch (overrides, other.overrides) {
      case (nil, nil): return true
      case (let a?, let b?):
        return zip(a, b).allSatisfy {
          ($0.foreground == nil) == ($1.foreground == nil)
            && ($0.background == nil) == ($1.background == nil)
        }
      default: return false
      }
    }

    // The caller has checked the glyphs and the presence of each color channel.
    fileprivate func interpolated(to other: Self, progress: Double) -> Self {
      guard let a = overrides, let b = other.overrides, a != b, progress != 0 else { return self }
      if progress == 1 { return other }
      func blend(_ start: Color?, _ end: Color?) -> Color? {
        guard let start, let end, start != end else { return start }
        return interpolateTileColor(start, end, progress: progress)
      }
      var result = self
      result.overrides = zip(a, b).map {
        Colors(
          foreground: blend($0.foreground, $1.foreground),
          background: blend($0.background, $1.background))
      }
      return result
    }

    private func wrappedIndex(_ value: Int, count: Int) -> Int {
      let remainder = value % count
      return remainder >= 0 ? remainder : remainder + count
    }
  }

  /// A paint used by a tile foreground or background.
  ///
  /// The paint cannot be another tile style. Such a tile draws nothing and raises
  /// the runtime issue `argument.invalidValue`.
  public struct Paint: Equatable, Sendable {
    /// The underlying shape style used to resolve the paint color per cell.
    public let style: AnyShapeStyle

    public init(_ style: some ShapeStyle) {
      self.style = AnyShapeStyle(style)
    }

    package var isTileStyle: Bool { style.containsTileStyle }
  }

  /// The repeated tile pattern.
  public var pattern: Pattern
  /// The paint used for each tile glyph.
  public var foreground: Paint
  /// Optional cell background paint painted behind each tile glyph.
  public var background: Paint?

  public init(
    _ pattern: Pattern = .checkerShade,
    foreground: some ShapeStyle
  ) {
    self.pattern = pattern
    self.foreground = Paint(foreground)
    self.background = nil
  }

  public init(
    _ pattern: Pattern = .checkerShade,
    foreground: some ShapeStyle,
    background: some ShapeStyle
  ) {
    self.pattern = pattern
    self.foreground = Paint(foreground)
    self.background = Paint(background)
  }

  public func eraseToAnyShapeStyle() -> AnyShapeStyle {
    .tileStyle(self)
  }
}

extension TileStyle.Paint {
  public func opacity(_ amount: Double) -> TileStyle.Paint {
    TileStyle.Paint(style.opacity(amount))
  }

  public var representativeColor: Color? {
    style.representativeTilePaintColor
  }

  public func isInterpolable(to other: TileStyle.Paint) -> Bool {
    style.isInterpolableTilePaint(to: other.style)
  }

  public func interpolated(
    to other: TileStyle.Paint,
    progress t: Double
  ) -> TileStyle.Paint {
    TileStyle.Paint(style.interpolatedTilePaint(to: other.style, progress: t))
  }
}

extension TileStyle {
  package func applyingOpacity(_ amount: Double) -> TileStyle {
    TileStyle(
      pattern: pattern.mapColors { $0.opacity(amount) },
      foreground: foreground.opacity(amount),
      background: background?.opacity(amount)
    )
  }

  public func isInterpolable(to other: TileStyle) -> Bool {
    guard pattern.isInterpolable(to: other.pattern) else { return false }
    guard foreground.isInterpolable(to: other.foreground) else { return false }
    switch (background, other.background) {
    case (nil, nil):
      return true
    case (let a?, let b?):
      return a.isInterpolable(to: b)
    default:
      return false
    }
  }

  public func interpolated(
    to other: TileStyle,
    progress t: Double
  ) -> TileStyle {
    guard isInterpolable(to: other) else { return other }
    let newForeground = foreground.interpolated(to: other.foreground, progress: t)
    let newBackground: Paint?
    switch (background, other.background) {
    case (nil, nil):
      newBackground = nil
    case (let a?, let b?):
      newBackground = a.interpolated(to: b, progress: t)
    default:
      newBackground = other.background
    }
    return TileStyle(
      pattern: pattern.interpolated(to: other.pattern, progress: t),
      foreground: newForeground,
      background: newBackground
    )
  }

  private init(
    pattern: Pattern,
    foreground: Paint,
    background: Paint?
  ) {
    self.pattern = pattern
    self.foreground = foreground
    self.background = background
  }
}

extension TileStyle: Animatable {
  public var animatableData: EmptyAnimatableData {
    get { EmptyAnimatableData() }
    set { /* intentionally unused */  }
  }
}

extension AnimatablePair
where
  First == Gradient.AnimatableData,
  Second == LinearGradient.EndpointsData
{
  public func isInterpolable(to other: Self) -> Bool {
    first.isInterpolable(to: other.first)
  }
}

extension AnyShapeStyle {
  fileprivate var containsTileStyle: Bool {
    switch self {
    case .tileStyle:
      return true
    case .opacity(let inner, _):
      return inner.containsTileStyle
    case .semantic, .color, .linearGradient, .radialGradient, .angularGradient, .meshGradient,
      .terminalChrome:
      return false
    }
  }

  fileprivate var representativeTilePaintColor: Color? {
    switch self {
    case .color(let color):
      return color
    case .linearGradient(let gradient):
      return gradient.gradient.stops.first?.color
    case .radialGradient(let gradient):
      return gradient.gradient.stops.first?.color
    case .angularGradient(let gradient):
      return gradient.gradient.stops.first?.color
    case .meshGradient(let gradient):
      return gradient.colors.first
    case .opacity(let inner, let amount):
      return inner.representativeTilePaintColor?.opacity(amount)
    case .semantic, .terminalChrome, .tileStyle:
      return nil
    }
  }

  fileprivate func isInterpolableTilePaint(to other: AnyShapeStyle) -> Bool {
    switch (self, other) {
    case (.color, .color):
      return true
    case (.linearGradient(let a), .linearGradient(let b)):
      return a.gradient.stops.count == b.gradient.stops.count
    case (.radialGradient(let a), .radialGradient(let b)):
      return a.gradient.stops.count == b.gradient.stops.count
    case (.angularGradient(let a), .angularGradient(let b)):
      return a.gradient.stops.count == b.gradient.stops.count
    case (.meshGradient(let a), .meshGradient(let b)):
      return a.isInterpolable(to: b)
    default:
      return false
    }
  }

  fileprivate func interpolatedTilePaint(
    to other: AnyShapeStyle,
    progress t: Double
  ) -> AnyShapeStyle {
    switch (self, other) {
    case (.color(let a), .color(let b)):
      return .color(interpolateTileColor(a, b, progress: t))

    case (.linearGradient(var a), .linearGradient(let b)):
      guard a.animatableData.isInterpolable(to: b.animatableData) else {
        return .linearGradient(b)
      }
      var delta = b.animatableData
      delta -= a.animatableData
      delta.scale(by: t)
      var data = a.animatableData
      data += delta
      a.animatableData = data
      return .linearGradient(a)

    case (.radialGradient(var a), .radialGradient(let b)):
      guard
        a.gradient.animatableData.isInterpolable(
          to: b.gradient.animatableData
        )
      else {
        return .radialGradient(b)
      }
      var delta = b.animatableData
      delta -= a.animatableData
      delta.scale(by: t)
      var data = a.animatableData
      data += delta
      a.animatableData = data
      return .radialGradient(a)

    case (.angularGradient(var a), .angularGradient(let b)):
      guard
        a.gradient.animatableData.isInterpolable(
          to: b.gradient.animatableData
        )
      else {
        return .angularGradient(b)
      }
      var delta = b.animatableData
      delta -= a.animatableData
      delta.scale(by: t)
      var data = a.animatableData
      data += delta
      a.animatableData = data
      return .angularGradient(a)

    case (.meshGradient(var a), .meshGradient(let b)):
      guard a.isInterpolable(to: b) else {
        return .meshGradient(b)
      }
      var delta = b.animatableData
      delta -= a.animatableData
      delta.scale(by: t)
      var data = a.animatableData
      data += delta
      a.animatableData = data
      return .meshGradient(a)

    default:
      return other
    }
  }
}

private func interpolateTileColor(_ start: Color, _ end: Color, progress: Double) -> Color {
  let startData = start.animatableData
  var delta = end.animatableData - startData
  delta.scale(by: progress)
  var result = start
  result.animatableData = startData + delta
  return result
}
