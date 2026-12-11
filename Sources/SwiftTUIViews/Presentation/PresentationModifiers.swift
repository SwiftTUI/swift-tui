public import SwiftTUICore

@_documentation(visibility: internal)
public struct BuiltinPromptPresentationModifier<Actions: View, Message: View>:
  IterativePrimitiveViewModifier
{
  var title: String
  var isPresented: Binding<Bool>
  var spec: PromptPresentationSpec
  var actions: Actions
  var message: Message
  var actionsStateOwnerScope: StateOwnerScope?
  var messageStateOwnerScope: StateOwnerScope?
  var dismissStateOwnerScope: StateOwnerScope?
  var onDismiss: (@MainActor @Sendable () -> Void)? = nil
  var onDismissStateOwnerScope: StateOwnerScope? = nil

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let dismissInvalidator = context.invalidationProxy?.invalidator
    let onDismiss = presentationDismissObserver(
      onDismiss,
      stateOwnerScope: onDismissStateOwnerScope
    )
    let surface = spec.prepareSurface(context)
    return resolvePresentationModifier(
      content: content,
      isPresented: isPresented,
      in: context
    ) { background, triggerIdentity in
      let backgroundIdentity = background.identity
      let portalEntryID = presentationAttachment(for: background, token: .family(spec.token))
      let dismiss: @MainActor @Sendable () -> Void = {
        [isPresented, dismissStateOwnerScope, dismissInvalidator, triggerIdentity] in
        withStateOwnerScope(dismissStateOwnerScope) {
          isPresented.wrappedValue = false
        }
        requestPresentationDismissReconcile(
          dismissInvalidator,
          triggerIdentity: triggerIdentity
        )
      }
      let item = PromptPresentationItem(
        id: portalEntryID,
        enablementPolicy: spec.enablementPolicy,
        title: title,
        surface: surface,
        actionPayloads: withStateOwnerScope(actionsStateOwnerScope) {
          portalDeclaredBuilderChildren(from: actions)
        },
        messagePayloads: withStateOwnerScope(messageStateOwnerScope) {
          portalDeclaredBuilderChildren(from: message)
        },
        contentPayloads: [],
        dismiss: dismiss,
        onDismiss: onDismiss,
        actionDismissal: PromptActionDismissal(
          isPresented: isPresented, portalEntryID: portalEntryID, dismiss: dismiss)
      )

      return .init(
        declarations: [
          .init(backgroundIdentity: backgroundIdentity) { registry in
            spec.reconcile(
              registry,
              backgroundIdentity,
              item
            )
          }
        ]
      )
    }
  }
}

@_documentation(visibility: internal)
public struct BuiltinSheetPresentationModifier<SheetContent: View>: IterativePrimitiveViewModifier {
  var title: String
  var isPresented: Binding<Bool>
  var spec: PromptPresentationSpec
  var sheetContent: SheetContent
  var sheetContentStateOwnerScope: StateOwnerScope?
  var dismissStateOwnerScope: StateOwnerScope?
  var onDismiss: (@MainActor @Sendable () -> Void)? = nil
  var onDismissStateOwnerScope: StateOwnerScope? = nil

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let dismissInvalidator = context.invalidationProxy?.invalidator
    let onDismiss = presentationDismissObserver(
      onDismiss,
      stateOwnerScope: onDismissStateOwnerScope
    )
    let surface = spec.prepareSurface(context)
    return resolvePresentationModifier(
      content: content,
      isPresented: isPresented,
      in: context
    ) { background, triggerIdentity in
      let backgroundIdentity = background.identity
      let portalEntryID = presentationAttachment(for: background, token: .family(spec.token))
      let item = PromptPresentationItem(
        id: portalEntryID,
        enablementPolicy: spec.enablementPolicy,
        title: title,
        surface: surface,
        actionPayloads: [],
        messagePayloads: [],
        contentPayloads: withStateOwnerScope(sheetContentStateOwnerScope) {
          portalDeclaredBuilderChildren(from: sheetContent)
        },
        dismiss: { [isPresented, dismissStateOwnerScope, dismissInvalidator, triggerIdentity] in
          withStateOwnerScope(dismissStateOwnerScope) {
            isPresented.wrappedValue = false
          }
          requestPresentationDismissReconcile(
            dismissInvalidator,
            triggerIdentity: triggerIdentity
          )
        },
        onDismiss: onDismiss
      )

      return .init(
        declarations: [
          .init(backgroundIdentity: backgroundIdentity) { registry in
            spec.reconcile(
              registry,
              backgroundIdentity,
              item
            )
          }
        ]
      )
    }
  }
}

package struct BuiltinItemPromptPresentationModifier<
  Item: Identifiable & Sendable,
  Actions: View,
  Message: View
>: IterativePrimitiveViewModifier where Item.ID: Sendable {
  var title: String
  var item: Binding<Item?>
  var spec: PromptPresentationSpec
  var actions: @MainActor (Item) -> Actions
  var message: @MainActor (Item) -> Message
  var actionsStateOwnerScope: StateOwnerScope?
  var messageStateOwnerScope: StateOwnerScope?
  var dismissStateOwnerScope: StateOwnerScope?
  var onDismiss: (@MainActor @Sendable () -> Void)?
  var onDismissStateOwnerScope: StateOwnerScope?

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let itemBinding = item
    let dismissInvalidator = context.invalidationProxy?.invalidator
    let onDismiss = presentationDismissObserver(
      onDismiss,
      stateOwnerScope: onDismissStateOwnerScope
    )
    let surface = spec.prepareSurface(context)
    return resolveItemPresentationModifier(
      content: content,
      item: itemBinding,
      in: context
    ) { background, triggerIdentity, currentItem in
      let backgroundIdentity = background.identity
      let portalEntryID = presentationAttachment(
        for: background,
        token: .item(spec.token, AnyID(currentItem.id))
      )
      let dismiss: @MainActor @Sendable () -> Void = {
        [itemBinding, dismissStateOwnerScope, dismissInvalidator, triggerIdentity] in
        withStateOwnerScope(dismissStateOwnerScope) {
          itemBinding.wrappedValue = nil
        }
        requestPresentationDismissReconcile(
          dismissInvalidator,
          triggerIdentity: triggerIdentity
        )
      }
      let presentationItem = PromptPresentationItem(
        id: portalEntryID,
        enablementPolicy: spec.enablementPolicy,
        title: title,
        surface: surface,
        actionPayloads: withStateOwnerScope(actionsStateOwnerScope) {
          portalDeclaredBuilderChildren(from: actions(currentItem))
        },
        messagePayloads: withStateOwnerScope(messageStateOwnerScope) {
          portalDeclaredBuilderChildren(from: message(currentItem))
        },
        contentPayloads: [],
        dismiss: dismiss,
        onDismiss: onDismiss,
        actionDismissal: PromptActionDismissal(
          item: itemBinding, portalEntryID: portalEntryID, dismiss: dismiss)
      )

      return .init(
        declarations: [
          .init(backgroundIdentity: backgroundIdentity) { registry in
            spec.reconcile(registry, backgroundIdentity, presentationItem)
          }
        ]
      )
    }
  }
}

package struct BuiltinItemSheetPresentationModifier<
  Item: Identifiable & Sendable,
  SheetContent: View
>: IterativePrimitiveViewModifier where Item.ID: Sendable {
  var title: String
  var item: Binding<Item?>
  var spec: PromptPresentationSpec
  var sheetContent: @MainActor (Item) -> SheetContent
  var sheetContentStateOwnerScope: StateOwnerScope?
  var dismissStateOwnerScope: StateOwnerScope?
  var onDismiss: (@MainActor @Sendable () -> Void)?
  var onDismissStateOwnerScope: StateOwnerScope?

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let itemBinding = item
    let dismissInvalidator = context.invalidationProxy?.invalidator
    let onDismiss = presentationDismissObserver(
      onDismiss,
      stateOwnerScope: onDismissStateOwnerScope
    )
    let surface = spec.prepareSurface(context)
    return resolveItemPresentationModifier(
      content: content,
      item: itemBinding,
      in: context
    ) { background, triggerIdentity, currentItem in
      let backgroundIdentity = background.identity
      let portalEntryID = presentationAttachment(
        for: background,
        token: .item(spec.token, AnyID(currentItem.id))
      )
      let presentationItem = PromptPresentationItem(
        id: portalEntryID,
        enablementPolicy: spec.enablementPolicy,
        title: title,
        surface: surface,
        actionPayloads: [],
        messagePayloads: [],
        contentPayloads: withStateOwnerScope(sheetContentStateOwnerScope) {
          portalDeclaredBuilderChildren(from: sheetContent(currentItem))
        },
        dismiss: { [itemBinding, dismissStateOwnerScope, dismissInvalidator, triggerIdentity] in
          withStateOwnerScope(dismissStateOwnerScope) {
            itemBinding.wrappedValue = nil
          }
          requestPresentationDismissReconcile(
            dismissInvalidator,
            triggerIdentity: triggerIdentity
          )
        },
        onDismiss: onDismiss
      )

      return .init(
        declarations: [
          .init(backgroundIdentity: backgroundIdentity) { registry in
            spec.reconcile(registry, backgroundIdentity, presentationItem)
          }
        ]
      )
    }
  }
}

package struct MenuStylePresentationModifier<MenuContent: View>: IterativePrimitiveViewModifier {
  var isPresented: Binding<Bool>
  var menuContent: MenuContent
  var menuContentStateOwnerScope: StateOwnerScope?
  var dismissStateOwnerScope: StateOwnerScope?
  var presentation: AnchoredSurfaceStylePresentation

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let dismissInvalidator = context.invalidationProxy?.invalidator
    let spec = menuPromptPresentationSpec(presentation: presentation)
    let surface = spec.prepareSurface(context)
    return resolvePresentationModifier(
      content: content,
      isPresented: isPresented,
      in: context
    ) { background, triggerIdentity in
      let backgroundIdentity = background.identity
      let portalEntryID = presentationAttachment(for: background, token: .family(spec.token))
      let item = PromptPresentationItem(
        id: portalEntryID,
        enablementPolicy: spec.enablementPolicy,
        title: "",
        surface: surface,
        actionPayloads: [],
        messagePayloads: [],
        contentPayloads: withStateOwnerScope(menuContentStateOwnerScope) {
          portalDeclaredBuilderChildren(from: menuContent)
        },
        dismiss: { [isPresented, dismissStateOwnerScope, dismissInvalidator, triggerIdentity] in
          withStateOwnerScope(dismissStateOwnerScope) {
            isPresented.wrappedValue = false
          }
          requestPresentationDismissReconcile(
            dismissInvalidator,
            triggerIdentity: triggerIdentity
          )
        }
      )

      return .init(
        declarations: [
          .init(backgroundIdentity: backgroundIdentity) { registry in
            spec.reconcile(
              registry,
              backgroundIdentity,
              item
            )
          }
        ]
      )
    }
  }
}

/// Sheet variant that absorbs `paletteCommand` contributions from the
/// enclosing scope's subtree via `PaletteCommandsPreferenceKey` and
/// projects the snapshot into its palette style. Mirrors `.toolbar()` absorption.
@_documentation(visibility: internal)
public struct BuiltinPaletteSheetPresentationModifier: IterativePrimitiveViewModifier {
  package let title: String
  package let isPresented: Binding<Bool>
  package let sheetContentStateOwnerScope: StateOwnerScope?
  package let dismissStateOwnerScope: StateOwnerScope?
  package let onDismiss: (@MainActor @Sendable () -> Void)?
  package let onDismissStateOwnerScope: StateOwnerScope?

  package init(
    title: String,
    isPresented: Binding<Bool>,
    sheetContentStateOwnerScope: StateOwnerScope?,
    dismissStateOwnerScope: StateOwnerScope?,
    onDismiss: (@MainActor @Sendable () -> Void)?,
    onDismissStateOwnerScope: StateOwnerScope?
  ) {
    self.title = title
    self.isPresented = isPresented
    self.sheetContentStateOwnerScope = sheetContentStateOwnerScope
    self.dismissStateOwnerScope = dismissStateOwnerScope
    self.onDismiss = onDismiss
    self.onDismissStateOwnerScope = onDismissStateOwnerScope
  }

  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    let dismissInvalidator = context.invalidationProxy?.invalidator
    let onDismiss = presentationDismissObserver(
      onDismiss,
      stateOwnerScope: onDismissStateOwnerScope
    )
    let spec = palettePromptPresentationSpec()
    // Read while closed too, so a retained declaration observes style changes
    // before its next opening. The body itself resolves only when presented.
    let style = context.environmentValues.paletteStyle
    let terminalSize = context.environmentValues.terminalSize
    let prominence = context.environmentValues.controlProminence
    let styleEnvironment = context.environmentValues.styleEnvironmentSnapshot
    // Absorbed `paletteCommand(...)` contributions are captured off the
    // background before they are cleared, so they reach the palette body
    // even when the background is reused (toggle-only frames) rather than
    // re-resolved.
    var absorbed: [ActivePaletteCommand] = []
    let surface = spec.prepareSurface(context)
    return resolvePresentationModifier(
      content: content,
      isPresented: isPresented,
      in: context,
      prepareBackground: { background in
        absorbed = background.preferenceValues[PaletteCommandsPreferenceKey.self]
        background.preferenceValues[PaletteCommandsPreferenceKey.self] = []
      }
    ) { background, triggerIdentity in
      let backgroundIdentity = background.identity
      let portalEntryID = presentationAttachment(for: background, token: .family(spec.token))
      let dismiss: @MainActor @Sendable () -> Void = {
        [isPresented, dismissStateOwnerScope, dismissInvalidator, triggerIdentity] in
        withStateOwnerScope(dismissStateOwnerScope) {
          isPresented.wrappedValue = false
        }
        requestPresentationDismissReconcile(dismissInvalidator, triggerIdentity: triggerIdentity)
      }
      let item = PromptPresentationItem(
        id: portalEntryID,
        enablementPolicy: spec.enablementPolicy,
        title: title,
        surface: surface,
        actionPayloads: [],
        messagePayloads: [],
        contentPayloads: withStateOwnerScope(sheetContentStateOwnerScope) {
          portalDeclaredBuilderChildren(
            from: PaletteStyleHost(
              style: style, title: title, commands: absorbed,
              terminalSize: terminalSize, prominence: prominence,
              styleEnvironment: styleEnvironment,
              isPresented: { [isPresented, dismissStateOwnerScope] in
                withStateOwnerScope(dismissStateOwnerScope) { isPresented.wrappedValue }
              }, dismiss: dismiss)
          )
        },
        dismiss: dismiss,
        onDismiss: onDismiss
      )

      return .init(
        declarations: [
          .init(backgroundIdentity: backgroundIdentity) { registry in
            spec.reconcile(
              registry,
              backgroundIdentity,
              item
            )
          }
        ]
      )
    }
  }
}

extension ActionScope where Self: View {
  /// Presents a palette of the `paletteCommand(...)` contributions
  /// absorbed from this scope's subtree.
  ///
  /// A palette is declaration plus command data: the framework renders the
  /// commands, so there is no content closure. The snapshot is recomputed
  /// each resolve, so an open palette stays in sync with subtree changes.
  ///
  /// Mirrors `.toolbar()` ↔ `.toolbarItem(...)`.
  @MainActor
  public func paletteSheet<S: StringProtocol>(
    _ title: S,
    isPresented: Binding<Bool>,
    onDismiss: (@MainActor @Sendable () -> Void)? = nil
  ) -> some View & ActionScope {
    modifier(
      BuiltinPaletteSheetPresentationModifier(
        title: String(title),
        isPresented: isPresented,
        sheetContentStateOwnerScope: makePortalAttachmentStateOwnerScope(),
        dismissStateOwnerScope: makePortalAttachmentStateOwnerScope(),
        onDismiss: onDismiss,
        onDismissStateOwnerScope: makePortalAttachmentStateOwnerScope()
      )
    )
  }
}
