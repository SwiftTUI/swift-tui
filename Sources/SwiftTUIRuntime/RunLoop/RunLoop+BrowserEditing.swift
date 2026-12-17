import SwiftTUICore

/// Only a negotiated host supplies a connection. Its reader and presenter
/// share the same lease. A retired lease never authorizes another operation.
package struct BrowserEditingConnection: Sendable {
  package let lease: InputConnectionLease
  package let convention: TextEditingConvention

  package init(lease: InputConnectionLease, convention: TextEditingConvention) {
    self.lease = lease
    self.convention = convention
  }
}

package protocol BrowserEditingHost: AnyObject {
  var browserEditingConnection: BrowserEditingConnection? { get }
}

@MainActor
struct BrowserEditingState {
  struct Focus: Equatable {
    let identity: Identity?
    let owner: ViewNodeID?
    let documentID: ObjectIdentifier?
    let target: String
    let capture: Set<KeyPress>
    let panelInput: TextEditingPanelInput?
    let modalScope: [Identity]?
  }

  struct VirtualFocus: Equatable {
    let target: AccessibilityActionTarget
    let documentID: ObjectIdentifier
    let modalScope: [Identity]?
  }

  var virtualFocus: VirtualFocus?
  var lease: InputConnectionLease?
  var focus: Focus?
  weak var editor: (any TextEditingEndpoint)?
  var presentedVersion: TextEditorDraftVersion?
  var typingTransformation: StateValueIdentity?
  var generation: UInt64 = 0
  var acknowledged: UInt64 = 0
  var accepted = true

  mutating func resignVirtualFocus() {
    guard virtualFocus != nil else { return }
    if let lease { editor?.retire(clientID: ObjectIdentifier(lease)) }
    virtualFocus = nil
    focus = nil
    editor = nil
    presentedVersion = nil
    typingTransformation = nil
  }

  mutating func retire() {
    virtualFocus = nil
    if let lease { editor?.retire(clientID: ObjectIdentifier(lease)) }
    lease = nil
    focus = nil
    editor = nil
    presentedVersion = nil
    typingTransformation = nil
    acknowledged = 0
    accepted = true
  }
}

extension RunLoop {
  /// An unpainted representation has no keyboard stop. A negotiated browser
  /// can still focus its native editor through the exact assistive action
  /// route. Clear keyboard focus before granting it, so the previous control
  /// cannot receive a key or reclaim the DOM focus on the next presentation.
  func focusVirtualEditor(_ node: AccessibilityNode) -> AccessibilityActionResult? {
    guard currentInputOrigin == .browser, let lease = browserEditing.lease,
      lease.isCurrent, TextEditingClient.current?.id == ObjectIdentifier(lease),
      (host as? any BrowserEditingHost)?.browserEditingConnection?.lease === lease
    else { return nil }
    guard let target = node.typedActionTarget,
      node.role == .textField || node.role == .textEditor || node.role == .secureField,
      !focusTracker.focusRegions.contains(where: { $0.identity == node.runtimeFocusIdentity })
    else {
      browserEditing.resignVirtualFocus()
      return nil
    }
    guard let endpoint = liveKeyHandlerRegistry.textEditor(identity: node.runtimeFocusIdentity)
    else { return .unsupported }
    let scope = presentedSemanticSnapshot.activeModalScopePath
    let requested = BrowserEditingState.VirtualFocus(
      target: target, documentID: endpoint.documentID, modalScope: scope)
    guard virtualEditorRoute(requested, in: presentedSemanticSnapshot) != nil else {
      return .outOfScope
    }
    if browserEditing.virtualFocus != requested {
      browserEditing.resignVirtualFocus()
      browserEditing.virtualFocus = requested
      browserEditing.editor = endpoint
      focusTracker.clearFocus()
      scheduler.requestInput()
    }
    return .accepted
  }

  private func virtualEditorRoute(
    _ focus: BrowserEditingState.VirtualFocus, in snapshot: SemanticSnapshot
  ) -> FocusRegion? {
    guard focus.modalScope == snapshot.activeModalScopePath,
      let node = snapshot.accessibilityNodes.first(where: { $0.typedActionTarget == focus.target }),
      node.isEnabled, !node.hidden, node.control?.actions.contains(.focus) == true,
      let identity = node.actionIdentity,
      let endpoint = liveKeyHandlerRegistry.textEditor(identity: identity),
      endpoint.documentID == focus.documentID, endpoint.isSecure == (node.role == .secureField)
    else { return nil }
    return snapshot.accessibilityActionRegions.first {
      $0.identity == identity && $0.route.ownerNodeID == node.viewNodeID
        && $0.route.focusInteractions == .edit && $0.route.modalFocusScopePath == focus.modalScope
    }?.route
  }

  private func currentVirtualEditor(in snapshot: SemanticSnapshot) -> FocusRegion? {
    guard let focus = browserEditing.virtualFocus else { return nil }
    guard focusTracker.currentFocusIdentity == nil, pendingKeyFocus == nil,
      let route = virtualEditorRoute(focus, in: snapshot)
    else {
      browserEditing.resignVirtualFocus()
      return nil
    }
    return route
  }

  // A virtual browser editor is deliberately absent from keyboard traversal.
  // Clipboard completion therefore needs its active, connection-scoped grant.
  func permitsVirtualEditorClipboard(_ identity: Identity, document: ObjectIdentifier) -> Bool {
    guard let lease = browserEditing.lease, lease.isCurrent,
      TextEditingClient.current?.id == ObjectIdentifier(lease),
      (host as? any BrowserEditingHost)?.browserEditingConnection?.lease === lease,
      browserEditing.focus?.identity == identity,
      browserEditing.virtualFocus?.documentID == document
    else { return false }
    return currentVirtualEditor(in: presentedSemanticSnapshot)?.identity == identity
  }

  /// Computed only when presenting to a peer that negotiated this extension.
  /// Candidate frames cannot issue generations or reset the acknowledgement.
  func browserEditingSnapshot(for snapshot: SemanticSnapshot) -> BrowserEditingSnapshot? {
    guard let connection = (host as? any BrowserEditingHost)?.browserEditingConnection,
      connection.lease.isCurrent
    else {
      if browserEditing.lease != nil { browserEditing.retire() }
      return nil
    }
    if browserEditing.lease !== connection.lease {
      browserEditing.retire()
      browserEditing.lease = connection.lease
    }
    let virtual = currentVirtualEditor(in: snapshot)
    let identity = virtual?.identity ?? focusTracker.currentFocusIdentity
    let owner = virtual?.ownerNodeID ?? focusTracker.currentFocusOwnerNodeID
    let node = identity.flatMap { identity in
      snapshot.accessibilityNodes.first {
        $0.runtimeFocusIdentity == identity && $0.actionTarget != nil && !$0.hidden && $0.isEnabled
          && (virtual == nil || $0.typedActionTarget == browserEditing.virtualFocus?.target)
      }
    }
    let endpoint = identity.flatMap { liveKeyHandlerRegistry.textEditor(identity: $0) }
    let target = node?.actionTarget ?? "scene"
    guard target.utf8.count <= HostContract.editingTargetBytes else {
      browserEditing.retire()
      return nil
    }
    var capture = browserCapture(
      identity: identity, convention: connection.convention, snapshot: snapshot, virtual: virtual)
    // A negotiated native field keeps unclaimed keys out of the scene's
    // keyboard route. Advertise Escape while the framework can handle it.
    let escape = KeyPress(.escape)
    if endpoint != nil, !capture.contains(escape), escapeFallbackAction(virtual: virtual) != nil {
      capture.insert(escape)
    }
    let focus = BrowserEditingState.Focus(
      identity: identity, owner: owner, documentID: endpoint?.documentID,
      target: target, capture: capture, panelInput: endpoint?.panelInput,
      modalScope: snapshot.activeModalScopePath)
    if focus != browserEditing.focus {
      browserEditing.typingTransformation = nil
      browserEditing.generation &+= 1
      browserEditing.focus = focus
    }
    browserEditing.editor = endpoint
    browserEditing.presentedVersion = endpoint?.draftVersion
    let role: AccessibilityRole?
    if let node, let endpoint,
      node.role == .secureField || node.role == .textField
        || node.role == .textEditor, endpoint.isSecure == (node.role == .secureField)
    {
      role = node.role
    } else {
      role = nil
    }
    let request = endpoint?.clipboardRequest.flatMap { request in
      guard role != nil, request.clientID == ObjectIdentifier(connection.lease),
        endpoint?.isSecure == false || request.operation == .read
      else { return nil as EditorClipboardRequest? }
      return request
    }
    return BrowserEditingSnapshot(
      target: target, generation: browserEditing.generation, revision: endpoint?.revision ?? 0,
      acknowledged: browserEditing.acknowledged, accepted: browserEditing.accepted,
      capture: capture.sorted(by: hostShortcutOrder), editor: role,
      editable: endpoint?.isEditable == true && node?.properties?.readOnly != true
        && node?.control?.actions.contains(.editText) == true,
      panelActive: focus.panelInput != nil, clipboard: request,
      placement: role == nil || role == .secureField ? nil : node?.textInput,
      client: connection.lease.editingClient,
      typingTransformed: browserEditing.typingTransformation.map {
        endpoint?.typingTransformation === $0
      } == true)
  }

  private func browserCapture(
    identity: Identity?, convention: TextEditingConvention, snapshot: SemanticSnapshot,
    virtual: FocusRegion?
  ) -> Set<KeyPress> {
    var result = Set<KeyPress>()
    let commands = liveCommandRegistry.snapshot().keyCommandsByScope
    for scope in commandDispatchScopePath(virtual: virtual) {
      guard let table = commands[scope] else { continue }
      for key in table.keys {
        // Include disabled winners. The browser must not run a conflicting
        // native action while the registry deliberately blocks the chord.
        result.insert(KeyPress(key.key, modifiers: key.modifiers).shortcut)
      }
    }
    if let identity {
      let path = renderer.viewGraph.keyEventHostingPath(
        from: identity, ownerNodeID: virtual?.ownerNodeID ?? focusTracker.currentFocusOwnerNodeID,
        ownerIdentity: virtual?.ownerIdentity ?? focusTracker.currentFocusOwnerIdentity,
        stoppingAt: virtual?.modalFocusScopePath?.last
          ?? snapshot.focusRegions.first(where: {
            $0.identity == identity
          })?.modalFocusScopePath?.last)
      for ancestor in path {
        let keys = liveKeyHandlerRegistry.capturedKeys(identity: ancestor, convention: convention)
        for key in keys { result.insert(key.shortcut) }
      }
    }
    return result
  }

  /// Revalidate at dispatch, after the host reader, pump and any intervening
  /// focus changes. A rejected record still requests an authoritative frame.
  func dispatchBrowserEditing(
    _ input: BrowserEditingInput, lease: InputConnectionLease
  ) -> RunLoopExitReason? {
    guard lease.isCurrent, lease === browserEditing.lease,
      let connection = (host as? any BrowserEditingHost)?.browserEditingConnection,
      connection.lease === lease
    else { return nil }
    scheduler.requestInput()
    guard input.sequence > browserEditing.acknowledged else { return nil }
    browserEditing.acknowledged = input.sequence
    browserEditing.typingTransformation = nil
    browserEditing.accepted = false
    let virtual = currentVirtualEditor(in: presentedSemanticSnapshot)
    guard let focus = browserEditing.focus,
      input.generation == browserEditing.generation,
      input.target.utf8.elementsEqual(focus.target.utf8),
      focus.identity
        == (virtual?.identity ?? pendingKeyFocus?.identity ?? focusTracker.currentFocusIdentity),
      focus.owner
        == (virtual?.ownerNodeID ?? pendingKeyFocus?.ownerNodeID
          ?? focusTracker.currentFocusOwnerNodeID),
      focus.modalScope == routingSemanticSnapshot.activeModalScopePath
    else { return nil }

    let endpoint = focus.identity.flatMap { liveKeyHandlerRegistry.textEditor(identity: $0) }
    guard endpoint?.documentID == focus.documentID, endpoint?.panelInput == focus.panelInput else {
      return nil
    }
    if case .key(let key) = input.operation {
      // The canvas can supply an ordinary key without an explicit binding.
      // A modified shortcut must be owned by this generation, whether
      // matched by logical character or by the alternate keyboard layout.
      guard key.metadata.convention == connection.convention else { return nil }
      if !focus.capture.contains(key.shortcut),
        key.alternateShortcut.map(focus.capture.contains) != true
      {
        guard key.modifiers.subtracting(.shift).isEmpty else { return nil }
        if virtual != nil {
          switch key.key {
          case .character, .space, .tab: break
          default: return nil
          }
        }
      }
      if let endpoint {
        // A key has no replacement range or revision of its own. Give it
        // authority over only the editor presented to this connection.
        guard let version = browserEditing.presentedVersion, endpoint.acceptsDraft(version)
        else { return nil }
      }
      browserEditing.accepted = true
      return handleKeyPress(key, virtual: virtual)
    }
    guard let identity = focus.identity, let endpoint,
      let node = presentedSemanticSnapshot.accessibilityNodes.first(where: {
        $0.actionTarget == focus.target && $0.runtimeFocusIdentity == identity
      }),
      let actions = node.control?.actions, node.isEnabled, !node.hidden,
      endpoint.isSecure == (node.role == .secureField),
      virtual != nil
        || focusTracker.focusRegions.contains(where: {
          $0.identity == identity && $0.ownerNodeID == node.viewNodeID
        })
    else { return nil }
    let editable =
      endpoint.isEditable && node.properties?.readOnly != true
      && actions.contains(.editText)
    let selectable = actions.contains(.selectText) && !endpoint.isSecure
    let before = schedulerInvalidationRequestGeneration()
    let applied: Bool
    switch input.operation {
    case .key: return nil
    case .edit(let edit):
      guard endpoint.revision == edit.revision else { return nil }
      if let panel = focus.panelInput {
        // Prompt input is available in read-only documents. Assistance
        // dismisses into the document, so it needs the usual edit permission.
        guard !endpoint.isSecure, panel == .prompt || (panel == .assistance && editable),
          edit.phase == .insert || edit.phase == .paste || edit.phase == .commit
        else { return nil }
      } else {
        guard edit.phase == .selection ? selectable : editable else { return nil }
      }
      if let drop = edit.dropLocation {
        guard !endpoint.isSecure, !endpoint.panelActive, node.rect.contains(drop) else {
          return nil
        }
      }
      let previous = endpoint.typingTransformation
      applied = endpoint.apply(edit)
      if applied, edit.phase == .insert, focus.panelInput == nil,
        let transform = endpoint.typingTransformation, transform !== previous
      {
        browserEditing.typingTransformation = transform
      }
    case .command(let command, let revision):
      guard endpoint.revision == revision else { return nil }
      switch command {
      case .menu: guard virtual == nil, !endpoint.isSecure else { return nil }
      case .selectAll, .copy: guard selectable else { return nil }
      case .undo, .redo, .cut: guard editable, !endpoint.isSecure else { return nil }
      case .paste, .insertNewline, .submit: guard editable else { return nil }
      }
      applied = endpoint.performHostCommand(command)
    case .clipboard(let id, let outcome):
      guard let request = endpoint.clipboardRequest, request.id == id,
        request.clientID == ObjectIdentifier(lease)
      else { return nil }
      switch (request.operation, outcome) {
      case (.read, .confirmed), (.copy, .text), (.cut, .text): return nil
      case (.read, .text): guard editable else { return nil }
      case (.cut, .confirmed): guard editable, !endpoint.isSecure else { return nil }
      default: break
      }
      applied = endpoint.completeClipboard(id: id, outcome: outcome)
    }
    browserEditing.accepted = applied
    if applied {
      recordFollowUpInvalidation(
        for: identity, schedulerInvalidationGenerationBeforeDispatch: before)
    }
    return nil
  }
}

private func hostShortcutOrder(_ lhs: KeyPress, _ rhs: KeyPress) -> Bool {
  if lhs.modifiers != rhs.modifiers { return lhs.modifiers.rawValue < rhs.modifiers.rawValue }
  if case .character(let a) = lhs.key, case .character(let b) = rhs.key { return a < b }
  return lhs.key.hostName < rhs.key.hostName
}
