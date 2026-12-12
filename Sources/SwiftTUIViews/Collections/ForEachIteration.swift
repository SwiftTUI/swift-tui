import SwiftTUICore

/// One fully-derived `ForEach` element traversal.
///
/// Every consumer — eager resolution, declared-child enumeration, lazy indexed
/// realization, and deferred scoped/portal payloads — must construct elements
/// through this type. It owns the five coupled pieces that previously drifted:
/// identity-projection entity scope, duplicate occurrence, explicit element
/// identity, per-iteration authoring scope, and entity-route attachment.
@MainActor
package struct ForEachIteration<Element> {
  package enum ConsumptionMode {
    /// Preserve the normalized per-element node for enumerated or indexed
    /// callers that own realization and caching themselves.
    case normalizedNode
    /// Match declared-builder traversal: omit an unmodified empty element and
    /// splice an unmodified group element into its enclosing container.
    case declaredChildren
  }

  package let element: Element
  package let offset: Int
  package let entityIdentity: EntityIdentity
  package let context: ResolveContext
  package let stateOwnerScope: StateOwnerScope?

  package func makeView<Content: View>(
    _ content: @MainActor (Element) -> Content,
    in currentContext: ResolveContext? = nil
  ) -> Content {
    withStateOwnerScope(stateOwnerScope) {
      (currentContext ?? context).trackingObservableAccess {
        content(element)
      }
    }
  }

  package func resolve<Content: View>(
    _ view: Content,
    rebuilding content: @escaping @MainActor (Element) -> Content,
    declaredChildReplayBoundary: DeclaredChildReplayBoundary? = nil
  ) -> ResolvedNode {
    resolveWork(
      view, rebuilding: content,
      declaredChildReplayBoundary: declaredChildReplayBoundary
    ).run()
  }

  package func resolveWork<Content: View>(
    _ view: Content,
    rebuilding content: @escaping @MainActor (Element) -> Content,
    declaredChildReplayBoundary: DeclaredChildReplayBoundary? = nil
  ) -> ResolveWork<ResolvedNode> {
    let route = ResolveEntityRoute(
      identity: entityIdentity,
      structuralPath: context.structuralPath
    )
    let work = withStateOwnerScope(stateOwnerScope) {
      withResolveEntityRoute(route) {
        resolveNodeWork(
          view,
          in: context,
          stateOwnerScopeOverride: nil,
          rebuilding: ViewEvaluationProducer(
            entityIdentity: entityIdentity,
            structuralPath: context.structuralPath,
            declaredChildReplayBoundary: declaredChildReplayBoundary,
            makeView: { currentContext in
              makeView(content, in: currentContext)
            }
          )
        )
      }
    }
    return work.map { completed in
      var resolved = completed
      resolved.attachResolvedForEachEntity(
        entityIdentity,
        at: context.structuralPath
      )
      context.viewGraph?.refreshResolvedMetadata(for: resolved)
      return resolved
    }
  }

  package func resolve<Content: View>(
    content: @escaping @MainActor (Element) -> Content,
    declaredChildReplayBoundary: DeclaredChildReplayBoundary? = nil
  ) -> ResolvedNode {
    resolve(
      makeView(content),
      rebuilding: content,
      declaredChildReplayBoundary: declaredChildReplayBoundary
    )
  }

  package func resolveElementsWork<Content: View>(
    content: @escaping @MainActor (Element) -> Content,
    consumingAs mode: ConsumptionMode
  ) -> ResolveWork<[ResolvedNode]> {
    let boundary: DeclaredChildReplayBoundary?
    switch mode {
    case .normalizedNode:
      boundary = nil
    case .declaredChildren:
      // Capture the declaration owner before the row installs its own ambient
      // node. Authoring state owners and post-splice parent links name different
      // relationships and cannot recover this consumption boundary later.
      boundary = ViewNodeContext.current.map {
        DeclaredChildReplayBoundary(
          ownerNodeID: $0.viewNodeID,
          resolvedUnder: context.identity
        )
      }
    }
    return resolveWork(
      makeView(content), rebuilding: content,
      declaredChildReplayBoundary: boundary
    ).map { consume($0, as: mode) }
  }

  package func consume(
    _ resolved: ResolvedNode,
    as mode: ConsumptionMode,
    reportDetachedGroup: Bool = true
  ) -> [ResolvedNode] {
    switch mode {
    case .normalizedNode:
      return [resolved]
    case .declaredChildren:
      return consumeDeclaredChild(
        resolved,
        resolvedUnder: context.identity,
        in: context.viewGraph,
        policy: reportDetachedGroup ? .forEachIteration : .indexedChildRealization
      )
    }
  }
}

@MainActor
package func makeForEachIterations<Data, ID>(
  data: Data,
  id: KeyPath<Data.Element, ID>,
  in context: ResolveContext,
  authoringScope: StateOwnerScope?,
  ids precomputedIDs: [ID]? = nil,
  entityIdentities suppliedEntityIdentities: [EntityIdentity]? = nil,
  elementIdentities suppliedElementIdentities: [Identity]? = nil,
  suppressStructuralLifecycle: Bool = false
) -> [ForEachIteration<Data.Element>]
where Data: RandomAccessCollection, ID: Hashable & Sendable {
  let ids = precomputedIDs ?? data.map { $0[keyPath: id] }
  if let suppliedEntityIdentities {
    precondition(
      suppliedEntityIdentities.count == ids.count,
      "ForEach iteration identities must be total over the source collection."
    )
  }
  if let suppliedElementIdentities {
    precondition(
      suppliedElementIdentities.count == ids.count,
      "ForEach element identities must be total over the source collection."
    )
  }
  // Adopted entity identities already carry their occurrences, so the
  // per-frame occurrence recount runs only for un-adopted sources.
  let occurrences = suppliedEntityIdentities == nil ? makeForEachOccurrences(ids: ids) : nil

  var iterations: [ForEachIteration<Data.Element>] = []
  iterations.reserveCapacity(ids.count)
  forEachIdentifiedElement(of: data, ids: ids) { element, id, offset in
    iterations.append(
      makeForEachIteration(
        element: element,
        id: id,
        offset: offset,
        occurrence: suppliedEntityIdentities?[offset].occurrence ?? occurrences![offset],
        entityIdentity: suppliedEntityIdentities?[offset],
        elementIdentity: suppliedElementIdentities?[offset],
        in: context,
        authoringScope: authoringScope,
        suppressStructuralLifecycle: suppressStructuralLifecycle
      )
    )
  }
  return iterations
}

/// Calls `body` with each element of `data`, its ID and its offset.
///
/// A collection type can make its own iterator, and that iterator can give
/// another number of elements than the indices that the IDs come from. An element
/// without an ID is left out, and the difference is reported.
@MainActor
package func forEachIdentifiedElement<Data, ID>(
  of data: Data, ids: [ID], _ body: (Data.Element, ID, Int) -> Void
) where Data: RandomAccessCollection {
  var offset = 0
  for element in data {
    guard offset < ids.count else {
      offset += 1
      break
    }
    body(element, ids[offset], offset)
    offset += 1
  }
  guard offset != ids.count else { return }
  RuntimeIssueMailbox.record(
    RuntimeIssue(
      severity: .warning, code: .ForEach.inconsistentCollection, origin: .app,
      message:
        "The iterator of \(Data.self) does not give the \(ids.count) elements that its indices "
        + "give. ForEach shows only the elements that have both."))
}

@MainActor
package func makeForEachIteration<Element, ID>(
  element: Element,
  id: ID,
  offset: Int,
  occurrence: Int,
  entityIdentity suppliedEntityIdentity: EntityIdentity? = nil,
  elementIdentity suppliedElementIdentity: Identity? = nil,
  in context: ResolveContext,
  authoringScope: StateOwnerScope?,
  suppressStructuralLifecycle: Bool = false
) -> ForEachIteration<Element>
where ID: Hashable & Sendable {
  let entityIdentity =
    suppliedEntityIdentity
    ?? EntityIdentity(
      forEachValue: id,
      occurrence: occurrence,
      scope: forEachEntityScope(identityRoot: context.identity)
    )
  precondition(
    entityIdentity.occurrence == occurrence,
    "ForEach iteration occurrence must match its entity identity."
  )
  let structuralElementContext = context.indexedChild(
    kind: .init(rawValue: "ForEachElement"),
    index: offset
  )
  // A supplied element identity comes from the retained artifacts, which
  // mint through this exact `explicitID` call — adoption skips the
  // `String(reflecting:)` plus per-character escape it performs per element.
  var elementContext = structuralElementContext.replacingIdentity(
    with: suppliedElementIdentity
      ?? context.identity.explicitID(
        id,
        occurrence: entityIdentity.occurrence
      )
  )
  if suppressStructuralLifecycle {
    elementContext = elementContext.suppressingStructuralLifecycle()
  }

  return ForEachIteration(
    element: element,
    offset: offset,
    entityIdentity: entityIdentity,
    context: elementContext,
    stateOwnerScope: forEachIterationStateOwnerScope(
      authoringScope,
      elementContext: elementContext
    )
  )
}

package func forEachEntityScope(
  identityRoot: Identity
) -> StructuralPath {
  StructuralPath(identity: identityRoot)
}

@MainActor
private func forEachIterationStateOwnerScope(
  _ scope: StateOwnerScope?,
  elementContext: ResolveContext
) -> StateOwnerScope? {
  scope.map { scope in
    StateOwnerScope(
      viewIdentity: scope.viewIdentity,
      structuralIdentity: elementContext.identity,
      structuralPath: elementContext.structuralPath,
      focusedValues: scope.focusedValues,
      viewNode: scope.viewNode,
      ownerNodeID: scope.ownerNodeID,
      stateOwnerHandle: scope.stateOwnerHandle,
      stateGraphScope: scope.stateGraphScope,
      defaultFocusOrdinalTracker: scope.defaultFocusOrdinalTracker,
      rebasedFromOwnerNodeID: scope.rebasedFromOwnerNodeID
    )
  }
}
