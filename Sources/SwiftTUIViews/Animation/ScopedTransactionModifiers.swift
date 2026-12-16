import SwiftTUICore

// MARK: - Public surface

extension View {
  /// Applies `animation` to the modifiers added inside `body` only; the
  /// iOS 17 scoped `animation(_:body:)` form.
  ///
  /// `body` receives a ``PlaceholderContentView`` standing in for this view.
  /// Modifiers it applies to the placeholder animate whenever their values
  /// change, while this view itself keeps the transaction in effect outside
  /// the modifier, so its own changes snap unless an enclosing scope
  /// animates them:
  ///
  /// ```swift
  /// Text(label)
  ///   .foregroundStyle(color)             // snaps
  ///   .animation(.easeInOut) { text in
  ///     text.offset(x: offsetX, y: 0)      // animates
  ///   }
  /// ```
  ///
  /// Passing `nil` disables animation for the modifiers in `body`.
  public func animation<Content: View>(
    _ animation: Animation?,
    @ViewBuilder body: @escaping @MainActor (PlaceholderContentView<Self>) -> Content
  ) -> some View {
    ScopedTransactionContent(
      base: self,
      transform: { $0.animation = animation },
      content: body
    )
  }

  /// Applies `transform` to the transaction seen by the modifiers added
  /// inside `body` only; the iOS 17 scoped `transaction(_:body:)` form.
  ///
  /// The wrapped view keeps the transaction in effect outside the modifier.
  /// See ``View/animation(_:body:)``.
  public func transaction<Content: View>(
    _ transform: @escaping @Sendable (inout Transaction) -> Void,
    @ViewBuilder body: @escaping @MainActor (PlaceholderContentView<Self>) -> Content
  ) -> some View {
    ScopedTransactionContent(base: self, transform: transform, content: body)
  }
}

// MARK: - ScopedTransactionContent

/// The view behind the scoped `body:` forms: resolves `content(placeholder)`
/// under the transformed transaction while the placeholder restores the
/// outer transaction for `base`, so only the modifiers applied in `content`
/// observe the transform.
package struct ScopedTransactionContent<Base: View, Content: View>: PrimitiveView,
  IterativeResolvableView
{
  package let base: Base
  package let transform: @Sendable (inout Transaction) -> Void
  package let content: @MainActor (PlaceholderContentView<Base>) -> Content
  private let stateOwnerScope: StateOwnerScope?

  package init(
    base: Base,
    transform: @escaping @Sendable (inout Transaction) -> Void,
    content: @escaping @MainActor (PlaceholderContentView<Base>) -> Content
  ) {
    self.base = base
    self.transform = transform
    self.content = content
    stateOwnerScope = currentStateOwnerScope()
  }

  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    let outer = context.transaction
    let placeholder = PlaceholderContentView(
      base, restoring: outer, override: context.propagated.authoredTransactionOverride)

    // Just like an unconditional edit, the scoped edit wins through nested
    // resolves. The placeholder restores the outer edit and its lifetime.
    let modifier = TransactionModifier { [transform] transaction in
      transform(&transaction)
      transaction.customValues[ObjectIdentifier(ScopedStyleAnimationContextKey.self)] =
        AnyHashableSendable(true)
    }
    var childContext = context.child(component: .named("body"))
    modifier.apply(to: &childContext)
    childContext.propagated.authoredTransactionOverride =
      context.propagated.authoredTransactionOverride.appending(modifier)

    let view = withStateOwnerScope(stateOwnerScope) {
      context.trackingObservableAccess {
        content(placeholder)
      }
    }
    return resolveNodeWork(view, in: childContext).map { bodyNode in

      // The scope root carries the outer transaction: the controller computes
      // this node's effective transaction the ordinary way and hands it down
      // for the placeholder's `restoresOuter` hop to inherit from.
      var snapshot = outer
      snapshot.scopeRole = .scopeRoot
      return [
        ResolvedNode(
          identity: context.identity,
          kind: .view(.scopedTransaction),
          children: [bodyNode],
          environmentSnapshot: context.environment,
          transactionSnapshot: snapshot
        )
      ]
    }
  }
}
