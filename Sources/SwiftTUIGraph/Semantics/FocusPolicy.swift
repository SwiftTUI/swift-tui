package enum FocusParticipation: Equatable, Sendable {
  case automatic
  case included
  case excluded
}

package enum AutomaticFocusPolicy {
  private static let focusableAccessibilityRoles: Set<AccessibilityRole> = [
    .button,
    .disclosureGroup,
    .link,
    .list,
    .menu,
    .picker,
    .secureField,
    .slider,
    .stepper,
    .table,
    .tabView,
    .textEditor,
    .textField,
    .toggle,
  ]

  // Only the accessibility role decides automatic focus (F99). The name of a
  // view type does not: renaming a type would then change its focus without a
  // compiler error. Every focusable control of the framework resolves with an
  // `accessibilityRole`. A view whose role is not in
  // `focusableAccessibilityRoles` takes focus with `.focusable(true)`.
  // `FocusParticipationPolicyTests` reads the role type from the source and
  // fails for a role that has no decision.
  static func includesTopLevelFocus(
    kind: NodeKind,
    metadata: SemanticMetadata
  ) -> Bool {
    guard let accessibilityRole = metadata.accessibilityRole else {
      return false
    }
    return focusableAccessibilityRoles.contains(accessibilityRole)
  }
}

extension SemanticMetadata {
  package func participatesInTopLevelFocus(
    kind: NodeKind
  ) -> Bool {
    switch focusParticipation {
    case .included:
      return true
    case .excluded:
      return false
    case .automatic:
      return AutomaticFocusPolicy.includesTopLevelFocus(
        kind: kind,
        metadata: self
      )
    }
  }
}

extension ResolvedNode {
  package var participatesInTopLevelFocus: Bool {
    semanticMetadata.participatesInTopLevelFocus(kind: kind)
  }
}
