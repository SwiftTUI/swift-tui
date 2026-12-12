// Invalidation across a presentation portal: the identities of an overlay entry
// and of the host that resolves it.

extension ViewGraph {
  package func translatePresentationPortalInvalidations(
    _ identities: Set<Identity>,
    portalRootIdentity: Identity,
    activeOverlayEntryIdentities: Set<Identity> = []
  ) -> Set<Identity> {
    // The live-entry census scans every graph identity; mapped identities
    // never consult it, so defer the union until the FIRST unmapped
    // identity actually needs a translation target (F168).
    var activeEntryIdentities = activeOverlayEntryIdentities
    var censusComputed = false
    return Set(
      identities.map { identity in
        guard nodeIfExists(for: identity) == nil else {
          return identity
        }
        if !censusComputed {
          censusComputed = true
          activeEntryIdentities.formUnion(
            presentationOverlayEntryIdentities(portalRootIdentity: portalRootIdentity)
          )
        }
        return presentationPortalInvalidationTarget(
          for: identity,
          portalRootIdentity: portalRootIdentity,
          activeOverlayEntryIdentities: activeEntryIdentities
        ) ?? identity
      }
    )
  }

  private func presentationPortalInvalidationTarget(
    for identity: Identity,
    portalRootIdentity: Identity,
    activeOverlayEntryIdentities: Set<Identity>
  ) -> Identity? {
    if isPresentationOverlayEntryIdentity(
      identity,
      portalRootIdentity: portalRootIdentity
    ) {
      var candidate = identity.parent
      while let current = candidate {
        guard
          isPresentationOverlayEntryIdentity(
            current,
            portalRootIdentity: portalRootIdentity
          )
        else {
          break
        }
        if nodeIfExists(for: current) != nil {
          return current
        }
        candidate = current.parent
      }
    }

    let overlayHostIdentity = presentationOverlayHostIdentity(
      portalRootIdentity: portalRootIdentity
    )
    // Older invalidation producers split the entry component itself at slashes.
    // Match a complete active entry below the same host. Prefer the structural
    // form, then the longest matching legacy entry when owners share a prefix.
    let entries = activeOverlayEntryIdentities.sorted()
    let matchedEntry =
      entries.first { $0.isAncestor(of: identity) }
      ?? {
        guard overlayHostIdentity.isAncestor(of: identity) else { return nil }
        let suffix = identity.typedComponents.dropFirst(overlayHostIdentity.typedComponents.count)
        return entries.filter { entry in
          guard let key = entry.lastComponent?.rawValue, key.contains("/") else { return false }
          let legacy = key.split(separator: "/")
          return suffix.lazy.map(\.rawValue).starts(with: legacy, by: { $0 == $1 })
        }.max { ($0.lastComponent?.rawValue.count ?? 0) < ($1.lastComponent?.rawValue.count ?? 0) }
      }()
    if let entryIdentity = matchedEntry {
      for target in [
        entryIdentity.child(.named("body")),
        entryIdentity,
        overlayHostIdentity,
      ] {
        if nodeIfExists(for: target) != nil {
          return target
        }
      }
    }
    if isPresentationOverlayEntryIdentity(identity, portalRootIdentity: portalRootIdentity),
      nodeIfExists(for: overlayHostIdentity) != nil
    {
      return overlayHostIdentity
    }
    // Do NOT fall back to the portal root for an unmapped overlay-entry
    // identity. The portal root is the graph root and an ancestor of the
    // content, so mapping an overlay-entry invalidation onto it sweeps the
    // entire disjoint background into the reuse-conflict cone — the dominant
    // sheet open/close-settle residual. Leaving it unmapped keeps the
    // identity disjoint from the background. Queueing a missing overlay entry
    // targets its nearest live ancestor, which can be the portal root.
    return nil
  }

  private func isPresentationOverlayEntryIdentity(
    _ identity: Identity,
    portalRootIdentity: Identity
  ) -> Bool {
    PresentationOverlayEntryIdentityScheme.isEntryIdentity(
      identity,
      portalRootIdentity: portalRootIdentity,
      entryRootOnly: false
    )
  }

  private func presentationOverlayHostIdentity(
    portalRootIdentity: Identity
  ) -> Identity {
    PresentationOverlayEntryIdentityScheme.hostIdentity(
      portalRootIdentity: portalRootIdentity
    )
  }

  private func presentationOverlayEntryIdentities(
    portalRootIdentity: Identity
  ) -> Set<Identity> {
    Set(
      nodeIDByIdentity.keys.filter {
        isPresentationOverlayEntryRootIdentity(
          $0,
          portalRootIdentity: portalRootIdentity
        )
      }
    )
  }

  private func isPresentationOverlayEntryRootIdentity(
    _ identity: Identity,
    portalRootIdentity: Identity
  ) -> Bool {
    PresentationOverlayEntryIdentityScheme.isEntryIdentity(
      identity,
      portalRootIdentity: portalRootIdentity,
      entryRootOnly: true
    )
  }
}
