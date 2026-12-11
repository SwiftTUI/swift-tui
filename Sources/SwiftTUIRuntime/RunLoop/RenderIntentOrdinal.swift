/// The run loop's number for one acquired frame intent: each frame that the
/// frame driver acquires from the scheduler takes the next ordinal.
///
/// This is not a `RenderGeneration`. The renderer gives a generation to each
/// render pass, and one intent can take several passes (focus convergence, an
/// abandoned head). The two counters have different owners and move at
/// different rates. They have different types, so that the compiler refuses to
/// compare one with the other or to assign one to the other.
package struct RenderIntentOrdinal: Comparable, Hashable, Sendable {
  package var rawValue: UInt64

  package init(rawValue: UInt64) {
    self.rawValue = rawValue
  }

  /// The ordinal of the next acquired frame intent. Wraps at the top of the
  /// range.
  package var next: Self {
    Self(rawValue: rawValue &+ 1)
  }

  package static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

extension RenderIntentOrdinal: ExpressibleByIntegerLiteral {
  package init(integerLiteral value: UInt64) {
    rawValue = value
  }
}

extension RenderIntentOrdinal: CustomStringConvertible {
  package var description: String {
    String(rawValue)
  }
}
