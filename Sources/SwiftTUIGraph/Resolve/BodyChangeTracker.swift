#if DEBUG
  /// Diagnostic state is graph-local and checkpointed independently of production
  /// dependencies. The attempt allocator is lifetime currency and never rewinds.
  @MainActor
  package final class BodyChangeTracker {
    package static let maximumCauses = 64
    package static let maximumBodies = 4_096
    package static let maximumOwners = 4_096

    package enum Reason: Hashable {
      case state(GraphStateSlotKey)
      case environment(ObjectIdentifier)
      case observation
      case explicit
      case ancestor
      case input(ObjectIdentifier)
      case dynamicProperty
    }

    package struct Key: Hashable {
      package var owner: NodeOwnerLifetimeID
      package var type: ObjectIdentifier
      package var kind: BodyChangeRecord.Kind
      package var ordinal: Int
    }

    package struct History {
      package var states: Set<GraphStateSlotKey> = []
      package var environment: Set<ObjectIdentifier> = []
      package var complete = true
    }

    package struct Pending {
      package var reasons: [Reason: UInt64] = [:]
      package var omitted = 0
      package var lastOverflow: UInt64 = 0
    }

    package struct Entry {
      package var pending: Pending
      package var sequence: UInt64
      package var initial: Bool
      package var ordinal = 0
    }

    /// The tracker's live records, in one struct so that a graph checkpoint
    /// can copy them and put them back.
    package struct Storage {
      package var pending: [NodeOwnerLifetimeID: Pending] = [:]
      package var entries: [NodeOwnerLifetimeID: Entry] = [:]
      package var histories: [Key: History] = [:]
      package var overflow = false
    }

    package var storage = Storage()
    private var sequence: UInt64 = 0
    private var attempt: UInt64 = 0

    package init() {}

    package func note(_ reason: Reason, owner: NodeOwnerLifetimeID) {
      sequence &+= 1
      guard storage.pending[owner] != nil || storage.pending.count < Self.maximumOwners else {
        storage.overflow = true
        return
      }
      var pending = storage.pending[owner] ?? Pending()
      if pending.reasons[reason] != nil || pending.reasons.count < Self.maximumCauses {
        pending.reasons[reason] = sequence
      } else {
        pending.omitted = min(Int.max - 1, pending.omitted) + 1
        pending.lastOverflow = sequence
      }
      storage.pending[owner] = pending
    }

    package func beginOwner(_ owner: NodeOwnerLifetimeID, initial: Bool) {
      guard storage.entries[owner] != nil || storage.entries.count < Self.maximumOwners else {
        storage.overflow = true
        return
      }
      storage.entries[owner] = Entry(
        pending: storage.pending[owner] ?? Pending(), sequence: sequence, initial: initial)
    }

    package func finishOwner(_ owner: NodeOwnerLifetimeID) {
      guard let entry = storage.entries.removeValue(forKey: owner),
        var pending = storage.pending[owner]
      else { return }
      pending.reasons = pending.reasons.filter { $0.value > entry.sequence }
      // An overflow cannot be attributed to an individual write. Keep the
      // uncertainty if any write arrived after the entry snapshot.
      if pending.lastOverflow <= entry.sequence { pending.omitted = 0 }
      if pending.reasons.isEmpty && pending.omitted == 0 {
        storage.pending.removeValue(forKey: owner)
      } else {
        storage.pending[owner] = pending
      }
    }

    package func reused(_ owner: NodeOwnerLifetimeID) {
      storage.pending.removeValue(forKey: owner)
    }

    package func remove(_ owner: NodeOwnerLifetimeID) {
      storage.pending.removeValue(forKey: owner)
      storage.entries.removeValue(forKey: owner)
      storage.histories = storage.histories.filter { $0.key.owner != owner }
    }

    package func makeScope(type: Any.Type, kind: BodyChangeRecord.Kind, node: ViewNode)
      -> BodyChangeScope
    {
      let owner = node.ownerLifetimeID
      let entry = storage.entries[owner]
      let ordinal = entry?.ordinal ?? 0
      if entry != nil { storage.entries[owner]?.ordinal += 1 }
      attempt &+= 1
      let key = Key(owner: owner, type: ObjectIdentifier(type), kind: kind, ordinal: ordinal)
      return BodyChangeScope(
        tracker: self, key: key, type: type,
        graph: node.ownerGraph?.stateGraphScopeID.rawValue ?? 0,
        attempt: attempt, entry: entry, prior: storage.histories[key], overflow: storage.overflow)
    }

    package func finish(_ scope: BodyChangeScope) {
      guard scope.enrolled else { return }
      if storage.histories[scope.key] == nil, storage.histories.count >= Self.maximumBodies {
        // Drop all optional history rather than build an unbounded LRU. A new
        // registration explicitly reports missing provenance until warmed up.
        storage.histories.removeAll(keepingCapacity: true)
        storage.overflow = true
      }
      storage.histories[scope.key] = scope.reads
    }
  }

  /// A synchronous getter scope, deliberately not task-local: tasks must not
  /// inherit a completed body's attribution. Nested scopes restore with defer.
  @MainActor
  package final class BodyChangeScope {
    package static var current: BodyChangeScope?
    package let tracker: BodyChangeTracker
    package let key: BodyChangeTracker.Key
    package let type: Any.Type
    package let graph: UInt64
    package let attempt: UInt64
    package let entry: BodyChangeTracker.Entry?
    package let prior: BodyChangeTracker.History?
    package let overflow: Bool
    package var enrolled: Bool
    package var reads: BodyChangeTracker.History
    private var readBeforeEnrollment = false
    package var names: (() -> [GraphStateSlotKey: String])?
    private var cachedNames: [GraphStateSlotKey: String]?

    package init(
      tracker: BodyChangeTracker, key: BodyChangeTracker.Key, type: Any.Type,
      graph: UInt64, attempt: UInt64, entry: BodyChangeTracker.Entry?,
      prior: BodyChangeTracker.History?, overflow: Bool
    ) {
      self.tracker = tracker
      self.key = key
      self.type = type
      self.graph = graph
      self.attempt = attempt
      self.entry = entry
      self.prior = prior
      self.overflow = overflow
      enrolled = prior != nil
      reads = .init(complete: prior != nil)
    }

    package func run<Result>(_ apply: () throws -> Result) rethrows -> Result {
      let saved = Self.current
      Self.current = self
      defer {
        Self.current = saved
        tracker.finish(self)
      }
      return try apply()
    }

    package func stateRead(_ key: GraphStateSlotKey) {
      guard enrolled else {
        readBeforeEnrollment = true
        return
      }
      if reads.states.count < BodyChangeTracker.maximumCauses {
        reads.states.insert(key)
      } else {
        reads.complete = false
      }
    }

    package func environmentRead(_ key: ObjectIdentifier) {
      guard enrolled else {
        readBeforeEnrollment = true
        return
      }
      if reads.environment.count < BodyChangeTracker.maximumCauses {
        reads.environment.insert(key)
      } else {
        reads.complete = false
      }
    }

    package func record() -> BodyChangeRecord {
      if !enrolled { reads.complete = !readBeforeEnrollment }
      enrolled = true
      if cachedNames == nil { cachedNames = names?() ?? [:] }
      let propertyNames = cachedNames ?? [:]
      var causes: Set<BodyChangeRecord.Cause> = []
      if entry?.initial == true {
        causes.insert(.init(.identity, precision: .exact, property: "@identity"))
      } else if prior == nil || prior?.complete != true {
        causes.insert(.init(.provenanceUnavailable, precision: .unavailable))
      }
      for reason in entry?.pending.reasons.keys ?? [BodyChangeTracker.Reason: UInt64]().keys {
        switch reason {
        case .state(let slot):
          if prior?.states.contains(slot) == true {
            causes.insert(.init(.state, precision: .exact, property: propertyNames[slot]))
          } else if prior?.complete != true {
            causes.insert(.init(.state, precision: .ownerOnly))
          }
        case .environment(let key):
          if prior?.environment.contains(key) == true {
            causes.insert(.init(.environment, precision: .exact))
          } else if prior?.complete != true {
            causes.insert(.init(.environment))
          }
        case .observation: causes.insert(.init(.observation))
        case .explicit: causes.insert(.init(.explicit))
        case .ancestor: causes.insert(.init(.ancestor))
        case .input(let type):
          if type == key.type {
            causes.insert(.init(.input, precision: .exact, property: "@self"))
          }
        case .dynamicProperty: causes.insert(.init(.dynamicProperty, precision: .unavailable))
        }
      }
      if causes.isEmpty { causes.insert(.init(.inputUnverified, precision: .unavailable)) }
      if overflow { causes.insert(.init(.provenanceUnavailable, precision: .unavailable)) }
      return BodyChangeRecord(
        typeName: BodyChangeRecord.name(of: type), kind: key.kind, graph: graph,
        owner: key.owner.rawValue, body: key.ordinal, attempt: attempt,
        causes: Array(causes),
        omitted: min(entry?.pending.omitted ?? 0, Int.max - 1) + (overflow ? 1 : 0))
    }
  }
#endif
