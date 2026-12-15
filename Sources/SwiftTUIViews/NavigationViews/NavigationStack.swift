public import SwiftTUICore

/// A data-driven destination host for terminal-native surface replacement.
///
/// `NavigationStack` has no built-in chrome. It renders the root content when
/// its path and destination bindings are inactive, and renders the topmost
/// destination declared by that data otherwise.
public struct NavigationStack<Root: View>: PrimitiveView, ActionScope, IterativeResolvableView {
  /// The framework-derived identity used by the stack's `ActionScope`
  /// conformance.
  ///
  /// Stack lifetime and navigation identity follow structural view identity.
  /// Callers do not supply an identifier to the initializer.
  public let id: AnyID
  private let pathBinding: NavigationPathBinding?
  private let root: Root

  public init(
    @ViewBuilder root: () -> Root
  ) {
    id = implicitNavigationStackID()
    pathBinding = nil
    self.root = root()
  }

  /// Creates a stack whose pushed destinations are derived from `path`.
  ///
  /// Append values to push, remove the last value to pop, and remove every
  /// value to return to the root. Register the matching view builder with
  /// ``View/navigationDestination(for:destination:)`` inside the stack.
  public init<Element: Hashable & Sendable>(
    path: Binding<[Element]>,
    @ViewBuilder root: () -> Root
  ) {
    id = implicitNavigationStackID()
    pathBinding = NavigationPathBinding(path)
    self.root = root()
  }

  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    return withDynamicPropertyUpdateScope(self, for: context) {
      resolvedNode(in: context).map { [$0] }
    }
  }

  private func resolvedNode(in context: ResolveContext) -> ResolveWork<ResolvedNode> {
    // Publish this stack's identity as the declaration scope for the
    // `navigationDestination(...)` modifiers resolving in its subtree. The
    // stack's identity is structural (position-based) and sits outside any
    // branch its root toggles, so it is stable
    // per stack and unique across sibling stacks — the branch-independent,
    // per-stack-unique root a stable-`.id` source needs for its pushed surface
    // (see `navigationDestinationDeclarationRoot`).
    let rootContext =
      context
      .child(component: .named("Root"))
      .settingEnvironment(\.navigationDestinationDeclarationScope, to: context.identity)
    return root.resolveWork(in: rootContext).flatMap { rootNode in
      resolveValuePath(
        from: rootNode,
        pathBinding: pathBinding,
        in: context
      ).flatMap { pathResolution in
        resolveActiveDestinationChain(
          from: pathResolution.visibleNode,
          in: context,
          initial: pathResolution
        ).map { resolution in

          // While a destination is presented, the root subtree stays resolved every
          // frame (its state must survive the push) but is absent from this stack's
          // committed children — reachable through neither committed values nor
          // parent links. Resolve-lifetime scope owns the detached value at the
          // nearest declaring host so owner churn/removal tears it down.
          if resolution.visibleNode.identity != rootNode.identity {
            context.viewGraph?.reportDetachedResolvedLifetimeResult(rootNode)
          }

          // Record the pushed-destination surface content nodes this stack resolved
          // so the finalize barrier can retire a surface the stack minted last frame
          // but reminted this frame (a `.id("…-\(gen)")` folded onto this stack node
          // bumps its declaration root each generation). Such a surface's content is
          // orphaned by the fold's chain collapse — parented by neither a committed
          // child nor a detached-hosted edge — so only this diff finds it. Keyed by
          // the host node's stable ViewNodeID across the churn.
          if let hostNodeID = ViewNodeContext.current?.viewNodeID {
            context.viewGraph?.recordActiveNavigationSurfaces(
              hostNodeID: hostNodeID,
              contentNodeIDs: Set(resolution.activeSurfaceContentNodeIDs)
            )
          }

          // A NavigationStack is a command host (Role A): a focus scope, not a focus
          // target. Tab passes through to the focusable item leaves of the visible
          // destination; the stack itself is never a Tab stop.
          var metadata = focusStructureMetadata(scopeBoundary: true)
          metadata.isCommandHost = true

          var visibleContent = resolution.visibleNode
          visibleContent.semanticMetadata.isAccessibilityContent = true
          var stackNode = ResolvedNode(
            identity: context.identity,
            kind: .view(.navigationStack),
            children: [visibleContent],
            environmentSnapshot: context.environment,
            transactionSnapshot: context.transaction,
            semanticMetadata: metadata
          )

          var preferences = resolution.accumulatedPreferences
          preferences.merge(resolution.visibleNode.preferenceValues)
          preferences[NavigationDestinationDeclarationPreferenceKey.self] = .init()
          preferences[NavigationValueDestinationPreferenceKey.self] = .init()

          let navigationTitle = resolution.visibleNode.preferenceValues[
            NavigationTitlePreferenceKey.self]
          stackNode.semanticMetadata.accessibilityRole = .region
          stackNode.semanticMetadata.accessibilityLabel = navigationTitle ?? "Navigation"
          if let dismiss = resolution.popEntries.last?.dismiss {
            installAccessibilityFocusActions(on: &stackNode)
            stackNode.semanticMetadata.accessibilityControl = .init(
              actions: [.accessibilityFocus, .accessibilityBlur, .custom], customActions: ["Back"])
            HandlerDescriptorIntake(context: context).composeAccessibilityAction(
              identity: context.identity, preservingExisting: false
            ) { action in
              guard action == .custom("Back") else { return nil }
              dismiss()
              return .changed
            }
          }
          preferences[NavigationTitlePreferenceKey.self] = nil
          if let navigationTitle {
            var toolbarItems = preferences[ToolbarItemsPreferenceKey.self]
            let titleItem = ToolbarItemConfig(
              title: navigationTitle, position: .top, isEnabled: false, action: {})
            toolbarItems.insert(titleItem, at: 0)
            stackNode.prependDirectToolbarItemContribution(titleItem)
            preferences[ToolbarItemsPreferenceKey.self] = toolbarItems
          }

          var runtimeIssues = preferences[RuntimeIssuePreferenceKey.self]
          for issue in resolution.runtimeIssues where !runtimeIssues.contains(issue) {
            runtimeIssues.append(issue)
          }
          preferences[RuntimeIssuePreferenceKey.self] = runtimeIssues
          for issue in runtimeIssues { context.viewGraph?.recordFrameRuntimeIssue(issue) }

          var popPreferences = preferences[NavigationDestinationPopPreferenceKey.self]
          popPreferences.entries.append(contentsOf: resolution.popEntries)
          preferences[NavigationDestinationPopPreferenceKey.self] = popPreferences
          stackNode.preferenceValues = preferences

          return stackNode
        }
      }
    }
  }
}

@MainActor
private func implicitNavigationStackID() -> AnyID {
  if let scope = currentStateOwnerScope() {
    return AnyID(scope.structuralPath)
  }
  return AnyID("NavigationStack")
}

@MainActor
private struct NavigationPathBinding {
  var valueTypeID: ObjectIdentifier
  var valueTypeName: String
  var values: @MainActor @Sendable () -> [AnyHashableSendable]
  var popLast: @MainActor @Sendable () -> Void

  init<Element: Hashable & Sendable>(_ binding: Binding<[Element]>) {
    let stateOwnerScope = makeLazySubviewStateOwnerScope()
    valueTypeID = ObjectIdentifier(Element.self)
    valueTypeName = String(reflecting: Element.self)
    values = {
      withStateOwnerScope(stateOwnerScope) {
        binding.wrappedValue.map(AnyHashableSendable.init)
      }
    }
    popLast = {
      withStateOwnerScope(stateOwnerScope) {
        var path = binding.wrappedValue
        guard !path.isEmpty else { return }
        path.removeLast()
        binding.wrappedValue = path
      }
    }
  }
}

extension View {
  /// Registers a Boolean-driven destination for the nearest navigation stack.
  public func navigationDestination<Destination: View>(
    isPresented: Binding<Bool>,
    @ViewBuilder destination: () -> Destination
  ) -> some View {
    modifier(
      BooleanNavigationDestinationModifier(
        isPresented: isPresented,
        destination: destination(),
        destinationStateOwnerScope: makeLazySubviewStateOwnerScope(),
        dismissStateOwnerScope: makeLazySubviewStateOwnerScope()
      )
    )
  }

  /// Registers an item-driven destination for the nearest navigation stack.
  public func navigationDestination<Item: Identifiable & Sendable, Destination: View>(
    item: Binding<Item?>,
    @ViewBuilder destination: @escaping @MainActor (Item) -> Destination
  ) -> some View where Item.ID: Sendable {
    modifier(
      ItemNavigationDestinationModifier(
        item: item,
        destination: destination,
        destinationStateOwnerScope: makeLazySubviewStateOwnerScope(),
        dismissStateOwnerScope: makeLazySubviewStateOwnerScope()
      )
    )
  }

  /// Registers a destination builder for values stored in the nearest
  /// navigation stack's typed path.
  public func navigationDestination<Data: Hashable & Sendable, Destination: View>(
    for data: Data.Type,
    @ViewBuilder destination: @escaping @MainActor @Sendable (Data) -> Destination
  ) -> some View {
    modifier(
      ValueNavigationDestinationModifier(
        data: data,
        destination: destination,
        destinationStateOwnerScope: makeLazySubviewStateOwnerScope()
      )
    )
  }
}

public struct BooleanNavigationDestinationModifier<Destination: View>:
  IterativePrimitiveViewModifier
{
  var isPresented: Binding<Bool>
  var destination: Destination
  var destinationStateOwnerScope: StateOwnerScope?
  var dismissStateOwnerScope: StateOwnerScope?

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      var node = completed
      let sourceIdentity = node.identity
      let modifierOrdinal = navigationDestinationModifierOrdinal(on: node)
      let declarationIdentity = navigationDestinationDeclarationIdentity(
        sourceIdentity: sourceIdentity,
        sourceEntity: node.entityIdentity,
        modifierOrdinal: modifierOrdinal,
        scope: context.environmentValues.navigationDestinationDeclarationScope,
        bindingSourceID: isPresented.navigationDestinationBindingKey
      )
      let activationOrdinal = updateNavigationDestinationActivation(
        sourceIdentity: sourceIdentity,
        modifierOrdinal: modifierOrdinal,
        bindingSourceID: isPresented.navigationDestinationBindingKey,
        activeKey: isPresented.wrappedValue ? .boolean : nil,
        in: context
      )
      let dismissInvalidator = context.invalidationProxy?.invalidator

      let instance = activationOrdinal.map { ordinal in
        NavigationDestinationInstance(
          identity: declarationIdentity.child(.init(rawValue: "Activation[\(ordinal)]")),
          payload: NavigationDestinationPayload(
            navigationDestinationStateOwnerScope: destinationStateOwnerScope,
            declarationIdentity: declarationIdentity
          ) {
            destination
          },
          dismiss: { [isPresented, dismissStateOwnerScope, dismissInvalidator, sourceIdentity] in
            withStateOwnerScope(dismissStateOwnerScope) {
              isPresented.wrappedValue = false
            }
            dismissInvalidator?.requestInvalidation(of: [sourceIdentity])
          }
        )
      }

      node.preferenceValues.merge(
        NavigationDestinationDeclarationPreferenceKey.self,
        value: .init(
          declarations: [
            .init(
              sourceIdentity: sourceIdentity,
              declarationIdentity: declarationIdentity,
              instance: instance
            )
          ]
        )
      )
      return [node]

    }
  }
}

public struct ItemNavigationDestinationModifier<Item: Identifiable & Sendable, Destination: View>:
  IterativePrimitiveViewModifier
where Item.ID: Sendable {
  var item: Binding<Item?>
  var destination: @MainActor (Item) -> Destination
  var destinationStateOwnerScope: StateOwnerScope?
  var dismissStateOwnerScope: StateOwnerScope?

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      var node = completed
      let sourceIdentity = node.identity
      let modifierOrdinal = navigationDestinationModifierOrdinal(on: node)
      let declarationIdentity = navigationDestinationDeclarationIdentity(
        sourceIdentity: sourceIdentity,
        sourceEntity: node.entityIdentity,
        modifierOrdinal: modifierOrdinal,
        scope: context.environmentValues.navigationDestinationDeclarationScope,
        bindingSourceID: item.navigationDestinationBindingKey
      )
      let currentItem = item.wrappedValue
      let activeKey = currentItem.map { NavigationDestinationActivationKey($0.id) }
      let activationOrdinal = updateNavigationDestinationActivation(
        sourceIdentity: sourceIdentity,
        modifierOrdinal: modifierOrdinal,
        bindingSourceID: item.navigationDestinationBindingKey,
        activeKey: activeKey,
        in: context
      )
      let dismissInvalidator = context.invalidationProxy?.invalidator

      let instance: NavigationDestinationInstance? =
        if let currentItem, let activationOrdinal {
          NavigationDestinationInstance(
            identity:
              declarationIdentity
              .child(.named("Item"))
              .explicitID(currentItem.id)
              .child(.init(rawValue: "Activation[\(activationOrdinal)]")),
            payload: NavigationDestinationPayload(
              navigationDestinationStateOwnerScope: destinationStateOwnerScope,
              declarationIdentity: declarationIdentity
            ) {
              destination(currentItem)
            },
            dismiss: { [item, dismissStateOwnerScope, dismissInvalidator, sourceIdentity] in
              withStateOwnerScope(dismissStateOwnerScope) {
                item.wrappedValue = nil
              }
              dismissInvalidator?.requestInvalidation(of: [sourceIdentity])
            }
          )
        } else {
          nil
        }

      node.preferenceValues.merge(
        NavigationDestinationDeclarationPreferenceKey.self,
        value: .init(
          declarations: [
            .init(
              sourceIdentity: sourceIdentity,
              declarationIdentity: declarationIdentity,
              instance: instance
            )
          ]
        )
      )
      return [node]

    }
  }
}

/// The modifier value produced by
/// ``View/navigationDestination(for:destination:)``.
public struct ValueNavigationDestinationModifier<Data: Hashable & Sendable, Destination: View>:
  IterativePrimitiveViewModifier
{
  var data: Data.Type
  var destination: @MainActor @Sendable (Data) -> Destination
  var destinationStateOwnerScope: StateOwnerScope?

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return content.resolveWork(in: context).map { completed in
      var node = completed
      let sourceIdentity = node.identity
      let modifierOrdinal = navigationDestinationModifierOrdinal(on: node)
      let declarationIdentity = navigationDestinationDeclarationIdentity(
        sourceIdentity: sourceIdentity,
        sourceEntity: node.entityIdentity,
        modifierOrdinal: modifierOrdinal,
        scope: context.environmentValues.navigationDestinationDeclarationScope
      )

      node.preferenceValues.merge(
        NavigationValueDestinationPreferenceKey.self,
        value: .init(
          declarations: [
            .init(
              sourceIdentity: sourceIdentity,
              declarationIdentity: declarationIdentity,
              valueTypeID: ObjectIdentifier(data),
              valueTypeName: String(reflecting: data),
              makePayload: { [destination, destinationStateOwnerScope] value in
                guard let value = value.unwrap(as: Data.self) else {
                  return nil
                }
                return NavigationDestinationPayload(
                  navigationDestinationStateOwnerScope: destinationStateOwnerScope,
                  declarationIdentity: declarationIdentity
                ) {
                  destination(value)
                }
              }
            )
          ]
        )
      )
      return [node]

    }
  }
}

@MainActor
package func navigationDestinationPopAction(
  in node: ResolvedNode,
  along scopePath: [Identity]
) -> (@MainActor @Sendable () -> Void)? {
  let entries = node.preferenceValues[NavigationDestinationPopPreferenceKey.self].entries
  guard !entries.isEmpty else {
    return nil
  }
  guard !scopePath.isEmpty else {
    return entries.last?.dismiss
  }

  let scopedEntries = entries.filter { scopeDepth(of: $0.scopeIdentity, in: scopePath) >= 0 }
  return scopedEntries.max { lhs, rhs in
    scopeDepth(of: lhs.scopeIdentity, in: scopePath)
      < scopeDepth(of: rhs.scopeIdentity, in: scopePath)
  }?.dismiss
}

private struct NavigationChainResolution {
  var visibleNode: ResolvedNode
  var accumulatedPreferences: PreferenceValues
  var popEntries: [NavigationDestinationPopEntry]
  var runtimeIssues: [RuntimeIssue]
  var depth: Int
  // The out-of-band pushed-destination surface CONTENT-node IDs minted this
  // resolve (one per active `NavigationDestinationInstance`). The resolving
  // host node records these so a per-generation declaration-root churn — which
  // mints a fresh surface while orphaning the previous one's content node — is
  // torn down at the frame barrier (see
  // `ViewGraph.recordActiveNavigationSurfaces`).
  var activeSurfaceContentNodeIDs: [ViewNodeID]
}

private let navigationDestinationDepthLimit = 32

@MainActor
private func resolveValuePath(
  from rootNode: ResolvedNode,
  pathBinding: NavigationPathBinding?,
  in context: ResolveContext
) -> ResolveWork<NavigationChainResolution> {
  var visibleNode = rootNode
  var accumulatedPreferences = PreferenceValues()
  var popEntries: [NavigationDestinationPopEntry] = []
  var runtimeIssues: [RuntimeIssue] = []
  var activeSurfaceContentNodeIDs: [ViewNodeID] = []

  guard let pathBinding else {
    return .value(
      NavigationChainResolution(
        visibleNode: visibleNode,
        accumulatedPreferences: accumulatedPreferences,
        popEntries: popEntries,
        runtimeIssues: runtimeIssues,
        depth: 0,
        activeSurfaceContentNodeIDs: activeSurfaceContentNodeIDs
      ))
  }

  let values = pathBinding.values()
  guard !values.isEmpty else {
    return .value(
      NavigationChainResolution(
        visibleNode: visibleNode,
        accumulatedPreferences: accumulatedPreferences,
        popEntries: popEntries,
        runtimeIssues: runtimeIssues,
        depth: 0,
        activeSurfaceContentNodeIDs: activeSurfaceContentNodeIDs
      ))
  }

  var declarations = visibleNode.preferenceValues[
    NavigationValueDestinationPreferenceKey.self
  ].declarations
  visibleNode.preferenceValues[NavigationValueDestinationPreferenceKey.self] = .init()

  func next(_ index: Int) -> ResolveWork<NavigationChainResolution> {
    .deferred {
      if index < min(values.count, navigationDestinationDepthLimit) {
        let value = values[index]
        guard
          let declaration = declarations.last(where: {
            $0.valueTypeID == pathBinding.valueTypeID
          }),
          let payload = declaration.makePayload(value)
        else {
          runtimeIssues.append(
            RuntimeIssue(
              severity: .warning,
              code: .Navigation.missingValueDestination, origin: .app,
              message:
                "No navigation destination is registered for path value type \(pathBinding.valueTypeName); the path stopped at index \(index).",
              identity: context.identity
            )
          )
          return .value(
            NavigationChainResolution(
              visibleNode: visibleNode,
              accumulatedPreferences: accumulatedPreferences,
              popEntries: popEntries,
              runtimeIssues: runtimeIssues,
              depth: index,
              activeSurfaceContentNodeIDs: activeSurfaceContentNodeIDs
            ))
        }

        accumulatedPreferences.merge(visibleNode.preferenceValues)
        let instanceIdentity =
          declaration.declarationIdentity
          .child(.init(rawValue: "Path[\(index)]"))
          .explicitID(value)
        let instance = NavigationDestinationInstance(
          identity: instanceIdentity,
          payload: payload,
          dismiss: { [pathBinding] in
            pathBinding.popLast()
          }
        )
        popEntries.append(
          NavigationDestinationPopEntry(
            scopeIdentity: instanceIdentity,
            dismiss: instance.dismiss
          )
        )

        // Nested declarations belong to this pushed instance, independent of
        // the source's current structural path and of other pushed instances.
        return NavigationDestinationSurface(instance: instance)
          .resolveWork(
            in: context.replacingIdentity(with: instanceIdentity)
              .settingEnvironment(\.navigationDestinationDeclarationScope, to: instanceIdentity)
          ).flatMap { completed in
            visibleNode = completed
            if let contentNodeID = visibleNode.children.first?.viewNodeID {
              activeSurfaceContentNodeIDs.append(contentNodeID)
            }

            let nestedDeclarations = visibleNode.preferenceValues[
              NavigationValueDestinationPreferenceKey.self
            ].declarations
            // A nearer-root declaration owns its type for the entire path.
            // Nested surfaces may add new types, but cannot shadow that owner.
            let inheritedTypes = Set(declarations.map(\.valueTypeID))
            declarations.append(
              contentsOf: nestedDeclarations.filter {
                !inheritedTypes.contains($0.valueTypeID)
              })
            visibleNode.preferenceValues[NavigationValueDestinationPreferenceKey.self] = .init()
            return next(index + 1)
          }
      }

      if values.count > navigationDestinationDepthLimit {
        runtimeIssues.append(navigationDepthLimitIssue(identity: context.identity))
      }

      return .value(
        NavigationChainResolution(
          visibleNode: visibleNode,
          accumulatedPreferences: accumulatedPreferences,
          popEntries: popEntries,
          runtimeIssues: runtimeIssues,
          depth: min(values.count, navigationDestinationDepthLimit),
          activeSurfaceContentNodeIDs: activeSurfaceContentNodeIDs
        ))
    }
  }
  return next(0)
}

@MainActor
private func resolveActiveDestinationChain(
  from rootNode: ResolvedNode,
  in context: ResolveContext,
  initial: NavigationChainResolution
) -> ResolveWork<NavigationChainResolution> {
  var visibleNode = rootNode
  var accumulatedPreferences = initial.accumulatedPreferences
  var popEntries = initial.popEntries
  var runtimeIssues = initial.runtimeIssues
  var depth = initial.depth
  // Typed-path resolution keeps root and intermediate declarations alive.
  // Binding destinations from those surfaces still represent bound data;
  // present them above the typed path instead of silently discarding them.
  var inheritedDeclarations = initial.accumulatedPreferences[
    NavigationDestinationDeclarationPreferenceKey.self
  ].declarations
  var activeSurfaceContentNodeIDs = initial.activeSurfaceContentNodeIDs

  func next() -> ResolveWork<NavigationChainResolution> {
    .deferred {
      if depth < navigationDestinationDepthLimit {
        let declarations =
          inheritedDeclarations
          + visibleNode.preferenceValues[
            NavigationDestinationDeclarationPreferenceKey.self
          ].declarations
        inheritedDeclarations.removeAll()
        let activeInstances = declarations.compactMap(\.instance)

        visibleNode.preferenceValues[NavigationDestinationDeclarationPreferenceKey.self] = .init()
        visibleNode.preferenceValues[NavigationValueDestinationPreferenceKey.self] = .init()

        guard let instance = activeInstances.last else {
          return .value(
            NavigationChainResolution(
              visibleNode: visibleNode,
              accumulatedPreferences: accumulatedPreferences,
              popEntries: popEntries,
              runtimeIssues: runtimeIssues,
              depth: depth,
              activeSurfaceContentNodeIDs: activeSurfaceContentNodeIDs
            ))
        }

        if activeInstances.count > 1 {
          for losingInstance in activeInstances.dropLast() {
            losingInstance.dismiss()
          }
          runtimeIssues.append(
            RuntimeIssue(
              severity: .warning,
              code: .Navigation.multipleActiveDestinations, origin: .app,
              message:
                "\(activeInstances.count) binding-driven navigation destinations were active in the same surface; the last declaration won and every earlier binding was reset.",
              identity: context.identity
            )
          )
        }

        accumulatedPreferences.merge(visibleNode.preferenceValues)
        popEntries.append(
          NavigationDestinationPopEntry(
            scopeIdentity: instance.identity,
            dismiss: instance.dismiss
          )
        )

        // Nested declarations belong to this pushed instance, independent of
        // the source's current structural path and of other pushed instances.
        return NavigationDestinationSurface(instance: instance)
          .resolveWork(
            in: context.replacingIdentity(with: instance.identity)
              .settingEnvironment(\.navigationDestinationDeclarationScope, to: instance.identity)
          ).flatMap {
            completed in
            visibleNode = completed
            // The surface's own node collapses onto the reused stack node under a
            // folded `.id`; its payload content node stays distinct per generation and
            // is the leak-bearing subtree, so track that. `NavigationDestinationSurface`
            // resolves its payload as the single child of the surface node.
            if let contentNodeID = visibleNode.children.first?.viewNodeID {
              activeSurfaceContentNodeIDs.append(contentNodeID)
            }
            depth += 1
            return next()
          }
      }

      let hasOverflow = visibleNode.preferenceValues[
        NavigationDestinationDeclarationPreferenceKey.self
      ].declarations.contains { $0.instance != nil }
      visibleNode.preferenceValues[NavigationDestinationDeclarationPreferenceKey.self] = .init()
      visibleNode.preferenceValues[NavigationValueDestinationPreferenceKey.self] = .init()
      if hasOverflow,
        !runtimeIssues.contains(where: { $0.typedCode == .Navigation.depthLimitExceeded })
      {
        runtimeIssues.append(navigationDepthLimitIssue(identity: context.identity))
      }
      return .value(
        NavigationChainResolution(
          visibleNode: visibleNode,
          accumulatedPreferences: accumulatedPreferences,
          popEntries: popEntries,
          runtimeIssues: runtimeIssues,
          depth: depth,
          activeSurfaceContentNodeIDs: activeSurfaceContentNodeIDs
        ))
    }
  }
  return next()
}

private func navigationDepthLimitIssue(identity: Identity) -> RuntimeIssue {
  RuntimeIssue(
    severity: .warning,
    code: .Navigation.depthLimitExceeded, origin: .app,
    message:
      "Navigation exceeded the \(navigationDestinationDepthLimit)-destination safety limit; deeper destinations were not resolved.",
    identity: identity
  )
}

private struct NavigationDestinationSurface: PrimitiveView, ActionScope, IterativeResolvableView {
  typealias ID = Identity

  var instance: NavigationDestinationInstance

  nonisolated var id: Identity {
    instance.identity
  }

  func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    let contentContext = context.child(component: .named("Content"))
      .settingEnvironment(
        \.dismissAction,
        to: DismissAction(presentation: instance.identity, handler: instance.dismiss))
    return instance.payload.resolveWork(in: contentContext).map { payloadNode in
      // A pushed navigation destination is a command host (Role A): a focus scope,
      // not a focus target. Tab passes through to the destination's item leaves.
      var metadata = focusStructureMetadata(scopeBoundary: true)
      metadata.isCommandHost = true

      return [
        ResolvedNode(
          identity: context.identity,
          kind: .view(.navigationDestination),
          children: [payloadNode],
          environmentSnapshot: context.environment,
          transactionSnapshot: context.transaction,
          semanticMetadata: metadata
        )
      ]
    }
  }
}

private enum NavigationDestinationActivationKey: Equatable, Hashable, Sendable {
  case boolean
  case item(AnyHashableSendable)

  init<ID: Hashable & Sendable>(_ itemID: ID) {
    self = .item(AnyHashableSendable(itemID))
  }
}

extension Binding {
  /// The presentation binding's key for destination storage: its authored
  /// declaration, falling back to its source. Never the source owner's
  /// lifetime, which tab dormancy renews for the same declaration (STUI-1307):
  /// keying on it re-minted the destination, restarting its `@State` and
  /// stranding the previous activation's restored records on every return.
  /// Distinct declarations still get distinct storage (STUI-905).
  fileprivate var navigationDestinationBindingKey: AnyID? {
    bindingDeclarationID ?? bindingSourceID
  }
}

private struct NavigationDestinationActivationState: Equatable, Sendable {
  var bindingSourceID: AnyID?
  var activeKey: NavigationDestinationActivationKey?
  var activeOrdinal: Int
  var nextOrdinal: Int

  static let inactive = Self(
    bindingSourceID: nil,
    activeKey: nil,
    activeOrdinal: -1,
    nextOrdinal: 0
  )
}

@MainActor
private func navigationDestinationModifierOrdinal(on node: ResolvedNode) -> Int {
  // Bound and typed destinations share one sequence on the source element.
  // Its preferences also carry declarations from descendants, whose modifiers
  // must not change this source's position when they appear or disappear.
  let bound = node.preferenceValues[NavigationDestinationDeclarationPreferenceKey.self]
  let typed = node.preferenceValues[NavigationValueDestinationPreferenceKey.self]
  return bound.declarations.count { $0.sourceIdentity == node.identity }
    + typed.declarations.count { $0.sourceIdentity == node.identity }
}

private func navigationDestinationDeclarationIdentity(
  sourceIdentity: Identity,
  sourceEntity: EntityIdentity?,
  modifierOrdinal: Int,
  scope: Identity?,
  bindingSourceID: AnyID? = nil
) -> Identity {
  let identity = navigationDestinationDeclarationRoot(
    sourceIdentity: sourceIdentity,
    sourceEntity: sourceEntity,
    scope: scope
  )
  .child(.init(rawValue: "NavigationDestination[\(modifierOrdinal)]"))
  // A conditional can replace one declaration with another at the same
  // stable source and modifier ordinal without an intervening inactive frame.
  // Keep their destination storage separate while preserving same-binding
  // source reorders and cardinality changes.
  return bindingSourceID.map { identity.explicitID($0) } ?? identity
}

/// The branch-independent root the pushed destination surface's identity is
/// built on.
///
/// The declaration, activation, and pushed-surface identities are all derived
/// from this root, so it decides whether the surface's `@State` survives a
/// change in the *source*'s structural identity. A source whose structural
/// `node.identity` flips every frame while its activation stays live — a
/// sibling reorder (a `ConditionalContent` branch swap) or a child-cardinality
/// toggle (a single resolved child vs a synthesized `Group` node) — would
/// otherwise re-mint the surface node and reset its `@State`.
///
/// When the source carries a stable entity (`.id(...)`) *and* resolves inside a
/// `NavigationStack`, root on the enclosing stack's identity plus the source
/// entity: the stack identity is outside the toggled branch (stable and
/// per-stack-unique) and the entity value is branch-independent, so the surface
/// identity is stable across the flip yet cannot collide with another stack's
/// same-`.id` source (their stack scopes differ). Without a stable entity or an
/// enclosing scope there is no branch-independent key, so fall back to the
/// source's structural identity — matching a source that legitimately loses
/// state when its identity changes.
private func navigationDestinationDeclarationRoot(
  sourceIdentity: Identity,
  sourceEntity: EntityIdentity?,
  scope: Identity?
) -> Identity {
  guard let sourceEntity, let scope else {
    return sourceIdentity
  }
  return
    scope
    .child(.named("NavigationDestinationSource"))
    .explicitID(sourceEntity.description)
}

private enum NavigationDestinationDeclarationScopeKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue: Identity? = nil
}

extension EnvironmentValues {
  /// The identity of the nearest enclosing `NavigationStack`, published so a
  /// `navigationDestination(...)` modifier can root a stable-`.id` source's
  /// pushed surface on a branch-independent, per-stack-unique key. See
  /// ``navigationDestinationDeclarationRoot``.
  package var navigationDestinationDeclarationScope: Identity? {
    get { self[NavigationDestinationDeclarationScopeKey.self] }
    set { self[NavigationDestinationDeclarationScopeKey.self] = newValue }
  }
}

@MainActor
private func updateNavigationDestinationActivation(
  sourceIdentity: Identity,
  modifierOrdinal: Int,
  bindingSourceID: AnyID?,
  activeKey: NavigationDestinationActivationKey?,
  in context: ResolveContext
) -> Int? {
  guard let ownerNode = context.viewGraph?.node(at: sourceIdentity) else {
    return activeKey == nil ? nil : 0
  }

  let slotOrdinal = navigationDestinationActivationStateSlot(modifierOrdinal)
  var state = withPersistentDormantStateSlot {
    ownerNode.stateSlot(
      ordinal: slotOrdinal,
      seed: NavigationDestinationActivationState.inactive
    )
  }

  guard let activeKey else {
    state.activeKey = nil
    state.activeOrdinal = -1
    withPersistentDormantStateSlot {
      ownerNode.setStateSlotSilently(
        ordinal: slotOrdinal,
        value: state
      )
    }
    return nil
  }

  if state.activeKey == activeKey, state.bindingSourceID == bindingSourceID {
    return state.activeOrdinal
  }

  state.activeKey = activeKey
  state.bindingSourceID = bindingSourceID
  state.activeOrdinal = state.nextOrdinal
  state.nextOrdinal += 1
  withPersistentDormantStateSlot {
    ownerNode.setStateSlotSilently(
      ordinal: slotOrdinal,
      value: state
    )
  }
  return state.activeOrdinal
}

private func navigationDestinationActivationStateSlot(_ modifierOrdinal: Int) -> Int {
  StateSlotOrdinals.navigationDestinationActivation(modifierOrdinal)
}

private func scopeDepth(
  of identity: Identity,
  in scopePath: [Identity]
) -> Int {
  scopePath.firstIndex(of: identity) ?? -1
}
