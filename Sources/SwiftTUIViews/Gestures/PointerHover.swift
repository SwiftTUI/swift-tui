public import SwiftTUICore

extension View {
  /// Runs `action` as the pointer enters, moves within, and exits this view.
  public func onPointerHover(
    _ action: @escaping @MainActor @Sendable (HoverPhase) -> Void
  ) -> some View {
    onPointerHover(isEnabled: true, action)
  }

  func onPointerHover(
    isEnabled: Bool,
    _ action: @escaping @MainActor @Sendable (HoverPhase) -> Void
  ) -> some View {
    modifier(
      PointerHoverModifier(
        stateOwnerScope: currentImperativeStateOwnerScopeSnapshot(),
        isEnabled: isEnabled, action: action
      )
    )
  }
}

@MainActor
public struct PointerHoverModifier: IterativePrimitiveViewModifier, Sendable {
  let stateOwnerScope: ImperativeStateOwnerScopeSnapshot?
  let isEnabled: Bool
  let action: @MainActor @Sendable (HoverPhase) -> Void

  package init(
    stateOwnerScope: ImperativeStateOwnerScopeSnapshot? = nil,
    isEnabled: Bool = true,
    action: @escaping @MainActor @Sendable (HoverPhase) -> Void
  ) {
    self.stateOwnerScope = stateOwnerScope
    self.isEnabled = isEnabled
    self.action = action
  }

  package func makeResolveWork<Content: View>(
    content: ModifierResolveInputs<Content>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      guard isEnabled else { return [completed] }
      var node = completed
      // Key the hover route on the nearest entity-rerooted descendant, like
      // `.gesture(_:)`: the chain node's structural identity embeds enclosing
      // conditional branches, so a branch flip at a stable `.id` would re-key
      // the route and fabricate a fresh enter instead of continuing the hover.
      let routeIdentity = gestureRouteIdentity(for: node)
      let route = runtimePrimaryRoute(for: routeIdentity)
      // Restore the imperative authoring scope when dispatching, matching
      // `Button`/`onKeyPress`: without it a `@State` mutation inside the hover
      // handler is not attributed to an owner node, so it never schedules a frame
      // and the hover-driven state change is not rendered.
      let intake = HandlerDescriptorIntake(
        context: context,
        preferringSnapshot: stateOwnerScope
      )
      intake.registerPointerHoverHandler(
        route: route,
        structuralKey: node.identity,
        handler: action
      )
      var hoverMetadata = SemanticMetadata(
        participatesInPointerHitTesting: true,
        allowsHitTesting: true
      )
      if routeIdentity != node.identity {
        hoverMetadata.explicitRouteIdentity = routeIdentity
      }
      node.semanticMetadata = node.semanticMetadata.merging(hoverMetadata)
      return [node]

    }
  }
}
