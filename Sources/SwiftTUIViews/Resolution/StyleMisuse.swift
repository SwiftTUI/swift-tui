import SwiftTUICore

// The shared misuse rule for style-facing contracts: misuse never traps and is
// never silent.
//
// A style can hand the framework an invalid value — empty spinner
// frames, a non-positive cadence, a multi-cell indicator glyph. The resolving
// surface validates what it received; on any problem it emits one
// `style.invalidResolution` runtime issue and renders the family's automatic
// style for that resolve. Nothing traps on a style-supplied value, and
// no invalid value reaches layout, where it could corrupt realized bounds.
//
// This is the channel only. Each family owns its validation predicate and its
// automatic fallback. Every family records through
// `ImperativeRuntimeIssueQueue`, which the frame head and late-layout stage
// drain into that frame's issue channel, so eagerly resolved and lazy-row
// reports both surface on the same frame.

/// Constructs and routes the runtime issues shared by every style family's
/// validation of a resolved style.
enum StyleMisuse {
  /// The reason of every style issue: the family of the style. Two families
  /// can misbehave at one identity, and each is an issue of its own.
  static func familyReason(_ family: String) -> RuntimeIssue.Reason {
    RuntimeIssue.Reason(rawValue: family)
  }

  /// The one issue code every invalid-resolution emission uses. The family
  /// and the offending style are named in the message, not the code, so
  /// issue-code filtering stays stable as families are added.
  static let invalidResolutionCode = RuntimeIssue.Code.Style.invalidResolution.rawValue

  /// The issue code for a route wrapper installed more than once in one
  /// style-body resolve (see `StyleRouteView`).
  static let duplicateRouteCode = RuntimeIssue.Code.Style.duplicateRoute.rawValue

  static func duplicateContentIssue(
    family: String, styleLabel: String, identity: Identity
  ) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning, code: .Style.duplicateContent, origin: .app,
      message:
        "\(family) \(styleLabel) placed retained content more than once in one body resolve. "
        + "The first placement owns the content; later placements are omitted. "
        + "Place each retained content slot once per configuration.",
      reason: familyReason(family), identity: identity)
  }

  /// The issue code for a style body that omitted a wrapper the primitive
  /// needs while the control is in a state that requires it (a presented
  /// menu without its portal or inline content).
  static let missingRequiredRouteCode = RuntimeIssue.Code.Style.missingRequiredRoute.rawValue

  /// Returns `resolvedStyle` unchanged when `problems` is empty; otherwise
  /// reports one issue describing every problem and returns `fallback()` —
  /// the family's automatic style — for this resolve.
  static func validatedResolvedStyle<ResolvedStyle>(
    _ resolvedStyle: ResolvedStyle,
    problems: [String],
    family: String,
    styleLabel: String,
    identity: Identity?,
    report: (RuntimeIssue) -> Void,
    fallback: () -> ResolvedStyle
  ) -> ResolvedStyle {
    guard !problems.isEmpty else {
      return resolvedStyle
    }
    report(
      invalidResolutionIssue(
        family: family,
        styleLabel: styleLabel,
        problems: problems,
        identity: identity
      )
    )
    return fallback()
  }

  /// One warning naming what the style resolved, what the runtime rendered
  /// instead, and where to fix it.
  static func invalidResolutionIssue(
    family: String,
    styleLabel: String,
    problems: [String],
    identity: Identity?
  ) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning,
      code: invalidResolutionCode, origin: .app,
      message:
        "\(family) \(styleLabel) resolved an invalid style: "
        + problems.joined(separator: "; ")
        + ". The automatic style was rendered for this resolve. "
        + "Supply valid values from the style.",
      reason: familyReason(family),
      identity: identity
    )
  }

  /// One warning for a resolved style whose invalid fields fell back
  /// individually while the valid fields were kept — the per-field form
  /// families use when a value carries independent fields (scroll glyphs,
  /// link opacity).
  static func partiallyInvalidResolutionIssue(
    family: String,
    styleLabel: String,
    problems: [String],
    identity: Identity?
  ) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning,
      code: invalidResolutionCode, origin: .app,
      message:
        "\(family) \(styleLabel) resolved an invalid style: "
        + problems.joined(separator: "; ")
        + ". Invalid fields use their automatic values for this resolve. "
        + "Supply valid values from the style.",
      reason: familyReason(family),
      identity: identity
    )
  }

  /// One warning for a style body that omitted a required wrapper. The
  /// automatic body was rendered for this resolve.
  static func missingRequiredRouteIssue(
    family: String,
    role: String,
    styleLabel: String,
    identity: Identity
  ) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning,
      code: missingRequiredRouteCode, origin: .app,
      message:
        "\(family) \(styleLabel) omitted its \(role) while presented. "
        + "The automatic style body was rendered for this resolve.",
      reason: familyReason(family),
      identity: identity
    )
  }

  /// One warning for a route wrapper the style body installed again within
  /// the same resolve. The first installation stays the pointer target; the
  /// repeated one rendered its content without a route.
  static func duplicateRouteIssue(
    family: String,
    role: String,
    styleLabel: String,
    identity: Identity
  ) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning,
      code: duplicateRouteCode, origin: .app,
      message:
        "\(family) \(styleLabel) installed its \(role) route more than once in one body "
        + "resolve. The first installation is the pointer target; the later one rendered "
        + "its content without a route. Install each route wrapper once per configuration.",
      reason: familyReason(family),
      identity: identity
    )
  }
}
