@_spi(Testing) import SwiftTUICore

/// The input handlers of one resolved ``List``: its scroll routes, the key
/// presses of the container and of a focused row, and the per-row actions.
///
/// One instance describes one resolve pass. Every handler it registers keeps
/// the instance alive, so a handler that fires after the pass still acts on
/// the rows, selection policy and scroll currency of the frame that
/// registered it.
@MainActor
final class ListInteractions<SelectionValue: Hashable & Sendable> {
  /// The resolve context of the pass that registered the handlers.
  ///
  /// The handlers read only its identity, but they must keep the whole
  /// context alive, as they did when they were closures that captured it. The
  /// context holds the pass's registries, and releasing those with the pass
  /// is observable: a row-bound navigation destination inside a tab then
  /// loses its state across a tab round trip (`DormantTabStateTests`).
  private let context: ResolveContext
  private var identity: Identity { context.identity }
  /// The list view itself, held only for its lifetime. When the handlers were
  /// closures inside the view they captured it whole, which kept its authored
  /// content alive until the next resolve replaced them; this keeps that
  /// lifetime unchanged.
  private let view: Any
  private weak var ownerNode: SwiftTUICore.ViewNode?
  private let rows: HostedCollectionRows<SelectionValue>
  private let policy: CollectionSelectionPolicy<SelectionValue>
  private let onActivate: (@MainActor (SelectionValue) -> Void)?
  /// The windowed row source, or `nil` when every row resolved eagerly.
  private let indexedSource: (any IndexedChildSource)?
  /// `nil` for an empty list, which has nothing to scroll.
  private let scrollCurrency: CollectionScrollCurrency?
  /// The focused row, else the selected one, as of the resolve pass.
  private let activeRowIndex: Int?

  init(
    context: ResolveContext,
    view: Any,
    rows: HostedCollectionRows<SelectionValue>,
    policy: CollectionSelectionPolicy<SelectionValue>,
    onActivate: (@MainActor (SelectionValue) -> Void)?,
    ownerNode: SwiftTUICore.ViewNode?,
    indexedSource: (any IndexedChildSource)?,
    scrollCurrency: CollectionScrollCurrency?,
    activeRowIndex: Int?
  ) {
    self.context = context
    self.view = view
    self.rows = rows
    self.policy = policy
    self.onActivate = onActivate
    self.ownerNode = ownerNode
    self.indexedSource = indexedSource
    self.scrollCurrency = scrollCurrency
    self.activeRowIndex = activeRowIndex
  }

  /// Registers every handler of an enabled list.
  ///
  /// Returns the bounded band of rows an indexed list registered row actions
  /// for, or `nil` when the list registered one for every tagged row. The
  /// scroll route publishes the band so the run loop can re-resolve a stale one.
  func register(with intake: HandlerDescriptorIntake) -> Range<Int>? {
    if let scrollCurrency {
      registerScrollRoutes(for: scrollCurrency, with: intake)
      // Scrolling may fall back through hosted content; selection and
      // activation belong only to the exact focused container or row.
      // The registry checks the live dispatch target, not resolve-time focus.
      intake.registerKeyPressHandler(identity: identity) { keyPress in
        guard keyPress.modifiers.isEmpty else { return false }
        return applyCollectionScrollKey(keyPress.key, to: scrollCurrency)
      }
    }
    intake.registerKeyPressHandler(
      identity: identity, requiresFocusedTarget: true
    ) { [self] keyPress in
      handleContainerKeyPress(keyPress)
    }
    guard policy.isSelectable else { return nil }
    // One handler serves the live focused row, including a target that
    // scrolling will realize on the next frame. Selection and focus advance to
    // the same index; geometric focus movement cannot reach rows outside the
    // current viewport.
    intake.registerFocusedKeyPressHandler(identity: identity) { [self] keyPress, focused in
      handleFocusedRowKeyPress(keyPress, focused: focused)
    }
    return registerRowActions(with: intake)
  }

  // MARK: - Shared row behaviour

  // SwiftUI highlights the focused row alone when an arrow moves within
  // a shared value. Selecting a different value restores the whole group.
  // No extra slot is needed on the usual path of distinct values.
  private func select(_ tag: SelectionTag, movingFocus: Bool = false) {
    defer { _ = policy.select(tag) }
    guard let ownerNode else { return }
    let ordinal = StateSlotOrdinals.listFocusedSelection
    let focusedValue: SelectionValue?
    if policy.contains(tag) {
      guard movingFocus else { return }
      focusedValue = policy.value(from: tag)
    } else {
      guard ownerNode.hasStateSlot(ordinal: ordinal) else { return }
      focusedValue = nil
    }
    withTransientDormantStateSlot {
      ownerNode.setStateSlot(
        ordinal: ordinal, value: focusedValue, invalidationIdentity: identity)
    }
  }

  /// Activates the row tagged `tag`: selects it under single selection, then
  /// runs the list's activation callback. Fails for a tag the selection value
  /// type cannot represent.
  private func activate(_ tag: SelectionTag) -> Bool {
    guard let value = policy.value(from: tag) else {
      return false
    }
    if !policy.isMultiple {
      select(tag)
    }
    onActivate?(value)
    return true
  }

  /// Space and Return on a row: toggles membership under multiple selection,
  /// activates the row otherwise.
  private func toggleOrActivate(_ tag: SelectionTag) -> Bool {
    policy.isMultiple ? policy.toggle(tag) : activate(tag)
  }

  private func rowIdentity(at rowIndex: Int) -> Identity {
    listRowIdentity(for: identity, rowIndex: rowIndex, rowIdentity: rows.identity(at: rowIndex))
  }

  // MARK: - Scrolling

  private func registerScrollRoutes(
    for scrollCurrency: CollectionScrollCurrency,
    with intake: HandlerDescriptorIntake
  ) {
    // Registration is unconditional for an enabled non-empty collection:
    // scrolling is not a selection feature, and this registration is what
    // lets `ScrollViewProxy` reach the collection at all.
    scrollCurrency.registerScrollPosition(with: intake) { [self] query in
      rowIndex(matching: query)
    }
    intake.registerPointerHandler(route: runtimePrimaryRoute(for: identity)) { event in
      if case .down(.primary) = event.kind {
        // A press click-focuses the row under it, and while nothing is
        // stored the window centres on the focused row. Pin the shown
        // window first, as the arrow keys do, so the release lands on
        // the pressed row (STUI-1291). The press itself stays unclaimed.
        scrollCurrency.pinCurrentAnchor()
        return .ignored
      }
      return scrollCurrency.scrollOutcome(forWheel: event)
    }
  }

  /// The row a scroll target names, or `nil` when it names none of this
  /// list's rows.
  private func rowIndex(matching query: ScrollTargetQuery) -> Int? {
    if let index = query.expectedCollectionRowIndex {
      guard rows.indices.contains(index), rows.identity(at: index) == query.identity else {
        return nil
      }
      return index
    }
    if let identity = query.identity,
      let index = listRowIndex(parsedFrom: identity, container: self.identity),
      rows.indices.contains(index)
    {
      return index
    }
    if let indexedSource { return indexedSource.elementIndex(matching: query) }
    return rows.indices.first { index in
      let rowIdentity = rows.identity(at: index)
      if let identity = query.identity, rowIdentity == identity { return true }
      if let component = query.explicitIDComponent {
        return rowIdentity.lastComponent == component
      }
      return false
    }
  }

  // MARK: - Container key presses

  /// Selection keys while the list itself holds focus: the arrows step single
  /// selection, and Return and Space act on the active row.
  private func handleContainerKeyPress(_ keyPress: KeyPress) -> Bool {
    guard keyPress.modifiers.isEmpty, policy.isSelectable else {
      return false
    }
    switch keyPress.key {
    case .arrowUp:
      return stepSelection(by: -1)
    case .arrowDown:
      return stepSelection(by: 1)
    case .return:
      guard let tag = actionableActiveRowTag else { return false }
      return activate(tag)
    case .space:
      guard let tag = actionableActiveRowTag else { return false }
      return toggleOrActivate(tag)
    default:
      return false
    }
  }

  /// The tag of the active row, when that row exists, is enabled and is tagged.
  private var actionableActiveRowTag: SelectionTag? {
    guard let activeRowIndex, rows.isEnabled(at: activeRowIndex) else { return nil }
    return rows.tag(at: activeRowIndex)
  }

  /// Moves single selection to the nearest enabled, tagged, unselected row in
  /// `delta`'s direction and reveals it. Multiple selection has no stepping.
  private func stepSelection(by delta: Int) -> Bool {
    guard !policy.isMultiple else { return false }
    let current = rows.selectedIndex ?? (delta > 0 ? -1 : rows.count)
    guard
      let next = rows.nextSelectableIndex(
        from: current, by: delta, where: { !policy.contains($0) }),
      let tag = rows.tag(at: next)
    else { return false }
    select(tag)
    if let scrollCurrency {
      scrollCurrency.pinCurrentAnchor()
      if let selectedRow = rows.selectedIndex {
        scrollCurrency.reveal(row: selectedRow)
      }
    }
    return true
  }

  // MARK: - Focused-row key presses

  /// Keys while one of the list's rows holds focus: the arrows move focus and
  /// selection together, and Return and Space act on the focused row.
  private func handleFocusedRowKeyPress(
    _ keyPress: KeyPress,
    focused: Identity
  ) -> KeyHandlerRegistry.FocusedKeyPressResult {
    guard keyPress.modifiers.isEmpty,
      let rowIndex = listRowIndex(parsedFrom: focused, container: identity),
      rows.indices.contains(rowIndex)
    else { return .ignored }
    switch keyPress.key {
    case .arrowUp:
      return moveFocus(from: rowIndex, by: -1)
    case .arrowDown:
      return moveFocus(from: rowIndex, by: 1)
    case .return, .space:
      guard rows.isEnabled(at: rowIndex), let tag = rows.tag(at: rowIndex) else {
        return .ignored
      }
      return toggleOrActivate(tag) ? .handled : .ignored
    default:
      return .ignored
    }
  }

  /// Moves focus, and single selection with it, to the nearest enabled tagged
  /// row in `delta`'s direction. With none ahead, focus stays on `rowIndex`.
  private func moveFocus(
    from rowIndex: Int,
    by delta: Int
  ) -> KeyHandlerRegistry.FocusedKeyPressResult {
    let targetIndex = rows.nextSelectableIndex(from: rowIndex, by: delta) ?? rowIndex
    guard rows.isEnabled(at: targetIndex), let targetTag = rows.tag(at: targetIndex) else {
      return .ignored
    }
    if !policy.isMultiple { select(targetTag, movingFocus: targetIndex != rowIndex) }
    if let scrollCurrency {
      scrollCurrency.pinCurrentAnchor()
      scrollCurrency.reveal(row: targetIndex)
    }
    return .focus(rowIdentity(at: targetIndex))
  }

  // MARK: - Row actions

  /// Registers the activation action of every row an input can reach: each
  /// tagged row of an eagerly resolved list, a bounded band around the visible
  /// window for an indexed one. Returns that band, if there is one.
  ///
  /// The band holds rows the frame does not realize, so an action reads its
  /// row's tag when it runs.
  private func registerRowActions(with intake: HandlerDescriptorIntake) -> Range<Int>? {
    var interactionBand: Range<Int>?
    if indexedSource != nil {
      let window = scrollCurrency?.interactionWindow
      interactionBand = collectionInteractionBand(
        count: rows.count,
        scrollAnchorRow: window?.firstRow,
        selectionAnchor: activeRowIndex,
        visibleRowCount: window?.rowCount
      )
    }
    for rowIndex in interactionBand ?? rows.indices {
      if indexedSource == nil, rows.tag(at: rowIndex) == nil { continue }
      intake.registerAction(
        identity: rowIdentity(at: rowIndex),
        accessibilityHandler: { [self] action in
          guard action == .activate, rows.isEnabled(at: rowIndex),
            let tag = rows.tag(at: rowIndex)
          else { return .unsupported }
          return policy.accessibilityActivation(of: tag)
        }
      ) { [self] in
        guard rows.isEnabled(at: rowIndex), let tag = rows.tag(at: rowIndex) else {
          return false
        }
        return toggleOrActivate(tag)
      }
    }
    return interactionBand
  }
}
