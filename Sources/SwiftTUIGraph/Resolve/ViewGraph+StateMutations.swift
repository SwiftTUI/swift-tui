// State writes recorded during a frame, and the overlay that carries them onto a
// restored graph.

extension ViewGraph {
  /// Records state-slot mutation currency for checkpoint overlays without
  /// scheduling any reader. Runtime synchronization paths use this when their
  /// own value-level policy decides whether and where to invalidate.
  package func recordStateMutation(
    _ key: GraphStateSlotKey
  ) {
    #if DEBUG
      for owner in (stateSlotDependents[key] ?? []).union([key.owner]) {
        debugBodyChanges.note(.state(key), owner: owner)
      }
    #endif
    stateMutationKeys.insert(key)
    stateMutationOwnersByKey[key, default: []].insert(key.owner)
  }

  package func stateMutationOverlay(
    restorableInto checkpoint: Checkpoint
  ) -> StateMutationOverlay {
    // Only writes whose owner exists in the restore target can be re-applied
    // after the restore. Input events dispatch against committed trees, so a
    // write into a node minted by the pending draft can only be a
    // resolve-time lazy initialization (e.g. `@Namespace` allocation): it
    // dies with the draft by design and the replayed resolve regenerates it.
    // Carrying it only trips the vanished-owner drop alarm (F93) on a write
    // that was never preservable, drowning the alarm's real signal — a
    // baseline-present owner vanishing across a restore.
    let baselineNodes = checkpoint.index.nodesByNodeID
    let preservableMutationKeys = stateMutationKeys.filter {
      baselineNodes[$0.owner] != nil
    }
    var stateSlots: [StateMutationSlotKey: AnyStateSlot] = [:]
    for key in preservableMutationKeys {
      guard
        let slot = nodeForViewNodeID(key.owner)?.stateSlotStorage(
          key.slot
        )
      else {
        continue
      }
      stateSlots[
        StateMutationSlotKey(
          key: key
        )
      ] = slot
    }
    let dirtyNodeIDs = dirtyLedger.nodeIDs.filter { baselineNodes[$0] != nil }
    let mutationOwnersByKey = stateMutationOwnersByKey.reduce(
      into: [GraphStateSlotKey: Set<ViewNodeID>]()
    ) { result, entry in
      guard preservableMutationKeys.contains(entry.key) else {
        return
      }
      let owners = entry.value.filter { baselineNodes[$0] != nil }
      if !owners.isEmpty {
        result[entry.key] = owners
      }
    }
    return StateMutationOverlay(
      stateSlots: stateSlots,
      dirtyNodeIDs: dirtyNodeIDs,
      stateMutationKeys: Set(preservableMutationKeys),
      stateMutationOwnersByKey: mutationOwnersByKey
    )
  }

  package func applyStateMutationOverlay(
    _ overlay: StateMutationOverlay
  ) {
    guard !overlay.isEmpty else {
      return
    }
    for (key, slot) in overlay.stateSlots {
      let node = nodeForViewNodeID(key.key.owner)
      guard let node else {
        // The overlay exists to carry in-flight state writes across a
        // discarded async frame draft; a vanished owner means the write is
        // dropped here — the F63/F43 lost-write class. Counted (F93) so a
        // lost-write report starts from the alarm, not from adding logging.
        SoundnessProbeConfiguration.recordStateSlotRestorationDrop(
          "state-slot restoration dropped: owner \(key.key.owner) slot \(key.key.slot) no longer exists"
        )
        continue
      }
      node.restoreStateSlot(key.key.slot, slot: slot)
      node.markDirty()
    }
    scheduleEvaluation(ofNodes: overlay.dirtyNodeIDs)
    #if DEBUG
      for key in overlay.stateMutationKeys {
        for owner in (stateSlotDependents[key] ?? []).union([key.owner]) {
          debugBodyChanges.note(.state(key), owner: owner)
        }
      }
    #endif
    stateMutationKeys.formUnion(overlay.stateMutationKeys)
    for (key, owners) in overlay.stateMutationOwnersByKey {
      stateMutationOwnersByKey[key, default: []].formUnion(owners)
    }
  }
}
