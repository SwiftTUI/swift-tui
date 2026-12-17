package struct ChildDescriptor: Hashable, Sendable {
  package var identity: Identity
  package var structuralPath: StructuralPath
  package var entityIdentity: EntityIdentity?
  package var entityStructuralPath: StructuralPath?
  package var kind: NodeKind
  /// Refines the node kind with a stable per-Swift-type
  /// discriminator when one is available.  Two descriptors with the same
  /// kind but different non-nil discriminators are unequal:
  /// this catches accidental kind-name collisions that a String-only
  /// comparison would silently fuse.  When either side is `nil` (legacy
  /// call site or in-progress migration) the comparison falls back to
  /// the kind, so partial migrations don't produce structural churn.
  package var typeDiscriminator: ObjectIdentifier?

  package init(
    identity: Identity,
    structuralPath: StructuralPath? = nil,
    entityIdentity: EntityIdentity? = nil,
    entityStructuralPath: StructuralPath? = nil,
    kind: NodeKind,
    typeDiscriminator: ObjectIdentifier? = nil
  ) {
    self.identity = identity
    self.structuralPath = structuralPath ?? StructuralPath(identity: identity)
    self.entityIdentity = entityIdentity
    self.entityStructuralPath = entityStructuralPath
    self.kind = kind
    self.typeDiscriminator = typeDiscriminator
  }

  package init(resolvedNode: ResolvedNode) {
    identity = resolvedNode.identity
    structuralPath = resolvedNode.structuralPath
    entityIdentity = resolvedNode.entityIdentity
    entityStructuralPath = resolvedNode.entityStructuralPath
    kind = resolvedNode.kind
    typeDiscriminator = resolvedNode.typeDiscriminator
  }

  // Wildcard compatibility is not transitive: a legacy child can match
  // either of two mutually incompatible types. Dictionary keys need strict
  // equality, so each matching pass explicitly includes or omits the type.
  struct MatchKey: Hashable {
    let path: StructuralPath
    let entity: EntityIdentity?
    let kind: NodeKind
    var type: ObjectIdentifier?
  }

  func matchKey(includingType: Bool) -> MatchKey {
    MatchKey(
      path: reconciliationStructuralPath,
      entity: entityIdentity,
      kind: kind,
      type: includingType ? typeDiscriminator : nil
    )
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.matchKey(includingType: false) == rhs.matchKey(includingType: false)
      && ResolvedNode.typeDiscriminatorsCompatible(lhs.typeDiscriminator, rhs.typeDiscriminator)
  }

  package func hash(into hasher: inout Hasher) {
    // Equal typed and legacy descriptors must still hash identically.
    hasher.combine(matchKey(includingType: false))
  }

  private var reconciliationStructuralPath: StructuralPath {
    guard entityIdentity != nil,
      let entityStructuralPath,
      entityStructuralPath.isAncestor(of: structuralPath)
    else {
      return structuralPath
    }

    let prefix = entityStructuralPath.parent?.components ?? []
    let suffix = structuralPath.components.dropFirst(entityStructuralPath.components.count)
    return StructuralPath(components: prefix + suffix)
  }
}

extension ResolvedNode {
  package func duplicateEntityIdentityRuntimeIssues() -> [RuntimeIssue] {
    var issues: [RuntimeIssue] = []
    var reported: Set<DuplicateEntityIdentityIssueKey> = []

    // Report in document order, including an indexed source's own diagnostics
    // before its realized children. This runs on the browser worker at commit.
    walkPreorder { node, _ in
      if let entityIdentity = node.entityIdentity,
        entityIdentity.occurrence > 0
      {
        let sourcePath = node.entityStructuralPath ?? node.structuralPath
        let key = DuplicateEntityIdentityIssueKey(
          value: entityIdentity.value,
          occurrence: entityIdentity.occurrence,
          sourcePath: sourcePath
        )

        if reported.insert(key).inserted {
          issues.append(
            RuntimeIssue(
              severity: .warning,
              code: .Identity.duplicateEntity, origin: .app,
              message:
                "Duplicate entity id \(entityIdentity.debugDescription) resolved at occurrence \(entityIdentity.occurrence) for \(node.kind) in structural slot \(sourcePath.description); lifetime matching is deterministic but duplicate ids are undefined user input.",
              identity: node.identity
            )
          )
        }
      }

      if let source = node.indexedChildSource {
        issues.append(contentsOf: source.duplicateEntityIssues)
      }
      return .descend
    }
    return issues
  }
}

private struct DuplicateEntityIdentityIssueKey: Hashable {
  var value: AnyID
  var occurrence: Int
  var sourcePath: StructuralPath
}
