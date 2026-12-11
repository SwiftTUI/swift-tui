/// The palette that a user asks for, independent of color enablement.
///
/// `RGBColorProfile` is a different thing: it says what the numbers of a color
/// mean.
public enum AccessibilityPalette: String, CaseIterable, Codable, Sendable {
  /// Preserve the host palette.
  case standard
  /// Request luminance-only differentiation.
  case monochrome
  /// Request a palette for reduced red sensitivity.
  case protanopia
  /// Request a palette for reduced green sensitivity.
  case deuteranopia
  /// Request a palette for reduced blue sensitivity.
  case tritanopia
}

/// Optional user choices. `nil` inherits the next source in the host policy;
/// an explicit `false` or `.standard` remains a choice and overrides detection.
public struct AccessibilityPreferences: Equatable, Codable, Sendable {
  /// Avoid nonessential animation when enabled.
  public var reduceMotion: Bool?
  /// Explicit contrast preference, or nil to inherit.
  public var contrast: ColorSchemeContrast?
  /// Distinguish information using more than hue.
  public var differentiateWithoutColor: Bool?
  /// Prefer opaque surfaces.
  public var reduceTransparency: Bool?
  /// Requested palette, or nil to inherit.
  public var accessibilityPalette: AccessibilityPalette?

  /// Creates overrides; unspecified fields inherit from the host.
  public init(
    reduceMotion: Bool? = nil,
    contrast: ColorSchemeContrast? = nil,
    differentiateWithoutColor: Bool? = nil,
    reduceTransparency: Bool? = nil,
    accessibilityPalette: AccessibilityPalette? = nil
  ) {
    self.reduceMotion = reduceMotion
    self.contrast = contrast
    self.differentiateWithoutColor = differentiateWithoutColor
    self.reduceTransparency = reduceTransparency
    self.accessibilityPalette = accessibilityPalette
  }

  /// Fill unspecified choices from a lower-priority source.
  public func inheriting(_ fallback: Self) -> Self {
    .init(
      reduceMotion: reduceMotion ?? fallback.reduceMotion,
      contrast: contrast ?? fallback.contrast,
      differentiateWithoutColor: differentiateWithoutColor ?? fallback.differentiateWithoutColor,
      reduceTransparency: reduceTransparency ?? fallback.reduceTransparency,
      accessibilityPalette: accessibilityPalette ?? fallback.accessibilityPalette)
  }
}
