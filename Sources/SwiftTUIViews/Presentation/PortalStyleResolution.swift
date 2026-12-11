import SwiftTUICore

/// The environment a portal style resolves against, captured when the
/// declaring modifier resolves.
///
/// The modifier reads its style eagerly, so a closed declaration stays
/// dependent on the nearest style value and a later opening uses the current
/// one. The style call and its validation wait until the surface presents:
/// a closed declaration renders nothing, so it has nothing to fall back to
/// and reports nothing. Every portal family resolves through this one seam,
/// which is also where the validate-and-fall-back rule lives once.
package struct PortalStyleResolveInputs: Sendable {
  package var terminalSize: CellSize
  package var controlProminence: ControlProminence
  package var styleEnvironment: StyleEnvironmentSnapshot
  package var identity: Identity

  @MainActor
  package init(_ context: ResolveContext) {
    terminalSize = context.environmentValues.terminalSize
    controlProminence = context.environmentValues.controlProminence
    styleEnvironment = context.environmentValues.styleEnvironmentSnapshot
    identity = context.identity
  }

  @MainActor
  package func resolvedSheetStyle(
    style: AnySheetStyle, baseline: ResolvedSheetSurfaceStyle
  ) -> ResolvedSheetSurfaceStyle {
    validated(family: "SheetStyle", style: style, baseline: baseline) {
      style.resolveStyle(
        for: .init(
          defaultResolvedStyle: baseline, terminalSize: terminalSize,
          controlProminence: controlProminence, styleEnvironment: styleEnvironment))
    }
  }

  @MainActor
  package func resolvedPromptStyle(
    style: AnyPromptStyle, baseline: ResolvedPromptSurfaceStyle,
    hasMessage: Bool, hasActions: Bool
  ) -> ResolvedPromptSurfaceStyle {
    validated(family: "PromptStyle", style: style, baseline: baseline) {
      style.resolveStyle(
        for: .init(
          hasMessage: hasMessage, hasActions: hasActions, defaultResolvedStyle: baseline,
          terminalSize: terminalSize, controlProminence: controlProminence,
          styleEnvironment: styleEnvironment))
    }
  }

  @MainActor
  package func resolvedFullScreenCoverStyle(
    style: AnyFullScreenCoverStyle, baseline: ResolvedFullScreenSurfaceStyle
  ) -> ResolvedFullScreenSurfaceStyle {
    validated(family: "FullScreenCoverStyle", style: style, baseline: baseline) {
      style.resolveStyle(
        for: .init(
          defaultResolvedStyle: baseline, terminalSize: terminalSize,
          controlProminence: controlProminence, styleEnvironment: styleEnvironment))
    }
  }

  @MainActor
  package func resolvedPopoverStyle(
    style: AnyPopoverStyle
  ) -> ResolvedAnchoredSurfaceStyle {
    let baseline = ResolvedAnchoredSurfaceStyle.popoverBaseline
    return validated(family: "PopoverStyle", style: style, baseline: baseline) {
      style.resolveStyle(
        for: .init(
          defaultResolvedStyle: baseline, terminalSize: terminalSize,
          controlProminence: controlProminence, styleEnvironment: styleEnvironment))
    }
  }

  /// The rule every portal family shares: an invalid resolved style reports
  /// once through the misuse channel and the declaration's baseline renders
  /// for this resolve.
  @MainActor
  private func validated<Presentation: ResolvedPortalStyle>(
    family: String, style: some CustomStringConvertible, baseline: Presentation,
    resolve: () -> Presentation
  ) -> Presentation {
    let resolved = resolve()
    return StyleMisuse.validatedResolvedStyle(
      resolved, problems: resolved.validationProblems, family: family,
      styleLabel: style.description, identity: identity,
      report: ImperativeRuntimeIssueQueue.record, fallback: { baseline })
  }
}

/// A resolved portal style that can report why it is invalid.
package protocol ResolvedPortalStyle: Sendable {
  var validationProblems: [String] { get }
}

extension ResolvedSheetSurfaceStyle: ResolvedPortalStyle {}
extension ResolvedPromptSurfaceStyle: ResolvedPortalStyle {}
extension ResolvedFullScreenSurfaceStyle: ResolvedPortalStyle {}
extension ResolvedAnchoredSurfaceStyle: ResolvedPortalStyle {}

extension ResolvedAnchoredSurfaceStyle {
  /// Popovers keep their rounded stroke; Menu's shared value has its own baseline.
  package static var popoverBaseline: Self { .init(borderStroke: .rounded) }
}
