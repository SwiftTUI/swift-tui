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
  private let rows: [HostedCollectionRowSelection]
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
    rows: [HostedCollectionRowSelection],
    policy: CollectionSelectionPolicy<SelectionValue>,
    onActivate: (@MainActor (SelectionValue) -> Void)?,
    indexedSource: (any IndexedChildSource)?,
    scrollCurrency: CollectionScrollCurrency?,
    activeRowIndex: Int?
  ) {
    self.context = context
    self.view = view
    self.rows = rows
    self.policy = policy
    self.onActivate = onActivate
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

  private func rowIsEnabled(_ index: Int) -> Bool {
    hostedCollectionRowIsEnabled(at: index, among: rows, indexedSource: indexedSource)
  }

  /// Activates the row tagged `tag`: selects it under single selection, then
  /// runs the list's activation callback. Fails for a tag the selection value
  /// type cannot represent.
  private func activate(_ tag: SelectionTag) -> Bool {
    guard let value = policy.value(from: tag) else {
      return false
    }
    if !policy.isMultiple {
      _ = policy.select(tag)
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
    listRowIdentity(for: identity, rowIndex: rowIndex, rowIdentity: rows[rowIndex].identity)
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
    intake.registerPointerHandler(routeID: runtimePrimaryRouteID(for: identity)) { event in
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
      guard rows.indices.contains(index), rows[index].identity == query.identity else {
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
    return rows.firstIndex { row in
      if let identity = query.identity, row.identity == identity { return true }
      if let component = query.explicitIDComponent {
        return row.identity.lastComponent == component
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
    guard let activeRowIndex, rows.indices.contains(activeRowIndex),
      rowIsEnabled(activeRowIndex)
    else {
      return nil
    }
    return rows[activeRowIndex].tag
  }

  /// Moves single selection to the nearest enabled, tagged, unselected row in
  /// `delta`'s direction and reveals it. Multiple selection has no stepping.
  private func stepSelection(by delta: Int) -> Bool {
    guard !rows.isEmpty, !policy.isMultiple else { return false }
    let current =
      policy.firstSelectedIndex(among: rows)
      ?? (delta > 0 ? -1 : rows.count)
    var candidate = current + delta
    while rows.indices.contains(candidate) {
      if rowIsEnabled(candidate), let tag = rows[candidate].tag, !policy.contains(tag) {
        _ = policy.select(tag)
        break
      }
      candidate += delta
    }
    guard rows.indices.contains(candidate) else { return false }
    if let scrollCurrency {
      scrollCurrency.pinCurrentAnchor()
      if let selectedRow = policy.firstSelectedIndex(among: rows) {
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
  ) -> LocalKeyHandlerRegistry.FocusedKeyPressResult {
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
      guard rowIsEnabled(rowIndex), let tag = rows[rowIndex].tag else { return .ignored }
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
  ) -> LocalKeyHandlerRegistry.FocusedKeyPressResult {
    var targetIndex = rowIndex
    var candidate = rowIndex + delta
    while rows.indices.contains(candidate) {
      if rows[candidate].tag != nil, rowIsEnabled(candidate) {
        targetIndex = candidate
        break
      }
      candidate += delta
    }
    guard rowIsEnabled(targetIndex), let targetTag = rows[targetIndex].tag else {
      return .ignored
    }
    if !policy.isMultiple { _ = policy.select(targetTag) }
    if let scrollCurrency {
      scrollCurrency.pinCurrentAnchor()
      scrollCurrency.reveal(row: targetIndex)
    }
    return .focus(rowIdentity(at: targetIndex))
  }

  // MARK: - Row actions

  /// Registers the activation action of every tagged row an input can reach:
  /// all of them for an eagerly resolved list, a bounded band around the
  /// visible window for an indexed one. Returns that band, if there is one.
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
      guard let tag = rows[rowIndex].tag else {
        continue
      }
      intake.registerAction(
        identity: rowIdentity(at: rowIndex),
        accessibilityHandler: { [self] action in
          guard action == .activate, rowIsEnabled(rowIndex) else { return .unsupported }
          return policy.accessibilityActivation(of: tag)
        }
      ) { [self] in
        guard rowIsEnabled(rowIndex) else { return false }
        return toggleOrActivate(tag)
      }
    }
    return interactionBand
  }
}
