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
// condition, a view whose body is one of those, and the modifiers that leave
// the number of views as it is. Every other view is a row. It resolves at
// once, without the mark, and its lifecycle follows the window and not the
// resolve.

/// What a view is in the content of a collection, as its type tells.
package struct CollectionContentRole: Equatable, Sendable {
  /// Whether the view only arranges other views, and is no row itself.
  package var isStructure: Bool
  /// Whether a `ForEach` or an outline is among the views it arranges.
  package var hasRowSource: Bool
  /// Whether the view can stand for a `Section`, or hides its type.
  package var mayBeSection: Bool

  package static let row = Self(isStructure: false, hasRowSource: false, mayBeSection: false)

  /// Whether a collection with this content realizes its rows on demand. One
  /// with sections resolves all of them.
  package var realizesRowsOnDemand: Bool { hasRowSource && !mayBeSection }

  /// The role of a view that arranges others, from the roles of those.
  package static func arranging(_ roles: Self...) -> Self {
    .arranging(roles)
  }

  package static func arranging(_ roles: [Self]) -> Self {
    Self(
      isStructure: true, hasRowSource: roles.contains(where: \.hasRowSource),
      mayBeSection: roles.contains(where: \.mayBeSection))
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
    .init(
      isStructure: true, hasRowSource: true,
      mayBeSection: SwiftTUIViews.collectionContentRole(of: Content.self).mayBeSection)
  }
}

extension OutlineGroup: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    .init(isStructure: true, hasRowSource: true, mayBeSection: false)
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
    .init(isStructure: false, hasRowSource: false, mayBeSection: true)
  }
}

extension AnyView: CollectionContentView {
  static var collectionContentRole: CollectionContentRole {
    .init(isStructure: false, hasRowSource: false, mayBeSection: true)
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

extension AppearLifecycleModifier: StructurePreservingModifier {}
extension DisappearLifecycleModifier: StructurePreservingModifier {}
extension ChangeLifecycleModifier: StructurePreservingModifier {}
extension TaskLifecycleModifier: StructurePreservingModifier {}
extension ValueAnimationModifier: StructurePreservingModifier {}
extension ValueTransactionModifier: StructurePreservingModifier {}
extension TransactionModifier: StructurePreservingModifier {}

extension ModifiedContent: CollectionContentView where Content: View, Modifier: ViewModifier {
  static var collectionContentRole: CollectionContentRole {
    var role = SwiftTUIViews.collectionContentRole(of: Content.self)
    guard role != .row else { return role }
    if Modifier.Body.self != Never.self {
      CollectionContentWalk.modifierContents.append(role)
      defer { CollectionContentWalk.modifierContents.removeLast() }
      return SwiftTUIViews.collectionContentRole(of: Modifier.Body.self)
    }
    if Modifier.self is any ContextEditingPrimitiveViewModifier.Type
      || Modifier.self is any StructurePreservingModifier.Type
    {
      return role
    }
    // A transition registers each view its content resolves to, and a source
    // of rows has not resolved one.
    if Modifier.self is any PerElementViewModifier.Type,
      !(Modifier.self is TransitionRegistrationModifier.Type),
      viewDistributesElements(Content.self, forTransition: false)
    {
      return role
    }
    role.isStructure = false
    role.hasRowSource = false
    return role
  }
}

extension ViewModifierContent: CollectionContentView {
  /// Outside a walk the mark is already past the modifier, which is how the
  /// collection knows that the content is structure.
  static var collectionContentRole: CollectionContentRole {
    CollectionContentWalk.modifierContents.last
      ?? .init(isStructure: true, hasRowSource: true, mayBeSection: false)
  }
}
