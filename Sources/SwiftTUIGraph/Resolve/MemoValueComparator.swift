/// Value-equality for view values across frames, for memoized-body reuse.
///
/// There are **two comparators that MUST stay consistent**:
///
/// 1. ``compareForReuse(_:_:)`` in `MemoComparisonPlan.swift` — the
///    **production** gate. It dispatches on a per-type plan built once
///    (`Equatable`, POD byte compare, field plans) and returns `nil` for a
///    value it cannot judge (so the gate skips it). Its `Equatable` tier, and
///    its path for a value with no cached plan, is
///    ``compareForReuseEquatableTier(_:_:)``: `.equal`/`.changed` via the view
///    value's own `==`, and `nil` for a non-`Equatable` value. Framework
///    containers (`VStack`/`HStack`/`ForEach`, none `Equatable`) are never
///    reflected over per compare — the A/B evidence (doc 003) is decisive
///    that reflecting every container regresses `resolve_ms`.
/// 2. ``diagnosticReflectiveCompare(_:_:)`` and its `Mirror` helpers — the
///    reflective diagnostic comparator. It exists *solely* for the sampled
///    `MemoSkipTrace` shadow oracle and the comparator unit tests; production
///    memo reuse never calls it. It models SwiftUI's input-equality with an
///    `Equatable` fast-path → reference identity → field-wise `Mirror` →
///    `.blocked` for closures/`AnyView`/opaque leaves, to measure the
///    *reflective addressable* population the production gate deliberately
///    declines.
///
/// **Invariant:** for any pair of values both comparators can judge, they must
/// agree on `.equal` — the oracle is only meaningful if it verifies the same
/// equality the gate trusts. The shared `Equatable` fast path (``openEquatable``)
/// guarantees this for `Equatable` values. Do not give the reflective path a
/// production reuse caller, and do not let the two diverge on `Equatable` values.
/// The plan tiers beyond `Equatable` are equal-or-stricter than the reflective
/// diagnostic (padding may false-*unequal*; never false-equal), so the
/// agree-on-`.equal` invariant extends to them. Per-compare `Mirror` reflection
/// stays diagnostic-only, because `Mirror` allocates for each value that it
/// reflects.
package enum MemoComparison: Equatable {
  case equal
  case changed
  case blocked(MemoBlockReason)
}

package enum MemoBlockReason: String, Equatable, Sendable {
  case closure
  case anyView
  case existential
}

// `@MainActor`: comparison runs only during resolve (main actor), and this lets
// the `Equatable` fast path call a `@MainActor`-isolated `==` — which views need,
// since a view value's stored content is itself main-actor-isolated (e.g.
// ``EquatableView``'s `content`).
@MainActor
package enum MemoValueComparator {
  /// The `Equatable` tier of the production memo gate's ``compareForReuse(_:_:)``,
  /// and its path for a value with no cached plan: returns `.equal`/`.changed`
  /// for an `Equatable` value via its `==`, and `nil` for a non-`Equatable`
  /// value — signalling the gate to *skip* the node rather than pay the
  /// reflective ``diagnosticReflectiveCompare(_:_:)`` cost (kept
  /// diagnostic-only; see the type doc).
  package static func compareForReuseEquatableTier(_ lhs: Any, _ rhs: Any) -> MemoComparison? {
    guard type(of: lhs) == type(of: rhs) else {
      return .changed
    }
    guard let equatable = lhs as? any Equatable else {
      return nil
    }
    return openEquatable(equatable, rhs) ? .equal : .changed
  }

  /// The implicit-existential-opening trampoline (Swift 5.7+): binds `T` to the
  /// existential's concrete type so the `==` is type-safe. Mirrors
  /// `StateSlot.makeEquatableComparatorImpl`. Shared by the production
  /// ``compareForReuseEquatableTier(_:_:)`` and diagnostic
  /// ``diagnosticReflectiveCompare(_:_:)``.
  ///
  /// May dispatch to a `@MainActor`-isolated `==` (e.g. ``EquatableView``'s,
  /// whose `content` is a main-actor `View` value). Because the conformance is
  /// laundered through `Any`, strict concurrency cannot prove the caller's
  /// isolation here — which is why the whole comparator is `@MainActor`. Do NOT
  /// make this (or `compareForReuseEquatableTier`) callable from a nonisolated context.
  private static func openEquatable(_ lhs: any Equatable, _ rhs: Any) -> Bool {
    func compare<T: Equatable>(_ l: T) -> Bool {
      guard let r = rhs as? T else { return false }
      return l == r
    }
    return compare(lhs)
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Reflective diagnostic comparator. Used solely by the sampled `MemoSkipTrace`
  // shadow oracle and the comparator unit tests — production reuse goes through
  // `compareForReuse`. MUST agree with `compareForReuseEquatableTier` on `.equal`
  // for `Equatable` values (the shared `openEquatable` fast path guarantees this).
  // ─────────────────────────────────────────────────────────────────────────

  /// Compares two view values that are expected to be the same concrete type.
  package static func diagnosticReflectiveCompare(_ lhs: Any, _ rhs: Any) -> MemoComparison {
    // A type change is a structural change. (Should not happen for the same
    // node across frames, but stay total.)
    guard type(of: lhs) == type(of: rhs) else {
      return .changed
    }

    // 1. Equatable fast path.
    if let equatable = lhs as? any Equatable {
      return openEquatable(equatable, rhs) ? .equal : .changed
    }

    // A carrier's erased implementation is not its authored input. Use
    // the same forwarded witness the production plan trusts.
    if let carrier = lhs as? any ForwardedMemoValue {
      return carrier.compareMemoInputs(to: rhs) ?? .blocked(.existential)
    }

    // 2. Reference types: identity compare. Mutation of an `@Observable` model
    //    is caught by the dependency gate, not the value compare.
    if type(of: lhs) is AnyClass {
      let lhsObject = lhs as AnyObject
      let rhsObject = rhs as AnyObject
      return ObjectIdentifier(lhsObject) == ObjectIdentifier(rhsObject)
        ? .equal : .changed
    }

    // 3 / 4. Structural descent (or a blocked leaf).
    return compareStructurally(lhs, rhs)
  }

  private static func compareStructurally(_ lhs: Any, _ rhs: Any) -> MemoComparison {
    let lhsMirror = Mirror(reflecting: lhs)
    let rhsMirror = Mirror(reflecting: rhs)

    // `AnyView` and other erasing wrappers expose a payload the comparator
    // cannot open — treat as blocked (the escape-hatch population).
    if isErasingWrapper(type(of: lhs)) {
      return .blocked(.anyView)
    }

    // Enums need case-aware comparison: the generic field-wise descent below
    // ignores child *labels*, but for an enum the single child's label IS the
    // case name — so `.loaded(x)` and `.failed(x)` would otherwise false-equal.
    // (`Equatable` enums never reach here; they take the fast path in
    // `diagnosticReflectiveCompare`.)
    if lhsMirror.displayStyle == .enum {
      return compareEnumCase(lhsMirror, rhsMirror)
    }

    // A non-Equatable, non-class, non-enum value with no children is either a
    // genuinely empty value type (struct / tuple — a single inhabitant, so two
    // instances are equivalent) or an opaque/function leaf there is nothing to
    // compare (treat as blocked).
    if lhsMirror.children.isEmpty {
      switch lhsMirror.displayStyle {
      case .struct, .tuple:
        return .equal
      case .none:
        return .blocked(.closure)
      default:
        return .blocked(.existential)
      }
    }

    // Field count mismatch ⇒ structural change (e.g. enum case change).
    guard lhsMirror.children.count == rhsMirror.children.count else {
      return .changed
    }

    var result: MemoComparison = .equal
    for (lhsChild, rhsChild) in zip(lhsMirror.children, rhsMirror.children) {
      // Only graph-slot-only property-wrapper storage is safe to omit.
      // Binding closures, authored model references/key paths, and custom
      // wrapper configuration remain part of the value comparison.
      if let label = lhsChild.label, label.hasPrefix("_"),
        rhsChild.label == label,
        lhsChild.value is any DynamicPropertyMemoStorageOnly,
        rhsChild.value is any DynamicPropertyMemoStorageOnly,
        type(of: lhsChild.value) == type(of: rhsChild.value)
      {
        continue
      }
      switch diagnosticReflectiveCompare(lhsChild.value, rhsChild.value) {
      case .equal:
        continue
      case .changed:
        return .changed
      case .blocked(let reason):
        // Remember the block but keep scanning: a later field may prove the
        // value actually changed, which is the stronger signal.
        result = .blocked(reason)
      }
    }
    return result
  }

  /// Case-aware comparison for a non-`Equatable` enum. `Mirror` reflects a
  /// payload case as a single child whose `label` is the case name and whose
  /// `value` is the associated value (grouped into a tuple when there are
  /// several); a no-payload case reflects to zero children.
  ///
  /// - Different child *arity* => different case (e.g. `.loading` vs `.loaded(x)`).
  /// - Both empty => two no-payload cases with no recoverable discriminator
  ///   (`Mirror` does not expose a no-payload case's name). We cannot tell
  ///   `.collapsed` from `.expanded`, so deny reuse — conservative and sound.
  ///   Authors regain precision by making the enum `Equatable` (fast path).
  /// - Matching arity with payload => compare the case-name labels, then recurse
  ///   on the associated value(s).
  private static func compareEnumCase(_ lhsMirror: Mirror, _ rhsMirror: Mirror) -> MemoComparison {
    let lhsChildren = Array(lhsMirror.children)
    let rhsChildren = Array(rhsMirror.children)
    guard lhsChildren.count == rhsChildren.count else {
      return .changed
    }
    guard !lhsChildren.isEmpty else {
      return .changed
    }
    var result: MemoComparison = .equal
    for (lhsChild, rhsChild) in zip(lhsChildren, rhsChildren) {
      guard lhsChild.label == rhsChild.label else {
        return .changed
      }
      switch diagnosticReflectiveCompare(lhsChild.value, rhsChild.value) {
      case .equal:
        continue
      case .changed:
        return .changed
      case .blocked(let reason):
        result = .blocked(reason)
      }
    }
    return result
  }

}
