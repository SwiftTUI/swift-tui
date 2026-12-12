// Reuse: whether this node may serve its committed snapshot or its memoized
// value, and the reason when it may not.

extension ViewNode {
  /// The memo shadow oracle's stricter form of the memo gate's predicate:
  /// whether this node would pass the retained-reuse guards *except* for the
  /// dirty / invalidation-intersection veto (present, snapshot-fresh,
  /// island-fresh, reuse support, reuse-equivalent transaction) **and** its
  /// committed environment snapshot equals `environment` as a whole. The
  /// production gate does not call this: it settles the environment last, by a
  /// classified verdict.
  package func canMemoReuseWithEqualEnvironment(
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot
  ) -> Bool {
    canMemoReuse(transaction: transaction)
      && committed.environmentSnapshot == environment
  }

  /// The memo gate's predicate: whether this node would pass the
  /// retained-reuse guards *except* for the dirty / invalidation-intersection
  /// veto — the conjuncts that make a memoized skip safe (present,
  /// snapshot-fresh, island-fresh, reuse support, reuse-equivalent
  /// transaction). ANDed with view-value equality and a deps-clean check by
  /// the memo gate.
  ///
  /// Environment is deliberately absent: the gate replaces whole-snapshot
  /// equality with a *classified* verdict over the typed diff (the
  /// reader-scoped toleration), and must not pay for — or be vetoed by — the
  /// equality it is deliberately relaxing.
  /// ``canMemoReuseWithEqualEnvironment(environment:transaction:)`` adds that
  /// equality back for the shadow oracle.
  package func canMemoReuse(
    transaction: TransactionSnapshot
  ) -> Bool {
    wasPresentAtFrameStart
      && reuseState.freshness.canServeMemo
      && committed.supportsRetainedReuse
      && committed.transactionSnapshot.isReuseEquivalent(to: transaction)
  }

  /// Whether the node recorded no `@State`/`@Observable`/`@Environment` reads
  /// when it was last resolved — the strictest memo-reuse subset whose output is
  /// a pure function of its view value and environment.
  ///
  /// This indexes only *explicitly attributed* reads. An `@Observable` model read
  /// directly (not via a `Bindable` projection) is tracked by
  /// `withObservationTracking`, not recorded here — so it can report `true` while
  /// still depending on observable state. That case is covered by the `!isDirty`
  /// conjunct the memo gate ANDs alongside this one (an observable mutation dirties
  /// the node before the next frame). Any future memo path MUST keep that `!isDirty`
  /// co-guard; this property alone is not a complete dependency oracle.
  package var hasNoRecordedDependencies: Bool {
    dependencies.stateSlotReads.isEmpty
      && dependencies.observableReads.isEmpty
      && dependencies.environmentReads.isEmpty
  }

  /// A collapsed value does not subsume the evaluator that owns its reads.
  /// Retain that authored owner just as we retain an owner with state slots.
  package var hasAuthoredDependencies: Bool {
    !hasNoRecordedDependencies || !dependencies.observationCertificates.isEmpty
  }

  /// Whether the node's recorded dependencies are all *covered by the memo
  /// gate's other conjuncts* or current read certificates. State versions and
  /// observation registration currency must still match; environment reads
  /// must not name an uncovered key.
  ///
  /// `@Environment` reads of keys carried by `environmentSnapshot` ARE allowed:
  /// the gate's environment verdict either finds the whole snapshot equal or
  /// proves that every key that differs is one no node in the subtree reads,
  /// so those reads necessarily return the same value.
  /// This widens reuse to the layout containers (`VStack`/`HStack`/…) that read
  /// layout environment — exactly the boundaries where reusing a whole subtree
  /// pays.
  ///
  /// `uncoveredEnvironmentKeys` names the environment keys deliberately *excluded*
  /// from `environmentSnapshot` equality — the focus/press runtime side-fields
  /// (`focusedIdentity`/`pressedIdentity`), which change every focus move and
  /// would otherwise env-mismatch the whole tree. A read of one is NOT verified
  /// by the snapshot, so it disqualifies the node: focus/press correctness is
  /// enforced by the run loop's retained-reuse suppression scope, which the gate
  /// sits behind in the live path but which the one-shot renderer does not
  /// compute — so a focus reader must never be memo-reused on view-value +
  /// snapshot equality alone.
  ///
  /// State certificates name owner nodes and immutable scalar replacement
  /// tokens. Observation certificates require live, unfired registrations,
  /// including fires that have not yet reached the graph's dirty ledger.
  package func hasNoMemoUncoveredDependencies(
    uncoveredEnvironmentKeys: Set<ObjectIdentifier>
  ) -> Bool {
    hasCurrentMemoReadCertificates
      && dependencies.environmentReads.isDisjoint(with: uncoveredEnvironmentKeys)
  }

  package var hasCurrentMemoReadCertificates: Bool {
    guard !dependencies.hasUncertifiedObservableReads,
      dependencies.observableReads.isEmpty || !dependencies.observationCertificates.isEmpty
    else { return false }
    guard dependencies.observationCertificates.allSatisfy(\.isCurrent) else {
      #if DEBUG
        // A fired certificate can deny reuse before mailbox delivery. The
        // certificate is lifetime-scoped; no property name is available.
        if dependencies.observationCertificates.contains(where: {
          $0.observedChangeWhileRegistered?() == true
        }) {
          ownerGraph?.debugBodyChanges.note(.observation, owner: viewNodeID)
        }
      #endif
      return false
    }
    for key in dependencies.stateSlotReads {
      guard let version = dependencies.stateReadCertificates[key]?.version,
        let owner = ownerGraph?.nodeForViewNodeID(key.owner),
        owner.stateSlotStorage(key.slot)?.memoReadVersion === version
      else { return false }
    }
    return true
  }

  package func canReuse(
    frameID: UInt64,
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot
  ) -> Bool {
    prepareForFrame(frameID)
    return wasPresentAtFrameStart
      && !wasVisitedThisFrame
      && !isDirty
      && reuseState.freshness.canServeValueBlind
      && committed.supportsRetainedReuse
      && committed.environmentSnapshot == environment
      // Compare resolve-time transaction *intent* (animation request + batch),
      // not the full snapshot: the per-frame `debugSignature` (the frame's cause
      // summary) otherwise changes every frame and defeats retained reuse for
      // subtrees disjoint from the invalidation. See `TransactionSnapshot.isReuseEquivalent`.
      && committed.transactionSnapshot.isReuseEquivalent(to: transaction)
  }

  /// Diagnostic mirror of ``canReuse(frameID:environment:transaction:)``:
  /// returns the first failing condition as a label, or `nil` if `canReuse`
  /// would succeed (so the caller can attribute the denial to invalidation
  /// intersection instead). For `env-mismatch` it records the specific differing
  /// environment keys into ``ReuseDenialTrace``. Used only when the trace is on.
  package func canReuseDenialReason(
    frameID: UInt64,
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot
  ) -> ReuseDenialReason? {
    prepareForFrame(frameID)
    if !wasPresentAtFrameStart { return .notPresent }
    if wasVisitedThisFrame { return .visited }
    if isDirty { return .dirty }
    if let freshnessDenial = reuseState.freshness.valueBlindDenialReason {
      return freshnessDenial
    }
    if !committed.supportsRetainedReuse { return .noRetainedSupport }
    if committed.environmentSnapshot != environment {
      recordEnvironmentSnapshotDiff(committed.environmentSnapshot, environment)
      return .envMismatch
    }
    if !committed.transactionSnapshot.isReuseEquivalent(to: transaction) {
      return .transaction
    }
    return nil
  }

  private func recordEnvironmentSnapshotDiff(
    _ committed: EnvironmentSnapshot,
    _ current: EnvironmentSnapshot
  ) {
    guard ReuseDenialTrace.isEnabled else { return }
    if committed.debugSignature != current.debugSignature {
      ReuseDenialTrace.recordEnvironmentKeyDiff("debugSignature")
    }
    if committed.style != current.style {
      ReuseDenialTrace.recordEnvironmentKeyDiff("style")
    }
    for key in committed.differingValueDebugNames(from: current) {
      ReuseDenialTrace.recordEnvironmentKeyDiff("val:\(key)")
    }
  }

  /// Seam-bridging variant of `isDescendant(of:)` for reuse-denial checks:
  /// follows `parent ?? evaluationHost` so capture-hosted islands (node-backed
  /// style bodies, portal payloads) stay visible to the ancestors deciding
  /// retained reuse — the same bridge the event-bubble and dirty-plan walks
  /// use. The strict-parent variant stays correct for structural-lifecycle
  /// decisions, where an island must NOT count as a structural child.
  package func isDescendantBridgingIslandSeams(
    of ancestor: ViewNode
  ) -> Bool {
    var current = parent ?? evaluationHost
    var visited: Set<ObjectIdentifier> = []

    while let node = current {
      let nodeID = ObjectIdentifier(node)
      guard visited.insert(nodeID).inserted else {
        return false
      }
      if node === ancestor {
        return true
      }
      current = node.parent ?? node.evaluationHost
    }

    return false
  }
}
