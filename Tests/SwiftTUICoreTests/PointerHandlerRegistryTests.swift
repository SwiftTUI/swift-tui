import Foundation
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph

/// Characterization coverage for the pointer registry's deliberate absence
/// from the node-liveness `prune(keeping:)` fan-out (F101). The registry
/// carries node-liveness-coupled interaction state (hover recency eviction,
/// owner-paired route resolution), but its stale capture/hover routes are
/// cleaned by `RunLoop.processFocusSyncIteration`'s paired-region pass —
/// sequenced immediately after `pruneOrphanedGestures` — not by a `prune`
/// override. These tests pin that shape: if someone later adds a real
/// `prune(keeping:)` override, the no-op characterization below flips and
/// forces a review of the FocusSync sequencing it would interact with.
@MainActor
@Suite("PointerHandlerRegistry liveness characterization")
struct PointerHandlerRegistryTests {
  @Test("prune(keeping:) is a deliberate no-op — even for unowned handlers")
  func pruneIsANoOpForPointerHandlers() {
    // Contrast with the gesture registries: the same nil-viewNodeID owner
    // shape that gesture prune force-drops survives here, because pointer
    // route cleanup belongs to the run loop's paired-region pass (F101).
    let registry = PointerHandlerRegistry()
    let pressRoute = OwnedRoute(identity: Identity(components: [IdentityComponent(rawValue: "b")]))
    let hoverRoute = OwnedRoute(identity: Identity(components: [IdentityComponent(rawValue: "h")]))
    // No ViewNodeContext in a unit test: `.current` owners carry no
    // viewNodeID — the exact shape gesture prune would drop.
    registry.register(route: pressRoute) { _ in .ignored }
    registry.registerHover(route: hoverRoute) { _ in }
    #expect(registry.hasHandler(route: pressRoute))
    #expect(registry.hasHoverHandler(route: hoverRoute))

    registry.prune(keeping: [])

    #expect(registry.hasHandler(route: pressRoute))
    #expect(registry.hasHoverHandler(route: hoverRoute))
  }

  @Test("removeSubtrees remains the registry's structural teardown path")
  func removeSubtreesTearsDownHandlers() {
    let registry = PointerHandlerRegistry()
    let parent = Identity(components: [IdentityComponent(rawValue: "p")])
    let childRoute = OwnedRoute(identity: parent.child(IdentityComponent(rawValue: "c")))
    let siblingRoute = OwnedRoute(
      identity: Identity(components: [IdentityComponent(rawValue: "s")]))
    registry.register(route: childRoute) { _ in .ignored }
    registry.register(route: siblingRoute) { _ in .ignored }

    registry.removeSubtrees(rootedAt: [parent])

    #expect(!registry.hasHandler(route: childRoute))
    #expect(registry.hasHandler(route: siblingRoute))
  }

  @Test("dispatch outcomes distinguish stream routing from release ownership")
  func dispatchOutcomesDistinguishStreamRoutingFromReleaseOwnership() {
    #expect(PointerDispatchOutcome.claimed.wantsPointerStream)
    #expect(PointerDispatchOutcome.observed.wantsPointerStream)
    #expect(!PointerDispatchOutcome.failed.wantsPointerStream)
    #expect(!PointerDispatchOutcome.ignored.wantsPointerStream)
  }
}
