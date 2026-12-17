/// The result of a key press handler.
public enum KeyPressResult: Equatable, Sendable {
  /// The handler did not consume the key event, so the event continues to the next handler.
  case ignored
  /// The key event was consumed.
  case handled
}

/// Keyboard modifier flags shared across key and mouse events.
public struct EventModifiers: OptionSet, Equatable, Hashable, Sendable {
  public let rawValue: UInt8

  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

  /// The Shift key modifier.
  public static let shift = Self(rawValue: 1 << 0)
  /// The Alt or Option key modifier.
  public static let alt = Self(rawValue: 1 << 1)
  /// The Control key modifier.
  public static let ctrl = Self(rawValue: 1 << 2)
  /// The Command, Super, or Windows key when delivered by the host.
  public static let command = Self(rawValue: 1 << 3)
  /// Another spelling of the Command modifier for Super keyboards.
  public static let superKey = command
  /// The Hyper modifier, distinct from Super and Control.
  public static let hyper = Self(rawValue: 1 << 4)
  /// The Meta modifier reported separately by a terminal keyboard protocol.
  public static let meta = Self(rawValue: 1 << 5)
}

/// One press of a key: the ``Key`` and the modifiers that were held.
public struct KeyPress: Equatable, Hashable, Sendable {
  public var key: Key
  public var modifiers: EventModifiers
  package var metadata = KeyEventMetadata()

  /// The shifted key reported alongside the primary key by the input device.
  public var shiftedKey: Key? { metadata.shiftedKey }
  /// The corresponding key on the base layout, when reported.
  public var baseKey: Key? { metadata.baseKey }
  /// Text the host committed as part of this event, if explicitly supplied.
  public var committedText: String? { metadata.committedText }
  /// Whether the host explicitly reported a key repeat.
  public var isRepeat: Bool { metadata.isRepeat }
  /// Whether the host reported Caps Lock as active.
  public var capsLock: Bool { metadata.capsLock }
  /// Whether the host reported Num Lock as active.
  public var numLock: Bool { metadata.numLock }

  package init(_ key: Key, modifiers: EventModifiers = [], metadata: KeyEventMetadata) {
    self.key = key
    self.modifiers = modifiers
    self.metadata = metadata
  }

  /// Compares the logical key and held modifiers, including simultaneous modifiers.
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.modifiers == rhs.modifiers && lhs.key == rhs.key
  }

  /// Hashes the same chord independently of repeat state and keyboard layout.
  public func hash(into hasher: inout Hasher) {
    hasher.combine(key)
    hasher.combine(modifiers)
  }

  // Only ASCII shortcut letters fold. Preserve all produced text and the
  // original key for app code, especially Shift-only punctuation and letters.
  package var shortcut: KeyPress {
    guard !modifiers.subtracting(.shift).isEmpty,
      case .character(let character) = key, let ascii = character.asciiValue,
      (65...90).contains(ascii)
    else { return self }
    return KeyPress(.character(Character(Unicode.Scalar(ascii + 32))), modifiers: modifiers)
  }

  package var alternateShortcut: KeyPress? {
    guard !modifiers.subtracting(.shift).isEmpty,
      let base = metadata.baseKey, base != key
    else { return nil }
    let alternate = KeyPress(base, modifiers: modifiers).shortcut
    return alternate == shortcut ? nil : alternate
  }

  public init(_ key: Key, modifiers: EventModifiers = []) {
    self.key = key
    self.modifiers = modifiers
  }
}

/// A key of the keyboard, without modifiers.
///
/// ``KeyPress`` pairs it with the modifiers that were held.
public enum Key: Equatable, Hashable, Sendable {
  case character(Character)
  case `return`
  case space
  case tab
  case arrowLeft
  case arrowRight
  case arrowUp
  case arrowDown
  case backspace
  case escape
  case home
  case end
  case insert
  /// Forward delete (the VT220 `Delete` key, `ESC [ 3 ~`). Backward delete
  /// remains ``backspace``.
  case delete
  case pageUp
  case pageDown
  /// A function key, 1-based (`F1` = `.functionKey(1)`). Terminals deliver
  /// F1...F4 as SS3 (`ESC O P…S`) or modified CSI, and F5+ as VT220 tilde
  /// sequences. The parser normalizes all of them here.
  case functionKey(Int)
}

@MainActor
package final class KeyHandlerRegistry: Equatable {
  package typealias KeyPressHandler = @MainActor (KeyPress) -> Bool
  package typealias FocusedKeyPressHandler =
    @MainActor (KeyPress, Identity) -> FocusedKeyPressResult
  package typealias PasteHandler = @MainActor (String) -> Bool

  package enum FocusedKeyPressResult {
    case ignored
    case handled
    case focus(Identity)
  }

  package enum KeyPressPhase: Sendable {
    case interception
    case control
  }

  package struct KeyPressRegistration {
    package let phase: KeyPressPhase
    package let requiresFocusedTarget: Bool
    private enum Action {
      case key(KeyPressHandler)
      case focused(FocusedKeyPressHandler)
    }
    private let action: Action
    package var capturedKey: KeyPress?
    package var editor: (any TextEditingEndpoint)?

    package init(
      phase: KeyPressPhase = .control,
      requiresFocusedTarget: Bool = false,
      capturedKey: KeyPress? = nil,
      editor: (any TextEditingEndpoint)? = nil,
      handler: @escaping KeyPressHandler
    ) {
      self.phase = phase
      self.requiresFocusedTarget = requiresFocusedTarget
      self.action = .key(handler)
      self.capturedKey = capturedKey
      self.editor = editor
    }

    package init(focusedHandler: @escaping FocusedKeyPressHandler) {
      phase = .control
      requiresFocusedTarget = false
      action = .focused(focusedHandler)
    }

    @MainActor
    package func dispatch(
      _ keyPress: KeyPress,
      focusedIdentity: Identity,
      requestFocus: (Identity) -> Void
    ) -> Bool {
      switch action {
      case .key(let handler):
        return handler(keyPress)
      case .focused(let handler):
        switch handler(keyPress, focusedIdentity) {
        case .ignored: return false
        case .handled: return true
        case .focus(let target):
          requestFocus(target)
          return true
        }
      }
    }
  }

  /// One contributing owner's stacked handlers plus the persisted ordinal of
  /// the bucket's first registration. The ordinal — not the owner's
  /// `ViewNodeID` — carries dispatch priority between buckets: node IDs
  /// re-allocate when a level's node re-mints, so an order inferred from them
  /// inverts which stacked handler consumes first as soon as only part of the
  /// stack republishes, while a recorded ordinal survives scoped restores
  /// unchanged.
  private struct ContributedBucket<H> {
    var ordinal: UInt64
    var handlers: [H]
  }

  /// One identity's handlers can be contributed by SEVERAL live nodes: stacked
  /// modifiers register at the same resolved identity while each level captures
  /// on its own evaluation node. The registry therefore buckets handlers per
  /// contributing owner instead of holding one flat list per identity — a
  /// per-node restore replaces only that node's bucket, so restoring node A
  /// cannot wipe node B's stacked sibling handler, and repeated restores of one
  /// node stay idempotent.
  private struct ContributedHandlers<H> {
    var byOwner: [RuntimeRegistrationOwnerKey: ContributedBucket<H>] = [:]

    var flattened: [H] {
      // Ascending ordinal order mirrors in-frame registration order: inner
      // modifier levels resolve — and register — before outer levels. The
      // owner tiebreak (descending, nil owners last) only orders buckets whose
      // ordinals collide, which unique minting makes effectively unreachable.
      byOwner
        .sorted { lhs, rhs in
          if lhs.value.ordinal != rhs.value.ordinal {
            return lhs.value.ordinal < rhs.value.ordinal
          }
          return lhs.key > rhs.key
        }
        .flatMap(\.value.handlers)
    }

    var isEmpty: Bool {
      byOwner.isEmpty
    }
  }

  package let editingClipboard = TextEditingClipboard()
  package private(set) var lastEditorDocument: ObjectIdentifier?
  private var lastEditorReaders: Set<Identity> = []

  /// A toolbar may borrow focus, but another editor permanently supersedes
  /// its target, even if no proxy was queried while that editor had focus.
  package func commitEditorFocus(_ focus: Identity?, invalidator: any Invalidating) {
    guard let focus, let editor = textEditor(identity: focus) else { return }
    let readers = editor.commitEditorFocus()
    if editor.documentID != lastEditorDocument {
      let affected = lastEditorReaders.union(readers)
      lastEditorDocument = editor.documentID
      if !affected.isEmpty { invalidator.requestInvalidation(of: affected) }
    }
    lastEditorReaders = readers
  }
  package var traverseFocus: (@MainActor (Int) -> Void)?
  package var focusEditor: (@MainActor (Identity) -> Void)?
  package var permitsEditorAction: (@MainActor (Identity) -> Bool)?
  package var permitsVirtualEditorClipboard: (@MainActor (Identity, ObjectIdentifier) -> Bool)?
  package var editingClock: (@MainActor () -> MonotonicInstant)?
  package var currentFocus: (@MainActor () -> Identity?)?

  private var keyPressHandlers: [Identity: ContributedHandlers<KeyPressRegistration>] = [:]
  private var pasteHandlers: [Identity: ContributedHandlers<PasteHandler>] = [:]
  private var ownersByIdentity: [Identity: RuntimeRegistrationOwnerKey] = [:]
  /// Monotonic mint for ``ContributedBucket/ordinal``. Never reset: ordinals
  /// only need a stable relative order, and reuse after `reset()` could pair a
  /// fresh bucket with a restored one's recorded ordinal.
  private var nextContributionOrdinal: UInt64 = 0

  package init() {}

  nonisolated package static func == (lhs: KeyHandlerRegistry, rhs: KeyHandlerRegistry)
    -> Bool
  {
    lhs === rhs
  }

  package func register(
    identity: Identity,
    phase: KeyPressPhase = .control,
    requiresFocusedTarget: Bool = false,
    capturedKey: KeyPress? = nil,
    editor: (any TextEditingEndpoint)? = nil,
    keyPressHandler: @escaping KeyPressHandler
  ) {
    register(
      identity: identity,
      registration: .init(
        phase: phase, requiresFocusedTarget: requiresFocusedTarget,
        capturedKey: capturedKey, editor: editor, handler: keyPressHandler
      ))
  }

  package func register(
    identity: Identity,
    focusedKeyPressHandler: @escaping FocusedKeyPressHandler
  ) {
    register(identity: identity, registration: .init(focusedHandler: focusedKeyPressHandler))
  }

  private func register(identity: Identity, registration: KeyPressRegistration) {
    let owner = RuntimeRegistrationOwnerKey.current(identity: identity)
    let ordinal =
      keyPressHandlers[identity]?.byOwner[owner]?.ordinal ?? claimContributionOrdinal()
    keyPressHandlers[identity, default: .init()]
      .byOwner[owner, default: ContributedBucket(ordinal: ordinal, handlers: [])]
      .handlers.append(registration)
    ownersByIdentity[identity] = owner
    ViewNodeContext.current?.recordKeyPressHandlerRegistration(
      identity: identity,
      ordinal: ordinal,
      registration: registration
    )
  }

  package func register(
    identity: Identity,
    pasteHandler: @escaping PasteHandler
  ) {
    let owner = RuntimeRegistrationOwnerKey.current(identity: identity)
    let ordinal =
      pasteHandlers[identity]?.byOwner[owner]?.ordinal ?? claimContributionOrdinal()
    pasteHandlers[identity, default: .init()]
      .byOwner[owner, default: ContributedBucket(ordinal: ordinal, handlers: [])]
      .handlers.append(pasteHandler)
    ownersByIdentity[identity] = owner
    ViewNodeContext.current?.recordPasteHandlerRegistration(
      identity: identity,
      ordinal: ordinal,
      handler: pasteHandler
    )
  }

  private func claimContributionOrdinal() -> UInt64 {
    defer { nextContributionOrdinal += 1 }
    return nextContributionOrdinal
  }

  @discardableResult
  package func dispatch(
    identity: Identity,
    keyPress: KeyPress,
    phase: KeyPressPhase? = nil,
    focusedIdentity: Identity? = nil,
    requestFocus: (Identity) -> Void = { _ in }
  ) -> Bool {
    guard let contributions = keyPressHandlers[identity] else {
      return false
    }
    for registration in contributions.flattened.reversed()
    where phase == nil || registration.phase == phase {
      if registration.requiresFocusedTarget, let focusedIdentity, focusedIdentity != identity {
        continue
      }
      if registration.dispatch(
        keyPress, focusedIdentity: focusedIdentity ?? identity, requestFocus: requestFocus
      ) {
        return true
      }
    }
    return false
  }

  @discardableResult
  package func dispatchPaste(
    identity: Identity,
    content: String
  ) -> Bool {
    guard let contributions = pasteHandlers[identity] else {
      return false
    }

    for handler in contributions.flattened.reversed() {
      if handler(content) {
        return true
      }
    }
    return false
  }

  package func textEditor(identity: Identity) -> (any TextEditingEndpoint)? {
    keyPressHandlers[identity]?.flattened.reversed().compactMap(\.editor).first
  }

  package func capturedKeys(
    identity: Identity, convention: TextEditingConvention
  ) -> [KeyPress] {
    guard let registrations = keyPressHandlers[identity]?.flattened else { return [] }
    var keys: [KeyPress] = []
    for registration in registrations {
      if let key = registration.capturedKey { keys.append(key) }
      if let editor = registration.editor {
        keys += editor.capturedKeys(convention: convention)
      }
    }
    return keys
  }

  package func hasHandler(
    identity: Identity,
    phase: KeyPressPhase? = nil
  ) -> Bool {
    guard let contributions = keyPressHandlers[identity] else { return false }
    guard let phase else { return !contributions.isEmpty }
    return contributions.byOwner.values.contains { bucket in
      bucket.handlers.contains { $0.phase == phase }
    }
  }

  package func hasPasteHandler(
    identity: Identity
  ) -> Bool {
    pasteHandlers[identity]?.isEmpty == false
  }

  package func reset() {
    keyPressHandlers.removeAll(keepingCapacity: true)
    pasteHandlers.removeAll(keepingCapacity: true)
    ownersByIdentity.removeAll(keepingCapacity: true)
  }

  package func removeSubtrees(
    rootedAt roots: [Identity]
  ) {
    guard !roots.isEmpty else {
      return
    }

    removeContributionSubtrees(from: &keyPressHandlers, roots: roots)
    removeContributionSubtrees(from: &pasteHandlers, roots: roots)
    pruneOwnerMap()
  }

  private func removeContributionSubtrees<H>(
    from contributions: inout [Identity: ContributedHandlers<H>],
    roots: [Identity]
  ) {
    for (identity, contribution) in contributions {
      let remaining = contribution.byOwner.filter { owner, _ in
        !owner.matchesAnySubtreeRoot(roots)
      }
      if remaining.isEmpty {
        contributions.removeValue(forKey: identity)
      } else if remaining.count != contribution.byOwner.count {
        contributions[identity]?.byOwner = remaining
      }
    }
  }

  package func snapshotKeyPressHandlers() -> [Identity: [KeyPressRegistration]] {
    keyPressHandlers.mapValues(\.flattened)
  }

  package func snapshotPasteHandlers() -> [Identity: [PasteHandler]] {
    pasteHandlers.mapValues(\.flattened)
  }

  package func restoreKeyPressHandlers(
    _ snapshot: [Identity: [KeyPressRegistration]],
    ownersByIdentity: [Identity: RuntimeRegistrationOwnerKey] = [:],
    ordinalsByIdentity: [Identity: UInt64] = [:]
  ) {
    guard !snapshot.isEmpty else {
      return
    }

    for (identity, handlers) in snapshot {
      let owner = ownersByIdentity[identity] ?? .init(identity: identity)
      // The recorded ordinal keeps the restored bucket's dispatch priority
      // where it was originally registered; only a snapshot predating the
      // record (none in practice) falls back to a fresh mint. The mint always
      // advances past restored ordinals so a genuinely fresh registration
      // joins the back of the stack instead of colliding into a tie.
      let ordinal =
        ordinalsByIdentity[identity]
        ?? keyPressHandlers[identity]?.byOwner[owner]?.ordinal
        ?? claimContributionOrdinal()
      nextContributionOrdinal = max(nextContributionOrdinal, ordinal + 1)
      keyPressHandlers[identity, default: .init()].byOwner[owner] =
        ContributedBucket(ordinal: ordinal, handlers: handlers)
      self.ownersByIdentity[identity] = owner
    }
  }

  package func restorePasteHandlers(
    _ snapshot: [Identity: [PasteHandler]],
    ownersByIdentity: [Identity: RuntimeRegistrationOwnerKey] = [:],
    ordinalsByIdentity: [Identity: UInt64] = [:]
  ) {
    guard !snapshot.isEmpty else {
      return
    }

    for (identity, handlers) in snapshot {
      let owner = ownersByIdentity[identity] ?? .init(identity: identity)
      let ordinal =
        ordinalsByIdentity[identity]
        ?? pasteHandlers[identity]?.byOwner[owner]?.ordinal
        ?? claimContributionOrdinal()
      nextContributionOrdinal = max(nextContributionOrdinal, ordinal + 1)
      pasteHandlers[identity, default: .init()].byOwner[owner] =
        ContributedBucket(ordinal: ordinal, handlers: handlers)
      self.ownersByIdentity[identity] = owner
    }
  }

  /// Evicts contributed buckets whose owning node has departed.
  ///
  /// One identity's handlers are contributed by several *live* nodes, so a
  /// bucket keyed to a node that is no longer live is garbage. Nothing else
  /// reaches it: `removeSubtrees(rootedAt:)` matches on the owner's identity,
  /// which an `.id(_:)`-re-rooted control keeps stable across generations
  /// while its registering node re-mints — so without this leg the control
  /// accumulates one bucket per generation and `flattened` grows without
  /// bound. Buckets whose owner carries no node ID are kept: departure cannot
  /// be proven for them (the pointer family's `removeUnpairedGestureFamilyRoutes`
  /// keeps them for the same reason).
  package func prune(keeping liveNodeIDs: Set<ViewNodeID>) {
    pruneContributions(&keyPressHandlers, keeping: liveNodeIDs)
    pruneContributions(&pasteHandlers, keeping: liveNodeIDs)
    pruneOwnerMap()
  }

  /// The node axis of teardown — see
  /// ``RuntimeRegistry/removeUnjustifiedRegistrations(_:)``. The stacked
  /// families check per CONTRIBUTED BUCKET, not per identity: one identity's
  /// handlers can be contributed by several nodes (stacked modifier levels),
  /// and the residual this closes is precisely a bucket whose owner no longer
  /// backs it standing beside one whose owner does.
  package func removeUnjustifiedRegistrations(
    _ record: (ViewNodeID) -> NodeHandlers?
  ) {
    removeUnjustifiedContributions(&keyPressHandlers) { viewNodeID, identity in
      record(viewNodeID)?.keyHandler.keyPress.handlers[identity] != nil
    }
    removeUnjustifiedContributions(&pasteHandlers) { viewNodeID, identity in
      record(viewNodeID)?.keyHandler.paste.handlers[identity] != nil
    }
    pruneOwnerMap()
  }

  private func removeUnjustifiedContributions<H>(
    _ contributions: inout [Identity: ContributedHandlers<H>],
    _ isJustified: (ViewNodeID, Identity) -> Bool
  ) {
    for (identity, contribution) in contributions {
      let surviving = contribution.byOwner.filter { owner, _ in
        // An entry restored without an owner carries no node claim to check.
        guard let viewNodeID = owner.viewNodeID else {
          return true
        }
        return isJustified(viewNodeID, identity)
      }
      guard surviving.count != contribution.byOwner.count else {
        continue
      }
      if surviving.isEmpty {
        contributions.removeValue(forKey: identity)
      } else {
        var pruned = contribution
        pruned.byOwner = surviving
        contributions[identity] = pruned
      }
    }
  }

  private func pruneContributions<H>(
    _ contributions: inout [Identity: ContributedHandlers<H>],
    keeping liveNodeIDs: Set<ViewNodeID>
  ) {
    for (identity, contribution) in contributions {
      let surviving = contribution.byOwner.filter { owner, _ in
        guard let viewNodeID = owner.viewNodeID else {
          return true
        }
        return liveNodeIDs.contains(viewNodeID)
      }
      guard surviving.count != contribution.byOwner.count else {
        continue
      }
      if surviving.isEmpty {
        contributions.removeValue(forKey: identity)
      } else {
        var pruned = contribution
        pruned.byOwner = surviving
        contributions[identity] = pruned
      }
    }
  }

  private func pruneOwnerMap() {
    let liveIdentities = Set(keyPressHandlers.keys)
      .union(pasteHandlers.keys)
    ownersByIdentity = ownersByIdentity.filter { liveIdentities.contains($0.key) }
  }
}
