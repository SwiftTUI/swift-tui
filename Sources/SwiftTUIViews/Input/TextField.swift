import SwiftTUICore

/// Edits a single-line string binding using terminal keyboard input.
public struct TextField<Label: View>: PrimitiveView, IterativeResolvableView {
  package var text: Binding<String>
  package var prompt: Text?
  @State private var textInputValue = TextInputValue()
  private var label: Label
  private var showsLabel: Bool
  private var titleAccessibilityLabel: String?
  private let authoringScope: StateOwnerScope?

  public init<S: StringProtocol>(
    _ title: S,
    text: Binding<String>
  ) where Label == EmptyView {
    self.text = text
    let titleText = String(title)
    // SwiftUI treats the title as the field's label: it names the control
    // for accessibility and doubles as the placeholder while the field is
    // empty. Keep both roles.
    prompt = Text(titleText)
    titleAccessibilityLabel = titleText
    label = EmptyView()
    showsLabel = false
    authoringScope = currentStateOwnerScope()
  }

  public init(
    text: Binding<String>,
    prompt: Text? = nil,
    @ViewBuilder label: () -> Label
  ) {
    self.text = text
    self.prompt = prompt
    self.label = label()
    showsLabel = true
    authoringScope = currentStateOwnerScope()
  }

  package func makeResolveWork(
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return withDynamicPropertyUpdateScope(self, for: context) {
      resolvedNode(in: context).map { [$0] }
    }
  }
}

extension TextField {
  private func resolvedNode(
    in context: ResolveContext
  ) -> ResolveWork<ResolvedNode> {
    let styleEnvironment = context.environmentValues.styleEnvironmentSnapshot
    let isFocused =
      context.environmentValues.focusedIdentity(comparedAgainst: [context.identity])
      == context.identity
    let showsFocusEffect = context.environmentValues.isFocusEffectEnabled
    let isEnabled = context.environmentValues.isEnabled
    let textFieldStyle = context.environmentValues.textFieldStyle
    let cursorFollowsFocus = context.environmentValues.cursorFollowsFocus
    let chrome = textInputChrome(
      styleEnvironment: styleEnvironment,
      isEnabled: isEnabled,
      isFocused: isFocused && showsFocusEffect
    )
    let synchronizedValue = textInputValue.synchronized(with: text.wrappedValue)

    registerTextInputBinding(
      text,
      value: $textInputValue,
      traits: .singleLine,
      authoringScope: authoringScope,
      in: context
    )
    let display = TextInputDisplay(
      value: synchronizedValue,
      traits: .singleLine,
      prompt: prompt?.content,
      isFocused: isFocused,
      cursorFollowsFocus: cursorFollowsFocus,
      width: nil
    )
    let fallbackDisplay = TextInputDisplay(
      value: synchronizedValue,
      traits: .singleLine,
      prompt: prompt?.content,
      isFocused: isFocused,
      cursorFollowsFocus: false,
      width: nil
    )
    let configuration = TextFieldStyleConfiguration(
      displayText: fallbackDisplay.displayText,
      fieldContent: .init(
        displayText: display.displayText,
        displayRuns: display.displayRuns,
        ownerIdentity: context.identity,
        caretAnchor: display.caretAnchor,
        accessibilityText: .init(
          text: synchronizedValue.text,
          anchor: synchronizedValue.selection.anchor.rawValue,
          head: synchronizedValue.selection.head.rawValue,
          displayText: display.displayText),
        scrollsToCaret: isFocused
      ),
      isShowingPrompt: display.isShowingPrompt,
      label: .init(
        stateOwnerScope: authoringScope, accessibilityContext: label is Text ? nil : context
      ) { label.authoredAccessibilityLabel() },
      showsLabel: showsLabel,
      chrome: chrome,
      placeholderStyle: styleEnvironment.themeStyle(for: .placeholder),
      isEnabled: isEnabled,
      isFocused: isFocused,
      showsFocusEffect: showsFocusEffect,
      styleEnvironment: styleEnvironment
    )
    return textFieldStyle.resolveBody(
      configuration: configuration,
      in: context.child(component: .named("TextFieldBody"))
    ).flatMap { child in
      retainingAuthoredAccessibilitySlot(
        in: child, slot: configuration.label, required: showsLabel && !(label is Text),
        context: context)
    }.map { child in

      return ResolvedNode(
        identity: context.identity,
        kind: .view(.textField),
        children: [child],
        environmentSnapshot: context.environment,
        transactionSnapshot: context.transaction,
        semanticMetadata: focusableControlMetadata(
          focusInteractions: .edit,
          accessibilityRole: .textField
        ).namingControl(with: label).merging(
          SemanticMetadata(accessibilityLabel: titleAccessibilityLabel)
        ).accessibilityControl(
          .init(
            actions: [.focus, .setValue, .editText, .selectText],
            value: .text(synchronizedValue.text)))
      )

    }
  }
}
