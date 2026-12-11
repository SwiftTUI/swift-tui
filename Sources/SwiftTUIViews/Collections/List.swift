@_spi(Testing) import SwiftTUICore

// `Section` — the header/content/footer grouping view — lives in
// `Section.swift`.

/// Presents selectable rows in a vertically scrollable list.
public struct List<SelectionValue: Hashable & Sendable, Content: View>: PrimitiveView,
  IterativeResolvableView
{
  private var selectionPolicy: CollectionSelectionPolicy<SelectionValue>
  private var onActivate: (@MainActor (SelectionValue) -> Void)?
  private var content: Content
  package var usesIndexedDataSource = false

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
  private typealias RowSelection = HostedCollectionRowSelection

  private struct ResolvedItems {
    var items: [ListItemPayload] = []
    var rows: [RowSelection] = []
    var children: [ResolvedNode] = []
    var runtimeIssues: [RuntimeIssue] = []
    var indexedSource: (any IndexedChildSource)?
  }

  /// Environment-derived inputs, read once before the rows resolve.
  private struct EnvironmentInputs {
    var styleEnvironment: StyleEnvironmentSnapshot
    var isFocused: Bool
    var isEnabled: Bool
    var showsFocusEffect: Bool
    var listStyle: ListStylePresentation
    var showsIndicators: Bool
  }

  private func resolvedNode(
    in context: ResolveContext
  ) -> ResolveWork<ResolvedNode> {
    let inputs = environmentInputs(in: context)
    return resolvedContent(in: context).map { completed in
      node(hosting: completed, inputs: inputs, in: context)
    }
  }

  private func environmentInputs(in context: ResolveContext) -> EnvironmentInputs {
    let styleEnvironment = context.environmentValues.styleEnvironmentSnapshot
    let isFocused = context.environmentValues.focusedIdentity == context.identity
    let isEnabled = context.environmentValues.isEnabled
    let showsFocusEffect = context.environmentValues.isFocusEffectEnabled
    let listStyle = context.environmentValues.listStyle.presentation(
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

  /// Resolves the rows: windowed through an indexed source when the content
  /// offers one, eagerly otherwise.
  private func resolvedContent(
    in context: ResolveContext
  ) -> ResolveWork<ResolvedItems> {
    let itemContext = context.child(component: .named("ListItems"))
    if usesIndexedDataSource || content is any IndexedOutlineSourceView,
      let source = makeIndexedChildSource(
        from: content,
        in: itemContext.settingEnvironment(\.isResolvingHostedCollectionContent, to: true)
      )
    {
      return .value(resolvedIndexedItems(from: source, in: context))
    }
    return resolvedItems(in: itemContext).map { completed in
      var resolvedContent = completed
      // D22: `usesIndexedDataSource` is set only by the direct-data
      // initializers, so `List { ForEach(data) }` silently takes the eager
      // path even though the recognition machinery would have succeeded on it.
      // Flipping that spelling to windowed is its own characterization
      // program; making the fork visible is not.
      if let issue = eagerCollectionRuntimeIssue(
        rowCount: resolvedContent.rows.count,
        identity: context.identity,
        source: "List"
      ) {
        resolvedContent.runtimeIssues.append(issue)
      }
      return resolvedContent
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
    let rows = resolvedContent.rows
    let selectedIndex = selectionPolicy.selectedIndex(
      among: rows, indexedSource: resolvedContent.indexedSource)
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
      ViewNodeContext.current ?? context.viewGraph?.nodeForIdentity(context.identity)
    markRowSelection(
      on: &resolvedContent.children, rows: rows, ownerNode: ownerNode, in: context)
    let scrollCurrency = makeScrollCurrency(
      rowCount: rows.count, activeRowIndex: activeRowIndex, inputs: inputs,
      ownerNode: ownerNode, in: context)
    let review = makeAccessibilityReview(
      decorating: &resolvedContent, scrollCurrency: scrollCurrency, ownerNode: ownerNode,
      in: context)

    var interactionBand: Range<Int>?
    if inputs.isEnabled {
      let interactions = ListInteractions(
        context: context,
        view: self,
        rows: rows,
        policy: selectionPolicy,
        onActivate: onActivate,
        indexedSource: resolvedContent.indexedSource,
        scrollCurrency: scrollCurrency,
        activeRowIndex: activeRowIndex
      )
      interactionBand = interactions.register(
        with: HandlerDescriptorIntake(context: context, fallbackAuthoringScope: nil))
    }

    var payload = makePayload(
      for: resolvedContent, activeRowIndex: activeRowIndex,
      showsRowFocus: isListOrRowFocused && inputs.showsFocusEffect, inputs: inputs)
    payload.scrollAnchor = scrollCurrency?.storedAnchor
    var metadata = containerMetadata(
      for: resolvedContent, interactionBand: interactionBand)
    review?.install(in: &metadata)

    var node = ResolvedNode(
      identity: context.identity,
      kind: .view(.list),
      children: resolvedContent.children,
      environmentSnapshot: context.environment,
      transactionSnapshot: context.transaction,
      semanticMetadata: metadata,
      drawPayload: .list(payload),
      indexedChildSource: resolvedContent.indexedSource
    )
    node.drawMetadata.clipsToBounds = true
    node.mergeRuntimeIssues(resolvedContent.runtimeIssues)
    return node.retainingHostedRowDecoration()
  }

  /// Stamps each eagerly resolved, tagged row with whether it is selected and
  /// the identity its row action is registered under.
  private func markRowSelection(
    on children: inout [ResolvedNode],
    rows: [RowSelection],
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) {
    for index in children.indices {
      guard
        case .listRow(let rowIndex) = children[index].semanticMetadata
          .hostedCollectionItem?.role,
        let tag = rows[rowIndex].tag
      else { continue }
      children[index].semanticMetadata.hostedCollectionItem?.selection = .init(
        isSelected: selectionPolicy.contains(tag),
        actionIdentity: listRowIdentity(
          for: context.identity, rowIndex: rowIndex, rowIdentity: rows[rowIndex].identity),
        ownerNodeID: ownerNode?.viewNodeID)
    }
  }

  /// The scroll currency of a non-empty list; an empty one has nothing to
  /// scroll.
  private func makeScrollCurrency(
    rowCount: Int,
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
        rowSpan: listStyle.listRowDisplaySpan
      ),
      ownerNode: ownerNode,
      registry: context.liveScrollPositionRegistry,
      windowMetrics: { viewportLineCount, _ in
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
      ?? CollectionAccessibilitySource(identities: resolvedContent.rows.map(\.identity))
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
    activeRowIndex: Int?,
    showsRowFocus: Bool,
    inputs: EnvironmentInputs
  ) -> ListPayload {
    let rows = resolvedContent.rows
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
      showsSelectionMarker: inputs.showsFocusEffect && !rows.isEmpty,
      showsIndicators: inputs.showsIndicators,
      opacity: chrome.opacity
    )
    if selectionPolicy.isMultiple {
      payload.selectedRowIndices = selectionPolicy.selectedIndices(
        among: rows, indexedSource: resolvedContent.indexedSource)
    }
    payload.isViewportBacked = resolvedContent.indexedSource != nil
    if resolvedContent.indexedSource != nil {
      // The rows are committed child nodes; the payload's copies were N
      // identical empty stubs carrying only their count (register item D18).
      // Carry the count instead of the array.
      payload.virtualRowCount = rows.count
    }
    return payload
  }

  private func containerMetadata(
    for resolvedContent: ResolvedItems,
    interactionBand: Range<Int>?
  ) -> SemanticMetadata {
    var metadata = focusableControlMetadata(
      // A selectable list signals focus at the row layer, so the container
      // stays neutral. A non-selectable *viewport-backed* list has no row
      // focus at all, so the container itself must be focusable or its
      // PageUp/PageDown/Home/End handlers are unreachable — the same bargain
      // `ScrollView` makes. Builder-spelled (eager) lists keep today's
      // behaviour; they take the unwindowed path anyway.
      isFocusable: resolvedContent.rows.isEmpty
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

  private func resolvedItems(
    in context: ResolveContext
  ) -> ResolveWork<ResolvedItems> {
    return resolveDeclaredChildrenWork(
      content,
      in: context.settingEnvironment(\.isResolvingHostedCollectionContent, to: true),
      kindName: .listContent
    )
    .map { nodes in
      var result = ResolvedItems()
      var hasEmittedSection = false
      var previousSectionBottomVisibility: Visibility?
      collectTopLevelItems(
        from: nodes,
        into: &result,
        hasEmittedSection: &hasEmittedSection,
        previousSectionBottomVisibility: &previousSectionBottomVisibility
      )
      return result
    }
  }

  private func resolvedIndexedItems(
    from source: any IndexedChildSource,
    in context: ResolveContext
  ) -> ResolvedItems {
    var result = ResolvedItems()
    // Row selection metadata shares the source's retained identity artifacts;
    // committed children carry the content and the payload carries only count.
    result.rows = selectionPolicy.rowSelections(in: source).rows

    let policy = selectionPolicy
    // Single selection is one indexed lookup, not a binding read for every
    // realized row. Multiple selection tests only the realized viewport.
    let selectedIndex = policy.isMultiple ? nil : policy.selectedIndex(in: source)
    let selectionOwner =
      (ViewNodeContext.current ?? context.viewGraph?.nodeForIdentity(context.identity))?.viewNodeID
    result.indexedSource = HostedCollectionIndexedChildSource(base: source) { rawNode, index in
      var node = rawNode
      let row = resolvedHostedListRow(from: node)
      let compatibleTag = row.tag.flatMap { tag in
        policy.isSelectable && policy.value(from: tag) != nil ? tag : nil
      }
      node = applyingHostedRowForegroundStyle(
        row.drawMetadata.listStyle?.rowForegroundStyle,
        to: node
      )
      node.semanticMetadata.hostedCollectionItem = .init(
        role: .listRow(rowIndex: index),
        isSelectable: compatibleTag != nil && row.isEnabled
      )
      if !row.isEnabled {
        node.semanticMetadata.interactionAvailability = .disabled(reason: .authorRequested)
      }
      if let compatibleTag {
        node.semanticMetadata.hostedCollectionItem?.selection = .init(
          isSelected: policy.isMultiple ? policy.contains(compatibleTag) : selectedIndex == index,
          actionIdentity: listRowIdentity(
            for: context.identity, rowIndex: index, rowIdentity: node.identity),
          ownerNodeID: selectionOwner)
      }
      return node
    }
    return result
  }

  private func collectTopLevelItems(
    from nodes: [ResolvedNode],
    into result: inout ResolvedItems,
    hasEmittedSection: inout Bool,
    previousSectionBottomVisibility: inout Visibility?
  ) {
    for var node in nodes {
      if node.semanticMetadata.sectionRole == .section {
        if hasEmittedSection, !result.items.isEmpty {
          result.items.append(
            .init(
              kind: .sectionBreak,
              text: "",
              sectionSeparators: .init(
                top: node.drawMetadata.listStyle?.sectionSeparatorTopVisibility,
                bottom: previousSectionBottomVisibility
              )
            )
          )
          var breakMetadata = SemanticMetadata(isFocusable: false)
          breakMetadata.hostedCollectionItem = .init(role: .listSectionBreak)
          result.children.append(
            ResolvedNode(
              identity: node.identity.child(.named("ListSectionBreak")),
              kind: .view(.listSectionBreak),
              environmentSnapshot: node.environmentSnapshot,
              transactionSnapshot: node.transactionSnapshot,
              semanticMetadata: breakMetadata,
              intrinsicSize: .init(width: 1, height: 1)
            )
          )
        }
        collectSection(node, into: &result)
        previousSectionBottomVisibility =
          node.drawMetadata.listStyle?.sectionSeparatorBottomVisibility
        hasEmittedSection = true
      } else if containsHostedCollectionRowBoundary(node) {
        collectItems(from: [node], into: &result)
      } else {
        appendRow(node: &node, to: &result)
      }
    }
  }

  private func collectSection(
    _ node: ResolvedNode,
    into result: inout ResolvedItems
  ) {
    let start = result.children.count
    for var child in node.children {
      switch child.semanticMetadata.sectionRole {
      case .header:
        let label = resolvedNodeLabelText(from: child)
        if !label.isEmpty {
          result.items.append(
            sectionChromeItem(kind: .header, text: label, node: child)
          )
          child.semanticMetadata.hostedCollectionItem = .init(role: .listHeader)
          result.children.append(child)
        }
      case .footer:
        let label = resolvedNodeLabelText(from: child)
        if !label.isEmpty {
          result.items.append(
            sectionChromeItem(kind: .footer, text: label, node: child)
          )
          child.semanticMetadata.hostedCollectionItem = .init(role: .listFooter)
          result.children.append(child)
        }
      default:
        for var row in child.children {
          if row.semanticMetadata.sectionRole == .section {
            collectSection(row, into: &result)
          } else if containsHostedCollectionRowBoundary(row) {
            collectItems(from: [row], into: &result)
          } else {
            appendRow(node: &row, to: &result)
          }
        }
      }
    }
    let sectionChildren = result.children[start...]
    let header = node.children.first {
      $0.semanticMetadata.sectionRole == .header && !resolvedNodeLabelText(from: $0).isEmpty
    }
    let count = sectionChildren.filter {
      if case .listRow = $0.semanticMetadata.hostedCollectionItem?.role {
        return $0.semanticMetadata.hostedCollectionItem?.section == nil
      }
      return false
    }.count
    var position = 0
    for index in start..<result.children.count {
      if case .listRow = result.children[index].semanticMetadata.hostedCollectionItem?.role,
        result.children[index].semanticMetadata.hostedCollectionItem?.section == nil
      {
        position += 1
        result.children[index].semanticMetadata.hostedCollectionItem?.section = .init(
          title: header.map { resolvedNodeLabelText(from: $0) }, position: position, count: count)
      }
    }
  }

  /// Carries section text attributes into the payload fallback. Hosted headers
  /// and footers retain their child views and use their measured heights.
  private func sectionChromeItem(
    kind: ListItemPayload.Kind,
    text: String,
    node: ResolvedNode
  ) -> ListItemPayload {
    let textAttributes = flattenedTextLayoutAttributes(from: node)
    return .init(
      kind: kind,
      text: text,
      style: listItemTextStyle(from: node.drawMetadata),
      lineLimit: textAttributes.lineLimit,
      truncationMode: textAttributes.truncationMode
    )
  }

  private func collectItems(
    from nodes: [ResolvedNode],
    into result: inout ResolvedItems
  ) {
    var work = Array(nodes.reversed())
    while var node = work.popLast() {
      if node.semanticMetadata.sectionRole == .section {
        collectSection(node, into: &result)
        continue
      }
      if node.semanticMetadata.isHostedCollectionRowBoundary {
        appendRow(node: &node, to: &result)
        continue
      }
      if containsHostedCollectionRowBoundary(node) {
        work.append(contentsOf: node.children.reversed())
        continue
      }
      let row = resolvedHostedListRow(from: node)
      if row.tagCount > 0 || node.children.isEmpty {
        appendRow(node: &node, row: row, to: &result)
      } else {
        work.append(contentsOf: node.children.reversed())
      }
    }
  }

  private func containsHostedCollectionRowBoundary(_ node: ResolvedNode) -> Bool {
    var work = [node]
    while let current = work.popLast() {
      if current.semanticMetadata.isHostedCollectionRowBoundary { return true }
      work.append(contentsOf: current.children)
    }
    return false
  }

  private func appendRow(
    node: inout ResolvedNode,
    to result: inout ResolvedItems
  ) {
    appendRow(node: &node, row: resolvedHostedListRow(from: node), to: &result)
  }

  private func appendRow(
    node: inout ResolvedNode,
    row: ResolvedListRow,
    to result: inout ResolvedItems
  ) {
    let rowIndex = result.rows.count
    let compatibleTag = row.tag.flatMap { tag in
      selectionPolicy.value(from: tag) == nil ? nil : tag
    }
    result.items.append(listItemPayload(from: row))
    result.rows.append(.init(tag: compatibleTag, identity: node.identity, isEnabled: row.isEnabled))
    node = applyingHostedRowForegroundStyle(
      row.drawMetadata.listStyle?.rowForegroundStyle,
      to: node
    )
    node.semanticMetadata.hostedCollectionItem = .init(
      role: .listRow(rowIndex: rowIndex),
      isSelectable: compatibleTag != nil && row.isEnabled
    )
    if !row.isEnabled {
      node.semanticMetadata.interactionAvailability = .disabled(reason: .authorRequested)
    }
    result.children.append(node)

    let issue: RuntimeIssue?
    if !selectionPolicy.isSelectable {
      issue = nil
    } else if row.tagCount == 0 {
      issue = RuntimeIssue(
        severity: .warning,
        code: .Collection.missingSelectionTag,
        message:
          "Selectable List row has no selection tag; the row remains visible but is not selectable.",
        identity: node.identity,
        source: "List"
      )
    } else if row.tagCount > 1 {
      issue = RuntimeIssue(
        severity: .error,
        code: .Collection.ambiguousSelectionTag,
        message:
          "Selectable List row has \(row.tagCount) selection tags; the row remains visible but is not selectable.",
        identity: node.identity,
        source: "List"
      )
    } else if compatibleTag == nil {
      issue = RuntimeIssue(
        severity: .warning,
        code: .Collection.incompatibleSelectionTag,
        message:
          "Selectable List row has a tag incompatible with the selection value type; the row remains visible but is not selectable.",
        identity: node.identity,
        source: "List"
      )
    } else {
      issue = nil
    }
    if let issue, !result.runtimeIssues.contains(issue) {
      result.runtimeIssues.append(issue)
    }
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
