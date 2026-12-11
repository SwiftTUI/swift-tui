import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph

@Suite("Route pairing and registration ordering")
struct RoutePairingRegistryTests {
  @MainActor
  @Test("paired pointer handlers prefer registration recency over node allocation")
  func pairedPointerRecency() {
    let identity = testIdentity("PointerRecency")
    let stale = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 9))
    let live = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 5))
    let probe = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 12))
    let registry = PointerHandlerRegistry()
    var received: [String] = []
    registry.restore(
      [
        live: { _ in
          received.append("live")
          return .claimed
        }
      ], recency: 2)
    registry.restore(
      [
        stale: { _ in
          received.append("stale")
          return .claimed
        }
      ], recency: 1)
    registry.restore(
      [
        live: { _ in
          received.append("old snapshot")
          return .claimed
        }
      ], recency: 1)
    #expect(registry.handlerRoute(pairingWith: probe) == live)
    registry.dispatch(
      route: probe,
      event: .init(
        kind: .down(.primary), location: Point.zero, targetRect: .zero))
    #expect(received == ["live"])
    registry.reset(preservingRouteHandlersFor: [identity])
    #expect(registry.handlerRoute(pairingWith: probe) == live)
    registry.removeSubtrees(rootedAt: [identity])
    #expect(registry.handlerRoute(pairingWith: probe) == nil)
    registry.restore([stale: { _ in .claimed }], recency: 0)
    #expect(registry.handlerRoute(pairingWith: probe) == stale)
    registry.reset()
    #expect(registry.handlerRoute(pairingWith: probe) == nil)
  }

  // MARK: - Equality of a route and of its ID

  @Test("two owned routes with different owners are different, and their route IDs are equal")
  func ownedRouteEqualityIncludesTheOwner() {
    let identity = testIdentity("PairingRoot", "control")
    let unowned = OwnedRoute(identity: identity)
    let ownedByFive = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 5))
    let ownedByNine = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 9))
    let otherIdentity = OwnedRoute(identity: testIdentity("PairingRoot", "other"))

    #expect(unowned != ownedByFive)
    #expect(ownedByFive != ownedByNine)
    #expect(ownedByFive == OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 5)))

    #expect(unowned.id == ownedByFive.id)
    #expect(ownedByFive.id == ownedByNine.id)
    #expect(otherIdentity.id != ownedByFive.id)
  }

  @Test("interaction regions of two mints have one route ID, and are not equal")
  func interactionRegionEqualityIncludesTheOwner() {
    func region(owner: UInt64) -> InteractionRegion {
      InteractionRegion(
        identity: testIdentity("control"),
        rect: .zero,
        route: OwnedRoute(
          identity: testIdentity("control"), ownerNodeID: ViewNodeID(rawValue: owner))
      )
    }
    #expect(region(owner: 5).routeID == RouteID(identity: testIdentity("control")))
    #expect(region(owner: 5).routeID == region(owner: 9).routeID)
    #expect(region(owner: 5) == region(owner: 5))
    #expect(region(owner: 5) != region(owner: 9))
  }

  // MARK: - Pointer handler pairing

  @MainActor
  @Test("paired pointer dispatch deterministically prefers the freshest owner")
  func pairedPointerDispatchPrefersFreshestOwner() {
    let identity = testIdentity("PairingRoot", "control")
    let staleRoute = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 5))
    let freshRoute = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 9))
    let registry = PointerHandlerRegistry()

    var received: [String] = []
    registry.register(route: staleRoute) { _ in
      received.append("stale")
      return .claimed
    }
    registry.register(route: freshRoute) { _ in
      received.append("fresh")
      return .claimed
    }

    let event = LocalPointerEvent(
      kind: .down(.primary),
      location: Point(x: 0, y: 0),
      targetRect: .zero
    )

    // An exact route still dispatches exactly.
    #expect(registry.dispatch(route: staleRoute, event: event) == .claimed)
    #expect(received == ["stale"])
    received = []

    // An owner-less probe (the run loop's ancestor-walk fallback) pairs with
    // both entries; the freshest owner must win — the old wildcard `==` left
    // this to hash-seeded dictionary probe order.
    #expect(
      registry.dispatch(route: OwnedRoute(identity: identity), event: event)
        == .claimed
    )
    #expect(received == ["fresh"])
    received = []

    // A probe carrying a re-minted (unknown) owner pairs the same way.
    let reMinted = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 12))
    #expect(registry.dispatch(route: reMinted, event: event) == .claimed)
    #expect(received == ["fresh"])
    #expect(registry.handlerRoute(pairingWith: reMinted) == freshRoute)
    #expect(registry.hasHandler(pairingWith: reMinted))
    #expect(!registry.hasHandler(route: reMinted))
  }

  @MainActor
  @Test("paired hover dispatch prefers the freshest recency, then owner")
  func pairedHoverDispatchPrefersFreshestRecency() {
    let identity = testIdentity("PairingRoot", "hoverable")
    let olderRoute = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 9))
    let fresherRoute = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 5))
    let registry = PointerHandlerRegistry()

    var received: [String] = []
    // Restore with distinct recencies: insertion evicts the strictly staler
    // copy, so only the fresher handler remains to receive a paired dispatch.
    registry.restoreHover([olderRoute: [{ _ in received.append("older") }]], recency: 1)
    registry.restoreHover([fresherRoute: [{ _ in received.append("fresher") }]], recency: 2)

    registry.dispatchHover(
      route: OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 12)),
      phase: .exited
    )
    #expect(received == ["fresher"])
    received = []

    // Equal recency keeps genuinely stacked entries; the owner tiebreak makes
    // the paired pick deterministic.
    let stackedLow = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 21))
    let stackedHigh = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 22))
    registry.restoreHover(
      [
        stackedLow: [{ _ in received.append("low") }],
        stackedHigh: [{ _ in received.append("high") }],
      ],
      recency: 3
    )
    registry.dispatchHover(route: OwnedRoute(identity: identity), phase: .exited)
    #expect(received == ["high"])
  }

  @MainActor
  @Test("stacked hover levels on one route all receive each phase in order")
  func stackedHoverLevelsAllReceiveEachPhase() {
    let identity = testIdentity("PairingRoot", "stackedHover")
    let route = OwnedRoute(identity: identity, ownerNodeID: ViewNodeID(rawValue: 7))
    let registry = PointerHandlerRegistry()

    var received: [String] = []
    // One route carrying a two-level stack — the shape stacked
    // `.onPointerHover` modifiers on a single chain node produce.
    registry.restoreHover(
      [route: [{ _ in received.append("inner") }, { _ in received.append("outer") }]],
      recency: 1
    )
    registry.dispatchHover(route: OwnedRoute(identity: identity), phase: .exited)
    #expect(received == ["inner", "outer"])
    received = []

    // The per-frame double restore is idempotent: an equal-recency restore
    // replaces the stack wholesale instead of appending duplicates.
    registry.restoreHover(
      [route: [{ _ in received.append("inner") }, { _ in received.append("outer") }]],
      recency: 1
    )
    registry.dispatchHover(route: OwnedRoute(identity: identity), phase: .exited)
    #expect(received == ["inner", "outer"])
  }

  // MARK: - Key/paste registration ordinals

  @MainActor
  @Test("stacked key press priority follows persisted ordinals, not owner node IDs")
  func stackedKeyPressPriorityFollowsPersistedOrdinals() {
    let identity = testIdentity("PairingRoot", "focused")
    let registry = KeyHandlerRegistry()

    var received: [String] = []
    let innerOwner = RuntimeRegistrationOwnerKey(
      viewNodeID: ViewNodeID(rawValue: 9),
      identity: identity
    )
    let outerOwner = RuntimeRegistrationOwnerKey(
      viewNodeID: ViewNodeID(rawValue: 5),
      identity: identity
    )

    // Fresh frame: the inner level registers first (ordinal 0, later-allocated
    // node), the outer second (ordinal 1). Dispatch walks the stack outermost
    // first, so the outer handler consumes.
    registry.restoreKeyPressHandlers(
      [
        identity: [
          .init { _ in
            received.append("inner")
            return true
          }
        ]
      ],
      ownersByIdentity: [identity: innerOwner],
      ordinalsByIdentity: [identity: 0]
    )
    registry.restoreKeyPressHandlers(
      [
        identity: [
          .init { _ in
            received.append("outer")
            return true
          }
        ]
      ],
      ownersByIdentity: [identity: outerOwner],
      ordinalsByIdentity: [identity: 1]
    )

    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.character("k"))))
    #expect(received == ["outer"])
    received = []

    // Partial republication after the outer level's node re-mints: its bucket
    // returns under a fresh, higher ViewNodeID but the SAME persisted ordinal.
    // Owner-derived ordering (the old scheme) would now sort the outer level
    // innermost and hand the key to the inner handler first — the inversion
    // this registry must not exhibit.
    let reMintedOuterOwner = RuntimeRegistrationOwnerKey(
      viewNodeID: ViewNodeID(rawValue: 12),
      identity: identity
    )
    registry.removeSubtrees(rootedAt: [identity])
    registry.restoreKeyPressHandlers(
      [
        identity: [
          .init { _ in
            received.append("inner")
            return true
          }
        ]
      ],
      ownersByIdentity: [identity: innerOwner],
      ordinalsByIdentity: [identity: 0]
    )
    registry.restoreKeyPressHandlers(
      [
        identity: [
          .init { _ in
            received.append("outer")
            return true
          }
        ]
      ],
      ownersByIdentity: [identity: reMintedOuterOwner],
      ordinalsByIdentity: [identity: 1]
    )

    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.character("k"))))
    #expect(received == ["outer"])
  }

  @MainActor
  @Test("stacked paste priority follows persisted ordinals across a re-mint")
  func stackedPastePriorityFollowsPersistedOrdinalsAcrossReMint() {
    // Paste has no matcher — bucket order alone selects the consumer, so an
    // ordinal inversion silently redirects every paste.
    let identity = testIdentity("PairingRoot", "pasteTarget")
    let registry = KeyHandlerRegistry()

    var received: [String] = []
    let innerOwner = RuntimeRegistrationOwnerKey(
      viewNodeID: ViewNodeID(rawValue: 9),
      identity: identity
    )
    let reMintedOuterOwner = RuntimeRegistrationOwnerKey(
      viewNodeID: ViewNodeID(rawValue: 12),
      identity: identity
    )

    registry.restorePasteHandlers(
      [
        identity: [
          { _ in
            received.append("inner")
            return true
          }
        ]
      ],
      ownersByIdentity: [identity: innerOwner],
      ordinalsByIdentity: [identity: 0]
    )
    registry.restorePasteHandlers(
      [
        identity: [
          { _ in
            received.append("outer")
            return true
          }
        ]
      ],
      ownersByIdentity: [identity: reMintedOuterOwner],
      ordinalsByIdentity: [identity: 1]
    )

    #expect(registry.dispatchPaste(identity: identity, content: "clipboard"))
    #expect(received == ["outer"])
  }

  @MainActor
  @Test("fresh key press registrations mint ordinals above restored ones")
  func freshKeyPressRegistrationsMintOrdinalsAboveRestoredOnes() {
    // A bucket restored with a recorded ordinal must push the registry's mint
    // past it, so a level that genuinely re-registers (its record was pruned)
    // joins the back of the stack instead of colliding into a tie.
    let identity = testIdentity("PairingRoot", "restoredThenFresh")
    let registry = KeyHandlerRegistry()

    var received: [String] = []
    let restoredOwner = RuntimeRegistrationOwnerKey(
      viewNodeID: ViewNodeID(rawValue: 9),
      identity: identity
    )
    registry.restoreKeyPressHandlers(
      [
        identity: [
          .init { _ in
            received.append("restored")
            return true
          }
        ]
      ],
      ownersByIdentity: [identity: restoredOwner],
      ordinalsByIdentity: [identity: 7]
    )
    // No ViewNodeContext in a unit test, so this registers under the nil-node
    // owner — a distinct bucket whose ordinal must mint above 7.
    registry.register(
      identity: identity,
      keyPressHandler: { _ in
        received.append("fresh")
        return true
      }
    )

    #expect(registry.dispatch(identity: identity, keyPress: KeyPress(.character("k"))))
    #expect(received == ["fresh"])
  }
}
