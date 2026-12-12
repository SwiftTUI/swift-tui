/// The authored item and logical row behind a collection's keyboard focus.
package struct CollectionFocusTarget: Equatable, Sendable {
  package var itemIdentity: Identity
  package var rowIndex: Int

  package init(itemIdentity: Identity, rowIndex: Int) {
    self.itemIdentity = itemIdentity
    self.rowIndex = rowIndex
  }
}

/// A control whose rows share one stop in sequential keyboard navigation.
/// The node distinguishes live owners; detached snapshots retain the authored identity.
package struct CompositeFocusOwner: Equatable, Sendable {
  package var nodeID: ViewNodeID?
  package var identity: Identity

  package init(nodeID: ViewNodeID?, identity: Identity) {
    self.nodeID = nodeID
    self.identity = identity
  }
}

/// A focusable region extracted from the placed tree.
/// Equality deliberately includes `package`-level bookkeeping fields (F120).
/// These types carry change detection through the frame pipeline.
/// Thus, externally identical values can compare `!=` if internal routing or bookkeeping differs.
/// Public consumers must not treat `==` as
/// visible-field equality.
///
/// Four fields put a region in a group. Each group has its own purpose:
///
/// | Field | What it groups | Who reads it |
/// | --- | --- | --- |
/// | `scopePath` | The focus scopes around the region, outermost first. | Key commands and drops walk it. A directional move prefers the longest common path, and focus that lost its region stays in the deepest scope that is left. Default focus looks for its scope in it. |
/// | `sectionIdentity` | The innermost `focusSection()` around the region. A collection row outside a section has its collection here. | A directional move takes a region of the same section first. Focus that lost its region goes to the same section first. |
/// | `compositeTraversalOwner` | The rows of one control that are one stop for Tab. | Tab and Shift-Tab leave the control instead of visiting its other rows. |
/// | `modalFocusScopePath` | The innermost modal presentation around the region, as its scope path. | A key press stops there on its way outward. Focus is saved when the path changes, and an accessibility focus request must be inside it. |
///
/// `FocusTracker` makes the moves, and `RunLoop` dispatches the keys.
public struct FocusRegion: Equatable, Sendable {
  public var identity: Identity
  public var rect: CellRect
  public var focusInteractions: FocusInteractions
  /// The graph node that produced this focus target, including synthetic rows.
  package var ownerNodeID: ViewNodeID?
  /// The producing value's identity. A fused modifier node can have a
  /// different structural identity from its List or other control payload.
  package var ownerIdentity: Identity?
  /// The authored item behind positional list focus or a table's active row.
  package var collectionFocusTarget: CollectionFocusTarget? = nil
  /// Whether this collection row is its collection's active row (the
  /// selection, or the keyboard cursor of a multiple selection). Initial
  /// adoption and linear traversal that land on another row of the same
  /// collection enter it here instead.
  package var isCollectionEntry = false
  package var scopePath: [Identity]
  package var sectionIdentity: Identity?
  /// Independent of authored focus sections, which visit every descendant.
  package var compositeTraversalOwner: CompositeFocusOwner? = nil
  package var modalFocusScopePath: [Identity]?

  public init(
    identity: Identity,
    rect: CellRect,
    focusInteractions: FocusInteractions = .automatic,
    scopePath: [Identity] = [],
    sectionIdentity: Identity? = nil
  ) {
    self.identity = identity
    self.rect = rect
    self.focusInteractions = focusInteractions
    self.ownerNodeID = nil
    self.ownerIdentity = nil
    self.scopePath = scopePath
    self.sectionIdentity = sectionIdentity
    self.modalFocusScopePath = nil
  }

  package init(
    identity: Identity,
    rect: CellRect,
    focusInteractions: FocusInteractions = .automatic,
    scopePath: [Identity] = [],
    sectionIdentity: Identity? = nil,
    modalFocusScopePath: [Identity]?,
    ownerNodeID: ViewNodeID? = nil,
    ownerIdentity: Identity? = nil,
    collectionFocusTarget: CollectionFocusTarget? = nil,
    compositeTraversalOwner: CompositeFocusOwner? = nil
  ) {
    self.identity = identity
    self.rect = rect
    self.focusInteractions = focusInteractions
    self.ownerNodeID = ownerNodeID
    self.ownerIdentity = ownerIdentity
    self.collectionFocusTarget = collectionFocusTarget
    self.compositeTraversalOwner = compositeTraversalOwner
    self.scopePath = scopePath
    self.sectionIdentity = sectionIdentity
    self.modalFocusScopePath = modalFocusScopePath
  }
}

/// A region that an assistive action can address without keyboard focus: a
/// virtual control, a hosted collection item, a tab, or a control that keeps
/// its actions while it is static or disabled.
///
/// It is not a keyboard stop. Focus traversal reads ``FocusRegion`` values
/// only, so a region of this type never takes keyboard focus. Its `route`
/// records the scope and the owner in the shape that a focus region has,
/// because an action is checked against the same modal boundary and the same
/// owner. Equality includes the `package`-level bookkeeping of the route
/// (F120).
package struct AccessibilityActionRegion: Equatable, Sendable {
  /// Where the action lands, in which scope, and which node owns it.
  package var route: FocusRegion

  package init(_ route: FocusRegion) {
    self.route = route
  }

  package init(
    identity: Identity,
    rect: CellRect,
    focusInteractions: FocusInteractions = .automatic,
    scopePath: [Identity] = [],
    sectionIdentity: Identity? = nil,
    modalFocusScopePath: [Identity]?,
    ownerNodeID: ViewNodeID? = nil,
    ownerIdentity: Identity? = nil
  ) {
    route = FocusRegion(
      identity: identity, rect: rect, focusInteractions: focusInteractions,
      scopePath: scopePath, sectionIdentity: sectionIdentity,
      modalFocusScopePath: modalFocusScopePath,
      ownerNodeID: ownerNodeID, ownerIdentity: ownerIdentity)
  }

  package var identity: Identity {
    get { route.identity }
    set { route.identity = newValue }
  }
}

/// Scroll metadata extracted for a scrollable node.
/// Equality deliberately includes `package`-level bookkeeping fields (F120).
/// These types carry change detection through the frame pipeline.
/// Thus, externally identical values can compare `!=` if internal routing or bookkeeping differs.
/// Public consumers must not treat `==` as
/// visible-field equality.
package struct LazyScrollAnchorCorrection: Equatable, Sendable {
  package var requestedOffset: CellPoint
  package var correctedOffset: CellPoint

  package init(requestedOffset: CellPoint, correctedOffset: CellPoint) {
    self.requestedOffset = requestedOffset
    self.correctedOffset = correctedOffset
  }
}

/// The measured collection window in cell units, separate from its row-based
/// navigation currency. Fixed chrome and overflow indicators make the last
/// legal row anchor differ from a plain `contentHeight - viewportHeight` clamp.
package struct CollectionScrollPosition: Equatable, Sendable {
  package var cellOffset: Int
  package var isAtStart: Bool
  package var isAtEnd: Bool

  package init(cellOffset: Int, isAtStart: Bool, isAtEnd: Bool) {
    self.cellOffset = cellOffset
    self.isAtStart = isAtStart
    self.isAtEnd = isAtEnd
  }
}

public struct ScrollRoute: Equatable, Sendable {
  package var collectionScrollPosition: CollectionScrollPosition? = nil
  package var collectionScrollLayout: CollectionScrollLayout? = nil
  /// The rows the collection registered row actions and pointer routes for
  /// at resolve (its interaction band), or `nil` when it registers none or
  /// registers every row. See ``collectionInteractionBandIsStale``.
  package var collectionInteractionRows: Range<Int>? = nil

  /// Authored motion policy at this route, refreshed with each semantic frame.
  package var reducesMotion = false
  package var scrollAnchorCorrection: LazyScrollAnchorCorrection? = nil
  /// The largest row anchor from whole-row fitting, including the space taken
  /// by fixed chrome and indicators. It can differ from a cell-offset clamp.
  package var collectionMaximumAnchorRow: Int? = nil
  public var identity: Identity
  package var viewNodeID: ViewNodeID?
  public var viewportRect: CellRect
  public var contentBounds: CellRect
  /// The current clamped scroll offset of this region. The default is `.zero`.
  /// The web-host presentation boundary gets this value from the live scroll-position registry.
  /// It publishes the value as scroll-extent metadata.
  /// The browser host uses this metadata for scroll chaining.
  /// It captures the wheel only while the region can scroll in that direction.
  public var contentOffset: CellPoint
  /// Walk-parent identities recorded at each identity re-root boundary above
  /// this route in the placed tree, outermost first (empty when the route
  /// lives in its ancestors' identity space). An explicit `.id(_:)` re-roots
  /// the route's identity out of structural scopes like a `ScrollViewReader`'s;
  /// scope matching falls back to this chain when no identity-prefix route
  /// matched.
  package var structuralHostChain: [Identity]

  public init(
    identity: Identity,
    viewportRect: CellRect,
    contentBounds: CellRect,
    contentOffset: CellPoint = .zero
  ) {
    self.identity = identity
    viewNodeID = nil
    self.viewportRect = viewportRect
    self.contentBounds = contentBounds
    self.contentOffset = contentOffset
    structuralHostChain = []
  }

  package init(
    identity: Identity,
    viewNodeID: ViewNodeID?,
    viewportRect: CellRect,
    contentBounds: CellRect,
    contentOffset: CellPoint = .zero,
    structuralHostChain: [Identity] = []
  ) {
    self.identity = identity
    self.viewNodeID = viewNodeID
    self.viewportRect = viewportRect
    self.contentBounds = contentBounds
    self.contentOffset = contentOffset
    self.structuralHostChain = structuralHostChain
  }
}

package enum ScrollTargetRole: Equatable, Sendable {
  case view
  case lazyElement
}

package struct ScrollTarget: Equatable, Sendable {
  package var isEstimated: Bool = false
  package var identity: Identity
  package var scrollIdentity: Identity
  package var rect: CellRect
  package var role: ScrollTargetRole

  package init(
    identity: Identity,
    scrollIdentity: Identity,
    rect: CellRect,
    role: ScrollTargetRole = .view
  ) {
    self.identity = identity
    self.scrollIdentity = scrollIdentity
    self.rect = rect
    self.role = role
  }
}

package struct ScrollTargetQuery: Equatable, Sendable {
  package var identity: Identity?
  package var explicitIDComponent: IdentityComponent?
  /// Recovery must not reveal a replacement item at a synthetic row index.
  package var expectedCollectionRowIndex: Int? = nil

  package init(
    identity: Identity? = nil,
    explicitIDComponent: IdentityComponent? = nil
  ) {
    self.identity = identity
    self.explicitIDComponent = explicitIDComponent
  }
}

/// Accessibility metadata extracted for assistive-technology consumers.
/// Equality deliberately includes `package`-level bookkeeping fields (F120).
/// These types carry change detection through the frame pipeline.
/// Thus, externally identical values can compare `!=` if internal routing or bookkeeping differs.
/// Public consumers must not treat `==` as
/// visible-field equality.
public struct AccessibilityNode: Equatable, Sendable {
  /// Opaque live-node token. Never synthesize this from the authored identity.
  public var typedActionTarget: AccessibilityActionTarget?
  public var actionTarget: String? {
    get { typedActionTarget?.rawValue }
    set { typedActionTarget = newValue.map(AccessibilityActionTarget.init(rawValue:)) }
  }
  public var properties: AccessibilityProperties? = nil
  public var control: AccessibilityControlState? = nil
  /// Placed option routes, keyed by the control's opaque selection tokens.
  package var selectionOptionRects: [String: CellRect] = [:]
  public var isEnabled: Bool = true
  /// Assistive semantic focus, independent of keyboard focus.
  public var isAccessibilityFocused: Bool = false
  /// Authored named navigation groups, in addition to native role navigation.
  public var navigationCategories: [String] = []
  package var actionIdentity: Identity? = nil
  /// The node's own occurrence-qualified identity when it lies in a later
  /// duplicate (an `ID[x#n]` component) and differs from the reported,
  /// occurrence-free ``identity``: static text, structural list items and
  /// cells. `nil` for every other node.
  package var occurrenceIdentity: Identity? = nil
  /// Combined descendants retain their own committed routing and lifetime checks.
  package var combinedActions: [String: AccessibilityCombinedAction] = [:]
  package var viewNodeID: ViewNodeID?
  public var identity: Identity
  public var parentIdentity: Identity?
  public var rect: CellRect
  public var role: AccessibilityRole
  public var label: String?
  public var hint: String?
  public var hidden: Bool
  public var liveRegion: AccessibilityPoliteness?
  public var cursorAnchor: CellPoint?
  /// Native text reading and selection metadata. Absent for secure inputs.
  public var textInput: AccessibilityTextInput? = nil

  public init(
    identity: Identity,
    parentIdentity: Identity? = nil,
    rect: CellRect,
    role: AccessibilityRole,
    label: String? = nil,
    hint: String? = nil,
    hidden: Bool = false,
    liveRegion: AccessibilityPoliteness? = nil,
    cursorAnchor: CellPoint? = nil
  ) {
    viewNodeID = nil
    self.identity = identity
    self.parentIdentity = parentIdentity
    self.rect = rect
    self.role = role
    self.label = label
    self.hint = hint
    self.hidden = hidden
    self.liveRegion = liveRegion
    self.cursorAnchor = cursorAnchor
  }

  package init(
    viewNodeID: ViewNodeID?,
    identity: Identity,
    parentIdentity: Identity? = nil,
    rect: CellRect,
    role: AccessibilityRole,
    label: String? = nil,
    hint: String? = nil,
    hidden: Bool = false,
    liveRegion: AccessibilityPoliteness? = nil,
    cursorAnchor: CellPoint? = nil
  ) {
    self.viewNodeID = viewNodeID
    self.identity = identity
    self.parentIdentity = parentIdentity
    self.rect = rect
    self.role = role
    self.label = label
    self.hint = hint
    self.hidden = hidden
    self.liveRegion = liveRegion
    self.cursorAnchor = cursorAnchor
  }
}

package struct AccessibilityCombinedAction: Equatable, Sendable {
  package let identity: Identity
  package let owner: ViewNodeID
  package let action: AccessibilityAction
  package let enabled: Bool
  package let readOnly: Bool
  package init(
    identity: Identity, owner: ViewNodeID, action: AccessibilityAction,
    enabled: Bool, readOnly: Bool
  ) {
    self.identity = identity
    self.owner = owner
    self.action = action
    self.enabled = enabled
    self.readOnly = readOnly
  }
}
