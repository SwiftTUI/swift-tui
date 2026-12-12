import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph

@MainActor
@Suite
struct ScrollPositionRegistryTests {
  @Test(
    "a target command after focus reveal uses the offset that placed its rectangle",
    arguments: ScrollTargetPublication.allCases)
  private func targetCommandAfterFocusReveal(publication: ScrollTargetPublication) {
    let registry = ScrollPositionRegistry()
    let scroll = testIdentity("ValidationForm")
    let field = scroll.child(.named("Field"))
    let input = field.child(.named("Input"))
    var offset = RegisteredScrollOffset.zero
    registry.register(identity: scroll, currentOffset: { offset }, applyOffset: { offset = $0 })
    let route = ScrollRoute(
      identity: scroll,
      viewportRect: CellRect(origin: .zero, size: CellSize(width: 32, height: 5)),
      contentBounds: CellRect(origin: .zero, size: CellSize(width: 32, height: 20)))
    let inputRect = CellRect(origin: CellPoint(x: 0, y: 12), size: CellSize(width: 20, height: 1))
    #expect(
      registry.sync(
        focusedIdentity: input, focusRegions: [FocusRegion(identity: input, rect: inputRect)],
        scrollRoutes: [route],
        scrollTargets: [
          ScrollTarget(
            identity: field, scrollIdentity: scroll,
            rect: CellRect(origin: CellPoint(x: 0, y: 10), size: CellSize(width: 20, height: 4))),
          ScrollTarget(identity: input, scrollIdentity: scroll, rect: inputRect),
        ]))
    #expect(offset == RegisteredScrollOffset(y: 8))

    if publication != .placed {
      let registrations = registry.snapshot()
      registry.preservingGeometry {
        if publication == .elidedFull {
          registry.reset()
        } else {
          registry.removeSubtrees(rootedAt: [scroll])
        }
        registry.restore(registrations)
      }
    }

    // The validation callback reveals the entire field, including its error,
    // after native focus has revealed only the input. No layout has run yet.
    #expect(
      registry.scrollToTarget(
        ScrollTargetQuery(identity: field), anchor: .top, scopeIdentity: scroll))
    #expect(offset == RegisteredScrollOffset(y: 10))
    #expect(
      !registry.scrollToTarget(
        ScrollTargetQuery(identity: field), anchor: .top, scopeIdentity: scroll))
    #expect(offset == RegisteredScrollOffset(y: 10))
  }

  @Test(
    "a registered route with missing geometry never selects a nested route",
    arguments: [false, true])
  func missingGeometryDoesNotRedirectCommands(reRooted: Bool) {
    let registry = ScrollPositionRegistry()
    let reader = testIdentity("MissingGeometryReader")
    let outer = reader.child(.named("Outer"))
    let inner = reRooted ? testIdentity("ReRootedInner") : outer.child(.named("Inner"))
    var outerOffset = RegisteredScrollOffset(y: 5)
    var innerOffset = RegisteredScrollOffset(y: 3)
    registry.register(
      identity: outer, currentOffset: { outerOffset }, applyOffset: { outerOffset = $0 })
    registry.register(
      identity: inner, currentOffset: { innerOffset }, applyOffset: { innerOffset = $0 })
    let route = ScrollRoute(
      identity: inner, viewNodeID: nil,
      viewportRect: CellRect(origin: .zero, size: CellSize(width: 10, height: 3)),
      contentBounds: CellRect(origin: .zero, size: CellSize(width: 10, height: 20)),
      structuralHostChain: reRooted ? [reader, outer] : [])
    registry.updateGeometry(scrollRoutes: [route], scrollTargets: [])

    #expect(registry.viewportRect(scopeIdentity: outer) == nil)
    #expect(!registry.scrollTo(y: 0, scopeIdentity: outer))
    #expect(!registry.scrollToEdge(.bottom, scopeIdentity: outer))
    #expect(outerOffset == RegisteredScrollOffset(y: 5))
    #expect(innerOffset == RegisteredScrollOffset(y: 3))
    // An unregistered reader scope still locates its first nested route,
    // including one hosted across an explicit identity boundary.
    #expect(registry.scrollTo(y: 0, scopeIdentity: reader))
    #expect(innerOffset == .zero)
  }

  @Test(
    "elided publication preserves targets without replaying offset corrections",
    arguments: [false, true])
  func preservedGeometryRetainsTargets(fullPublication: Bool) {
    let registry = ScrollPositionRegistry()
    let identity = testIdentity("PreservedGeometry")
    let target = identity.child(.named("Target"))
    var offset = RegisteredScrollOffset(y: 4)
    registry.register(
      identity: identity, currentOffset: { offset }, applyOffset: { offset = $0 })
    let route = ScrollRoute(
      identity: identity,
      viewportRect: CellRect(origin: .zero, size: CellSize(width: 10, height: 3)),
      contentBounds: CellRect(origin: .zero, size: CellSize(width: 10, height: 20)),
      contentOffset: CellPoint(x: 0, y: 4))
    registry.sync(
      focusedIdentity: nil, focusRegions: [],
      scrollRoutes: [route],
      scrollTargets: [
        ScrollTarget(
          identity: target, scrollIdentity: identity,
          rect: CellRect(origin: CellPoint(x: 0, y: 8), size: CellSize(width: 5, height: 1)))
      ])
    var registrations = registry.snapshot()
    // New input is deliberately outside the previous geometry's range.
    // Restoring geometry must not commit the old frame's clamped offset.
    offset = RegisteredScrollOffset(y: 25)
    registrations[0].resolvedOffset = offset
    registry.preservingGeometry {
      if fullPublication {
        registry.reset()
      } else {
        registry.removeSubtrees(rootedAt: [identity])
      }
      registry.restore(registrations)
    }
    #expect(offset == RegisteredScrollOffset(y: 25))
    #expect(registry.viewportRect(scopeIdentity: identity) == route.viewportRect)
    // Resolve the retained target from a newer, in-range input offset.
    offset = RegisteredScrollOffset(y: 6)
    #expect(
      registry.scrollToTarget(
        ScrollTargetQuery(identity: target), anchor: .top, scopeIdentity: identity))
    #expect(offset == RegisteredScrollOffset(y: 12))
  }

  @Test(
    "nonmatching and unrelated-route commands do not suppress focus relocation",
    arguments: [false, true]
  )
  func commandsOnlySuppressTheirOwnRoute(targetsOtherRoute: Bool) {
    let registry = ScrollPositionRegistry()
    let scroll = testIdentity("CommandScope", "Scroll")
    let other = testIdentity("CommandScope", "Other")
    let focus = scroll.child(.named("Button"))
    let owner = ViewNodeID(rawValue: 1)
    var offset = RegisteredScrollOffset.zero
    registry.restore([
      ScrollPositionRegistration(
        identity: scroll, ownerViewNodeID: owner,
        currentOffset: { offset }, applyOffset: { offset = $0 })
    ])
    registry.register(identity: other, currentOffset: { .zero }, applyOffset: { _ in })
    let viewport = CellRect(origin: .zero, size: CellSize(width: 20, height: 5))
    let route = ScrollRoute(
      identity: scroll, viewNodeID: owner, viewportRect: viewport,
      contentBounds: CellRect(origin: .zero, size: CellSize(width: 20, height: 30)))
    let otherRoute = ScrollRoute(
      identity: other, viewportRect: viewport,
      contentBounds: CellRect(origin: .zero, size: CellSize(width: 20, height: 30)))
    let region = FocusRegion(
      identity: focus, rect: CellRect(origin: .zero, size: CellSize(width: 4, height: 1)))
    _ = registry.sync(
      focusedIdentity: focus, focusRegions: [region], scrollRoutes: [route, otherRoute],
      scrollTargets: [ScrollTarget(identity: focus, scrollIdentity: scroll, rect: region.rect)])
    if targetsOtherRoute {
      #expect(!registry.scrollTo(y: 0, scopeIdentity: other))
    } else {
      #expect(
        !registry.scrollToTarget(
          ScrollTargetQuery(identity: testIdentity("Missing")), anchor: nil, scopeIdentity: scroll))
    }
    let moved = CellRect(origin: CellPoint(x: 0, y: 12), size: CellSize(width: 4, height: 1))
    #expect(
      registry.revealFocusAfterGeometryChange(
        region, previousRoutes: [route, otherRoute],
        previousTargets: [ScrollTarget(identity: focus, scrollIdentity: scroll, rect: region.rect)],
        scrollRoutes: [route, otherRoute],
        scrollTargets: [ScrollTarget(identity: focus, scrollIdentity: scroll, rect: moved)],
        focusRegions: [region]))
    #expect(offset == RegisteredScrollOffset(x: 0, y: 8))
  }

  @Test("new focus retains priority over an equal-offset command")
  func newFocusRevealsAfterEqualOffsetCommand() {
    let registry = ScrollPositionRegistry()
    let scroll = testIdentity("NewFocusCommand")
    let first = scroll.child(.named("First"))
    let next = scroll.child(.named("Next"))
    var offset = RegisteredScrollOffset.zero
    registry.register(identity: scroll, currentOffset: { offset }, applyOffset: { offset = $0 })
    let route = ScrollRoute(
      identity: scroll,
      viewportRect: CellRect(origin: .zero, size: CellSize(width: 20, height: 5)),
      contentBounds: CellRect(origin: .zero, size: CellSize(width: 20, height: 30)))
    let firstRegion = FocusRegion(
      identity: first, rect: CellRect(origin: .zero, size: CellSize(width: 4, height: 1)))
    let nextRegion = FocusRegion(
      identity: next,
      rect: CellRect(origin: CellPoint(x: 0, y: 12), size: CellSize(width: 4, height: 1)))
    _ = registry.sync(focusedIdentity: first, focusRegions: [firstRegion], scrollRoutes: [route])
    #expect(!registry.scrollTo(y: 0, scopeIdentity: scroll))
    #expect(registry.sync(focusedIdentity: next, focusRegions: [nextRegion], scrollRoutes: [route]))
    #expect(offset == RegisteredScrollOffset(x: 0, y: 8))
  }

  @Test(
    "same-anchor collection commands refine the latest target once and yield to newer input",
    arguments: [false, true], [false, true]
  )
  func repeatedCollectionCommandRefinement(replacesTarget: Bool, newerInput: Bool) {
    let registry = ScrollPositionRegistry()
    let identity = testIdentity("RepeatedCollectionCommand")
    let first = ScrollTargetQuery(identity: identity.child(.named("First")))
    let second =
      replacesTarget ? ScrollTargetQuery(identity: identity.child(.named("Second"))) : first
    var anchor: CollectionScrollAnchor?
    var queries: [ScrollTargetQuery] = []
    registry.register(
      identity: identity,
      currentOffset: { .zero },
      applyOffset: { _ in },
      currentCollectionAnchor: { anchor },
      revealTarget: { query, _ in
        queries.append(query)
        let changed = anchor != .row(45)
        anchor = .row(45)
        return changed
      }
    )
    var route = ScrollRoute(
      identity: identity,
      viewportRect: .init(origin: .zero, size: .init(width: 20, height: 5)),
      contentBounds: .init(origin: .zero, size: .init(width: 20, height: 100)))
    registry.updateGeometry(scrollRoutes: [route], scrollTargets: [])
    #expect(registry.scrollToTarget(first, anchor: .bottom, scopeIdentity: nil))
    #expect(!registry.scrollToTarget(second, anchor: .bottom, scopeIdentity: nil))
    if newerInput { anchor = .row(46) }
    route.collectionScrollLayout = .init(
      geometry: .init(rowCount: 100, rowSpan: 1, rowHeights: [50: 3]),
      visibleLines: 45..<50, anchor: .row(45))
    for _ in 0..<2 {
      _ = registry.sync(focusedIdentity: nil, focusRegions: [], scrollRoutes: [route])
    }
    #expect(queries == (newerInput ? [first, second] : [first, second, second]))
    #expect(anchor == (newerInput ? .row(46) : .row(45)))
  }

  @Test("scroll route initializers preserve explicit content offsets")
  func scrollRouteInitializersPreserveExplicitContentOffsets() {
    let identity = testIdentity("Scroll")
    let viewportRect = CellRect(origin: .zero, size: .init(width: 10, height: 4))
    let contentBounds = CellRect(origin: .zero, size: .init(width: 10, height: 12))
    let contentOffset = CellPoint(x: 2, y: 5)

    let publicRoute = ScrollRoute(
      identity: identity,
      viewportRect: viewportRect,
      contentBounds: contentBounds,
      contentOffset: contentOffset
    )

    let packageRoute = ScrollRoute(
      identity: identity,
      viewNodeID: ViewNodeID(rawValue: 1),
      viewportRect: viewportRect,
      contentBounds: contentBounds,
      contentOffset: contentOffset
    )

    #expect(publicRoute.contentOffset == contentOffset)
    #expect(packageRoute.contentOffset == contentOffset)
  }

  @Test(
    "collection resize focus recovery observes viewport and row changes and yields to newer input",
    arguments: [false, true],
    CollectionRecoveryChange.allCases
  )
  private func collectionResizeFocusRecoveryHonorsScrollAnchor(
    hasNewerAnchor: Bool, change: CollectionRecoveryChange
  ) {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("ResizeCollection")
    let focusedIdentity = testIdentity("ResizeCollection", "Row", "8")
    let graph = ViewGraph()
    graph.beginFrame()
    let ownerNode = graph.beginEvaluation(identity: scrollIdentity, invalidator: nil)
    var logicalAnchor: CollectionScrollAnchor? = .row(3)
    var offset = RegisteredScrollOffset(x: 0, y: 9)
    var revealCalls = 0
    var offsetWrites = 0

    ViewNodeContext.withValue(ownerNode) {
      registry.register(
        identity: scrollIdentity,
        currentOffset: { offset },
        applyOffset: {
          offsetWrites += 1
          offset = $0
        },
        currentCollectionAnchor: { logicalAnchor },
        revealTarget: { query, anchor in
          revealCalls += 1
          #expect(query == ScrollTargetQuery(identity: focusedIdentity))
          #expect(anchor == nil)
          logicalAnchor = .row(7)
          offset = RegisteredScrollOffset(x: 0, y: 21)
          return true
        }
      )
    }

    let focusedRegion = FocusRegion(
      identity: focusedIdentity,
      rect: CellRect(origin: CellPoint(x: 0, y: 5), size: CellSize(width: 5, height: 1)),
      modalFocusScopePath: nil,
      ownerNodeID: ownerNode.viewNodeID,
      ownerIdentity: scrollIdentity
    )
    var previousGeometry = CollectionScrollGeometry(rowCount: 12, rowSpan: 1)
    var nextGeometry = previousGeometry
    var viewportSize = CellSize(width: 32, height: 8)
    var visibleLines = 3..<11
    let expectsGeometryRecovery: Bool
    switch change {
    case .unchanged:
      expectsGeometryRecovery = false
    case .viewportWidth:
      viewportSize = CellSize(width: 10, height: 8)
      expectsGeometryRecovery = true
    case .viewportHeight:
      viewportSize = CellSize(width: 32, height: 12)
      expectsGeometryRecovery = true
    case .usableHeight:
      visibleLines = 3..<9
      expectsGeometryRecovery = true
    case .estimatedRowSpan:
      nextGeometry = CollectionScrollGeometry(rowCount: 12, rowSpan: 3)
      expectsGeometryRecovery = true
    case .measuredRowGrowth:
      nextGeometry = CollectionScrollGeometry(rowCount: 12, rowSpan: 1, rowHeights: [7: 3])
      expectsGeometryRecovery = true
    case .measuredRowShrink:
      previousGeometry = CollectionScrollGeometry(rowCount: 12, rowSpan: 1, rowHeights: [7: 3])
      expectsGeometryRecovery = true
    case .redistributedHeights:
      previousGeometry = CollectionScrollGeometry(rowCount: 12, rowSpan: 1, rowHeights: [9: 4])
      nextGeometry = CollectionScrollGeometry(rowCount: 12, rowSpan: 1, rowHeights: [6: 4])
      expectsGeometryRecovery = true
    case .viewportAndRows:
      viewportSize = CellSize(width: 10, height: 8)
      nextGeometry = CollectionScrollGeometry(rowCount: 12, rowSpan: 3)
      expectsGeometryRecovery = true
    case .removedRow:
      nextGeometry = CollectionScrollGeometry(rowCount: 11, rowSpan: 1)
      expectsGeometryRecovery = false
    case .removedRowAndGrowth:
      nextGeometry = CollectionScrollGeometry(rowCount: 11, rowSpan: 3)
      expectsGeometryRecovery = false
    case .appendedRow:
      nextGeometry = CollectionScrollGeometry(rowCount: 13, rowSpan: 1)
      expectsGeometryRecovery = false
    case .removedRowAndViewport:
      viewportSize = CellSize(width: 32, height: 12)
      nextGeometry = CollectionScrollGeometry(rowCount: 11, rowSpan: 1)
      expectsGeometryRecovery = true
    }
    var previousRoute = ScrollRoute(
      identity: scrollIdentity,
      viewNodeID: ownerNode.viewNodeID,
      viewportRect: CellRect(origin: .zero, size: CellSize(width: 32, height: 8)),
      contentBounds: CellRect(origin: CellPoint(x: 0, y: -3), size: CellSize(width: 32, height: 12))
    )
    previousRoute.collectionScrollLayout = CollectionScrollLayout(
      geometry: previousGeometry,
      visibleLines: 3..<11,
      anchor: .row(3)
    )
    var resizedRoute = ScrollRoute(
      identity: scrollIdentity,
      viewNodeID: ownerNode.viewNodeID,
      viewportRect: CellRect(origin: .zero, size: viewportSize),
      contentBounds: CellRect(origin: CellPoint(x: 0, y: -9), size: CellSize(width: 10, height: 36))
    )
    resizedRoute.collectionScrollLayout = CollectionScrollLayout(
      geometry: nextGeometry,
      visibleLines: visibleLines,
      anchor: .row(3)
    )

    // A command arriving after measurement must retain priority over resize recovery.
    if hasNewerAnchor {
      logicalAnchor = .end
      offset = RegisteredScrollOffset(x: 0, y: 28)
    }
    let changed = registry.revealCollectionFocusAfterResize(
      focusedRegion,
      previousRoutes: [previousRoute],
      scrollRoutes: [resizedRoute],
      scrollTargets: []
    )

    let shouldRecover = !hasNewerAnchor && expectsGeometryRecovery
    let expectedOffset: Int
    let expectedAnchor: CollectionScrollAnchor
    if hasNewerAnchor {
      expectedOffset = 28
      expectedAnchor = .end
    } else if shouldRecover {
      expectedOffset = 21
      expectedAnchor = .row(7)
    } else {
      expectedOffset = 9
      expectedAnchor = .row(3)
    }
    #expect(changed == shouldRecover)
    #expect(revealCalls == (shouldRecover ? 1 : 0))
    #expect(offsetWrites == 0)
    #expect(offset == RegisteredScrollOffset(x: 0, y: expectedOffset))
    #expect(logicalAnchor == expectedAnchor)
  }

  @Test("collection recovery rejects a departed owner and preserves an unrelated scroll binding")
  func collectionRecoveryRequiresTheCurrentOwner() {
    let registry = ScrollPositionRegistry()
    let collection = testIdentity("ReplacedCollection")
    let sibling = testIdentity("SiblingCollection")
    let departedOwner = ViewNodeID(rawValue: 1)
    let currentOwner = ViewNodeID(rawValue: 2)
    var revealCalls = 0
    var offsetWrites = 0
    let registration = ScrollPositionRegistration(
      identity: collection,
      ownerViewNodeID: currentOwner,
      currentOffset: { RegisteredScrollOffset(x: 0, y: 3) },
      applyOffset: { _ in offsetWrites += 1 },
      currentCollectionAnchor: { .row(3) },
      revealTarget: { _, _ in
        revealCalls += 1
        return true
      }
    )
    let siblingRegistration = ScrollPositionRegistration(
      identity: sibling,
      ownerViewNodeID: departedOwner,
      currentOffset: { RegisteredScrollOffset(x: 0, y: 5) },
      applyOffset: { _ in offsetWrites += 1 },
      currentCollectionAnchor: { .row(5) },
      revealTarget: { _, _ in
        revealCalls += 1
        return true
      }
    )
    registry.restore([registration, siblingRegistration])
    let staleFocus = FocusRegion(
      identity: collection.child(.named("Row7")),
      rect: CellRect(origin: .zero, size: CellSize(width: 8, height: 1)),
      modalFocusScopePath: nil, ownerNodeID: departedOwner, ownerIdentity: collection)
    var previous = ScrollRoute(
      identity: collection, viewNodeID: departedOwner,
      viewportRect: CellRect(origin: .zero, size: CellSize(width: 20, height: 6)),
      contentBounds: CellRect(origin: .zero, size: CellSize(width: 20, height: 12)))
    previous.collectionScrollLayout = CollectionScrollLayout(
      geometry: CollectionScrollGeometry(rowCount: 12, rowSpan: 1),
      visibleLines: 3..<9, anchor: .row(3))
    var current = ScrollRoute(
      identity: collection, viewNodeID: currentOwner,
      viewportRect: previous.viewportRect,
      contentBounds: CellRect(origin: .zero, size: CellSize(width: 20, height: 36)))
    current.collectionScrollLayout = CollectionScrollLayout(
      geometry: CollectionScrollGeometry(rowCount: 12, rowSpan: 3),
      visibleLines: 9..<15, anchor: .row(3))

    let recovered = registry.revealCollectionFocusAfterResize(
      staleFocus, previousRoutes: [previous], scrollRoutes: [current], scrollTargets: [])

    #expect(!recovered)
    #expect(revealCalls == 0)
    #expect(offsetWrites == 0)
    #expect(registry.snapshot().count == 2)
  }

  @Test("focused rect below viewport scrolls by the minimum reveal delta")
  func focusedRectBelowViewportScrollsByMinimumRevealDelta() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let focusedIdentity = testIdentity("Scroll", "Content", "Button")
    var offset = RegisteredScrollOffset.zero

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )

    let changed = registry.sync(
      focusedIdentity: focusedIdentity,
      focusRegions: [
        FocusRegion(
          identity: focusedIdentity,
          rect: .init(origin: .init(x: 0, y: 6), size: .init(width: 4, height: 1))
        )
      ],
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: .init(origin: .zero, size: .init(width: 10, height: 4)),
          contentBounds: .init(origin: .zero, size: .init(width: 10, height: 12))
        )
      ]
    )

    #expect(changed)
    #expect(offset == .init(x: 0, y: 3))
  }

  @Test("focused rect above viewport scrolls by the minimum reveal delta")
  func focusedRectAboveViewportScrollsByMinimumRevealDelta() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let focusedIdentity = testIdentity("Scroll", "Content", "Button")
    var offset = RegisteredScrollOffset(x: 0, y: 5)

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )

    let changed = registry.sync(
      focusedIdentity: focusedIdentity,
      focusRegions: [
        FocusRegion(
          identity: focusedIdentity,
          rect: .init(origin: .init(x: 0, y: -2), size: .init(width: 4, height: 1))
        )
      ],
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: .init(origin: .zero, size: .init(width: 10, height: 4)),
          contentBounds: .init(origin: .init(x: 0, y: -5), size: .init(width: 10, height: 12))
        )
      ]
    )

    #expect(changed)
    #expect(offset == .init(x: 0, y: 3))
  }

  @Test("visible focused rect does not scroll")
  func visibleFocusedRectDoesNotScroll() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let focusedIdentity = testIdentity("Scroll", "Content", "Button")
    var offset = RegisteredScrollOffset(x: 0, y: 2)

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )

    let changed = registry.sync(
      focusedIdentity: focusedIdentity,
      focusRegions: [
        FocusRegion(
          identity: focusedIdentity,
          rect: .init(origin: .init(x: 0, y: 1), size: .init(width: 4, height: 1))
        )
      ],
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: .init(origin: .zero, size: .init(width: 10, height: 4)),
          contentBounds: .init(origin: .init(x: 0, y: -2), size: .init(width: 10, height: 12))
        )
      ]
    )

    #expect(!changed)
    #expect(offset == .init(x: 0, y: 2))
  }

  @Test("visible focused rect preserves the producer's usable-viewport offset")
  func visibleFocusedRectPreservesProducerOffset() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let focusedIdentity = testIdentity("Scroll", "Content", "Button")
    // Two indicator lines leave six usable rows in an eight-line viewport.
    // The collection's final six-row window starts at row six, not row four.
    var offset = RegisteredScrollOffset(x: 0, y: 6)

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 },
      // Collections register a resolver for targets outside their placed window.
      revealTarget: { _, _ in nil }
    )

    let changed = registry.sync(
      focusedIdentity: focusedIdentity,
      focusRegions: [
        FocusRegion(
          identity: focusedIdentity,
          rect: CellRect(origin: CellPoint(x: 0, y: 2), size: CellSize(width: 4, height: 1))
        )
      ],
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: CellRect(origin: .zero, size: CellSize(width: 10, height: 8)),
          contentBounds: CellRect(
            origin: CellPoint(x: 0, y: -6), size: CellSize(width: 10, height: 12))
        )
      ]
    )

    #expect(!changed)
    #expect(offset == RegisteredScrollOffset(x: 0, y: 6))
  }

  @Test(
    "focus reveal preserves the producer's offset on the axis that needs no movement",
    arguments: [
      (
        currentOffset: RegisteredScrollOffset(x: 2, y: 6), targetOrigin: CellPoint(x: -1, y: 2),
        expectedOffset: RegisteredScrollOffset(x: 1, y: 6)
      ),
      (
        currentOffset: RegisteredScrollOffset(x: 2, y: 6), targetOrigin: CellPoint(x: 8, y: 2),
        expectedOffset: RegisteredScrollOffset(x: 3, y: 6)
      ),
      (
        currentOffset: RegisteredScrollOffset(x: 6, y: 2), targetOrigin: CellPoint(x: 2, y: -1),
        expectedOffset: RegisteredScrollOffset(x: 6, y: 1)
      ),
      (
        currentOffset: RegisteredScrollOffset(x: 6, y: 2), targetOrigin: CellPoint(x: 2, y: 8),
        expectedOffset: RegisteredScrollOffset(x: 6, y: 3)
      ),
      (
        currentOffset: RegisteredScrollOffset(x: 0, y: 6), targetOrigin: CellPoint(x: -1, y: 2),
        expectedOffset: RegisteredScrollOffset(x: 0, y: 6)
      ),
      (
        currentOffset: RegisteredScrollOffset(x: 4, y: 6), targetOrigin: CellPoint(x: 8, y: 2),
        expectedOffset: RegisteredScrollOffset(x: 4, y: 6)
      ),
    ])
  func focusRevealPreservesOffsetOnUnmovedAxis(
    currentOffset: RegisteredScrollOffset, targetOrigin: CellPoint,
    expectedOffset: RegisteredScrollOffset
  ) {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let focusedIdentity = testIdentity("Scroll", "Content", "Button")
    var offset = currentOffset

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 },
      // Collections register a resolver for targets outside their placed window.
      revealTarget: { _, _ in nil }
    )

    let changed = registry.sync(
      focusedIdentity: focusedIdentity,
      focusRegions: [
        FocusRegion(
          identity: focusedIdentity,
          rect: CellRect(origin: targetOrigin, size: CellSize(width: 1, height: 1))
        )
      ],
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: CellRect(origin: .zero, size: CellSize(width: 8, height: 8)),
          contentBounds: CellRect(
            origin: CellPoint(x: -currentOffset.x, y: -currentOffset.y),
            size: CellSize(width: 12, height: 12))
        )
      ]
    )

    #expect(changed == (expectedOffset != currentOffset))
    #expect(offset == expectedOffset)
  }

  @Test(
    "ordinary focus reveal uses the clamped offset after viewport growth",
    arguments: [false, true], [18, 11]
  )
  func focusRevealAfterViewportGrowth(horizontal: Bool, targetCoordinate: Int) {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("ResizedScroll")
    let focusedIdentity = testIdentity("ResizedScroll", "Content", "Target")
    // A twenty-cell document scrolled to the end of a four-cell viewport
    // stores 16. Growing the viewport to eight cells places it at 12 while
    // the binding still holds 16. Reveal must use that actual placement.
    var offset = horizontal ? RegisteredScrollOffset(x: 16) : RegisteredScrollOffset(y: 16)
    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )
    let route = ScrollRoute(
      identity: scrollIdentity,
      viewportRect: CellRect(origin: .zero, size: CellSize(width: 8, height: 8)),
      contentBounds: CellRect(
        origin: horizontal ? CellPoint(x: -12, y: 0) : CellPoint(x: 0, y: -12),
        size: horizontal ? CellSize(width: 20, height: 8) : CellSize(width: 8, height: 20))
    )
    let target = CellRect(
      origin: horizontal
        ? CellPoint(x: targetCoordinate - 12, y: 0)
        : CellPoint(x: 0, y: targetCoordinate - 12),
      size: CellSize(width: 1, height: 1)
    )

    let changed = registry.sync(
      focusedIdentity: focusedIdentity,
      focusRegions: [FocusRegion(identity: focusedIdentity, rect: target)],
      scrollRoutes: [route]
    )

    // Row/column 18 is already visible; 11 is immediately before the viewport.
    let expected = targetCoordinate == 18 ? 12 : 11
    #expect(changed)
    #expect(
      offset
        == (horizontal ? RegisteredScrollOffset(x: expected) : RegisteredScrollOffset(y: expected)))
  }

  @Test(
    "committed offset corrections preserve focus without overriding new scroll input",
    arguments: ScrollNormalizationInput.allCases)
  private func focusRevealDistinguishesOffsetCorrections(input: ScrollNormalizationInput) {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("NormalizedScroll")
    let focusedIdentity = testIdentity("NormalizedScroll", "Target")
    let owner = ViewNodeID(rawValue: 1)
    var offset = RegisteredScrollOffset(y: 16)
    func register(source: String = "original") {
      registry.restore([
        ScrollPositionRegistration(
          identity: scrollIdentity, ownerViewNodeID: owner, resolvedOffset: offset,
          currentOffset: { offset }, applyOffset: { offset = $0 }, bindingSourceID: AnyID(source))
      ])
    }
    func route(height: Int, offset: Int) -> ScrollRoute {
      ScrollRoute(
        identity: scrollIdentity, viewNodeID: owner,
        viewportRect: .init(origin: .zero, size: .init(width: 8, height: height)),
        contentBounds: .init(origin: .init(x: 0, y: -offset), size: .init(width: 8, height: 20)))
    }
    func target(row: Int) -> ScrollTarget {
      ScrollTarget(
        identity: focusedIdentity, scrollIdentity: scrollIdentity,
        rect: .init(origin: .init(x: 0, y: row), size: .init(width: 1, height: 1)))
    }
    register()
    let previousRoute = route(height: 4, offset: 16)
    let previousTarget = target(row: 2)
    let region = FocusRegion(identity: focusedIdentity, rect: previousTarget.rect)
    #expect(
      !registry.sync(
        focusedIdentity: focusedIdentity, focusRegions: [region], scrollRoutes: [previousRoute],
        scrollTargets: [previousTarget]))

    if input == .beforeResolve { offset = RegisteredScrollOffset(y: 50) }
    register(source: input == .replacedBinding ? "replacement" : "original")
    if input == .afterResolve { offset = RegisteredScrollOffset(y: 12) }
    if input == .sameOffsetCommand { _ = registry.scrollTo(y: 16, scopeIdentity: scrollIdentity) }
    let resizedRoute = route(height: 8, offset: 12)
    registry.commitScrollOffsets([resizedRoute])
    #expect(offset == RegisteredScrollOffset(y: 12))
    if input == .republishedRegistration { register() }

    let changed = registry.revealFocusAfterGeometryChange(
      region, previousRoutes: [previousRoute], previousTargets: [previousTarget],
      scrollRoutes: [resizedRoute], scrollTargets: [target(row: -1)], focusRegions: [region])
    #expect(changed == (input == .none))
    #expect(offset == RegisteredScrollOffset(y: input == .none ? 11 : 12))
  }

  /// Regression for "wheel scroll stalls partway down, must click to continue":
  /// once a control is focused, focus-reveal must NOT re-assert itself every
  /// frame and drag the offset back when the user scrolls that control out of
  /// view. It is a one-shot response to a focus/cursor change.
  @Test("focus-reveal does not fight a user scroll that moves the focused control out of view")
  func focusRevealDoesNotFightUserScroll() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let focusedIdentity = testIdentity("Scroll", "Content", "Button")
    var offset = RegisteredScrollOffset.zero
    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )

    let viewport = CellRect(origin: .zero, size: .init(width: 10, height: 4))
    // The focused control lives at content row 1. Its on-screen rect is
    // `contentRow - offset.y`; the route's content origin shifts by `-offset.y`.
    func syncFocused(contentRow: Int) -> Bool {
      registry.sync(
        focusedIdentity: focusedIdentity,
        focusRegions: [
          FocusRegion(
            identity: focusedIdentity,
            rect: .init(
              origin: .init(x: 0, y: contentRow - offset.y),
              size: .init(width: 4, height: 1))
          )
        ],
        scrollRoutes: [
          ScrollRoute(
            identity: scrollIdentity,
            viewportRect: viewport,
            contentBounds: .init(
              origin: .init(x: 0, y: -offset.y), size: .init(width: 10, height: 20)))
        ]
      )
    }

    // First sync: the focused control (content row 1) is already visible at
    // offset 0, so no scroll — but the reveal anchor is now recorded.
    #expect(!syncFocused(contentRow: 1))
    #expect(offset == .zero)

    // The user wheels down past the focused control (offset jumps to 5; the
    // control is now four rows above the viewport top).
    offset = RegisteredScrollOffset(x: 0, y: 5)
    let changed = syncFocused(contentRow: 1)

    // The fix: reveal must leave the user's offset alone instead of yanking the
    // focused control back into view.
    #expect(!changed)
    #expect(offset == RegisteredScrollOffset(x: 0, y: 5))
  }

  /// The other half of the contract: reveal must still fire when focus moves to
  /// a *different* control that is off-screen.
  @Test("focus-reveal still fires when focus changes to a new off-screen control")
  func focusRevealStillFiresOnFocusChange() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let firstButton = testIdentity("Scroll", "Content", "ButtonA")
    let secondButton = testIdentity("Scroll", "Content", "ButtonB")
    var offset = RegisteredScrollOffset(x: 0, y: 5)
    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )
    let viewport = CellRect(origin: .zero, size: .init(width: 10, height: 4))
    let route = ScrollRoute(
      identity: scrollIdentity,
      viewportRect: viewport,
      contentBounds: .init(origin: .init(x: 0, y: -5), size: .init(width: 10, height: 20)))

    // Focus ButtonA (visible) — records its anchor, no scroll.
    _ = registry.sync(
      focusedIdentity: firstButton,
      focusRegions: [
        FocusRegion(
          identity: firstButton,
          rect: .init(origin: .init(x: 0, y: 1), size: .init(width: 4, height: 1)))
      ],
      scrollRoutes: [route]
    )
    #expect(offset == RegisteredScrollOffset(x: 0, y: 5))

    // Focus moves to ButtonB, which sits two rows above the viewport top.
    let changed = registry.sync(
      focusedIdentity: secondButton,
      focusRegions: [
        FocusRegion(
          identity: secondButton,
          rect: .init(origin: .init(x: 0, y: -2), size: .init(width: 4, height: 1)))
      ],
      scrollRoutes: [route]
    )
    #expect(changed)
    #expect(offset == RegisteredScrollOffset(x: 0, y: 3))
  }

  @Test("scrollTo target below viewport uses the minimum reveal delta")
  func scrollToTargetBelowViewportUsesMinimumRevealDelta() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let targetIdentity = testIdentity("Scroll", "Content", "Target")
    var offset = RegisteredScrollOffset.zero

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )
    registry.updateGeometry(
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: .init(origin: .zero, size: .init(width: 10, height: 4)),
          contentBounds: .init(origin: .zero, size: .init(width: 10, height: 12))
        )
      ],
      scrollTargets: [
        ScrollTarget(
          identity: targetIdentity,
          scrollIdentity: scrollIdentity,
          rect: .init(origin: .init(x: 0, y: 6), size: .init(width: 4, height: 1))
        )
      ]
    )

    let changed = registry.scrollToTarget(
      .init(identity: targetIdentity),
      anchor: nil,
      scopeIdentity: nil
    )

    #expect(changed)
    #expect(offset == .init(x: 0, y: 3))
  }

  @Test("unanchored scrollTo a visible target preserves the producer's offset")
  func unanchoredScrollToVisibleTargetPreservesProducerOffset() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let targetIdentity = testIdentity("Scroll", "Content", "Target")
    var offset = RegisteredScrollOffset(x: 0, y: 6)

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 },
      // Collections register a resolver for targets outside their placed window.
      revealTarget: { _, _ in nil }
    )
    registry.updateGeometry(
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: CellRect(origin: .zero, size: CellSize(width: 10, height: 8)),
          contentBounds: CellRect(
            origin: CellPoint(x: 0, y: -6), size: CellSize(width: 10, height: 12))
        )
      ],
      scrollTargets: [
        ScrollTarget(
          identity: targetIdentity,
          scrollIdentity: scrollIdentity,
          rect: CellRect(origin: CellPoint(x: 0, y: 2), size: CellSize(width: 4, height: 1))
        )
      ]
    )

    let changed = registry.scrollToTarget(
      ScrollTargetQuery(identity: targetIdentity),
      anchor: nil,
      scopeIdentity: nil
    )

    #expect(!changed)
    #expect(offset == RegisteredScrollOffset(x: 0, y: 6))
  }

  @Test("scrollTo target with bottom anchor aligns to the viewport bottom")
  func scrollToTargetBottomAnchorAlignsToViewportBottom() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let targetIdentity = testIdentity("Scroll", "Content", "Target")
    var offset = RegisteredScrollOffset.zero

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )
    registry.updateGeometry(
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: .init(origin: .zero, size: .init(width: 10, height: 4)),
          contentBounds: .init(origin: .zero, size: .init(width: 10, height: 12))
        )
      ],
      scrollTargets: [
        ScrollTarget(
          identity: targetIdentity,
          scrollIdentity: scrollIdentity,
          rect: .init(origin: .init(x: 0, y: 8), size: .init(width: 4, height: 1))
        )
      ]
    )

    let changed = registry.scrollToTarget(
      .init(identity: targetIdentity),
      anchor: .bottom,
      scopeIdentity: nil
    )

    #expect(changed)
    #expect(offset == .init(x: 0, y: 5))
  }

  @Test("scrollTo target clamps anchored offsets at content edges")
  func scrollToTargetClampsAnchoredOffsetsAtContentEdges() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    let targetIdentity = testIdentity("Scroll", "Content", "Target")
    var offset = RegisteredScrollOffset.zero

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )
    registry.updateGeometry(
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: .init(origin: .zero, size: .init(width: 10, height: 4)),
          contentBounds: .init(origin: .zero, size: .init(width: 10, height: 8))
        )
      ],
      scrollTargets: [
        ScrollTarget(
          identity: targetIdentity,
          scrollIdentity: scrollIdentity,
          rect: .init(origin: .init(x: 0, y: 12), size: .init(width: 4, height: 1))
        )
      ]
    )

    let changed = registry.scrollToTarget(
      .init(identity: targetIdentity),
      anchor: .bottom,
      scopeIdentity: nil
    )

    #expect(changed)
    #expect(offset == .init(x: 0, y: 4))
  }

  @Test("scrollTo missing target is a no-op")
  func scrollToMissingTargetIsNoOp() {
    let registry = ScrollPositionRegistry()
    let scrollIdentity = testIdentity("Scroll")
    var offset = RegisteredScrollOffset(x: 1, y: 2)

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )
    registry.updateGeometry(
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: .init(origin: .zero, size: .init(width: 10, height: 4)),
          contentBounds: .init(origin: .zero, size: .init(width: 10, height: 12))
        )
      ],
      scrollTargets: []
    )

    let changed = registry.scrollToTarget(
      .init(identity: testIdentity("Missing")),
      anchor: nil,
      scopeIdentity: nil
    )

    #expect(!changed)
    #expect(offset == .init(x: 1, y: 2))
  }

  @Test("focused text input cursor anchor can reveal a descendant scroll route")
  func focusedTextInputCursorAnchorRevealsDescendantScrollRoute() {
    let registry = ScrollPositionRegistry()
    let focusedIdentity = testIdentity("TextEditor")
    let scrollIdentity = testIdentity("TextEditor", "ScrollView")
    var offset = RegisteredScrollOffset.zero

    registry.register(
      identity: scrollIdentity,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )

    let changed = registry.sync(
      focusedIdentity: focusedIdentity,
      focusRegions: [
        FocusRegion(
          identity: focusedIdentity,
          rect: .init(origin: .zero, size: .init(width: 12, height: 5)),
          focusInteractions: .edit
        )
      ],
      scrollRoutes: [
        ScrollRoute(
          identity: scrollIdentity,
          viewportRect: .init(origin: .zero, size: .init(width: 12, height: 4)),
          contentBounds: .init(origin: .zero, size: .init(width: 12, height: 12))
        )
      ],
      accessibilityNodes: [
        AccessibilityNode(
          identity: focusedIdentity,
          rect: .init(origin: .zero, size: .init(width: 12, height: 5)),
          role: .textEditor,
          cursorAnchor: CellPoint(x: 1, y: 8)
        )
      ]
    )

    #expect(changed)
    #expect(offset == .init(x: 0, y: 5))
  }

  @Test(
    "routesWithCurrentOffsets clamps published offsets without mutating their owner",
    arguments: [4, 8])
  func routesWithCurrentOffsetsFillsLiveOffset(contentWidth: Int) {
    let registry = ScrollPositionRegistry()
    let registered = testIdentity("Scroll")
    let unregistered = testIdentity("Other")
    var offset = RegisteredScrollOffset(x: 1, y: 4)

    registry.register(
      identity: registered,
      currentOffset: { offset },
      applyOffset: { offset = $0 }
    )

    let routes = [
      ScrollRoute(
        identity: registered,
        viewportRect: .init(origin: .zero, size: .init(width: 4, height: 3)),
        contentBounds: .init(origin: .zero, size: .init(width: contentWidth, height: 10))
      ),
      ScrollRoute(
        identity: unregistered,
        viewportRect: .init(origin: .zero, size: .init(width: 4, height: 3)),
        contentBounds: .init(origin: .zero, size: .init(width: contentWidth, height: 10))
      ),
    ]

    let enriched = registry.routesWithCurrentOffsets(routes)
    #expect(enriched.count == 2)
    #expect(enriched[0].contentOffset == .init(x: contentWidth == 4 ? 0 : 1, y: 4))
    #expect(offset == .init(x: 1, y: 4))
    #expect(enriched[1].contentOffset == .zero)
  }
}

private enum ScrollTargetPublication: CaseIterable {
  case placed, elidedFull, elidedSubtree
}

private enum ScrollNormalizationInput: CaseIterable {
  case none, beforeResolve, afterResolve, sameOffsetCommand, replacedBinding,
    republishedRegistration
}

private enum CollectionRecoveryChange: String, CaseIterable {
  case unchanged
  case viewportWidth
  case viewportHeight
  case usableHeight
  case estimatedRowSpan
  case measuredRowGrowth
  case measuredRowShrink
  case redistributedHeights
  case viewportAndRows
  case removedRow
  case removedRowAndGrowth
  case appendedRow
  case removedRowAndViewport
}
