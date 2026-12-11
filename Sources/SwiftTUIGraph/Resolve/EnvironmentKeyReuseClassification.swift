import Synchronization

/// Marks a package-owned key whose value may have unattributed consumers:
/// some read of it is not recorded against the node that reads, so a change of
/// the value denies reuse instead of being argued away by a reader set.
/// External keys cannot adopt this package-only marker and remain reader-scoped.
package protocol UnattributedEnvironmentKey {}

/// A per-key proof that every production consumer is attributed during resolve,
/// which certifies a package-owned key back to reader attribution.
/// Certification also enables writer tracking and must be backed by the memo
/// shadow oracle and dedicated unread/reader boundary tests. A read-site audit
/// alone is insufficient: FocusedValues exposed a preference-collection escape
/// that such an audit missed. Keys with untracked text/layout reads stay
/// ``UnattributedEnvironmentKey``. Adopt this marker only for an explicitly
/// qualified key.
///
/// A package-owned key adopts exactly one of the two markers. The conformance
/// is the declaration of that decision; the production-key ownership test
/// refuses a key that carries neither or both.
package protocol ReaderAttributedEnvironmentKey {}

/// External keys use attributed public reads. A framework key marked
/// ``UnattributedEnvironmentKey`` denies because internal resolve/draw paths
/// can consume its value untracked. A framework key marked
/// ``ReaderAttributedEnvironmentKey`` is certified and classifies like an
/// external key.
///
/// This cache is lock guarded because the environment setter is nonisolated.
/// Classification stays beside the metatype; only its ObjectIdentifier crosses
/// into the dependency-recording closure. No reflected name is a proof of key
/// ownership or read attribution.
package enum EnvironmentKeyReuseClassification {
  private static let classificationsByKey = Mutex<[ObjectIdentifier: Bool]>([:])

  package static func isReaderAttributedOnly(_ keyType: Any.Type) -> Bool {
    let key = ObjectIdentifier(keyType)
    return classificationsByKey.withLock { classifications in
      if let cached = classifications[key] { return cached }
      // A key that carried both markers would classify as unattributed, the
      // denying direction.
      let classification = !(keyType is any UnattributedEnvironmentKey.Type)
      classifications[key] = classification
      return classification
    }
  }
}
