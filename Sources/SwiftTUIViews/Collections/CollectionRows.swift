import SwiftTUICore

/// Rows in the resolved content of a collection: one row, or the source of the
/// rows of a `ForEach` or an outline.
enum CollectedRows {
  case row(ResolvedNode)
  case source(any CollectionRowSource)

  /// The source that `node` stands for, or the row it is.
  init(_ node: ResolvedNode) {
    self = node.collectedRowSource.map(Self.source) ?? .row(node)
  }

  var count: Int {
    switch self {
    case .row: 1
    case .source(let source): source.count
    }
  }
}

extension ResolvedNode {
  /// The source of rows that this node gives to the collection whose content
  /// it is in. The collection takes the source and drops the node.
  var collectedRowSource: (any CollectionRowSource)? {
    guard kind == .view(.rowSource) else { return nil }
    return indexedChildSource as? any CollectionRowSource
  }
}

/// The node that stands for the rows of a `ForEach` or an outline in the
/// content of a collection. `makeSource` gets the context the rows resolve in.
@MainActor
func rowSourceNode(
  in context: ResolveContext,
  makeSource: (ResolveContext) -> (any CollectionRowSource)?
) -> ResolvedNode? {
  var rowContext = context
  rowContext.collectsRowSources = false
  guard let source = makeSource(rowContext) else { return nil }
  return ResolvedNode(
    identity: context.identity, kind: .view(.rowSource),
    environmentSnapshot: context.environment, transactionSnapshot: context.transaction,
    semanticMetadata: .init(isHostedCollectionRowBoundary: true),
    indexedChildSource: source)
}

/// The rows of a collection that realizes them on demand.
struct CollectedRowSource {
  /// The sources that make up the rows, in order.
  var sources: [any CollectionRowSource]
  /// All the rows as one source.
  var joined: any IndexedChildSource
  /// How many of the rows resolved with the content of the collection.
  var resolvedRowCount: Int
}

/// Makes one source of the rows in the content of a collection, which resolved
/// as `nodes`. Rows that resolved with the content and stand next to each other
/// share one part of it.
@MainActor
func collectedRowSource(
  of content: [CollectedRows], resolvedAs nodes: [ResolvedNode], in context: ResolveContext
) -> CollectedRowSource {
  // The nodes join no children array: the collection's node keeps the source.
  for node in nodes { context.viewGraph?.reportDetachedResolvedLifetimeResult(node) }
  var sources: [any CollectionRowSource] = []
  var resolved: [ResolvedNode] = []
  var resolvedRowCount = 0
  func flush() {
    guard !resolved.isEmpty else { return }
    sources.append(ResolvedRowSource(rows: resolved))
    resolvedRowCount += resolved.count
    resolved = []
  }
  for rows in content {
    switch rows {
    case .row(let node):
      resolved.append(node)
    case .source(let source):
      flush()
      sources.append(source)
    }
  }
  flush()
  return CollectedRowSource(
    sources: sources,
    joined: sources.count == 1
      ? sources[0]
      : CompositionalIndexedChildSource(identityRoot: context.identity, sources: sources),
    resolvedRowCount: resolvedRowCount)
}

/// The rows of a windowed collection that resolved with its content: the views
/// beside a `ForEach`, and the elements of a `ForEach` whose rows only their
/// resolve can count.
private struct ResolvedRowSource: IndexedChildSource {
  private let rows: [ResolvedNode]
  private let tags: [[SelectionTag]]
  let measurementSignature: IndexedChildMeasurementSignature
  let duplicateEntityIssues: [RuntimeIssue]
  /// The types of the rows' tags, and of the IDs of their elements: rows of
  /// several `ForEach` can be here, and rows of none.
  let rowTagDeclaration: RowTagDeclaration

  init(rows: [ResolvedNode]) {
    self.rows = rows
    tags = rows.map(tagsOfRealizedRow)
    measurementSignature = .init(elementPaths: rows.lazy.map(\.identity.path))
    duplicateEntityIssues = rows.flatMap { $0.duplicateEntityIdentityRuntimeIssues() }
    var declaration = RowTagDeclaration()
    for tag in tags.joined() { declaration.addTag(of: tag.valueType) }
    for tag in rows.lazy.compactMap(\.elementTag) { declaration.addTag(of: tag.valueType) }
    rowTagDeclaration = declaration
  }

  var count: Int { rows.count }
  var identityRoot: Identity { rows[0].identity }
  func child(at index: Int) -> ResolvedNode { rows[index] }
  func elementIdentity(at index: Int) -> Identity { rows[index].identity }
  func estimationSegment(at index: Int) -> Identity { rows[index].identity }
  func elementSelectionTag(at index: Int) -> SelectionTag? { rows[index].elementTag }
  func elementIndex(forSelectionTag _: SelectionTag) -> Int? { nil }
}

extension ResolvedRowSource: CollectionRowSource {
  func rowTags(at index: Int) -> [SelectionTag] { tags[index] }

  func rowsOfElement(at index: Int) -> Range<Int> {
    guard let element = rows[index].elementTag else { return index..<(index + 1) }
    let first = rows[..<index].lastIndex { $0.elementTag != element }.map { $0 + 1 } ?? 0
    let end = rows[index...].firstIndex { $0.elementTag != element } ?? rows.count
    return first..<end
  }

  func rowValueIndex<Value: Hashable & Sendable>(of _: Value.Type) -> RowValueIndex<Value>? { nil }
}
