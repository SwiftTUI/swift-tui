/// The kind of a presentation that an app declares and the portal shows.
///
/// There are eight kinds and six coordinators. A ``PresentationToken`` has
/// the kind that was declared, and ``coordinatorKind`` gives the kind of the
/// coordinator that hosts it.
package enum PresentationKind: String, Hashable, Sendable, CaseIterable {
  case alert, confirmationDialog, menu, sheet, fullScreenCover, popover, popoverTip, toast

  /// The kind of the coordinator that hosts this kind. The sheet coordinator
  /// also hosts a full-screen cover, and the popover coordinator also hosts a
  /// popover tip. Each other kind has its own coordinator.
  package var coordinatorKind: PresentationKind {
    switch self {
    case .fullScreenCover: .sheet
    case .popoverTip: .popover
    case .alert, .confirmationDialog, .menu, .sheet, .popover, .toast: self
    }
  }

  /// The name of the overlay entries that this kind's coordinator makes. It
  /// is the view kind of an entry's node and the start of the entry's
  /// identity component, so the six spellings must not change.
  package var overlayEntryKindName: String {
    switch self {
    case .alert: "AlertPresentation"
    case .confirmationDialog: "ConfirmationDialogPresentation"
    case .sheet, .fullScreenCover: "SheetPresentation"
    case .popover, .popoverTip: "PopoverPresentation"
    case .menu: "MenuPresentation"
    case .toast: "ToastPresentation"
    }
  }
}

/// The modifier or item that owns a portal attachment.
package enum PresentationToken: Hashable, Sendable, CustomStringConvertible {
  case family(PresentationKind)
  case item(PresentationKind, AnyID)
  /// A toast, by its position among the toast declarations on its source. A
  /// toast never has the token `.family(.toast)`.
  case toast(ordinal: Int)
  case imperative(String)

  /// The kind that was declared. An imperative token has none.
  package var kind: PresentationKind? {
    switch self {
    case .family(let kind), .item(let kind, _): kind
    case .toast: .toast
    case .imperative: nil
    }
  }

  package var description: String {
    switch self {
    case .family(let kind): kind.rawValue
    case .item(let kind, let value): "\(kind.rawValue):\(value.reflectedValue)"
    case .toast(let ordinal): ordinal == 0 ? "toast" : "toast[\(ordinal)]"
    case .imperative(let name): name
    }
  }
}

/// Stable identity for content declared in one subtree and hosted by a portal root.
package struct PortalEntryID: Hashable, Sendable, CustomStringConvertible,
  CustomDebugStringConvertible, ExpressibleByStringLiteral
{
  package init(stringLiteral value: String) { self = .imperative(value) }

  package static func imperative(_ id: String) -> Self {
    Self(
      sourceIdentity: Identity(components: ["__ImperativePresentation", id]), token: .imperative(id)
    )
  }

  /// Structural IDs historically reflected the caller's string when minting ForEach paths.
  package var debugDescription: String {
    if case .imperative(let name) = token { return String(reflecting: name) }
    return String(reflecting: description)
  }

  package var sourceIdentity: Identity
  package var sourceStructuralPath: StructuralPath
  package var sourceEntityIdentity: EntityIdentity?
  package var token: PresentationToken

  package init(
    sourceIdentity: Identity,
    sourceStructuralPath: StructuralPath? = nil,
    sourceEntityIdentity: EntityIdentity? = nil,
    token: PresentationToken
  ) {
    self.sourceIdentity = sourceIdentity
    self.sourceStructuralPath = sourceStructuralPath ?? StructuralPath(identity: sourceIdentity)
    self.sourceEntityIdentity = sourceEntityIdentity
    self.token = token
  }

  /// A declaration keeps its activation when its entity moves to another slot.
  /// Without an entity, the declaring node's identity is the lifetime boundary.
  package static func == (lhs: Self, rhs: Self) -> Bool {
    guard lhs.token == rhs.token, lhs.sourceEntityIdentity == rhs.sourceEntityIdentity else {
      return false
    }
    return lhs.sourceEntityIdentity != nil || lhs.sourceIdentity == rhs.sourceIdentity
  }

  package func hash(into hasher: inout Hasher) {
    hasher.combine(token)
    hasher.combine(sourceEntityIdentity)
    if sourceEntityIdentity == nil { hasher.combine(sourceIdentity) }
  }

  package func hasSameAttachment(as other: Self) -> Bool {
    self == other && sourceIdentity == other.sourceIdentity
      && sourceStructuralPath == other.sourceStructuralPath
  }

  package var description: String {
    if let sourceEntityIdentity {
      return "entity:\(sourceEntityIdentity.scopedDescription)#\(token)"
    }
    return "\(sourceIdentity.path)#\(token)"
  }

  package enum OwnerKey: Hashable, Sendable, CustomStringConvertible {
    case entity(EntityIdentity, token: PresentationToken)
    case source(StructuralPath, token: PresentationToken)

    package var description: String {
      switch self {
      case .entity(let entity, let token): "entity:\(entity.scopedDescription)#\(token)"
      case .source(let path, let token): "source:\(path)#\(token)"
      }
    }
  }

  package var ownerStableKey: OwnerKey {
    if let sourceEntityIdentity { return .entity(sourceEntityIdentity, token: token) }
    return .source(sourceStructuralPath, token: token)
  }

  package var placementStableKey: String {
    "entry:\(sourceStructuralPath.description)#\(token)"
  }

  package func declarationOwnerEdge(
    placementRoot: StructuralPath
  ) -> DeclarationOwnerEdge {
    DeclarationOwnerEdge(
      sourceIdentity: sourceIdentity,
      sourceStructuralPath: sourceStructuralPath,
      sourceEntityIdentity: sourceEntityIdentity,
      placementRoot: placementRoot,
      token: token
    )
  }
}

/// Typed back-edge from a placed portal entry to the node that declared it.
package struct DeclarationOwnerEdge: Hashable, Sendable {
  package var sourceIdentity: Identity
  package var sourceStructuralPath: StructuralPath
  package var sourceEntityIdentity: EntityIdentity?
  package var placementRoot: StructuralPath
  package var token: PresentationToken

  package init(
    sourceIdentity: Identity,
    sourceStructuralPath: StructuralPath,
    sourceEntityIdentity: EntityIdentity?,
    placementRoot: StructuralPath,
    token: PresentationToken
  ) {
    self.sourceIdentity = sourceIdentity
    self.sourceStructuralPath = sourceStructuralPath
    self.sourceEntityIdentity = sourceEntityIdentity
    self.placementRoot = placementRoot
    self.token = token
  }
}

/// Whether an overlay should leave base interaction available.
package enum PortalModalPolicy: Equatable, Sendable {
  case nonModal
  case disablesBaseInteraction
}

/// Shared ordering key for painting, hit testing, and Escape dismissal.
/// Activation recency crosses family boundaries so a nested presentation
/// appears above its presenter. Family priority breaks activation ties.
package struct PortalOrdering: Equatable, Sendable {
  package var zIndex: Int
  package var activationOrdinal: Int
  package var stableTieBreaker: String

  package init(
    zIndex: Int,
    activationOrdinal: Int,
    stableTieBreaker: String
  ) {
    self.zIndex = zIndex
    self.activationOrdinal = activationOrdinal
    self.stableTieBreaker = stableTieBreaker
  }
}

package func portalOrderingPrecedes(
  _ lhs: PortalOrdering,
  _ rhs: PortalOrdering
) -> Bool {
  if lhs.activationOrdinal != rhs.activationOrdinal {
    return lhs.activationOrdinal < rhs.activationOrdinal
  }
  if lhs.zIndex != rhs.zIndex {
    return lhs.zIndex < rhs.zIndex
  }
  return lhs.stableTieBreaker < rhs.stableTieBreaker
}

/// Dismiss route for an overlay entry.
package struct DismissStackEntry<ID: Hashable & Sendable>: Sendable {
  package var id: ID
  package var ordering: PortalOrdering
  package var acceptsEscape: Bool
  package var dismiss: @MainActor @Sendable () -> Void

  package init(
    id: ID,
    ordering: PortalOrdering,
    acceptsEscape: Bool,
    dismiss: @escaping @MainActor @Sendable () -> Void
  ) {
    self.id = id
    self.ordering = ordering
    self.acceptsEscape = acceptsEscape
    self.dismiss = dismiss
  }
}
