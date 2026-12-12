public import SwiftTUICore

extension View {
  public func id<ID: Hashable & Sendable>(_ id: ID) -> some View {
    modifier(IDModifier(id: id))
  }

  package func id(_ identity: Identity) -> some View {
    modifier(ExactIdentityModifier(identity: identity))
  }

  package func layoutMetadata(_ metadata: LayoutMetadata) -> some View {
    modifier(LayoutMetadataModifier(metadata: metadata))
  }

  public func layoutValue<Key: LayoutValueKey>(
    key: Key.Type,
    value: Key.Value
  ) -> some View {
    modifier(LayoutValueModifier<Key>(value: value))
  }

  public func alignmentGuide(
    _ alignment: HorizontalAlignment,
    computeValue: @escaping @Sendable (ViewDimensions) -> Int
  ) -> some View {
    modifier(
      HorizontalAlignmentGuideModifier(
        alignment: alignment,
        computeValue: computeValue
      )
    )
  }

  public func alignmentGuide(
    _ alignment: VerticalAlignment,
    computeValue: @escaping @Sendable (ViewDimensions) -> Int
  ) -> some View {
    modifier(
      VerticalAlignmentGuideModifier(
        alignment: alignment,
        computeValue: computeValue
      )
    )
  }

  package func drawMetadata(_ metadata: DrawMetadata) -> some View {
    modifier(DrawMetadataModifier(metadata: metadata))
  }

  public func opacity(_ opacity: Double) -> some View {
    self.drawMetadata(.init(opacity: opacity))
  }

  public func semanticMetadata(_ metadata: SemanticMetadata) -> some View {
    modifier(SemanticMetadataModifier(metadata: metadata))
  }

  public func accessibilityRole(_ role: AccessibilityRole) -> some View {
    semanticMetadata(.init(accessibilityRole: role))
  }

  public func accessibilityLabel(_ label: String) -> some View {
    semanticMetadata(.init(accessibilityLabel: label))
  }

  public func accessibilityHint(_ hint: String) -> some View {
    semanticMetadata(.init(accessibilityHint: hint))
  }

  /// Supplies widget states, reading structure and same-scene relationships.
  /// Individual specified properties override earlier values in the modifier chain.
  public func accessibilityProperties(_ properties: AccessibilityProperties) -> some View {
    var metadata = SemanticMetadata()
    metadata.accessibilityProperties = properties
    return semanticMetadata(metadata)
  }

  public func accessibilityHidden(_ hidden: Bool = true) -> some View {
    semanticMetadata(.init(accessibilityHidden: hidden))
  }

  public func accessibilityLiveRegion(
    _ politeness: AccessibilityPoliteness
  ) -> some View {
    semanticMetadata(.init(accessibilityLiveRegion: politeness))
  }

  /// Sets the local cell used by cursor-following accessibility mode.
  ///
  /// The anchor is relative to this view's semantic bounds and is clamped to
  /// their cells using overflow-safe coordinates. It does not change focus
  /// traversal or hit testing. The terminal runtime uses it only when
  /// cursor-following is enabled.
  public func accessibilityCursorAnchor(_ anchor: CellPoint) -> some View {
    semanticMetadata(.init(accessibilityCursorAnchor: anchor))
  }

  public func focusable(
    _ isFocusable: Bool = true,
    interactions: FocusInteractions = .automatic
  ) -> some View {
    semanticMetadata(
      .init(
        isFocusable: isFocusable,
        focusInteractions: interactions,
        participatesInPointerHitTesting: true
      )
    )
  }

  public func allowsHitTesting(_ allowed: Bool) -> some View {
    semanticMetadata(.init(allowsHitTesting: allowed))
  }

  public func focusEffectDisabled(
    _ disabled: Bool = true
  ) -> some View {
    environment(\.isFocusEffectEnabled, !disabled)
  }

  /// Groups the focusable views in this view into one focus scope.
  ///
  /// A directional focus move prefers a view of the same scope. When the
  /// focused view goes away, focus stays in the scope if a view is left there.
  ///
  /// The modifier only marks the view. It registers no scope for default
  /// focus, so it has no effect on ``View/prefersDefaultFocus(_:in:)``. Use
  /// ``View/focusScope(_:)`` with a namespace for that.
  public func focusScope() -> some View {
    semanticMetadata(
      focusStructureMetadata(scopeBoundary: true)
    )
  }

  public func focusSection() -> some View {
    semanticMetadata(
      focusStructureMetadata(sectionBoundary: true)
    )
  }

  public func environment<Value>(
    _ keyPath: WritableKeyPath<EnvironmentValues, Value>,
    _ value: Value
  ) -> some View {
    modifier(
      EnvironmentWritingModifier(
        keyPath: keyPath,
        value: value
      )
    )
  }

  public func transformEnvironment<Value>(
    _ keyPath: WritableKeyPath<EnvironmentValues, Value>,
    transform: @escaping (inout Value) -> Void
  ) -> some View {
    modifier(
      EnvironmentTransformModifier(
        keyPath: keyPath,
        transform: transform
      )
    )
  }
}

package func focusableControlMetadata(
  isFocusable: Bool? = nil,
  focusInteractions: FocusInteractions = .automatic,
  scrollRole: ScrollRole? = nil,
  accessibilityRole: AccessibilityRole? = nil
) -> SemanticMetadata {
  var metadata = SemanticMetadata(
    isFocusable: isFocusable,
    focusInteractions: focusInteractions,
    participatesInPointerHitTesting: true,
    scrollRole: scrollRole,
    accessibilityRole: accessibilityRole
  )
  metadata.accessibilityControl = .init(
    actions: focusInteractions == .activate ? [.focus, .activate] : [.focus])
  return metadata
}

/// Semantics for a scroll view container.
///
/// `capturesPointerOnPress` mirrors the host's
/// ``PointerInputCapabilities/supportsScrollPanning`` declaration. When it is
/// on, the pointer is captured on press so a drag that begins on scroll
/// content routes its whole `.dragged`/`.up` stream to the scroll view for
/// direct-manipulation panning (the body handler still only claims the
/// `.down` while content overflows, so non-scrollable presses bubble). When
/// the host does not pan by dragging, the body must not capture at all — a
/// captured press over scroll content would swallow the interaction stream
/// nothing is going to use.
package func scrollViewMetadata(
  accessibilityRole: AccessibilityRole,
  capturesPointerOnPress: Bool
) -> SemanticMetadata {
  .init(
    isFocusable: true,
    focusInteractions: .edit,
    participatesInPointerHitTesting: true,
    captureOnPress: capturesPointerOnPress,
    scrollRole: .scrollView,
    accessibilityRole: accessibilityRole
  )
}

package func focusStructureMetadata(
  scopeBoundary: Bool = false,
  sectionBoundary: Bool = false
) -> SemanticMetadata {
  .init(
    focusScopeBoundary: scopeBoundary,
    focusSectionBoundary: sectionBoundary
  )
}

public struct IDModifier<ID: Hashable & Sendable>: IterativePrimitiveViewModifier, Sendable,
  Equatable
{
  package var id: ID

  package init(id: ID) {
    self.id = id
  }

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let entityIdentity = resolveEntityRouteIdentity(in: context)
    let explicitIdentity = context.identity.explicitID(id)
    let routedContext = context.replacingIdentity(with: explicitIdentity)
    let route = ResolveEntityRoute(
      identity: entityIdentity,
      structuralPath: context.structuralPath
    )
    // The enclosing entity (for example a ForEach row or another .id) and
    // this boundary have independent state lifetimes. Preserve both nodes,
    // just as an exact-identity boundary does, instead of resetting slots on
    // the enclosing owner every time the inner modifier is re-evaluated.
    // A different committed occupant alone may be this same boundary's old
    // ID. Only a live enclosing route proves simultaneous co-residency; a
    // changed ID at this boundary must retire its previous state and archives.
    if let slotNode = ViewNodeContext.current,
      let enclosingEntity = ResolveEntityRouteStorage.current?.identity,
      let occupant = context.viewGraph?.entityOccupant(of: slotNode),
      occupant == enclosingEntity, occupant != entityIdentity
    {
      return withResolveEntityRoute(route) {
        resolveNodeWork(
          EntityRootedChainContent(
            content: content,
            entityIdentity: entityIdentity,
            entityStructuralPath: context.structuralPath
          ),
          in: routedContext
        )
      }.map { hosted in
        [
          ResolvedNode(
            identity: context.identity,
            kind: .view(.explicitIdentityHost),
            children: [hosted],
            environmentSnapshot: context.environment,
            transactionSnapshot: context.transaction
          )
        ]
      }
    }
    context.viewGraph?.prepareEntityRoutedOwner(
      entityIdentity,
      for: ViewNodeContext.current
    )
    return withResolveEntityRoute(route) {
      content.resolveOwnedWork(in: routedContext)
    }.map { completed in
      var resolved = completed
      resolved.attachingEntityIdentity(
        entityIdentity,
        at: context.structuralPath
      )
      return [resolved]
    }
  }
}

extension IDModifier: EntityRouteProvidingModifier {
  package func resolveEntityRouteIdentity(in context: ResolveContext) -> EntityIdentity {
    let entity = EntityIdentity(id)
    return context.viewGraph?.claimValueEntity(
      entity, at: context.structuralPath, slot: context.identity) ?? entity
  }
}

@MainActor
private func exactEntityIdentity(
  _ identity: Identity,
  occurrence: Int = 0,
  in context: ResolveContext
) -> EntityIdentity {
  let scope =
    ResolveEntityRouteStorage.current?.identity
    ?? EntityIdentity(context.structuralPath.identityProjection)
  return EntityIdentity(
    exactIdentity: identity,
    occurrence: occurrence,
    scope: scope
  )
}

package struct ExactIdentityModifier: IterativePrimitiveViewModifier, Sendable, Equatable {
  package var identity: Identity

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let slotNode = ViewNodeContext.current
    // Duplicate `.id(exact)` siblings under one body are distinct runtime
    // lifetimes. Claim this chain's occurrence before the entity claim so the
    // second sibling routes to its own home instead of thrashing the primary's.
    let occurrence =
      slotNode?.claimExactIdentityOccurrence(
        for: identity,
        at: context.structuralPath
      ) ?? 0
    let entityIdentity = exactEntityIdentity(
      identity,
      occurrence: occurrence,
      in: context
    )
    let routedContext = context.replacingIdentity(with: identity)
    let route = ResolveEntityRoute(
      identity: entityIdentity,
      structuralPath: context.structuralPath,
      escapesHostingBoundary: true
    )
    // Nested exact IDs need separate nodes so both identity boundaries exist
    // in the graph. The inner entity is scoped to the enclosing entity above,
    // so this node survives moves within that ancestor lifetime but is removed
    // when the ancestor ID changes.
    if !context.entityHosting,
      let slotNode,
      let occupant = context.viewGraph?.entityOccupant(of: slotNode),
      occupant != entityIdentity
    {
      return withResolveEntityRoute(route) {
        resolveNodeWork(
          EntityRootedChainContent(
            content: content,
            entityIdentity: entityIdentity,
            entityStructuralPath: context.structuralPath
          ),
          in: routedContext
        )
      }.map { hosted in
        return [
          ResolvedNode(
            identity: context.identity,
            kind: .view(.explicitIdentityHost),
            children: [hosted],
            environmentSnapshot: context.environment,
            transactionSnapshot: context.transaction
          )
        ]
      }
    }
    if !context.entityHosting {
      context.viewGraph?.prepareEntityRoutedOwner(
        entityIdentity,
        for: slotNode
      )
    }
    return withResolveEntityRoute(route) {
      content.resolveOwnedWork(in: routedContext)
    }.map { completed in
      var resolved = completed
      resolved.attachingEntityIdentity(
        entityIdentity,
        at: context.structuralPath
      )
      return [resolved]
    }
  }
}

private struct EntityRootedChainContent<Base: View>: PrimitiveView, IterativeResolvableView {
  let content: ModifierResolveInputs<Base>
  let entityIdentity: EntityIdentity
  let entityStructuralPath: StructuralPath

  var body: Never {
    fatalError("EntityRootedChainContent is resolved directly.")
  }

  func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    content.resolveOwnedWork(in: context).map { completed in
      var resolved = completed
      resolved.attachingEntityIdentity(
        entityIdentity,
        at: entityStructuralPath
      )
      return [resolved]
    }
  }
}

extension ExactIdentityModifier: EntityRouteProvidingModifier {
  package func resolveEntityRouteIdentity(in context: ResolveContext) -> EntityIdentity {
    exactEntityIdentity(identity, in: context)
  }

  package var providesHostEscapingEntityRoute: Bool { true }
}

package struct LayoutMetadataModifier: IterativePrimitiveViewModifier, Sendable {
  package var metadata: LayoutMetadata

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      var node = completed
      node.layoutMetadata = node.layoutMetadata.merging(metadata)
      return [node]

    }
  }
}

public struct LayoutValueModifier<Key: LayoutValueKey>: IterativePrimitiveViewModifier {
  var value: Key.Value

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      var node = completed
      node.layoutMetadata = node.layoutMetadata.settingLayoutValue(
        value,
        for: ObjectIdentifier(Key.self),
        debugName: String(reflecting: Key.self),
        debugValue: String(describing: value)
      )
      return [node]

    }
  }
}

public struct HorizontalAlignmentGuideModifier: IterativePrimitiveViewModifier, Sendable {
  var alignment: HorizontalAlignment
  var computeValue: @Sendable (ViewDimensions) -> Int

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      var node = completed
      node.layoutMetadata = node.layoutMetadata.settingHorizontalAlignmentGuide(
        alignment,
        debugName: alignment.debugName,
        computeValue: computeValue
      )
      return [node]

    }
  }
}

public struct VerticalAlignmentGuideModifier: IterativePrimitiveViewModifier, Sendable {
  var alignment: VerticalAlignment
  var computeValue: @Sendable (ViewDimensions) -> Int

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      var node = completed
      node.layoutMetadata = node.layoutMetadata.settingVerticalAlignmentGuide(
        alignment,
        debugName: alignment.debugName,
        computeValue: computeValue
      )
      return [node]

    }
  }
}

public struct DrawMetadataModifier: IterativePrimitiveViewModifier, Sendable, Equatable {
  package var metadata: DrawMetadata

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      var node = completed
      let opacityIsInnermost = node.drawMetadata.baseStyle.explicitOpacity == nil
      node.drawMetadata = node.drawMetadata.merging(metadata)
      if !metadata.shapeClips.isEmpty {
        // The mask belongs to this modifier's scope, not the content's
        // (STUI-1319).
        node.recordClipShapeAnimationScope(context.transaction)
      }
      if opacityIsInnermost, metadata.baseStyle.explicitOpacity != nil {
        // So does the opacity, unless the content already carries one: the
        // innermost opacity decides the shared slot (STUI-1325).
        node.recordOpacityAnimationScope(context.transaction)
      }
      return [node]

    }
  }
}

package struct DrawEffectModifier: IterativePrimitiveViewModifier, Sendable, Equatable {
  package var effect: DrawEffect?

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      var node = completed
      guard let effect else { return [node] }
      node.drawEffects.append(effect)
      if effect == .compositingGroup {
        node.surfaceComposition = .init(
          role: .isolatedCompositingGroup,
          stableKey: node.identity.path,
          invalidationScope: .compositedBounds
        )
      }
      return [node]

    }
  }
}

public struct SemanticMetadataModifier: IterativePrimitiveViewModifier, Sendable, Equatable {
  package var metadata: SemanticMetadata

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    if metadata == SemanticMetadata(accessibilityHidden: true) {
      // Hiding is a subtree mask, so preserve it on every layout element.
      // A normalized multi-element group may be spliced by a conditional or
      // enclosing builder, discarding a flag attached only to that group.
      return content.resolveElementsWork(in: context).map { completed in
        completed.map { completed in
          var node = completed
          node.semanticMetadata.accessibilityHidden = true
          return node
        }
      }
    }
    return content.resolveWork(in: context).map { completed in
      if let label = metadata.accessibilityLabel,
        metadata == SemanticMetadata(accessibilityLabel: label),
        let scroll = completed.applyingScrollAccessibilityLabel(label)
      {
        return [scroll]
      }
      var node = completed
      node.semanticMetadata = node.semanticMetadata.merging(metadata)
      return [node]

    }
  }
}

extension SemanticMetadataModifier: TabItemMetadataProvidingModifier {
  package var tabItemMetadataContribution: PeekedTabChildMetadata {
    PeekedTabChildMetadata(
      label: metadata.tabItemLabel,
      tag: metadata.selectionTag
    )
  }
}

public struct EnvironmentWritingModifier<Value>: IterativePrimitiveViewModifier,
  ContextEditingPrimitiveViewModifier
{
  package var keyPath: WritableKeyPath<EnvironmentValues, Value>
  package var value: Value

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveElementsWork(
      in: content.preparedDynamicPropertyContext(in: context)
        ?? dynamicPropertyContentPreparation(content: content, in: context)
    )
  }

  package func dynamicPropertyContentPreparation<Base: View>(
    content _: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveContext {
    recordingScopedStyleWrite(keyPath, in: context.settingEnvironment(keyPath, to: value))
  }
}

public struct EnvironmentTransformModifier<Value>: IterativePrimitiveViewModifier,
  ContextEditingPrimitiveViewModifier
{
  package var keyPath: WritableKeyPath<EnvironmentValues, Value>
  package var transform: (inout Value) -> Void

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let transformed =
      content.preparedDynamicPropertyContext(in: context)
      ?? dynamicPropertyContentPreparation(content: content, in: context)
    return content.resolveElementsWork(in: transformed)
  }

  package func dynamicPropertyContentPreparation<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveContext {
    let transformed = context.transformingEnvironment(keyPath) { value in
      content.withAuthoredClosureScope {
        transform(&value)
      }
    }
    return recordingScopedStyleWrite(keyPath, in: transformed)
  }
}

extension SemanticMetadata {
  package func accessibilityControl(_ control: AccessibilityControlState) -> Self {
    var copy = self
    copy.accessibilityControl = control
    return copy
  }
}
