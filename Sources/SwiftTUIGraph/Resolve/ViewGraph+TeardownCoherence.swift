// The coherence oracle: no committed node was removed, and no departed node is
// left.

extension ViewGraph {
  /// F04 teardown-coherence oracle. Runs at the end of ``finalizeFrame`` —
  /// the single point where the committed root and the teardown barriers are
  /// all settled for the frame — on sampled probe frames. Checks both
  /// subtractive failure directions the frame pipeline previously never
  /// observed:
  ///
  /// 1. **Over-removal (stale alias):** any node the committed structure
  ///    walks whose ID the store maps to a DIFFERENT object. Removing a live
  ///    re-adopted node (the deleted churn sweep's demonstrated failure mode)
  ///    surfaces this way. Child entries whose ID left the store entirely are
  ///    expected — children arrays rewire lazily on the parent's next apply.
  /// 2. **Under-removal (leak):** every stored node must be anchored to the
  ///    committed root. An orphan strand that event-driven teardown missed
  ///    trips this — the invariant the F02 root fixes established when the
  ///    identity-space sweep was deleted.
  ///
  /// Anchoring is wider than children arrays: capture-hosted islands (scoped
  /// content payloads, portal attachments, lazy tab bodies, lazy viewport
  /// entries) are deliberately reachable from their host only through body
  /// resolution, so automatic resolve scopes record durable lifetime-relation
  /// edges instead of requiring a children slot. `visitedNodeIDs` is deliberately not
  /// consulted — it records frame-visitation for the registration
  /// fingerprint, not liveness (deferred hosts are stored and referenced
  /// without ever entering a finalized frame's order).
  ///
  /// The residual known at introduction (2026-07-02) — button styling-wrapper
  /// interiors (`ButtonBody/…/base`, `/overlay`, `/background`) stranded
  /// inside dismissed presentation-portal overlay entries — is CLOSED: the
  /// interiors under a value-only styling child are anchored to their
  /// evaluated parent with hosted-detached edges
  /// (`recordValueOnlyChildInteriorAnchors`), and the hosted-root teardown
  /// spares a visited root only while an anchor outside the removal cascade
  /// survives. `FrameworkStressTests` pins the zero-count
  /// ("portal overlay button chrome leaves no teardown-coherence orphans").
  func teardownCoherenceViolation()
    -> (isOverRemoval: Bool, detail: String, unreachableCount: Int)?
  {
    guard let snapshot = lifetimeReachabilitySnapshot() else {
      return nil
    }
    if let staleAliasDetail = snapshot.staleAliasDetail {
      return (isOverRemoval: true, detail: staleAliasDetail, unreachableCount: 0)
    }

    let unreachableIDs = nodesByNodeID.keys.filter {
      snapshot.unreachableNodeIDs.contains($0)
    }
    guard unreachableIDs.isEmpty else {
      let samples = unreachableIDs.prefix(4).map { nodeID in
        let path = nodesByNodeID[nodeID]?.identity.path ?? "?"
        let forensics = teardownCoherenceAnchorForensics(for: nodeID)
        return "\(nodeID) at \(path) [\(forensics)]"
      }
      return (
        isOverRemoval: false,
        detail: """
        teardown coherence: \(unreachableIDs.count) stored node(s) \
        unreachable from the committed root: \(samples.joined(separator: ", "))
        """,
        unreachableCount: unreachableIDs.count
      )
    }
    return nil
  }

  /// Instance-scoped census read for tests: the process-global probe
  /// counters (`SoundnessProbeConfiguration`) interleave across parallel
  /// test suites, so a per-graph zero-strand assertion must run the census
  /// against THIS graph directly instead of diffing the globals.
  package func debugLifetimeReachabilitySnapshot()
    -> LifetimeReachabilitySnapshot?
  {
    lifetimeReachabilitySnapshot()
  }

  package func debugTeardownCoherenceViolation()
    -> (isOverRemoval: Bool, detail: String, unreachableCount: Int)?
  {
    teardownCoherenceViolation()
  }

  /// Anchor forensics for one census orphan: which lifetime anchor broke.
  /// Cheap to build and only reached on a violation, where the detail is the
  /// entire diagnostic surface.
  private func teardownCoherenceAnchorForensics(for nodeID: ViewNodeID) -> String {
    guard let node = nodesByNodeID[nodeID] else {
      return "gone"
    }
    var parts: [String] = []
    parts.append("anchors=\(lifetimeAnchors.anchors(for: nodeID))")
    if var context = lifetimeReachabilityContext() {
      context.liveEntityHomeByIdentity = [:]
      parts.append(
        "chain=\(String(describing: lifetimeAnchors.anchorChain(to: nodeID, context: context)))"
      )
    }
    if let parent = node.parent {
      let stored = nodesByNodeID[parent.viewNodeID]
      parts.append(
        "parent=\(parent.viewNodeID)/\(stored == nil ? "unstored" : (stored === parent ? "stored" : "aliased"))"
      )
    } else {
      parts.append("parent=nil")
    }
    if let host = node.evaluationHost {
      let stored = nodesByNodeID[host.viewNodeID]
      parts.append(
        "evalHost=\(host.viewNodeID)/\(stored == nil ? "unstored" : (stored === host ? "stored" : "aliased"))"
      )
    } else {
      parts.append("evalHost=nil")
    }
    let hostingAnchors = lifetimeAnchors.anchors(for: nodeID).compactMap { anchor -> ViewNodeID? in
      guard case .hostedDetached(let hostID) = anchor else {
        return nil
      }
      return hostID
    }
    if hostingAnchors.isEmpty {
      parts.append("hosted=none")
    } else {
      let hosts = hostingAnchors.map { hostID in
        "\(hostID)/\(nodesByNodeID[hostID] == nil ? "unstored" : "stored")"
      }
      parts.append("hosted=\(hosts.joined(separator: "+"))")
    }
    parts.append("lifecycle=\(node.lifecycleState)")
    return parts.joined(separator: " ")
  }
}
