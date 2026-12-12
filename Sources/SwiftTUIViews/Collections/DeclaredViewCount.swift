/// How many views a view declares to the container it is written in, as far
/// as its type tells.
///
/// A collection makes one row of each view an element declares. It realizes
/// its rows on demand only when that number is the same for each element:
/// otherwise the place of a row depends on the elements before it, and each of
/// them has to be resolved first.
package enum DeclaredViewCount: Hashable, Sendable {
  case fixed(Int)
  /// The value decides, or the type does not tell.
  case varies

  var fixedCount: Int? {
    guard case .fixed(let count) = self else { return nil }
    return count
  }

  package static func + (lhs: Self, rhs: Self) -> Self {
    guard case .fixed(let lhs) = lhs, case .fixed(let rhs) = rhs else { return .varies }
    return .fixed(lhs + rhs)
  }
}

/// A view that does not stand for exactly one view.
@MainActor
protocol DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount { get }
}

/// The number of views that a view of type `V` declares. A view that arranges
/// no others declares itself, and a view with a body declares what its body
/// declares.
@MainActor
package func declaredViewCount<V: View>(of type: V.Type) -> DeclaredViewCount {
  let key = ObjectIdentifier(type)
  if let cached = DeclaredViewCountWalk.cache[key] { return cached }
  // A body that holds a view of its own type can only end through a condition.
  guard DeclaredViewCountWalk.entered.insert(key).inserted else { return .varies }
  defer { DeclaredViewCountWalk.entered.remove(key) }
  let count: DeclaredViewCount
  if let counting = type as? any DeclaredViewCounting.Type {
    count = counting.declaredViewCount
  } else if V.Body.self != Never.self {
    count = declaredViewCount(of: V.Body.self)
  } else {
    count = .fixed(1)
  }
  if DeclaredViewCountWalk.entered.count == 1 { DeclaredViewCountWalk.cache[key] = count }
  return count
}

/// The types ``declaredViewCount(of:)`` has read, and is reading.
@MainActor
private enum DeclaredViewCountWalk {
  static var entered: Set<ObjectIdentifier> = []
  static var cache: [ObjectIdentifier: DeclaredViewCount] = [:]
}

extension EmptyView: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount { .fixed(0) }
}

extension TupleView: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount {
    var count = DeclaredViewCount.fixed(0)
    for child in repeat (each Content).self {
      count = count + SwiftTUIViews.declaredViewCount(of: child)
    }
    return count
  }
}

extension Group: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount {
    SwiftTUIViews.declaredViewCount(of: Content.self)
  }
}

extension ConditionalContent: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount {
    let count = SwiftTUIViews.declaredViewCount(of: TrueContent.self)
    return count == SwiftTUIViews.declaredViewCount(of: FalseContent.self) ? count : .varies
  }
}

extension VariadicView: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount { .varies }
}

extension ForEach: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount { .varies }
}

extension OutlineGroup: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount { .varies }
}

extension Section: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount { .varies }
}

extension CapturedSubviewSequenceView: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount { .varies }
}

extension ScopedContentPayloadGroupView: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount { .varies }
}

extension AnyView: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount { .varies }
}

extension EquatableView: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount {
    SwiftTUIViews.declaredViewCount(of: Content.self)
  }
}

extension EnvironmentReader: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount {
    SwiftTUIViews.declaredViewCount(of: Content.self)
  }
}

extension ScopedBuilder: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount {
    SwiftTUIViews.declaredViewCount(of: Output.self)
  }
}

extension PlaceholderContentView: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount {
    SwiftTUIViews.declaredViewCount(of: Base.self)
  }
}

extension ScopedTransactionContent: DeclaredViewCounting {
  static var declaredViewCount: DeclaredViewCount {
    guard SwiftTUIViews.declaredViewCount(of: Base.self) == .fixed(1) else { return .varies }
    return SwiftTUIViews.declaredViewCount(of: Content.self)
  }
}

extension ModifiedContent: DeclaredViewCounting where Content: View, Modifier: ViewModifier {
  static var declaredViewCount: DeclaredViewCount {
    let count = SwiftTUIViews.declaredViewCount(of: Content.self)
    if Modifier.self is any PerElementViewModifier.Type
      || Modifier.self is any ContextEditingPrimitiveViewModifier.Type
      || Modifier.self is any StructurePreservingModifier.Type
    {
      return count
    }
    // Any other modifier wraps its content in one view. What it makes of
    // content that is not one view is the modifier's own rule.
    guard count == .fixed(1) else { return .varies }
    guard Modifier.Body.self != Never.self else { return count }
    return SwiftTUIViews.declaredViewCount(of: Modifier.Body.self)
  }
}
