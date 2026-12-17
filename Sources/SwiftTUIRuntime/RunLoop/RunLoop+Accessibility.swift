import SwiftTUICore
import SwiftTUIViews

extension RunLoop {
  /// Resolves the target in the semantic snapshot of the last frame that a host
  /// was given, and against the active focus regions.
  /// Authored identities alone are insufficient: a removed/recreated control
  /// must not receive an operation queued for its predecessor.
  @discardableResult
  package func handleAccessibilityAction(
    _ request: AccessibilityActionRequest
  ) -> AccessibilityActionResult {
    guard
      let node = presentedSemanticSnapshot.accessibilityNodes.first(where: {
        $0.typedActionTarget == request.actionTarget
      }), let control = node.control
    else {
      return .staleTarget
    }
    if request.action == .accessibilityFocus || request.action == .accessibilityBlur {
      guard control.actions.contains(request.action.kind) else { return .unsupported }
      guard accessibilityFocusCoordinator.accepts(node, in: presentedSemanticSnapshot) else {
        return .outOfScope
      }
      if accessibilityFocusCoordinator.receive(node, focused: request.action == .accessibilityFocus)
      {
        scheduler.requestInput()
      }
      return .accepted
    }
    guard node.isEnabled else { return .disabled }
    let combined: AccessibilityCombinedAction?
    if case .custom(let name) = request.action {
      combined = node.combinedActions[name]
    } else {
      combined = nil
    }
    guard let identity = combined?.identity ?? node.actionIdentity else { return .unsupported }
    let owner = combined?.owner ?? node.viewNodeID
    if let combined, !combined.enabled { return .disabled }
    if combined?.readOnly == true { return .unsupported }
    let actionRegions =
      focusTracker.focusRegions
      + presentedSemanticSnapshot.accessibilityActionRegions.map(\.route)
    guard !node.hidden,
      actionRegions.contains(where: {
        $0.identity == identity && $0.ownerNodeID == owner
      })
    else { return .outOfScope }
    guard control.actions.contains(request.action.kind) else { return .unsupported }
    if case .custom(let name) = request.action,
      !control.customActions.contains(name)
    {
      return .unsupported
    }
    // A negotiated browser's document changes need a generation and a
    // revision. A legacy accessibility action carries neither. Keep that
    // route for terminal readers and hosts without a negotiated session.
    if currentInputOrigin == .browser, browserEditing.lease != nil,
      liveKeyHandlerRegistry.textEditor(identity: identity) != nil
    {
      switch combined?.action ?? request.action {
      case .editText, .selectText, .setValue(.text): return .unsupported
      default: break
      }
    }
    // Selectable-only editors own a restricted set of review commands.
    // Never route these through an unrelated authored custom action, or
    // bypass a read-only accessibility policy on an otherwise editable view.
    if node.properties?.readOnly == true, case .custom(let name) = request.action,
      combined == nil, let editor = liveKeyHandlerRegistry.textEditor(identity: identity),
      !editor.isEditable, editor.performReadOnlyAction(name)
    {
      scheduler.requestInput()
      return .accepted
    }
    // Read-only controls remain focusable, but cannot be mutated by a host.
    guard
      node.properties?.readOnly != true || request.action == .focus
        || request.action.kind == .selectText
    else {
      return .unsupported
    }
    if case .setValue(let value) = request.action {
      switch (control.value, value, node.role) {
      case (.boolean, .boolean, _), (.text, .text, _), (nil, .text, .secureField):
        break
      case (.number, .number(let number), _):
        guard number.isFinite,
          control.minimum.map({ number >= $0 }) ?? true,
          control.maximum.map({ number <= $0 }) ?? true
        else { return .invalidValue }
      default: return .invalidValue
      }
    }
    if request.action == .focus {
      pendingKeyFocus = nil
      pendingFocusTraversal = nil
      pendingClickFocusRestore = nil
      if let result = focusVirtualEditor(node) { return result }
      if focusTracker.setFocus(to: identity) { scheduler.requestInput() }
      return .accepted
    }
    if let version = request.readerVersion {
      guard let editor = liveKeyHandlerRegistry.textEditor(identity: identity),
        editor.acceptsDraft(version)
      else { return .staleTarget }
    }
    let before = schedulerInvalidationRequestGeneration()
    var outcome = liveActionRegistry.dispatchAccessibility(
      identity: identity, action: combined?.action ?? request.action)
    // Authored operations win. Default scroll commands use the existing scroll
    // registration instead of adding an ordinary activation handler.
    if outcome == .unsupported, combined == nil,
      presentedSemanticSnapshot.scrollRoutes.contains(where: { $0.identity == identity }),
      case .custom(let name) = request.action,
      let command = ScrollAccessibilityCommand(rawValue: name)
    {
      outcome =
        command.perform(in: liveScrollPositionRegistry, identity: identity) ? .changed : .unchanged
    }
    switch outcome {
    case .changed:
      scheduler.requestInput()
      recordFollowUpInvalidation(
        for: identity, schedulerInvalidationGenerationBeforeDispatch: before)
      return .accepted
    case .unchanged: return .accepted
    case .invalidValue: return .invalidValue
    case .unsupported: return .unsupported
    }
  }
}

/// A graph owner can survive while its root control disappears. Scope issued
/// action targets to continuous committed semantic presence, not just that
/// owner's lifetime. Candidate/focus-convergence frames never advance this map.
package struct AccessibilityTargetLifetimes {
  private struct Key: Hashable {
    var target: AccessibilityActionTarget
    var role: AccessibilityRole?
  }
  // A mounted control can switch documents without changing its graph identity.
  // Retain just the token through the next commit to prevent address reuse.
  private struct Entry {
    let lifetime: UInt64
    let document: StateValueIdentity?
  }
  private var active: [Key: Entry] = [:]
  private var next: UInt64 = 0

  @MainActor
  package mutating func stamp(_ snapshot: inout SemanticSnapshot, editors: KeyHandlerRegistry) {
    var present: [Key: Entry] = [:]
    for index in snapshot.accessibilityNodes.indices {
      guard let target = snapshot.accessibilityNodes[index].typedActionTarget else { continue }
      let key = Key(target: target, role: snapshot.accessibilityNodes[index].role)
      let document: StateValueIdentity?
      switch key.role {
      case .textField, .secureField, .textEditor:
        let identity = snapshot.accessibilityNodes[index].runtimeFocusIdentity
        document = editors.textEditor(identity: identity)?.draftVersion.document
      default:
        document = nil
      }
      let entry: Entry
      if let existing = present[key] ?? active[key], existing.document === document {
        entry = existing
      } else {
        precondition(next < UInt64.max, "Accessibility action lifetime exhausted")
        next += 1
        entry = Entry(lifetime: next, document: document)
      }
      present[key] = entry
      snapshot.accessibilityNodes[index].typedActionTarget = target.stamped(
        lifetime: entry.lifetime)
    }
    active = present
  }
}
