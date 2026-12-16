import SwiftTUICore

/// A type-erased terminal view.
///
/// Use `AnyView` when a call site must store heterogeneous view values while
/// still participating in the normal authored `View` surface. Prefer typed
/// `@ViewBuilder` composition and generic `Content: View` storage when those
/// are practical. See the ``AnyView`` article for usage examples and identity
/// behavior.
public struct AnyView: PrimitiveView, IterativeResolvableView {
  // Each erased closure can capture another erased view. A checkpoint may
  // drop the entire chain in one release, independently of frame-tree owners.
  #if os(WASI)
    private let box: IterativeRelease<AnyViewStorage>
    private var storage: AnyViewStorage { box.value }
  #else
    private let storage: AnyViewStorage
  #endif

  package init<V: View>(
    scoped view: V,
    stateOwnerScope: StateOwnerScope?
  ) {
    #if os(WASI)
      box = IterativeRelease(Self.makeStorage(view, stateOwnerScope: stateOwnerScope))
    #else
      storage = Self.makeStorage(view, stateOwnerScope: stateOwnerScope)
    #endif
  }

  /// Erases the concrete type of `view`.
  ///
  /// Prefer typed `@ViewBuilder` composition and generic storage over storing
  /// the erased result; see the ``AnyView`` article for identity and state
  /// behavior.
  public init<V: View>(_ view: V) {
    self.init(scoped: view, stateOwnerScope: nil)
  }

  public var body: Never {
    fatalError("AnyView is a type-erased view.")
  }

  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    // The concrete logical type remains part of identity. A reload session
    // supplies only compiler-generated module aliases, so an ABI namespace
    // change cannot masquerade as a different authored payload type.
    let component = HotReloadTypeNames.canonical(
      storage.typeID.identityComponent.rawValue,
      aliases: context.viewGraph?.hotReloadTypeAliases ?? [:])
    return makeResolveWork(in: context, payloadIdentity: .init(rawValue: component))
  }

  /// A generation-scoped runtime host supplies its own disjoint lifetime root.
  /// Ordinary AnyView resolution always retains the concrete-type component.
  package func makeResolveWork(
    in context: ResolveContext, payloadIdentity: IdentityComponent
  ) -> ResolveWork<[ResolvedNode]> {
    let payloadContext = context.child(component: payloadIdentity)
    // The payload's stored view resolves through this Content node — a
    // non-transparent hosting boundary. Host-escaping entity routes must not
    // be claimed here (see `ResolveContext.entityHosting`).
    let contentContext = payloadContext.child(component: .named("Content")).asEntityHost()
    return storage.resolve(contentContext).map { content in

      if declaredChildShape(content, under: contentContext.identity) == .group {
        // A multi-element erased payload normalized to a synthesized group at
        // the content identity. Hoist the elements: the enclosing `resolveNode`
        // re-normalizes them into a group at this AnyView's own identity, which
        // the container child walk splices into its declared children — so the
        // erased content lays out exactly like the same elements authored
        // inline (a two-element payload inside a VStack occupies two stack
        // slots, not one overlaid box). The hoisted elements keep their
        // type-keyed content identities, so a payload type swap still replaces
        // the whole subtree. The group's minted content node is spliced out of
        // every children array; resolve-lifetime scope automatically owns that
        // detached mint at the nearest declaring host.
        context.viewGraph?.reportDetachedResolvedLifetimeResult(content)
        return content.children
      }

      let payloadShell = ResolvedNode(
        identity: payloadContext.identity,
        kind: .view(.anyViewPayload),
        typeDiscriminator: storage.typeID.typeDiscriminator,
        environmentSnapshot: context.environment,
        transactionSnapshot: context.transaction
      )
      context.viewGraph?.prepareStructuralChildren(
        for: context.identity,
        children: [payloadShell]
      )
      let payload = ResolvedNode(
        identity: payloadContext.identity,
        kind: .view(.anyViewPayload),
        typeDiscriminator: storage.typeID.typeDiscriminator,
        children: [content],
        environmentSnapshot: context.environment,
        transactionSnapshot: context.transaction
      )

      return [
        ResolvedNode(
          identity: context.identity,
          kind: .view(.anyView),
          typeDiscriminator: ObjectIdentifier(AnyView.self),
          children: [payload],
          environmentSnapshot: context.environment,
          transactionSnapshot: context.transaction
        )
      ]
    }
  }

  private static func makeStorage<V: View>(
    _ view: V,
    stateOwnerScope: StateOwnerScope?
  ) -> AnyViewStorage {
    AnyViewStorage(
      typeID: .init(V.self),
      stateOwnerScope: stateOwnerScope,
      resolve: { context in
        resolveNodeWork(
          view,
          in: context,
          stateOwnerScopeOverride: stateOwnerScope
        )
      }
    )
  }
}

private struct AnyViewStorage {
  let typeID: ErasedViewTypeID
  let stateOwnerScope: StateOwnerScope?
  let resolve: @MainActor (ResolveContext) -> ResolveWork<ResolvedNode>
}

extension AnyView: TypeErasingWrapperMarker {}
