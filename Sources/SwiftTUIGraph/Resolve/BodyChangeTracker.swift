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

    /// The body types that one node evaluates, in the order of their first
    /// evaluation.
    ///
    /// A view with a body adds no node. Its body runs on the node that
    /// resolves the view, so one node can evaluate several bodies and its
    /// identity path names none of them. This list is the label of the node.
    package struct NodeBodies {
      package static let maximumTypes = 16

      package private(set) var types: [Any.Type] = []
      /// True when the node evaluated more distinct body types than the list
      /// holds.
      package private(set) var isTruncated = false
      private var identifiers: [ObjectIdentifier] = []

      package var isEmpty: Bool { types.isEmpty }

      mutating func note(_ type: Any.Type) {
        let identifier = ObjectIdentifier(type)
        guard !identifiers.contains(identifier) else { return }
        guard types.count < Self.maximumTypes else {
          isTruncated = true
          return
        }
        types.append(type)
        identifiers.append(identifier)
      }

      func isSameLabel(as other: NodeBodies) -> Bool {
        identifiers == other.identifiers && isTruncated == other.isTruncated
      }
    }

    package struct Entry {
      package var pending: Pending
      package var sequence: UInt64
      package var initial: Bool
      package var ordinal = 0
      /// The body types evaluated so far in this evaluation of the owner.
      package var bodies = NodeBodies()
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
    /// The label last written for each node. Output currency, like `attempt`:
    /// it is not checkpointed, because a discarded frame does not take a
    /// written line back.
    private var reportedNodeBodies: [NodeOwnerLifetimeID: NodeBodies] = [:]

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

    /// Ends the evaluation of `owner` and returns the body types it evaluated.
    @discardableResult
    package func finishOwner(_ owner: NodeOwnerLifetimeID) -> NodeBodies? {
      guard let entry = storage.entries.removeValue(forKey: owner) else { return nil }
      guard var pending = storage.pending[owner] else { return entry.bodies }
      pending.reasons = pending.reasons.filter { $0.value > entry.sequence }
      // An overflow cannot be attributed to an individual write. Keep the
      // uncertainty if any write arrived after the entry snapshot.
      if pending.lastOverflow <= entry.sequence { pending.omitted = 0 }
      if pending.reasons.isEmpty && pending.omitted == 0 {
        storage.pending.removeValue(forKey: owner)
      } else {
        storage.pending[owner] = pending
      }
      return entry.bodies
    }

    /// Whether `bodies` is news for `owner`: it differs from the label last
    /// written for that node. Remembers it as written.
    ///
    /// A full table is cleared instead of kept as an unbounded cache, so a
    /// node can be listed again after that.
    package func noteReported(_ bodies: NodeBodies, owner: NodeOwnerLifetimeID) -> Bool {
      if let reported = reportedNodeBodies[owner] {
        guard !reported.isSameLabel(as: bodies) else { return false }
      } else if reportedNodeBodies.count >= Self.maximumOwners {
        reportedNodeBodies.removeAll(keepingCapacity: true)
      }
      reportedNodeBodies[owner] = bodies
      return true
    }

    package func reused(_ owner: NodeOwnerLifetimeID) {
      storage.pending.removeValue(forKey: owner)
    }

    package func remove(_ owner: NodeOwnerLifetimeID) {
      storage.pending.removeValue(forKey: owner)
      storage.entries.removeValue(forKey: owner)
      storage.histories = storage.histories.filter { $0.key.owner != owner }
      reportedNodeBodies.removeValue(forKey: owner)
    }

    package func makeScope(type: Any.Type, kind: BodyChangeRecord.Kind, node: ViewNode)
      -> BodyChangeScope
    {
      let owner = node.ownerLifetimeID
      let entry = storage.entries[owner]
      let ordinal = entry?.ordinal ?? 0
      if entry != nil {
        storage.entries[owner]?.ordinal += 1
        storage.entries[owner]?.bodies.note(type)
      }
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

  /// Labels each node with the body types that are evaluated on it.
  ///
  /// A view with a body adds no node. Its body runs on the node that resolves
  /// the view, so the identity path of a node does not name the views whose
  /// bodies run there, and one node can evaluate several bodies. This trace
  /// writes one line for a node when the list of body types it evaluates is
  /// first known, and one more each time the list changes:
  ///
  ///     [NODE-BODIES] graph=1 owner=4 node=4 bodies=[App.CounterView] path=Root/ScopedBuilder
  ///
  /// `owner` is the `owner` of a body record in `changes.log`. `path` is the
  /// identity path that `inval.log`, `reuse.log` and `soundness.log` print. A
  /// node that evaluates no body gets no line.
  ///
  /// The lines go to `node-bodies.log` in the debug bundle. Without a bundle
  /// nothing is written. The trace exists in `DEBUG` builds only, as does the
  /// body tracker that feeds it, so a release build pays nothing for it.
  package enum NodeBodiesTrace {
    package static let bundleFileName = "node-bodies.log"

    /// A sink for the current task. A test binds it to read the lines without
    /// a process-wide debug bundle.
    @TaskLocal package static var sink: (@MainActor @Sendable (String) -> Void)?

    /// Writes the label of `node` when it is news.
    ///
    /// Call when the evaluation of `node` finishes. The destination is read
    /// first, so an unarmed session does no formatting and remembers nothing.
    @MainActor
    static func report(
      _ bodies: BodyChangeTracker.NodeBodies,
      on node: ViewNode,
      graph: UInt64,
      tracker: BodyChangeTracker
    ) {
      guard !bodies.isEmpty else { return }
      let sink = Self.sink
      guard sink != nil || DebugLogRouter.activeDebugDirectory() != nil else { return }
      guard tracker.noteReported(bodies, owner: node.ownerLifetimeID) else { return }
      let label = Self.line(bodies, on: node, graph: graph)
      if let sink {
        sink(label)
      } else if let path = DebugLogRouter.resolvedFilePath(
        override: nil, bundleFileName: bundleFileName)
      {
        // A bundle file only. A node label is never worth a line on the
        // terminal that the application draws on.
        DebugLogRouter.appendToFile(label, at: path)
      }
    }

    /// One physical line. The path comes last because an identity component
    /// can hold any text an application gave to `id(_:)`.
    @MainActor
    package static func line(
      _ bodies: BodyChangeTracker.NodeBodies, on node: ViewNode, graph: UInt64
    ) -> String {
      let names = bodies.types.map { singleLine(BodyChangeRecord.name(of: $0)) }
      return "[NODE-BODIES] graph=\(graph) owner=\(node.ownerLifetimeID.rawValue)"
        + " node=\(node.viewNodeID.rawValue) bodies=[\(names.joined(separator: ", "))]"
        + (bodies.isTruncated ? " truncated=true" : "")
        + " path=\(singleLine(node.identity.path))\n"
    }

    private static func singleLine(_ text: String) -> String {
      var result = ""
      for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x0A: result += "\\n"
        case 0x0D: result += "\\r"
        default: result.unicodeScalars.append(scalar)
        }
      }
      return result
    }
  }
#endif
