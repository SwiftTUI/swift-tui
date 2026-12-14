/// Structural builder traversal shared by eager declared children and lazy stacks.
/// ForEach is a leaf here: discovering a source never executes its row producers.
@MainActor
package protocol DeclaredChildStructure {
  func appendDeclaredStructureWork(
    in context: ResolveContext, kindName: ViewKind, state: DeclaredStructureWorkState
  ) -> ResolveWork<Void>
  func appendDeclaredStructure(
    in context: ResolveContext,
    kindName: ViewKind,
    nextIndex: inout Int,
    into result: inout DeclaredChildAccumulator
  )
}

@MainActor
package struct DeclaredChildAccumulator {
  let indexed: Bool
  var nodes: [ResolvedNode] = []
  var sources: [any IndexedChildSource] = []

  // A modified ForEach cannot hand out its source until its modifiers
  // have resolved. Ask it for the same source a List or Table would use.
  func contextForChild<V: View>(_ type: V.Type, in context: ResolveContext) -> ResolveContext {
    guard indexed else { return context }
    guard collectionContentRole(of: type).hasRowSource else {
      return context.suppressingStructuralLifecycle()
    }
    var childContext = context
    childContext.collectsRowSources = true
    return childContext
  }

  mutating func appendResolved(_ nodes: [ResolvedNode], in context: ResolveContext) {
    guard indexed else {
      self.nodes.append(contentsOf: nodes)
      return
    }
    for node in nodes {
      context.viewGraph?.reportDetachedResolvedLifetimeResult(node)
      if let source = node.collectedRowSource {
        sources.append(source)
      } else {
        sources.append(
          IndexedChildSourceSnapshot(
            identityRoot: node.identity,
            measurementSignature: .init(elementPaths: [node.identity.path]),
            children: [node]))
      }
    }
  }

  mutating func normalizeOccurrences() {
    assignEntityIdentityOccurrences(to: &nodes)
  }

  mutating func append(_ other: Self) {
    nodes.append(contentsOf: other.nodes)
    sources.append(contentsOf: other.sources)
  }
}

@MainActor
package func appendDeclaredContent<V: View>(
  _ view: V,
  in context: ResolveContext,
  kindName: ViewKind,
  nextIndex: inout Int,
  into result: inout DeclaredChildAccumulator
) {
  if let structure = view as? any DeclaredChildStructure {
    structure.appendDeclaredStructure(
      in: context, kindName: kindName, nextIndex: &nextIndex, into: &result
    )
    return
  }
  if result.indexed, let provider = view as? any IndexedChildSourceView {
    let childContext = context.indexedChild(kind: .init(rawValue: kindName.name), index: nextIndex)
    if let source = provider.indexedChildSource(in: childContext) {
      nextIndex += 1
      result.sources.append(source)
      return
    }
  }
  var nodes: [ResolvedNode] = []
  // The window delivers lifecycle for indexed children, including static
  // snapshots. Resolving the snapshot must not also register it as visible.
  let childContext = result.contextForChild(V.self, in: context)
  appendDeclaredChildNodes(
    view, in: childContext, kindName: kindName, nextIndex: &nextIndex, into: &nodes
  )
  result.appendResolved(nodes, in: context)
}

@MainActor
package func makeCompositionalIndexedChildSource<V: View>(
  from view: V, in context: ResolveContext, kindName: ViewKind
) -> any IndexedChildSource {
  var result = DeclaredChildAccumulator(indexed: true)
  var nextIndex = 0
  appendDeclaredContent(
    view, in: context, kindName: kindName, nextIndex: &nextIndex, into: &result
  )
  return CompositionalIndexedChildSource(identityRoot: context.identity, sources: result.sources)
}

/// Addresses logical elements across authored segments without changing their identities.
/// Every segment belongs to this resolve generation, including its live producer.
package struct CompositionalIndexedChildSource: IndexedChildSource {
  package let identityRoot: Identity
  package let duplicateEntityIssues: [RuntimeIssue]
  package let measurementSignature: IndexedChildMeasurementSignature
  /// The widths that the first source with a memory of them retains. The rows
  /// of one table share their columns.
  package let tableColumnWidthRetention: TableColumnWidthRetention?
  private let sources: [any IndexedChildSource]
  private let ends: [Int]
  package let count: Int

  package init(identityRoot: Identity, sources: [any IndexedChildSource]) {
    self.identityRoot = identityRoot
    self.sources = sources.filter { $0.count > 0 }
    var count = 0
    ends = self.sources.map {
      count += $0.count
      return count
    }
    self.count = count
    duplicateEntityIssues = sources.flatMap(\.duplicateEntityIssues)
    measurementSignature = .init(joining: self.sources.map(\.measurementSignature))
    tableColumnWidthRetention = self.sources.lazy.compactMap(\.tableColumnWidthRetention).first
  }

  private func address(_ index: Int) -> (any IndexedChildSource, Int) {
    precondition(index >= 0 && index < count)
    var lower = 0
    var upper = ends.count
    while lower < upper {
      let mid = (lower + upper) / 2
      if ends[mid] <= index { lower = mid + 1 } else { upper = mid }
    }
    return (sources[lower], index - (lower == 0 ? 0 : ends[lower - 1]))
  }

  package func child(at index: Int) -> ResolvedNode {
    let (source, local) = address(index)
    return source.child(at: local)
  }

  package func childElements(at index: Int) -> [ResolvedNode] {
    let (source, local) = address(index)
    return source.childElements(at: local)
  }

  package func elementIdentity(at index: Int) -> Identity {
    let (source, local) = address(index)
    return source.elementIdentity(at: local)
  }

  package func elementSelectionTag(at index: Int) -> SelectionTag? {
    let (source, local) = address(index)
    return source.elementSelectionTag(at: local)
  }

  package func estimationSegment(at index: Int) -> Identity {
    let (source, local) = address(index)
    return source.estimationSegment(at: local)
  }

  package func elementIndex(forSelectionTag tag: SelectionTag) -> Int? {
    var start = 0
    for source in sources {
      if let index = source.elementIndex(forSelectionTag: tag) { return start + index }
      start += source.count
    }
    return nil
  }
}

@MainActor
package final class DeclaredStructureWorkState {
  var nextIndex = 0
  var result: DeclaredChildAccumulator
  init(indexed: Bool) { result = .init(indexed: indexed) }
}

@MainActor
package func appendDeclaredContentWork<V: View>(
  _ view: V, in context: ResolveContext, kindName: ViewKind, state: DeclaredStructureWorkState
) -> ResolveWork<Void> {
  .deferred {
    if let structure = view as? any DeclaredChildStructure {
      return structure.appendDeclaredStructureWork(in: context, kindName: kindName, state: state)
    }
    if state.result.indexed, let provider = view as? any IndexedChildSourceView {
      let childContext = context.indexedChild(
        kind: .init(rawValue: kindName.name), index: state.nextIndex)
      if let source = provider.indexedChildSource(in: childContext) {
        state.nextIndex += 1
        state.result.sources.append(source)
        return .value(())
      }
    }
    let children = DeclaredChildrenWorkState()
    children.nextIndex = state.nextIndex
    let childContext = state.result.contextForChild(V.self, in: context)
    return appendDeclaredChildWork(view, in: childContext, kindName: kindName, into: children).map {
      _ in
      state.nextIndex = children.nextIndex
      state.result.appendResolved(children.nodes, in: context)
    }
  }
}

@MainActor
package func makeCompositionalIndexedChildSourceWork<V: View>(
  from view: V, in context: ResolveContext, kindName: ViewKind
) -> ResolveWork<any IndexedChildSource> {
  let state = DeclaredStructureWorkState(indexed: true)
  return appendDeclaredContentWork(view, in: context, kindName: kindName, state: state).map { _ in
    CompositionalIndexedChildSource(identityRoot: context.identity, sources: state.result.sources)
  }
}

extension Group {
  package func appendDeclaredStructureWork(
    in context: ResolveContext, kindName: ViewKind, state: DeclaredStructureWorkState
  ) -> ResolveWork<Void> {
    let childContext = context.indexedChild(
      kind: .init(rawValue: kindName.name), index: state.nextIndex)
    state.nextIndex += 1
    let children = DeclaredStructureWorkState(indexed: state.result.indexed)
    return appendDeclaredContentWork(content, in: childContext, kindName: .group, state: children)
      .map { _ in
        children.result.normalizeOccurrences()
        state.result.append(children.result)
      }
  }
}

extension TupleView {
  package func appendDeclaredStructureWork(
    in context: ResolveContext, kindName: ViewKind, state: DeclaredStructureWorkState
  ) -> ResolveWork<Void> {
    var work: [ResolveWork<Void>] = []
    for child in repeat each value {
      work.append(appendDeclaredContentWork(child, in: context, kindName: kindName, state: state))
    }
    return resolveSequentially(work) { $0 }
  }
}

extension VariadicView {
  package func appendDeclaredStructureWork(
    in context: ResolveContext, kindName: ViewKind, state: DeclaredStructureWorkState
  ) -> ResolveWork<Void> {
    let childContext = context.indexedChild(
      kind: .init(rawValue: kindName.name), index: state.nextIndex)
    state.nextIndex += 1
    let children = DeclaredStructureWorkState(indexed: state.result.indexed)
    return resolveSequentially(content) { child in
      appendDeclaredContentWork(child, in: childContext, kindName: kindName, state: children)
    }.map { _ in state.result.append(children.result) }
  }
}

extension ConditionalContent {
  package func appendDeclaredStructureWork(
    in context: ResolveContext, kindName: ViewKind, state: DeclaredStructureWorkState
  ) -> ResolveWork<Void> {
    let slot = context.indexedChild(kind: .init(rawValue: kindName.name), index: state.nextIndex)
    state.nextIndex += 1
    let children = DeclaredStructureWorkState(indexed: state.result.indexed)
    let work: ResolveWork<Void>
    switch storage {
    case .trueContent(let content):
      work = appendDeclaredContentWork(
        content, in: slot.child(component: .init(rawValue: "true")), kindName: kindName,
        state: children)
    case .falseContent(let content):
      if collapsesImplicitEmptyFalseBranch, content is EmptyView { return .value(()) }
      work = appendDeclaredContentWork(
        content, in: slot.child(component: .init(rawValue: "false")), kindName: kindName,
        state: children)
    }
    return work.map { _ in state.result.append(children.result) }
  }
}
