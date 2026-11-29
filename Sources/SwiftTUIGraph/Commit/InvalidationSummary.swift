import Synchronization

/// DEBUG-only construction census for ``InvalidationSummary``.
///
/// Building a summary walks every structural ancestor of every invalidated
/// identity, so a redundant construction on a per-resolve path costs
/// O(invalidated × depth) for every resolved view — the 2026-10-25 gallery
/// census frame stall (STUI-1232) was a discarded rebuild on every refreshed
/// resolve. A test installs a ``Counter`` for one synchronous scope with
/// `InvalidationSummaryConstructionCensus.$counter.withValue(_:_:)`;
/// constructions on other tasks (parallel suites) are never counted. Release
/// builds compile the increment out; the vocabulary exists in every
/// configuration so call sites need no conditional compilation.
package enum InvalidationSummaryConstructionCensus {
  package final class Counter: Sendable {
    private let storage = Atomic<Int>(0)

    package init() {}

    /// Summaries constructed while this counter was installed.
    package var count: Int {
      storage.load(ordering: .relaxed)
    }

    fileprivate func increment() {
      _ = storage.wrappingAdd(1, ordering: .relaxed)
    }
  }

  @TaskLocal package static var counter: Counter?

  @inline(__always)
  fileprivate static func recordConstruction() {
    #if DEBUG
      counter?.increment()
    #endif
  }
}

package struct InvalidationSummary: Equatable, Sendable {
  package let directlyInvalidated: Set<Identity>
  package let identitiesWithInvalidatedDescendants: Set<Identity>
  /// For small sets a handful of prefix comparisons costs less than
  /// constructing the candidate’s ancestors. Wide sets use indexed lookups.
  private let directlyInvalidatedComponents: [[IdentityComponent]]

  package init(
    invalidatedIdentities: Set<Identity>
  ) {
    InvalidationSummaryConstructionCensus.recordConstruction()
    directlyInvalidated = invalidatedIdentities
    directlyInvalidatedComponents =
      invalidatedIdentities.count <= 4
      ? invalidatedIdentities.map(\.typedComponents) : []

    var identitiesWithInvalidatedDescendants: Set<Identity> = []
    for invalidatedIdentity in invalidatedIdentities {
      // Walk structural ancestry on the `StructuralPath` axis rather than the
      // `Identity` string, so the invalidation engine no longer treats
      // `Identity` as a containment proxy. `StructuralPath(identity:)` is the
      // lossless projection of the runtime identity, so for indexed identities
      // this is behavior-preserving; genuine structural divergence (.id /
      // ForEach / portals) is resolved upstream by the live-graph and
      // `StructuralFrameIndex`-backed classifiers.
      var ancestor = StructuralPath(identity: invalidatedIdentity).parent
      while let current = ancestor {
        identitiesWithInvalidatedDescendants.insert(current.identityProjection)
        ancestor = current.parent
      }
    }
    self.identitiesWithInvalidatedDescendants = identitiesWithInvalidatedDescendants
  }

  package var isEmpty: Bool {
    directlyInvalidated.isEmpty
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    // `directlyInvalidatedComponents` is derived from `directlyInvalidated`
    // in Set-iteration order — comparing it would make equal summaries
    // spuriously unequal. The two identity sets carry all the information.
    lhs.directlyInvalidated == rhs.directlyInvalidated
      && lhs.identitiesWithInvalidatedDescendants == rhs.identitiesWithInvalidatedDescendants
  }

  package func isDirectlyInvalidated(
    _ identity: Identity
  ) -> Bool {
    directlyInvalidated.contains(identity)
  }

  package func containsInvalidatedDescendant(
    of identity: Identity
  ) -> Bool {
    identitiesWithInvalidatedDescendants.contains(identity)
  }

  package func hasInvalidatedAncestor(
    of identity: Identity
  ) -> Bool {
    // Inverted from the historical per-level ancestor walk: an invalidated
    // identity is a strict ancestor of `identity` exactly when its component
    // path is a strict prefix (`StructuralPath(identity:)` round-trips the
    // component list losslessly, so prefix-on-components equals membership of
    // the projected ancestor identity in the set). Iterating the (tiny)
    // invalidated list avoids minting an `Identity` — plus hashing it — per
    // ancestor level on every reuse-gate query.
    guard !directlyInvalidated.isEmpty else {
      return false
    }
    let components = identity.typedComponents
    if directlyInvalidatedComponents.isEmpty {
      var prefix = Identity(components: [IdentityComponent]())
      for component in components {
        if directlyInvalidated.contains(prefix) { return true }
        guard identitiesWithInvalidatedDescendants.contains(prefix) else { return false }
        prefix = prefix.child(component)
      }
      return false
    }
    for invalidatedComponents in directlyInvalidatedComponents {
      if invalidatedComponents.count < components.count,
        zip(invalidatedComponents, components).allSatisfy(==)
      {
        return true
      }
    }
    return false
  }

  package func intersectsSubtree(
    at identity: Identity
  ) -> Bool {
    isDirectlyInvalidated(identity)
      || containsInvalidatedDescendant(of: identity)
      || hasInvalidatedAncestor(of: identity)
  }
}
