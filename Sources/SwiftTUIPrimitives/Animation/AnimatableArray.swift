/// Variable-length animatable storage for compound values that have no fixed size at the type level.
/// An array of ``Gradient`` stops is one example.
///
/// The empty array is the dimension-independent additive identity, so
/// generic zero tangents preserve the shape of nonempty vectors. Arithmetic
/// between two nonempty operands requires equal element counts; mismatched
/// counts return the empty zero. At animation sites, a change of count
/// (including a change to or from empty) presents the new value immediately.
/// This applies recursively to arrays and pairs containing this array.
public struct AnimatableArray<Element: VectorArithmetic & Sendable>:
  VectorArithmetic, Sendable
{
  public var elements: [Element]

  public init(_ elements: [Element]) {
    self.elements = elements
  }

  public static var zero: Self { .init([]) }

  /// Returns `true` when this array and `other` have matching counts,
  /// including the counts of arrays nested in elements or pairs.
  public func isInterpolable(to other: Self) -> Bool {
    guard elements.count == other.elements.count else { return false }
    guard Element.self is any VariableStructureVector.Type else { return true }
    return zip(elements, other.elements).allSatisfy { vectorStructuresMatch($0, $1) }
  }

  public static func + (lhs: Self, rhs: Self) -> Self {
    if lhs.elements.isEmpty { return rhs }
    if rhs.elements.isEmpty { return lhs }
    guard lhs.elements.count == rhs.elements.count else {
      return .init([])
    }
    var result: [Element] = []
    result.reserveCapacity(lhs.elements.count)
    for i in lhs.elements.indices {
      result.append(lhs.elements[i] + rhs.elements[i])
    }
    return .init(result)
  }

  public static func - (lhs: Self, rhs: Self) -> Self {
    if rhs.elements.isEmpty { return lhs }
    if lhs.elements.isEmpty { return .init(rhs.elements.map { .zero - $0 }) }
    guard lhs.elements.count == rhs.elements.count else {
      return .init([])
    }
    var result: [Element] = []
    result.reserveCapacity(lhs.elements.count)
    for i in lhs.elements.indices {
      result.append(lhs.elements[i] - rhs.elements[i])
    }
    return .init(result)
  }

  public static func += (lhs: inout Self, rhs: Self) {
    lhs = lhs + rhs
  }

  public static func -= (lhs: inout Self, rhs: Self) {
    lhs = lhs - rhs
  }

  public mutating func scale(by rhs: Double) {
    for i in elements.indices {
      elements[i].scale(by: rhs)
    }
  }

  public var magnitudeSquared: Double {
    elements.reduce(0) { $0 + $1.magnitudeSquared }
  }
}

/// Built-in variable-length data declares the shape required by interpolation.
/// Fixed-dimensional vectors take the arithmetic path without inspecting elements.
package protocol VariableStructureVector: VectorArithmetic {
  func isInterpolable(to other: Self) -> Bool
}

extension AnimatableArray: VariableStructureVector {}

extension AnimatablePair: VariableStructureVector {
  package func isInterpolable(to other: Self) -> Bool {
    vectorStructuresMatch(first, other.first) && vectorStructuresMatch(second, other.second)
  }
}

package func vectorStructuresMatch<V: VectorArithmetic>(_ lhs: V, _ rhs: V) -> Bool {
  guard let lhs = lhs as? any VariableStructureVector else { return true }
  func matches<S: VariableStructureVector>(_ lhs: S) -> Bool {
    guard let rhs = rhs as? S else { return false }
    return lhs.isInterpolable(to: rhs)
  }
  return matches(lhs)
}
