@_spi(Testing) import SwiftTUICore

/// Declares the cell content for a row in a ``Table``.
public struct TableRow<Content: View>: PrimitiveView, IterativeResolvableView {
  private var content: Content

  public init(
    @ViewBuilder content: () -> Content
  ) {
    self.content = content()
  }

  package func makeResolveWork(
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    resolvedNode(in: context).map { [$0] }
  }
}

extension TableRow {
  private func resolvedNode(in context: ResolveContext) -> ResolveWork<ResolvedNode> {
    resolveDeclaredChildrenWork(content, in: context, kindName: .cell).map {
      ResolvedNode(
        identity: context.identity, kind: .view(.tableRow), children: $0,
        environmentSnapshot: context.environment, transactionSnapshot: context.transaction,
        semanticMetadata: .init(accessibilityRole: .tableRow))
    }
  }
}

/// Presents row and column data in a terminal table.
public struct Table<SelectionValue: Hashable & Sendable, Rows: View>: PrimitiveView,
  IterativeResolvableView
{
  public var columns: [TableColumn]
  private var selectionPolicy: CollectionSelectionPolicy<SelectionValue>
  private var rows: Rows

  @_disfavoredOverload
  public init(
    selection: Binding<SelectionValue>,
    columns: [TableColumn],
    @ViewBuilder rows: () -> Rows
  ) {
    self.columns = columns
    selectionPolicy = .requiredSingle(selection)
    self.rows = rows()
  }

  public init(
    selection: Binding<SelectionValue?>,
    columns: [TableColumn],
    @ViewBuilder rows: () -> Rows
  ) {
    self.columns = columns
    selectionPolicy = .optionalSingle(selection)
    self.rows = rows()
  }

  public init(
    selection: Binding<Set<SelectionValue>>,
    columns: [TableColumn],
    @ViewBuilder rows: () -> Rows
  ) {
    self.columns = columns
    selectionPolicy = .multiple(selection)
    self.rows = rows()
  }

  public init(
    columns: [TableColumn],
    @ViewBuilder rows: () -> Rows
  ) where SelectionValue == Never {
    self.columns = columns
    selectionPolicy = .none
    self.rows = rows()
  }

  package func makeResolveWork(
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    resolvedNode(in: context).map { [$0] }
  }
}

extension Table {
  private struct ResolvedRows {
    var payloads: [TableRowPayload] = []
    /// The rows of a table that resolved each of them; `indexedRows` has them
    /// otherwise.
    var resolvedRows: [HostedCollectionRowSelection] = []
    /// How many rows resolved with the content.
    var resolvedRowCount = 0
    var children: [ResolvedNode] = []
    var runtimeIssues: [RuntimeIssue] = []
    var indexedSource: (any IndexedChildSource)?
    var indexedRows: HostedCollectionRows<SelectionValue>?
  }

  /// Environment-derived inputs, read once before the rows resolve.
  private struct EnvironmentInputs {
    var styleEnvironment: StyleEnvironmentSnapshot
    var isFocused: Bool
    var isEnabled: Bool
    var showsFocusEffect: Bool
    var showsIndicators: Bool
    var showsHeaders: Bool
    var columns: [TableColumnPayload]
    var tableStyle: ResolvedTableStyle

    /// Whether container focus is drawn: focus decorates the border and the
    /// selected row only while focus effects are enabled.
    var showsFocus: Bool { isFocused && showsFocusEffect }
  }

  private func resolvedNode(
    in context: ResolveContext
  ) -> ResolveWork<ResolvedNode> {
    let inputs = environmentInputs(in: context)
    return resolvedContent(inputs: inputs, in: context).map { completed in
      node(hosting: completed, inputs: inputs, in: context)
    }
  }

  private func environmentInputs(in context: ResolveContext) -> EnvironmentInputs {
    let styleEnvironment = context.environmentValues.styleEnvironmentSnapshot
    let isFocused =
      context.environmentValues.focusedIdentity(
        comparedAgainst: [context.identity]
      ) == context.identity
    let isEnabled = context.environmentValues.isEnabled
    let showsFocusEffect = context.environmentValues.isFocusEffectEnabled
    let showsIndicators =
      context.environmentValues.scrollIndicatorVisibility.allowsVisibleIndicators
    let showsHeaders =
      context.environmentValues.tableHeaderVisibility != .hidden
    let resolvedColumns = columns.map(\.resolvedTableColumnPayload)
    let tableStyle = context.environmentValues.tableStyle.resolveStyle(
      for: TableStyleConfiguration(
        columnCount: resolvedColumns.count,
        showsHeaders: showsHeaders,
        isSelectable: selectionPolicy.isSelectable,
        isEnabled: isEnabled,
        isFocused: isFocused,
        showsFocusEffect: showsFocusEffect,
        styleEnvironment: styleEnvironment
      )
    )
    return EnvironmentInputs(
      styleEnvironment: styleEnvironment,
      isFocused: isFocused,
      isEnabled: isEnabled,
      showsFocusEffect: showsFocusEffect,
      showsIndicators: showsIndicators,
      showsHeaders: showsHeaders,
      columns: resolvedColumns,
      tableStyle: tableStyle
    )
  }

  /// Resolves the content, and the rows in it unless a `ForEach` stands for
  /// them: such a table realizes its rows on demand.
  private func resolvedContent(
    inputs: EnvironmentInputs,
    in context: ResolveContext
  ) -> ResolveWork<ResolvedRows> {
    if inputs.columns.isEmpty {
      // With no column schema there are no hosted cells or row lifetimes.
      return .value(ResolvedRows())
    }
    let realizesRowsOnDemand = collectionContentRole(of: Rows.self).hasRowSource
    var rowContext = context.child(component: .named("TableRows"))
    rowContext.collectsRowSources = realizesRowsOnDemand
    return resolveDeclaredChildrenWork(rows, in: rowContext, kindName: .tableContent)
      .map { nodes in
        let collected = collectedRows(in: nodes)
        var resolvedContent =
          realizesRowsOnDemand
          ? windowedRows(
            from: collectedRowSource(of: collected, resolvedAs: nodes, in: rowContext),
            for: context, columns: inputs.columns, tableStyle: inputs.tableStyle)
          : eagerRows(from: collected)
        if let issue = eagerCollectionRuntimeIssue(
          rowCount: resolvedContent.resolvedRowCount, identity: context.identity, source: "Table")
        {
          resolvedContent.runtimeIssues.append(issue)
        }
        return resolvedContent
      }
  }

  /// Builds the table node around its resolved rows: hosted cells, row
  /// selection and review state, the keyboard cursor, the scroll currency, the
  /// input handlers, then the draw payload and container metadata.
  private func node(
    hosting completed: ResolvedRows,
    inputs: EnvironmentInputs,
    in context: ResolveContext
  ) -> ResolvedNode {
    var resolvedContent = completed
    let rows =
      completed.indexedRows
      ?? HostedCollectionRows(resolved: completed.resolvedRows, policy: selectionPolicy)
    if resolvedContent.indexedSource == nil {
      resolvedContent.children = hostedTableRowNodes(
        resolvedContent.children,
        columns: inputs.columns,
        rows: resolvedContent.payloads,
        joinGlyph: inputs.tableStyle.borderGlyphs.columnJoin
      )
      if let graph = context.viewGraph {
        resolvedContent.children = resolvedContent.children.map(graph.installWrapperNodes)
      }
    }
    let selectedIndices = rows.selectedIndices
    let selectedIndex = selectedIndices.min()

    let ownerNode =
      ViewNodeContext.current ?? context.viewGraph?.node(at: context.identity)
    markRowSelection(
      on: &resolvedContent.children, rows: rows, ownerNode: ownerNode, in: context)
    let activeRowIndex =
      keyboardRowIndex(among: rows, ownerNode: ownerNode)
      ?? selectedIndex ?? rows.firstSelectableIndex
    let scrollCurrency = makeScrollCurrency(
      rowCount: rows.count, selectedIndex: selectedIndex,
      showsHeaders: inputs.showsHeaders, ownerNode: ownerNode, in: context)
    let review = makeAccessibilityReview(
      decorating: &resolvedContent, scrollCurrency: scrollCurrency, ownerNode: ownerNode,
      in: context)

    // The bounded band an indexed table registers row routes for; the scroll
    // route publishes it so the run loop can re-resolve a stale band.
    var interactionBand: Range<Int>?
    if inputs.isEnabled {
      let interactions = TableInteractions(
        context: context,
        view: self,
        rows: rows.hosted(by: resolvedContent.indexedSource),
        policy: selectionPolicy,
        indexedSource: resolvedContent.indexedSource,
        scrollCurrency: scrollCurrency,
        ownerNode: ownerNode,
        selectedIndex: selectedIndex,
        activeRowIndex: activeRowIndex
      )
      interactionBand = interactions.register(
        with: HandlerDescriptorIntake(context: context, fallbackAuthoringScope: nil))
    }

    var payload = makePayload(
      for: resolvedContent,
      rows: rows,
      selectedIndices: selectedIndices,
      selectedRowIndex: selectionPolicy.isMultiple ? activeRowIndex : selectedIndex,
      inputs: inputs)
    payload.scrollAnchor = scrollCurrency?.storedAnchor
    var metadata = containerMetadata(
      for: resolvedContent, rows: rows, focusedRowIndex: payload.selectedRowIndex,
      columnCount: inputs.columns.count, interactionBand: interactionBand)
    review?.install(in: &metadata)

    var node = ResolvedNode(
      identity: context.identity,
      kind: .view(.table),
      children: resolvedContent.children,
      environmentSnapshot: context.environment,
      transactionSnapshot: context.transaction,
      semanticMetadata: metadata,
      drawPayload: .table(payload),
      indexedChildSource: resolvedContent.indexedSource
    )
    node.drawMetadata.clipsToBounds = true
    node.mergeRuntimeIssues(resolvedContent.runtimeIssues)
    return node.retainingHostedRowDecoration()
  }

  /// Stamps each eagerly resolved, tagged row with whether it is selected and
  /// the identity its row route is registered under.
  private func markRowSelection(
    on children: inout [ResolvedNode],
    rows: HostedCollectionRows<SelectionValue>,
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) {
    for index in children.indices {
      guard let tag = rows.tag(at: index) else { continue }
      children[index].semanticMetadata.hostedCollectionItem?.selection = .init(
        isSelected: selectionPolicy.contains(tag),
        actionIdentity: tableRowIdentity(
          for: context.identity, rowIndex: index, rowIdentity: rows.identity(at: index)),
        ownerNodeID: ownerNode?.viewNodeID)
    }
  }

  /// The row the keyboard cursor last rested on, when that value is still
  /// one of the table's rows. The cursor persists in the owner's state slot.
  private func keyboardRowIndex(
    among rows: HostedCollectionRows<SelectionValue>,
    ownerNode: SwiftTUICore.ViewNode?
  ) -> Int? {
    let keyboardValue: SelectionValue? = withPersistentDormantStateSlot {
      ownerNode?.stateSlot(
        ordinal: StateSlotOrdinals.tableKeyboardSelection,
        seed: nil as SelectionValue?
      ) ?? nil
    }
    return keyboardValue.flatMap(rows.index(of:))
  }

  /// The scroll currency of a non-empty table; an empty one has nothing to
  /// scroll.
  private func makeScrollCurrency(
    rowCount: Int,
    selectedIndex: Int?,
    showsHeaders: Bool,
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) -> CollectionScrollCurrency? {
    guard rowCount > 0 else { return nil }
    // A table body alternates row and separator positions, two per row,
    // and no chrome precedes row 0 *within the body* — the header and
    // footer rules are fixed lines outside the scrolling window. A hidden
    // separator keeps its position but takes no line, so an unmeasured
    // row is estimated at two lines yet can take one (STUI-1239).
    let bodyPositionCount = rowCount * 2 - 1
    let anchorRow = selectedIndex
    return CollectionScrollCurrency(
      identity: context.identity,
      geometry: CollectionScrollGeometry(rowCount: rowCount, rowSpan: 2),
      ownerNode: ownerNode,
      registry: context.liveScrollPositionRegistry,
      minimumRowLineSpan: 1,
      windowMetrics: { viewportLineCount, geometry in
        // Fixed chrome (header block + closing rule) sits outside the
        // scrolling body, and overflow indicators claim up to two more
        // lines. Under-counting here only makes `reveal` slightly eager,
        // which is the safe direction.
        let fixedLines = (showsHeaders ? 3 : 1) + 1 + 2
        let bodyCapacity = max(1, viewportLineCount - fixedLines)
        // The layout centres the selection among positions, then maps the
        // first position to its display line through the row geometry:
        // a row's first line, or the line after it for a separator.
        let selectedPosition = min(
          max(0, (anchorRow ?? 0) * 2), max(0, bodyPositionCount - 1))
        let firstPosition = min(
          max(0, selectedPosition - bodyCapacity / 2),
          max(0, bodyPositionCount - bodyCapacity)
        )
        let row = geometry.lineRange(forRow: firstPosition / 2)
        let line = firstPosition.isMultiple(of: 2) ? row.lowerBound : row.upperBound
        return (min(line, max(0, geometry.displayLineCount - bodyCapacity)), bodyCapacity)
      }
    )
  }

  /// Creates the assistive review navigator and marks the row it reviews.
  /// A table with no rows, or none to scroll, has no navigator.
  private func makeAccessibilityReview(
    decorating resolvedContent: inout ResolvedRows,
    scrollCurrency: CollectionScrollCurrency?,
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) -> CollectionAccessibilityNavigation? {
    let reviewSource =
      resolvedContent.indexedSource.map(CollectionAccessibilitySource.init(indexed:))
      ?? CollectionAccessibilitySource(identities: resolvedContent.children.map(\.identity))
    let review = CollectionAccessibilityNavigation(
      source: reviewSource, currency: scrollCurrency, owner: ownerNode, context: context)
    review?.decorateRows(
      children: &resolvedContent.children, indexedSource: &resolvedContent.indexedSource
    ) { childIndex, _ in
      childIndex
    }
    return review
  }

  private func makePayload(
    for resolvedContent: ResolvedRows,
    rows: HostedCollectionRows<SelectionValue>,
    selectedIndices: Set<Int>,
    selectedRowIndex: Int?,
    inputs: EnvironmentInputs
  ) -> TablePayload {
    let chrome = inputs.styleEnvironment.controlChrome(
      isEnabled: inputs.isEnabled,
      isFocused: inputs.showsFocus
    )
    let rowChrome = inputs.styleEnvironment.rowChrome(
      isEnabled: inputs.isEnabled,
      isFocused: inputs.showsFocus,
      isSelected: true
    )
    var payload = TablePayload(
      columns: inputs.columns,
      rows: resolvedContent.payloads,
      selectedRowIndex: selectedRowIndex,
      style: inputs.tableStyle,
      foregroundStyle: chrome.foregroundStyle,
      // Container focus decorates the border; membership decorates rows.
      // Tinting the whole body with focused control chrome makes an
      // unselected row indistinguishable from a selected row.
      backgroundStyle: inputs.styleEnvironment.controlChrome(
        isEnabled: inputs.isEnabled, isFocused: false
      ).backgroundStyle,
      borderStyle: chrome.borderStyle,
      selectedRowForegroundStyle: inputs.showsFocus ? rowChrome.foregroundStyle : nil,
      selectedRowBackgroundStyle: inputs.showsFocus ? rowChrome.backgroundStyle : nil,
      selectedRowMarkerStyle: inputs.showsFocus ? rowChrome.borderStyle : nil,
      showsHeaders: inputs.showsHeaders,
      showsSelectionMarker: selectionPolicy.isSelectable && inputs.showsFocus,
      showsIndicators: inputs.showsIndicators,
      opacity: chrome.opacity
    )
    if selectionPolicy.isMultiple || selectedIndices.count > 1 {
      payload.selectedRowIndices = selectedIndices
    }
    payload.isViewportBacked = resolvedContent.indexedSource != nil
    if resolvedContent.indexedSource != nil { payload.virtualRowCount = rows.count }
    return payload
  }

  /// The table container's metadata. `focusedRowIndex` is the row the payload
  /// highlights, which is where focus lands when it enters the table.
  private func containerMetadata(
    for resolvedContent: ResolvedRows,
    rows: HostedCollectionRows<SelectionValue>,
    focusedRowIndex: Int?,
    columnCount: Int,
    interactionBand: Range<Int>?
  ) -> SemanticMetadata {
    let isSelectable = selectionPolicy.isSelectable
    var metadata = focusableControlMetadata(
      // See the matching note in `List.containerMetadata`: a non-selectable
      // viewport-backed table needs container focus for its scroll keys.
      isFocusable: isSelectable
        ? nil
        : (resolvedContent.indexedSource == nil ? false : true),
      focusInteractions: isSelectable ? .edit : .automatic,
      scrollRole: .table,
      accessibilityRole: .table
    )
    var container = HostedCollectionContainerMetadata(kind: .table)
    container.hasSelection = isSelectable
    if let index = focusedRowIndex, rows.indices.contains(index) {
      container.focusTarget = CollectionFocusTarget(
        itemIdentity: rows.identity(at: index), rowIndex: index)
    }
    container.headerSorts = columns.map(\.sort)
    container.interactionRows = interactionBand
    metadata.hostedCollectionContainer = container
    metadata.accessibilityProperties = .init(
      rowCount: rows.count + 1,
      columnCount: columnCount + (isSelectable ? 1 : 0))
    return metadata
  }

  private func hostedTableRowNodes(
    _ rows: [ResolvedNode],
    columns: [TableColumnPayload],
    rows payloads: [TableRowPayload],
    joinGlyph: String
  ) -> [ResolvedNode] {
    let widths = measureTableColumnWidths(columns: columns, rows: payloads)
    let joinWidth = layoutText(
      for: columns.isEmpty ? "" : joinGlyph,
      width: nil
    ).size.width

    return rows.map { row in
      var row = row
      row.children = row.children.prefix(columns.count).enumerated().map { index, cell in
        // Retained rows already carry this parent's cell wrapper.
        // Rebuild its geometry around the authored cell, never around itself.
        let identity = row.identity.child(.indexed("HostedTableCell", index: index))
        let authoredCell =
          cell.identity == identity && cell.kind == .view(.hostedTableCell)
          ? cell.children.first ?? cell : cell
        let cell = singleLineHostedTableCell(authoredCell)
        let width = widths.indices.contains(index) ? widths[index] : 1
        let alignment =
          columns.indices.contains(index)
          ? hostedCellAlignment(columns[index].alignment)
          : Alignment.leading
        var hostedCell = ResolvedNode(
          identity: identity,
          kind: .view(.hostedTableCell),
          children: [cell],
          environmentSnapshot: cell.environmentSnapshot,
          transactionSnapshot: cell.transactionSnapshot,
          layoutBehavior: .frame(width: width, height: nil, alignment: alignment),
          semanticMetadata: .init(
            isFocusable: false,
            accessibilityRole: self.columns.indices.contains(index)
              && self.columns[index].isRowHeader ? .rowHeader : .cell)
        )
        hostedCell.semanticMetadata.accessibilityProperties = .init(
          rowIndex: row.semanticMetadata.accessibilityProperties?.rowIndex,
          columnIndex: index + 1 + (selectionPolicy.isSelectable ? 1 : 0))
        hostedCell.drawMetadata.clipsToBounds = true
        return hostedCell
      }
      row.layoutBehavior = .stack(
        axis: .horizontal,
        spacing: 2 + joinWidth,
        horizontalAlignment: .leading,
        verticalAlignment: .center
      )
      return row
    }
  }

  private func hostedCellAlignment(_ alignment: TableCellAlignment) -> Alignment {
    switch alignment {
    case .leading:
      return .leading
    case .center:
      return .center
    case .trailing:
      return .trailing
    }
  }

  /// Defaults hosted cells to single-line tail truncation WITHOUT clobbering
  /// authored or ambient values: a cell whose text stamped its own
  /// `lineLimit`/`truncationMode` keeps them, and taller cells span their row
  /// across multiple cells at draw time.
  private func singleLineHostedTableCell(_ source: ResolvedNode) -> ResolvedNode {
    mapResolvedCollectionTree(source) { node in
      node.layoutMetadata.lineLimit = node.layoutMetadata.lineLimit ?? 1
      node.layoutMetadata.textTruncationMode = node.layoutMetadata.textTruncationMode ?? .tail
    }
  }

  /// The rows in `nodes`, in order: each table row and each source of them.
  private func collectedRows(in nodes: [ResolvedNode]) -> [CollectedRows] {
    var rows: [CollectedRows] = []
    var work = Array(nodes.reversed())
    while let node = work.popLast() {
      if node.collectedRowSource != nil || node.semanticMetadata.accessibilityRole == .tableRow {
        rows.append(CollectedRows(node))
      } else {
        work.append(contentsOf: node.children.reversed())
      }
    }
    return rows
  }

  /// The rows of a table that realizes them on demand.
  private func windowedRows(
    from collected: CollectedRowSource,
    for context: ResolveContext,
    columns: [TableColumnPayload],
    tableStyle: ResolvedTableStyle
  ) -> ResolvedRows {
    var result = ResolvedRows()
    let rows = HostedCollectionRows(
      sources: collected.sources, joined: collected.joined, policy: selectionPolicy)
    result.indexedRows = rows
    result.resolvedRowCount = collected.resolvedRowCount

    let policy = selectionPolicy
    // Single selection is one binding read, not one for every realized row.
    // Multiple selection tests only the realized viewport.
    let selectedValue = policy.isMultiple ? nil : policy.selectedValues.first
    let selectionOwner =
      (ViewNodeContext.current ?? context.viewGraph?.node(at: context.identity))?.viewNodeID
    result.indexedSource = HostedCollectionIndexedChildSource(base: collected.joined) {
      rawNode, index in
      var node = rawNode
      mergeCellRowStyle(into: &node)
      let isEnabled = tableRowIsEnabled(node, columnCount: columns.count)
      node.semanticMetadata.accessibilityRole = .tableRow
      let properties = AccessibilityProperties(rowIndex: index + 2)
      node.semanticMetadata.accessibilityProperties =
        node.semanticMetadata.accessibilityProperties.map { properties.merging($0) } ?? properties
      let tag = rows.tag(at: index)
      if tag == nil, policy.isSelectable {
        // A windowed row resolves during layout, after the frame collected the
        // issues of its resolve pass.
        ImperativeRuntimeIssueQueue.record(
          unselectableRowIssue(
            hasTag: rows.hasOwnTag(at: index), identity: node.identity, source: "Table"))
      }
      let rowPayload = TableRowPayload(
        tag: tag,
        cells: tableRowCellPayloads(from: node),
        style: listItemTextStyle(from: node.drawMetadata),
        rowForegroundStyle: node.drawMetadata.listStyle?.rowForegroundStyle,
        rowBackgroundStyle: node.drawMetadata.listStyle?.rowBackgroundStyle,
        rowSeparators: .init(
          top: node.drawMetadata.listStyle?.rowSeparatorTopVisibility,
          bottom: node.drawMetadata.listStyle?.rowSeparatorBottomVisibility
        )
      )
      node = applyingHostedRowForegroundStyle(
        node.drawMetadata.listStyle?.rowForegroundStyle,
        to: node
      )
      node.semanticMetadata.hostedCollectionItem = .init(
        role: .tableRow(rowIndex: index),
        isSelectable: tag != nil && isEnabled
      )
      if !isEnabled {
        node.semanticMetadata.interactionAvailability = .disabled(reason: .authorRequested)
      }
      if let tag {
        node.semanticMetadata.hostedCollectionItem?.selection = .init(
          isSelected: policy.isMultiple
            ? policy.contains(tag) : policy.value(from: tag) == selectedValue,
          actionIdentity: tableRowIdentity(
            for: context.identity, rowIndex: index, rowIdentity: node.identity),
          ownerNodeID: selectionOwner)
      }
      node =
        hostedTableRowNodes(
          [node],
          columns: columns,
          rows: [rowPayload],
          joinGlyph: tableStyle.borderGlyphs.columnJoin
        )[0]
      return node
    }
    return result
  }

  /// A table row is disabled when the row itself is, or when every hosted
  /// cell is. A data-driven table's row closure supplies the cells, so
  /// `.disabled` on that content disables the row, while one disabled control
  /// beside enabled cells leaves the row selectable (the List rule for a
  /// disabled control inside an enabled row).
  private func tableRowIsEnabled(_ node: ResolvedNode, columnCount: Int) -> Bool {
    guard node.environmentSnapshot.style.isEnabled,
      node.semanticMetadata.interactionAvailability.isEnabled
    else { return false }
    let cells = node.children.prefix(columnCount)
    return cells.isEmpty || cells.contains { $0.environmentSnapshot.style.isEnabled }
  }

  private func mergeCellRowStyle(into node: inout ResolvedNode) {
    for child in node.children {
      if let style = child.drawMetadata.listStyle {
        node.drawMetadata.listStyle = node.drawMetadata.listStyle?.merging(style) ?? style
      }
    }
  }

  /// The rows of a table whose content resolved all of them.
  private func eagerRows(from content: [CollectedRows]) -> ResolvedRows {
    var result = ResolvedRows()
    for case .row(let row) in content {
      var node = row
      mergeCellRowStyle(into: &node)
      let isEnabled = tableRowIsEnabled(node, columnCount: columns.count)
      let rowIndex = result.payloads.count
      let properties = AccessibilityProperties(rowIndex: rowIndex + 2)
      node.semanticMetadata.accessibilityProperties =
        node.semanticMetadata.accessibilityProperties.map { properties.merging($0) } ?? properties
      let tags = node.semanticMetadata.selectionTags
      let compatibleTag = (tags + [node.elementTag].compactMap { $0 }).first {
        selectionPolicy.value(from: $0) != nil
      }
      result.payloads.append(
        .init(
          tag: compatibleTag,
          cells: tableRowCellPayloads(from: node),
          style: listItemTextStyle(from: node.drawMetadata),
          rowForegroundStyle: node.drawMetadata.listStyle?.rowForegroundStyle,
          rowBackgroundStyle: node.drawMetadata.listStyle?.rowBackgroundStyle,
          rowSeparators: .init(
            top: node.drawMetadata.listStyle?.rowSeparatorTopVisibility,
            bottom: node.drawMetadata.listStyle?.rowSeparatorBottomVisibility
          )
        )
      )
      node = applyingHostedRowForegroundStyle(
        node.drawMetadata.listStyle?.rowForegroundStyle,
        to: node
      )
      node.semanticMetadata.hostedCollectionItem = .init(
        role: .tableRow(rowIndex: rowIndex),
        isSelectable: compatibleTag != nil && isEnabled
      )
      if !isEnabled {
        node.semanticMetadata.interactionAvailability = .disabled(reason: .authorRequested)
      }
      result.children.append(node)
      result.resolvedRows.append(
        .init(
          tag: compatibleTag, identity: node.identity,
          isEnabled: node.semanticMetadata.interactionAvailability.isEnabled))

      guard selectionPolicy.isSelectable, compatibleTag == nil else { continue }
      let issue = unselectableRowIssue(
        hasTag: !tags.isEmpty, identity: node.identity, source: "Table")
      if !result.runtimeIssues.contains(issue) { result.runtimeIssues.append(issue) }
    }
    result.resolvedRowCount = result.resolvedRows.count
    return result
  }
}

extension TableColumnAlignment {
  fileprivate var resolvedTableCellAlignment: TableCellAlignment {
    if self == .center {
      return .center
    }
    if self == .trailing {
      return .trailing
    }
    return .leading
  }
}

extension TableColumn {
  fileprivate var resolvedTableColumnPayload: TableColumnPayload {
    .init(
      title: title,
      width: width,
      alignment: alignment.resolvedTableCellAlignment,
      titleAlignment: titleAlignment.resolvedTableCellAlignment
    )
  }
}
