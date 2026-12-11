@_spi(Testing) import SwiftTUICore

/// The input handlers of one resolved ``Table``: its scroll routes, the
/// container's key presses, and the action and pointer route of each row.
///
/// One instance describes one resolve pass. Every handler it registers keeps
/// the instance alive, so a handler that fires after the pass still acts on
/// the rows, selection policy and scroll currency of the frame that
/// registered it. The keyboard cursor is the one piece of state the handlers
/// share and move between resolves.
@MainActor
final class TableInteractions<SelectionValue: Hashable & Sendable> {
  /// The resolve context of the pass that registered the handlers.
  ///
  /// The handlers read only its identity, but they must keep the whole
  /// context alive, as they did when they were closures that captured it. The
  /// context holds the pass's registries, and releasing those with the pass
  /// is observable: a row-bound navigation destination inside a tab then
  /// loses its state across a tab round trip (`DormantTabStateTests`).
  private let context: ResolveContext
  private var identity: Identity { context.identity }
  /// The table view itself, held only for its lifetime. When the handlers were
  /// closures inside the view they captured it whole, which kept its authored
  /// content alive until the next resolve replaced them; this keeps that
  /// lifetime unchanged.
  private let view: Any
  private let rows: [HostedCollectionRowSelection]
  /// The indices of the rows that carry a selection tag, in dataset order.
  private let selectableRowIndices: [Int]
  private let policy: CollectionSelectionPolicy<SelectionValue>
  /// The windowed row source, or `nil` when every row resolved eagerly.
  private let indexedSource: (any IndexedChildSource)?
  /// `nil` for an empty table, which has nothing to scroll.
  private let scrollCurrency: CollectionScrollCurrency?
  /// The node whose state slot persists the keyboard cursor across resolves.
  private let ownerNode: SwiftTUICore.ViewNode?
  /// The selected row as of the resolve pass.
  private let selectedIndex: Int?
  /// The keyboard cursor. Under multiple selection it moves independently of
  /// membership; a handler that moves it also persists it for the next resolve.
  private var activeRowIndex: Int?

  init(
    context: ResolveContext,
    view: Any,
    selections: HostedCollectionRowSelections,
    policy: CollectionSelectionPolicy<SelectionValue>,
    indexedSource: (any IndexedChildSource)?,
    scrollCurrency: CollectionScrollCurrency?,
    ownerNode: SwiftTUICore.ViewNode?,
    selectedIndex: Int?,
    activeRowIndex: Int?
  ) {
    self.context = context
    self.view = view
    rows = selections.rows
    selectableRowIndices = selections.selectableIndices
    self.policy = policy
    self.indexedSource = indexedSource
    self.scrollCurrency = scrollCurrency
    self.ownerNode = ownerNode
    self.selectedIndex = selectedIndex
    self.activeRowIndex = activeRowIndex
  }

  /// Registers every handler of an enabled table.
  ///
  /// Returns the bounded band of rows an indexed table registered row routes
  /// for, or `nil` when the table registered one for every selectable row. The
  /// scroll route publishes the band so the run loop can re-resolve a stale one.
  func register(with intake: HandlerDescriptorIntake) -> Range<Int>? {
    if let scrollCurrency {
      registerScrollRoutes(for: scrollCurrency, with: intake)
    }
    intake.registerKeyPressHandler(identity: identity) { [self] keyPress in
      handleKeyPress(keyPress)
    }
    guard policy.isSelectable else { return nil }
    return registerRowRoutes(with: intake)
  }

  // MARK: - Shared row behaviour

  /// Eligibility is authored row content (see `tableRowIsEnabled`). Indexed
  /// rows realize only a navigation or activation candidate on demand, never
  /// the dataset; the source caches the realized row.
  private func rowIsEnabled(_ index: Int) -> Bool {
    hostedCollectionRowIsEnabled(at: index, among: rows, indexedSource: indexedSource)
  }

  /// Moves the keyboard cursor to `index` and persists it across resolves.
  private func setActiveRow(_ index: Int) {
    activeRowIndex = index
    withPersistentDormantStateSlot {
      ownerNode?.setStateSlot(
        ordinal: StateSlotOrdinals.tableKeyboardSelection,
        value: rows[index].tag.flatMap(policy.value(from:)),
        invalidationIdentity: identity
      )
    }
  }

  /// Selection movement receives the same one-shot measured-window refinement
  /// as scrollTo, including space claimed by newly visible overflow indicators.
  private func revealRow(_ index: Int) {
    guard let scrollCurrency else { return }
    if let registry = context.liveScrollPositionRegistry {
      _ = registry.scrollToTarget(
        ScrollTargetQuery(identity: rows[index].identity),
        anchor: nil, scopeIdentity: identity)
    } else {
      scrollCurrency.reveal(row: index)
    }
  }

  /// A press or activation on a row: toggles membership under multiple
  /// selection, selects the row otherwise.
  private func toggleOrSelect(_ tag: SelectionTag) -> Bool {
    policy.isMultiple ? policy.toggle(tag) : policy.select(tag)
  }

  // MARK: - Scrolling

  private func registerScrollRoutes(
    for scrollCurrency: CollectionScrollCurrency,
    with intake: HandlerDescriptorIntake
  ) {
    scrollCurrency.registerScrollPosition(with: intake) { [self] query in
      rowIndex(matching: query)
    }
    intake.registerPointerHandler(routeID: runtimePrimaryRouteID(for: identity)) { event in
      scrollCurrency.scrollOutcome(forWheel: event)
    }
  }

  /// The row a scroll target names, or `nil` when it names none of this
  /// table's rows.
  private func rowIndex(matching query: ScrollTargetQuery) -> Int? {
    if let index = query.expectedCollectionRowIndex {
      guard rows.indices.contains(index), rows[index].identity == query.identity else {
        return nil
      }
      return index
    }
    if let indexedSource { return indexedSource.elementIndex(matching: query) }
    return rows.firstIndex { row in
      if let identity = query.identity { return row.identity == identity }
      return query.explicitIDComponent == row.identity.lastComponent
    }
  }

  // MARK: - Key presses

  /// Scroll keys first, then selection keys for a selectable table.
  private func handleKeyPress(_ keyPress: KeyPress) -> Bool {
    guard keyPress.modifiers.isEmpty else {
      return false
    }
    let key = keyPress.key
    if let scrollCurrency, applyCollectionScrollKey(key, to: scrollCurrency) {
      return true
    }
    guard policy.isSelectable else {
      return false
    }
    return policy.isMultiple ? handleMultipleSelectionKey(key) : handleSingleSelectionKey(key)
  }

  /// Multiple selection: the arrows move the keyboard cursor without changing
  /// membership, and Space or Return toggles the row under it.
  private func handleMultipleSelectionKey(_ key: KeyEvent) -> Bool {
    switch key {
    case .space, .return:
      guard let index = activeRowIndex, rowIsEnabled(index), let tag = rows[index].tag else {
        return false
      }
      setActiveRow(index)
      return policy.toggle(tag)
    case .arrowUp:
      return moveActiveRow(by: -1)
    case .arrowDown:
      return moveActiveRow(by: 1)
    default:
      return false
    }
  }

  /// Moves the keyboard cursor to the next enabled selectable row in `delta`'s
  /// direction and reveals it.
  private func moveActiveRow(by delta: Int) -> Bool {
    guard !selectableRowIndices.isEmpty else { return false }
    let current =
      activeRowIndex.flatMap { selectableRowIndices.firstIndex(of: $0) }
      ?? (delta > 0 ? -1 : selectableRowIndices.count)
    // Skip disabled rows; with none ahead the cursor stays put.
    var next = current + delta
    while selectableRowIndices.indices.contains(next),
      !rowIsEnabled(selectableRowIndices[next])
    {
      next += delta
    }
    if !selectableRowIndices.indices.contains(next) {
      guard selectableRowIndices.indices.contains(current) else { return false }
      next = current
    }
    let index = selectableRowIndices[next]
    scrollCurrency?.pinCurrentAnchor()
    setActiveRow(index)
    revealRow(index)
    return true
  }

  /// Single selection: the arrows step the selection itself and reveal it.
  private func handleSingleSelectionKey(_ key: KeyEvent) -> Bool {
    let delta: Int
    switch key {
    case .arrowUp:
      delta = -1
    case .arrowDown:
      delta = 1
    default:
      return false
    }
    guard !rows.isEmpty else {
      return false
    }

    let selectableTags = selectableRowIndices.compactMap { rows[$0].tag }
    guard
      policy.step(
        orderedTags: selectableTags, delta: delta,
        isEnabled: { rowIsEnabled(selectableRowIndices[$0]) })
    else {
      return false
    }
    if let scrollCurrency {
      // Pin the currently-shown top row first: while nothing is stored the
      // window IS the selection, so a minimal reveal would still be
      // re-centred by the fallback underneath it.
      scrollCurrency.pinCurrentAnchor()
      if let selectedRow = policy.firstSelectedIndex(among: rows) {
        revealRow(selectedRow)
      }
    }
    return true
  }

  // MARK: - Row routes

  /// Registers the action and pointer route of every row an input can reach:
  /// each selectable row of an eagerly resolved table, a bounded band around
  /// the visible window for an indexed one. Returns that band, if there is one.
  private func registerRowRoutes(with intake: HandlerDescriptorIntake) -> Range<Int>? {
    var interactionBand: Range<Int>?
    if indexedSource != nil {
      let window = scrollCurrency?.interactionWindow
      interactionBand = collectionInteractionBand(
        count: rows.count,
        scrollAnchorRow: window?.firstRow,
        selectionAnchor: selectedIndex,
        visibleRowCount: window?.rowCount
      )
    }
    let interactionIndices: any Sequence<Int> =
      if let interactionBand { interactionBand } else { selectableRowIndices }
    for rowIndex in interactionIndices {
      guard let tag = rows[rowIndex].tag else {
        continue
      }
      registerRowRoute(at: rowIndex, tag: tag, with: intake)
    }
    return interactionBand
  }

  private func registerRowRoute(
    at rowIndex: Int,
    tag: SelectionTag,
    with intake: HandlerDescriptorIntake
  ) {
    let rowIdentity = tableRowIdentity(
      for: identity, rowIndex: rowIndex, rowIdentity: rows[rowIndex].identity)
    intake.registerAction(
      identity: rowIdentity,
      accessibilityHandler: { [self] action in
        guard action == .activate, rowIsEnabled(rowIndex) else { return .unsupported }
        return policy.accessibilityActivation(of: tag)
      }
    ) { [self] in
      guard rowIsEnabled(rowIndex) else { return false }
      return toggleOrSelect(tag)
    }

    intake.registerPointerHandler(routeID: runtimePrimaryRouteID(for: rowIdentity)) {
      [self] event in
      // A disabled row has no pointer action, like a disabled control.
      guard rowIsEnabled(rowIndex) else { return .ignored }
      switch event.kind {
      case .down(.primary):
        if policy.isMultiple { setActiveRow(rowIndex) }
        _ = toggleOrSelect(tag)
        return .claimed
      case .up(.primary):
        return .claimed
      default:
        return .ignored
      }
    }
  }
}
