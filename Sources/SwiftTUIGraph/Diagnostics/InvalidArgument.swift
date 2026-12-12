/// An argument of the application that SwiftTUI cannot use as it is.
///
/// SwiftTUI puts another value in its place and continues. A value type cannot
/// report that when it is made: an initializer has no view and no session. So
/// the type keeps what it got, and the first code with a context reports it: a
/// gesture where it attaches, an animator or a timeline in its body, and a style
/// where it is drawn. A value that is never used is never reported.
package enum InvalidArgument: String, RuntimeIssueReason, CaseIterable {
  case tapCount
  case phases
  case timelineInterval
  case colorChannel
  case gradientStops
  case meshGradient
  case tilePattern
  case tilePaint
  case styleNesting
  case animatedImageFrames

  /// What is wrong, and what SwiftTUI uses in its place.
  package var message: String {
    switch self {
    case .tapCount: "A tap gesture needs a count of at least 1. It uses 1."
    case .phases: "A PhaseAnimator needs at least one phase. It draws nothing."
    case .timelineInterval: "A timeline needs an interval above 0. It draws once and stays static."
    case .colorChannel: "A color has a channel that is not a finite number. The channel draws as 0."
    case .gradientStops: "A gradient has no colors. It draws nothing."
    case .meshGradient:
      "A MeshGradient needs 2 or more columns and rows, and one finite point and one color for "
        + "each control. It draws nothing."
    case .tilePattern:
      "A tile pattern needs rows of one width, made of glyphs that are one cell wide. "
        + "It draws nothing."
    case .tilePaint: "A tile style cannot paint another tile style. It draws nothing."
    case .animatedImageFrames:
      "The frames of an AnimatedImage do not make a sequence. It draws nothing."
    case .styleNesting: "A style refers to itself, so it has no color."
    }
  }
}

extension RuntimeIssue {
  /// The issue for an argument that was replaced. `detail` holds what the
  /// application passed.
  package static func invalidArgument(
    _ argument: InvalidArgument, detail: String? = nil, identity: Identity? = nil
  ) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning, code: .Argument.invalidValue, origin: .app, message: argument.message,
      reason: .init(argument), detail: detail, identity: identity)
  }
}
