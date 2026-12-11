import Foundation
@_spi(Testing) import SwiftTUITestSupport
import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite(
  "SwiftTUI framework stress behavior",
  .serialized,
  FailOnSoundnessViolationGrowth()
)
struct FrameworkStressTests {
  @Test("portal overlay button chrome leaves no teardown-coherence orphans")
  func portalOverlayButtonChromeLeavesNoTeardownCoherenceOrphans() throws {
    // F04 leak-census residual: button styling-wrapper interiors
    // (`ButtonBody/…/base`, `/overlay`, `/background`) inside
    // presentation-portal overlay entries are anchored only by weak
    // `evaluationHost` links — the style body resolves without its own view
    // node, so the interiors sit in no children slot. When the overlay entry's
    // host generation churns, the strand loses its anchor and the teardown
    // census counts it as an unreachable stored node. The counter must stay
    // flat across open → churn → close → reopen.
    let baseline = SoundnessProbeConfiguration.teardownCoherenceViolationCount
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PortalButtonOrphanRoot"),
      size: .init(width: 72, height: 20)
    ) {
      PortalButtonOrphanFixture()
    }
    defer { harness.shutdown() }

    for _ in 1...3 {
      let rootButtonPoint = try #require(harness.point(forText: "Increment Root"))
      var frame = try harness.clickText("Open Sheet")
      #expect(frame.contains("Sheet body"))
      frame = try harness.click(rootButtonPoint)
      #expect(frame.contains("Sheet body"))
      frame = try harness.clickText("Close Sheet", chooseLast: true)
      #expect(!frame.contains("Sheet body"))
      _ = try harness.click(rootButtonPoint)
    }

    let violations = SoundnessProbeConfiguration.teardownCoherenceViolationCount - baseline
    #expect(
      violations == 0,
      "portal button chrome stranded \(violations) node(s): \(SoundnessProbeConfiguration.lastViolationDetail ?? "no detail recorded")"
    )
  }

  @Test("segmented picker interiors survive tab churn without teardown-coherence orphans")
  func segmentedPickerTabChurnLeavesNoTeardownCoherenceOrphans() throws {
    // Gallery-reported F04 leak: `PickerOptions/ID[<case>]` option rows and
    // `PickerBody` interiors under a churned `TabContentPayload` stay in the
    // node store but lose every anchor to the committed root when the tab
    // switches away (teardown coherence: "N stored node(s) unreachable from
    // the committed root" on every later sampled frame).
    let baseline = SoundnessProbeConfiguration.teardownCoherenceViolationCount
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PickerTabChurnRoot"),
      size: .init(width: 72, height: 20)
    ) {
      PickerTabChurnFixture()
    }
    defer { harness.shutdown() }

    for _ in 1...3 {
      var frame = try harness.clickText("Next Tab")
      #expect(frame.contains("Other body"))
      frame = try harness.clickText("Next Tab")
      #expect(frame.contains("Picker body"))
    }

    let violations = SoundnessProbeConfiguration.teardownCoherenceViolationCount - baseline
    #expect(
      violations == 0,
      "picker interiors stranded across tab churn (\(violations) violation(s)): \(SoundnessProbeConfiguration.lastViolationDetail ?? "no detail recorded")"
    )
  }

  @Test("mixed deferred runtime surfaces survive repeated teardown and recreation")
  func mixedDeferredRuntimeSurfacesSurviveRepeatedTeardownAndRecreation() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("MixedDeferredStressRoot"),
      size: .init(width: 72, height: 20)
    ) {
      MixedDeferredStressFixture()
    }
    defer { harness.shutdown() }

    var maxLifecycleRegistrations = harness.lifecycleRegistrationCount

    // Hot-path budget (plan 2026-08-25-001 Stage 2b): 54.6 s at the full count
    // on the amd64 gate; SWIFTTUI_STRESS_FULL=1 restores it on the nightly lanes.
    for cycle in 1...stressIterations(full: 6, hotPath: 1) {
      let rootButtonPoint = try #require(harness.point(forText: "Increment Root"))

      var frame = try harness.clickText("Increment Root")
      #expect(frame.contains("Root count \(cycle)"))

      frame = try harness.clickText("Open Sheet")
      #expect(frame.contains("Sheet body"))
      #expect(frame.contains("Root count \(cycle)"))
      frame = try harness.click(rootButtonPoint)
      #expect(frame.contains("Sheet body"))
      #expect(frame.contains("Root count \(cycle)"))
      #expect(!frame.contains("Root count \(cycle + 1)"))
      frame = try harness.clickText("Close Sheet", chooseLast: true)
      #expect(!frame.contains("Sheet body"))
      #expect(frame.contains("Root count \(cycle)"))

      frame = try harness.clickText("Next Tab")
      #expect(frame.contains("Nav root"))
      #expect(frame.contains("Root count \(cycle)"))
      frame = try harness.clickText("Push Detail")
      #expect(frame.contains("Destination body"))
      frame = try harness.clickText("Pop Detail", chooseLast: true)
      #expect(!frame.contains("Destination body"))
      #expect(frame.contains("Nav root"))

      frame = try harness.clickText("Next Tab")
      #expect(frame.contains("Presentation root"))
      #expect(frame.contains("Root count \(cycle)"))
      frame = try harness.clickText("Open Confirm")
      #expect(frame.contains("Confirm body"))
      frame = try harness.clickText("Close Confirm", chooseLast: true)
      #expect(!frame.contains("Confirm body"))
      frame = try harness.clickText("Open Popover")
      #expect(frame.contains("Popover body"))
      frame = try harness.clickText("Close Popover", chooseLast: true)
      #expect(!frame.contains("Popover body"))

      frame = try harness.clickText("Next Tab")
      #expect(frame.contains("Geometry tab"))
      #expect(frame.contains("Root count \(cycle)"))
      #expect(!frame.contains("Destination body"))
      #expect(!frame.contains("Confirm body"))
      #expect(!frame.contains("Popover body"))

      maxLifecycleRegistrations = max(
        maxLifecycleRegistrations,
        harness.lifecycleRegistrationCount
      )
    }

    #expect(
      maxLifecycleRegistrations <= 24,
      """
      Deferred surface churn must not accumulate lifecycle handlers without \
      bound; max=\(maxLifecycleRegistrations)
      """
    )
  }

  @Test(".task(id:) stays bounded across lazy-tab selection, descriptor, and identity churn")
  func taskIDStaysBoundedAcrossLazyTabSelectionDescriptorAndIdentityChurn() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("TaskCancellationStressRoot"),
      size: .init(width: 48, height: 12)
    ) {
      TaskCancellationStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.activeTaskCount == 1)
    var maxActiveTasks = harness.activeTaskCount

    for generation in 1...40 {
      let frame = try harness.clickText("Cycle Task")
      maxActiveTasks = max(maxActiveTasks, harness.activeTaskCount)

      #expect(frame.contains("generation \(generation)"))
      #expect(harness.activeTaskCount == 1)
      #expect(harness.activeTaskDescriptorCount == 1)
    }

    #expect(maxActiveTasks == 1)
    harness.shutdown()
    #expect(harness.activeTaskCount == 0)
  }

  @Test("lazy tab actions keep hoisted state isolated across repeated recreation")
  func lazyTabActionsKeepHoistedStateIsolatedAcrossRepeatedRecreation() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("LazyTabStateStressRoot"),
      size: .init(width: 52, height: 12)
    ) {
      LazyTabStateStressFixture()
    }
    defer { harness.shutdown() }

    var frame = harness.frame
    #expect(frame.contains("Totals alpha 0 beta 0"))
    #expect(frame.contains("Alpha action view"))
    #expect(!frame.contains("Beta action view"))

    // Hot-path budget (plan 2026-08-25-001 Stage 2b): 13.1 s at the full count
    // on the amd64 gate; SWIFTTUI_STRESS_FULL=1 restores it on the nightly lanes.
    for iteration in 1...stressIterations(full: 12, hotPath: 4) {
      frame = try harness.clickText("Increment Alpha")
      #expect(frame.contains("Totals alpha \(iteration) beta \(iteration - 1)"))
      #expect(frame.contains("Alpha action view"))
      #expect(!frame.contains("Beta action view"))

      frame = try harness.clickText("Next Counter Tab")
      #expect(frame.contains("Totals alpha \(iteration) beta \(iteration - 1)"))
      #expect(frame.contains("Beta action view"))
      #expect(!frame.contains("Alpha action view"))

      frame = try harness.clickText("Increment Beta")
      #expect(frame.contains("Totals alpha \(iteration) beta \(iteration)"))
      #expect(frame.contains("Beta action view"))
      #expect(!frame.contains("Alpha action view"))

      frame = try harness.clickText("Next Counter Tab")
      #expect(frame.contains("Totals alpha \(iteration) beta \(iteration)"))
      #expect(frame.contains("Alpha action view"))
      #expect(!frame.contains("Beta action view"))
    }
  }

  @Test("deferred presentation sources prune overlays when their owner is recreated")
  func deferredPresentationSourcesPruneOverlaysWhenTheirOwnerIsRecreated() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("DeferredSourcePruningStressRoot"),
      size: .init(width: 64, height: 16)
    ) {
      DeferredSourcePruningStressFixture()
    }
    defer { harness.shutdown() }

    var sourceVersion = 0
    var maxLifecycleRegistrations = harness.lifecycleRegistrationCount

    // Hot-path budget (plan 2026-08-25-001 Stage 2b): 12.0 s at the full count
    // on the amd64 gate; SWIFTTUI_STRESS_FULL=1 restores it on the nightly lanes.
    for iteration in 1...stressIterations(full: 15, hotPath: 5) {
      let surface = DeferredSourcePruningSurface(iteration: iteration)
      var frame = try harness.clickText(surface.openLabel)
      #expect(frame.contains(surface.bodyText))

      frame = try harness.clickText("Replace Source", chooseLast: true)
      sourceVersion += 1
      #expect(frame.contains("Owner version \(sourceVersion)"))
      #expect(!frame.contains("Sheet body"))
      #expect(!frame.contains("Alert body"))
      #expect(!frame.contains("Popover body"))

      maxLifecycleRegistrations = max(
        maxLifecycleRegistrations,
        harness.lifecycleRegistrationCount
      )
    }

    #expect(
      maxLifecycleRegistrations <= 24,
      """
      Presentation owner churn must prune stale overlay lifecycle handlers; \
      max=\(maxLifecycleRegistrations)
      """
    )
  }

  @Test("modal focus restoration stack drains when modal owners are recreated")
  func modalFocusRestorationStackDrainsWhenModalOwnersAreRecreated() throws {
    // Hypothesis: replacing a focused modal's source owner should tear down
    // both the overlay and the focus restoration record for that modal scope.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("ModalFocusRestorationStackStressRoot"),
      size: .init(width: 66, height: 12)
    ) {
      ModalFocusRestorationStackStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.focusModalRestorationStackCount == 0)

    var maxRestorationStackCount = harness.focusModalRestorationStackCount

    // Hot-path budget (plan 2026-08-25-001 Stage 2b): 29.9 s at the full count
    // on the amd64 gate; SWIFTTUI_STRESS_FULL=1 restores it on the nightly lanes.
    for generation in 0..<stressIterations(full: 20, hotPath: 4) {
      _ = try harness.clickText("Base Focus \(generation)")
      var frame = try harness.clickText("Open Modal Owner")
      #expect(frame.contains("Modal body \(generation)"))
      #expect(harness.focusModalRestorationStackCount == 1)

      maxRestorationStackCount = max(
        maxRestorationStackCount,
        harness.focusModalRestorationStackCount
      )

      _ = try harness.clickText("Modal Focus \(generation)", chooseLast: true)
      frame = try harness.clickText("Replace Modal Owner", chooseLast: true)
      #expect(frame.contains("modal owner generation \(generation + 1)"))
      #expect(!frame.contains("Modal body"))

      maxRestorationStackCount = max(
        maxRestorationStackCount,
        harness.focusModalRestorationStackCount
      )

      #expect(harness.focusModalRestorationStackCount == 0)
    }

    // Exact, not `<= 1`: the stack must reach one entry while a modal is open
    // and drain back to zero. The peak is sampled inside the loop right after
    // the modal opens — sampling only after the replace would make this a max
    // over already-drained states, and so assert nothing.
    #expect(maxRestorationStackCount == 1)
  }

  @Test("collection identity churn keeps row actions and tasks bounded")
  func collectionIdentityChurnKeepsRowActionsAndTasksBounded() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("CollectionIdentityChurnStressRoot"),
      size: .init(width: 48, height: 14)
    ) {
      CollectionIdentityChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.activeTaskCount == CollectionIdentityChurnStressFixture.rowCount)
    #expect(
      harness.activeTaskDescriptorCount == CollectionIdentityChurnStressFixture.rowCount)

    var expectedTotal = 0
    var maxActionRegistrations = harness.actionRegistrationCount
    var maxLifecycleRegistrations = harness.lifecycleRegistrationCount
    var maxActiveTasks = harness.activeTaskCount

    for epoch in 0..<20 {
      let firstRowID = CollectionIdentityChurnStressFixture.firstRowID(for: epoch)
      expectedTotal += firstRowID

      var frame = try harness.clickText("Row \(firstRowID)")
      #expect(frame.contains("epoch \(epoch) total \(expectedTotal)"))
      #expect(harness.activeTaskCount == CollectionIdentityChurnStressFixture.rowCount)
      #expect(
        harness.activeTaskDescriptorCount == CollectionIdentityChurnStressFixture.rowCount)

      frame = try harness.clickText("Rebuild Rows")
      #expect(frame.contains("epoch \(epoch + 1) total \(expectedTotal)"))
      #expect(harness.activeTaskCount == CollectionIdentityChurnStressFixture.rowCount)
      #expect(
        harness.activeTaskDescriptorCount == CollectionIdentityChurnStressFixture.rowCount)

      maxActionRegistrations = max(maxActionRegistrations, harness.actionRegistrationCount)
      maxLifecycleRegistrations = max(
        maxLifecycleRegistrations,
        harness.lifecycleRegistrationCount
      )
      maxActiveTasks = max(maxActiveTasks, harness.activeTaskCount)
    }

    #expect(maxActiveTasks == CollectionIdentityChurnStressFixture.rowCount)
    #expect(
      maxActionRegistrations <= CollectionIdentityChurnStressFixture.rowCount + 1,
      """
      Row action registrations should stay bounded by the visible rows plus \
      the rebuild action; max=\(maxActionRegistrations)
      """
    )
    #expect(
      maxLifecycleRegistrations <= CollectionIdentityChurnStressFixture.rowCount * 2,
      """
      Row lifecycle registrations should stay bounded by the visible rows; \
      max=\(maxLifecycleRegistrations)
      """
    )
  }

  @Test("gesture branch replacement keeps recognizers and gesture state bounded")
  func gestureBranchReplacementKeepsRecognizersAndGestureStateBounded() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("GestureBranchReplacementStressRoot"),
      size: .init(width: 52, height: 10)
    ) {
      GestureBranchReplacementStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.pointerHandlerCount == 1)
    #expect(harness.gestureRecognizerCount == 1)
    #expect(harness.gestureStateBindingCount == 1)

    var expectedTotal = 0
    var maxPointerHandlers = harness.pointerHandlerCount
    var maxGestureRecognizers = harness.gestureRecognizerCount
    var maxGestureStateBindings = harness.gestureStateBindingCount

    for iteration in 1...16 {
      let start = try #require(harness.point(forText: "Drag Pad"))
      expectedTotal += 4
      var frame = try harness.drag(
        from: start,
        to: Point(x: start.x + 4, y: start.y)
      )
      #expect(frame.contains("total \(expectedTotal)"))

      frame = try harness.clickText("Swap Gesture Branch")
      #expect(frame.contains("gesture version \(iteration) total \(expectedTotal)"))
      #expect(frame.contains("Drag Pad \(iteration.isMultiple(of: 2) ? "A" : "B")"))

      maxPointerHandlers = max(maxPointerHandlers, harness.pointerHandlerCount)
      maxGestureRecognizers = max(maxGestureRecognizers, harness.gestureRecognizerCount)
      maxGestureStateBindings = max(
        maxGestureStateBindings,
        harness.gestureStateBindingCount
      )

      #expect(harness.pointerHandlerCount == 1)
      #expect(harness.gestureRecognizerCount == 1)
      #expect(harness.gestureStateBindingCount == 1)
    }

    #expect(maxPointerHandlers == 1)
    #expect(maxGestureRecognizers == 1)
    #expect(maxGestureStateBindings == 1)
  }

  @Test("pointer hover handlers stay live and bounded under owner churn")
  func pointerHoverHandlersStayLiveAndBoundedUnderOwnerChurn() throws {
    // Hypothesis: hover-only pointer handlers should be pruned with the owner
    // that authored them, and dispatch should use the current generation's
    // closure after a route identity replacement.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PointerHoverHandlerChurnStressRoot"),
      size: .init(width: 78, height: 8)
    ) {
      PointerHoverHandlerChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.pointerHoverHandlerCount == 1)

    var expectedEntered = 0
    var expectedMoved = 0
    var expectedExited = 0
    var maxHoverHandlers = harness.pointerHoverHandlerCount

    for generation in 0..<24 {
      let hoverPoint = try #require(harness.point(forText: "Hover Pad \(generation)"))
      expectedEntered += generation + 1
      var frame = try harness.movePointer(to: hoverPoint)
      if generation == 0 {
        #expect(
          frame.contains(
            """
            hover generation \(generation) entered \(expectedEntered) \
            moved \(expectedMoved) exited \(expectedExited)
            """
          ),
          "hover enter state mutation should render the current generation; frame:\n\(frame)"
        )
      }

      expectedMoved += generation + 1
      frame = try harness.movePointer(to: Point(x: hoverPoint.x + 1, y: hoverPoint.y))

      expectedExited += generation + 1
      frame = try harness.movePointer(to: Point(x: 77, y: 7))

      frame = try harness.clickText("Rebuild Hover Owner")
      #expect(frame.contains("hover generation \(generation + 1)"))

      maxHoverHandlers = max(maxHoverHandlers, harness.pointerHoverHandlerCount)
      #expect(harness.pointerHoverHandlerCount == 1)
    }

    #expect(maxHoverHandlers == 1)
  }

  @Test("captured drag keeps dispatching when its route's owner re-mints mid-gesture")
  func capturedDragKeepsDispatchingWhenRouteOwnerReMintsMidGesture() throws {
    // Hypothesis: a capturing gesture (DragGesture) must keep receiving
    // `.dragged` and `.up` when the captured route's `ownerNodeID` goes stale
    // mid-gesture — the effect a churn frame's chrome re-mint has on a route
    // captured at press time (the region re-appears with a fresh owner under
    // the same stable identity). The capture must re-key by identity + kind
    // pairing instead of being force-released, which silently dropped the
    // rest of the gesture including `onEnded`. The staleness is injected
    // directly so the straddle is exercised deterministically, independent of
    // how aggressively node reuse preserves owners for any given churn shape;
    // the fixture's own `.id` churn per change keeps the real seam in play.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("CapturedDragChurnStressRoot"),
      size: .init(width: 78, height: 8)
    ) {
      CapturedDragChurnStressFixture()
    }
    defer { harness.shutdown() }

    func staleCapturedRoute() throws {
      let captured = try #require(harness.runLoop.pointerInteraction.capturedRouteID)
      harness.runLoop.pointerInteraction.capture(
        RouteID(
          identity: captured.identity,
          kind: captured.kind,
          ownerNodeID: ViewNodeID(rawValue: .max)
        )
      )
    }

    let start = try #require(harness.point(forText: "Drag Pad"))
    var frame = try harness.sendMouse(.down(.primary), at: start)
    #expect(frame.contains("changes 1 ends 0"), "press must arm the drag; frame:\n\(frame)")

    // A stale captured owner must not stop `.dragged` dispatch.
    try staleCapturedRoute()
    frame = try harness.sendMouse(.dragged(.primary), at: Point(x: start.x + 2, y: start.y))
    #expect(
      frame.contains("changes 2 ends 0"),
      "drag must pair a stale captured route to the live region; frame:\n\(frame)"
    )

    // Focus-sync on a rendered frame must re-key — not force-release — a
    // stale captured route whose control is still present.
    try staleCapturedRoute()
    _ = try harness.render()
    frame = try harness.sendMouse(.dragged(.primary), at: Point(x: start.x + 3, y: start.y))
    #expect(
      frame.contains("changes 3 ends 0"),
      "focus-sync must keep a paired capture alive; frame:\n\(frame)"
    )

    // The release must still reach `onEnded` through a stale captured route.
    try staleCapturedRoute()
    frame = try harness.sendMouse(.up(.primary), at: Point(x: start.x + 3, y: start.y))
    #expect(
      frame.contains("changes 4 ends 1"),
      "captured release must pair to the live region; frame:\n\(frame)"
    )
  }

  @Test("hover stays continuous when its route's owner re-mints mid-hover")
  func hoverStaysContinuousWhenRouteOwnerReMintsMidHover() throws {
    // Hypothesis: a pointer that never leaves a hovered control must observe a
    // continuous hover — `.entered` once, then `.moved` — even when the stored
    // hover route's `ownerNodeID` goes stale mid-hover (the effect of a churn
    // frame re-minting the control's chrome). The stored route re-keys by
    // identity + kind pairing; an exact comparison instead fabricated an
    // exit/enter flicker on the next move. Staleness is injected directly so
    // the straddle is deterministic; the fixture's own `.id` churn on the
    // first move keeps the real seam in play.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("HoverContinuityChurnStressRoot"),
      size: .init(width: 78, height: 8)
    ) {
      HoverContinuityChurnStressFixture()
    }
    defer { harness.shutdown() }

    func staleHoveredRoute() throws {
      let hovered = try #require(harness.runLoop.hoveredPointerRouteID)
      harness.runLoop.hoveredPointerRouteID = RouteID(
        identity: hovered.identity,
        kind: hovered.kind,
        ownerNodeID: ViewNodeID(rawValue: .max)
      )
    }

    let hoverPoint = try #require(harness.point(forText: "Hover Strip"))
    _ = try harness.movePointer(to: hoverPoint)

    // A move that arrives while the stored route's owner is stale must stay a
    // `.moved`, not a fabricated exit/enter pair. (This move also churns the
    // fixture's owner.)
    try staleHoveredRoute()
    var frame = try harness.movePointer(to: Point(x: hoverPoint.x + 1, y: hoverPoint.y))
    #expect(
      frame.contains("hover generation 1 entered 1 moved 1 exited 0"),
      "hover must stay continuous across a stale owner; frame:\n\(frame)"
    )

    // Focus-sync must re-key — not drop — a stale hovered route whose control
    // is still present, so the following move stays `.moved`.
    try staleHoveredRoute()
    _ = try harness.render()
    frame = try harness.movePointer(to: Point(x: hoverPoint.x + 2, y: hoverPoint.y))
    #expect(
      frame.contains("hover generation 1 entered 1 moved 2 exited 0"),
      "focus-sync must keep a paired hover alive; frame:\n\(frame)"
    )

    // Leaving the control must still deliver `.exited` through a stale route.
    try staleHoveredRoute()
    frame = try harness.movePointer(to: Point(x: 77, y: 7))
    #expect(
      frame.contains("hover generation 1 entered 1 moved 2 exited 1"),
      "hover exit must pair to the live handler; frame:\n\(frame)"
    )
  }

  @Test("directed stress discovery case", arguments: FrameworkStressDiscoveryCase.allCases)
  func directedStressDiscoveryCase(_ discoveryCase: FrameworkStressDiscoveryCase) throws {
    try discoveryCase.run()
  }

  @Test("directed stress expansion case", arguments: FrameworkStressExpansionCase.allCases)
  func directedStressExpansionCase(_ expansionCase: FrameworkStressExpansionCase) throws {
    try expansionCase.run()
  }

  @Test("directed additional stress case", arguments: FrameworkStressAdditionalCase.allCases)
  func directedAdditionalStressCase(_ additionalCase: FrameworkStressAdditionalCase) throws {
    try additionalCase.run()
  }

  @Test("navigation destinations are pruned when their source subtree is recreated")
  func navigationDestinationsArePrunedWhenTheirSourceSubtreeIsRecreated() throws {
    // Hypothesis: replacing the source owner while a destination is active must
    // retire the destination and its Escape pop action instead of carrying stale
    // navigation state into the new owner.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("NavigationSourcePruningStressRoot"),
      size: .init(width: 58, height: 12)
    ) {
      NavigationSourcePruningStressFixture()
    }
    defer { harness.shutdown() }

    var sourceVersion = 0
    var maxLifecycleRegistrations = harness.lifecycleRegistrationCount

    for iteration in 1...12 {
      var frame = try harness.clickText("Show Detail")
      #expect(frame.contains("Detail body v\(sourceVersion)"))

      frame = try harness.clickText("Replace Navigation Source")
      sourceVersion += 1
      #expect(frame.contains("Nav owner \(sourceVersion)"))
      #expect(!frame.contains("Detail body"))

      frame = try harness.pressKey(KeyPress(.escape))
      #expect(frame.contains("Nav owner \(sourceVersion)"))
      #expect(!frame.contains("Detail body"))

      maxLifecycleRegistrations = max(
        maxLifecycleRegistrations,
        harness.lifecycleRegistrationCount
      )
      #expect(
        frame.contains("Nav epoch \(iteration + 1)"),
        "replacement loop should advance monotonically without stale navigation"
      )
    }

    #expect(
      maxLifecycleRegistrations <= 16,
      """
      Navigation source churn must not accumulate destination lifecycle \
      handlers; max=\(maxLifecycleRegistrations)
      """
    )
  }

  @Test("focus owner replacement keeps focus registries bounded")
  func focusOwnerReplacementKeepsFocusRegistriesBounded() throws {
    // Hypothesis: replacing a subtree that owns @FocusState bindings and
    // namespace default-focus registrations must not accumulate stale focus
    // entries from prior owners.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("FocusOwnerReplacementStressRoot"),
      size: .init(width: 62, height: 10)
    ) {
      FocusOwnerReplacementStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.focusBindingRegistrationCount == 2)
    #expect(harness.defaultFocusRegistrationCount == 2)
    #expect(harness.focusRegionCount == 3)

    var maxFocusBindings = harness.focusBindingRegistrationCount
    var maxDefaultFocusRegistrations = harness.defaultFocusRegistrationCount
    var maxFocusRegions = harness.focusRegionCount
    var maxActions = harness.actionRegistrationCount

    for generation in 1...24 {
      let frame = try harness.clickText("Replace Focus Owner")
      #expect(frame.contains("focus owner generation \(generation)"))
      #expect(frame.contains("Primary Focus \(generation)"))
      #expect(frame.contains("Preferred Focus \(generation)"))

      maxFocusBindings = max(maxFocusBindings, harness.focusBindingRegistrationCount)
      maxDefaultFocusRegistrations = max(
        maxDefaultFocusRegistrations,
        harness.defaultFocusRegistrationCount
      )
      maxFocusRegions = max(maxFocusRegions, harness.focusRegionCount)
      maxActions = max(maxActions, harness.actionRegistrationCount)

      #expect(harness.focusBindingRegistrationCount == 2)
      #expect(harness.defaultFocusRegistrationCount == 2)
      #expect(harness.focusRegionCount == 3)
    }

    #expect(maxFocusBindings == 2)
    #expect(maxDefaultFocusRegistrations == 2)
    #expect(maxFocusRegions == 3)
    #expect(maxActions == 3)
  }

  @Test("multiple preference observers stay paired under owner churn")
  func multiplePreferenceObserversStayPairedUnderOwnerChurn() throws {
    // Hypothesis: two preference observers on the same resolved owner should
    // keep distinct registrations and both observe every changed generation as
    // the owner is repeatedly recreated.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("PreferenceObserverChurnStressRoot"),
      size: .init(width: 66, height: 8)
    ) {
      PreferenceObserverChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.preferenceObservationRegistrationCount == 2)

    var expectedTotal = 0
    var maxPreferenceObservers = harness.preferenceObservationRegistrationCount
    var maxLifecycleRegistrations = harness.lifecycleRegistrationCount

    for generation in 1...24 {
      expectedTotal += generation

      let frame = try harness.clickText("Advance Preference Owner")
      #expect(frame.contains("preference generation \(generation)"))
      #expect(frame.contains("first \(expectedTotal) second \(expectedTotal)"))
      #expect(harness.preferenceObservationRegistrationCount == 2)

      maxPreferenceObservers = max(
        maxPreferenceObservers,
        harness.preferenceObservationRegistrationCount
      )
      maxLifecycleRegistrations = max(
        maxLifecycleRegistrations,
        harness.lifecycleRegistrationCount
      )
    }

    #expect(maxPreferenceObservers == 2)
    #expect(
      maxLifecycleRegistrations <= 2,
      """
      Preference owner churn must retire stale lifecycle handlers; \
      max=\(maxLifecycleRegistrations)
      """
    )
  }

  @Test("termination handlers stay paired and bounded under owner churn")
  func terminationHandlersStayPairedAndBoundedUnderOwnerChurn() throws {
    // Hypothesis: stacked termination handlers should stay attached to the live
    // owner only, and handler-driven state updates should schedule a renderable
    // frame even when dispatch starts outside the normal input event path.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("TerminationHandlerChurnStressRoot"),
      size: .init(width: 72, height: 8)
    ) {
      TerminationHandlerChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.terminationHandlerCount == 2)

    var expectedTotal = 0
    var maxTerminationHandlers = harness.terminationHandlerCount
    var maxLifecycleRegistrations = harness.lifecycleRegistrationCount

    for generation in 0..<24 {
      expectedTotal += generation + 1

      let result = try harness.requestTermination(.signal("SIGTERM"))
      #expect(result.disposition == .allow)
      #expect(
        result.frame.contains(
          "termination generation \(generation) first \(expectedTotal) second \(expectedTotal)"
        )
      )

      let frame = try harness.clickText("Advance Termination Owner")
      #expect(frame.contains("termination generation \(generation + 1)"))

      maxTerminationHandlers = max(maxTerminationHandlers, harness.terminationHandlerCount)
      maxLifecycleRegistrations = max(
        maxLifecycleRegistrations,
        harness.lifecycleRegistrationCount
      )

      #expect(harness.terminationHandlerCount == 2)
    }

    #expect(maxTerminationHandlers == 2)
    #expect(maxLifecycleRegistrations <= 2)
  }

  @Test("lifecycle handlers stay paired across teardown and recreation")
  func lifecycleHandlersStayPairedAcrossTeardownAndRecreation() throws {
    // Hypothesis: stacked appear/disappear handlers on a recreated owner should
    // each fire exactly once per owner generation while the live registrations
    // stay bounded to the current owner.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("LifecycleHandlerChurnStressRoot"),
      size: .init(width: 82, height: 8)
    ) {
      LifecycleHandlerChurnStressFixture()
    }
    defer { harness.shutdown() }

    var expectedAppearTotal = 1
    var expectedDisappearTotal = 0
    #expect(
      harness.frame.contains(
        "lifecycle generation 0 appear first 1 second 1 disappear first 0 second 0"
      )
    )
    #expect(harness.lifecycleRegistrationCount == 4)

    var maxLifecycleRegistrations = harness.lifecycleRegistrationCount

    for generation in 1...24 {
      expectedDisappearTotal += generation
      expectedAppearTotal += generation + 1

      let frame = try harness.clickText("Advance Lifecycle Owner")
      #expect(
        frame.contains(
          """
          lifecycle generation \(generation) appear first \(expectedAppearTotal) \
          second \(expectedAppearTotal) disappear first \(expectedDisappearTotal) \
          second \(expectedDisappearTotal)
          """
        )
      )

      maxLifecycleRegistrations = max(
        maxLifecycleRegistrations,
        harness.lifecycleRegistrationCount
      )
      #expect(harness.lifecycleRegistrationCount == 4)
    }

    #expect(maxLifecycleRegistrations == 4)
  }

  @Test("onChange handlers stay paired across value churn and owner recreation")
  func onChangeHandlersStayPairedAcrossValueChurnAndOwnerRecreation() throws {
    // Hypothesis: stacked lifecycle-change handlers should fire once per value
    // change and leave no stale live change registrations after each commit.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("ChangeHandlerChurnStressRoot"),
      size: .init(width: 86, height: 8)
    ) {
      ChangeHandlerChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.lifecycleRegistrationCount == 0)

    var expectedTotal = 0
    var maxLifecycleRegistrations = harness.lifecycleRegistrationCount

    for iteration in 1...24 {
      expectedTotal += iteration

      var frame = try harness.clickText("Bump Change Value")
      #expect(
        frame.contains(
          "change generation \(iteration - 1) value \(iteration) first \(expectedTotal) second \(expectedTotal)"
        )
      )

      frame = try harness.clickText("Recreate Change Owner")
      #expect(frame.contains("change generation \(iteration) value \(iteration)"))

      maxLifecycleRegistrations = max(
        maxLifecycleRegistrations,
        harness.lifecycleRegistrationCount
      )
      #expect(harness.lifecycleRegistrationCount == 0)
    }

    #expect(maxLifecycleRegistrations == 0)
  }

  @Test("scroll focus reveal anchors are pruned when scroll owners are recreated")
  func scrollFocusRevealAnchorsArePrunedWhenScrollOwnersAreRecreated() throws {
    // Hypothesis: focus-reveal state is interaction state for the live scroll
    // route and should not retain route identities after the owning ScrollView
    // has been torn down and recreated.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("ScrollFocusRevealPruningStressRoot"),
      size: .init(width: 54, height: 8)
    ) {
      ScrollFocusRevealPruningStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.scrollPositionRegistrationCount == 1)
    #expect(harness.scrollRevealAnchorCount == 1)

    var maxScrollRegistrations = harness.scrollPositionRegistrationCount
    var maxRevealAnchors = harness.scrollRevealAnchorCount

    for generation in 1...24 {
      let frame = try harness.clickText("Replace Scroll Owner")
      #expect(frame.contains("scroll owner generation \(generation)"))
      #expect(frame.contains("Scroll Replace \(generation)"))

      maxScrollRegistrations = max(
        maxScrollRegistrations,
        harness.scrollPositionRegistrationCount
      )
      maxRevealAnchors = max(maxRevealAnchors, harness.scrollRevealAnchorCount)

      #expect(harness.scrollPositionRegistrationCount == 1)
      #expect(harness.scrollRevealAnchorCount == 1)
    }

    #expect(maxScrollRegistrations == 1)
    // Exact, not `<= 1`: the sole live route must keep exactly one anchor. A
    // bound alone cannot separate "pruned correctly" from "never populated",
    // and would let a broken `scrollRevealAnchorCount` pass vacuously.
    #expect(maxRevealAnchors == 1)
  }

  @Test("key press handlers stay paired and bounded under focus owner churn")
  func keyPressHandlersStayPairedAndBoundedUnderFocusOwnerChurn() throws {
    // Hypothesis: multiple focused key handlers on a recreated owner should
    // stay attached to the live focus target without retaining handlers from
    // previous identities.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("KeyPressHandlerChurnStressRoot"),
      size: .init(width: 62, height: 8)
    ) {
      KeyPressHandlerChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.keyPressHandlerCount == 2)
    #expect(harness.focusRegionCount == 2)

    var expectedKTotal = 0
    var expectedLTotal = 0
    var maxKeyPressHandlers = harness.keyPressHandlerCount
    var maxFocusRegions = harness.focusRegionCount

    for generation in 0..<20 {
      _ = try harness.clickText("Key Target \(generation)")

      expectedKTotal += generation + 1
      var frame = try harness.pressKey(KeyPress(.character("k")))
      #expect(frame.contains("key totals k \(expectedKTotal) l \(expectedLTotal)"))

      expectedLTotal += generation + 1
      frame = try harness.pressKey(KeyPress(.character("l")))
      #expect(frame.contains("key totals k \(expectedKTotal) l \(expectedLTotal)"))

      frame = try harness.clickText("Replace Key Owner")
      #expect(frame.contains("key owner generation \(generation + 1)"))

      maxKeyPressHandlers = max(maxKeyPressHandlers, harness.keyPressHandlerCount)
      maxFocusRegions = max(maxFocusRegions, harness.focusRegionCount)

      #expect(harness.keyPressHandlerCount == 2)
      #expect(harness.focusRegionCount == 2)
    }

    #expect(maxKeyPressHandlers == 2)
    #expect(maxFocusRegions == 2)
  }

  @Test("text input paste handlers stay live and bounded under owner churn")
  func textInputPasteHandlersStayLiveAndBoundedUnderOwnerChurn() throws {
    // Hypothesis: a text input with a stable identity inside a recreated owner
    // should replace its paste handler instead of stacking stale handlers, and
    // paste dispatch should keep writing through the live owner binding.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("TextInputPasteHandlerChurnStressRoot"),
      size: .init(width: 70, height: 8)
    ) {
      TextInputPasteHandlerChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.pasteHandlerCount == 1)

    var maxPasteHandlers = harness.pasteHandlerCount
    var maxFocusRegions = harness.focusRegionCount

    for generation in 0..<24 {
      _ = try harness.focus(TextInputPasteHandlerChurnStressFixture.fieldIdentity)

      let payload = "paste-\(generation)"
      var frame = try harness.paste(payload)
      #expect(
        frame.contains("text input generation \(generation) value \(payload)")
      )

      frame = try harness.clickText("Rebuild Text Input")
      #expect(frame.contains("text input generation \(generation + 1) value empty"))

      maxPasteHandlers = max(maxPasteHandlers, harness.pasteHandlerCount)
      maxFocusRegions = max(maxFocusRegions, harness.focusRegionCount)

      #expect(harness.pasteHandlerCount == 1)
      #expect(harness.focusRegionCount == 2)
    }

    #expect(maxPasteHandlers == 1)
    #expect(maxFocusRegions == 2)
  }

  @Test("focused value descendant identities stay bounded under child identity churn")
  func focusedValueDescendantIdentitiesStayBoundedUnderChildIdentityChurn() throws {
    // Hypothesis: a stable focused-value publisher wrapping a recreated child
    // should replace its descendant identity set with the current subtree,
    // rather than retaining descendant identities from prior child owners.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("FocusedValueDescendantChurnStressRoot"),
      size: .init(width: 70, height: 8)
    ) {
      FocusedValueDescendantChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.focusedValueRegistrationCount == 1)
    let initialDescendantIdentityCount = harness.focusedValueDescendantIdentityCount

    var maxFocusedValueRegistrations = harness.focusedValueRegistrationCount
    var maxDescendantIdentityCount = harness.focusedValueDescendantIdentityCount

    for generation in 1...24 {
      let frame = try harness.clickText("Advance Focused Descendant")
      #expect(frame.contains("focused value generation \(generation)"))
      #expect(frame.contains("Focused Descendant \(generation)"))

      maxFocusedValueRegistrations = max(
        maxFocusedValueRegistrations,
        harness.focusedValueRegistrationCount
      )
      maxDescendantIdentityCount = max(
        maxDescendantIdentityCount,
        harness.focusedValueDescendantIdentityCount
      )

      #expect(harness.focusedValueRegistrationCount == 1)
      if harness.focusedValueDescendantIdentityCount > initialDescendantIdentityCount {
        #expect(harness.focusedValueDescendantIdentityCount == initialDescendantIdentityCount)
        return
      }
    }

    #expect(maxFocusedValueRegistrations == 1)
    #expect(maxDescendantIdentityCount == initialDescendantIdentityCount)
  }

  @Test("focused binding dispatch targets the live owner under identity churn")
  func focusedBindingDispatchTargetsTheLiveOwnerUnderIdentityChurn() throws {
    // Hypothesis: a @FocusedBinding reader above a recreated focused-value
    // publisher should retarget to the currently focused live owner, not retain
    // a binding into a prior owner whose identity has been torn down.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("FocusedBindingChurnStressRoot"),
      size: .init(width: 82, height: 10)
    ) {
      FocusedBindingChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.focusedValueRegistrationCount == 2)

    var expectedFocusedValue = 0
    var maxFocusedValueRegistrations = harness.focusedValueRegistrationCount
    var maxFocusRegions = harness.focusRegionCount

    for generation in 0..<24 {
      _ = try harness.clickText("Focused Binding First \(generation)")
      expectedFocusedValue += generation + 1

      var frame = try harness.pressKey(KeyPress(.character("i"), modifiers: .ctrl))
      #expect(
        frame.contains(
          "focused binding generation \(generation) value \(expectedFocusedValue)"
        )
      )

      frame = try harness.clickText("Rebuild Focused Binding Owner")
      #expect(frame.contains("focused binding generation \(generation + 1)"))
      #expect(frame.contains("Focused Binding First \(generation + 1)"))
      #expect(frame.contains("Focused Binding Second \(generation + 1)"))

      maxFocusedValueRegistrations = max(
        maxFocusedValueRegistrations,
        harness.focusedValueRegistrationCount
      )
      maxFocusRegions = max(maxFocusRegions, harness.focusRegionCount)

      #expect(harness.focusedValueRegistrationCount == 2)
      #expect(harness.focusRegionCount == 3)
    }

    #expect(maxFocusedValueRegistrations == 2)
    #expect(maxFocusRegions == 3)
  }

  @Test("key commands stay scoped and bounded under inner panel identity churn")
  func keyCommandsStayScopedAndBoundedUnderInnerPanelIdentityChurn() throws {
    // Hypothesis: action-scope command registrations should remove stale inner
    // panel scopes while preserving shallowest-wins dispatch through the live
    // focus path.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("KeyCommandScopeChurnStressRoot"),
      size: .init(width: 72, height: 10)
    ) {
      KeyCommandScopeChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.keyCommandRegistrationCount == 2)

    var expectedOuterTotal = 0
    var maxKeyCommands = harness.keyCommandRegistrationCount
    var maxFocusRegions = harness.focusRegionCount

    for generation in 0..<24 {
      _ = try harness.clickText("Command Focus \(generation)")
      expectedOuterTotal += generation + 1

      var frame = try harness.pressKey(KeyPress(.character("s"), modifiers: .ctrl))
      #expect(
        frame.contains("command generation \(generation) outer \(expectedOuterTotal) inner 0"))

      frame = try harness.clickText("Rebuild Command Scope")
      #expect(frame.contains("command generation \(generation + 1)"))

      maxKeyCommands = max(maxKeyCommands, harness.keyCommandRegistrationCount)
      maxFocusRegions = max(maxFocusRegions, harness.focusRegionCount)

      #expect(harness.keyCommandRegistrationCount == 2)
      #expect(harness.focusRegionCount == 2)
    }

    #expect(maxKeyCommands == 2)
    #expect(maxFocusRegions == 2)
  }

  @Test("drop destinations stay scoped and bounded under inner panel identity churn")
  func dropDestinationsStayScopedAndBoundedUnderInnerPanelIdentityChurn() throws {
    // Hypothesis: action-scope drop destinations should prune stale inner panel
    // scopes while leafmost-first dispatch continues to favor the focused live
    // inner scope.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("DropDestinationScopeChurnStressRoot"),
      size: .init(width: 72, height: 10)
    ) {
      DropDestinationScopeChurnStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.dropDestinationRegistrationCount == 2)

    var expectedInnerTotal = 0
    var maxDropDestinations = harness.dropDestinationRegistrationCount
    var maxFocusRegions = harness.focusRegionCount

    for generation in 0..<24 {
      _ = try harness.clickText("Drop Focus \(generation)")
      expectedInnerTotal += generation + 1

      var frame = try harness.drop(paths: [DroppedPath("/tmp/drop-\(generation)")])
      #expect(
        frame.contains("drop generation \(generation) outer 0 inner \(expectedInnerTotal)"))

      frame = try harness.clickText("Rebuild Drop Scope")
      #expect(frame.contains("drop generation \(generation + 1)"))

      maxDropDestinations = max(maxDropDestinations, harness.dropDestinationRegistrationCount)
      maxFocusRegions = max(maxFocusRegions, harness.focusRegionCount)

      #expect(harness.dropDestinationRegistrationCount == 2)
      #expect(harness.focusRegionCount == 2)
    }

    #expect(maxDropDestinations == 2)
    #expect(maxFocusRegions == 2)
  }

  @Test("multiple task modifiers stay paired and bounded under identity churn")
  func multipleTaskModifiersStayPairedAndBoundedUnderIdentityChurn() throws {
    // Hypothesis: repeated identity and descriptor churn on a node with two
    // tasks must preserve both authored task descriptors while cancelling old
    // generations promptly.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("MultipleTaskModifierStressRoot"),
      size: .init(width: 54, height: 8)
    ) {
      MultipleTaskModifierStressFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.activeTaskCount == 2)
    #expect(harness.activeTaskDescriptorCount == 2)

    var maxActiveTasks = harness.activeTaskCount
    var maxTaskDescriptors = harness.activeTaskDescriptorCount

    for generation in 1...36 {
      let frame = try harness.clickText("Cycle Multi Tasks")
      maxActiveTasks = max(maxActiveTasks, harness.activeTaskCount)
      maxTaskDescriptors = max(maxTaskDescriptors, harness.activeTaskDescriptorCount)

      #expect(frame.contains("multi-task generation \(generation)"))
      #expect(harness.activeTaskCount == 2)
      #expect(harness.activeTaskDescriptorCount == 2)
    }

    #expect(maxActiveTasks == 2)
    #expect(maxTaskDescriptors == 2)

    harness.shutdown()
    #expect(harness.activeTaskCount == 0)
  }

  @Test("List-route flips leave no teardown-coherence leak (F91, pinned at zero)")
  func listRouteFlipLeakCensusStaysAtBaseline() throws {
    // The teardown-coherence LEAK direction (stored nodes unreachable from
    // the committed root) for the List/lazy content strand under a flipped
    // conditional branch (`…/false/content/ListItems/ListContent[0]`). The
    // strand was ROOT-FIXED by anchoring `List`/`Table` row mints and lazy
    // indexed-source element mints in the hosted-detached ledger — this test
    // began life as a characterization ratchet of the pre-fix leak and now
    // pins the class at zero, exactly as its original ratchet demanded. The
    // census is instance-scoped (process-global probe counters race parallel
    // suites).
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("ListRouteLeakRoot"),
      size: .init(width: 72, height: 20)
    ) {
      ListRouteLeakCensusFixture()
    }
    defer { harness.shutdown() }

    for cycle in 1...3 {
      var frame = try harness.clickText("Open")
      #expect(frame.contains("detail"))
      frame = try harness.clickText("Back")
      #expect(frame.contains("Open"))
      let violation = harness.runLoop.renderer.viewGraph.debugTeardownCoherenceViolation()
      #expect(
        violation == nil,
        """
        the List-route flip stranded stored node(s) again on cycle \(cycle) \
        (\(violation?.detail ?? "")) — the anchored-mint fix regressed
        """
      )
    }
  }
}

private struct ListRouteLeakCensusFixture: View {
  @State private var showingDetail = false
  @State private var selection: Int?

  var body: some View {
    if showingDetail {
      Panel(id: "detail") {
        VStack(alignment: .leading, spacing: 0) {
          Text("detail")
          Button("Back") { showingDetail = false }
        }
      }
    } else {
      Panel(id: "list") {
        List(selection: $selection, onActivate: { _ in showingDetail = true }) {
          Text("Open").tag(0)
        }
      }
    }
  }
}

private struct PortalButtonOrphanFixture: View {
  @State private var rootCount = 0
  @State private var sheetPresented = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Root count \(rootCount)")
      Button("Increment Root") { rootCount += 1 }
      Button("Open Sheet") { sheetPresented = true }
    }
    .sheet("Orphan Probe Sheet", isPresented: $sheetPresented) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Sheet body \(rootCount)")
        Button("Close Sheet") { sheetPresented = false }
      }
    }
    .frame(width: 72, height: 20, alignment: .topLeading)
  }
}

private enum PickerChurnPriority: String, CaseIterable, Hashable {
  case low
  case normal
  case high
}

private struct PickerTabChurnFixture: View {
  @State private var selectedTab = "picker"
  @State private var priority: PickerChurnPriority = .normal

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Next Tab") {
        selectedTab = selectedTab == "picker" ? "other" : "picker"
      }

      TabView(selection: $selectedTab) {
        Tab("Picker", value: "picker") {
          VStack(alignment: .leading, spacing: 0) {
            Text("Picker body")
            Picker("Priority", selection: $priority) {
              ForEach(PickerChurnPriority.allCases, id: \.self) { priority in
                Text(priority.rawValue).tag(priority)
              }
            }
            .pickerStyle(SegmentedPickerStyle())
          }
        }

        Tab("Other", value: "other") {
          Text("Other body")
        }
      }
      .tabViewStyle(.literalTabs)
    }
    .frame(width: 72, height: 20, alignment: .topLeading)
  }
}

private struct MixedDeferredStressFixture: View {
  @State private var rootCount = 0
  @State private var selectedTab = "geometry"
  @State private var destinationPresented = false
  @State private var sheetPresented = false
  @State private var confirmationPresented = false
  @State private var popoverPresented = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Root count \(rootCount)")
      HStack(spacing: 1) {
        Button("Increment Root") { rootCount += 1 }
        Button("Next Tab") { selectedTab = nextTab(after: selectedTab) }
      }

      TabView(selection: $selectedTab) {
        Tab("Geometry", value: "geometry") {
          geometryTab
        }

        Tab("Navigation", value: "navigation") {
          navigationTab
        }

        Tab("Presentation", value: "presentation") {
          presentationTab
        }
      }
      .tabViewStyle(.literalTabs)
    }
    .frame(width: 72, height: 20, alignment: .topLeading)
  }

  private var geometryTab: some View {
    VStack(alignment: .leading, spacing: 0) {
      GeometryReader { proxy in
        VStack(alignment: .leading, spacing: 0) {
          Text("Geometry tab \(proxy.size.width)x\(proxy.size.height)")
            .onAppear {}
            .onDisappear {}
          Text("Geometry body")
        }
      }
      .frame(height: 2)

      ForEach(0..<6) { index in
        Text("Geometry row \(index)")
      }
      Button("Open Sheet") { sheetPresented = true }
    }
    .sheet("Stress Sheet", isPresented: $sheetPresented) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Sheet body")
        Button("Close Sheet") { sheetPresented = false }
      }
      .onAppear {}
      .onDisappear {}
    }
  }

  private var navigationTab: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 0) {
        Text("Nav root")
          .onAppear {}
          .onDisappear {}
        Button("Push Detail") { destinationPresented = true }
      }
      .navigationDestination(isPresented: $destinationPresented) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Destination body")
          Button("Pop Detail") { destinationPresented = false }
        }
        .onAppear {}
        .onDisappear {}
      }
    }
  }

  private var presentationTab: some View {
    let base = VStack(alignment: .leading, spacing: 0) {
      Text("Presentation root")
        .onAppear {}
        .onDisappear {}
      Button("Open Confirm") { confirmationPresented = true }
      Button("Open Popover") { popoverPresented = true }
    }

    return
      base
      .confirmationDialog(
        "Stress Confirm",
        isPresented: $confirmationPresented,
        actions: {
          Button("Close Confirm") { confirmationPresented = false }
        },
        message: {
          Text("Confirm body")
        }
      )
      .popover(isPresented: $popoverPresented, arrowEdge: .trailing) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Popover body")
          Button("Close Popover") { popoverPresented = false }
        }
        .onAppear {}
        .onDisappear {}
      }
  }

  private func nextTab(after current: String) -> String {
    switch current {
    case "geometry": "navigation"
    case "navigation": "presentation"
    default: "geometry"
    }
  }
}

private struct TaskCancellationStressFixture: View {
  @State private var selectedTab = "left"
  @State private var generation = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Cycle Task") {
        generation += 1
        selectedTab = selectedTab == "left" ? "right" : "left"
      }
      Text("selection \(selectedTab) generation \(generation)")

      TabView(selection: $selectedTab) {
        Tab("Left", value: "left") {
          TaskCancellationStressPane(label: "left", generation: generation)
            .id("left-\(generation % 5)")
        }

        Tab("Right", value: "right") {
          TaskCancellationStressPane(label: "right", generation: generation)
            .id("right-\(generation % 5)")
        }
      }
      .tabViewStyle(.literalTabs)
    }
    .frame(width: 48, height: 12, alignment: .topLeading)
  }
}

private struct TaskCancellationStressPane: View {
  let label: String
  let generation: Int

  var body: some View {
    GeometryReader { proxy in
      Text("task \(label) generation \(generation) size \(proxy.size.width)x\(proxy.size.height)")
        .task(
          id: TaskCancellationStressID(
            label: label,
            generation: generation,
            width: proxy.size.width,
            height: proxy.size.height
          )
        ) {
          await suspendUntilCancelled()
        }
    }
  }
}

private struct TaskCancellationStressID: Equatable, Sendable {
  var label: String
  var generation: Int
  var width: Int
  var height: Int
}

private struct LazyTabStateStressFixture: View {
  @State private var selectedTab = "alpha"
  @State private var alphaTotal = 0
  @State private var betaTotal = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Next Counter Tab") {
        selectedTab = selectedTab == "alpha" ? "beta" : "alpha"
      }
      Text("counter selection \(selectedTab)")
      Text("Totals alpha \(alphaTotal) beta \(betaTotal)")

      TabView(selection: $selectedTab) {
        Tab("Alpha", value: "alpha") {
          LazyTabCounterPane(label: "Alpha") {
            alphaTotal += 1
          }
        }

        Tab("Beta", value: "beta") {
          LazyTabCounterPane(label: "Beta") {
            betaTotal += 1
          }
        }
      }
      .tabViewStyle(.literalTabs)
    }
    .frame(width: 52, height: 12, alignment: .topLeading)
  }
}

private struct LazyTabCounterPane: View {
  let label: String
  let increment: @MainActor () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("\(label) action view")
      Button("Increment \(label)") { increment() }
    }
    .onAppear {}
    .onDisappear {}
  }
}

private enum DeferredSourcePruningSurface {
  case sheet
  case alert
  case popover

  init(iteration: Int) {
    switch iteration % 3 {
    case 1: self = .sheet
    case 2: self = .alert
    default: self = .popover
    }
  }

  var openLabel: String {
    switch self {
    case .sheet: "Open Sheet Source"
    case .alert: "Open Alert Source"
    case .popover: "Open Popover Source"
    }
  }

  var bodyText: String {
    switch self {
    case .sheet: "Sheet body"
    case .alert: "Alert body"
    case .popover: "Popover body"
    }
  }
}

private struct DeferredSourcePruningStressFixture: View {
  @State private var sourceVersion = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Source root version \(sourceVersion)")
      DeferredSourcePruningOwner(version: sourceVersion) {
        sourceVersion += 1
      }
      .id("source-\(sourceVersion)")
    }
    .frame(width: 64, height: 16, alignment: .topLeading)
  }
}

private struct DeferredSourcePruningOwner: View {
  let version: Int
  let replaceSource: @MainActor () -> Void

  @State private var sheetPresented = false
  @State private var alertPresented = false
  @State private var popoverPresented = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Owner version \(version)")
        .onAppear {}
        .onDisappear {}
      Button("Open Sheet Source") { sheetPresented = true }
      Button("Open Alert Source") { alertPresented = true }
      Button("Open Popover Source") { popoverPresented = true }
    }
    .sheet("Source Sheet", isPresented: $sheetPresented) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Sheet body v\(version)")
        Button("Replace Source") { replaceSource() }
      }
      .onAppear {}
      .onDisappear {}
    }
    .alert(
      "Source Alert",
      isPresented: $alertPresented,
      actions: {
        Button("Replace Source") { replaceSource() }
      },
      message: {
        Text("Alert body v\(version)")
      }
    )
    .popover(isPresented: $popoverPresented, arrowEdge: .trailing) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Popover body v\(version)")
        Button("Replace Source") { replaceSource() }
      }
      .onAppear {}
      .onDisappear {}
    }
  }
}

private struct ModalFocusRestorationStackStressFixture: View {
  @State private var generation = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("modal owner generation \(generation)")
      ModalFocusRestorationStackOwner(generation: generation) {
        generation += 1
      }
      .id("modal-focus-owner-\(generation)")
    }
    .frame(width: 66, height: 12, alignment: .topLeading)
  }
}

private struct ModalFocusRestorationStackOwner: View {
  let generation: Int
  let replaceOwner: @MainActor () -> Void

  @State private var isPresented = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Base Focus \(generation)") {}
      Button("Open Modal Owner") { isPresented = true }
    }
    .sheet("Modal Focus Sheet", isPresented: $isPresented) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Modal body \(generation)")
        Button("Modal Focus \(generation)") {}
        Button("Replace Modal Owner") { replaceOwner() }
      }
      .onAppear {}
      .onDisappear {}
    }
  }
}

private struct CollectionIdentityChurnStressFixture: View {
  static let rowCount = 6

  static func firstRowID(for epoch: Int) -> Int {
    epoch * 100 + 1
  }

  @State private var epoch = 0
  @State private var total = 0

  private var rowIDs: [Int] {
    (0..<Self.rowCount).map { Self.firstRowID(for: epoch) + $0 }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Rebuild Rows") { epoch += 1 }
      Text("epoch \(epoch) total \(total)")

      ForEach(rowIDs, id: \.self) { id in
        CollectionIdentityChurnRow(id: id) {
          total += id
        }
      }
    }
    .frame(width: 48, height: 14, alignment: .topLeading)
  }
}

private struct CollectionIdentityChurnRow: View {
  let id: Int
  let increment: @MainActor () -> Void

  var body: some View {
    Button("Row \(id)") { increment() }
      .onAppear {}
      .onDisappear {}
      .task(id: CollectionIdentityChurnTaskID(rowID: id)) {
        await suspendUntilCancelled()
      }
  }
}

private struct CollectionIdentityChurnTaskID: Equatable, Sendable {
  var rowID: Int
}

private struct GestureBranchReplacementStressFixture: View {
  @State private var version = 0
  @State private var total = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Swap Gesture Branch") { version += 1 }
      Text("gesture version \(version) total \(total)")

      if version.isMultiple(of: 2) {
        GestureBranchReplacementPad(label: "A", version: version) { value in
          total += Int(value.translation.dx.rounded())
        }
        .id("gesture-pad-\(version)")
      } else {
        GestureBranchReplacementPad(label: "B", version: version) { value in
          total += Int(value.translation.dx.rounded())
        }
        .id("gesture-pad-\(version)")
      }
    }
    .frame(width: 52, height: 10, alignment: .topLeading)
  }
}

private struct GestureBranchReplacementPad: View {
  let label: String
  let version: Int
  let onEnded: @MainActor (DragGesture.Value) -> Void

  @GestureState private var dragOffset = Vector(dx: 0, dy: 0)

  var body: some View {
    Text("Drag Pad \(label) \(version) offset \(Int(dragOffset.dx.rounded()))")
      .frame(width: 32, height: 1, alignment: .leading)
      .gesture(
        DragGesture()
          .updating($dragOffset) { value, state, _ in
            state = value.translation
          }
          .onEnded { value in
            onEnded(value)
          }
      )
      .onAppear {}
      .onDisappear {}
  }
}

private struct PointerHoverHandlerChurnStressFixture: View {
  @State private var generation = 0
  @State private var enteredTotal = 0
  @State private var movedTotal = 0
  @State private var exitedTotal = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Rebuild Hover Owner") { generation += 1 }
      Text(
        """
        hover generation \(generation) entered \(enteredTotal) moved \(movedTotal) \
        exited \(exitedTotal)
        """
      )
      PointerHoverHandlerChurnOwner(
        generation: generation,
        onEntered: { enteredTotal += $0 + 1 },
        onMoved: { movedTotal += $0 + 1 },
        onExited: { exitedTotal += $0 + 1 }
      )
      .id(testIdentity("PointerHoverHandlerChurn", "owner", "\(generation)"))
    }
    .frame(width: 78, height: 8, alignment: .topLeading)
  }
}

private struct PointerHoverHandlerChurnOwner: View {
  let generation: Int
  let onEntered: @MainActor (Int) -> Void
  let onMoved: @MainActor (Int) -> Void
  let onExited: @MainActor (Int) -> Void

  var body: some View {
    Text("Hover Pad \(generation)")
      .id(testIdentity("PointerHoverHandlerChurn", "pad", "\(generation)"))
      .frame(width: 24, height: 1, alignment: .leading)
      .onPointerHover { phase in
        switch phase {
        case .entered:
          onEntered(generation)
        case .moved:
          onMoved(generation)
        case .exited:
          onExited(generation)
        }
      }
      .onAppear {}
      .onDisappear {}
  }
}

private struct CapturedDragChurnStressFixture: View {
  @State private var generation = 0
  @State private var changes = 0
  @State private var ends = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("drag generation \(generation) changes \(changes) ends \(ends)")
      CapturedDragChurnOwner(
        onChanged: {
          changes += 1
          // Every drag change re-mints the owner, so the NEXT gesture event
          // must pair across a re-mint to keep dispatching.
          generation += 1
        },
        onEnded: { ends += 1 }
      )
      .id(testIdentity("CapturedDragChurn", "owner", "\(generation)"))
    }
    .frame(width: 78, height: 8, alignment: .topLeading)
  }
}

private struct CapturedDragChurnOwner: View {
  let onChanged: @MainActor () -> Void
  let onEnded: @MainActor () -> Void

  var body: some View {
    // The AnyView capture seam takes the owner's churned `.id`, so the pad
    // below keeps its stable explicit identity while the seam's re-rooting
    // re-mints its node each generation.
    AnyView(
      Text("Drag Pad")
        .frame(width: 24, height: 1, alignment: .leading)
        .gesture(
          DragGesture()
            .onChanged { _ in onChanged() }
            .onEnded { _ in onEnded() }
        )
        .id(testIdentity("CapturedDragChurn", "pad"))
    )
  }
}

private struct HoverContinuityChurnStressFixture: View {
  @State private var generation = 0
  @State private var enteredTotal = 0
  @State private var movedTotal = 0
  @State private var exitedTotal = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(
        """
        hover generation \(generation) entered \(enteredTotal) moved \(movedTotal) \
        exited \(exitedTotal)
        """
      )
      HoverContinuityChurnOwner(
        onEntered: { enteredTotal += 1 },
        onMoved: {
          movedTotal += 1
          // The first move re-mints the owner mid-hover; continuity means the
          // next move is still `.moved`, not a fabricated exit/enter pair.
          if movedTotal == 1 {
            generation += 1
          }
        },
        onExited: { exitedTotal += 1 }
      )
      .id(testIdentity("HoverContinuityChurn", "owner", "\(generation)"))
    }
    .frame(width: 78, height: 8, alignment: .topLeading)
  }
}

private struct HoverContinuityChurnOwner: View {
  let onEntered: @MainActor () -> Void
  let onMoved: @MainActor () -> Void
  let onExited: @MainActor () -> Void

  var body: some View {
    // The AnyView capture seam takes the owner's churned `.id`, so the strip
    // below keeps its stable explicit identity while the seam's re-rooting
    // re-mints its node each generation.
    AnyView(
      Text("Hover Strip")
        .frame(width: 24, height: 1, alignment: .leading)
        .id(testIdentity("HoverContinuityChurn", "strip"))
        .onPointerHover { phase in
          switch phase {
          case .entered:
            onEntered()
          case .moved:
            onMoved()
          case .exited:
            onExited()
          }
        }
    )
  }
}

enum FrameworkStressDiscoveryCase: String, CaseIterable, CustomStringConvertible,
  Sendable
{
  case stableButtonActionRebinds
  case disabledButtonSkipsActionRegistration
  case stableToggleActionRebinds
  case disabledToggleSkipsActionRegistration
  case stableDisclosureActionRebinds
  case disabledDisclosureSkipsActionRegistration
  case textFieldKeyHandlerRebinds
  case disabledTextFieldSkipsInputHandlers
  case secureFieldPasteHandlerRebinds
  case textEditorPasteHandlerRebinds
  case stepperKeyHandlerRebinds
  case disabledStepperSkipsInputHandlers
  case sliderKeyHandlerRebinds
  case pickerKeyHandlerRebinds
  case scrollViewHandlersStayBounded
  case disabledScrollViewSkipsPointerHandlers
  case tapGestureRecognizerRebinds
  case dragGestureRecognizerRebinds
  case keyCommandScopeRebinds
  case dropDestinationScopeRebinds

  var description: String { rawValue }

  @MainActor
  func run() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("FrameworkStressDiscovery", rawValue, "root"),
      size: .init(width: 90, height: 12)
    ) {
      FrameworkStressDiscoveryFixture(discoveryCase: self)
    }
    defer { harness.shutdown() }

    var expectedTotal = 0
    var maxActions = harness.actionRegistrationCount
    var maxKeyPressHandlers = harness.keyPressHandlerCount
    var maxPasteHandlers = harness.pasteHandlerCount
    var maxPointerHandlers = harness.pointerHandlerCount
    var maxGestureRecognizers = harness.gestureRecognizerCount
    var maxKeyCommands = harness.keyCommandRegistrationCount
    var maxDropDestinations = harness.dropDestinationRegistrationCount

    for generation in 0..<iterationCount {
      let frame = try exercise(harness: harness, generation: generation)
      expectedTotal = expectedTotalAfterExercise(
        generation: generation,
        previous: expectedTotal
      )
      assertExpectedFrame(
        frame,
        generation: generation,
        expectedTotal: expectedTotal
      )
      assertExpectedRegistrations(harness)

      maxActions = max(maxActions, harness.actionRegistrationCount)
      maxKeyPressHandlers = max(maxKeyPressHandlers, harness.keyPressHandlerCount)
      maxPasteHandlers = max(maxPasteHandlers, harness.pasteHandlerCount)
      maxPointerHandlers = max(maxPointerHandlers, harness.pointerHandlerCount)
      maxGestureRecognizers = max(maxGestureRecognizers, harness.gestureRecognizerCount)
      maxKeyCommands = max(maxKeyCommands, harness.keyCommandRegistrationCount)
      maxDropDestinations = max(
        maxDropDestinations,
        harness.dropDestinationRegistrationCount
      )

      let rebuilt = try harness.clickText("Rebuild Discovery")
      #expect(rebuilt.contains("case \(rawValue) generation \(generation + 1)"))
      if self == .stableButtonActionRebinds {
        #expect(rebuilt.contains("Probe Button \(generation + 1)"))
      }
    }

    assertMaxRegistrations(
      actions: maxActions,
      keyPressHandlers: maxKeyPressHandlers,
      pasteHandlers: maxPasteHandlers,
      pointerHandlers: maxPointerHandlers,
      gestureRecognizers: maxGestureRecognizers,
      keyCommands: maxKeyCommands,
      dropDestinations: maxDropDestinations
    )
  }

  @MainActor
  private func exercise(
    harness: StressRuntimeHarness<FrameworkStressDiscoveryFixture>,
    generation: Int
  ) throws -> String {
    switch self {
    case .stableButtonActionRebinds:
      return try harness.clickText("Probe Button \(generation)")

    case .disabledButtonSkipsActionRegistration:
      return harness.frame

    case .stableToggleActionRebinds:
      return try harness.clickText("Probe Toggle \(generation)")

    case .disabledToggleSkipsActionRegistration:
      return harness.frame

    case .stableDisclosureActionRebinds:
      return try harness.clickText("Probe Disclosure \(generation)")

    case .disabledDisclosureSkipsActionRegistration:
      return harness.frame

    case .textFieldKeyHandlerRebinds:
      _ = try harness.focus(FrameworkStressDiscoveryFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.character("x")))

    case .disabledTextFieldSkipsInputHandlers:
      return harness.frame

    case .secureFieldPasteHandlerRebinds:
      _ = try harness.focus(FrameworkStressDiscoveryFixture.controlIdentity)
      return try harness.paste("secret-\(generation)")

    case .textEditorPasteHandlerRebinds:
      _ = try harness.focus(FrameworkStressDiscoveryFixture.controlIdentity)
      return try harness.paste("line-\(generation)\nnext")

    case .stepperKeyHandlerRebinds:
      _ = try harness.focus(FrameworkStressDiscoveryFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.arrowRight))

    case .disabledStepperSkipsInputHandlers:
      return harness.frame

    case .sliderKeyHandlerRebinds:
      _ = try harness.focus(FrameworkStressDiscoveryFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.arrowRight))

    case .pickerKeyHandlerRebinds:
      _ = try harness.focus(FrameworkStressDiscoveryFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.arrowDown))

    case .scrollViewHandlersStayBounded:
      // Replacing the owner's `.id` resets the descendant scroll lifetime and
      // offset even though the scroll view has a stable local ID. Anchor on the
      // generation prefix so the probe remains independent of row geometry.
      let point = try #require(harness.point(forText: "Scroll Row \(generation)."))
      return try harness.scrollPointer(at: point, deltaY: 1)

    case .disabledScrollViewSkipsPointerHandlers:
      return harness.frame

    case .tapGestureRecognizerRebinds:
      return try harness.clickText("Tap Gesture \(generation)")

    case .dragGestureRecognizerRebinds:
      let start = try #require(harness.point(forText: "Drag Gesture \(generation)"))
      return try harness.drag(from: start, to: Point(x: start.x + 4, y: start.y))

    case .keyCommandScopeRebinds:
      _ = try harness.focus(FrameworkStressDiscoveryFixture.focusIdentity)
      return try harness.pressKey(KeyPress(.character("s"), modifiers: .ctrl))

    case .dropDestinationScopeRebinds:
      _ = try harness.focus(FrameworkStressDiscoveryFixture.focusIdentity)
      return try harness.drop(paths: [DroppedPath("/tmp/discovery-\(generation)")])
    }
  }

  private func expectedTotalAfterExercise(
    generation: Int,
    previous: Int
  ) -> Int {
    switch self {
    case .stableButtonActionRebinds,
      .tapGestureRecognizerRebinds,
      .dragGestureRecognizerRebinds,
      .keyCommandScopeRebinds,
      .dropDestinationScopeRebinds:
      previous + generation + 1
    default:
      previous
    }
  }

  private var iterationCount: Int {
    switch self {
    case .stableButtonActionRebinds:
      1
    default:
      8
    }
  }

  private func assertExpectedFrame(
    _ frame: String,
    generation: Int,
    expectedTotal: Int
  ) {
    #expect(frame.contains("case \(rawValue) generation \(generation)"))

    switch self {
    case .stableButtonActionRebinds,
      .tapGestureRecognizerRebinds,
      .dragGestureRecognizerRebinds,
      .keyCommandScopeRebinds,
      .dropDestinationScopeRebinds:
      #expect(frame.contains("total \(expectedTotal)"))

    case .disabledButtonSkipsActionRegistration,
      .disabledToggleSkipsActionRegistration,
      .disabledDisclosureSkipsActionRegistration,
      .disabledTextFieldSkipsInputHandlers,
      .disabledStepperSkipsInputHandlers,
      .disabledScrollViewSkipsPointerHandlers:
      #expect(frame.contains("total 0"))

    case .stableToggleActionRebinds:
      #expect(frame.contains("flag true"))

    case .stableDisclosureActionRebinds:
      #expect(frame.contains("flag true"))
      #expect(frame.contains("Disclosure body \(generation)"))

    case .textFieldKeyHandlerRebinds:
      #expect(frame.contains("text x"))

    case .secureFieldPasteHandlerRebinds:
      #expect(frame.contains("text secret-\(generation)"))
      #expect(!frame.contains("secret-\(generation)  "))

    case .textEditorPasteHandlerRebinds:
      #expect(frame.contains("text line-\(generation)|next"))

    case .stepperKeyHandlerRebinds,
      .sliderKeyHandlerRebinds:
      #expect(frame.contains("int 1"))

    case .pickerKeyHandlerRebinds:
      #expect(frame.contains("selection b"))

    case .scrollViewHandlersStayBounded:
      #expect(frame.contains("Scroll Row \(generation)."))
    }
  }

  @MainActor
  private func assertExpectedRegistrations(
    _ harness: StressRuntimeHarness<FrameworkStressDiscoveryFixture>
  ) {
    switch self {
    case .disabledButtonSkipsActionRegistration,
      .disabledToggleSkipsActionRegistration,
      .disabledDisclosureSkipsActionRegistration:
      #expect(harness.actionRegistrationCount == 1)

    case .disabledTextFieldSkipsInputHandlers:
      #expect(harness.keyPressHandlerCount == 0)
      #expect(harness.keyPressHandlerCount == 0)
      #expect(harness.pasteHandlerCount == 0)

    case .disabledStepperSkipsInputHandlers:
      #expect(harness.keyPressHandlerCount == 0)
      #expect(harness.pointerHandlerCount == 0)

    case .disabledScrollViewSkipsPointerHandlers:
      #expect(harness.keyPressHandlerCount == 0)
      #expect(harness.pointerHandlerCount == 0)

    default:
      break
    }
  }

  private func assertMaxRegistrations(
    actions: Int,
    keyPressHandlers: Int,
    pasteHandlers: Int,
    pointerHandlers: Int,
    gestureRecognizers: Int,
    keyCommands: Int,
    dropDestinations: Int
  ) {
    switch self {
    case .stableButtonActionRebinds,
      .stableToggleActionRebinds,
      .stableDisclosureActionRebinds:
      #expect(actions <= 2)

    case .disabledButtonSkipsActionRegistration,
      .disabledToggleSkipsActionRegistration,
      .disabledDisclosureSkipsActionRegistration:
      #expect(actions == 1)

    case .textFieldKeyHandlerRebinds,
      .secureFieldPasteHandlerRebinds,
      .textEditorPasteHandlerRebinds:
      #expect(keyPressHandlers <= (self == .textEditorPasteHandlerRebinds ? 4 : 1))
      #expect(pasteHandlers <= 1)

    case .disabledTextFieldSkipsInputHandlers:
      #expect(keyPressHandlers == 0)
      #expect(pasteHandlers == 0)

    case .stepperKeyHandlerRebinds,
      .sliderKeyHandlerRebinds,
      .pickerKeyHandlerRebinds:
      #expect(keyPressHandlers <= 1)
      #expect(pointerHandlers <= 5)

    case .disabledStepperSkipsInputHandlers:
      #expect(keyPressHandlers == 0)
      #expect(pointerHandlers == 0)

    case .scrollViewHandlersStayBounded:
      #expect(keyPressHandlers <= 3)
      #expect(pointerHandlers <= 3)

    case .disabledScrollViewSkipsPointerHandlers:
      #expect(keyPressHandlers == 0)
      #expect(pointerHandlers == 0)

    case .tapGestureRecognizerRebinds,
      .dragGestureRecognizerRebinds:
      #expect(gestureRecognizers <= 1)
      #expect(pointerHandlers <= 1)

    case .keyCommandScopeRebinds:
      #expect(keyCommands <= 1)

    case .dropDestinationScopeRebinds:
      #expect(dropDestinations <= 1)
    }
  }
}

private struct FrameworkStressDiscoveryFixture: View {
  static let controlIdentity = testIdentity("FrameworkStressDiscovery", "control")
  static let focusIdentity = testIdentity("FrameworkStressDiscovery", "focus")
  static let scopeIdentity = testIdentity("FrameworkStressDiscovery", "scope")

  let discoveryCase: FrameworkStressDiscoveryCase

  @State private var generation = 0
  @State private var total = 0
  @State private var flag = false
  @State private var intValue = 0
  @State private var textValue = ""
  @State private var selection = "a"

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Rebuild Discovery") {
        generation += 1
        flag = false
        intValue = 0
        textValue = ""
        selection = "a"
      }
      Text(
        """
        case \(discoveryCase.rawValue) generation \(generation) total \(total) \
        flag \(flag) int \(intValue) text \(displayText) selection \(selection)
        """
      )
      FrameworkStressDiscoveryOwner(
        discoveryCase: discoveryCase,
        generation: generation,
        total: $total,
        flag: $flag,
        intValue: $intValue,
        textValue: $textValue,
        selection: $selection
      )
      .id(testIdentity("FrameworkStressDiscovery", "owner", "\(generation)"))
    }
    .frame(width: 90, height: 12, alignment: .topLeading)
  }

  private var displayText: String {
    textValue.isEmpty ? "empty" : textValue.replacingOccurrences(of: "\n", with: "|")
  }
}

private struct FrameworkStressDiscoveryOwner: View {
  let discoveryCase: FrameworkStressDiscoveryCase
  let generation: Int
  @Binding var total: Int
  @Binding var flag: Bool
  @Binding var intValue: Int
  @Binding var textValue: String
  @Binding var selection: String

  var body: some View {
    switch discoveryCase {
    case .stableButtonActionRebinds:
      Button("Probe Button \(generation)") { total += generation + 1 }
        .id(FrameworkStressDiscoveryFixture.controlIdentity)

    case .disabledButtonSkipsActionRegistration:
      Button("Disabled Button \(generation)") { total += generation + 1 }
        .id(FrameworkStressDiscoveryFixture.controlIdentity)
        .disabled(true)

    case .stableToggleActionRebinds:
      Toggle("Probe Toggle \(generation)", isOn: $flag)
        .id(FrameworkStressDiscoveryFixture.controlIdentity)

    case .disabledToggleSkipsActionRegistration:
      Toggle("Disabled Toggle \(generation)", isOn: $flag)
        .id(FrameworkStressDiscoveryFixture.controlIdentity)
        .disabled(true)

    case .stableDisclosureActionRebinds:
      DisclosureGroup("Probe Disclosure \(generation)", isExpanded: $flag) {
        Text("Disclosure body \(generation)")
      }
      .id(FrameworkStressDiscoveryFixture.controlIdentity)

    case .disabledDisclosureSkipsActionRegistration:
      DisclosureGroup("Disabled Disclosure \(generation)", isExpanded: $flag) {
        Text("Disabled disclosure body \(generation)")
      }
      .id(FrameworkStressDiscoveryFixture.controlIdentity)
      .disabled(true)

    case .textFieldKeyHandlerRebinds:
      TextField("Probe TextField \(generation)", text: $textValue)
        .id(FrameworkStressDiscoveryFixture.controlIdentity)
        .textFieldStyle(.plain)

    case .disabledTextFieldSkipsInputHandlers:
      TextField("Disabled TextField \(generation)", text: $textValue)
        .id(FrameworkStressDiscoveryFixture.controlIdentity)
        .textFieldStyle(.plain)
        .disabled(true)

    case .secureFieldPasteHandlerRebinds:
      SecureField("Probe SecureField \(generation)", text: $textValue)
        .id(FrameworkStressDiscoveryFixture.controlIdentity)
        .textFieldStyle(.plain)

    case .textEditorPasteHandlerRebinds:
      TextEditor(text: $textValue)
        .id(FrameworkStressDiscoveryFixture.controlIdentity)
        .frame(width: 24, height: 3, alignment: .leading)

    case .stepperKeyHandlerRebinds:
      Stepper("Probe Stepper \(generation)", value: $intValue, in: 0...999)
        .id(FrameworkStressDiscoveryFixture.controlIdentity)

    case .disabledStepperSkipsInputHandlers:
      Stepper("Disabled Stepper \(generation)", value: $intValue, in: 0...999)
        .id(FrameworkStressDiscoveryFixture.controlIdentity)
        .disabled(true)

    case .sliderKeyHandlerRebinds:
      Slider("Probe Slider \(generation)", value: $intValue, in: 0...999)
        .id(FrameworkStressDiscoveryFixture.controlIdentity)

    case .pickerKeyHandlerRebinds:
      Picker("Probe Picker \(generation)", selection: $selection) {
        Text("Option A").tag("a")
        Text("Option B").tag("b")
        Text("Option C").tag("c")
      }
      .id(FrameworkStressDiscoveryFixture.controlIdentity)

    case .scrollViewHandlersStayBounded:
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10, id: \.self) { row in
            Text("Scroll Row \(generation).\(row)")
          }
        }
      }
      .id(FrameworkStressDiscoveryFixture.controlIdentity)
      .frame(width: 36, height: 4, alignment: .topLeading)

    case .disabledScrollViewSkipsPointerHandlers:
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10, id: \.self) { row in
            Text("Disabled Scroll Row \(generation).\(row)")
          }
        }
      }
      .id(FrameworkStressDiscoveryFixture.controlIdentity)
      .frame(width: 36, height: 4, alignment: .topLeading)
      .disabled(true)

    case .tapGestureRecognizerRebinds:
      Text("Tap Gesture \(generation)")
        .id(FrameworkStressDiscoveryFixture.controlIdentity)
        .frame(width: 30, height: 1, alignment: .leading)
        .onTapGesture { total += generation + 1 }

    case .dragGestureRecognizerRebinds:
      Text("Drag Gesture \(generation)")
        .id(FrameworkStressDiscoveryFixture.controlIdentity)
        .frame(width: 30, height: 1, alignment: .leading)
        .gesture(
          DragGesture()
            .onEnded { _ in total += generation + 1 }
        )

    case .keyCommandScopeRebinds:
      Panel(id: FrameworkStressDiscoveryFixture.scopeIdentity) {
        Text("Key Command Focus \(generation)")
          .id(FrameworkStressDiscoveryFixture.focusIdentity)
          .focusable()
      }
      .keyCommand("Discovery Save", key: .character("s"), modifiers: .ctrl) {
        total += generation + 1
      }

    case .dropDestinationScopeRebinds:
      Panel(id: FrameworkStressDiscoveryFixture.scopeIdentity) {
        Text("Drop Destination Focus \(generation)")
          .id(FrameworkStressDiscoveryFixture.focusIdentity)
          .focusable()
      }
      .dropDestination { paths in
        total += paths.count * (generation + 1)
        return true
      }
    }
  }
}

enum FrameworkStressExpansionCase: String, CaseIterable, CustomStringConvertible,
  Sendable
{
  case anyViewButtonActionRebinds
  case panelButtonActionRebinds
  case conditionalButtonActionRebinds
  case forEachButtonActionRebinds
  case disabledAncestorButtonSkipsAction
  case anyViewToggleRebinds
  case panelToggleRebinds
  case disabledAncestorToggleSkipsAction
  case anyViewDisclosureRebinds
  case disabledAncestorDisclosureSkipsAction
  case anyViewTextFieldKeyRebinds
  case panelTextFieldKeyRebinds
  case disabledAncestorTextFieldSkipsHandlers
  case anyViewSecureFieldPasteRebinds
  case disabledAncestorSecureFieldSkipsPaste
  case anyViewTextEditorPasteRebinds
  case disabledAncestorTextEditorSkipsPaste
  case anyViewStepperKeyRebinds
  case disabledAncestorStepperSkipsHandlers
  case anyViewSliderKeyRebinds
  case disabledAncestorSliderSkipsHandlers
  case anyViewPickerKeyRebinds
  case disabledAncestorPickerSkipsHandlers
  case focusableTextRegionRebinds
  case focusScopeDefaultCandidateRebinds
  case nestedFocusScopeRegionRebinds
  case keyPressTextRebinds
  case stackedKeyPressTextRebinds
  case disabledAncestorKeyPressSkipsHandlers
  case tapGestureAnyViewRebinds
  case tapGestureCountTwoRebinds
  case disabledAncestorTapGestureDoesNotDispatch
  case dragGestureOnEndedRebinds
  case dragGestureOnChangedRebinds
  case disabledAncestorDragGestureDoesNotDispatch
  case hoverHandlerCountRebinds
  case hoverWithTapGestureKeepsBothBounded
  case verticalScrollViewHandlersRebind
  case horizontalScrollViewHandlersRebind
  case disabledAncestorScrollViewSkipsHandlers
  case keyCommandPanelRebinds
  case nestedKeyCommandInnerRebinds
  case dropDestinationPanelRebinds
  case nestedDropDestinationInnerRebinds
  case dropDestinationFalseBubblesRebinds
  case preferenceObserverRebinds
  case lifecycleHandlerRebinds
  case onChangeHandlerRebinds
  case terminationHandlerRebinds
  case taskIDRebinds

  var description: String { rawValue }

  @MainActor
  func run() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("FrameworkStressExpansion", rawValue, "root"),
      size: .init(width: 100, height: 14)
    ) {
      FrameworkStressExpansionFixture(expansionCase: self)
    }
    defer { harness.shutdown() }

    var expectedTotal = self == .lifecycleHandlerRebinds ? 1 : 0
    var maxCounts = FrameworkStressExpansionRegistryCounts(harness)

    for generation in 0..<iterationCount {
      let frame = try exercise(harness: harness, generation: generation)
      expectedTotal = expectedTotalAfterExercise(
        generation: generation,
        previous: expectedTotal
      )
      if let knownIssue = expectedFrameKnownIssueDescription(generation: generation) {
        withKnownIssue(Comment(stringLiteral: knownIssue)) {
          assertExpectedFrame(
            frame,
            generation: generation,
            expectedTotal: expectedTotal
          )
        }
      } else {
        assertExpectedFrame(
          frame,
          generation: generation,
          expectedTotal: expectedTotal
        )
      }
      if let knownIssue = expectedRegistrationKnownIssueDescription {
        withKnownIssue(Comment(stringLiteral: knownIssue)) {
          assertExpectedRegistrations(harness)
        }
      } else {
        assertExpectedRegistrations(harness)
      }
      maxCounts.observe(harness)

      let rebuilt = try harness.clickText("Rebuild Expansion")
      #expect(rebuilt.contains("expansion \(rawValue) generation \(generation + 1)"))
      maxCounts.observe(harness)
    }

    if let knownIssue = maxRegistrationKnownIssueDescription {
      withKnownIssue(Comment(stringLiteral: knownIssue)) {
        assertMaxRegistrations(maxCounts)
      }
    } else {
      assertMaxRegistrations(maxCounts)
    }
  }

  @MainActor
  private func exercise(
    harness: StressRuntimeHarness<FrameworkStressExpansionFixture>,
    generation: Int
  ) throws -> String {
    switch self {
    case .anyViewButtonActionRebinds:
      return try harness.clickText("AnyView Button")

    case .panelButtonActionRebinds:
      return try harness.clickText("Panel Button")

    case .conditionalButtonActionRebinds:
      return try harness.clickText("Conditional Button")

    case .forEachButtonActionRebinds:
      return try harness.clickText("ForEach Button")

    case .disabledAncestorButtonSkipsAction:
      return try harness.clickText("Disabled Ancestor Button")

    case .anyViewToggleRebinds:
      return try harness.clickText("AnyView Toggle")

    case .panelToggleRebinds:
      return try harness.clickText("Panel Toggle")

    case .disabledAncestorToggleSkipsAction:
      return try harness.clickText("Disabled Ancestor Toggle")

    case .anyViewDisclosureRebinds:
      return try harness.clickText("AnyView Disclosure")

    case .disabledAncestorDisclosureSkipsAction:
      return try harness.clickText("Disabled Ancestor Disclosure")

    case .anyViewTextFieldKeyRebinds,
      .panelTextFieldKeyRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.character("x")))

    case .disabledAncestorTextFieldSkipsHandlers:
      return harness.frame

    case .anyViewSecureFieldPasteRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.controlIdentity)
      return try harness.paste("secret-\(generation)")

    case .disabledAncestorSecureFieldSkipsPaste:
      return harness.frame

    case .anyViewTextEditorPasteRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.controlIdentity)
      return try harness.paste("line-\(generation)\nnext")

    case .disabledAncestorTextEditorSkipsPaste:
      return harness.frame

    case .anyViewStepperKeyRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.arrowRight))

    case .disabledAncestorStepperSkipsHandlers:
      return harness.frame

    case .anyViewSliderKeyRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.arrowRight))

    case .disabledAncestorSliderSkipsHandlers:
      return harness.frame

    case .anyViewPickerKeyRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.arrowDown))

    case .disabledAncestorPickerSkipsHandlers:
      return harness.frame

    case .focusableTextRegionRebinds,
      .nestedFocusScopeRegionRebinds:
      return try harness.focus(FrameworkStressExpansionFixture.focusIdentity)

    case .focusScopeDefaultCandidateRebinds:
      return harness.frame

    case .keyPressTextRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.focusIdentity)
      return try harness.pressKey(KeyPress(.character("k")))

    case .stackedKeyPressTextRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.focusIdentity)
      _ = try harness.pressKey(KeyPress(.character("k")))
      return try harness.pressKey(KeyPress(.character("l")))

    case .disabledAncestorKeyPressSkipsHandlers:
      return harness.frame

    case .tapGestureAnyViewRebinds:
      return try harness.clickText("AnyView Tap")

    case .tapGestureCountTwoRebinds:
      _ = try harness.clickText("Double Tap")
      return try harness.clickText("Double Tap")

    case .disabledAncestorTapGestureDoesNotDispatch:
      return try harness.clickText("Disabled Tap")

    case .dragGestureOnEndedRebinds:
      let start = try #require(harness.point(forText: "Drag Ended"))
      return try harness.drag(from: start, to: Point(x: start.x + 4, y: start.y))

    case .dragGestureOnChangedRebinds:
      let start = try #require(harness.point(forText: "Drag Changed"))
      return try harness.drag(from: start, to: Point(x: start.x + 4, y: start.y))

    case .disabledAncestorDragGestureDoesNotDispatch:
      let start = try #require(harness.point(forText: "Disabled Drag"))
      return try harness.drag(from: start, to: Point(x: start.x + 4, y: start.y))

    case .hoverHandlerCountRebinds:
      let point = try #require(harness.point(forText: "Hover Count"))
      _ = try harness.movePointer(to: point)
      return try harness.movePointer(to: Point(x: 99, y: 13))

    case .hoverWithTapGestureKeepsBothBounded:
      let point = try #require(harness.point(forText: "Hover Tap"))
      _ = try harness.movePointer(to: point)
      return try harness.click(point)

    case .verticalScrollViewHandlersRebind:
      // Owner `.id` replacement resets the descendant scroll lifetime. Anchor
      // on the label prefix so the pointer target remains row-independent.
      let point = try #require(harness.point(forText: "VScroll."))
      return try harness.scrollPointer(at: point, deltaY: 1)

    case .horizontalScrollViewHandlersRebind:
      // See verticalScrollViewHandlersRebind.
      let point = try #require(harness.point(forText: "HScroll."))
      return try harness.scrollPointer(at: point, deltaX: 1, deltaY: 0)

    case .disabledAncestorScrollViewSkipsHandlers:
      return harness.frame

    case .keyCommandPanelRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.focusIdentity)
      return try harness.pressKey(KeyPress(.character("s"), modifiers: .ctrl))

    case .nestedKeyCommandInnerRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.focusIdentity)
      return try harness.pressKey(KeyPress(.character("i"), modifiers: .ctrl))

    case .dropDestinationPanelRebinds,
      .nestedDropDestinationInnerRebinds,
      .dropDestinationFalseBubblesRebinds:
      _ = try harness.focus(FrameworkStressExpansionFixture.focusIdentity)
      return try harness.drop(paths: [DroppedPath("/tmp/expansion-\(generation)")])

    case .preferenceObserverRebinds:
      return try harness.clickText("Preference Signal")

    case .lifecycleHandlerRebinds:
      return harness.frame

    case .onChangeHandlerRebinds:
      return try harness.clickText("Change Signal")

    case .terminationHandlerRebinds:
      let result = try harness.requestTermination(.signal("SIGTERM"))
      #expect(result.disposition == .allow)
      return result.frame

    case .taskIDRebinds:
      #expect(harness.activeTaskCount == 1)
      #expect(harness.activeTaskDescriptorCount == 1)
      return harness.frame
    }
  }

  private func expectedTotalAfterExercise(
    generation: Int,
    previous: Int
  ) -> Int {
    switch self {
    case .anyViewButtonActionRebinds,
      .panelButtonActionRebinds,
      .conditionalButtonActionRebinds,
      .forEachButtonActionRebinds,
      .keyPressTextRebinds,
      .tapGestureAnyViewRebinds,
      .tapGestureCountTwoRebinds,
      .dragGestureOnEndedRebinds,
      .hoverWithTapGestureKeepsBothBounded,
      .keyCommandPanelRebinds,
      .nestedKeyCommandInnerRebinds,
      .dropDestinationPanelRebinds,
      .nestedDropDestinationInnerRebinds,
      .dropDestinationFalseBubblesRebinds,
      .preferenceObserverRebinds,
      .onChangeHandlerRebinds,
      .terminationHandlerRebinds:
      previous + generation + 1

    case .stackedKeyPressTextRebinds:
      previous + (generation + 1) * 2

    case .dragGestureOnChangedRebinds:
      previous + (generation + 1) * 3

    default:
      previous
    }
  }

  private func expectedFrameKnownIssueDescription(generation: Int) -> String? {
    nil
  }

  private var expectedRegistrationKnownIssueDescription: String? {
    nil
  }

  private var maxRegistrationKnownIssueDescription: String? {
    nil
  }

  private var iterationCount: Int {
    switch self {
    case .taskIDRebinds:
      8
    default:
      5
    }
  }

  private func assertExpectedFrame(
    _ frame: String,
    generation: Int,
    expectedTotal: Int
  ) {
    #expect(frame.contains("expansion \(rawValue) generation \(generation)"))

    if self != .lifecycleHandlerRebinds {
      #expect(frame.contains("total \(expectedTotal)"))
    }

    switch self {
    case .anyViewToggleRebinds,
      .panelToggleRebinds,
      .anyViewDisclosureRebinds:
      #expect(frame.contains("flag true"))

    case .disabledAncestorToggleSkipsAction,
      .disabledAncestorDisclosureSkipsAction:
      #expect(frame.contains("flag false"))

    case .anyViewTextFieldKeyRebinds,
      .panelTextFieldKeyRebinds:
      #expect(frame.contains("text x"))

    case .anyViewSecureFieldPasteRebinds:
      #expect(frame.contains("text secret-\(generation)"))

    case .anyViewTextEditorPasteRebinds:
      #expect(frame.contains("text line-\(generation)|next"))

    case .anyViewStepperKeyRebinds,
      .anyViewSliderKeyRebinds:
      #expect(frame.contains("int 1"))

    case .anyViewPickerKeyRebinds:
      #expect(frame.contains("selection b"))

    case .disabledAncestorTextFieldSkipsHandlers,
      .disabledAncestorSecureFieldSkipsPaste,
      .disabledAncestorTextEditorSkipsPaste:
      #expect(frame.contains("text empty"))

    case .disabledAncestorStepperSkipsHandlers,
      .disabledAncestorSliderSkipsHandlers:
      #expect(frame.contains("int 0"))

    case .disabledAncestorPickerSkipsHandlers:
      #expect(frame.contains("selection a"))

    default:
      break
    }

    if self == .anyViewDisclosureRebinds {
      #expect(frame.contains("Expansion Disclosure Body"))
    }
  }

  @MainActor
  private func assertExpectedRegistrations(
    _ harness: StressRuntimeHarness<FrameworkStressExpansionFixture>
  ) {
    switch self {
    case .disabledAncestorButtonSkipsAction,
      .disabledAncestorToggleSkipsAction,
      .disabledAncestorDisclosureSkipsAction:
      #expect(harness.actionRegistrationCount == 1)

    case .disabledAncestorTextFieldSkipsHandlers,
      .disabledAncestorSecureFieldSkipsPaste,
      .disabledAncestorTextEditorSkipsPaste:
      #expect(harness.keyPressHandlerCount == 0)
      #expect(harness.keyPressHandlerCount == 0)
      #expect(harness.pasteHandlerCount == 0)

    case .disabledAncestorStepperSkipsHandlers,
      .disabledAncestorSliderSkipsHandlers,
      .disabledAncestorPickerSkipsHandlers,
      .disabledAncestorScrollViewSkipsHandlers:
      #expect(harness.keyPressHandlerCount == 0)
      #expect(harness.pointerHandlerCount == 0)

    case .disabledAncestorKeyPressSkipsHandlers:
      #expect(harness.keyPressHandlerCount == 0)

    case .taskIDRebinds:
      #expect(harness.activeTaskCount == 1)
      #expect(harness.activeTaskDescriptorCount == 1)

    default:
      break
    }
  }

  private func assertMaxRegistrations(
    _ counts: FrameworkStressExpansionRegistryCounts
  ) {
    switch self {
    case .anyViewButtonActionRebinds,
      .panelButtonActionRebinds,
      .conditionalButtonActionRebinds,
      .forEachButtonActionRebinds,
      .anyViewToggleRebinds,
      .panelToggleRebinds,
      .anyViewDisclosureRebinds:
      #expect(counts.actions <= 2)

    case .disabledAncestorButtonSkipsAction,
      .disabledAncestorToggleSkipsAction,
      .disabledAncestorDisclosureSkipsAction:
      #expect(counts.actions == 1)

    case .anyViewTextFieldKeyRebinds,
      .panelTextFieldKeyRebinds,
      .anyViewSecureFieldPasteRebinds:
      #expect(counts.keyPressHandlers <= 1)
      #expect(counts.pasteHandlers <= 1)
      #expect(counts.focusRegions <= 2)

    case .anyViewTextEditorPasteRebinds:
      #expect(counts.keyPressHandlers <= 4)
      #expect(counts.pasteHandlers <= 1)
      #expect(counts.focusRegions <= 2)

    case .disabledAncestorTextFieldSkipsHandlers,
      .disabledAncestorSecureFieldSkipsPaste,
      .disabledAncestorTextEditorSkipsPaste:
      #expect(counts.keyPressHandlers == 0)
      #expect(counts.pasteHandlers == 0)

    case .anyViewStepperKeyRebinds,
      .anyViewSliderKeyRebinds,
      .anyViewPickerKeyRebinds:
      #expect(counts.keyPressHandlers <= 1)
      #expect(counts.pointerHandlers <= 5)

    case .disabledAncestorStepperSkipsHandlers,
      .disabledAncestorSliderSkipsHandlers,
      .disabledAncestorPickerSkipsHandlers:
      #expect(counts.keyPressHandlers == 0)
      #expect(counts.pointerHandlers == 0)

    case .focusableTextRegionRebinds,
      .nestedFocusScopeRegionRebinds:
      #expect(counts.focusRegions <= 2)

    case .focusScopeDefaultCandidateRebinds:
      #expect(counts.focusRegions <= 2)
      #expect(counts.defaultFocusRegistrations <= 2)

    case .keyPressTextRebinds:
      #expect(counts.keyPressHandlers <= 1)
      #expect(counts.focusRegions <= 2)

    case .stackedKeyPressTextRebinds:
      #expect(counts.keyPressHandlers <= 2)
      #expect(counts.focusRegions <= 2)

    case .disabledAncestorKeyPressSkipsHandlers:
      #expect(counts.keyPressHandlers == 0)

    case .tapGestureAnyViewRebinds,
      .tapGestureCountTwoRebinds,
      .disabledAncestorTapGestureDoesNotDispatch:
      #expect(counts.gestureRecognizers <= 1)
      #expect(counts.pointerHandlers <= 1)

    case .dragGestureOnEndedRebinds,
      .dragGestureOnChangedRebinds,
      .disabledAncestorDragGestureDoesNotDispatch:
      #expect(counts.gestureRecognizers <= 1)
      #expect(counts.pointerHandlers <= 1)

    case .hoverHandlerCountRebinds:
      #expect(counts.pointerHoverHandlers <= 1)

    case .hoverWithTapGestureKeepsBothBounded:
      #expect(counts.pointerHoverHandlers <= 1)
      #expect(counts.gestureRecognizers <= 1)
      #expect(counts.pointerHandlers <= 1)

    case .verticalScrollViewHandlersRebind,
      .horizontalScrollViewHandlersRebind:
      #expect(counts.keyPressHandlers <= 3)
      #expect(counts.pointerHandlers <= 3)
      #expect(counts.scrollPositions <= 1)

    case .disabledAncestorScrollViewSkipsHandlers:
      // A disabled scroll view keeps its position registration, which
      // programmatic commands address (STUI-1317); its key and pointer
      // handlers, the interactive input, stay unregistered.
      #expect(counts.keyPressHandlers == 0)
      #expect(counts.pointerHandlers == 0)
      #expect(counts.scrollPositions <= 1)

    case .keyCommandPanelRebinds:
      #expect(counts.keyCommands <= 1)
      #expect(counts.focusRegions <= 2)

    case .nestedKeyCommandInnerRebinds:
      #expect(counts.keyCommands <= 2)
      #expect(counts.focusRegions <= 2)

    case .dropDestinationPanelRebinds:
      #expect(counts.dropDestinations <= 1)
      #expect(counts.focusRegions <= 2)

    case .nestedDropDestinationInnerRebinds,
      .dropDestinationFalseBubblesRebinds:
      #expect(counts.dropDestinations <= 2)
      #expect(counts.focusRegions <= 2)

    case .preferenceObserverRebinds:
      #expect(counts.preferenceObservers <= 1)
      #expect(counts.actions <= 2)

    case .lifecycleHandlerRebinds:
      #expect(counts.lifecycleRegistrations <= 2)

    case .onChangeHandlerRebinds:
      #expect(counts.lifecycleRegistrations <= 1)
      #expect(counts.actions <= 2)

    case .terminationHandlerRebinds:
      #expect(counts.terminationHandlers <= 1)

    case .taskIDRebinds:
      #expect(counts.activeTasks <= 1)
      #expect(counts.taskDescriptors <= 1)
    }
  }
}

private struct FrameworkStressExpansionRegistryCounts {
  var actions: Int
  var keyPressHandlers: Int
  var pasteHandlers: Int
  var pointerHandlers: Int
  var pointerHoverHandlers: Int
  var gestureRecognizers: Int
  var keyCommands: Int
  var dropDestinations: Int
  var focusRegions: Int
  var defaultFocusRegistrations: Int
  var preferenceObservers: Int
  var lifecycleRegistrations: Int
  var terminationHandlers: Int
  var activeTasks: Int
  var taskDescriptors: Int
  var scrollPositions: Int

  @MainActor
  init<Content: View>(_ harness: StressRuntimeHarness<Content>) {
    actions = harness.actionRegistrationCount
    keyPressHandlers = harness.keyPressHandlerCount
    pasteHandlers = harness.pasteHandlerCount
    pointerHandlers = harness.pointerHandlerCount
    pointerHoverHandlers = harness.pointerHoverHandlerCount
    gestureRecognizers = harness.gestureRecognizerCount
    keyCommands = harness.keyCommandRegistrationCount
    dropDestinations = harness.dropDestinationRegistrationCount
    focusRegions = harness.focusRegionCount
    defaultFocusRegistrations = harness.defaultFocusRegistrationCount
    preferenceObservers = harness.preferenceObservationRegistrationCount
    lifecycleRegistrations = harness.lifecycleRegistrationCount
    terminationHandlers = harness.terminationHandlerCount
    activeTasks = harness.activeTaskCount
    taskDescriptors = harness.activeTaskDescriptorCount
    scrollPositions = harness.scrollPositionRegistrationCount
  }

  @MainActor
  mutating func observe<Content: View>(_ harness: StressRuntimeHarness<Content>) {
    let current = FrameworkStressExpansionRegistryCounts(harness)
    actions = max(actions, current.actions)
    keyPressHandlers = max(keyPressHandlers, current.keyPressHandlers)
    pasteHandlers = max(pasteHandlers, current.pasteHandlers)
    pointerHandlers = max(pointerHandlers, current.pointerHandlers)
    pointerHoverHandlers = max(pointerHoverHandlers, current.pointerHoverHandlers)
    gestureRecognizers = max(gestureRecognizers, current.gestureRecognizers)
    keyCommands = max(keyCommands, current.keyCommands)
    dropDestinations = max(dropDestinations, current.dropDestinations)
    focusRegions = max(focusRegions, current.focusRegions)
    defaultFocusRegistrations = max(
      defaultFocusRegistrations,
      current.defaultFocusRegistrations
    )
    preferenceObservers = max(preferenceObservers, current.preferenceObservers)
    lifecycleRegistrations = max(lifecycleRegistrations, current.lifecycleRegistrations)
    terminationHandlers = max(terminationHandlers, current.terminationHandlers)
    activeTasks = max(activeTasks, current.activeTasks)
    taskDescriptors = max(taskDescriptors, current.taskDescriptors)
    scrollPositions = max(scrollPositions, current.scrollPositions)
  }
}

private enum FrameworkStressExpansionFocusField: Hashable {
  case target
}

private enum FrameworkStressExpansionPreferenceKey: PreferenceKey {
  static let defaultValue = 0

  static func reduce(value: inout Int, nextValue: () -> Int) {
    value = nextValue()
  }
}

private struct FrameworkStressExpansionTaskID: Equatable, Sendable {
  var generation: Int
}

private struct FrameworkStressExpansionFixture: View {
  static let controlIdentity = testIdentity("FrameworkStressExpansion", "control")
  static let focusIdentity = testIdentity("FrameworkStressExpansion", "focus")
  static let scopeIdentity = testIdentity("FrameworkStressExpansion", "scope")
  static let nestedScopeIdentity = testIdentity("FrameworkStressExpansion", "nested")

  let expansionCase: FrameworkStressExpansionCase

  @State private var generation = 0
  @State private var total = 0
  @State private var flag = false
  @State private var intValue = 0
  @State private var textValue = ""
  @State private var selection = "a"

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Rebuild Expansion") {
        generation += 1
        flag = false
        intValue = 0
        textValue = ""
        selection = "a"
      }
      Text(
        """
        expansion \(expansionCase.rawValue) generation \(generation) total \(total) \
        flag \(flag) int \(intValue) text \(displayText) selection \(selection)
        """
      )
      FrameworkStressExpansionOwner(
        expansionCase: expansionCase,
        generation: generation,
        total: $total,
        flag: $flag,
        intValue: $intValue,
        textValue: $textValue,
        selection: $selection
      )
      .id(testIdentity("FrameworkStressExpansion", "owner", "\(generation)"))
    }
    .frame(width: 100, height: 14, alignment: .topLeading)
  }

  private var displayText: String {
    textValue.isEmpty ? "empty" : textValue.replacingOccurrences(of: "\n", with: "|")
  }
}

private struct FrameworkStressExpansionOwner: View {
  let expansionCase: FrameworkStressExpansionCase
  let generation: Int
  @Binding var total: Int
  @Binding var flag: Bool
  @Binding var intValue: Int
  @Binding var textValue: String
  @Binding var selection: String

  @Namespace private var namespace
  @FocusState private var focusedField: FrameworkStressExpansionFocusField?

  var body: some View {
    switch expansionCase {
    case .anyViewButtonActionRebinds:
      AnyView(
        Button("AnyView Button") { total += generation + 1 }
          .id(FrameworkStressExpansionFixture.controlIdentity)
      )

    case .panelButtonActionRebinds:
      Panel(id: FrameworkStressExpansionFixture.scopeIdentity) {
        Button("Panel Button") { total += generation + 1 }
          .id(FrameworkStressExpansionFixture.controlIdentity)
      }

    case .conditionalButtonActionRebinds:
      if generation.isMultiple(of: 2) {
        Button("Conditional Button") { total += generation + 1 }
          .id(FrameworkStressExpansionFixture.controlIdentity)
      } else {
        Button("Conditional Button") { total += generation + 1 }
          .id(FrameworkStressExpansionFixture.controlIdentity)
      }

    case .forEachButtonActionRebinds:
      ForEach(0..<1, id: \.self) { _ in
        Button("ForEach Button") { total += generation + 1 }
          .id(FrameworkStressExpansionFixture.controlIdentity)
      }

    case .disabledAncestorButtonSkipsAction:
      VStack(alignment: .leading, spacing: 0) {
        Button("Disabled Ancestor Button") { total += generation + 1 }
          .id(FrameworkStressExpansionFixture.controlIdentity)
      }
      .disabled(true)

    case .anyViewToggleRebinds:
      AnyView(
        Toggle("AnyView Toggle", isOn: $flag)
          .id(FrameworkStressExpansionFixture.controlIdentity)
      )

    case .panelToggleRebinds:
      Panel(id: FrameworkStressExpansionFixture.scopeIdentity) {
        Toggle("Panel Toggle", isOn: $flag)
          .id(FrameworkStressExpansionFixture.controlIdentity)
      }

    case .disabledAncestorToggleSkipsAction:
      VStack(alignment: .leading, spacing: 0) {
        Toggle("Disabled Ancestor Toggle", isOn: $flag)
          .id(FrameworkStressExpansionFixture.controlIdentity)
      }
      .disabled(true)

    case .anyViewDisclosureRebinds:
      AnyView(
        DisclosureGroup("AnyView Disclosure", isExpanded: $flag) {
          Text("Expansion Disclosure Body")
        }
        .id(FrameworkStressExpansionFixture.controlIdentity)
      )

    case .disabledAncestorDisclosureSkipsAction:
      VStack(alignment: .leading, spacing: 0) {
        DisclosureGroup("Disabled Ancestor Disclosure", isExpanded: $flag) {
          Text("Disabled Disclosure Body")
        }
        .id(FrameworkStressExpansionFixture.controlIdentity)
      }
      .disabled(true)

    case .anyViewTextFieldKeyRebinds:
      AnyView(
        TextField("AnyView TextField", text: $textValue)
          .id(FrameworkStressExpansionFixture.controlIdentity)
          .textFieldStyle(.plain)
      )

    case .panelTextFieldKeyRebinds:
      Panel(id: FrameworkStressExpansionFixture.scopeIdentity) {
        TextField("Panel TextField", text: $textValue)
          .id(FrameworkStressExpansionFixture.controlIdentity)
          .textFieldStyle(.plain)
      }

    case .disabledAncestorTextFieldSkipsHandlers:
      VStack(alignment: .leading, spacing: 0) {
        TextField("Disabled Ancestor TextField", text: $textValue)
          .id(FrameworkStressExpansionFixture.controlIdentity)
          .textFieldStyle(.plain)
      }
      .disabled(true)

    case .anyViewSecureFieldPasteRebinds:
      AnyView(
        SecureField("AnyView SecureField", text: $textValue)
          .id(FrameworkStressExpansionFixture.controlIdentity)
          .textFieldStyle(.plain)
      )

    case .disabledAncestorSecureFieldSkipsPaste:
      VStack(alignment: .leading, spacing: 0) {
        SecureField("Disabled Ancestor SecureField", text: $textValue)
          .id(FrameworkStressExpansionFixture.controlIdentity)
          .textFieldStyle(.plain)
      }
      .disabled(true)

    case .anyViewTextEditorPasteRebinds:
      AnyView(
        TextEditor(text: $textValue)
          .id(FrameworkStressExpansionFixture.controlIdentity)
          .frame(width: 28, height: 3, alignment: .leading)
      )

    case .disabledAncestorTextEditorSkipsPaste:
      VStack(alignment: .leading, spacing: 0) {
        TextEditor(text: $textValue)
          .id(FrameworkStressExpansionFixture.controlIdentity)
          .frame(width: 28, height: 3, alignment: .leading)
      }
      .disabled(true)

    case .anyViewStepperKeyRebinds:
      AnyView(
        Stepper("AnyView Stepper", value: $intValue, in: 0...999)
          .id(FrameworkStressExpansionFixture.controlIdentity)
      )

    case .disabledAncestorStepperSkipsHandlers:
      VStack(alignment: .leading, spacing: 0) {
        Stepper("Disabled Ancestor Stepper", value: $intValue, in: 0...999)
          .id(FrameworkStressExpansionFixture.controlIdentity)
      }
      .disabled(true)

    case .anyViewSliderKeyRebinds:
      AnyView(
        Slider("AnyView Slider", value: $intValue, in: 0...999)
          .id(FrameworkStressExpansionFixture.controlIdentity)
      )

    case .disabledAncestorSliderSkipsHandlers:
      VStack(alignment: .leading, spacing: 0) {
        Slider("Disabled Ancestor Slider", value: $intValue, in: 0...999)
          .id(FrameworkStressExpansionFixture.controlIdentity)
      }
      .disabled(true)

    case .anyViewPickerKeyRebinds:
      AnyView(
        Picker("AnyView Picker", selection: $selection) {
          Text("Option A").tag("a")
          Text("Option B").tag("b")
          Text("Option C").tag("c")
        }
        .id(FrameworkStressExpansionFixture.controlIdentity)
      )

    case .disabledAncestorPickerSkipsHandlers:
      VStack(alignment: .leading, spacing: 0) {
        Picker("Disabled Ancestor Picker", selection: $selection) {
          Text("Option A").tag("a")
          Text("Option B").tag("b")
        }
        .id(FrameworkStressExpansionFixture.controlIdentity)
      }
      .disabled(true)

    case .focusableTextRegionRebinds:
      Text("Focusable Expansion Target")
        .id(FrameworkStressExpansionFixture.focusIdentity)
        .focusable()

    case .focusScopeDefaultCandidateRebinds:
      VStack(alignment: .leading, spacing: 0) {
        Text("Default Focus Expansion Target")
          .id(FrameworkStressExpansionFixture.focusIdentity)
          .focusable()
          .focused($focusedField, equals: .target)
          .prefersDefaultFocus(in: namespace)
      }
      .focusScope(namespace)

    case .nestedFocusScopeRegionRebinds:
      Panel(id: FrameworkStressExpansionFixture.scopeIdentity) {
        Panel(id: FrameworkStressExpansionFixture.nestedScopeIdentity) {
          Text("Nested Focus Expansion Target")
            .id(FrameworkStressExpansionFixture.focusIdentity)
            .focusable()
        }
      }

    case .keyPressTextRebinds:
      Text("Key Press Expansion Target")
        .id(FrameworkStressExpansionFixture.focusIdentity)
        .focusable()
        .onKeyPress(.character("k")) { _ in
          total += generation + 1
          return .handled
        }

    case .stackedKeyPressTextRebinds:
      Text("Stacked Key Press Expansion Target")
        .id(FrameworkStressExpansionFixture.focusIdentity)
        .focusable()
        .onKeyPress(.character("k")) { _ in
          total += generation + 1
          return .handled
        }
        .onKeyPress(.character("l")) { _ in
          total += generation + 1
          return .handled
        }

    case .disabledAncestorKeyPressSkipsHandlers:
      Text("Disabled Key Press Expansion Target")
        .id(FrameworkStressExpansionFixture.focusIdentity)
        .focusable()
        .onKeyPress(.character("k")) { _ in
          total += generation + 1
          return .handled
        }
        .disabled(true)

    case .tapGestureAnyViewRebinds:
      AnyView(
        Text("AnyView Tap")
          .id(FrameworkStressExpansionFixture.controlIdentity)
          .frame(width: 24, height: 1, alignment: .leading)
          .onTapGesture { total += generation + 1 }
      )

    case .tapGestureCountTwoRebinds:
      Text("Double Tap")
        .id(FrameworkStressExpansionFixture.controlIdentity)
        .frame(width: 24, height: 1, alignment: .leading)
        .onTapGesture(count: 2) { total += generation + 1 }

    case .disabledAncestorTapGestureDoesNotDispatch:
      Text("Disabled Tap")
        .id(FrameworkStressExpansionFixture.controlIdentity)
        .frame(width: 24, height: 1, alignment: .leading)
        .onTapGesture { total += generation + 1 }
        .disabled(true)

    case .dragGestureOnEndedRebinds:
      Text("Drag Ended")
        .id(FrameworkStressExpansionFixture.controlIdentity)
        .frame(width: 24, height: 1, alignment: .leading)
        .gesture(
          DragGesture()
            .onEnded { _ in total += generation + 1 }
        )

    case .dragGestureOnChangedRebinds:
      Text("Drag Changed")
        .id(FrameworkStressExpansionFixture.controlIdentity)
        .frame(width: 24, height: 1, alignment: .leading)
        .gesture(
          DragGesture()
            .onChanged { _ in total += generation + 1 }
        )

    case .disabledAncestorDragGestureDoesNotDispatch:
      Text("Disabled Drag")
        .id(FrameworkStressExpansionFixture.controlIdentity)
        .frame(width: 24, height: 1, alignment: .leading)
        .gesture(
          DragGesture()
            .onEnded { _ in total += generation + 1 }
        )
        .disabled(true)

    case .hoverHandlerCountRebinds:
      Text("Hover Count")
        .id(FrameworkStressExpansionFixture.controlIdentity)
        .frame(width: 24, height: 1, alignment: .leading)
        .onPointerHover { _ in }

    case .hoverWithTapGestureKeepsBothBounded:
      Text("Hover Tap")
        .id(FrameworkStressExpansionFixture.controlIdentity)
        .frame(width: 24, height: 1, alignment: .leading)
        .onPointerHover { _ in }
        .onTapGesture { total += generation + 1 }

    case .verticalScrollViewHandlersRebind:
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10, id: \.self) { row in
            Text("VScroll.\(row)")
          }
        }
      }
      .id(FrameworkStressExpansionFixture.controlIdentity)
      .frame(width: 32, height: 4, alignment: .topLeading)

    case .horizontalScrollViewHandlersRebind:
      ScrollView(.horizontal) {
        HStack(spacing: 1) {
          ForEach(0..<10, id: \.self) { column in
            Text("HScroll.\(column)")
          }
        }
      }
      .id(FrameworkStressExpansionFixture.controlIdentity)
      .frame(width: 32, height: 3, alignment: .topLeading)

    case .disabledAncestorScrollViewSkipsHandlers:
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10, id: \.self) { row in
            Text("Disabled VScroll.\(row)")
          }
        }
      }
      .id(FrameworkStressExpansionFixture.controlIdentity)
      .frame(width: 32, height: 4, alignment: .topLeading)
      .disabled(true)

    case .keyCommandPanelRebinds:
      Panel(id: FrameworkStressExpansionFixture.scopeIdentity) {
        Text("Key Command Expansion Target")
          .id(FrameworkStressExpansionFixture.focusIdentity)
          .focusable()
      }
      .keyCommand("Expansion Save", key: .character("s"), modifiers: .ctrl) {
        total += generation + 1
      }

    case .nestedKeyCommandInnerRebinds:
      Panel(id: FrameworkStressExpansionFixture.scopeIdentity) {
        Panel(id: FrameworkStressExpansionFixture.nestedScopeIdentity) {
          Text("Nested Key Command Expansion Target")
            .id(FrameworkStressExpansionFixture.focusIdentity)
            .focusable()
        }
        .keyCommand("Expansion Inner", key: .character("i"), modifiers: .ctrl) {
          total += generation + 1
        }
      }
      .keyCommand("Expansion Outer", key: .character("o"), modifiers: .ctrl) {}

    case .dropDestinationPanelRebinds:
      Panel(id: FrameworkStressExpansionFixture.scopeIdentity) {
        Text("Drop Expansion Target")
          .id(FrameworkStressExpansionFixture.focusIdentity)
          .focusable()
      }
      .dropDestination { paths in
        total += paths.count * (generation + 1)
        return true
      }

    case .nestedDropDestinationInnerRebinds:
      Panel(id: FrameworkStressExpansionFixture.scopeIdentity) {
        Panel(id: FrameworkStressExpansionFixture.nestedScopeIdentity) {
          Text("Nested Drop Expansion Target")
            .id(FrameworkStressExpansionFixture.focusIdentity)
            .focusable()
        }
        .dropDestination { paths in
          total += paths.count * (generation + 1)
          return true
        }
      }
      .dropDestination { _ in true }

    case .dropDestinationFalseBubblesRebinds:
      Panel(id: FrameworkStressExpansionFixture.scopeIdentity) {
        Panel(id: FrameworkStressExpansionFixture.nestedScopeIdentity) {
          Text("Bubbling Drop Expansion Target")
            .id(FrameworkStressExpansionFixture.focusIdentity)
            .focusable()
        }
        .dropDestination { _ in false }
      }
      .dropDestination { paths in
        total += paths.count * (generation + 1)
        return true
      }

    case .preferenceObserverRebinds:
      VStack(alignment: .leading, spacing: 0) {
        Button("Preference Signal") { intValue = generation + 1 }
          .id(testIdentity("FrameworkStressExpansion", "preferenceSignal"))
        Text("Preference Source \(intValue)")
          .id(testIdentity("FrameworkStressExpansion", "preferenceSource"))
          .preference(key: FrameworkStressExpansionPreferenceKey.self, value: intValue)
          .onPreferenceChange(FrameworkStressExpansionPreferenceKey.self) { value in
            total += value
          }
      }

    case .lifecycleHandlerRebinds:
      Text("Lifecycle Expansion Owner")
        .id(testIdentity("FrameworkStressExpansion", "lifecycleOwner"))
        .onAppear { total += generation + 1 }
        .onDisappear {}

    case .onChangeHandlerRebinds:
      VStack(alignment: .leading, spacing: 0) {
        Button("Change Signal") { intValue = generation + 1 }
          .id(testIdentity("FrameworkStressExpansion", "changeSignal"))
        Text("Change Source \(intValue)")
          .id(testIdentity("FrameworkStressExpansion", "changeSource"))
          .onChange(of: intValue) { _, newValue in
            total += newValue
          }
      }

    case .terminationHandlerRebinds:
      Text("Termination Expansion Owner")
        .onTerminationRequest { _ in
          total += generation + 1
          return .allow
        }

    case .taskIDRebinds:
      Text("Task Expansion Owner")
        .task(id: FrameworkStressExpansionTaskID(generation: generation)) {
          await suspendUntilCancelled()
        }
    }
  }
}

enum FrameworkStressAdditionalCase: String, CaseIterable, CustomStringConvertible,
  Sendable
{
  case nestedAnyViewButtonRebinds
  case nestedPanelButtonRebinds
  case conditionalAnyViewToggleRebinds
  case nestedPanelTextFieldKeyRebinds
  case nestedAnyViewSecureFieldPasteRebinds
  case panelTextEditorPasteRebinds
  case forEachStepperKeyRebinds
  case conditionalSliderKeyRebinds
  case forEachPickerKeyRebinds
  case nestedFocusScopeDefaultRebinds
  case focusedValueInsidePanelRebinds
  case keyPressNestedPanelRebinds
  case disabledKeyPressNestedNoLeak
  case nestedKeyCommandInnerRebindsAgain
  case nestedDropFalseBubblesToOuter
  case tapGestureInsidePanelRebinds
  case dragGestureNestedAnyViewRebinds
  case hoverNestedPanelBounded
  case hoverTapNestedAnyViewBounded
  case verticalScrollNestedPanelRebinds
  case disabledNestedScrollViewSkipsHandlers
  case preferenceObserverNestedPanelRebinds
  case onChangeNestedPanelRebinds
  case taskIDNestedPanelBounded
  case sheetSourceNestedPanelPrunesOverlay

  var description: String { rawValue }

  @MainActor
  func run() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("FrameworkStressAdditional", rawValue, "root"),
      size: .init(width: 110, height: 16)
    ) {
      FrameworkStressAdditionalFixture(additionalCase: self)
    }
    defer { harness.shutdown() }

    var expectedTotal = 0
    var maxCounts = FrameworkStressExpansionRegistryCounts(harness)

    for generation in 0..<iterationCount {
      let frame = try exercise(harness: harness, generation: generation)
      expectedTotal = expectedTotalAfterExercise(
        generation: generation,
        previous: expectedTotal
      )
      if let knownIssue = expectedFrameKnownIssueDescription(generation: generation) {
        withKnownIssue(Comment(stringLiteral: knownIssue)) {
          assertExpectedFrame(frame, generation: generation, expectedTotal: expectedTotal)
        }
      } else {
        assertExpectedFrame(frame, generation: generation, expectedTotal: expectedTotal)
      }

      if let knownIssue = expectedRegistrationKnownIssueDescription {
        withKnownIssue(Comment(stringLiteral: knownIssue)) {
          assertExpectedRegistrations(harness)
        }
      } else {
        assertExpectedRegistrations(harness)
      }

      maxCounts.observe(harness)

      let rebuilt = try harness.clickText("Rebuild Additional")
      #expect(rebuilt.contains("additional \(rawValue) generation \(generation + 1)"))
      maxCounts.observe(harness)
    }

    if let knownIssue = maxRegistrationKnownIssueDescription {
      withKnownIssue(Comment(stringLiteral: knownIssue)) {
        assertMaxRegistrations(maxCounts)
      }
    } else {
      assertMaxRegistrations(maxCounts)
    }
  }

  @MainActor
  private func exercise(
    harness: StressRuntimeHarness<FrameworkStressAdditionalFixture>,
    generation: Int
  ) throws -> String {
    switch self {
    case .nestedAnyViewButtonRebinds:
      return try harness.clickText("Nested AnyView Button")

    case .nestedPanelButtonRebinds:
      return try harness.clickText("Nested Panel Button")

    case .conditionalAnyViewToggleRebinds:
      return try harness.clickText("Conditional AnyView Toggle")

    case .nestedPanelTextFieldKeyRebinds:
      _ = try harness.focus(FrameworkStressAdditionalFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.character("x")))

    case .nestedAnyViewSecureFieldPasteRebinds:
      _ = try harness.focus(FrameworkStressAdditionalFixture.controlIdentity)
      return try harness.paste("secret-\(generation)")

    case .panelTextEditorPasteRebinds:
      _ = try harness.focus(FrameworkStressAdditionalFixture.controlIdentity)
      return try harness.paste("line-\(generation)\nnext")

    case .forEachStepperKeyRebinds,
      .conditionalSliderKeyRebinds:
      _ = try harness.focus(FrameworkStressAdditionalFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.arrowRight))

    case .forEachPickerKeyRebinds:
      _ = try harness.focus(FrameworkStressAdditionalFixture.controlIdentity)
      return try harness.pressKey(KeyPress(.arrowDown))

    case .nestedFocusScopeDefaultRebinds:
      return harness.frame

    case .focusedValueInsidePanelRebinds:
      return try harness.focus(FrameworkStressAdditionalFixture.focusIdentity)

    case .keyPressNestedPanelRebinds:
      _ = try harness.focus(FrameworkStressAdditionalFixture.focusIdentity)
      return try harness.pressKey(KeyPress(.character("k")))

    case .disabledKeyPressNestedNoLeak:
      return try harness.pressKey(KeyPress(.character("k")))

    case .nestedKeyCommandInnerRebindsAgain:
      _ = try harness.focus(FrameworkStressAdditionalFixture.focusIdentity)
      return try harness.pressKey(KeyPress(.character("i"), modifiers: .ctrl))

    case .nestedDropFalseBubblesToOuter:
      _ = try harness.focus(FrameworkStressAdditionalFixture.focusIdentity)
      return try harness.drop(paths: [DroppedPath("/tmp/additional-\(generation)")])

    case .tapGestureInsidePanelRebinds:
      return try harness.clickText("Panel Tap")

    case .dragGestureNestedAnyViewRebinds:
      let start = try #require(harness.point(forText: "Nested AnyView Drag"))
      return try harness.drag(from: start, to: Point(x: start.x + 5, y: start.y))

    case .hoverNestedPanelBounded:
      let point = try #require(harness.point(forText: "Nested Panel Hover"))
      _ = try harness.movePointer(to: point)
      return try harness.movePointer(to: Point(x: 109, y: 15))

    case .hoverTapNestedAnyViewBounded:
      let point = try #require(harness.point(forText: "Nested Hover Tap"))
      _ = try harness.movePointer(to: point)
      return try harness.click(point)

    case .verticalScrollNestedPanelRebinds:
      let point = try #require(harness.point(forText: "Additional VScroll.0"))
      return try harness.scrollPointer(at: point, deltaY: 1)

    case .disabledNestedScrollViewSkipsHandlers:
      return harness.frame

    case .preferenceObserverNestedPanelRebinds:
      return try harness.clickText("Additional Preference Signal")

    case .onChangeNestedPanelRebinds:
      return try harness.clickText("Additional Change Signal")

    case .taskIDNestedPanelBounded:
      return harness.frame

    case .sheetSourceNestedPanelPrunesOverlay:
      var frame = try harness.clickText("Open Additional Sheet")
      #expect(frame.contains("Additional sheet body \(generation)"))
      frame = try harness.clickText("Replace Sheet Source", chooseLast: true)
      #expect(!frame.contains("Additional sheet body"))
      return frame
    }
  }

  private func expectedTotalAfterExercise(
    generation: Int,
    previous: Int
  ) -> Int {
    switch self {
    case .nestedAnyViewButtonRebinds,
      .nestedPanelButtonRebinds,
      .keyPressNestedPanelRebinds,
      .nestedKeyCommandInnerRebindsAgain,
      .nestedDropFalseBubblesToOuter,
      .tapGestureInsidePanelRebinds,
      .dragGestureNestedAnyViewRebinds,
      .hoverTapNestedAnyViewBounded,
      .preferenceObserverNestedPanelRebinds,
      .onChangeNestedPanelRebinds:
      previous + generation + 1
    default:
      previous
    }
  }

  private func assertExpectedFrame(
    _ frame: String,
    generation: Int,
    expectedTotal: Int
  ) {
    #expect(frame.contains("additional \(rawValue) generation \(generation)"))
    #expect(frame.contains("total \(expectedTotal)"))

    switch self {
    case .conditionalAnyViewToggleRebinds:
      #expect(frame.contains("flag true"))
    case .nestedPanelTextFieldKeyRebinds:
      #expect(frame.contains("text x"))
    case .nestedAnyViewSecureFieldPasteRebinds:
      #expect(frame.contains("text secret-\(generation)"))
    case .panelTextEditorPasteRebinds:
      #expect(frame.contains("text line-\(generation)|next"))
    case .forEachStepperKeyRebinds,
      .conditionalSliderKeyRebinds:
      #expect(frame.contains("int 1"))
    case .forEachPickerKeyRebinds:
      #expect(frame.contains("selection b"))
    case .sheetSourceNestedPanelPrunesOverlay:
      #expect(frame.contains("sheet generation \(generation)"))
    default:
      break
    }
  }

  @MainActor
  private func assertExpectedRegistrations(
    _ harness: StressRuntimeHarness<FrameworkStressAdditionalFixture>
  ) {
    switch self {
    case .disabledKeyPressNestedNoLeak:
      #expect(harness.keyPressHandlerCount == 0)
    case .disabledNestedScrollViewSkipsHandlers:
      // The scroll position stays registered for programmatic commands
      // (STUI-1317); the interactive handlers do not.
      #expect(harness.keyPressHandlerCount == 0)
      #expect(harness.pointerHandlerCount == 0)
      #expect(harness.scrollPositionRegistrationCount == 1)
    case .focusedValueInsidePanelRebinds:
      #expect(harness.focusedValueRegistrationCount == 1)
      #expect(harness.focusRegionCount == 2)
    default:
      break
    }
  }

  private func assertMaxRegistrations(
    _ counts: FrameworkStressExpansionRegistryCounts
  ) {
    switch self {
    case .nestedAnyViewButtonRebinds,
      .nestedPanelButtonRebinds,
      .conditionalAnyViewToggleRebinds:
      #expect(counts.actions <= 2)

    case .nestedPanelTextFieldKeyRebinds,
      .nestedAnyViewSecureFieldPasteRebinds:
      #expect(counts.keyPressHandlers <= 1)
      #expect(counts.pasteHandlers <= 1)
      #expect(counts.focusRegions <= 2)

    case .panelTextEditorPasteRebinds:
      #expect(counts.keyPressHandlers <= 4)
      #expect(counts.pasteHandlers <= 1)
      #expect(counts.focusRegions <= 2)

    case .forEachStepperKeyRebinds:
      #expect(counts.keyPressHandlers <= 1)
      #expect(counts.pointerHandlers <= 6)
      #expect(counts.focusRegions <= 2)

    case .conditionalSliderKeyRebinds:
      #expect(counts.keyPressHandlers <= 1)
      #expect(counts.pointerHandlers <= 5)
      #expect(counts.focusRegions <= 2)

    case .forEachPickerKeyRebinds:
      #expect(counts.keyPressHandlers <= 1)
      #expect(counts.pointerHandlers <= 8)
      #expect(counts.focusRegions <= 2)

    case .nestedFocusScopeDefaultRebinds:
      #expect(counts.defaultFocusRegistrations <= 2)
      #expect(counts.focusRegions <= 2)

    case .focusedValueInsidePanelRebinds:
      #expect(counts.focusRegions <= 2)

    case .keyPressNestedPanelRebinds:
      #expect(counts.keyPressHandlers <= 1)
      #expect(counts.focusRegions <= 2)

    case .disabledKeyPressNestedNoLeak:
      #expect(counts.keyPressHandlers == 0)

    case .nestedKeyCommandInnerRebindsAgain:
      #expect(counts.keyCommands <= 2)
      #expect(counts.focusRegions <= 2)

    case .nestedDropFalseBubblesToOuter:
      #expect(counts.dropDestinations <= 2)
      #expect(counts.focusRegions <= 2)

    case .tapGestureInsidePanelRebinds,
      .dragGestureNestedAnyViewRebinds:
      #expect(counts.gestureRecognizers <= 1)
      #expect(counts.pointerHandlers <= 1)

    case .hoverNestedPanelBounded:
      #expect(counts.pointerHoverHandlers <= 1)

    case .hoverTapNestedAnyViewBounded:
      #expect(counts.pointerHoverHandlers <= 1)
      #expect(counts.gestureRecognizers <= 1)
      #expect(counts.pointerHandlers <= 1)

    case .verticalScrollNestedPanelRebinds:
      #expect(counts.keyPressHandlers <= 3)
      #expect(counts.pointerHandlers <= 3)
      #expect(counts.scrollPositions <= 1)

    case .disabledNestedScrollViewSkipsHandlers:
      // See the per-harness check: the position registration is bounded.
      #expect(counts.keyPressHandlers == 0)
      #expect(counts.pointerHandlers == 0)
      #expect(counts.scrollPositions <= 1)

    case .preferenceObserverNestedPanelRebinds:
      #expect(counts.preferenceObservers <= 1)
      #expect(counts.actions <= 2)

    case .onChangeNestedPanelRebinds:
      #expect(counts.lifecycleRegistrations <= 1)
      #expect(counts.actions <= 2)

    case .taskIDNestedPanelBounded:
      #expect(counts.activeTasks <= 1)
      #expect(counts.taskDescriptors <= 1)

    case .sheetSourceNestedPanelPrunesOverlay:
      #expect(counts.actions <= 2)
      #expect(counts.lifecycleRegistrations <= 4)
    }
  }

  private func expectedFrameKnownIssueDescription(generation: Int) -> String? {
    nil
  }

  private var expectedRegistrationKnownIssueDescription: String? {
    nil
  }

  private var maxRegistrationKnownIssueDescription: String? {
    nil
  }

  private var iterationCount: Int {
    switch self {
    case .taskIDNestedPanelBounded:
      8
    default:
      5
    }
  }
}

private enum FrameworkStressAdditionalFocusField: Hashable {
  case target
}

private enum FrameworkStressAdditionalPreferenceKey: PreferenceKey {
  static let defaultValue = 0

  static func reduce(value: inout Int, nextValue: () -> Int) {
    value = nextValue()
  }
}

private enum FrameworkStressAdditionalFocusedValueKey: FocusedValueKey {
  typealias Value = String
}

extension FocusedValues {
  fileprivate var frameworkStressAdditionalValue: String? {
    get { self[FrameworkStressAdditionalFocusedValueKey.self] }
    set { self[FrameworkStressAdditionalFocusedValueKey.self] = newValue }
  }
}

private struct FrameworkStressAdditionalTaskID: Equatable, Sendable {
  var generation: Int
}

private struct FrameworkStressAdditionalFixture: View {
  static let controlIdentity = testIdentity("FrameworkStressAdditional", "control")
  static let focusIdentity = testIdentity("FrameworkStressAdditional", "focus")
  static let scopeIdentity = testIdentity("FrameworkStressAdditional", "scope")
  static let nestedScopeIdentity = testIdentity("FrameworkStressAdditional", "nested")

  let additionalCase: FrameworkStressAdditionalCase

  @State private var generation = 0
  @State private var total = 0
  @State private var flag = false
  @State private var intValue = 0
  @State private var textValue = ""
  @State private var selection = "a"
  @State private var sheetPresented = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Rebuild Additional") {
        generation += 1
        flag = false
        intValue = 0
        textValue = ""
        selection = "a"
        sheetPresented = false
      }
      Text(
        """
        additional \(additionalCase.rawValue) generation \(generation) total \(total) \
        flag \(flag) int \(intValue) text \(displayText) selection \(selection)
        """
      )
      FrameworkStressAdditionalOwner(
        additionalCase: additionalCase,
        generation: generation,
        total: $total,
        flag: $flag,
        intValue: $intValue,
        textValue: $textValue,
        selection: $selection,
        sheetPresented: $sheetPresented
      )
      .id(testIdentity("FrameworkStressAdditional", "owner", "\(generation)"))
    }
    .frame(width: 110, height: 16, alignment: .topLeading)
  }

  private var displayText: String {
    textValue.isEmpty ? "empty" : textValue.replacingOccurrences(of: "\n", with: "|")
  }
}

private struct FrameworkStressAdditionalOwner: View {
  let additionalCase: FrameworkStressAdditionalCase
  let generation: Int
  @Binding var total: Int
  @Binding var flag: Bool
  @Binding var intValue: Int
  @Binding var textValue: String
  @Binding var selection: String
  @Binding var sheetPresented: Bool

  @Namespace private var namespace
  @FocusState private var focusedField: FrameworkStressAdditionalFocusField?

  var body: some View {
    switch additionalCase {
    case .nestedAnyViewButtonRebinds:
      AnyView(
        AnyView(
          Button("Nested AnyView Button") { total += generation + 1 }
            .id(FrameworkStressAdditionalFixture.controlIdentity)
        )
      )

    case .nestedPanelButtonRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Panel(id: FrameworkStressAdditionalFixture.nestedScopeIdentity) {
          Button("Nested Panel Button") { total += generation + 1 }
            .id(FrameworkStressAdditionalFixture.controlIdentity)
        }
      }

    case .conditionalAnyViewToggleRebinds:
      if generation.isMultiple(of: 2) {
        AnyView(
          Toggle("Conditional AnyView Toggle", isOn: $flag)
            .id(FrameworkStressAdditionalFixture.controlIdentity)
        )
      } else {
        AnyView(
          Toggle("Conditional AnyView Toggle", isOn: $flag)
            .id(FrameworkStressAdditionalFixture.controlIdentity)
        )
      }

    case .nestedPanelTextFieldKeyRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        TextField("Nested Panel TextField", text: $textValue)
          .id(FrameworkStressAdditionalFixture.controlIdentity)
          .textFieldStyle(.plain)
      }

    case .nestedAnyViewSecureFieldPasteRebinds:
      AnyView(
        Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
          SecureField("Nested AnyView SecureField", text: $textValue)
            .id(FrameworkStressAdditionalFixture.controlIdentity)
            .textFieldStyle(.plain)
        }
      )

    case .panelTextEditorPasteRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        TextEditor(text: $textValue)
          .id(FrameworkStressAdditionalFixture.controlIdentity)
          .frame(width: 30, height: 3, alignment: .leading)
      }

    case .forEachStepperKeyRebinds:
      ForEach(0..<1, id: \.self) { _ in
        Stepper("ForEach Stepper", value: $intValue, in: 0...999)
          .id(FrameworkStressAdditionalFixture.controlIdentity)
      }

    case .conditionalSliderKeyRebinds:
      if generation.isMultiple(of: 2) {
        Slider("Conditional Slider", value: $intValue, in: 0...999)
          .id(FrameworkStressAdditionalFixture.controlIdentity)
      } else {
        Slider("Conditional Slider", value: $intValue, in: 0...999)
          .id(FrameworkStressAdditionalFixture.controlIdentity)
      }

    case .forEachPickerKeyRebinds:
      ForEach(0..<1, id: \.self) { _ in
        Picker("ForEach Picker", selection: $selection) {
          Text("Option A").tag("a")
          Text("Option B").tag("b")
          Text("Option C").tag("c")
        }
        .id(FrameworkStressAdditionalFixture.controlIdentity)
      }

    case .nestedFocusScopeDefaultRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Text("Additional Default Focus")
          .id(FrameworkStressAdditionalFixture.focusIdentity)
          .focusable()
          .focused($focusedField, equals: .target)
          .prefersDefaultFocus(in: namespace)
      }
      .focusScope(namespace)

    case .focusedValueInsidePanelRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Text("Additional Focused Value")
          .id(FrameworkStressAdditionalFixture.focusIdentity)
          .focusable()
          .focusedValue(
            \.frameworkStressAdditionalValue,
            "additional focused \(generation)"
          )
      }

    case .keyPressNestedPanelRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Text("Nested Panel Key Press")
          .id(FrameworkStressAdditionalFixture.focusIdentity)
          .focusable()
          .onKeyPress(.character("k")) { _ in
            total += generation + 1
            return .handled
          }
      }

    case .disabledKeyPressNestedNoLeak:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Text("Disabled Nested Key Press")
          .id(FrameworkStressAdditionalFixture.focusIdentity)
          .focusable()
          .onKeyPress(.character("k")) { _ in
            total += generation + 1
            return .handled
          }
      }
      .disabled(true)

    case .nestedKeyCommandInnerRebindsAgain:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Panel(id: FrameworkStressAdditionalFixture.nestedScopeIdentity) {
          Text("Additional Command Focus")
            .id(FrameworkStressAdditionalFixture.focusIdentity)
            .focusable()
        }
        .keyCommand("Additional Inner", key: .character("i"), modifiers: .ctrl) {
          total += generation + 1
        }
      }
      .keyCommand("Additional Outer", key: .character("o"), modifiers: .ctrl) {}

    case .nestedDropFalseBubblesToOuter:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Panel(id: FrameworkStressAdditionalFixture.nestedScopeIdentity) {
          Text("Additional Drop Focus")
            .id(FrameworkStressAdditionalFixture.focusIdentity)
            .focusable()
        }
        .dropDestination { _ in false }
      }
      .dropDestination { paths in
        total += paths.count * (generation + 1)
        return true
      }

    case .tapGestureInsidePanelRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Text("Panel Tap")
          .id(FrameworkStressAdditionalFixture.controlIdentity)
          .frame(width: 24, height: 1, alignment: .leading)
          .onTapGesture { total += generation + 1 }
      }

    case .dragGestureNestedAnyViewRebinds:
      AnyView(
        Text("Nested AnyView Drag")
          .id(FrameworkStressAdditionalFixture.controlIdentity)
          .frame(width: 30, height: 1, alignment: .leading)
          .gesture(
            DragGesture()
              .onEnded { _ in total += generation + 1 }
          )
      )

    case .hoverNestedPanelBounded:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Text("Nested Panel Hover")
          .id(FrameworkStressAdditionalFixture.controlIdentity)
          .frame(width: 26, height: 1, alignment: .leading)
          .onPointerHover { _ in }
      }

    case .hoverTapNestedAnyViewBounded:
      AnyView(
        Text("Nested Hover Tap")
          .id(FrameworkStressAdditionalFixture.controlIdentity)
          .frame(width: 26, height: 1, alignment: .leading)
          .onPointerHover { _ in }
          .onTapGesture { total += generation + 1 }
      )

    case .verticalScrollNestedPanelRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<10, id: \.self) { row in
              Text("Additional VScroll.\(row)")
            }
          }
        }
        .id(FrameworkStressAdditionalFixture.controlIdentity)
        .frame(width: 34, height: 4, alignment: .topLeading)
      }

    case .disabledNestedScrollViewSkipsHandlers:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<10, id: \.self) { row in
              Text("Disabled Additional VScroll.\(row)")
            }
          }
        }
        .id(FrameworkStressAdditionalFixture.controlIdentity)
        .frame(width: 34, height: 4, alignment: .topLeading)
      }
      .disabled(true)

    case .preferenceObserverNestedPanelRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        VStack(alignment: .leading, spacing: 0) {
          Button("Additional Preference Signal") { intValue = generation + 1 }
            .id(testIdentity("FrameworkStressAdditional", "preferenceSignal"))
          Text("Additional Preference Source \(intValue)")
            .id(testIdentity("FrameworkStressAdditional", "preferenceSource"))
            .preference(key: FrameworkStressAdditionalPreferenceKey.self, value: intValue)
            .onPreferenceChange(FrameworkStressAdditionalPreferenceKey.self) { value in
              total += value
            }
        }
      }

    case .onChangeNestedPanelRebinds:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        VStack(alignment: .leading, spacing: 0) {
          Button("Additional Change Signal") { intValue = generation + 1 }
            .id(testIdentity("FrameworkStressAdditional", "changeSignal"))
          Text("Additional Change Source \(intValue)")
            .id(testIdentity("FrameworkStressAdditional", "changeSource"))
            .onChange(of: intValue) { _, newValue in
              total += newValue
            }
        }
      }

    case .taskIDNestedPanelBounded:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        Text("Additional Task Owner")
          .task(id: FrameworkStressAdditionalTaskID(generation: generation)) {
            await suspendUntilCancelled()
          }
      }

    case .sheetSourceNestedPanelPrunesOverlay:
      Panel(id: FrameworkStressAdditionalFixture.scopeIdentity) {
        VStack(alignment: .leading, spacing: 0) {
          Text("sheet generation \(generation)")
          Button("Open Additional Sheet") { sheetPresented = true }
            .sheet("Additional Sheet", isPresented: $sheetPresented) {
              VStack(alignment: .leading, spacing: 0) {
                Text("Additional sheet body \(generation)")
                Button("Replace Sheet Source") {
                  sheetPresented = false
                }
              }
              .onAppear {}
              .onDisappear {}
            }
        }
      }
    }
  }
}

private struct NavigationSourcePruningStressFixture: View {
  @State private var sourceVersion = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Nav epoch \(sourceVersion + 1)")
      NavigationSourcePruningOwner(version: sourceVersion) {
        sourceVersion += 1
      }
      .id("navigation-source-\(sourceVersion)")
    }
    .frame(width: 58, height: 12, alignment: .topLeading)
  }
}

private struct NavigationSourcePruningOwner: View {
  let version: Int
  let replaceSource: @MainActor () -> Void

  @State private var detailPresented = false

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 0) {
        Text("Nav owner \(version)")
          .onAppear {}
          .onDisappear {}
        Button("Show Detail") { detailPresented = true }
      }
      .navigationDestination(isPresented: $detailPresented) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Detail body v\(version)")
          Button("Replace Navigation Source") { replaceSource() }
        }
        .onAppear {}
        .onDisappear {}
      }
    }
  }
}

private enum FocusOwnerReplacementField: Hashable {
  case primary
  case preferred
}

private struct FocusOwnerReplacementStressFixture: View {
  @State private var generation = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Replace Focus Owner") { generation += 1 }
      Text("focus owner generation \(generation)")
      FocusOwnerReplacementOwner(generation: generation)
        .id("focus-owner-\(generation)")
    }
    .frame(width: 62, height: 10, alignment: .topLeading)
  }
}

private struct FocusOwnerReplacementOwner: View {
  @Namespace private var namespace
  @FocusState private var focusedField: FocusOwnerReplacementField?

  let generation: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Primary Focus \(generation)") {}
        .id(testIdentity("FocusOwnerReplacement", "\(generation)", "primary"))
        .focused($focusedField, equals: .primary)
      Button("Preferred Focus \(generation)") {}
        .id(testIdentity("FocusOwnerReplacement", "\(generation)", "preferred"))
        .focused($focusedField, equals: .preferred)
        .prefersDefaultFocus(in: namespace)
    }
    .focusScope(namespace)
    .onAppear {}
    .onDisappear {}
  }
}

private enum PreferenceObserverStressKey: PreferenceKey {
  static let defaultValue = 0

  static func reduce(value: inout Int, nextValue: () -> Int) {
    value = nextValue()
  }
}

private struct PreferenceObserverChurnStressFixture: View {
  @State private var generation = 0
  @State private var firstTotal = 0
  @State private var secondTotal = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Advance Preference Owner") { generation += 1 }
      Text("preference generation \(generation)")
      Text("preference totals first \(firstTotal) second \(secondTotal)")
      PreferenceObserverChurnOwner(
        generation: generation,
        onFirst: { firstTotal += $0 },
        onSecond: { secondTotal += $0 }
      )
      .id("preference-owner-\(generation)")
    }
    .frame(width: 66, height: 8, alignment: .topLeading)
  }
}

private struct PreferenceObserverChurnOwner: View {
  let generation: Int
  let onFirst: @MainActor (Int) -> Void
  let onSecond: @MainActor (Int) -> Void

  var body: some View {
    Text("Preference Source \(generation)")
      .preference(key: PreferenceObserverStressKey.self, value: generation)
      .onPreferenceChange(PreferenceObserverStressKey.self) { value in
        onFirst(value)
      }
      .onPreferenceChange(PreferenceObserverStressKey.self) { value in
        onSecond(value)
      }
      .onAppear {}
      .onDisappear {}
  }
}

private struct TerminationHandlerChurnStressFixture: View {
  @State private var generation = 0
  @State private var firstTotal = 0
  @State private var secondTotal = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Advance Termination Owner") { generation += 1 }
      Text("termination generation \(generation) first \(firstTotal) second \(secondTotal)")
      TerminationHandlerChurnOwner(
        generation: generation,
        onFirst: { firstTotal += generation + 1 },
        onSecond: { secondTotal += generation + 1 }
      )
      .id("termination-owner-\(generation)")
    }
    .frame(width: 72, height: 8, alignment: .topLeading)
  }
}

private struct TerminationHandlerChurnOwner: View {
  let generation: Int
  let onFirst: @MainActor () -> Void
  let onSecond: @MainActor () -> Void

  var body: some View {
    Text("Termination Owner \(generation)")
      .onTerminationRequest { _ in
        onFirst()
        return .allow
      }
      .onTerminationRequest { _ in
        onSecond()
        return .allow
      }
      .onAppear {}
      .onDisappear {}
  }
}

private struct LifecycleHandlerChurnStressFixture: View {
  @State private var generation = 0
  @State private var firstAppearTotal = 0
  @State private var secondAppearTotal = 0
  @State private var firstDisappearTotal = 0
  @State private var secondDisappearTotal = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Advance Lifecycle Owner") { generation += 1 }
      Text(
        """
        lifecycle generation \(generation) appear first \(firstAppearTotal) \
        second \(secondAppearTotal) disappear first \(firstDisappearTotal) \
        second \(secondDisappearTotal)
        """
      )
      LifecycleHandlerChurnOwner(
        generation: generation,
        onFirstAppear: { firstAppearTotal += $0 + 1 },
        onSecondAppear: { secondAppearTotal += $0 + 1 },
        onFirstDisappear: { firstDisappearTotal += $0 + 1 },
        onSecondDisappear: { secondDisappearTotal += $0 + 1 }
      )
      .id("lifecycle-owner-\(generation)")
    }
    .frame(width: 82, height: 8, alignment: .topLeading)
  }
}

private struct LifecycleHandlerChurnOwner: View {
  let generation: Int
  let onFirstAppear: @MainActor (Int) -> Void
  let onSecondAppear: @MainActor (Int) -> Void
  let onFirstDisappear: @MainActor (Int) -> Void
  let onSecondDisappear: @MainActor (Int) -> Void

  var body: some View {
    Text("Lifecycle Owner \(generation)")
      .onAppear { onFirstAppear(generation) }
      .onAppear { onSecondAppear(generation) }
      .onDisappear { onFirstDisappear(generation) }
      .onDisappear { onSecondDisappear(generation) }
  }
}

private struct ChangeHandlerChurnStressFixture: View {
  @State private var generation = 0
  @State private var value = 0
  @State private var firstTotal = 0
  @State private var secondTotal = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Bump Change Value") { value += 1 }
      Button("Recreate Change Owner") { generation += 1 }
      Text(
        """
        change generation \(generation) value \(value) first \(firstTotal) \
        second \(secondTotal)
        """
      )
      ChangeHandlerChurnOwner(
        generation: generation,
        value: value,
        onFirst: { firstTotal += $0 },
        onSecond: { secondTotal += $0 }
      )
      .id("change-owner-\(generation)")
    }
    .frame(width: 86, height: 8, alignment: .topLeading)
  }
}

private struct ChangeHandlerChurnOwner: View {
  let generation: Int
  let value: Int
  let onFirst: @MainActor (Int) -> Void
  let onSecond: @MainActor (Int) -> Void

  var body: some View {
    Text("Change Owner \(generation) value \(value)")
      .onChange(of: value) { _, newValue in
        onFirst(newValue)
      }
      .onChange(of: value) { _, newValue in
        onSecond(newValue)
      }
  }
}

private struct ScrollFocusRevealPruningStressFixture: View {
  @State private var generation = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("scroll owner generation \(generation)")
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          Button("Replace Scroll Owner") { generation += 1 }
          Text("Scroll Replace \(generation)")
          ForEach(0..<18, id: \.self) { row in
            Text("scroll row \(generation).\(row)")
          }
        }
      }
      .id("scroll-owner-\(generation)")
      .frame(width: 54, height: 6, alignment: .topLeading)
    }
    .frame(width: 54, height: 8, alignment: .topLeading)
  }
}

private struct KeyPressHandlerChurnStressFixture: View {
  @State private var generation = 0
  @State private var kTotal = 0
  @State private var lTotal = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Replace Key Owner") { generation += 1 }
      Text("key owner generation \(generation)")
      Text("key totals k \(kTotal) l \(lTotal)")
      KeyPressHandlerChurnOwner(
        generation: generation,
        onK: { kTotal += generation + 1 },
        onL: { lTotal += generation + 1 }
      )
      .id("key-owner-\(generation)")
    }
    .frame(width: 62, height: 8, alignment: .topLeading)
  }
}

private struct KeyPressHandlerChurnOwner: View {
  let generation: Int
  let onK: @MainActor () -> Void
  let onL: @MainActor () -> Void

  var body: some View {
    Text("Key Target \(generation)")
      .focusable()
      .onKeyPress(.character("k")) { _ in
        onK()
        return .handled
      }
      .onKeyPress(.character("l")) { _ in
        onL()
        return .handled
      }
      .onAppear {}
      .onDisappear {}
  }
}

private struct TextInputPasteHandlerChurnStressFixture: View {
  static let fieldIdentity = testIdentity("TextInputPasteHandlerChurn", "field")

  @State private var generation = 0
  @State private var text = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Rebuild Text Input") {
        generation += 1
        text = ""
      }
      Text("text input generation \(generation) value \(text.isEmpty ? "empty" : text)")
      TextInputPasteHandlerChurnOwner(generation: generation, text: $text)
        .id(testIdentity("TextInputPasteHandlerChurn", "owner", "\(generation)"))
    }
    .frame(width: 70, height: 8, alignment: .topLeading)
  }
}

private struct TextInputPasteHandlerChurnOwner: View {
  let generation: Int
  @Binding var text: String

  var body: some View {
    TextField("Paste Target \(generation)", text: $text)
      .id(TextInputPasteHandlerChurnStressFixture.fieldIdentity)
      .textFieldStyle(.plain)
      .onAppear {}
      .onDisappear {}
  }
}

private enum FocusedValueDescendantChurnKey: FocusedValueKey {
  typealias Value = String
}

extension FocusedValues {
  fileprivate var focusedValueDescendantChurnValue: String? {
    get { self[FocusedValueDescendantChurnKey.self] }
    set { self[FocusedValueDescendantChurnKey.self] = newValue }
  }
}

private struct FocusedValueDescendantChurnStressFixture: View {
  @State private var generation = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Advance Focused Descendant") { generation += 1 }
      Text("focused value generation \(generation)")
      FocusedValueDescendantChurnOwner(generation: generation)
        .id(testIdentity("FocusedValueDescendantChurn", "owner"))
        .focusedValue(
          \.focusedValueDescendantChurnValue,
          "focused value \(generation)"
        )
    }
    .frame(width: 70, height: 8, alignment: .topLeading)
  }
}

private struct FocusedValueDescendantChurnOwner: View {
  let generation: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Focused Value Owner")
      Text("Focused Descendant \(generation)")
        .id(testIdentity("FocusedValueDescendantChurn", "descendant", "\(generation)"))
        .focusable()
    }
  }
}

private enum FocusedBindingChurnKey: FocusedValueKey {
  typealias Value = Binding<Int>
}

extension FocusedValues {
  fileprivate var focusedBindingChurnValue: Binding<Int>? {
    get { self[FocusedBindingChurnKey.self] }
    set { self[FocusedBindingChurnKey.self] = newValue }
  }
}

private struct FocusedBindingChurnStressFixture: View {
  @State private var generation = 0
  @State private var first = 0
  @State private var second = 100
  @FocusedBinding(\.focusedBindingChurnValue) private var focusedNumber

  var body: some View {
    Panel(id: testIdentity("FocusedBindingChurn", "panel")) {
      VStack(alignment: .leading, spacing: 0) {
        Text(
          """
          focused binding generation \(generation) value \
          \(focusedNumber.map(String.init) ?? "none")
          """
        )
        Button("Rebuild Focused Binding Owner") { generation += 1 }
        FocusedBindingChurnOwner(
          generation: generation,
          first: $first,
          second: $second
        )
        .id(testIdentity("FocusedBindingChurn", "owner", "\(generation)"))
      }
    }
    .keyCommand("Increment focused binding", key: .character("i"), modifiers: .ctrl) {
      if let focusedNumber {
        self.focusedNumber = focusedNumber + generation + 1
      }
    }
    .frame(width: 82, height: 10, alignment: .topLeading)
  }
}

private struct FocusedBindingChurnOwner: View {
  let generation: Int
  @Binding var first: Int
  @Binding var second: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Focused Binding First \(generation) \(first)") {}
        .id(testIdentity("FocusedBindingChurn", "first", "\(generation)"))
        .focusedValue(\.focusedBindingChurnValue, $first)
      Button("Focused Binding Second \(generation) \(second)") {}
        .id(testIdentity("FocusedBindingChurn", "second", "\(generation)"))
        .focusedValue(\.focusedBindingChurnValue, $second)
    }
  }
}

private struct KeyCommandScopeChurnStressFixture: View {
  @State private var generation = 0
  @State private var outerTotal = 0
  @State private var innerTotal = 0

  var body: some View {
    Panel(id: testIdentity("KeyCommandScopeChurn", "outer")) {
      VStack(alignment: .leading, spacing: 0) {
        Text("command generation \(generation) outer \(outerTotal) inner \(innerTotal)")
        Button("Rebuild Command Scope") { generation += 1 }
        Panel(id: testIdentity("KeyCommandScopeChurn", "inner", "\(generation)")) {
          Text("Command Focus \(generation)")
            .focusable()
        }
        .keyCommand("Inner save", key: .character("s"), modifiers: .ctrl) {
          innerTotal += generation + 1
        }
      }
    }
    .keyCommand("Outer save", key: .character("s"), modifiers: .ctrl) {
      outerTotal += generation + 1
    }
    .frame(width: 72, height: 10, alignment: .topLeading)
  }
}

private struct DropDestinationScopeChurnStressFixture: View {
  @State private var generation = 0
  @State private var outerTotal = 0
  @State private var innerTotal = 0

  var body: some View {
    Panel(id: testIdentity("DropDestinationScopeChurn", "outer")) {
      VStack(alignment: .leading, spacing: 0) {
        Text("drop generation \(generation) outer \(outerTotal) inner \(innerTotal)")
        Button("Rebuild Drop Scope") { generation += 1 }
        Panel(id: testIdentity("DropDestinationScopeChurn", "inner", "\(generation)")) {
          Text("Drop Focus \(generation)")
            .focusable()
        }
        .dropDestination { paths in
          innerTotal += paths.count * (generation + 1)
          return true
        }
      }
    }
    .dropDestination { paths in
      outerTotal += paths.count * (generation + 1)
      return true
    }
    .frame(width: 72, height: 10, alignment: .topLeading)
  }
}

private struct MultipleTaskModifierStressFixture: View {
  @State private var generation = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("Cycle Multi Tasks") { generation += 1 }
      Text("multi-task generation \(generation)")
        .id("multi-task-\(generation % 7)")
        .task(id: MultipleTaskModifierStressID(slot: "first", generation: generation)) {
          await suspendUntilCancelled()
        }
        .task(id: MultipleTaskModifierStressID(slot: "second", generation: generation)) {
          await suspendUntilCancelled()
        }
    }
    .frame(width: 54, height: 8, alignment: .topLeading)
  }
}

private struct MultipleTaskModifierStressID: Equatable, Sendable {
  var slot: String
  var generation: Int
}

@MainActor
final class StressRuntimeHarness<Content: View> {
  private let terminal: StressRecordingHost
  let runLoop: SwiftTUIRuntime.RunLoop<Int, Content>
  private let rootIdentity: Identity
  private var renderedFrames = 0
  private var didShutdown = false

  init(
    rootIdentity: Identity,
    size: CellSize,
    // Drag-to-pan and the scroll-takeover threshold are host-declared (see
    // `PointerInputCapabilities.supportsScrollPanning`), so a scenario that
    // exercises either has to say it is running on a touch-style host.
    pointerInputCapabilities: PointerInputCapabilities = .cellOnly,
    // Production parity for frames after the first: `RunLoop.run` turns
    // selective dirty evaluation on once the initial frame has established
    // the tree and its evaluators, so a state write's own frame is the run
    // loop's dirty-frontier frame. Off, every later frame here is a full
    // root evaluation and selective-only symptoms cannot be reproduced —
    // the lone-`ForEach`-element `Group` re-nesting showed in the counter
    // demo's run loop but never in this harness (org task T170). The
    // default since org task T173 closed: flipping it exposed six
    // selective-path defect classes, all fixed and pinned
    // (`SelectivePreferenceRippleTests`, `SelectiveServedHostParityTests`):
    // preference consumers above the frontier, snapshot rebuilds erasing
    // body preferences and parent-authored child decorations, scoped
    // registration publication beneath an exact-`.id` host, gesture
    // dispatch through a discarded frame draft, and a frontier re-run
    // dropping the enclosing entity route (an exact `.id` beneath a
    // replaced `.id` owner changed entity on its focus frame). Pass `false`
    // only for a scenario that deliberately measures root-frame behavior.
    selectiveEvaluation: Bool = true,
    @ViewBuilder content: @escaping () -> Content
  ) throws {
    let terminal = StressRecordingHost(
      surfaceSize: size,
      pointerInputCapabilities: pointerInputCapabilities
    )
    let scheduler = FrameScheduler()
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = SwiftTUIRuntime.RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      inputReader: StressEmptyKeyReader(),
      signalReader: StressEmptySignalReader(),
      scheduler: scheduler,
      stateContainer: StateContainer(initialState: 0, invalidationIdentities: [rootIdentity]),
      focusTracker: focusTracker,
      proposal: .init(width: size.width, height: size.height),
      viewBuilder: { _, _ in content() }
    )
    focusTracker.invalidator = scheduler
    self.terminal = terminal
    self.runLoop = runLoop
    self.rootIdentity = rootIdentity

    scheduler.requestInvalidation(of: [rootIdentity])
    _ = try render()
    if selectiveEvaluation {
      runLoop.renderer.enableSelectiveEvaluation()
    }
  }

  var frame: String {
    terminal.frames.last ?? ""
  }

  var activeTaskCount: Int {
    runLoop.lifecycleCoordinator.activeTaskCount
  }

  var activeTaskDescriptorCount: Int {
    runLoop.lifecycleCoordinator.activeTaskDescriptors.values.reduce(0) {
      $0 + $1.count
    }
  }

  var lifecycleRegistrationCount: Int {
    let snapshot = runLoop.localLifecycleRegistry.snapshot()
    return snapshot.appearRegistrations.count
      + snapshot.disappearRegistrations.count
      + snapshot.changeRegistrations.count
  }

  var actionRegistrationCount: Int {
    runLoop.localActionRegistry.snapshot().count
  }

  var pointerHandlerCount: Int {
    runLoop.localPointerHandlerRegistry.snapshot().count
  }

  var pointerHoverHandlerCount: Int {
    runLoop.localPointerHandlerRegistry.snapshotHover().values.reduce(0) { $0 + $1.count }
  }

  var gestureRecognizerCount: Int {
    runLoop.localGestureRegistry.snapshot().count
  }

  var gestureStateBindingCount: Int {
    runLoop.localGestureStateRegistry.snapshot().values.reduce(0) { count, bindings in
      count + bindings.count
    }
  }

  var defaultFocusRegistrationCount: Int {
    let snapshot = runLoop.localDefaultFocusRegistry.snapshot()
    return snapshot.scopes.count + snapshot.candidates.count
  }

  var focusBindingRegistrationCount: Int {
    runLoop.localFocusBindingRegistry.snapshot().count
  }

  var focusRegionCount: Int {
    runLoop.focusTracker.focusRegions.count
  }

  var focusModalRestorationStackCount: Int {
    runLoop.focusTracker.modalRestorationDepth
  }

  var preferenceObservationRegistrationCount: Int {
    runLoop.localPreferenceObservationRegistry.snapshot().count
  }

  var terminationHandlerCount: Int {
    runLoop.localTerminationRegistry.snapshot().values.reduce(0) {
      count,
      handlers in
      count + handlers.count
    }
  }

  var keyPressHandlerCount: Int {
    runLoop.localKeyHandlerRegistry.snapshotKeyPressHandlers().values.reduce(0) {
      count,
      handlers in
      count + handlers.count
    }
  }

  var pasteHandlerCount: Int {
    runLoop.localKeyHandlerRegistry.snapshotPasteHandlers().values.reduce(0) {
      count,
      handlers in
      count + handlers.count
    }
  }

  var focusedValueRegistrationCount: Int {
    runLoop.localFocusedValuesRegistry.snapshot().count
  }

  var focusedValueDescendantIdentityCount: Int {
    runLoop.localFocusedValuesRegistry.snapshot().reduce(0) { count, registration in
      count + registration.descendantIdentities.count
    }
  }

  var keyCommandRegistrationCount: Int {
    runLoop.commandRegistry.snapshot().keyCommandsByScope.values.reduce(0) {
      count,
      commands in
      count + commands.count
    }
  }

  var dropDestinationRegistrationCount: Int {
    runLoop.dropDestinationRegistry.snapshot().handlersByScope.count
  }

  var scrollPositionRegistrationCount: Int {
    runLoop.localScrollPositionRegistry.snapshot().count
  }

  var scrollRevealAnchorCount: Int {
    runLoop.localScrollPositionRegistry.revealAnchorCount
  }

  func shutdown() {
    guard !didShutdown else {
      return
    }
    didShutdown = true
    runLoop.lifecycleCoordinator.shutdown()
  }

  /// Renders after a mutation the graph cannot see: a probe box the fixture
  /// reads is an ordinary class property, so writing it invalidates nothing.
  /// Requesting the root's invalidation makes the observing render explicit
  /// instead of depending on a frame some earlier interaction left pending.
  ///
  /// Root invalidation disables selective evaluation for that frame
  /// (`FrameResolveState.selectiveEvaluationDecision`, `.rootInvalidated`),
  /// so this always renders a full root evaluation even on a harness created
  /// with `selectiveEvaluation: true`. After a `@State` write — which
  /// schedules its own frame — use `render()` instead: on such a harness
  /// that frame is the run loop's selective dirty-frontier frame, the shape
  /// production renders.
  @discardableResult
  func renderAfterExternalMutation() throws -> String {
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    return try render()
  }

  @discardableResult
  func render() throws -> String {
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)
    return try #require(terminal.frames.last)
  }

  func point(forText text: String, chooseLast: Bool = false) -> Point? {
    terminal.centerOfText(text, chooseLast: chooseLast)
  }

  @discardableResult
  func clickText(_ label: String, chooseLast: Bool = false) throws -> String {
    let point = try #require(
      terminal.centerOfText(label, chooseLast: chooseLast),
      "could not find '\(label)' in frame:\n\(frame)"
    )
    return try click(point)
  }

  @discardableResult
  func click(_ point: Point) throws -> String {
    #expect(
      runLoop.handle(
        RuntimeEvent.input(InputEvent.mouse(.init(kind: .down(.primary), location: point)))
      ) == nil
    )
    _ = try render()
    #expect(
      runLoop.handle(
        RuntimeEvent.input(InputEvent.mouse(.init(kind: .up(.primary), location: point)))
      ) == nil
    )
    return try render()
  }

  @discardableResult
  func pressKey(_ keyPress: KeyPress) throws -> String {
    #expect(runLoop.handleKeyPress(keyPress) == nil)
    return try render()
  }

  @discardableResult
  func paste(_ content: String) throws -> String {
    runLoop.handlePaste(PasteEvent(content: content))
    return try render()
  }

  @discardableResult
  func focus(_ identity: Identity) throws -> String {
    let changed = runLoop.focusTracker.setFocus(to: identity)
    #expect(changed || runLoop.focusTracker.currentFocusIdentity == identity)
    return try render()
  }

  @discardableResult
  func focusText(_ label: String, chooseLast: Bool = false) throws -> String {
    try focus(focusIdentity(forText: label, chooseLast: chooseLast))
  }

  func focusIdentity(forText label: String, chooseLast: Bool = false) throws -> Identity {
    let point = try #require(
      terminal.centerOfText(label, chooseLast: chooseLast),
      "could not find focus target '\(label)' in frame:\n\(frame)"
    )
    let region = try #require(
      runLoop.focusTracker.focusRegions.last(where: { $0.rect.contains(point.containingCell) }),
      "could not find a focus region containing '\(label)' at \(point)"
    )
    return region.identity
  }

  @discardableResult
  func requestTermination(
    _ exitReason: RunLoopExitReason
  ) throws -> (disposition: TerminationDisposition, frame: String) {
    let disposition = runLoop.terminationDisposition(for: exitReason)
    return (disposition, try render())
  }

  @discardableResult
  func drop(paths: [DroppedPath], context: DropContext = .init()) throws -> String {
    #expect(
      runLoop.handle(
        RuntimeEvent.input(.drop(paths: paths, context: context))
      ) == nil
    )
    return try render()
  }

  @discardableResult
  func drag(from start: Point, to end: Point) throws -> String {
    _ = try sendMouse(.down(.primary), at: start)
    _ = try sendMouse(.dragged(.primary), at: end)
    return try sendMouse(.up(.primary), at: end)
  }

  @discardableResult
  func movePointer(to point: Point) throws -> String {
    try sendMouse(.moved, at: point)
  }

  @discardableResult
  func scrollPointer(at point: Point, deltaX: Int = 0, deltaY: Int) throws -> String {
    try sendMouse(.scrolled(deltaX: deltaX, deltaY: deltaY), at: point)
  }

  @discardableResult
  func sendMouse(_ kind: MouseEvent.Kind, at point: Point) throws -> String {
    #expect(
      runLoop.handle(
        RuntimeEvent.input(InputEvent.mouse(.init(kind: kind, location: point)))
      ) == nil
    )
    return try render()
  }

}

private final class StressRecordingHost: PresentationSurface {
  let surfaceSize: CellSize
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  /// Defaults to the terminal paradigm; direct-manipulation scenarios pass a
  /// touch-style declaration so the scroll body claims drags at all.
  let pointerInputCapabilities: PointerInputCapabilities
  private(set) var frames: [String] = []
  private var lastPresentedSurface: RasterSurface?

  init(
    surfaceSize: CellSize,
    pointerInputCapabilities: PointerInputCapabilities = .cellOnly
  ) {
    self.surfaceSize = surfaceSize
    self.pointerInputCapabilities = pointerInputCapabilities
  }

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> TerminalPresentationMetrics {
    let rendered = TerminalSurfaceRenderer(capabilityProfile: capabilityProfile).render(surface)
    // CRLF is one Character; strip the carriage-return scalar, not a grapheme.
    frames.append(String(String.UnicodeScalarView(rendered.unicodeScalars.filter { $0 != "\r" })))
    lastPresentedSurface = surface
    return .init(
      bytesWritten: 0,
      linesTouched: surface.size.height,
      cellsChanged: surface.size.width * surface.size.height,
      strategy: .fullRepaint
    )
  }

  func write(_ output: String) throws {
    frames.append(String(String.UnicodeScalarView(output.unicodeScalars.filter { $0 != "\r" })))
  }

  func centerOfText(_ target: String, chooseLast: Bool = false) -> Point? {
    guard let surface = lastPresentedSurface else {
      return nil
    }

    let rows = chooseLast ? Array(surface.lines.indices.reversed()) : Array(surface.lines.indices)
    for row in rows {
      let line = surface.lines[row]
      let options: String.CompareOptions = chooseLast ? .backwards : []
      guard let range = line.range(of: target, options: options) else {
        continue
      }
      let column = line.distance(from: line.startIndex, to: range.lowerBound)
      return Point(CellPoint(x: column + target.count / 2, y: row))
    }
    return nil
  }
}

private final class StressEmptyKeyReader: InputReading {
  func events() -> AsyncStream<KeyPress> {
    AsyncStream { $0.finish() }
  }
}

private final class StressEmptySignalReader: SignalReading {
  func events() -> AsyncStream<String> {
    AsyncStream { $0.finish() }
  }
}
