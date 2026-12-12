import SwiftTUICore

package struct OverlayStackEntry: Sendable {
  package var id: OverlayEntryKey
  package var portalEntryID: PortalEntryID?
  package var ordering: PortalOrdering
  package var kindName: String
  package var modalPolicy: PortalModalPolicy
  package var enablementPolicy: PresentationEnablementPolicy
  package var acceptsEscape: Bool
  package var dismiss: (@MainActor @Sendable () -> Void)?
  package var onDismiss: (@MainActor @Sendable () -> Void)?
  package var payload: PortalAttachmentPayload
  /// The presenting declaration's captured environment, attached by
  /// `PresentationCoordinatorRegistry.overlayEntries()`. The entry host
  /// resolves the entry's content under it so portal-hosted presentation
  /// content inherits the presenter's authored environment.
  package var sourceEnvironmentValues: EnvironmentValues?

  package init(
    id: OverlayEntryKey,
    portalEntryID: PortalEntryID? = nil,
    ordering: PortalOrdering,
    kindName: String,
    modalPolicy: PortalModalPolicy,
    acceptsEscape: Bool,
    dismiss: (@MainActor @Sendable () -> Void)?,
    onDismiss: (@MainActor @Sendable () -> Void)? = nil,
    payload: PortalAttachmentPayload,
    sourceEnvironmentValues: EnvironmentValues? = nil,
    enablementPolicy: PresentationEnablementPolicy = .inheritsPresenter
  ) {
    self.id = id
    self.portalEntryID = portalEntryID
    self.ordering = ordering
    self.kindName = kindName
    self.modalPolicy = modalPolicy
    self.enablementPolicy = enablementPolicy
    self.acceptsEscape = acceptsEscape
    self.dismiss = dismiss
    self.onDismiss = onDismiss
    self.payload = payload
    self.sourceEnvironmentValues = sourceEnvironmentValues
  }

  package var surfaceStableKey: String {
    portalEntryID?.placementStableKey ?? id.description
  }

  /// The action that the entry's content reads as `dismiss`, or `nil` when the
  /// content keeps the action of the presentation around the presenter.
  ///
  /// An alert, a dialog and a menu keep that action, as in SwiftUI: choosing
  /// one of their items closes them, so `dismiss` in an item can only mean the
  /// presentation that shows them. One toast entry holds every toast, so each
  /// toast row sets its own action.
  package var contentDismissAction: DismissAction? {
    guard let dismiss, case .presentation(let kind, _) = id else { return nil }
    return switch kind {
    case .sheet, .fullScreenCover, .popover, .popoverTip:
      DismissAction(presentation: id, handler: dismiss)
    case .alert, .confirmationDialog, .menu, .toast:
      nil
    }
  }

  package func declarationOwnerEdge(
    placementRoot: StructuralPath
  ) -> DeclarationOwnerEdge? {
    portalEntryID?.declarationOwnerEdge(placementRoot: placementRoot)
  }
}

@MainActor
package func composeOverlayStackTreeWork(
  baseNode: ResolvedNode,
  entries: [OverlayStackEntry],
  in context: ResolveContext,
  forceEntryRefresh: Bool = false
) -> ResolveWork<ResolvedNode> {
  guard !entries.isEmpty else {
    return .value(baseNode)
  }

  let sortedEntries = entries.sorted {
    portalOrderingPrecedes($0.ordering, $1.ordering)
  }
  let disablesBaseInteraction = sortedEntries.contains {
    $0.modalPolicy == .disablesBaseInteraction
  }
  // "PortalHost"/"overlays" must stay byte-identical to
  // `PresentationOverlayEntryIdentityScheme` (`.named` requires literals;
  // the scheme's structural test locks these).
  let hostContext = context.child(component: PresentationOverlayEntryIdentityScheme.hostComponent)
  var overlayContext = hostContext.child(
    component: PresentationOverlayEntryIdentityScheme.overlaysComponent)
  // Retained-subtree reuse is value-blind: it serves the committed overlays
  // subtree whenever this identity's subtree does not intersect the frame's
  // invalidation set — and an overlay-entry set change never invalidates it
  // (the activation flip dirties the trigger leaf and the portal root, not
  // this host). A 0↔1 transition restructures the wrapper above, but
  // 1→2 / 2→1 transitions change only this host's children, so the stale
  // entry list is served verbatim: a second presentation never appears and a
  // dismissed one never leaves the screen (its strand then shadows the
  // reopened entry's routes — the "undismissable sheet"). Mark the subtree
  // churned when the composed entry list differs from the committed children
  // so the host re-resolves fresh; surviving entries keep their runtime
  // state (slots key off their stable identities).
  let desiredEntryIdentities = sortedEntries.map { entry in
    overlayContext.identity.child(
      entry.id.component
    )
  }
  // `forceEntryRefresh` covers the same-entry-list staleness the identity
  // compare cannot see: a reconcile that re-synced a *re-built* declaration
  // (fresh payload closures for an already-open presentation) leaves the
  // entry identities unchanged while every entry's content is new.
  if forceEntryRefresh {
    overlayContext.withinChurnedSubtree = true
  } else if let committedOverlayHost = context.viewGraph?.node(at: overlayContext.identity),
    committedOverlayHost.liveChildren.map(\.identity) != desiredEntryIdentities
  {
    overlayContext.withinChurnedSubtree = true
  }
  return resolveNodeWork(
    OverlayStackOverlayHost(entries: sortedEntries),
    in: overlayContext
  ).map { overlayNode in

    var stackSemantics = SemanticMetadata()
    stackSemantics.focusScopeBoundary = true
    if baseNode.semanticMetadata.focusScopeBoundary {
      stackSemantics.focusScopeIdentity = baseNode.identity
    }

    return ResolvedNode(
      identity: context.identity,
      structuralPath: context.structuralPath,
      kind: .view(.overlayStack),
      children: [baseNode, overlayNode],
      environmentSnapshot: hostContext.environment,
      transactionSnapshot: hostContext.transaction,
      layoutBehavior: .overlay(alignment: .topLeading),
      surfaceComposition: .init(
        role: .stackingContext,
        stableKey: "overlay-stack:\(context.structuralPath.description)",
        invalidationScope: .fullSurfaceDiff
      ),
      semanticMetadata: stackSemantics
    ).decoratingChildren { children in
      guard !children.isEmpty else { return }
      children[0].semanticMetadata.focusScopeBoundary = false
      if disablesBaseInteraction {
        children[0].semanticMetadata = children[0].semanticMetadata.merging(
          SemanticMetadata(interactionAvailability: .disabled(reason: .modalOverlay)))
      }
    }
  }
}

@MainActor
private struct OverlayStackOverlayHost: PrimitiveView, IterativeResolvableView {
  var entries: [OverlayStackEntry]

  func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    // A modal blocks every earlier surface, including other portal entries.
    // Later nonmodal descendants (menus and tips) remain interactive above it.
    // Keep blocked entries mounted so state, tasks, and restoration survive.
    let topmostModalIndex = entries.lastIndex { $0.modalPolicy == .disablesBaseInteraction }
    var children: [ResolvedNode] = []
    return resolveSequentially(Array(entries.enumerated())) { index, entry in
      let entryContext = context.child(
        component: entry.id.component
      )
      return resolveNodeWork(
        OverlayStackEntryHost(
          entry: entry,
          interactionBlocked: topmostModalIndex.map { index < $0 } ?? false
        ),
        in: entryContext
      ).map { children.append($0) }
    }.map { _ in

      return [
        ResolvedNode(
          identity: context.identity,
          kind: .view(.overlayStackOverlays),
          children: children,
          environmentSnapshot: context.environment,
          transactionSnapshot: context.transaction,
          layoutBehavior: .overlay(alignment: .topLeading),
          surfaceComposition: .init(
            role: .detachedOverlayHost,
            stableKey: "overlay-host:\(context.structuralPath.description)",
            invalidationScope: .fullSurfaceDiff
          )
        )
      ]
    }
  }
}

@MainActor
private struct OverlayStackEntryHost: PrimitiveView, IterativeResolvableView {
  var entry: OverlayStackEntry
  var interactionBlocked: Bool

  func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    var bodyContext = context.child(component: .named("body"))
    // Portal-hosted content otherwise resolves under the portal root's
    // context, so the presenter's authored environment (`.disabled`,
    // `.environment` writes, styles) would never reach the entry. Frame-level
    // focus/press state stays portal-side — see
    // `ResolveContext.replacingEnvironmentValues`.
    if let sourceEnvironmentValues = entry.sourceEnvironmentValues {
      bodyContext = bodyContext.replacingEnvironmentValues(sourceEnvironmentValues)
    }
    if entry.enablementPolicy == .independent {
      // Prompts create an interaction domain; attached tips extend their
      // source's domain even when their actions block background interaction.
      // The entry's own disabled modifiers always govern its controls.
      bodyContext = bodyContext.settingEnvironment(\.isEnabled, to: true)
    }
    if let dismissAction = entry.contentDismissAction {
      bodyContext = bodyContext.settingEnvironment(\.dismissAction, to: dismissAction)
    }
    return entry.payload.resolveWork(in: bodyContext).map { bodyNode in
      var entryNode = ResolvedNode(
        identity: context.identity,
        structuralEdgeRole: .detachedOverlayEntry,
        kind: .view(.init(entry.kindName)),
        children: [bodyNode],
        environmentSnapshot: context.environment,
        transactionSnapshot: context.transaction,
        surfaceComposition: .init(
          role: .detachedOverlayEntry,
          stableKey: entry.surfaceStableKey,
          invalidationScope: .fullSurfaceDiff
        ),
        semanticMetadata: .init(
          interactionAvailability: interactionBlocked ? .disabled(reason: .modalOverlay) : .enabled
        )
      )
      if entry.modalPolicy == .nonModal, let source = entry.portalEntryID?.sourceIdentity {
        entryNode.layoutMetadata = entryNode.layoutMetadata.anchoringFocusOrder(after: source)
      }
      if let onDismiss = entry.onDismiss {
        let ordinal = entryNode.lifecycleMetadata.disappearIDs.count
        let handlerID =
          HandlerDescriptorIntake(
            context: bodyContext,
            fallbackAuthoringScope: nil
          ).registerDisappearHandler(
            identity: entryNode.identity,
            ordinal: ordinal,
            handler: onDismiss
          ) ?? .current(entryNode.identity, .disappear(ordinal: ordinal))
        entryNode.lifecycleMetadata = entryNode.lifecycleMetadata.merging(
          .init(appearIDs: [], disappearIDs: [handlerID])
        )
        context.viewGraph?.recordLifecycleEvaluationOwner(
          target: entryNode.identity,
          owner: context.identity
        )
      }
      entryNode.declarationOwnerEdge = entry.declarationOwnerEdge(
        placementRoot: context.structuralPath
      )

      return [
        entryNode
      ]
    }
  }
}

@MainActor
package func composeOverlayStackTree(
  baseNode: ResolvedNode, entries: [OverlayStackEntry], in context: ResolveContext,
  forceEntryRefresh: Bool = false
) -> ResolvedNode {
  composeOverlayStackTreeWork(
    baseNode: baseNode, entries: entries, in: context, forceEntryRefresh: forceEntryRefresh
  ).run()
}
