import SwiftTUICore

// How a `List` or a `Table` finds the rows in its content.
//
// A `ForEach` or an outline in the content can stand for any number of rows,
// so a collection that has one realizes its rows on demand. It resolves its
// content once, in a context that says so (``ResolveContext/collectsRowSources``).
// A `ForEach` that sees the mark gives the collection its source of rows, as
// the one node it resolves to, and realizes no element.
//
// The mark follows the views that only arrange other views: a `Group`, a
// condition, the content of a `Section`, a view whose body is one of those, and
// the modifiers that leave the number of views as it is. Every other view is a
// row. It resolves at once, without the mark, and its lifecycle follows the
// window and not the resolve.

/// What a view is in the content of a collection, as its type tells.
package struct CollectionContentRole: Equatable, Sendable {
  /// Whether the view only arranges other views, and is no row itself.
  package var isStructure: Bool
  /// Whether a `ForEach` or an outline is among the views it arranges.
  package var hasRowSource: Bool
  /// Whether the view is one `Section`, whose node keeps the metadata of the
  /// modifiers on it.
  package var isSection = false

  package static let row = Self(isStructure: false, hasRowSource: false)

  /// The role of a view that arranges others, from the roles of those.
  package static func arranging(_ roles: Self...) -> Self {
    .arranging(roles)
  }

  package static func arranging(_ roles: [Self]) -> Self {
    Self(isStructure: true, hasRowSource: roles.contains(where: \.hasRowSource))
  }
}

/// A view that is not always one row of the collection whose content it is in.
@MainActor
protocol CollectionContentView {
  static var collectionContentRole: CollectionContentRole { get }
}

/// What a view of type `V` is in the content of a collection. A view with a
/// body is what its body is.
@MainActor
package func collectionContentRole<V: View>(of type: V.Type) -> CollectionContentRole {
  let key = ObjectIdentifier(type)
  let isInModifierBody = !CollectionContentWalk.modifierContents.isEmpty
  if !isInModifierBody, let cached = CollectionContentWalk.cache[key] { return cached }
  // A body that holds a view of its own type ends the walk: the type has
  // already said what it can say.
  guard CollectionContentWalk.entered.insert(key).inserted else { return .row }
  defer { CollectionContentWalk.entered.remove(key) }
  let role: CollectionContentRole
  if let content = type as? any CollectionContentView.Type {
    role = content.collectionContentRole
  } else if V.Body.self != Never.self {
    role = collectionContentRole(of: V.Body.self)
  } else {
    role = .row
  }
  // An inner answer can be one that a body ended early, and the role of a view
  // in a modifier's body depends on the content the modifier is applied to.
  if CollectionContentWalk.entered.count == 1 { CollectionContentWalk.cache[key] = role }
  return role
}

/// The types ``collectionContentRole(of:)`` has read, and is reading.
@MainActor
private enum CollectionContentWalk {
  static var entered: Set<ObjectIdentifier> = []
  static var cache: [ObjectIdentifier: CollectionContentRole] = [:]
  /// The roles of the contents of the modifiers whose bodies are being read.
  static var modifierContents: [CollectionContentRole] = []
}

extension ResolveContext {
  /// The context in which a view of type `V` resolves at this place in the
  /// content of a collection.
  @MainActor
  func enteringCollectionContent<V: View>(_ type: V.Type) -> Self {
    guard collectsRowSources, !collectionContentRole(of: type).isStructure else { return self }
    return endingCollectionStructure()
  }

  /// The context of a row: the mark of the collection ends, and the lifecycle
  /// of the row follows the window.
  func endingCollectionStructure() -> Self {
    guard collectsRowSources else { return self }
    var context = suppressingStructuralLifecycle()
    context.collectsRowSources = false
    return context
  }

  /// Whether a view that arranges others resolved to a row at this place in
  /// the content of a collection. It does when it holds one view: it takes the
  /// resolved value of that view, and the lifecycle in it follows the window.
  func isRowOfCollection(_ resolved: ResolvedNode) -> Bool {
    guard collectsRowSources else { return false }
    switch resolved.kind {
    case .view(.group), .view(.emptyView), .view(.rowSource): return false
    default: return true
    }
  }
}

// MARK: - Sources of rows

extension ForEach: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    .init(isStructure: true, hasRowSource: true)
  }
}

extension OutlineGroup: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    .init(isStructure: true, hasRowSource: true)
  }
}

// MARK: - Views that arrange others

extension EmptyView: CollectionContentView {
  static var collectionContentRole: CollectionContentRole { .arranging() }
}

extension TupleView: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    var roles: [CollectionContentRole] = []
    for child in repeat (each Content).self {
      roles.append(SwiftTUIViews.collectionContentRole(of: child))
    }
    return .arranging(roles)
  }
}

extension Group: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    .arranging(SwiftTUIViews.collectionContentRole(of: Content.self))
  }
}

extension VariadicView: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    .arranging(SwiftTUIViews.collectionContentRole(of: Content.self))
  }
}

extension ConditionalContent: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    .arranging(
      SwiftTUIViews.collectionContentRole(of: TrueContent.self),
      SwiftTUIViews.collectionContentRole(of: FalseContent.self))
  }
}

extension Section: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    var role = SwiftTUIViews.collectionContentRole(of: Content.self)
    role.isStructure = true
    role.isSection = true
    return role
  }
}

extension EquatableView: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    SwiftTUIViews.collectionContentRole(of: Content.self)
  }
}

extension EnvironmentReader: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    SwiftTUIViews.collectionContentRole(of: Content.self)
  }
}

// MARK: - Modifiers

/// A primitive modifier that resolves its content at its own node and adds only
/// to that node, so that the content can be the structure of a collection.
package protocol StructurePreservingModifier: PrimitiveViewModifier {}

/// An ID around a row source keeps the source lazy. An ID inside the
/// element closure can instead group views, so it cannot certify a count.
private protocol RowSourceIdentityModifier {}
extension IDModifier: RowSourceIdentityModifier {}

extension AppearLifecycleModifier: StructurePreservingModifier {}
extension DisappearLifecycleModifier: StructurePreservingModifier {}
extension ChangeLifecycleModifier: StructurePreservingModifier {}
extension TaskLifecycleModifier: StructurePreservingModifier {}
extension ValueAnimationModifier: StructurePreservingModifier {}
extension ValueTransactionModifier: StructurePreservingModifier {}
extension TransactionModifier: StructurePreservingModifier {}

extension ModifiedContent: CollectionContentView where Content: View, Modifier: ViewModifier {
  static var collectionContentRole: CollectionContentRole {
    let role = SwiftTUIViews.collectionContentRole(of: Content.self)
    guard role.isStructure else { return role }
    if Modifier.Body.self != Never.self {
      CollectionContentWalk.modifierContents.append(role)
      defer { CollectionContentWalk.modifierContents.removeLast() }
      return SwiftTUIViews.collectionContentRole(of: Modifier.Body.self)
    }
    if Modifier.self is any ContextEditingPrimitiveViewModifier.Type
      || Modifier.self is any StructurePreservingModifier.Type
      || (role.hasRowSource && Modifier.self is any RowSourceIdentityModifier.Type)
      || (role.isSection && Modifier.self is DrawMetadataModifier.Type)
    {
      return role
    }
    // The content carrier of a composed modifier hides its base type. The
    // role still knows whether the base contributes a source of rows.
    if Modifier.self is any PerElementViewModifier.Type,
      role.hasRowSource || viewDistributesElements(Content.self, forTransition: false)
    {
      return role
    }
    return .row
  }
}

extension ViewModifierContent: CollectionContentView {
  /// Outside a walk the mark is already past the modifier, which is how the
  /// collection knows that the content is structure.
  static var collectionContentRole: CollectionContentRole {
    CollectionContentWalk.modifierContents.last
      ?? .init(isStructure: true, hasRowSource: true)
  }
}
