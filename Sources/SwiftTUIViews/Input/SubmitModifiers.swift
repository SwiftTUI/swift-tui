import SwiftTUICore

private enum SubmitActionKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue: SubmitAction? = nil
}

extension EnvironmentValues {
  package var submitAction: SubmitAction? {
    get { self[SubmitActionKey.self] }
    set { self[SubmitActionKey.self] = newValue }
  }
}

extension View {
  /// Adds an action to perform when the user submits a value from a text
  /// input inside this view.
  ///
  /// By default, Return submits a focused `TextField` or `SecureField`
  /// and inserts a newline in a `TextEditor`. Bind a chord to
  /// `TextEditingCommand.submit` to submit from a multiline editor.
  /// Every enclosing `onSubmit` action runs, innermost first, unless a
  /// `submitScope(_:)` boundary stops submissions from propagating further
  /// up. When no `onSubmit` action encloses a field, Return keeps its
  /// default routing.
  @MainActor
  public func onSubmit(
    _ action: @escaping @MainActor @Sendable () -> Void
  ) -> ModifiedContent<Self, SubmitActionModifier> {
    modifier(
      SubmitActionModifier(
        stateOwnerScope: currentImperativeStateOwnerScopeSnapshot(),
        action: action
      )
    )
  }

  /// Prevents text-input submissions inside this view from reaching
  /// `onSubmit` actions declared above it.
  @MainActor
  public func submitScope(
    _ isBlocking: Bool = true
  ) -> ModifiedContent<Self, SubmitScopeModifier> {
    modifier(SubmitScopeModifier(isBlocking: isBlocking))
  }
}

public struct SubmitActionModifier: IterativePrimitiveViewModifier,
  ContextEditingPrimitiveViewModifier, Sendable
{
  package let stateOwnerScope: ImperativeStateOwnerScopeSnapshot?
  package let action: @MainActor @Sendable () -> Void

  package init(
    stateOwnerScope: ImperativeStateOwnerScopeSnapshot?,
    action: @escaping @MainActor @Sendable () -> Void
  ) {
    self.stateOwnerScope = stateOwnerScope
    self.action = action
  }

  package func makeResolveWork<Content: View>(
    content: ModifierResolveInputs<Content>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let prepared =
      content.preparedDynamicPropertyContext(in: context)
      ?? dynamicPropertyContentPreparation(content: content, in: context)
    return content.resolveElementsWork(in: prepared)
  }

  package func dynamicPropertyContentPreparation<Content: View>(
    content _: ModifierResolveInputs<Content>,
    in context: ResolveContext
  ) -> ResolveContext {
    let composed = SubmitAction(
      stateOwnerScope: stateOwnerScope,
      action: action,
      inherited: context.environmentValues.submitAction
    )
    return context.settingEnvironment(\.submitAction, to: composed)
  }
}

public struct SubmitScopeModifier: IterativePrimitiveViewModifier, Sendable, Equatable {
  package let isBlocking: Bool

  package init(isBlocking: Bool) {
    self.isBlocking = isBlocking
  }

  package func makeResolveWork<Content: View>(
    content: ModifierResolveInputs<Content>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    guard isBlocking else {
      return content.resolveElementsWork(in: context)
    }
    return content.resolveElementsWork(
      in: context.settingEnvironment(\.submitAction, to: nil)
    )
  }
}
