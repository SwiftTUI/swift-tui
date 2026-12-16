import Synchronization

/// One component of the path of an ``Identity``.
public struct IdentityComponent: Hashable, Sendable, Codable, CustomStringConvertible {
  public let rawValue: String

  private enum Shape: Sendable {
    case plain
    case overlayEntry
    case indexed(kind: String, index: Int)
    case qualifiedID(base: String)
  }
  private let shape: Shape

  private init(_ rawValue: String, shape: Shape) {
    self.rawValue = rawValue
    self.shape = shape
  }

  private static let overlayEntryPrefix = "entry:"

  package static func overlayEntry(_ key: String) -> Self {
    Self(overlayEntryPrefix + key, shape: .overlayEntry)
  }

  package var isOverlayEntry: Bool {
    if case .overlayEntry = shape { return true }
    return false
  }

  /// Imports a component from an existing path or wire record.
  public init(rawValue: String) {
    if rawValue.hasPrefix(Self.overlayEntryPrefix) {
      self.init(rawValue, shape: .overlayEntry)
      return
    }
    guard rawValue.last == "]" else {
      self.init(rawValue, shape: .plain)
      return
    }
    let body = rawValue.dropLast()
    if body.hasPrefix("ID["), let marker = body.lastIndex(of: "#") {
      let suffix = body[body.index(after: marker)...]
      if !suffix.isEmpty, suffix.allSatisfy(\.isNumber) {
        self.init(rawValue, shape: .qualifiedID(base: body[..<marker] + "]"))
        return
      }
    }
    if let bracket = body.lastIndex(of: "["), let index = Int(body[body.index(after: bracket)...]) {
      self.init(rawValue, shape: .indexed(kind: String(body[..<bracket]), index: index))
    } else {
      self.init(rawValue, shape: .plain)
    }
  }

  public func index(ofKind kind: String) -> Int? {
    guard kind != "ID", case .indexed(let actual, let index) = shape, actual == kind else {
      return nil
    }
    return index
  }

  fileprivate var unqualifiedID: Self? {
    guard case .qualifiedID(let base) = shape else { return nil }
    return Self(rawValue: base)
  }

  package var hasEntityOccurrence: Bool {
    if case .qualifiedID = shape { return true }
    return false
  }

  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.rawValue == rhs.rawValue }
  public func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }

  private enum CodingKeys: String, CodingKey { case rawValue }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(rawValue: try container.decode(String.self, forKey: .rawValue))
  }

  public static func explicitID<ID: Hashable>(_ id: ID, occurrence: Int = 0) -> Self {
    let value = (id as? AnyID)?.reflectedValue ?? String(reflecting: id)
    let escaped = escapedExplicitIDComponent(value)
    let base = Self("ID[\(escaped)]", shape: .plain)
    return base.qualifyingExplicitID(spelling: 0, occurrence: occurrence)
  }

  /// Distinguish unequal IDs with the same escaped text before adding the
  /// occurrence of an equal ID. Only a trailing numeric #n is stripped when
  /// matching entities. A literal # in the supplied text is escaped.
  package func qualifyingExplicitID(spelling: Int, occurrence: Int) -> Self {
    guard spelling > 0 || occurrence > 0 else { return self }
    let base = spelling == 0 ? rawValue : "\(rawValue.dropLast())#id\(spelling)]"
    guard occurrence > 0 else { return Self(base, shape: .plain) }
    return Self("\(base.dropLast())#\(occurrence)]", shape: .qualifiedID(base: base))
  }

  private static func escapedExplicitIDComponent(_ component: String) -> String {
    let escaped = escapedPayload(component, delimiters: "#")
    return escaped.isEmpty ? "<empty>" : escaped
  }

  /// Percent and slash are reserved in every path. Each subgrammar supplies
  /// the additional delimiters it uses inside its own component.
  package static func escapedPayload(_ text: String, delimiters: String) -> String {
    text.reduce(into: "") { escaped, character in
      switch character {
      case "%": escaped += "%25"
      case "/": escaped += "%2F"
      default:
        if delimiters.contains(character), let ascii = character.asciiValue {
          escaped += "%" + String(ascii, radix: 16, uppercase: true)
        } else {
          escaped.append(character)
        }
      }
    }
  }

  public static func named(
    _ name: StaticString
  ) -> Self {
    .init(rawValue: String(describing: name))
  }

  public static func indexed(
    _ kind: StaticString,
    index: Int
  ) -> Self {
    interned(
      kindRawValue: String(describing: kind),
      index: index
    )
  }

  public var description: String {
    rawValue
  }
}

extension IdentityComponent {
  /// Interns the `kind[index]` identity components that containers mint for
  /// every indexed child on every resolve. The composed strings are a small,
  /// heavily repeated vocabulary (a handful of kinds × dense indices), so
  /// interning replaces a per-child-per-frame interpolation and allocation
  /// with a dictionary hit. Interned components are byte-identical to the
  /// interpolated form — this is a cache, never a second identity space.
  ///
  /// Cache dense, commonly reused indices. Sparse or extreme indices go
  /// directly to the same component representation without growing storage.
  package static func interned(
    kindRawValue: String,
    index: Int
  ) -> IdentityComponent {
    guard (0..<4096).contains(index) else {
      return Self("\(kindRawValue)[\(index)]", shape: .indexed(kind: kindRawValue, index: index))
    }
    return internedComponentsByKind.withLock { cache in
      if let components = cache[kindRawValue], index < components.count {
        return components[index]
      }
      var components = cache[kindRawValue] ?? []
      components.reserveCapacity(index + 1)
      while components.count <= index {
        components.append(
          Self(
            "\(kindRawValue)[\(components.count)]",
            shape: .indexed(kind: kindRawValue, index: components.count))
        )
      }
      cache[kindRawValue] = components
      return components[index]
    }
  }
}

private let internedComponentsByKind = Mutex<[String: [IdentityComponent]]>([:])

/// Left-fold path hash shared by `Identity` and `StructuralPath`: the cached
/// hash of a path is the fold of this step over its component strings, so a
/// child mint extends its parent's cached hash in O(1) instead of re-hashing
/// the whole path — and the two types agree on the fold, letting
/// `StructuralPath(identity:)` and `identityProjection` carry the cached
/// value across without touching the components. Equal component sequences
/// produce equal folds regardless of construction route, which is the
/// invariant that keeps `Hashable` sound. Per-process only (`Hasher` seed);
/// never enters any `Codable` wire shape.
private func foldedPathHash(_ partial: Int, appending component: String) -> Int {
  var hasher = Hasher()
  hasher.combine(partial)
  hasher.combine(component)
  return hasher.finalize()
}

private let emptyPathHashSeed = 0

/// A stable identity path used to key state and runtime bookkeeping.
public struct Identity: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
  public let typedComponents: [IdentityComponent]
  public var components: [String] { typedComponents.map(\.rawValue) }
  package var depth: Int { max(0, typedComponents.count - 1) }
  /// The components' left-fold hash (see `foldedPathHash`), computed once at
  /// mint. `Identity` is the reconciliation layer's hottest key type —
  /// invalidation sets, the graph's identity index, and the retained frame
  /// index all hash it on every probe — and hashing a `[String]` walks every
  /// component. Minting pays the walk once — `child(_:)`, the per-descent
  /// hot mint, extends the parent's fold in O(1) — each later hash is O(1),
  /// and inequality — the common outcome of a dictionary probe — rejects on
  /// the cached hash without touching the components. Derived from
  /// `components` alone (per-process `Hasher` seed), so equal identities
  /// always agree on it; it never enters the `Codable` wire shape.
  package let precomputedHash: Int

  public init(components: [String]) {
    self.init(components: components.map(IdentityComponent.init(rawValue:)))
  }

  public init(components: [IdentityComponent]) {
    self.typedComponents = components
    precomputedHash = Self.precomputedHash(for: components)
  }

  /// Trusted-fold mint: `trustedPathHash` MUST equal the fold of
  /// `components` (the caller extends or transfers an already-cached fold).
  /// Package-only; the debug assert keeps the invariant honest.
  package init(components: [IdentityComponent], trustedPathHash: Int) {
    #if DEBUG
      assert(
        trustedPathHash == Self.precomputedHash(for: components),
        "trustedPathHash does not match the components' fold"
      )
    #endif
    self.typedComponents = components
    precomputedHash = trustedPathHash
  }

  private enum CodingKeys: String, CodingKey {
    case components
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(components: try container.decode([String].self, forKey: .components))
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(components, forKey: .components)
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.precomputedHash == rhs.precomputedHash && lhs.typedComponents == rhs.typedComponents
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(precomputedHash)
  }

  private static func precomputedHash(for components: [IdentityComponent]) -> Int {
    components.reduce(emptyPathHashSeed) { partial, component in
      foldedPathHash(partial, appending: component.rawValue)
    }
  }

  public var path: String {
    components.joined(separator: "/")
  }

  public var description: String {
    path
  }

  public var parent: Self? {
    guard !typedComponents.isEmpty else {
      return nil
    }
    return Self(components: Array(typedComponents.dropLast()))
  }

  @available(*, deprecated, message: "Use child(_:) with an IdentityComponent.")
  public func child(_ component: String) -> Self {
    child(IdentityComponent(rawValue: component))
  }

  public func child(_ component: IdentityComponent) -> Self {
    Self(
      components: typedComponents + [component],
      trustedPathHash: foldedPathHash(precomputedHash, appending: component.rawValue))
  }

  public var lastComponent: IdentityComponent? { typedComponents.last }

  public func explicitID<ID: Hashable>(_ id: ID) -> Self {
    child(.explicitID(id))
  }

  package func explicitID<ID: Hashable>(_ id: ID, occurrence: Int) -> Self {
    child(.explicitID(id, occurrence: occurrence))
  }

  package var strippingEntityOccurrences: Self {
    guard typedComponents.contains(where: \.hasEntityOccurrence) else { return self }
    return Self(components: typedComponents.map { $0.unqualifiedID ?? $0 })
  }

  package var entityOccurrenceComponents: [IdentityComponent] {
    typedComponents.filter(\.hasEntityOccurrence)
  }

  public func isAncestor(of other: Self) -> Bool {
    guard typedComponents.count <= other.typedComponents.count else {
      return false
    }

    return zip(typedComponents, other.typedComponents).allSatisfy(==)
  }

  public func isDescendant(of other: Self) -> Bool {
    other.isAncestor(of: self)
  }

  public static func < (lhs: Self, rhs: Self) -> Bool {
    // Keep established display-path ordering for focus/publication precedence.
    // Slashes inside authored components can produce equal display paths for
    // unequal identities; their component sequences break only that tie.
    let left = lhs.path
    let right = rhs.path
    return left == right
      ? lhs.components.lexicographicallyPrecedes(rhs.components)
      : left < right
  }

}

package struct StructuralPath: Hashable, Sendable, Codable, CustomStringConvertible {
  package let components: [IdentityComponent]
  /// The components' left-fold hash (see `foldedPathHash`). `StructuralPath`
  /// keys `nodeIDsByStructuralPath`, which is re-indexed per node evaluation
  /// — synthesized hashing walked every component string on every probe (the
  /// `Hasher.combine(bytes:)` + `String.hash` signature in the serve-path
  /// profile, plan 2026-08-12-003 M4). Same fold as `Identity`, so the two
  /// conversions transfer the cached value instead of re-hashing. Excluded
  /// from the `Codable` wire shape.
  private let precomputedHash: Int

  package init(components: [IdentityComponent] = []) {
    self.components = components
    precomputedHash = components.reduce(emptyPathHashSeed) { partial, component in
      foldedPathHash(partial, appending: component.rawValue)
    }
  }

  private init(components: [IdentityComponent], trustedPathHash: Int) {
    self.components = components
    precomputedHash = trustedPathHash
  }

  package init(identity: Identity) {
    // Identity folds over the same strings, so its cached fold is this
    // path's fold verbatim.
    components = identity.typedComponents
    precomputedHash = identity.precomputedHash
  }

  package var identityProjection: Identity {
    Identity(
      components: components,
      trustedPathHash: precomputedHash
    )
  }

  package var parent: Self? {
    guard !components.isEmpty else {
      return nil
    }
    return Self(components: Array(components.dropLast()))
  }

  package func appending(_ component: IdentityComponent) -> Self {
    Self(
      components: components + [component],
      trustedPathHash: foldedPathHash(precomputedHash, appending: component.rawValue)
    )
  }

  /// A negative filter for subtree comparisons. Equal hashes still require
  /// exact component equality before a cached result can be used.
  package func definitelyDiffers(from other: Self) -> Bool {
    precomputedHash != other.precomputedHash || components.count != other.components.count
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.precomputedHash == rhs.precomputedHash && lhs.components == rhs.components
  }

  package func hash(into hasher: inout Hasher) {
    hasher.combine(precomputedHash)
  }

  private enum CodingKeys: String, CodingKey {
    case components
  }

  package init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      components: try container.decode([IdentityComponent].self, forKey: .components)
    )
  }

  package func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(components, forKey: .components)
  }

  package func isAncestor(of other: Self) -> Bool {
    guard components.count <= other.components.count else {
      return false
    }
    return zip(components, other.components).allSatisfy(==)
  }

  package var description: String {
    components.map(\.rawValue).joined(separator: "/")
  }
}
