import SwiftTUICore

/// A key for a value a child supplies to its immediate container.
///
/// Layout can run on a worker, so the value must be safe to send to it.
public protocol ContainerValueKey {
  associatedtype Value: Sendable

  /// The value for a child that didn't write this key.
  static var defaultValue: Value { get }
}

/// The values a single child makes available to its enclosing layout.
///
/// Define a key and expose it through a writable computed property:
///
/// ```swift
/// private enum IndentKey: ContainerValueKey {
///   static let defaultValue = 0
/// }
///
/// extension ContainerValues {
///   var indent: Int {
///     get { self[IndentKey.self] }
///     set { self[IndentKey.self] = newValue }
///   }
/// }
/// ```
///
/// Apply `Text("Title").containerValue(\.indent, 2)` and read
/// `subview.containerValues.indent` in a custom ``Layout``. Each sibling has
/// its own values. An enclosing stack or custom layout starts a new scope,
/// even if it has only one child. Values neither descend through the tree
/// like ``EnvironmentValues`` nor reduce up the tree like a ``PreferenceKey``.
public struct ContainerValues: Sendable {
  private var storage: [ObjectIdentifier: any Sendable] = [:]

  /// Creates a collection that returns each key's default value.
  public init() {}

  /// Reads or writes the entry identified by the key's type.
  public subscript<Key: ContainerValueKey>(key: Key.Type) -> Key.Value {
    get {
      guard let value = storage[ObjectIdentifier(key)] else { return Key.defaultValue }
      return (value as? Key.Value) ?? Key.defaultValue
    }
    set { storage[ObjectIdentifier(key)] = newValue as any Sendable }
  }
}

extension View {
  /// Supplies a value to the layout that arranges this view.
  ///
  /// A group supplies the value to each emitted child. Geometry modifiers
  /// like padding preserve it. When two modifiers set the same field, the
  /// one closest to the child wins. Separate fields of a value can be set
  /// independently, for example `\.position.x` and `\.position.y`.
  public func containerValue<Value: Sendable>(
    _ keyPath: any WritableKeyPath<ContainerValues, Value> & Sendable,
    _ value: Value
  ) -> some View {
    modifier(ContainerValueModifier(keyPath: keyPath, value: value))
  }
}

// Keep the writes on the node that authored them. A child can update behind
// a retained wrapper. Copying its entries onto that wrapper would lose the
// update. Storing the writes in layout metadata also makes them participate
// in measurement and placement invalidation like other opaque layout values.
private struct ContainerValueWrites: Sendable {
  var writes: [@Sendable (inout ContainerValues) -> Void] = []

  static func read(from metadata: LayoutMetadata) -> Self {
    metadata.layoutValue(for: ObjectIdentifier(Self.self)) ?? Self()
  }

  func store(in metadata: inout LayoutMetadata) {
    metadata = metadata.settingLayoutValue(
      self, for: ObjectIdentifier(Self.self),
      debugName: "ContainerValues", debugValue: "\(writes.count) writes")
  }
}

private struct ContainerValueModifier<Value: Sendable>: PerElementViewModifier {
  let keyPath: any WritableKeyPath<ContainerValues, Value> & Sendable
  let value: Value

  func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>, in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    content.resolveWork(in: context).map { completed in
      var node = completed
      var entries = ContainerValueWrites.read(from: node.layoutMetadata)
      entries.writes.append { [keyPath, value] values in
        values[keyPath: keyPath] = value
      }
      entries.store(in: &node.layoutMetadata)
      return [node]
    }
  }
}

extension ResolvedNode {
  var containerValues: ContainerValues {
    var values = ContainerValues()
    var node = self
    while true {
      // Resolve completed inner modifiers first. Replay outer to inner
      // so a nested key path can change just one field of an outer value.
      let entries = ContainerValueWrites.read(from: node.layoutMetadata)
      for write in entries.writes.reversed() {
        write(&values)
      }

      let index: Int
      switch node.layoutBehavior {
      case .padding, .safeAreaIgnoring, .safeAreaInset, .border, .frame, .flexibleFrame,
        .position, .offset:
        index = 0
      case .decoration(let primaryIndex, _):
        index = primaryIndex
      case .intrinsic where node.isTransitionContentBoundary:
        index = 0
      case .intrinsic, .stack, .lazyStack, .overlay, .viewThatFits, .custom:
        return values
      }
      guard node.children.indices.contains(index) else { return values }
      node = node.children[index]
    }
  }
}
