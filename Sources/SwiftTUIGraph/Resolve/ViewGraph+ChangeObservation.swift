// The previous values that `onChange` compares with.

extension ViewGraph {
  /// Whether a previous `onChange` value has been recorded for this lifecycle
  /// owner and modifier ordinal — i.e. "this is not the first observation."
  ///
  /// Reads are pass-stable: within the pass that wrote the entry, the answer
  /// reflects the pass's *baseline* (the state its first resolve saw), so a
  /// same-pass re-resolve reproduces the first resolve's trigger decision and
  /// therefore its handler registration (see `FrameCommitState
  /// .changeObservationValues`).
  package func hasChangeObservationValue(
    entityIdentity: EntityIdentity? = nil,
    identity: Identity,
    ordinal: Int
  ) -> Bool {
    let key = ChangeObservationValueKey(
      entityIdentity: entityIdentity,
      identity: identity,
      ordinal: ordinal
    )
    guard let slot = changeObservationValues[key] else {
      return false
    }
    return slot.passID == currentFrameID ? slot.baseline != nil : true
  }

  /// The previously-observed `onChange` value for this `(identity, ordinal)`, or
  /// `nil` if none is recorded (or a stored value of a different type). Reads
  /// are pass-stable — see
  /// ``hasChangeObservationValue(entityIdentity:identity:ordinal:)``.
  package func changeObservationValue<Value>(
    entityIdentity: EntityIdentity? = nil,
    identity: Identity,
    ordinal: Int,
    as type: Value.Type
  ) -> Value? {
    let key = ChangeObservationValueKey(
      entityIdentity: entityIdentity,
      identity: identity,
      ordinal: ordinal
    )
    guard let slot = changeObservationValues[key] else {
      return nil
    }
    let stored = slot.passID == currentFrameID ? slot.baseline : slot.current
    guard let stored, stored.stores(Value.self) else {
      return nil
    }
    return stored.value(as: Value.self)
  }

  /// Records the latest observed `onChange` value for this owner and ordinal so
  /// the next resolve can detect a transition. Persists across frames; pruned
  /// by `finalizeFrame` once the identity or scoped exact entity no longer has
  /// a live node. The first write of a pass shifts the previous `current` into
  /// the pass baseline; later same-pass writes update `current` only, so
  /// same-pass readers keep seeing the baseline.
  package func recordChangeObservationValue<Value>(
    _ value: Value,
    entityIdentity: EntityIdentity? = nil,
    identity: Identity,
    ordinal: Int
  ) {
    let key = ChangeObservationValueKey(
      entityIdentity: entityIdentity,
      identity: identity,
      ordinal: ordinal
    )
    if var slot = changeObservationValues[key] {
      if slot.passID != currentFrameID {
        slot.baseline = slot.current
        slot.passID = currentFrameID
      }
      slot.current = AnyStateSlot(value)
      changeObservationValues[key] = slot
    } else {
      changeObservationValues[key] = ChangeObservationSlot(
        baseline: nil,
        current: AnyStateSlot(value),
        passID: currentFrameID
      )
    }
  }

  /// Drops `onChange` previous-value entries whose lifecycle owner no longer
  /// has a live node. Scoped exact-entity keys make ancestor replacement a
  /// fresh lifetime even when the descendant resolves to the same exact
  /// `Identity`; ordinary identities retain the established behavior.
  func pruneDepartedChangeObservationValues() {
    guard !changeObservationValues.isEmpty else {
      return
    }
    changeObservationValues = changeObservationValues.filter { key, _ in
      switch key.owner {
      case .scopedExactEntity(let entityIdentity):
        return entityRoutingTable.route(entityIdentity) != nil
      case .identity(let identity):
        return nodeIDByIdentity[identity] != nil
      }
    }
  }
}
