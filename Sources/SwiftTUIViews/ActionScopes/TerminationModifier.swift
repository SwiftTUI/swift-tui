public import SwiftTUICore

extension View {
  /// Registers a handler that runs before the interactive session terminates.
  ///
  /// Return `.cancel` to keep the session alive for cancellable requests such
  /// as configured exit keys and host termination signals. Input-stream EOF
  /// still ends the session after handlers run.
  @MainActor
  public func onTerminationRequest(
    perform action: @escaping @MainActor @Sendable (TerminationRequest) -> TerminationDisposition
  ) -> ModifiedContent<Self, TerminationRequestModifier> {
    modifier(
      TerminationRequestModifier(
        stateOwnerScope: currentImperativeStateOwnerScopeSnapshot(),
        action: action
      )
    )
  }
}

public struct TerminationRequestModifier: IterativePrimitiveViewModifier, Sendable {
  package let stateOwnerScope: ImperativeStateOwnerScopeSnapshot?
  package let action: @MainActor @Sendable (TerminationRequest) -> TerminationDisposition

  package init(
    stateOwnerScope: ImperativeStateOwnerScopeSnapshot?,
    action: @escaping @MainActor @Sendable (TerminationRequest) -> TerminationDisposition
  ) {
    self.stateOwnerScope = stateOwnerScope
    self.action = action
  }

  package func makeResolveWork<Content: View>(
    content: ModifierContentInputs<Content>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      let node = completed
      let intake = HandlerDescriptorIntake(
        context: context,
        preferringSnapshot: stateOwnerScope
      )
      intake.registerTerminationHandler(
        identity: node.identity,
        handler: action
      )
      return [node]

    }
  }
}
