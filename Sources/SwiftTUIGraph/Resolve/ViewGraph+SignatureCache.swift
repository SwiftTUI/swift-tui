// The signature cache: reuse of a resolved subtree under a signature that its
// caller computes.

extension ViewGraph {
  /// Serves a resolved subtree from the signature cache: the third reuse
  /// mechanism, beside retained reuse and memo reuse. A caller outside the
  /// invalidation tracker's reach (today the toolbar strip) stores a subtree
  /// under a namespace, an owner and a signature it computes itself; the
  /// entry is served only while the signature, the environment and the
  /// transaction still match and the cached node passes `canReuse`.
  package func signatureCachedResolvedNode(
    namespace: SignatureCacheNamespace,
    owner: Identity,
    signature: AnyID,
    environment: EnvironmentSnapshot,
    transaction: TransactionSnapshot
  ) -> ResolvedNode? {
    // Every denial branch records a `cache-*` reason (F94) so this path is
    // diagnosable through the same `[REUSE-TRACE]` histogram as its
    // `reusableSnapshot` siblings; `record` self-guards on `isEnabled`.
    let key = SignatureCacheKey(namespace: namespace, owner: owner)
    guard var entry = signatureCache[key] else {
      ReuseDenialTrace.record(.cacheMiss)
      return nil
    }
    guard entry.signature == signature else {
      ReuseDenialTrace.record(.cacheStaleSignature)
      return nil
    }

    let cachedNode =
      entry.node.viewNodeID.flatMap { nodeIfExists(for: $0) }
      ?? nodeIfExists(for: entry.node.identity)
    guard let node = cachedNode else {
      signatureCache.removeValue(forKey: key)
      ReuseDenialTrace.record(.cacheNodeDeparted)
      return nil
    }

    guard entry.node.environmentSnapshot == environment else {
      ReuseDenialTrace.record(.cacheEnvironmentMismatch)
      return nil
    }
    guard entry.node.transactionSnapshot.isReuseEquivalent(to: transaction) else {
      ReuseDenialTrace.record(.cacheTransactionMismatch)
      return nil
    }

    if entry.frameID == currentFrameID {
      return entry.node
    }

    guard
      node.canReuse(
        frameID: currentFrameID,
        environment: environment,
        transaction: transaction
      )
    else {
      if ReuseDenialTrace.isEnabled {
        // Trace-only second evaluation: the production guard stays the
        // boolean fast path; the reason lookup runs only when tracing.
        let reason =
          node.canReuseDenialReason(
            frameID: currentFrameID,
            environment: environment,
            transaction: transaction
          ) ?? .canReuseDenied
        ReuseDenialTrace.record(reason.cached)
      }
      return nil
    }

    entry.node = node.snapshot()
    entry.frameID = currentFrameID
    signatureCache[key] = entry
    return entry.node
  }

  /// The signature the signature cache last stored for `owner` in `namespace`,
  /// independent of whether that entry would currently be served (its
  /// environment or transaction may have moved on). Lets a late-preference
  /// consumer tell "the item set changed" apart from "the cache merely
  /// missed" — a focus move inside a text field changes the environment
  /// every frame, and treating that miss as a content change re-arms the
  /// toolbar host's follow-up frame forever.
  package func signatureCacheStoredSignature(
    namespace: SignatureCacheNamespace,
    owner: Identity
  ) -> AnyID? {
    signatureCache[SignatureCacheKey(namespace: namespace, owner: owner)]?
      .signature
  }

  package func storeInSignatureCache(
    namespace: SignatureCacheNamespace,
    owner: Identity,
    signature: AnyID,
    node: ResolvedNode
  ) {
    let key = SignatureCacheKey(namespace: namespace, owner: owner)
    signatureCache[key] = SignatureCacheEntry(
      signature: signature,
      node: node,
      frameID: currentFrameID
    )
  }
}
