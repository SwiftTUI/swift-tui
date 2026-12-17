/// Whether a state slot is part of the persistent value state that a lazy
/// container may carry while its payload is dormant.
///
/// Transient is the conservative default. Runtime registrations, dependency
/// edges, and lifecycle bookkeeping live outside state slots altogether; the
/// default also keeps gesture values, animation baselines, and control chrome
/// scratch out of a dormant archive unless their owning subsystem explicitly
/// certifies otherwise.
package enum DormantStateSlotPolicy: Equatable, Sendable {
  case transient
  case persistent
  /// Authored state owns its model references independently of live effects.
  case owned

  package var survivesDormancy: Bool { self != .transient }
}

/// Resolve-time provenance for a slot's first materialization. A slot keeps
/// the policy it was born with across later writes, so an imperative write
/// outside the wrapper's resolve scope cannot accidentally reclassify it.
package enum DormantStateSlotPolicyScope {
  @TaskLocal package static var current: DormantStateSlotPolicy = .transient
}

@MainActor
package func withPersistentDormantStateSlot<Result>(
  _ body: () throws -> Result
) rethrows -> Result {
  try DormantStateSlotPolicyScope.$current.withValue(.persistent, operation: body)
}

@MainActor
package func withTransientDormantStateSlot<Result>(
  _ body: () throws -> Result
) rethrows -> Result {
  try DormantStateSlotPolicyScope.$current.withValue(.transient, operation: body)
}

@MainActor
package func withOwnedDormantStateSlot<Result>(
  _ body: () throws -> Result
) rethrows -> Result {
  try DormantStateSlotPolicyScope.$current.withValue(.owned, operation: body)
}

/// Detached state ownership, without the slot's comparator or live graph owner.
/// Authored model references remain shared across archive/checkpoint copies;
/// rollback restores ownership and slot replacement, not a model's internals.
package struct ArchivedStateSlot {
  fileprivate var value: Any
  fileprivate var valueType: Any.Type
  fileprivate var policy: DormantStateSlotPolicy = .persistent
}

/// Framework containers project live storage into detached state envelopes.
package protocol DormantStateProjecting {
  @MainActor func dormantStateProjection() -> Self?
}

/// A persistent value that carries runtime intent and must re-arm it when a
/// dormant archive restores it, rather than come back as a settled value.
/// `@FocusState` storage is the case: a focused value that returns without a
/// request is overwritten by focus sync, because runtime focus left with the
/// departing content (STUI-1308).
package protocol DormantStateReactivating {
  @MainActor func reactivatedAfterDormancy() -> Self
}

extension ArchivedStateSlot {
  /// The slot that a dormant restore installs: a reactivating value re-arms
  /// its intent, every other value is restored as archived.
  @MainActor package func reactivatedAfterDormancy() -> Self {
    guard let reactivating = value as? any DormantStateReactivating else {
      return self
    }
    var copy = self
    copy.value = reactivating.reactivatedAfterDormancy()
    return copy
  }
}

extension Optional: DormantStateProjecting where Wrapped: DormantStateProjecting {
  package func dormantStateProjection() -> Self? {
    switch self {
    case .none: return .some(.none)
    case .some(let value):
      guard let projected = value.dormantStateProjection() else { return nil }
      return .some(.some(projected))
    }
  }
}

/// Identity of one stored value, independent of its `Equatable` semantics.
/// Copies/checkpoints retain the token; every store creates a fresh token, so
/// restoring a checkpoint and then writing cannot collide with a discarded
/// branch. This certifies replacement of the value, not mutations of referents.
package final class StateValueIdentity: Sendable {
  package init() {}
}

/// Framework-owned value types whose observable contents can only change by
/// replacing the slot. Every field must have value semantics recursively.
package protocol MemoReplacementValue: Sendable {}

/// An opt-in witness for framework-owned, transient reference state. A
/// conformer must change its token on every mutation that can affect a
/// resolved view, or return nil while the value cannot be certified.
@MainActor
package protocol MemoVersionedState: AnyObject {
  var memoReadVersion: StateValueIdentity? { get }
}

package struct AnyStateSlot {
  private enum Storage {
    case uninitialized
    case value(Any, Any.Type, (Any, Any) -> Bool)
  }

  private var storage: Storage
  package private(set) var valueIdentity = StateValueIdentity()
  package let dormantPolicy: DormantStateSlotPolicy
  private var supportsMemoRead = false

  /// Built-in scalars and audited framework values have replacement semantics
  /// independent of author-supplied equality. A transient reference must
  /// certify its own reads and may decline reuse at any time.
  @MainActor
  package var memoReadVersion: StateValueIdentity? {
    if supportsMemoRead { return valueIdentity }
    guard dormantPolicy == .transient, case .value(let value, let type, _) = storage,
      type is any MemoVersionedState.Type, let state = value as? any MemoVersionedState
    else { return nil }
    return state.memoReadVersion
  }

  private static func supportsMemoRead(_ type: Any.Type) -> Bool {
    // Exact metatypes avoid Foundation reference-to-scalar bridging casts.
    type == Bool.self || type == Int.self || type == Int8.self || type == Int16.self
      || type == Int32.self || type == Int64.self || type == UInt.self || type == UInt8.self
      || type == UInt16.self || type == UInt32.self || type == UInt64.self
      || type == Float.self || type == Double.self || type == String.self
      || type == String?.self
      || type is any MemoReplacementValue.Type
  }

  package init() {
    storage = .uninitialized
    dormantPolicy = DormantStateSlotPolicyScope.current
  }

  /// Creates an initialized slot. If `T` conforms to `Equatable` at
  /// runtime, the slot stores a type-safe equality comparator so later
  /// `set(_:)` calls can report `didChange` correctly. Otherwise the
  /// comparator conservatively reports every write as a change.
  ///
  /// Historically this type had both an `init<T>` and an
  /// `init<T: Equatable>` overload, but the Equatable overload was
  /// unreachable from most callers (including `initializeIfNeeded` and
  /// `set`) because Swift resolves overloads based on statically-known
  /// constraints. Every slot silently ended up with the always-false
  /// comparator, which in turn caused `setStateSlot` to treat every
  /// write as a change — a latent source of spurious invalidations
  /// (notably: `@GestureState` reset-on-teardown writing the same seed
  /// value to a slot whose previous value was already seed would still
  /// dirty the view and schedule another frame, producing an infinite
  /// resolve loop). The fix: detect Equatable via `any Equatable`
  /// existential opening at init time and build the right comparator
  /// regardless of static constraint context.
  package init<T>(_ value: T) {
    storage = Self.makeStorage(value: value, valueType: T.self)
    dormantPolicy = DormantStateSlotPolicyScope.current
    supportsMemoRead = Self.supportsMemoRead(T.self)
  }

  package init(restoringDormant archived: ArchivedStateSlot) {
    storage = Self.makeStorage(value: archived.value, valueType: archived.valueType)
    dormantPolicy = archived.policy
    supportsMemoRead = Self.supportsMemoRead(archived.valueType)
  }

  private static func makeStorage<T>(
    value: T,
    valueType: Any.Type
  ) -> Storage {
    if let equatable = value as? any Equatable {
      return .value(value, valueType, makeEquatableComparator(equatable))
    }
    return .value(value, valueType, { _, _ in false })
  }

  /// Accepts an `any Equatable` existential and returns a comparator
  /// closure bound to the existential's concrete static type via
  /// Swift's implicit existential opening.
  private static func makeEquatableComparator(
    _ sample: any Equatable
  ) -> (Any, Any) -> Bool {
    return makeEquatableComparatorImpl(sample)
  }

  /// The implicit-existential-opening trampoline: when called with an
  /// `any Equatable` argument, Swift 5.7+ binds `T` to the concrete
  /// underlying type, so the returned closure captures a proper
  /// type-safe `==`.
  private static func makeEquatableComparatorImpl<T: Equatable>(
    _ sample: T
  ) -> (Any, Any) -> Bool {
    return { lhs, rhs in
      guard let l = lhs as? T, let r = rhs as? T else {
        return false
      }
      return l == r
    }
  }

  package func stores<T>(_ type: T.Type) -> Bool {
    guard case .value(_, let valueType, _) = storage else {
      return false
    }
    return valueType == T.self
  }

  /// Whether the slot has been given a value. A fresh slot is uninitialized
  /// until its first store; distinguishing the two lets callers store into an
  /// empty slot while leaving a foreign-typed occupant untouched.
  package var isInitialized: Bool {
    if case .value = storage {
      return true
    }
    return false
  }

  package var storedTypeDescription: String {
    switch storage {
    case .uninitialized:
      return "uninitialized"
    case .value(_, let valueType, _):
      return String(reflecting: valueType)
    }
  }

  /// Detach through Codable; never retain old generation values or metadata.
  package func hotReloadValue() throws -> SnapshotValue {
    guard dormantPolicy.survivesDormancy else {
      throw HotReloadSlotCaptureError.transientRuntimeState
    }
    guard case .value(let value, let type, _) = storage,
      type is any Decodable.Type, let encodable = value as? any Encodable
    else { throw HotReloadSlotCaptureError.notCodable }
    return try SnapshotCoding.encode(encodable, limits: .hotReload)
  }

  @MainActor package func hotReloadNestedArchives() -> [DormantStateArchive] {
    guard case .value(let value, _, _) = storage,
      let projecting = value as? any HotReloadArchiveProjecting
    else { return [] }
    return projecting.hotReloadArchives()
  }

  /// Returns a detached reconstruction payload. Authored ownership permits
  /// model references; framework persistence requires value-only storage.
  /// Direct task handles, bindings and other runtime handles remain excluded.
  @MainActor package func archivedSlot() -> ArchivedStateSlot? {
    guard dormantPolicy.survivesDormancy,
      case .value(let storedValue, let valueType, _) = storage
    else {
      return nil
    }
    let value: Any
    if let container = storedValue as? any DormantStateProjecting {
      guard let projected = container.dormantStateProjection() else { return nil }
      value = projected
    } else {
      value = storedValue
    }
    guard Self.isDormantValueOnly(value, allowsOwnedReferences: dormantPolicy == .owned) else {
      return nil
    }
    return ArchivedStateSlot(value: value, valueType: valueType, policy: dormantPolicy)
  }

  /// Test-only invariant probe for the framework-owned nested-archive envelope.
  /// The envelope's metatype is trusted only when it exactly identifies the
  /// enclosed value.
  package static func malformedDormantSnapshotIsRejectedForTesting() -> Bool {
    let malformed = ArchivedStateSlot(value: 1, valueType: String.self)
    return !isDormantValueOnly(malformed)
  }

  /// Module prefixes whose `CustomReflectable` mirrors are trusted to expose
  /// their logical payload honestly. Matched against `String(reflecting:)` of
  /// the runtime type, so the swift-foundation split modules count too.
  private static let trustedMirrorModulePrefixes = [
    "Swift.",
    "Foundation.",
    "FoundationEssentials.",
    "FoundationInternationalization.",
  ]

  private static func hasTrustedMirrorModulePrefix(_ typeName: String) -> Bool {
    trustedMirrorModulePrefixes.contains { typeName.hasPrefix($0) }
  }

  private static func isDormantValueOnly(
    _ value: Any, allowsOwnedReferences: Bool = false
  ) -> Bool {
    var remainingNodes = 4_096
    return isDormantValueOnly(
      value,
      allowsOwnedReferences: allowsOwnedReferences,
      depth: 0,
      remainingNodes: &remainingNodes
    )
  }

  private static func isDormantValueOnly(
    _ value: Any,
    allowsOwnedReferences: Bool,
    depth: Int,
    remainingNodes: inout Int
  ) -> Bool {
    guard depth <= 128, remainingNodes > 0 else {
      return false
    }
    remainingNodes -= 1

    // A nested dormant archive contains these framework-created reconstruction
    // envelopes. The metatype is trusted only as envelope metadata and must
    // exactly describe the already-audited payload; a user-authored metatype
    // stored as state still reaches the direct rejection below.
    if let archived = value as? ArchivedStateSlot {
      guard archived.valueType == type(of: archived.value) else {
        return false
      }
      // This framework-created envelope was checked when captured. In
      // particular, nested tab registries may own already-detached models.
      return true
    }
    if value is DormantRowStates {
      // Its projection holds only such envelopes. The walk below would count
      // each row against the node limit of one value.
      return true
    }

    let valueType = type(of: value)
    if value is Any.Type {
      // Metatypes are process-local runtime identity handles. Their empty
      // mirrors do not make them reconstructible dormant values.
      return false
    }
    switch RuntimeFieldReflection.metadataKind(of: valueType) {
    case 0, 0x203, 0x204, 0x305:
      // Runtime type metadata is authoritative. A CustomReflectable class can
      // report a struct-shaped mirror, but cannot change its metadata kind.
      // Native, foreign, and foreign-reference classes plus Objective-C class
      // wrappers (`NSObject` and friends on Darwin) are all reference payloads.
      // Only authored ownership admits them. Their internals belong to the
      // model, just as while active; framework effect ownership is separate.
      return allowsOwnedReferences
    default:
      break
    }

    // SIMD vectors are fixed-width scalar lanes. Their storage reflects as a
    // `Builtin.Vec…` leaf, which the builtin-handle rule below would reject;
    // the protocol conformance is the honest classification of the value.
    if value is any SIMD || value is any SIMDStorage {
      return true
    }

    let typeName = String(reflecting: valueType)

    // A user-defined custom mirror can omit reference-bearing fields or
    // recursively yield itself. Standard-library and Foundation value
    // containers have trusted mirrors that expose their logical payloads
    // (`UUID` publishes an empty struct mirror, `Date` its interval), and a
    // framework value type that vouches for its own mirror
    // (`CompleteValueMirroring`: a colour profile, a raster cell) is audited
    // through it; every other custom mirror is conservatively ineligible for
    // dormant storage. Foundation reference types never reach this rule: the
    // metadata-kind check above already rejected them, and a Foundation struct
    // whose mirror exposes a pointer or class still fails the leaf rules that
    // follow.
    if value is any CustomReflectable,
      !(value is any CompleteValueMirroring),
      !Self.hasTrustedMirrorModulePrefix(typeName)
    {
      return false
    }

    if unsafe typeName.contains("->")
      // Builtin leaves are compiler/runtime handles, not reconstructible
      // values. Their empty mirrors describe an opaque token, not safety.
      || typeName.hasPrefix("Builtin.")
      || typeName.contains("Builtin.")
      || typeName.hasPrefix("Swift.Task<")
      || valueType == ObjectIdentifier.self
      || valueType == UnsafeRawPointer.self
      || valueType == UnsafeMutableRawPointer.self
      || typeName.contains("UnsafePointer<")
      || typeName.contains("UnsafeMutablePointer<")
      || valueType == OpaquePointer.self
      || typeName.contains("Unmanaged<")
      // Continuations and the standard library's unowned executor/job values
      // are opaque runtime resumptions or scheduling handles. Their mirrors
      // intentionally expose no reconstructible payload, so a leaf-shaped
      // mirror is not evidence that they are safe to archive. Match the Swift
      // runtime families precisely: user value types named Job or Executor
      // remain eligible after their children pass this audit.
      || typeName.contains("Continuation<")
      || typeName.contains(">.Continuation")
      || valueType == UnownedSerialExecutor.self
      || valueType == UnownedTaskExecutor.self
      || valueType == UnownedJob.self
      || typeName.hasPrefix("Swift.ExecutorJob")
    {
      return false
    }

    let mirror = Mirror(reflecting: value)
    for child in mirror.children {
      guard
        isDormantValueOnly(
          child.value,
          allowsOwnedReferences: allowsOwnedReferences,
          depth: depth + 1,
          remainingNodes: &remainingNodes
        )
      else {
        return false
      }
    }
    return true
  }

  package func value<T>(as type: T.Type) -> T {
    guard case .value(let value, let valueType, _) = storage else {
      fatalError("State slot accessed before initialization.")
    }
    guard valueType == T.self, let typed = value as? T else {
      fatalError(
        "State slot type mismatch. Expected \(T.self), found \(valueType)."
      )
    }
    return typed
  }

  package mutating func set<T>(_ value: T) -> Bool {
    guard case .value(let existingValue, let valueType, let equals) = storage else {
      self = AnyStateSlot(value)
      return true
    }
    guard valueType == T.self else {
      fatalError(
        "State slot type mismatch. Expected \(valueType), found \(T.self)."
      )
    }

    let didChange = !equals(existingValue, value)
    // Preserve the existing `equals` closure — equality semantics are
    // fixed at initial-store time and must not be reset to the
    // non-Equatable always-false comparator when the value updates.
    storage = .value(value, valueType, equals)
    valueIdentity = StateValueIdentity()
    return didChange
  }

  package mutating func initializeIfNeeded<T>(
    with value: @autoclosure () -> T
  ) {
    guard case .uninitialized = storage else {
      return
    }
    self = AnyStateSlot(value())
  }
}

private enum HotReloadSlotCaptureError: Error {
  case transientRuntimeState
  case notCodable
}
