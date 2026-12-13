@_spi(Testing) import SwiftTUICore

// `Section` — the header/content/footer grouping view — lives in
// `Section.swift`.

/// Presents selectable rows in a vertically scrollable list.
///
/// A list takes the width and the height that its parent proposes, and makes the
/// rows that are visible in that space. In a ``VStack`` it fills the height that
/// the other views leave. It has no size of its own: in a ``ScrollView``, or
/// under `fixedSize()`, it has no height until you give it one with
/// `frame(height:)`.
///
/// With single selection, a change of value highlights all rows that share
/// that value. When the arrow keys move between those rows without changing
/// the value, only the focused row is highlighted.
public struct List<SelectionValue: Hashable & Sendable, Content: View>: PrimitiveView,
  IterativeResolvableView
{
  private var selectionPolicy: CollectionSelectionPolicy<SelectionValue>
  private var onActivate: (@MainActor (SelectionValue) -> Void)?
  private var content: Content

  @_disfavoredOverload
  public init(
    selection: Binding<SelectionValue>,
    onActivate: (@MainActor (SelectionValue) -> Void)? = nil,
    @ViewBuilder content: () -> Content
  ) {
    selectionPolicy = .requiredSingle(selection)
    self.onActivate = onActivate
    self.content = content()
  }

  public init(
    selection: Binding<SelectionValue?>,
    onActivate: (@MainActor (SelectionValue) -> Void)? = nil,
    @ViewBuilder content: () -> Content
  ) {
    selectionPolicy = .optionalSingle(selection)
    self.onActivate = onActivate
    self.content = content()
  }

  public init(
    selection: Binding<Set<SelectionValue>>,
    onActivate: (@MainActor (SelectionValue) -> Void)? = nil,
    @ViewBuilder content: () -> Content
  ) {
    selectionPolicy = .multiple(selection)
    self.onActivate = onActivate
    self.content = content()
  }

  public init(
    @ViewBuilder content: () -> Content
  ) where SelectionValue == Never {
    selectionPolicy = .none
    onActivate = nil
    self.content = content()
  }

  package func makeResolveWork(
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    resolvedNode(in: context).map { [$0] }
  }
}

extension List {
  private struct ResolvedItems {
    var items: [ListItemPayload] = []
    /// The rows of a list that resolved each of them; `indexedRows` has them
    /// otherwise.
    var resolvedRows: [HostedCollectionRowSelection] = []
    var children: [ResolvedNode] = []
    var runtimeIssues: [RuntimeIssue] = []
    /// The rows of a windowed list as one source.
    var indexedSource: (any IndexedChildSource)?
    /// The headers, the footers and the breaks of a windowed list, which has
    /// none of them in `items` and `children`.
    var sectionItems: ListSectionItemNodes?
    var indexedRows: HostedCollectionRows<SelectionValue>?
  }

  /// Environment-derived inputs, read once before the rows resolve.
  private struct EnvironmentInputs {
    var styleEnvironment: StyleEnvironmentSnapshot
    var isFocused: Bool
    var isEnabled: Bool
    var showsFocusEffect: Bool
    var listStyle: ResolvedListStyle
    var showsIndicators: Bool
  }

  private func resolvedNode(
    in context: ResolveContext
  ) -> ResolveWork<ResolvedNode> {
    let inputs = environmentInputs(in: context)
    return resolvedContent(style: inputs.listStyle, in: context).map { completed in
      node(hosting: completed, inputs: inputs, in: context)
    }
  }

  private func environmentInputs(in context: ResolveContext) -> EnvironmentInputs {
    let styleEnvironment = context.environmentValues.styleEnvironmentSnapshot
    let isFocused = context.environmentValues.focusedIdentity == context.identity
    let isEnabled = context.environmentValues.isEnabled
    let showsFocusEffect = context.environmentValues.isFocusEffectEnabled
    let listStyle = context.environmentValues.listStyle.resolveStyle(
      for: ListStyleConfiguration(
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
      listStyle: listStyle,
      showsIndicators:
        context.environmentValues.scrollIndicatorVisibility.allowsVisibleIndicators
    )
  }

  /// Resolves the content, and the rows in it unless a `ForEach` or an outline
  /// stands for them: such a list realizes its rows on demand.
  private func resolvedContent(
    style: ResolvedListStyle, in context: ResolveContext
  ) -> ResolveWork<ResolvedItems> {
    let realizesRowsOnDemand = collectionContentRole(of: Content.self).hasRowSource
    var itemContext = context.child(component: .named("ListItems"))
      .settingEnvironment(\.isResolvingHostedCollectionContent, to: true)
    itemContext.collectsRowSources = realizesRowsOnDemand
    return resolveDeclaredChildrenWork(content, in: itemContext, kindName: .listContent)
      .map { nodes in
        let content = ListContent(of: nodes)
        return realizesRowsOnDemand
          ? windowedItems(
            from: content, resolvedAs: nodes, style: style, in: itemContext, for: context)
          : eagerItems(from: content)
      }
  }

  /// Builds the list node around its resolved rows: row selection and review
  /// state, the scroll currency, the input handlers, then the draw payload
  /// and container metadata.
  private func node(
    hosting completed: ResolvedItems,
    inputs: EnvironmentInputs,
    in context: ResolveContext
  ) -> ResolvedNode {
    var resolvedContent = completed
    let rows =
      completed.indexedRows
      ?? HostedCollectionRows(resolved: completed.resolvedRows, policy: selectionPolicy)
    let selectedIndices = rows.selectedIndices
    let selectedIndex = selectedIndices.min()
    // Likewise for focus: the focused identity already encodes its row index,
    // so parsing it beats minting an identity per row until one matches.
    let focusedRowIndex = context.environmentValues.focusedIdentity.flatMap { focused in
      listRowIndex(parsedFrom: focused, container: context.identity)
    }.flatMap { rowIndex in
      rows.indices.contains(rowIndex) ? rowIndex : nil
    }
    let isListOrRowFocused = inputs.isFocused || focusedRowIndex != nil
    let activeRowIndex = focusedRowIndex ?? selectedIndex

    let ownerNode =
      ViewNodeContext.current ?? context.viewGraph?.node(at: context.identity)
    markRowSelection(
      on: &resolvedContent.children, rows: rows, ownerNode: ownerNode, in: context)
    let scrollCurrency = makeScrollCurrency(
      rowCount: rows.count, sectionItems: resolvedContent.sectionItems?.payloads,
      activeRowIndex: activeRowIndex, inputs: inputs, ownerNode: ownerNode, in: context)
    let review = makeAccessibilityReview(
      decorating: &resolvedContent, scrollCurrency: scrollCurrency, ownerNode: ownerNode,
      in: context)

    var interactionBand: Range<Int>?
    if inputs.isEnabled {
      let interactions = ListInteractions(
        context: context,
        view: self,
        rows: rows.hosted(by: resolvedContent.indexedSource),
        policy: selectionPolicy,
        onActivate: onActivate,
        ownerNode: ownerNode,
        indexedSource: resolvedContent.indexedSource,
        scrollCurrency: scrollCurrency,
        activeRowIndex: activeRowIndex
      )
      interactionBand = interactions.register(
        with: HandlerDescriptorIntake(context: context, fallbackAuthoringScope: nil))
    }

    // A move within one shared value changes the highlight alone. Keep
    // selection membership intact for bindings and accessibility.
    var highlighted = selectedIndices
    if !selectionPolicy.isMultiple, selectedIndices.count > 1,
      let focusedRowIndex, selectedIndices.contains(focusedRowIndex),
      let value = withTransientDormantStateSlot({
        ownerNode?.stateSlot(
          ordinal: StateSlotOrdinals.listFocusedSelection,
          seed: nil as SelectionValue?)
      }), value == selectionPolicy.selectedValues.first
    {
      highlighted = [focusedRowIndex]
    }
    var payload = makePayload(
      for: resolvedContent, rows: rows, selectedIndices: highlighted,
      activeRowIndex: activeRowIndex,
      showsRowFocus: isListOrRowFocused && inputs.showsFocusEffect, inputs: inputs)
    payload.scrollAnchor = scrollCurrency?.storedAnchor
    var metadata = containerMetadata(
      for: resolvedContent, rowCount: rows.count, interactionBand: interactionBand)
    review?.install(in: &metadata)

    var node = ResolvedNode(
      identity: context.identity,
      kind: .view(.list),
      children: resolvedContent.children,
      environmentSnapshot: context.environment,
      transactionSnapshot: context.transaction,
      semanticMetadata: metadata,
      drawPayload: .list(payload),
      indexedChildSource: itemSource(of: resolvedContent, in: context)
    )
    node.drawMetadata.clipsToBounds = true
    node.mergeRuntimeIssues(resolvedContent.runtimeIssues)
    return node.retainingHostedRowDecoration()
  }

  /// What layout realizes of a windowed list: its rows, and the section items
  /// between them.
  private func itemSource(
    of resolvedContent: ResolvedItems, in context: ResolveContext
  ) -> (any IndexedChildSource)? {
    guard let rows = resolvedContent.indexedSource,
      let sectionItems = resolvedContent.sectionItems
    else { return resolvedContent.indexedSource }
    return ListItemSource(
      rows: rows, sectionItems: sectionItems,
      identityRoot: context.identity.child(.named("ListItems")))
  }

  /// Stamps each eagerly resolved, tagged row with whether it is selected and
  /// the identity its row action is registered under.
  private func markRowSelection(
    on children: inout [ResolvedNode],
    rows: HostedCollectionRows<SelectionValue>,
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) {
    for index in children.indices {
      guard
        case .listRow(let rowIndex) = children[index].semanticMetadata
          .hostedCollectionItem?.role,
        let tag = rows.tag(at: rowIndex)
      else { continue }
      children[index].semanticMetadata.hostedCollectionItem?.selection = .init(
        isSelected: selectionPolicy.contains(tag),
        actionIdentity: listRowIdentity(
          for: context.identity, rowIndex: rowIndex, rowIdentity: rows.identity(at: rowIndex)),
        ownerNodeID: ownerNode?.viewNodeID)
    }
  }

  /// The scroll currency of a non-empty list; an empty one has nothing to
  /// scroll.
  private func makeScrollCurrency(
    rowCount: Int,
    sectionItems: ListSectionItems?,
    activeRowIndex: Int?,
    inputs: EnvironmentInputs,
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) -> CollectionScrollCurrency? {
    guard rowCount > 0 else { return nil }
    let listStyle = inputs.listStyle
    let showsIndicatorLines = inputs.showsIndicators
    return CollectionScrollCurrency(
      identity: context.identity,
      geometry: CollectionScrollGeometry(
        rowCount: rowCount,
        rowSpan: listStyle.listRowDisplaySpan,
        hiddenSeparators: sectionItems?.itemsWithoutSeparator ?? [],
        places: sectionItems?.places
      ),
      ownerNode: ownerNode,
      registry: context.liveScrollPositionRegistry,
      // No separator follows the last row of a section.
      minimumRowLineSpan: sectionItems == nil ? nil : 1,
      windowMetrics: { viewportLineCount, geometry in
        if sectionItems != nil {
          let window = listStyle.sectionedListWindow(
            in: geometry, anchor: nil, selectedRowIndex: activeRowIndex,
            showsIndicators: showsIndicatorLines, viewportLineCount: viewportLineCount)
          return (window.offset, window.visibleLineCount)
        }
        let window = listStyle.viewportBackedListWindow(
          itemCount: rowCount,
          selectedRowIndex: activeRowIndex,
          anchorRowIndex: nil,
          showsIndicators: showsIndicatorLines,
          viewportLineCount: viewportLineCount
        )
        return (window.offset, window.visibleLineCount)
      }
    )
  }

  /// Creates the assistive review navigator and marks the row it reviews.
  /// A list with no rows, or none to scroll, has no navigator.
  private func makeAccessibilityReview(
    decorating resolvedContent: inout ResolvedItems,
    scrollCurrency: CollectionScrollCurrency?,
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) -> CollectionAccessibilityNavigation? {
    let reviewSource =
      resolvedContent.indexedSource.map(CollectionAccessibilitySource.init(indexed:))
      ?? CollectionAccessibilitySource(identities: resolvedContent.resolvedRows.map(\.identity))
    let review = CollectionAccessibilityNavigation(
      source: reviewSource, currency: scrollCurrency, owner: ownerNode, context: context)
    review?.decorateRows(
      children: &resolvedContent.children, indexedSource: &resolvedContent.indexedSource
    ) { _, child in
      if case .listRow(let rowIndex) = child.semanticMetadata.hostedCollectionItem?.role {
        return rowIndex
      }
      return nil
    }
    return review
  }

  private func makePayload(
    for resolvedContent: ResolvedItems,
    rows: HostedCollectionRows<SelectionValue>,
    selectedIndices: Set<Int>,
    activeRowIndex: Int?,
    showsRowFocus: Bool,
    inputs: EnvironmentInputs
  ) -> ListPayload {
    // Focus is signalled at the row layer (caret + selected-row chrome);
    // the list container itself stays neutral so the row signal stays visible.
    let chrome = inputs.styleEnvironment.controlChrome(
      isEnabled: inputs.isEnabled,
      isFocused: false
    )
    let rowChrome = inputs.styleEnvironment.rowChrome(
      isEnabled: inputs.isEnabled,
      isFocused: showsRowFocus,
      isSelected: true
    )
    var payload = ListPayload(
      items: resolvedContent.items,
      selectedRowIndex: activeRowIndex,
      style: inputs.listStyle,
      foregroundStyle: chrome.foregroundStyle,
      backgroundStyle: chrome.backgroundStyle,
      borderStyle: chrome.borderStyle,
      selectedRowForegroundStyle: showsRowFocus ? rowChrome.foregroundStyle : nil,
      selectedRowBackgroundStyle: showsRowFocus ? rowChrome.backgroundStyle : nil,
      selectedRowMarkerStyle: showsRowFocus ? rowChrome.borderStyle : nil,
      // The gutter is structural: reserve it for any non-empty list whose
      // focus effects are enabled, regardless of whether focus is currently
      // inside the list. Toggling the gutter on focus arrival would shift
      // every row's content sideways at the moment of highlighting.
      showsSelectionMarker: inputs.showsFocusEffect && rows.count > 0,
      showsIndicators: inputs.showsIndicators,
      opacity: chrome.opacity
    )
    if selectionPolicy.isMultiple || selectedIndices.count > 1 {
      payload.selectedRowIndices = selectedIndices
    }
    payload.isViewportBacked = resolvedContent.indexedSource != nil
    if resolvedContent.indexedSource != nil {
      // The rows are committed child nodes; the payload's copies were N
      // identical empty stubs carrying only their count (register item D18).
      // Carry the count instead of the array.
      payload.virtualRowCount = rows.count
      payload.sectionItems = resolvedContent.sectionItems?.payloads
    }
    return payload
  }

  private func containerMetadata(
    for resolvedContent: ResolvedItems,
    rowCount: Int,
    interactionBand: Range<Int>?
  ) -> SemanticMetadata {
    var metadata = focusableControlMetadata(
      // A selectable list signals focus at the row layer, so the container
      // stays neutral. A non-selectable *viewport-backed* list has no row
      // focus at all, so the container itself must be focusable or its
      // PageUp/PageDown/Home/End handlers are unreachable — the same bargain
      // `ScrollView` makes. A list that resolved all of its rows has a static
      // content, and is no focus target.
      isFocusable: rowCount == 0
        ? nil
        : (selectionPolicy.isSelectable || resolvedContent.indexedSource == nil ? false : true),
      focusInteractions: .edit,
      scrollRole: .list,
      accessibilityRole: .list
    )
    metadata.hostedCollectionContainer = .init(kind: .list)
    metadata.hostedCollectionContainer?.interactionRows = interactionBand
    return metadata
  }

  /// The rows of a list that realizes them on demand. Committed children carry
  /// the content and the payload carries only the count.
  private func windowedItems(
    from content: ListContent,
    resolvedAs nodes: [ResolvedNode],
    style: ResolvedListStyle,
    in itemContext: ResolveContext,
    for context: ResolveContext
  ) -> ResolvedItems {
    var result = ResolvedItems()
    result.sectionItems = content.sectionItems(for: style)
    let sections = content.rowSections
    let collected = collectedRowSource(of: content.rows, resolvedAs: nodes, in: itemContext)
    let rows = HostedCollectionRows(
      sources: collected.sources, joined: collected.joined, policy: selectionPolicy)
    result.indexedRows = rows

    let policy = selectionPolicy
    // Single selection is one binding read, not one for every realized row.
    // Multiple selection tests only the realized viewport.
    let selectedValue = policy.isMultiple ? nil : policy.selectedValues.first
    let selectionOwner =
      (ViewNodeContext.current ?? context.viewGraph?.node(at: context.identity))?.viewNodeID
    result.indexedSource = HostedCollectionIndexedChildSource(base: collected.joined) {
      rawNode, index in
      var node = rawNode
      let row = resolvedHostedListRow(from: node)
      let tag = rows.tag(at: index)
      if tag == nil, policy.isSelectable {
        // A windowed row resolves during layout, after the frame collected the
        // issues of its resolve pass.
        RuntimeIssueMailbox.record(
          unselectableRowIssue(
            of: row, hasOwnTag: rows.hasOwnTag(at: index), identity: node.identity))
      }
      node = applyingHostedRowForegroundStyle(
        row.drawMetadata.listStyle?.rowForegroundStyle,
        to: node
      )
      node.semanticMetadata.hostedCollectionItem = .init(
        role: .listRow(rowIndex: index),
        isSelectable: tag != nil && row.isEnabled
      )
      node.semanticMetadata.hostedCollectionItem?.section = sections[index]
      if !row.isEnabled {
        node.semanticMetadata.interactionAvailability = .disabled(reason: .authorRequested)
      }
      if let tag {
        node.semanticMetadata.hostedCollectionItem?.selection = .init(
          isSelected: policy.isMultiple
            ? policy.contains(tag) : policy.value(from: tag) == selectedValue,
          actionIdentity: listRowIdentity(
            for: context.identity, rowIndex: index, rowIdentity: node.identity),
          ownerNodeID: selectionOwner)
      }
      return node
    }
    return result
  }

  /// The rows of a list whose content resolved all of them, and the headers,
  /// the footers and the breaks of its sections.
  private func eagerItems(from content: ListContent) -> ResolvedItems {
    var result = ResolvedItems()
    for ((item, _), section) in zip(content.items, content.sectionPlaces) {
      switch item {
      case .chrome(let payload, let node):
        result.items.append(payload)
        result.children.append(node)
      case .rows(.row(let node)):
        appendRow(node, in: section, to: &result)
      case .rows(.source):
        assertionFailure("A list that resolves its rows has no source of them.")
      }
    }
    return result
  }

  private func appendRow(
    _ row: ResolvedNode,
    in section: HostedCollectionSection?,
    to result: inout ResolvedItems
  ) {
    let hosted = resolvedHostedListRow(from: row)
    let tags = tagsOfRealizedRow(row)
    let compatibleTag = (tags + [row.elementTag].compactMap { $0 }).first {
      selectionPolicy.value(from: $0) != nil
    }
    var item = HostedCollectionItemMetadata(
      role: .listRow(rowIndex: result.resolvedRows.count),
      isSelectable: compatibleTag != nil && hosted.isEnabled)
    item.section = section
    result.items.append(listItemPayload(from: hosted))
    result.resolvedRows.append(
      .init(tag: compatibleTag, identity: row.identity, isEnabled: hosted.isEnabled))
    var node = applyingHostedRowForegroundStyle(
      hosted.drawMetadata.listStyle?.rowForegroundStyle, to: row)
    node.semanticMetadata.hostedCollectionItem = item
    if !hosted.isEnabled {
      node.semanticMetadata.interactionAvailability = .disabled(reason: .authorRequested)
    }
    result.children.append(node)

    guard selectionPolicy.isSelectable, compatibleTag == nil else { return }
    let issue = unselectableRowIssue(of: hosted, hasOwnTag: !tags.isEmpty, identity: node.identity)
    if !result.runtimeIssues.contains(issue) { result.runtimeIssues.append(issue) }
  }

  /// The issue for a row that the selection cannot name. A tag on a view inside
  /// a container is not the row's, and several of them say that the author
  /// expects more than one value from the row.
  private func unselectableRowIssue(
    of row: ResolvedListRow, hasOwnTag: Bool, identity: Identity
  ) -> RuntimeIssue {
    guard !hasOwnTag, row.tagCount > 1 else {
      return SwiftTUIViews.unselectableRowIssue(
        hasTag: hasOwnTag, identity: identity, source: "List")
    }
    return RuntimeIssue(
      severity: .error,
      code: .Collection.ambiguousSelectionTag, origin: .app,
      message:
        "Selectable List row has \(row.tagCount) selection tags; the row remains visible but is not selectable.",
      identity: identity
    )
  }
}

extension ResolvedNode {
  /// Eager row roles and selection belong to the collection that assembled them.
  func retainingHostedRowDecoration() -> Self {
    guard !children.isEmpty else { return self }
    let rows = children.map { ($0.identity, $0.semanticMetadata.hostedCollectionItem) }
    return decoratingChildren { fresh in
      guard rows.count == fresh.count else { return }
      for index in fresh.indices {
        let (identity, item) = rows[index]
        if fresh[index].identity == identity, let item {
          fresh[index].semanticMetadata.hostedCollectionItem = item
        }
      }
    }
  }
}
