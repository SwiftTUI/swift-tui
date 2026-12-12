extension ResolvedTextStyle {
  public func composited(
    over underlay: ResolvedTextStyle?
  ) -> ResolvedTextStyle {
    composited(over: underlay, blendMode: nil)
  }

  internal func composited(
    over underlay: ResolvedTextStyle?,
    blendMode: BlendMode?
  ) -> ResolvedTextStyle {
    guard let underlay else {
      return self
    }

    let blendedBackground: Color? =
      if let blendMode {
        compositedColor(
          source: backgroundColor,
          over: underlay.backgroundColor,
          blendMode: blendMode
        )
      } else {
        switch (backgroundColor, underlay.backgroundColor) {
        case (let overlay?, let under?) where overlay.alpha < 1:
          compositedTranslucentBackground(overlay, over: under)
        case (let overlay?, _):
          overlay
        case (nil, let under?):
          under
        case (nil, nil):
          Color?.none
        }
      }

    var result = Self(
      foregroundColor: compositedColor(
        source: foregroundColor,
        over: underlay.foregroundColor,
        blendMode: blendMode
      ),
      backgroundColor: blendedBackground,
      emphasis: emphasis,
      underlineStyle: underlineStyle,
      strikethroughStyle: strikethroughStyle,
      opacity: opacity
    )
    // A missing channel inherits its lower token. Blending two specified channels
    // produces new RGB and severs the palette reference.
    result.foregroundPaletteIndex =
      foregroundColor == nil
      ? underlay.foregroundPaletteIndex
      : (blendMode == nil || underlay.foregroundColor == nil ? foregroundPaletteIndex : nil)
    result.backgroundPaletteIndex =
      backgroundColor == nil
      ? underlay.backgroundPaletteIndex
      : (underlay.backgroundColor == nil || (blendMode == nil && backgroundColor?.alpha == 1)
        ? backgroundPaletteIndex : nil)
    return result
  }

  private func compositedTranslucentBackground(_ overlay: Color, over under: Color) -> Color {
    let outAlpha = overlay.alpha + under.alpha * (1 - overlay.alpha)
    guard outAlpha > 0 else { return under }
    // Normalize the source-over weights while retaining the authored
    // perceptual mixing policy, including the opaque-backdrop result.
    return under.withAlpha(1)
      .mixed(with: overlay.withAlpha(1), amount: overlay.alpha / outAlpha)
      .withAlpha(outAlpha)
  }

  private func compositedColor(
    source: Color?,
    over backdrop: Color?,
    blendMode: BlendMode?
  ) -> Color? {
    guard let source else {
      return backdrop
    }
    guard let blendMode, let backdrop else {
      return source
    }
    return source.composited(over: backdrop, mode: blendMode)
  }

  public func tinted(with overlay: Color) -> ResolvedTextStyle {
    let amount = overlay.alpha
    guard amount > 0 else {
      return self
    }
    let opaque = Color(
      red: overlay.red,
      green: overlay.green,
      blue: overlay.blue,
      profile: overlay.profile
    )
    return .init(
      foregroundColor: foregroundColor.map { $0.mixed(with: opaque, amount: amount) },
      backgroundColor: backgroundColor.map { $0.mixed(with: opaque, amount: amount) } ?? overlay,
      emphasis: emphasis,
      underlineStyle: underlineStyle,
      strikethroughStyle: strikethroughStyle,
      opacity: opacity
    )
  }

  public init(
    _ style: TextStyle,
    theme: Theme = .default
  ) {
    self.init(
      foregroundColor: style.foregroundStyle.flatMap {
        drawableStyleColor(style: $0, theme: theme)
      },
      backgroundColor: style.backgroundStyle.flatMap {
        drawableStyleColor(style: $0, theme: theme)
      },
      emphasis: style.emphasis,
      underlineStyle: style.underlineStyle,
      strikethroughStyle: style.strikethroughStyle,
      opacity: style.opacity
    )
  }
}
