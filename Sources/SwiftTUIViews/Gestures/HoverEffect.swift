public import SwiftTUICore

/// A visual treatment shared by views that respond to pointer hover.
///
/// The treatment adds emphasis to painted glyphs, preserving their colors,
/// links and layout. A host without pointer motion leaves the view unchanged.
public struct HoverEffect: Equatable, Sendable {
  let emphasis: TextStyle.TextEmphasis

  /// Creates an effect that adds the given emphasis while the pointer is inside.
  public init(emphasis: TextStyle.TextEmphasis) {
    self.emphasis = emphasis
  }

  /// The default cell treatment, equivalent to `highlight`.
  public static let automatic = highlight

  /// Highlights the view with reverse video.
  public static let highlight = Self(emphasis: .reverse)

  /// Gives glyphs more visual weight without moving them.
  public static let lift = Self(emphasis: .bold)
}

extension View {
  /// Applies a visual effect while the pointer is over the view.
  ///
  /// For example, use `Button("Open") { open() }.hoverEffect(.highlight)`.
  /// Keyboard focus and activation do not trigger the effect. When disabled,
  /// this modifier requests no pointer tracking. Use `onPointerHover` to
  /// observe pointer phases directly.
  public func hoverEffect(_ effect: HoverEffect = .automatic, isEnabled: Bool = true) -> some View {
    modifier(HoverEffectModifier(effect: effect, isEnabled: isEnabled))
  }
}

private struct HoverEffectModifier: ViewModifier {
  let effect: HoverEffect
  let isEnabled: Bool
  @State private var hovering = false

  func body(content: Content) -> some View {
    content
      .layerEffect(
        CellLayerShader(HoverKernel(effect: effect)), maxSampleOffset: .zero,
        isEnabled: isEnabled && hovering
      )
      .onPointerHover(isEnabled: isEnabled) { phase in
        let inside = phase != .exited
        if hovering != inside { hovering = inside }
      }
      // A stacked handler can keep the route alive after this handler
      // leaves it. In that case we will never receive the exit phase.
      .onChange(of: isEnabled) {
        if !isEnabled && hovering { hovering = false }
      }
  }
}

private struct HoverKernel: CellLayerKernel {
  let effect: HoverEffect

  func shade(at point: CellPoint, in source: CellLayer, context: CellEffectContext) -> CellSample {
    let sample = source.sample(at: point)
    guard case .glyph(var glyph) = sample else { return sample }
    glyph.emphasis.formUnion(effect.emphasis)
    return .glyph(glyph)
  }
}
