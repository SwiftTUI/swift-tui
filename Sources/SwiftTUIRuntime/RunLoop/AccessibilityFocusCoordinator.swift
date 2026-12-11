import SwiftTUICore

/// Keeps semantic review separate from keyboard focus and arbitrates authored
/// requests against the current committed semantic scope.
@MainActor
package final class AccessibilityFocusCoordinator {
  private struct Target: Equatable {
    var identity: Identity
    var owner: ViewNodeID?
    init(_ node: AccessibilityNode) {
      identity = node.actionIdentity ?? node.identity
      owner = node.viewNodeID
    }
  }
  private var focused: Target?
  private var requestGeneration: UInt64 = 0
  private var consumedRequests: [FocusBindingKey: UInt64] = [:]
  private var preparedRequests: [FocusBindingKey: UInt64] = [:]

  package func accepts(_ node: AccessibilityNode, in snapshot: SemanticSnapshot) -> Bool {
    allowedNodes(in: snapshot).contains { Target($0) == Target(node) }
  }

  @discardableResult
  package func receive(_ node: AccessibilityNode, focused newValue: Bool) -> Bool {
    let target = Target(node)
    if !newValue && focused != target { return false }
    let next = newValue ? target : nil
    guard focused != next else { return false }
    focused = next
    return true
  }

  package func synchronize(snapshot: SemanticSnapshot, registry: LocalFocusBindingRegistry) -> Bool
  {
    let before = focused
    let allowed = allowedNodes(in: snapshot)
    if let focused, !allowed.contains(where: { Target($0) == focused }) { self.focused = nil }
    let bindings = registry.snapshot().filter { $0.domain == .accessibility }
    let sources = registry.sourceSnapshot().filter { $0.domain == .accessibility }
    let liveKeys = Set(bindings.map(\.bindingKey) + sources.map(\.bindingKey))
    consumedRequests = consumedRequests.filter { liveKeys.contains($0.key) }
    preparedRequests = preparedRequests.filter { liveKeys.contains($0.key) }
    var changed = false
    var appliedRequest = false
    for binding in bindings
    where binding.hasPendingRequest
      && consumedRequests[binding.bindingKey] != binding.requestGeneration
    {
      guard !appliedRequest else {
        consumedRequests[binding.bindingKey] = binding.requestGeneration
        continue
      }
      let group = bindings.filter { $0.bindingKey == binding.bindingKey }
      if let selected = group.first(where: \.isSelected) {
        guard
          let node = allowed.first(where: {
            ($0.actionIdentity ?? $0.identity) == selected.identity
          })
        else {
          if preparedRequests[binding.bindingKey] != binding.requestGeneration,
            let preparationIdentity = selected.preparationIdentity,
            allowed.contains(where: { ($0.actionIdentity ?? $0.identity) == preparationIdentity }),
            let prepare = selected.prepareFocus, prepare()
          {
            preparedRequests[binding.bindingKey] = binding.requestGeneration
            changed = true
          } else {
            consumedRequests[binding.bindingKey] = binding.requestGeneration
          }
          continue
        }
        focused = Target(node)
      } else if group.contains(where: \.requestsClear) {
        focused = nil
      } else {
        consumedRequests[binding.bindingKey] = binding.requestGeneration
        continue
      }
      precondition(
        requestGeneration < UInt64.max, "Accessibility focus request generation exhausted")
      requestGeneration += 1
      consumedRequests[binding.bindingKey] = binding.requestGeneration
      appliedRequest = true
    }
    if !appliedRequest,
      let clear = sources.first(where: {
        $0.hasPendingRequest && $0.requestsClear
          && consumedRequests[$0.bindingKey] != $0.requestGeneration
      })
    {
      focused = nil
      precondition(
        requestGeneration < UInt64.max, "Accessibility focus request generation exhausted")
      requestGeneration += 1
      consumedRequests[clear.bindingKey] = clear.requestGeneration
      appliedRequest = true
    }
    if appliedRequest {
      // A ready authored request wins over an earlier reveal preparation.
      // Its delayed row must not steal focus on the following frame.
      for binding in bindings where binding.hasPendingRequest {
        consumedRequests[binding.bindingKey] = binding.requestGeneration
      }
    }
    // A request prepared for a lazy row gets one subsequent publication to
    // resolve; all other unmatched requests are consumed in this commit.
    let deferred = Set(
      bindings.filter {
        $0.hasPendingRequest && preparedRequests[$0.bindingKey] == $0.requestGeneration
          && consumedRequests[$0.bindingKey] != $0.requestGeneration
      }.map(\.bindingKey))
    changed =
      registry.sync(
        actualFocusedIdentity: focused?.identity, domain: .accessibility,
        deferredRequests: deferred) || changed
    return changed || appliedRequest || before != focused
  }

  package func present(in snapshot: inout SemanticSnapshot) {
    for index in snapshot.accessibilityNodes.indices {
      snapshot.accessibilityNodes[index].isAccessibilityFocused =
        Target(snapshot.accessibilityNodes[index]) == focused
    }
    if requestGeneration > 0 {
      snapshot.accessibilityFocusRequest = .init(
        generation: requestGeneration,
        actionTarget: snapshot.accessibilityNodes.first(where: \.isAccessibilityFocused)?
          .typedActionTarget)
    }
  }

  private func allowedNodes(in snapshot: SemanticSnapshot) -> [AccessibilityNode] {
    let regions = snapshot.focusRegions + snapshot.accessibilityActionRegions.map(\.route)
    let activeModal =
      snapshot.activeModalScopePath
      ?? regions.compactMap(\.modalFocusScopePath).max { $0.count < $1.count }
    return snapshot.accessibilityNodes.filter { node in
      !node.hidden && node.control?.actions.contains(.accessibilityFocus) == true
        && regions.contains { region in
          region.identity == (node.actionIdentity ?? node.identity)
            && region.ownerNodeID == node.viewNodeID
            && (activeModal == nil || region.modalFocusScopePath == activeModal)
        }
    }
  }
}
