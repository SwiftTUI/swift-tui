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
      if focusTracker.setFocus(to: identity) { scheduler.requestInput() }
      return .accepted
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
    if case .editText(let edit) = request.action, let inputMethod = edit.inputMethod,
      outcome == .changed || outcome == .unchanged
    {
      // An applied input-method edit says whether its control now holds a
      // marked range. Rejected edits leave the previous composition alone.
      if inputMethod.composition != nil, !inputMethod.finishesComposition {
        textCompositionIdentity = identity
      } else if textCompositionIdentity == identity {
        textCompositionIdentity = nil
      }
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

extension RunLoop {
  /// Focus loss commits a composition: the marked text stays and is unmarked.
  /// No host message can be relied on for this (the host may be older, gone,
  /// or the control out of its reach), so the run loop retires the mark when
  /// it sees keyboard focus somewhere other than the composing control.
  package func finishTextCompositionIfFocusMoved() {
    guard let identity = textCompositionIdentity,
      focusTracker.currentFocusIdentity != identity
    else { return }
    textCompositionIdentity = nil
    let before = schedulerInvalidationRequestGeneration()
    let outcome = liveActionRegistry.dispatchAccessibility(
      identity: identity, action: .editText(.finishingComposition))
    if outcome == .changed {
      scheduler.requestInput()
      recordFollowUpInvalidation(
        for: identity, schedulerInvalidationGenerationBeforeDispatch: before)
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
  private var active: [Key: UInt64] = [:]
  private var next: UInt64 = 0

  package mutating func stamp(_ snapshot: inout SemanticSnapshot) {
    var present: [Key: UInt64] = [:]
    for index in snapshot.accessibilityNodes.indices {
      guard let target = snapshot.accessibilityNodes[index].typedActionTarget else { continue }
      let key = Key(target: target, role: snapshot.accessibilityNodes[index].role)
      let lifetime: UInt64
      if let existing = active[key] ?? present[key] {
        lifetime = existing
      } else {
        precondition(next < UInt64.max, "Accessibility action lifetime exhausted")
        next += 1
        lifetime = next
      }
      present[key] = lifetime
      snapshot.accessibilityNodes[index].typedActionTarget = target.stamped(lifetime: lifetime)
    }
    active = present
  }
}
