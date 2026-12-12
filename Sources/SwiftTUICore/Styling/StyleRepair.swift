// A style value is checked where a frame draws it. `InvalidArgument` says why not
// before. The rasterizer calls these functions once for each drawn run, shape or
// border, and a canvas for each cell it writes. A value with no mistake costs a
// few comparisons: no text is built, and the mailbox is not touched.

extension Color {
  /// The color to draw: 0 takes the place of a channel that is not a finite
  /// number.
  func repairedForDrawing() -> Color {
    guard !hasFiniteChannels else { return self }
    RuntimeIssueMailbox.record(
      .invalidArgument(
        .colorChannel, detail: "red \(red), green \(green), blue \(blue), alpha \(alpha)"))
    return withFiniteChannels
  }
}

extension Gradient {
  /// The gradient to draw, or `nil` when it has no color.
  func repairedForDrawing() -> Gradient? {
    guard !stops.isEmpty else {
      RuntimeIssueMailbox.record(.invalidArgument(.gradientStops))
      return nil
    }
    guard !stops.allSatisfy(\.color.hasFiniteChannels) else { return self }
    return Gradient(
      stops: stops.map { Stop(color: $0.color.repairedForDrawing(), location: $0.location) })
  }
}

extension MeshGradient {
  /// The gradient to draw, or `nil` when its grid is not complete.
  func repairedForDrawing() -> MeshGradient? {
    guard isDrawable else {
      RuntimeIssueMailbox.record(
        .invalidArgument(
          .meshGradient,
          detail: "\(width) by \(height), \(points.count) points, \(colors.count) colors"))
      return nil
    }
    guard !(colors.allSatisfy(\.hasFiniteChannels) && background.hasFiniteChannels) else {
      return self
    }
    var repaired = self
    repaired.replaceAnimatedValues(
      points: points, colors: colors.map { $0.repairedForDrawing() },
      background: background.repairedForDrawing())
    return repaired
  }
}

extension TileStyle {
  /// The pattern to draw, or `nil` when the tile cannot be drawn.
  func patternRepairedForDrawing() -> Pattern? {
    guard pattern.isDrawable else {
      let rows = pattern.rows.map { String($0) }.joined(separator: "|")
      RuntimeIssueMailbox.record(.invalidArgument(.tilePattern, detail: rows))
      return nil
    }
    guard !foreground.isTileStyle, background?.isTileStyle != true else {
      RuntimeIssueMailbox.record(.invalidArgument(.tilePaint))
      return nil
    }
    return pattern.hasFiniteColors ? pattern : pattern.mapColors { $0.repairedForDrawing() }
  }
}

/// The one color to draw for a style, or `nil` when the style has none.
func drawableStyleColor(
  style: AnyShapeStyle, theme: Theme, appearance: TerminalAppearance? = nil
) -> Color? {
  switch authoredStyleColor(style: style, theme: theme, appearance: appearance) {
  case .success(let color):
    return color.repairedForDrawing()
  case .failure(let error):
    let argument: InvalidArgument =
      switch error {
      case .recursionLimitExceeded: .styleNesting
      case .emptyGradient: .gradientStops
      }
    RuntimeIssueMailbox.record(.invalidArgument(argument))
    return nil
  }
}
