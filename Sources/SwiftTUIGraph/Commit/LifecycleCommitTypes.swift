/// The scheduling priority of a task that a view owns, as `View.task` takes it.
///
/// The task runs at the standard library's `TaskPriority` of the same name.
public enum ViewTaskPriority: String, Equatable, Sendable {
  case userInitiated
  case high
  case medium
  case low
  case background
}

/// A task that a view owns, as the lifecycle diff and the task runner know it.
///
/// Two descriptors are equal when they name the same task at the same priority:
/// the same owner, the same `id` and the same `priority`.
/// `displayLabel` takes no part. It is text for a person, and two different
/// tasks can have the same label.
public struct TaskDescriptor: Equatable, Sendable {
  /// The key of a task among the tasks of one owner, including the generation of
  /// a changing task ID.
  public struct ID: Hashable, Sendable {
    package enum Site: Hashable, Sendable {
      case authored(String)
      case modifier(ordinal: Int, token: UInt64?)
      case detached(ordinal: Int, type: ObjectIdentifier)
    }
    package let site: Site
  }

  public private(set) var id: ID
  package private(set) var owner: Identity?
  private var detachedTypeName: String?
  public var priority: ViewTaskPriority

  /// The task in words, for a message or a log: the path of the owner, the
  /// ordinal of the modifier and the generation of the task ID.
  ///
  /// A descriptor made from a string shows that string.
  public var displayLabel: String {
    switch id.site {
    case .authored(let value): return value
    case .modifier(let ordinal, let token):
      return label(ordinal: ordinal, token: token.map(String.init))
    case .detached(let ordinal, _):
      return label(ordinal: ordinal, token: detachedTypeName)
    }
  }

  private func label(ordinal: Int, token: String?) -> String {
    let parts = [ordinal == 0 ? nil : String(ordinal), token.map { "id:\($0)" }].compactMap { $0 }
    let suffix = parts.isEmpty ? "" : "[\(parts.joined(separator: ":"))]"
    return "\(owner?.path ?? "")#task\(suffix)"
  }

  /// Creates a descriptor without an owner. The string is its key.
  public init(id: String, priority: ViewTaskPriority) {
    self.id = ID(site: .authored(id))
    self.priority = priority
  }

  package init(
    owner: Identity, ordinal: Int, token: UInt64?, detachedType: Any.Type?,
    priority: ViewTaskPriority
  ) {
    self.owner = owner
    self.priority = priority
    if let detachedType {
      id = ID(site: .detached(ordinal: ordinal, type: ObjectIdentifier(detachedType)))
      detachedTypeName = String(reflecting: detachedType)
    } else {
      id = ID(site: .modifier(ordinal: ordinal, token: token))
    }
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.priority == rhs.priority && lhs.id == rhs.id && lhs.owner == rhs.owner
  }
}

/// A lifecycle operation that the commit effects carry.
package enum LifecycleCommitOperation: Equatable, Sendable {
  case appear(handlerIDs: [LifecycleHandlerID])
  case disappear(handlerIDs: [LifecycleHandlerID])
  case change(handlerIDs: [LifecycleHandlerID])
  case taskStart(TaskDescriptor)
  case taskCancel(TaskDescriptor)
  /// Retains a running task when a visible identity acquires a new backing node.
  case taskTransfer(from: ViewNodeID, descriptor: TaskDescriptor)

  package var commitEffectCategory: CommitEffectCategory {
    switch self {
    case .appear:
      .lifecycleAppear
    case .disappear:
      .lifecycleDisappear
    case .change:
      .lifecycleChange
    case .taskStart:
      .taskStart
    case .taskCancel:
      .taskCancel
    case .taskTransfer:
      .taskTransfer
    }
  }
}

/// A single lifecycle operation emitted for one identity.
package struct LifecycleCommitEntry: Equatable, Sendable {
  package var viewNodeID: ViewNodeID?
  package var identity: Identity
  package var operation: LifecycleCommitOperation

  package init(
    identity: Identity,
    operation: LifecycleCommitOperation
  ) {
    viewNodeID = nil
    self.identity = identity
    self.operation = operation
  }

  package init(
    viewNodeID: ViewNodeID?,
    identity: Identity,
    operation: LifecycleCommitOperation
  ) {
    self.viewNodeID = viewNodeID
    self.identity = identity
    self.operation = operation
  }
}

/// Closed categories of observable side effects carried by ``CommitEffects``.
package enum CommitEffectCategory: CaseIterable, Sendable {
  case lifecycleAppear
  case lifecycleDisappear
  case lifecycleChange
  case taskStart
  case taskCancel
  case taskTransfer
  case handlerInstallations
}
