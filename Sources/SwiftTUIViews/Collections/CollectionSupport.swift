@_spi(Testing) import SwiftTUICore

private enum HostedCollectionContentKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  package var isResolvingHostedCollectionContent: Bool {
    get { self[HostedCollectionContentKey.self] }
    set { self[HostedCollectionContentKey.self] = newValue }
  }
}

/// Test instrumentation (the F118 probe pattern): counts how many rows a
/// resolve asks the selection policy about. Register item D18 is exactly this
/// count scaling with the dataset rather than the viewport; increments compile
/// out of release.
@MainActor
package enum CollectionSelectionProbe {
  package private(set) static var membershipTests = 0

  package static func recordMembershipTest() {
    #if DEBUG
      membershipTests += 1
    #endif
  }

  package static func reset() {
    #if DEBUG
      membershipTests = 0
    #endif
  }
}

@MainActor
package enum CollectionSelectionPolicy<Value: Hashable & Sendable> {
  case none
  case requiredSingle(Binding<Value>)
  case optionalSingle(Binding<Value?>)
  case multiple(Binding<Set<Value>>)

  package var isSelectable: Bool {
    switch self {
    case .none:
      false
    case .requiredSingle, .optionalSingle, .multiple:
      true
    }
  }

  package var isMultiple: Bool {
    if case .multiple = self {
      return true
    }
    return false
  }

  /// The selection value that `tag` names, or `nil` when a row with this tag
  /// cannot be selected. The tag's type must be the selection value's type: an
  /// `Int?` tag does not name a value of an `Int` selection. A selection whose
  /// value type is an optional also takes a tag of the type it wraps.
  package func value(from tag: SelectionTag) -> Value? {
    if tag.valueType == Value.self { return tag.value(as: Value.self) }
    guard takesTag(of: tag.valueType), tag.includeOptional else { return nil }
    return pickerSelectionValue(from: tag, as: Value.self)
  }

  /// Whether a tag whose value has type `valueType` can name a selection value.
  func takesTag(of valueType: Any.Type) -> Bool {
    guard isSelectable else { return false }
    return valueType == Value.self
      || (Value.self as? any OptionalSelectionValue.Type)?.wrappedValueType == valueType
  }

  /// The values the selection holds. Single selection holds at most one.
  var selectedValues: [Value] {
    switch self {
    case .none: []
    case .requiredSingle(let binding): [binding.wrappedValue]
    case .optionalSingle(let binding): binding.wrappedValue.map { [$0] } ?? []
    case .multiple(let binding): Array(binding.wrappedValue)
    }
  }

  package func contains(_ tag: SelectionTag) -> Bool {
    CollectionSelectionProbe.recordMembershipTest()
    guard let value = value(from: tag) else {
      return false
    }
    switch self {
    case .none:
      return false
    case .requiredSingle(let binding):
      return binding.wrappedValue == value
    case .optionalSingle(let binding):
      return binding.wrappedValue == value
    case .multiple(let binding):
      return binding.wrappedValue.contains(value)
    }
  }

  package func select(_ tag: SelectionTag) -> Bool {
    guard let value = value(from: tag) else {
      return false
    }
    switch self {
    case .none:
      return false
    case .requiredSingle(let binding):
      if binding.wrappedValue != value {
        binding.wrappedValue = value
      }
    case .optionalSingle(let binding):
      if binding.wrappedValue != value {
        binding.wrappedValue = value
      }
    case .multiple(let binding):
      var values = binding.wrappedValue
      values.insert(value)
      binding.wrappedValue = values
    }
    return true
  }

  package func toggle(_ tag: SelectionTag) -> Bool {
    guard let value = value(from: tag) else {
      return false
    }
    switch self {
    case .none:
      return false
    case .requiredSingle, .optionalSingle:
      return select(tag)
    case .multiple(let binding):
      var values = binding.wrappedValue
      if values.contains(value) {
        values.remove(value)
      } else {
        values.insert(value)
      }
      binding.wrappedValue = values
      return true
    }
  }
}

/// Resolve-time interaction descriptors stay bounded for an indexed
/// collection: publishing one per row would restore the O(dataset) registry
/// cost the windowed path exists to avoid.
///
/// The band is centred on `anchor` and holds `capacity` indices. Callers with
/// live scroll geometry should pass ``collectionInteractionBand`` — a fixed
/// capacity is a guess, and on a tall terminal it leaves rows that are plainly
/// on screen with no registered handler at all (register item D20).
func collectionInteractionIndices(
  count: Int,
  anchor: Int?,
  capacity: Int = collectionInteractionFallbackCapacity
) -> Range<Int> {
  guard count > 0, capacity > 0 else {
    return 0..<0
  }
  let boundedCapacity = min(count, capacity)
  let boundedAnchor = min(max(anchor ?? 0, 0), count - 1)
  let preferredLower = boundedAnchor - boundedCapacity / 2
  let lower = min(max(0, preferredLower), count - boundedCapacity)
  return lower..<(lower + boundedCapacity)
}

/// The band capacity used before any scroll geometry has synced (frame 1).
let collectionInteractionFallbackCapacity = 64

/// Rows the terminal viewport can hold beyond the visible window, registered
/// so the row just off each edge responds the instant it scrolls in.
private let collectionInteractionMargin = 16

/// The interaction band for a collection, sized from its live viewport when
/// the scroll registry has published geometry for it and centred on the
/// visible window rather than on the selection.
///
/// Anchoring on the scroll anchor alone would centre the band on the window's
/// FIRST row, wasting half its capacity above the viewport; the window's
/// middle is what the band should straddle.
@MainActor
func collectionInteractionBand(
  count: Int,
  scrollAnchorRow: Int?,
  selectionAnchor: Int?,
  visibleRowCount: Int?
) -> Range<Int> {
  guard let visibleRowCount, visibleRowCount > 0, let scrollAnchorRow else {
    return collectionInteractionIndices(count: count, anchor: selectionAnchor)
  }
  return collectionInteractionIndices(
    count: count,
    anchor: scrollAnchorRow + visibleRowCount / 2,
    capacity: visibleRowCount + 2 * collectionInteractionMargin
  )
}

/// Past this many top-level rows, an eagerly-resolved collection is worth
/// reporting: every row is realized and measured on every frame, and the
/// direct-data spelling of the same collection would have been windowed.
private let eagerCollectionRowThreshold = 256

/// The advisory issue for a `ForEach` of at least
/// ``eagerCollectionRowThreshold`` elements that a collection resolved one by
/// one to count their rows, or `nil` below that number.
func varyingRowCountIssue(elementCount: Int, identity: Identity) -> RuntimeIssue? {
  guard elementCount >= eagerCollectionRowThreshold else { return nil }
  return RuntimeIssue(
    severity: .warning,
    code: .Collection.varyingRowCount,
    message:
      "ForEach resolved all \(elementCount) elements to count their rows, because the number of "
      + "views in its content depends on the element. When each element has one view, such as an "
      + "HStack or a VStack, the List or Table resolves only the rows near the viewport.",
    identity: identity,
    source: "ForEach")
}

/// The advisory issue for a collection that resolved eagerly at a scale where
/// the windowed path would have mattered, or `nil` below the threshold.
func eagerCollectionRuntimeIssue(
  rowCount: Int,
  identity: Identity,
  source: String
) -> RuntimeIssue? {
  guard rowCount >= eagerCollectionRowThreshold else {
    return nil
  }
  return RuntimeIssue(
    severity: .warning,
    code: .Collection.eagerLargeCollection,
    message:
      "\(source) resolved \(rowCount) rows eagerly. Builder-authored content takes the "
      + "unwindowed path; the data-source initializer realizes only the visible band.",
    identity: identity,
    source: source
  )
}

/// The issue for a row of a selectable collection that cannot be selected:
/// neither a tag of the row nor the ID of its element is a value of the
/// selection.
func unselectableRowIssue(
  hasTag: Bool,
  identity: Identity,
  source: String
) -> RuntimeIssue {
  RuntimeIssue(
    severity: .warning,
    code: hasTag ? .Collection.incompatibleSelectionTag : .Collection.missingSelectionTag,
    message: hasTag
      ? "Selectable \(source) row has a tag incompatible with the selection value type; the row "
        + "remains visible but is not selectable."
      : "Selectable \(source) row has no selection tag; the row remains visible but is not "
        + "selectable.",
    identity: identity,
    source: source
  )
}

func resolvedNodeLabelText(
  from node: ResolvedNode
) -> String {
  collectedNodeTextParts(from: node)
    .joined(separator: " ")
    .trimmedUnicodeWhitespace()
}

func listItemTextStyle(
  from metadata: DrawMetadata
) -> TextStyle {
  TextStyle(
    foregroundStyle: metadata.foregroundStyle,
    backgroundStyle: metadata.backgroundStyle,
    emphasis: metadata.emphasis,
    underlineStyle: metadata.underlineStyle,
    strikethroughStyle: metadata.strikethroughStyle,
    opacity: metadata.opacity
  )
}

func applyingHostedRowForegroundStyle(
  _ style: AnyShapeStyle?,
  to source: ResolvedNode
) -> ResolvedNode {
  guard let style else {
    return source
  }
  return mapResolvedCollectionTree(source) { node in
    node.drawMetadata.foregroundStyle = style
  }
}

func collectedNodeTextParts(
  from node: ResolvedNode
) -> [String] {
  var parts: [String] = []
  var work = [node]
  while let node = work.popLast() {
    if case .text(let content) = node.drawPayload, !content.isEmpty {
      parts.append(content)
    }
    if case .textFigure(let payload) = node.drawPayload, !payload.content.isEmpty {
      parts.append(payload.content)
    }
    if case .richText(let payload) = node.drawPayload, !payload.visibleText.isEmpty {
      parts.append(payload.visibleText)
    }
    work.append(contentsOf: node.children.reversed())
  }
  return parts
}

package struct ResolvedListRow {
  /// The views in the row that have a tag.
  var tagCount: Int
  var isEnabled: Bool
  var labelNode: ResolvedNode
  var drawMetadata: DrawMetadata
}

func resolvedHostedListRow(
  from node: ResolvedNode
) -> ResolvedListRow {
  let taggedNodes = taggedListRowNodes(in: node)
  let taggedNode = taggedNodes.count == 1 ? taggedNodes.first : nil
  let content = authoredOutlineRowContent(of: node) ?? node

  return .init(
    tagCount: taggedNodes.count,
    isEnabled: node.environmentSnapshot.style.isEnabled
      && content.environmentSnapshot.style.isEnabled
      && (taggedNode?.environmentSnapshot.style.isEnabled ?? true),
    labelNode: node,
    drawMetadata: taggedNode.map { node.drawMetadata.merging($0.drawMetadata) }
      ?? node.drawMetadata
  )
}

/// The effective text-layout attributes of the first text run inside a
/// flattened row/cell/header subtree — the stamped leaf metadata that the
/// flattening to `String` + `TextStyle` would otherwise destroy.
func flattenedTextLayoutAttributes(
  from node: ResolvedNode
) -> (lineLimit: Int?, truncationMode: TextTruncationMode?) {
  var stack = [node]
  while let current = stack.popLast() {
    switch current.drawPayload {
    case .text, .richText:
      return (
        current.layoutMetadata.lineLimit,
        current.layoutMetadata.textTruncationMode
      )
    default:
      break
    }
    stack.append(contentsOf: current.children.reversed())
  }
  return (nil, nil)
}

func listItemPayload(
  from row: ResolvedListRow
) -> ListItemPayload {
  let textAttributes = flattenedTextLayoutAttributes(from: row.labelNode)
  return .init(
    kind: .row,
    text: resolvedNodeLabelText(from: row.labelNode),
    style: listItemTextStyle(from: row.drawMetadata),
    rowForegroundStyle: row.drawMetadata.listStyle?.rowForegroundStyle,
    rowBackgroundStyle: row.drawMetadata.listStyle?.rowBackgroundStyle,
    rowSeparators: .init(
      top: row.drawMetadata.listStyle?.rowSeparatorTopVisibility,
      bottom: row.drawMetadata.listStyle?.rowSeparatorBottomVisibility
    ),
    lineLimit: textAttributes.lineLimit,
    truncationMode: textAttributes.truncationMode
  )
}

func tableRowCellPayloads(
  from node: ResolvedNode
) -> [TableCellPayload] {
  let usesRowAsSingleCell = node.children.isEmpty
  let cellNodes = usesRowAsSingleCell ? [node] : node.children
  return cellNodes.map { cellNode in
    let trimmedText = resolvedNodeLabelText(from: cellNode)
      .trimmedUnicodeWhitespace()
    let styleMetadata =
      usesRowAsSingleCell
      ? cellNode.drawMetadata
      : node.drawMetadata.merging(cellNode.drawMetadata)
    let textAttributes = flattenedTextLayoutAttributes(from: cellNode)
    return .init(
      text: trimmedText,
      style: listItemTextStyle(from: styleMetadata),
      lineLimit: textAttributes.lineLimit,
      truncationMode: textAttributes.truncationMode
    )
  }
}

private func taggedListRowNodes(
  in node: ResolvedNode
) -> [ResolvedNode] {
  var tagged: [ResolvedNode] = []
  if node.semanticMetadata.selectionTag != nil {
    tagged.append(node)
  }
  for child in node.children {
    tagged.append(contentsOf: taggedListRowNodes(in: child))
  }
  return tagged
}

/// The tags that a realized row carries, innermost first: those of the row's
/// node and of the views it only wraps. A tag on a view inside a container
/// belongs to that view, not to the row. The row of an outline has the tags of
/// its authored content.
func tagsOfRealizedRow(_ row: ResolvedNode) -> [SelectionTag] {
  // Outermost first, as the walk meets them.
  var tags: [SelectionTag] = []
  var node = row
  walk: while true {
    tags += node.semanticMetadata.selectionTags.reversed()
    if node.kind == .view(.tableRow) { break }
    if let content = authoredOutlineRowContent(of: node) {
      node = content
      continue
    }
    switch node.layoutBehavior {
    case .decoration(let primaryIndex, _) where node.children.indices.contains(primaryIndex):
      node = node.children[primaryIndex]
    case .stack, .lazyStack, .overlay, .viewThatFits, .custom, .decoration, .safeAreaInset:
      break walk
    case .intrinsic, .padding, .safeAreaIgnoring, .border, .frame, .offset, .position,
      .flexibleFrame:
      guard node.children.count == 1 else { break walk }
      node = node.children[0]
    }
  }
  return tags.reversed()
}

extension ResolvedNode {
  /// The ID of the `ForEach` element that made this row, as a selection value.
  var elementTag: SelectionTag? { entityIdentity?.forEachElementTag }
}

/// The content that the author wrote for an outline row, which the row shows
/// beside its branch lines. `nil` for any other node.
private func authoredOutlineRowContent(of node: ResolvedNode) -> ResolvedNode? {
  guard node.kind == .view(.outlineRow) else { return nil }
  return node.children.first?.children.last
}

/// Postorder transformation of resolved collection content without native recursion.
func mapResolvedCollectionTree(_ source: ResolvedNode, _ transform: (inout ResolvedNode) -> Void)
  -> ResolvedNode
{
  var work: [(ResolvedNode, Bool)] = [(source, false)]
  var results: [ResolvedNode] = []
  while let (source, completing) = work.popLast() {
    if completing {
      var node = source
      let count = node.children.count
      if count > 0 {
        node.children = Array(results.suffix(count))
        results.removeLast(count)
      }
      transform(&node)
      results.append(node)
    } else {
      work.append((source, true))
      for child in source.children.reversed() { work.append((child, false)) }
    }
  }
  return results[0]
}
