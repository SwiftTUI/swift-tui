import SwiftTUICore

// MARK: - View Update Guard

@MainActor
package enum ViewUpdateGuard {
  private static var depth = 0

  package static var isUpdating: Bool {
    depth > 0
  }

  package static func withViewUpdate<Result>(
    _ apply: () -> Result
  ) -> Result {
    depth += 1
    defer {
      depth -= 1
    }
    return apply()
  }
}

/// Refuses imperative presentation mutations issued while a view body is
/// being evaluated.
///
/// SwiftUI reports "Modifying state during view update" as a runtime warning
/// and leaves the outcome undefined. SwiftTUI warns the same way in every
/// build configuration and defines the outcome: the mutation is refused, in
/// this frame and in every later one (`PresentationPortalState` does not
/// replay it at commit). Each refusal records one
/// `presentation.mutationDuringViewUpdate` warning through
/// `RuntimeIssueMailbox`, which surfaces it on the frame being
/// resolved and through the host's `RuntimeIssueSink`. Present or dismiss
/// from an action, a task, or a binding instead.
@MainActor
package enum PresentationMutationGuard {
  package static let mutationDuringViewUpdateCode = RuntimeIssue.Code.Presentation
    .mutationDuringViewUpdate.rawValue

  /// Test observer, called with the coordinator's message after each refusal
  /// is reported.
  package static var onInvalidMutation: (@MainActor (String) -> Void)?

  /// Returns whether the coordinator method `call` may take effect now. Each
  /// method is the reason of its own warning, so one view that makes two
  /// different calls gets two.
  package static func allowMutation(
    _ call: String
  ) -> Bool {
    guard !ViewUpdateGuard.isUpdating else {
      let message = "\(call) must not be called during view update."
      RuntimeIssueMailbox.record(
        RuntimeIssue(
          severity: .warning,
          code: mutationDuringViewUpdateCode, origin: .app,
          message: message + " The mutation was refused.",
          reason: .init(rawValue: call),
          identity: ViewNodeContext.current?.identity
        )
      )
      onInvalidMutation?(message)
      return false
    }
    return true
  }
}

// MARK: - Public Coordinator Interface

package struct PresentationCoordinatorHandle<Item: Identifiable & Sendable>: Sendable
where Item.ID: Sendable {
  package let snapshotLabel: String
  package let isAvailable: Bool
  private let presentHandler: @MainActor @Sendable (Item) -> Void
  private let dismissHandler: @MainActor @Sendable (Item.ID) -> Void
  private let activeItemHandler: (@MainActor @Sendable (Item.ID) -> Item?)?

  package init(
    snapshotLabel: String,
    isAvailable: Bool = true,
    present: @escaping @MainActor @Sendable (Item) -> Void,
    dismiss: @escaping @MainActor @Sendable (Item.ID) -> Void,
    activeItem: (@MainActor @Sendable (Item.ID) -> Item?)? = nil
  ) {
    self.snapshotLabel = snapshotLabel
    self.isAvailable = isAvailable
    presentHandler = present
    dismissHandler = dismiss
    activeItemHandler = activeItem
  }

  /// Presents `item`. During a view update the call is refused with a runtime
  /// warning (see `PresentationMutationGuard`).
  @MainActor
  package func present(
    _ item: Item
  ) {
    presentHandler(item)
  }

  /// Dismisses the item with `id`. During a view update the call is refused
  /// with a runtime warning (see `PresentationMutationGuard`).
  @MainActor
  package func dismiss(
    id: Item.ID
  ) {
    dismissHandler(id)
  }

  /// The live registry's currently-active item for `id`, if the handle is
  /// bound to a portal state. Deadline tasks consult this at fire time so a
  /// re-synced item dismisses through its current closure — the handle
  /// outlives per-frame draft registries, which are replaced wholesale at
  /// every commit.
  @MainActor
  package func activeItem(
    id: Item.ID
  ) -> Item? {
    activeItemHandler?(id)
  }

  package static func unavailable(
    _ snapshotLabel: String
  ) -> Self {
    Self(
      snapshotLabel: snapshotLabel,
      isAvailable: false,
      present: { _ in },
      dismiss: { _ in }
    )
  }
}

extension PresentationCoordinatorHandle: TypedReuseEqualityProviding {
  package func isEqualForReuse(to other: any Sendable) -> Bool {
    guard let other = other as? Self else {
      return false
    }
    // Handles are injected by one live portal state and route through that
    // state at call time; within a graph, family label + availability is the
    // stable semantic carrier. Unlike public custom environment actions there
    // is no user-authored closure surface here.
    return snapshotLabel == other.snapshotLabel
      && isAvailable == other.isAvailable
  }
}

@MainActor
package protocol PresentationCoordinator: AnyObject {
  associatedtype Item: Identifiable & Sendable where Item.ID: Sendable
  associatedtype Body: View

  static var zIndex: Int { get }

  init()

  @ViewBuilder
  func makeBody(for item: Item) -> Body

  func present(_ item: Item)
  func dismiss(id: Item.ID)
}

package enum PresentationOverlayCompositionPolicy: Sendable {
  /// Every active item owns a separately mounted overlay entry.
  case eachActiveItem

  /// Only the oldest active item is visible; later items wait in FIFO order.
  case oldestActiveItem

  /// One family-level entry renders the coordinator's aggregate item body.
  case aggregateNewestItem
}

@MainActor
package protocol ManagedPresentationCoordinator: PresentationCoordinator
where Item: PortalPresentationItem {
  static var modalPolicy: PortalModalPolicy { get }
  /// The kind that this coordinator hosts. It is one of the six kinds that
  /// ``PresentationKind/coordinatorKind`` returns.
  static var overlayKind: PresentationKind { get }
  static var overlayCompositionPolicy: PresentationOverlayCompositionPolicy { get }

  var isActive: Bool { get }
  var declaredSourceIdentities: Set<Identity> { get }
  var overlayItemsOldestFirst: [PresentationOverlayItem<Item>] { get }
  func activeItem(id: Item.ID) -> Item?
  func dismissAction(for item: Item) -> (@MainActor @Sendable () -> Void)?
  // Requirement (not just the extension default) so per-item policies like the
  // popover tip's read-only `.nonModal` dispatch dynamically through generic
  // coordinator boxes.
  func modalPolicy(for item: Item) -> PortalModalPolicy

  func beginSynchronizing()
  func sync(sourceIdentity: Identity, items: [Item])
  func endSynchronizing()
  func setImperativeInvalidationTarget(
    identity: Identity,
    invalidator: (any Invalidating)?
  )
  func makeCheckpoint() -> StoredPresentationCoordinatorCheckpoint<Item>
  func restoreCheckpoint(_ checkpoint: StoredPresentationCoordinatorCheckpoint<Item>)
}

extension ManagedPresentationCoordinator {
  package static var overlayCompositionPolicy: PresentationOverlayCompositionPolicy {
    .eachActiveItem
  }

  package func modalPolicy(
    for _: Item
  ) -> PortalModalPolicy {
    Self.modalPolicy
  }
}

// MARK: - Environment Handles

private enum AlertPresentationCoordinatorHandleKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue = PresentationCoordinatorHandle<PromptPresentationItem>.unavailable(
    "AlertPresentationCoordinatorHandle"
  )
}

private enum ConfirmationDialogPresentationCoordinatorHandleKey: EnvironmentKey,
  UnattributedEnvironmentKey
{
  static let defaultValue = PresentationCoordinatorHandle<PromptPresentationItem>.unavailable(
    "ConfirmationDialogPresentationCoordinatorHandle"
  )
}

private enum ToastPresentationCoordinatorHandleKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue = PresentationCoordinatorHandle<ToastPresentationItem>.unavailable(
    "ToastPresentationCoordinatorHandle"
  )
}

extension EnvironmentValues {
  /// Test seam for driving an alert through the portal's live environment.
  package var alertPresentationCoordinator: PresentationCoordinatorHandle<PromptPresentationItem> {
    get { self[AlertPresentationCoordinatorHandleKey.self] }
    set { self[AlertPresentationCoordinatorHandleKey.self] = newValue }
  }

  /// Test seam for driving a confirmation dialog through the portal's live environment.
  package var confirmationDialogPresentationCoordinator:
    PresentationCoordinatorHandle<PromptPresentationItem>
  {
    get { self[ConfirmationDialogPresentationCoordinatorHandleKey.self] }
    set { self[ConfirmationDialogPresentationCoordinatorHandleKey.self] = newValue }
  }

  package var toastPresentationCoordinator: PresentationCoordinatorHandle<ToastPresentationItem> {
    get { self[ToastPresentationCoordinatorHandleKey.self] }
    set { self[ToastPresentationCoordinatorHandleKey.self] = newValue }
  }

}

// MARK: - Declarative Reconciliation Preferences

/// Monotonic mint for declaration freshness. A presentation declaration is
/// value-carried (its payload is closures), so the portal cannot compare two
/// declarations' content — but it can tell a *re-built* declaration from a
/// committed one carried forward by a spared trigger leaf: every construction
/// mints a new generation.
@MainActor
package enum PresentationDeclarationGenerationMint {
  private static var nextGeneration: UInt64 = 0

  package static func next() -> UInt64 {
    nextGeneration &+= 1
    return nextGeneration
  }
}

@MainActor
package struct PresentationCoordinatorDeclaration: Sendable {
  /// The identity of the background: the resolved view that the presentation
  /// modifier is attached to. The portal uses it as the source identity of
  /// the declaration's entries. A dismiss invalidates the trigger leaf's
  /// identity and not this one; only a toast, which has no trigger leaf,
  /// invalidates its background.
  package var backgroundIdentity: Identity
  /// Construction-time mint — see ``PresentationDeclarationGenerationMint``.
  package var mintGeneration: UInt64
  /// The presenting declaration's inherited environment, captured when the
  /// declaration was built. Overlay entry composition resolves portal-hosted
  /// content under it (`ResolveContext.replacingEnvironmentValues`) so the
  /// presenter's authored environment reaches the presented content. `nil`
  /// for imperative presentations, which have no declaration context.
  package var sourceEnvironmentValues: EnvironmentValues?
  package var apply: @MainActor @Sendable (PresentationCoordinatorRegistry) -> Void

  package init(
    backgroundIdentity: Identity,
    apply: @escaping @MainActor @Sendable (PresentationCoordinatorRegistry) -> Void
  ) {
    self.backgroundIdentity = backgroundIdentity
    mintGeneration = PresentationDeclarationGenerationMint.next()
    self.apply = apply
  }
}

package struct PresentationCoordinatorDeclarationPreferenceValue: Sendable,
  CustomStringConvertible,
  CustomDebugStringConvertible
{
  package var declarations: [PresentationCoordinatorDeclaration] = []

  package var description: String {
    debugDescription
  }

  package var debugDescription: String {
    let backgroundPaths = declarations.map(\.backgroundIdentity.path)
    return "PresentationCoordinatorDeclarationPreferenceValue(\(backgroundPaths))"
  }
}

package enum PresentationCoordinatorDeclarationPreferenceKey: PreferenceKey {
  package static let defaultValue = PresentationCoordinatorDeclarationPreferenceValue()

  package static func reduce(
    value: inout PresentationCoordinatorDeclarationPreferenceValue,
    nextValue: () -> PresentationCoordinatorDeclarationPreferenceValue
  ) {
    value.declarations.append(contentsOf: nextValue().declarations)
  }
}

// MARK: - Hosting Root

package func presentationPortalIdentity(
  for contentRootIdentity: Identity
) -> Identity {
  Identity(
    components: [
      "__TerminalUIPortalHost",
      contentRootIdentity.path.isEmpty ? "$root" : contentRootIdentity.path,
    ])
}

package struct PresentationPortalRoot<Content: View>: PrimitiveView, IterativeResolvableView {
  package var content: Content
  package var portalState: PresentationPortalDraft
  package var contentRootIdentity: Identity

  package init(
    content: Content,
    portalState: PresentationPortalDraft,
    contentRootIdentity: Identity
  ) {
    self.content = content
    self.portalState = portalState
    self.contentRootIdentity = contentRootIdentity
  }

  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    let hostIdentity = context.identity
    var contentContext = context.replacingIdentity(with: contentRootIdentity)
    portalState.injectHandles(
      into: &contentContext.environmentValues,
      hostIdentity: hostIdentity,
      invalidator: context.invalidationProxy?.invalidator
    )

    return resolveNodeWork(content, in: contentContext).flatMap { baseNode in
      composePresentationPortalTreeWork(
        baseNode: baseNode,
        portalState: portalState,
        in: context
      ).map { [$0] }
    }
  }
}

@MainActor
package func composePresentationPortalTreeWork(
  baseNode: ResolvedNode,
  portalState: PresentationPortalDraft,
  in context: ResolveContext
) -> ResolveWork<ResolvedNode> {
  // The portal root is a graph-owned wrapper. Reconcile from the
  // current base snapshot before choosing the wrapper children so stale
  // declarations are removed through ordinary structural child diffing.
  //
  // Declarations emitted inside detached overlay content (a tip declared in
  // sheet content) never bubble into `baseNode` — they surface on the
  // overlay subtree, which only exists *after* composing. Seed the first
  // reconcile with the committed overlay host's declarations so steady
  // frames keep overlay-declared sources without re-minting them (activation
  // ordinals decide escape recency; a drop-and-re-add would make the entry
  // newest every escalated frame), then iterate to a bounded fixpoint: a
  // compose whose overlay subtree carries different declarations than the
  // reconcile consumed re-reconciles and recomposes. Activation, dismissal,
  // and content-refresh frames converge on the second compose; steady
  // frames exit after the first.
  let baseDeclarations = baseNode.preferenceValues[
    PresentationCoordinatorDeclarationPreferenceKey.self
  ].declarations
  let overlaysIdentity =
    context
    .child(component: .named("PortalHost"))
    .child(component: .named("overlays"))
    .identity
  let seedOverlayDeclarations =
    context.viewGraph?.node(at: overlaysIdentity)?.committed.preferenceValues[
      PresentationCoordinatorDeclarationPreferenceKey.self
    ].declarations ?? []

  var reconciledMints = declarationMints(baseDeclarations + seedOverlayDeclarations)
  var declarationsRefreshed = portalState.reconcile(baseDeclarations + seedOverlayDeclarations)
  func compose(_ remaining: Int) -> ResolveWork<ResolvedNode> {
    composePortalRootTreeWork(
      baseNode: baseNode,
      entries: portalState.overlayEntries(),
      in: context,
      forceEntryRefresh: declarationsRefreshed
    ).flatMap { composed in
      let composedDeclarations = composed.preferenceValues[
        PresentationCoordinatorDeclarationPreferenceKey.self
      ].declarations
      let composedMints = declarationMints(composedDeclarations)
      guard remaining > 0, composedMints != reconciledMints else {
        return .value(composed)
      }
      reconciledMints = composedMints
      let refreshed = portalState.reconcile(composedDeclarations)
      declarationsRefreshed = declarationsRefreshed || refreshed
      return compose(remaining - 1)
    }
  }
  return compose(3)
}

@MainActor
package func composePresentationPortalTree(
  baseNode: ResolvedNode, portalState: PresentationPortalDraft, in context: ResolveContext
) -> ResolvedNode {
  composePresentationPortalTreeWork(baseNode: baseNode, portalState: portalState, in: context).run()
}

/// The (background, mint-generation) fingerprint of a declaration list — the
/// fixpoint's convergence currency. Declarations are closure payloads, so
/// content cannot be compared; a rebuilt declaration mints a new generation.
private func declarationMints(
  _ declarations: [PresentationCoordinatorDeclaration]
) -> Set<DeclarationMint> {
  Set(
    declarations.map {
      DeclarationMint(
        backgroundIdentity: $0.backgroundIdentity, mintGeneration: $0.mintGeneration)
    }
  )
}

private struct DeclarationMint: Hashable {
  var backgroundIdentity: Identity
  var mintGeneration: UInt64
}

@MainActor
private func composePortalRootTreeWork(
  baseNode: ResolvedNode,
  entries: [OverlayStackEntry],
  in context: ResolveContext,
  forceEntryRefresh: Bool
) -> ResolveWork<ResolvedNode> {
  guard !entries.isEmpty else {
    return .value(
      ResolvedNode(
        identity: context.identity,
        structuralPath: context.structuralPath,
        structuralEdgeRole: .detachedOverlayRoot,
        kind: .view(.presentationPortalRoot),
        children: [baseNode],
        environmentSnapshot: context.environment,
        transactionSnapshot: context.transaction,
        surfaceComposition: .init(
          role: .detachedOverlayRoot,
          stableKey: context.structuralPath.description,
          invalidationScope: .fullSurfaceDiff
        )
      ))
  }

  return composeOverlayStackTreeWork(
    baseNode: baseNode,
    entries: entries,
    in: context,
    forceEntryRefresh: forceEntryRefresh
  )
}
