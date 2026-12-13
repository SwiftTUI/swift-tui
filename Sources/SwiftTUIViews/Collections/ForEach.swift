import SwiftTUICore

/// Generates repeated content from a random-access collection.
public struct ForEach<Data, ID, Content>: PrimitiveView, IterativeResolvableView
where Data: RandomAccessCollection, ID: Hashable & Sendable, Content: View {
  public var data: Data
  public var id: KeyPath<Data.Element, ID>
  package let content: @MainActor (Data.Element) -> Content
  private let authoringScope: StateOwnerScope?

  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    @ViewBuilder content: @escaping @MainActor (Data.Element) -> Content
  ) {
    self.data = data
    self.id = id
    self.content = content
    authoringScope = currentStateOwnerScope()
  }

  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    if context.collectsRowSources {
      if case .fixed(let rowsPerElement) = SwiftTUIViews.declaredViewCount(of: Content.self),
        let rows = rowSourceNode(
          in: context, makeSource: { rowSource(rowsPerElement: rowsPerElement, in: $0) })
      {
        return .value([rows])
      }
      // An element can make more rows than the next one, so the collection has
      // to resolve each of them to know where a row is.
      if let issue = varyingRowCountIssue(elementCount: data.count, identity: context.identity) {
        RuntimeIssueMailbox.record(issue)
      }
    }
    let result = DeclaredChildrenWorkState()
    let dynamicPropertyScope = currentStateOwnerScope() ?? authoringScope
    // Adopt the retained identity artifacts the lazy containers already
    // cache, so an eager re-resolve over unchanged data reuses the
    // per-element identities instead of re-reflecting them.
    let ids = data.map { $0[keyPath: id] }
    let artifacts = adoptedForEachIdentityArtifacts(
      ids: ids,
      identityRoot: context.identity
    )
    let iterations = makeForEachIterations(
      data: data,
      id: id,
      in: context,
      authoringScope: dynamicPropertyScope,
      ids: ids,
      entityIdentities: artifacts.entityIdentities,
      elementIdentities: artifacts.elementIdentities
    )
    return resolveSequentially(iterations) { iteration in
      IndexedChildRealizationProbe.recordRealization()
      return iteration.resolveElementsWork(content: content, consumingAs: .declaredChildren).map {
        result.nodes.append(contentsOf: $0)
      }
    }.map { result.nodes }
  }
}

extension ForEach: DeclaredChildrenView {
  package func appendDeclaredChildrenWork(
    in context: ResolveContext, kindName: ViewKind, into state: DeclaredChildrenWorkState
  ) -> ResolveWork<Void> {
    .deferred {
      let childContext = context.indexedChild(
        kind: .init(rawValue: kindName.name), index: state.nextIndex)
      state.nextIndex += 1
      return makeResolveWork(in: childContext).map { state.nodes.append(contentsOf: $0) }
    }
  }

  package func appendDeclaredChildren(
    in context: ResolveContext,
    kindName: ViewKind,
    nextIndex: inout Int,
    into resolved: inout [ResolvedNode]
  ) {
    let childContext = context.indexedChild(
      kind: .init(rawValue: kindName.name),
      index: nextIndex
    )
    nextIndex += 1
    resolved.append(contentsOf: resolveElements(in: childContext))
  }

  package func appendScopedDeclaredChildren(
    in context: DeclaredPayloadTraversalContext,
    kindName: ViewKind,
    nextIndex: inout Int,
    into children: inout [ScopedContentPayload]
  ) {
    let slotContext = context.indexedChild(
      kind: .init(rawValue: kindName.name),
      index: nextIndex
    )
    nextIndex += 1
    let ids = data.map { $0[keyPath: id] }
    let occurrences = makeForEachOccurrences(ids: ids)
    var names = ForEachPathNames(ids: ids)
    let iterationAuthoringScope = currentStateOwnerScope() ?? authoringScope

    forEachIdentifiedElement(of: data, ids: ids) { element, id, offset in
      let occurrence = occurrences[offset]
      let component = names.component(for: id, occurrence: occurrence)
      children.append(
        ScopedContentPayload(resolveElementsWork: { _, placementRoot in
          let baseContext = slotContext.applying(to: placementRoot)
          let iteration = makeForEachIteration(
            element: element,
            id: id,
            offset: offset,
            occurrence: occurrence,
            elementIdentity: baseContext.identity.child(component),
            in: baseContext,
            authoringScope: iterationAuthoringScope
          )
          return iteration.resolveElementsWork(
            content: content,
            consumingAs: .declaredChildren
          )
        })
      )
    }
  }

  package func appendPortalDeclaredChildren(
    in context: DeclaredPayloadTraversalContext,
    kindName: ViewKind,
    nextIndex: inout Int,
    into children: inout [PortalAttachmentPayload]
  ) {
    let slotContext = context.indexedChild(
      kind: .init(rawValue: kindName.name),
      index: nextIndex
    )
    nextIndex += 1
    let ids = data.map { $0[keyPath: id] }
    let occurrences = makeForEachOccurrences(ids: ids)
    var names = ForEachPathNames(ids: ids)
    let iterationAuthoringScope = currentStateOwnerScope() ?? authoringScope

    forEachIdentifiedElement(of: data, ids: ids) { element, id, offset in
      let occurrence = occurrences[offset]
      let component = names.component(for: id, occurrence: occurrence)
      children.append(
        PortalAttachmentPayload(
          hasDeclaredContent: Content.self != EmptyView.self,
          resolveElementsWork: { _, placementRoot in
            let baseContext = slotContext.applying(to: placementRoot)
            let iteration = makeForEachIteration(
              element: element,
              id: id,
              offset: offset,
              occurrence: occurrence,
              elementIdentity: baseContext.identity.child(component),
              in: baseContext,
              authoringScope: iterationAuthoringScope
            )
            return iteration.resolveElementsWork(
              content: content,
              consumingAs: .declaredChildren
            )
          })
      )
    }
  }

  package func enumerateDeclaredChildren(
    in context: ResolveContext,
    kindName: ViewKind,
    nextIndex: inout Int,
    visitor: (
      _ child: Any,
      _ childContext: ResolveContext,
      _ resolveOne: @escaping @MainActor () -> ResolvedNode
    ) -> Void
  ) {
    let childContext = context.indexedChild(
      kind: .init(rawValue: kindName.name),
      index: nextIndex
    )
    nextIndex += 1
    let ids = data.map { $0[keyPath: id] }
    let artifacts = adoptedForEachIdentityArtifacts(
      ids: ids,
      identityRoot: childContext.identity
    )
    let iterations = makeForEachIterations(
      data: data,
      id: id,
      in: childContext,
      authoringScope: currentStateOwnerScope() ?? authoringScope,
      ids: ids,
      entityIdentities: artifacts.entityIdentities,
      elementIdentities: artifacts.elementIdentities
    )

    for iteration in iterations {
      let view = iteration.makeView(content)
      visitor(view, iteration.context) {
        iteration.resolve(view, rebuilding: content)
      }
    }
  }
}

extension ForEach where Data.Element: Identifiable, ID == Data.Element.ID {
  public init(
    _ data: Data,
    @ViewBuilder content: @escaping @MainActor (Data.Element) -> Content
  ) {
    self.init(data, id: \.id, content: content)
  }
}

extension ForEach where Data == Range<Int>, ID == Int {
  public init(
    _ data: Range<Int>,
    @ViewBuilder content: @escaping @MainActor (Int) -> Content
  ) {
    self.init(data, id: \.self, content: content)
  }
}

package func makeEntityIdentities<ID>(
  ids: [ID],
  scope: StructuralPath
) -> [EntityIdentity]
where ID: Hashable & Sendable {
  zip(ids, makeForEachOccurrences(ids: ids)).map { value, occurrence in
    EntityIdentity(
      forEachValue: value,
      occurrence: occurrence,
      scope: scope
    )
  }
}

package func makeForEachOccurrences<ID>(
  ids: [ID]
) -> [Int]
where ID: Hashable & Sendable {
  var counts: [ID: Int] = [:]
  return ids.map { value in
    let occurrence = counts[value, default: 0]
    counts[value] = occurrence + 1
    return occurrence
  }
}

extension ResolvedNode {
  mutating func attachResolvedForEachEntity(
    _ entityIdentity: EntityIdentity,
    at entityStructuralPath: StructuralPath
  ) {
    if declaredChildShape(self, under: identity) == .group {
      // A multi-statement row builder mints a `Group` that
      // `consumeDeclaredChild` splices into the parent's child list, so the row
      // entity has to ride on the values that survive the splice rather than on
      // the `Group` value itself.
      //
      // A child that already carries an entity claimed one during the row's own
      // resolve — a nested identity boundary (`.id(exact)` on a row element, or
      // a deeper `ForEach` row). Stamping the row entity over it drops that
      // entity from the resolved tree entirely: `releaseInactiveEntityRoutes`
      // then releases its route at the frame barrier, and the child's committed
      // value is left holding an entity that routes to the row's own node (the
      // outermost same-frame claim keeps the route — see `bindEntityIdentity`).
      // Next frame `findOrCreateNode` finds no route, reads that foreign
      // occupant, evicts the subtree and mints a fresh node — an every-frame
      // identity churn. Its visible symptom is a wrapper-level shape flip:
      // `ExactIdentityModifier` reads `entityOccupant` to decide whether to mint
      // an `ExplicitIdentityHost`, and a node minted this frame answers with the
      // route table (the exact entity, so no host) where a surviving node
      // answers with its committed value (the row entity, so a host) — the two
      // shapes the DEBUG skip oracle reports as an identity divergence between a
      // reused and a processed tree (plan 2026-08-25-003 P3).
      //
      // Leave those children alone. The row entity still rides every sibling
      // that owns none, and an unspliced row keeps its route on the row's own
      // node regardless.
      for index in children.indices where children[index].entityIdentity == nil {
        children[index].attachingEntityIdentity(
          entityIdentity,
          at: entityStructuralPath
        )
      }
    } else {
      attachingEntityIdentity(
        entityIdentity,
        at: entityStructuralPath
      )
    }
  }
}
