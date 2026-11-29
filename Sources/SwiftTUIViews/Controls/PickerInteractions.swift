import SwiftTUICore

/// The input handlers of one resolved, enabled ``Picker``: its key presses,
/// the wheel, the pointer route of each option, the assistive value action,
/// and, for a style that presents its options as a menu, the trigger.
///
/// One instance describes one resolve pass. Every handler it registers keeps
/// the instance alive, so a handler that fires after the pass still acts on
/// the options and style of the frame that registered it. A menu's expansion
/// lives in the owner node's state slot, which the handlers read and write.
@MainActor
final class PickerInteractions<SelectionValue: Hashable> {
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
  private let style: AnyPickerStyle
  /// Whether the style presents its options as a menu behind a trigger, as
  /// the picker read it from the style when it resolved.
  private let wantsTrigger: Bool
  private let options: [PickerResolvedOption]
  private let orderedTags: [SelectionTag]
  /// Whether the picker held focus when it resolved.
  private let isFocused: Bool

  init(
    context: ResolveContext,
    binding: Binding<SelectionValue>,
    ownerNode: SwiftTUICore.ViewNode?,
    style: AnyPickerStyle,
    wantsTrigger: Bool,
    options: [PickerResolvedOption],
    isFocused: Bool
  ) {
    self.context = context
    self.binding = binding
    self.ownerNode = ownerNode
    self.style = style
    self.wantsTrigger = wantsTrigger
    self.options = options
    orderedTags = options.map(\.tag)
    self.isFocused = isFocused
  }

  func register(with intake: HandlerDescriptorIntake) {
    intake.registerKeyPressHandler(identity: identity) { [self] keyPress in
      handleKeyPress(keyPress)
    }
    intake.registerPointerHandler(routeID: runtimePrimaryRouteID(for: identity)) {
      [self] event in
      handleWheel(event)
    }
    for (index, option) in options.enumerated() {
      let routeID = runtimePrimaryRouteID(
        for: pickerOptionIdentity(
          for: identity,
          index: index
        )
      )
      intake.registerPointerHandler(routeID: routeID) { [self] event in
        handleOptionPointer(event, option: option)
      }
    }
    intake.registerAction(
      identity: identity,
      accessibilityHandler: { [self] action in setValue(for: action) }
    ) { [self] in
      guard wantsTrigger else { return false }
      setMenuExpanded(!isMenuExpanded)
      return true
    }
    if wantsTrigger {
      let triggerRouteID = runtimePrimaryRouteID(
        for: pickerTriggerIdentity(for: identity)
      )
      intake.registerPointerHandler(routeID: triggerRouteID) { [self] event in
        handleTriggerPointer(event)
      }
    }
  }

  // MARK: - Menu expansion

  /// Whether a menu's option list currently takes navigation. Until
  /// explicitly toggled, a menu is expanded exactly while the picker holds
  /// focus.
  ///
  /// Dispatch may drain several inputs before the next resolve, so this reads
  /// the stored expansion every time: each event must observe the synchronous
  /// expansion write from the preceding event.
  private var isMenuExpanded: Bool {
    let expanded =
      ownerNode?.stateSlot(
        ordinal: StateSlotOrdinals.pickerMenuExpansion, seed: nil as Bool?) ?? nil
    return expanded ?? isFocused
  }

  private func setMenuExpanded(_ expanded: Bool) {
    ownerNode?.setStateSlot(
      ordinal: StateSlotOrdinals.pickerMenuExpansion,
      value: expanded as Bool?,
      invalidationIdentity: identity
    )
  }

  // MARK: - Selection

  private func stepSelection(by delta: Int) -> Bool {
    stepBoundSelection(
      binding,
      orderedTags: orderedTags,
      delta: delta,
      isEnabled: { options[$0].isEnabled }
    )
  }

  // MARK: - Handlers

  /// Selection keys step through the options. A collapsed menu expands on the
  /// first selection key instead, and Escape collapses an expanded one.
  private func handleKeyPress(_ keyPress: KeyPress) -> Bool {
    guard keyPress.modifiers.isEmpty else {
      return false
    }
    if wantsTrigger, keyPress.key == .escape, isMenuExpanded {
      setMenuExpanded(false)
      return true
    }
    let delta = style.selectionDelta(for: keyPress.key)
    guard let delta, !options.isEmpty else {
      return false
    }

    if wantsTrigger, !isMenuExpanded {
      setMenuExpanded(true)
      return true
    }
    return stepSelection(by: delta)
  }

  private func handleWheel(_ event: LocalPointerEvent) -> PointerDispatchOutcome {
    guard case .scrolled(let deltaX, let deltaY) = event.kind,
      let delta = pointerSelectionDelta(deltaX: deltaX, deltaY: deltaY)
    else {
      return .ignored
    }
    return stepSelection(by: delta) ? .claimed : .ignored
  }

  /// A press on an option selects it and, for a menu, collapses the menu once
  /// the selection moved.
  private func handleOptionPointer(
    _ event: LocalPointerEvent,
    option: PickerResolvedOption
  ) -> PointerDispatchOutcome {
    switch event.kind {
    case .down(.primary):
      // Disabled rows still claim the click so release activation cannot
      // walk up to the picker and toggle the menu.
      guard option.isEnabled else { return .claimed }
      let before = binding.wrappedValue
      _ = setBoundSelection(binding, to: option.tag)
      if wantsTrigger, before != binding.wrappedValue {
        setMenuExpanded(false)
      }
      return .claimed
    case .up(.primary):
      return .claimed
    default:
      return .ignored
    }
  }

  private func handleTriggerPointer(_ event: LocalPointerEvent) -> PointerDispatchOutcome {
    switch event.kind {
    case .down(.primary):
      setMenuExpanded(!isMenuExpanded)
      return .claimed
    case .up(.primary):
      return .claimed
    default:
      return .ignored
    }
  }

  /// The assistive "set value" action. The value is the token of the option
  /// to select, as published in the picker's accessibility metadata.
  private func setValue(for action: AccessibilityAction) -> AccessibilityActionOutcome {
    guard case .setValue(.text(let token)) = action else { return .unsupported }
    guard let parsed = UInt64(token), String(parsed) == token,
      let option = options.first(where: { $0.token == parsed }),
      option.isEnabled
    else { return .invalidValue }
    let before = binding.wrappedValue
    guard setBoundSelection(binding, to: option.tag) else { return .invalidValue }
    if wantsTrigger, before != binding.wrappedValue {
      setMenuExpanded(false)
    }
    return before == binding.wrappedValue ? .unchanged : .changed
  }
}
