package struct EntityIdentity: Hashable, Sendable, CustomStringConvertible {
  package var value: AnyID
  package var occurrence: Int
  package var debugDescription: String
  private var scopeDescription: String?
  package var isScopedExactIdentity: Bool
  /// Whether this entity names a `ForEach` element (`init(forEachValue:…)`).
  /// Element entities live on the element's own explicit-identity node and
  /// never fold into an enclosing node, so a cross-identity claim on one is
  /// always a container stealing a spliced lone element's route (see
  /// `ViewGraph.bindEntityIdentity`). Derived from `value`, so it stays out of
  /// `==`/`hash` like `isScopedExactIdentity`.
  package var isForEachScoped: Bool

  package init<ID: Hashable & Sendable>(
    _ value: ID,
    occurrence: Int = 0
  ) {
    self.value = AnyID(value)
    self.occurrence = occurrence
    debugDescription = String(reflecting: value)
    scopeDescription = nil
    isScopedExactIdentity = false
    isForEachScoped = false
  }

  package init<ID: Hashable & Sendable>(
    forEachValue value: ID,
    occurrence: Int = 0,
    scope: StructuralPath
  ) {
    self.value = AnyID(ScopedForEachEntityID(scope: scope, value: value))
    self.occurrence = occurrence
    debugDescription = String(reflecting: value)
    scopeDescription = scope.description
    isScopedExactIdentity = false
    isForEachScoped = true
  }

  /// An exact identity scoped to the enclosing entity lifetime. Exact
  /// identities replace their resolved path wholesale, so the path alone
  /// cannot express that an ancestor `.id` changed. Including the enclosing
  /// entity in the routing key keeps same-ancestor moves stable while making an
  /// ancestor identity replacement a fresh descendant lifetime.
  package init(
    exactIdentity identity: Identity,
    occurrence: Int = 0,
    scope: EntityIdentity
  ) {
    value = AnyID(ScopedExactEntityID(scope: scope, identity: identity))
    self.occurrence = occurrence
    debugDescription = String(reflecting: identity)
    scopeDescription = scope.scopedDescription
    isScopedExactIdentity = true
    isForEachScoped = false
  }

  private init(
    value: AnyID,
    occurrence: Int,
    debugDescription: String,
    scopeDescription: String?,
    isScopedExactIdentity: Bool,
    isForEachScoped: Bool
  ) {
    self.value = value
    self.occurrence = occurrence
    self.debugDescription = debugDescription
    self.scopeDescription = scopeDescription
    self.isScopedExactIdentity = isScopedExactIdentity
    self.isForEachScoped = isForEachScoped
  }

  /// The ID of the `ForEach` element that this entity names, as a selection
  /// value. `nil` for an entity that names no element.
  package var forEachElementTag: SelectionTag? { value.forEachElementTag }

  package func withOccurrence(_ occurrence: Int) -> Self {
    Self(
      value: value,
      occurrence: occurrence,
      debugDescription: debugDescription,
      scopeDescription: scopeDescription,
      isScopedExactIdentity: isScopedExactIdentity,
      isForEachScoped: isForEachScoped
    )
  }

  /// Scope-bearing spelling for string-keyed presentation lifetimes. Keep
  /// diagnostic descriptions compact; they intentionally omit enclosing scopes.
  package var scopedDescription: String {
    guard let scopeDescription else { return description }
    return "scope[\(scopeDescription.utf8.count)]:\(scopeDescription)/\(description)"
  }

  package var description: String {
    occurrence == 0
      ? debugDescription
      : "\(debugDescription)#\(occurrence)"
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.value == rhs.value
      && lhs.occurrence == rhs.occurrence
  }

  package func hash(into hasher: inout Hasher) {
    hasher.combine(value)
    hasher.combine(occurrence)
  }
}

private struct ScopedForEachEntityID<Value: Hashable & Sendable>: Hashable, Sendable,
  ForEachElementNaming
{
  var scope: StructuralPath
  var value: Value
  var elementTag: SelectionTag { SelectionTag(value: value) }
}

private struct ScopedExactEntityID: Hashable, Sendable {
  var scope: EntityIdentity
  var identity: Identity
}
