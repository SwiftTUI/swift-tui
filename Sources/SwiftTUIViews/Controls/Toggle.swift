import SwiftTUICore

/// Toggles a boolean binding on or off.
public struct Toggle<Label: View>: PrimitiveView, IterativeResolvableView {
  package var isOn: Binding<Bool>
  private var label: Label
  private let authoringScope: StateOwnerScope?

  public init(
    isOn: Binding<Bool>,
    @ViewBuilder label: () -> Label
  ) {
    self.isOn = isOn
    self.label = label()
    authoringScope = currentStateOwnerScope()
  }

  public init<S: StringProtocol>(
    _ title: S,
    isOn: Binding<Bool>
  ) where Label == Text {
    self.isOn = isOn
    label = Text(String(title))
    authoringScope = currentStateOwnerScope()
  }

  package func makeResolveWork(
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    resolvedNode(in: context).map { [$0] }
  }
}

extension Toggle {
  private func resolvedNode(
    in context: ResolveContext
  ) -> ResolveWork<ResolvedNode> {
    let styleEnvironment = context.environmentValues.styleEnvironmentSnapshot
    let isFocused =
      context.environmentValues.focusedIdentity(comparedAgainst: [context.identity])
      == context.identity
    let showsFocusEffect = context.environmentValues.isFocusEffectEnabled
    let isPressed =
      context.environmentValues.pressedIdentity(comparedAgainst: [context.identity])
      == context.identity
    let isEnabled = context.environmentValues.isEnabled
    let binding = isOn

    if isEnabled {
      let binding = isOn
      let intake = HandlerDescriptorIntake(
        context: context,
        fallbackAuthoringScope: authoringScope
      )
      intake.registerAction(
        identity: context.identity,
        accessibilityHandler: { action in
          switch action {
          case .activate: binding.wrappedValue.toggle()
          case .setValue(.boolean(let next)):
            guard binding.wrappedValue != next else { return .unchanged }
            binding.wrappedValue = next
          default: return .unsupported
          }
          return .changed
        }
      ) {
        binding.wrappedValue.toggle()
        return true
      }
    }

    let configuration = ToggleStyleConfiguration(
      label: .init(
        stateOwnerScope: authoringScope, accessibilityContext: label is Text ? nil : context
      ) { label.authoredAccessibilityLabel() },
      isOn: enabledStyleBinding(binding, isEnabled: isEnabled),
      isMixed: false,
      isEnabled: isEnabled,
      isFocused: isFocused,
      showsFocusEffect: showsFocusEffect,
      isPressed: isPressed,
      styleEnvironment: styleEnvironment
    )
    return context.environmentValues.toggleStyle.resolveBody(
      configuration: configuration, in: context.child(component: .named("ToggleBody"))
    ).flatMap { child in
      retainingAuthoredAccessibilitySlot(
        in: child, slot: configuration.label, required: !(label is Text), context: context)
    }.map { child in

      return ResolvedNode(
        identity: context.identity,
        kind: .view(.toggle),
        children: [child],
        environmentSnapshot: context.environment,
        transactionSnapshot: context.transaction,
        semanticMetadata: focusableControlMetadata(
          focusInteractions: .activate,
          accessibilityRole: .toggle
        ).namingControl(with: label).accessibilityControl(
          .init(actions: [.focus, .activate, .setValue], value: .boolean(binding.wrappedValue)))
      )

    }
  }

}
