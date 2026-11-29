import SwiftTUICore

/// The input handlers of one resolved ``TabView``: the per-tab assistive
/// actions, the strip's key presses and activation, and the pointer routes of
/// the strip items and the overflow menu.
///
/// One instance describes one resolve pass. Every handler it registers keeps
/// the instance alive, so a handler that fires after the pass still acts on
/// the tags, selection and style presentation of the frame that registered it.
/// The strip cursor and the overflow menu's expanded flag live in the owner
/// node's state slots, which the handlers read and write through
/// `TabSelectionState`.
@MainActor
final class TabViewInteractions<SelectionValue: Hashable> {
  /// The resolve context of the pass that registered the handlers.
  ///
  /// The handlers read only its identity, but they must keep the whole
  /// context alive, as they did when they were closures that captured it. The
  /// context holds the pass's registries, and releasing those with the pass
  /// is observable: a row-bound navigation destination inside a tab then
  /// loses its state across a tab round trip (`DormantTabStateTests`).
  private let context: ResolveContext
  private var identity: Identity { context.identity }
  private let binding: Binding<SelectionValue>
  private let ownerNode: SwiftTUICore.ViewNode?
  /// Handlers hold tags only. Holding the option array would also own every
  /// deferred payload's authored State seeds through retained chrome.
  private let orderedTags: [SelectionTag]
  private let selectedIndex: Int?
  private let presentation: TabViewStylePresentation

  init(
    context: ResolveContext,
    binding: Binding<SelectionValue>,
    ownerNode: SwiftTUICore.ViewNode?,
    orderedTags: [SelectionTag],
    selectedIndex: Int?,
    presentation: TabViewStylePresentation
  ) {
    self.context = context
    self.binding = binding
    self.ownerNode = ownerNode
    self.orderedTags = orderedTags
    self.selectedIndex = selectedIndex
    self.presentation = presentation
  }

  /// Registers the keyboard and assistive handlers of an enabled tab view.
  /// `accessibilityTargets` holds one assistive tab identity per tag, in
  /// order.
  func register(with intake: HandlerDescriptorIntake, accessibilityTargets: [Identity]) {
    for index in orderedTags.indices {
      let tag = orderedTags[index]
      intake.registerAction(identity: accessibilityTargets[index]) { [self] in
        guard !pickerSelectionMatches(tag, selection: binding.wrappedValue) else { return false }
        collapseOverflowMenu()
        return setBoundSelection(binding, to: tag)
      }
    }
    intake.registerKeyPressHandler(
      identity: identity,
      requiresFocusedTarget: true,
      handler: { [self] keyPress in handleKeyPress(keyPress) })
    intake.registerAction(identity: identity) { [self] in
      activateFocusedItem()
    }
  }

  /// Registers the pointer routes of the strip items, the overflow trigger and
  /// the overflow menu items.
  func registerPointerRoutes(with intake: HandlerDescriptorIntake) {
    // Custom styles receive every item and can place any item in either the
    // primary strip or an overflow surface. Keep the registered route family
    // complete and let the style choose which wrappers it renders.
    for index in orderedTags.indices {
      registerPressHandler(
        for: tabItemIdentity(for: identity, index: index), with: intake
      ) { [self] in
        collapseOverflowMenu()
        setFocusedTab(index)
        _ = setBoundSelection(binding, to: orderedTags[index])
      }
    }

    guard let overflowPresentation = presentation.overflowMenu else {
      return
    }

    registerPressHandler(
      for: tabOverflowTriggerIdentity(for: identity), with: intake
    ) { [self] in
      let nextExpanded = !isOverflowMenuExpanded
      setOverflowMenuExpanded(nextExpanded)
      if nextExpanded, let focusIndex = overflowPresentation.preferredOverflowFocusIndex {
        setFocusedTab(focusIndex)
      }
    }

    for index in orderedTags.indices {
      registerPressHandler(
        for: tabOverflowItemIdentity(for: identity, index: index), with: intake
      ) { [self] in
        setFocusedTab(index)
        collapseOverflowMenu()
        _ = setBoundSelection(binding, to: orderedTags[index])
      }
    }
  }

  // MARK: - Stored strip state

  private var isOverflowMenuExpanded: Bool {
    TabSelectionState.storedTabOverflowMenuExpanded(in: ownerNode)
  }

  private func setOverflowMenuExpanded(_ isExpanded: Bool) {
    TabSelectionState.setStoredTabOverflowMenuExpanded(
      isExpanded,
      in: ownerNode,
      invalidationIdentity: identity
    )
  }

  private func collapseOverflowMenu() {
    setOverflowMenuExpanded(false)
  }

  private func setFocusedTab(_ index: Int) {
    TabSelectionState.setStoredFocusedTabIndex(
      index,
      tags: orderedTags,
      in: ownerNode,
      invalidationIdentity: identity
    )
  }

  private func moveStripFocus(by delta: Int) {
    TabSelectionState.moveStoredTabFocus(
      ownerNode: ownerNode,
      selectedIndex: selectedIndex,
      orderedTags: orderedTags,
      delta: delta,
      presentation: presentation,
      invalidationIdentity: identity
    )
  }

  /// Expands the overflow menu when the strip cursor rests on its collapsed
  /// trigger. Returns whether it expanded.
  private func expandFocusedOverflowMenuIfNeeded() -> Bool {
    TabSelectionState.expandFocusedOverflowMenuIfNeeded(
      ownerNode: ownerNode,
      selectedIndex: selectedIndex,
      orderedTags: orderedTags,
      presentation: presentation,
      invalidationIdentity: identity
    )
  }

  private func moveOverflowMenuFocus(by delta: Int) -> Bool {
    TabSelectionState.moveStoredOverflowMenuFocus(
      ownerNode: ownerNode,
      selectedIndex: selectedIndex,
      orderedTags: orderedTags,
      delta: delta,
      presentation: presentation,
      invalidationIdentity: identity
    )
  }

  // MARK: - Keyboard

  /// Keys while the strip holds focus: Left and Right move the strip cursor,
  /// Up and Down open and walk the overflow menu, Escape closes it.
  private func handleKeyPress(_ keyPress: KeyPress) -> Bool {
    guard !orderedTags.isEmpty else {
      return false
    }

    switch keyPress {
    case KeyPress(.arrowLeft, modifiers: []):
      collapseOverflowMenu()
      moveStripFocus(by: -1)
      return true
    case KeyPress(.arrowRight, modifiers: []):
      collapseOverflowMenu()
      moveStripFocus(by: 1)
      return true
    case KeyPress(.escape, modifiers: []) where isOverflowMenuExpanded:
      collapseOverflowMenu()
      return true
    case KeyPress(.arrowDown, modifiers: []):
      return expandFocusedOverflowMenuIfNeeded() || moveOverflowMenuFocus(by: 1)
    case KeyPress(.arrowUp, modifiers: []):
      return expandFocusedOverflowMenuIfNeeded() || moveOverflowMenuFocus(by: -1)
    case KeyPress(.tab, modifiers: []), KeyPress(.tab, modifiers: .shift):
      collapseOverflowMenu()
      // Native SwiftUI remembers the strip cursor across a Tab round trip.
      return false
    case KeyPress(.return, modifiers: []):
      // Space activates ordinary tab items. Preserve Return for the
      // terminal overflow trigger and its expanded menu.
      if isOverflowMenuExpanded {
        return false
      }
      _ = expandFocusedOverflowMenuIfNeeded()
      return true
    default:
      return false
    }
  }

  /// The strip's activation action: opens the overflow menu when the cursor
  /// rests on its collapsed trigger, otherwise selects the item under the
  /// cursor.
  private func activateFocusedItem() -> Bool {
    if expandFocusedOverflowMenuIfNeeded() {
      return true
    }
    collapseOverflowMenu()
    return TabSelectionState.activateBoundTabSelection(
      binding,
      focusedIndexOwnerNode: ownerNode,
      orderedTags: orderedTags,
      selectedIndex: selectedIndex,
      presentation: presentation,
      invalidationIdentity: identity
    )
  }

  // MARK: - Pointer

  /// Routes a primary press on `target` to `press` and claims the matching
  /// release. Every other pointer event is ignored.
  private func registerPressHandler(
    for target: Identity,
    with intake: HandlerDescriptorIntake,
    press: @escaping @MainActor () -> Void
  ) {
    intake.registerPointerHandler(routeID: runtimePrimaryRouteID(for: target)) { event in
      switch event.kind {
      case .down(.primary):
        press()
        return .claimed
      case .up(.primary):
        return .claimed
      default:
        return .ignored
      }
    }
  }
}
