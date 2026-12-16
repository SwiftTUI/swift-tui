public import SwiftTUICore

/// Identifies a value in a custom animation's state and supplies its initial value.
public protocol AnimationStateKey {
  associatedtype Value: Sendable
  static var defaultValue: Value { get }
}

/// Keyed storage for custom animation state.
public struct AnimationState: Sendable {
  private var storage: [String: any AnySendableValue] = [:]

  private var keyedValues: [ObjectIdentifier: any AnySendableValue] = [:]

  public init() {}

  /// Reads the key's default until the animation writes a value.
  public subscript<Key: AnimationStateKey>(_ key: Key.Type) -> Key.Value {
    get {
      guard let box = keyedValues[ObjectIdentifier(key)] as? TypedValue<Key.Value> else {
        return Key.defaultValue
      }
      return box.value
    }
    set { keyedValues[ObjectIdentifier(key)] = TypedValue(value: newValue) }
  }

  @available(*, deprecated, message: "Use an AnimationStateKey metatype.")
  public subscript<T: Sendable>(key: String, as type: T.Type = T.self) -> T? {
    get { (storage[key] as? TypedValue<T>)?.value }
    set {
      if let newValue {
        storage[key] = TypedValue(value: newValue)
      } else {
        storage.removeValue(forKey: key)
      }
    }
  }
}

private protocol AnySendableValue: Sendable {}

private struct TypedValue<T: Sendable>: AnySendableValue {
  let value: T
}

/// Snapshot of environment state available to custom animations.
public struct AnimationEnvironmentSnapshot: Sendable {
  public init() {}
}

/// Context provided to custom animation implementations.
public struct AnimationContext<Value: VectorArithmetic>: Sendable {
  public var state: AnimationState
  public var environment: AnimationEnvironmentSnapshot

  public init(
    state: AnimationState = .init(),
    environment: AnimationEnvironmentSnapshot = .init()
  ) {
    self.state = state
    self.environment = environment
  }
}

/// Protocol for user-defined animation curves.
public protocol CustomAnimation: Hashable, Sendable {
  /// Returns the animated value at the given time, or `nil` if complete.
  func animate<V: VectorArithmetic>(
    value: V, time: Duration, context: inout AnimationContext<V>
  ) -> V?

  /// Whether to inherit the previous animation's state on retarget.
  ///
  /// The context contains the state after sampling the interrupted curve.
  /// Return `true` to keep this state, including changes you make here.
  /// Returning `false` (the default) starts with fresh state. In either
  /// case the new curve starts at the value on screen.
  func shouldMerge<V: VectorArithmetic>(
    previous: Animation, value: V, time: Duration,
    context: inout AnimationContext<V>
  ) -> Bool

  /// Returns the curve's current velocity, if known.
  ///
  /// When retargeting a property or an `Animatable` body, SwiftTUI queries
  /// the interrupted custom curve but does not seed the replacement with
  /// this velocity. A merging custom curve can carry momentum in
  /// ``AnimationContext/state``.
  func velocity<V: VectorArithmetic>(
    value: V, time: Duration, context: AnimationContext<V>
  ) -> V?
}

extension CustomAnimation {
  public func shouldMerge<V: VectorArithmetic>(
    previous: Animation, value: V, time: Duration,
    context: inout AnimationContext<V>
  ) -> Bool { false }

  public func velocity<V: VectorArithmetic>(
    value: V, time: Duration, context: AnimationContext<V>
  ) -> V? { nil }
}
