import Testing

@testable import SwiftTUICore
@testable import SwiftTUIViews

/// F136 — the silent-default ambient-scope class.
///
/// `@Environment` reads resolve through the `EnvironmentValuesStorage`
/// task-local; when it is unbound the wrapper silently produces
/// `EnvironmentValues()` defaults. Outside any scene that is the documented
/// behavior, but *inside* an authoring/dispatch scope it is the observable
/// signature of a capture seam that failed to establish the
/// registration-time environment (the "`@Environment` in action closures
/// sees DEFAULTS" bug family). These suites pin the two halves of the
/// contract: the probe counter on in-scope fallback reads, and the
/// capture-preference orders of the four `HandlerDescriptorIntake`
/// initializers that exist to prevent the class.
@MainActor
@Suite("Ambient environment fallback probe", .serialized)
struct AmbientEnvironmentFallbackProbeTests {
  private func makeStateOwnerScope(_ name: String) -> StateOwnerScope {
    StateOwnerScope(
      viewIdentity: Identity(components: [IdentityComponent(rawValue: name)]),
      focusedValues: FocusedValues()
    )
  }

  @Test("an @Environment read inside a dispatch scope without environment counts")
  func inScopeFallbackReadCounts() {
    let snapshot = ImperativeStateOwnerScopeSnapshot(makeStateOwnerScope("owner"))
    #expect(snapshot?.environmentValues == nil)

    let baseline = SoundnessProbeConfiguration.ambientEnvironmentFallbackReadCount
    let traceEnabled = SoundnessProbeConfiguration.isTraceEnabled
    let detail = SoundnessProbeConfiguration.lastViolationDetail
    let detailsByKind = SoundnessProbeConfiguration.lastViolationDetailByKind
    defer {
      SoundnessProbeConfiguration.isTraceEnabled = traceEnabled
      SoundnessProbeConfiguration.ambientEnvironmentFallbackReadCount = baseline
      SoundnessProbeConfiguration.lastViolationDetail = detail
      SoundnessProbeConfiguration.lastViolationDetailByKind = detailsByKind
    }
    SoundnessProbeConfiguration.isTraceEnabled = false
    let roots = withImperativeStateOwnerScope(snapshot) {
      Environment(\.imageResourceRoots).wrappedValue
    }
    #expect(roots == [])
    #expect(SoundnessProbeConfiguration.ambientEnvironmentFallbackReadCount == baseline + 1)
    // The detail's key-path interpolation renders the property name on Darwin
    // only (Linux prints an opaque key-path form) — assert the stable text.
    #expect(
      SoundnessProbeConfiguration.lastViolationDetail?.contains(
        "read default values inside an authoring scope"
      ) == true
    )
  }

  @Test("an @Environment read outside any authoring scope does not count")
  func outOfScopeFallbackReadDoesNotCount() {
    #expect(currentStateOwnerScope() == nil)
    let baseline = SoundnessProbeConfiguration.ambientEnvironmentFallbackReadCount
    let roots = Environment(\.imageResourceRoots).wrappedValue
    #expect(roots == [])
    #expect(SoundnessProbeConfiguration.ambientEnvironmentFallbackReadCount == baseline)
  }

  @Test("a dispatch under an intake-stamped scope reads the stamp and does not count")
  func stampedDispatchDoesNotCount() {
    var environmentValues = EnvironmentValues()
    environmentValues.imageResourceRoots = ["stamped"]
    let context = ResolveContext(environmentValues: environmentValues)
    let intake = HandlerDescriptorIntake(
      context: context,
      preferringAuthoringScope: makeStateOwnerScope("owner")
    )

    let baseline = SoundnessProbeConfiguration.ambientEnvironmentFallbackReadCount
    let roots = intake.wrapping {
      Environment(\.imageResourceRoots).wrappedValue
    }()
    #expect(roots == ["stamped"])
    #expect(SoundnessProbeConfiguration.ambientEnvironmentFallbackReadCount == baseline)
  }
}

/// The four `HandlerDescriptorIntake` initializers encode two load-bearing
/// capture-preference orders (control-family: construction scope wins;
/// modifier-family: resolve-time ambient wins). Nothing but call-site
/// discipline kept them straight — this contract pins which scope wins in
/// each initializer when BOTH are available, and that the resolve context's
/// authoritative environment is stamped over every winner.
@MainActor
@Suite("HandlerDescriptorIntake capture-preference order")
struct HandlerDescriptorIntakeOrderTests {
  private let ownerIdentity = Identity(components: [IdentityComponent(rawValue: "owner")])
  private let ambientIdentity = Identity(components: [IdentityComponent(rawValue: "ambient")])

  private var context: ResolveContext {
    var environmentValues = EnvironmentValues()
    environmentValues.imageResourceRoots = ["stamped"]
    return ResolveContext(environmentValues: environmentValues)
  }

  private func stateOwnerScope(_ identity: Identity) -> StateOwnerScope {
    StateOwnerScope(viewIdentity: identity, focusedValues: FocusedValues())
  }

  private func withAmbientScope<Result>(_ body: () -> Result) -> Result {
    withStateOwnerScope(stateOwnerScope(ambientIdentity)) {
      body()
    }
  }

  @Test(
    "scroll registration and replay use the route's graph node before the ambient node",
    arguments: [false, true], [false, true]
  )
  func scrollRegistrationOwner(usesGraph: Bool, ambientMatches: Bool) throws {
    let graph = ViewGraph()
    graph.beginFrame()
    let owner = graph.beginEvaluation(identity: ownerIdentity, invalidator: nil)
    let ambient =
      ambientMatches
      ? owner : graph.beginEvaluation(identity: ambientIdentity, invalidator: nil)
    let registry = ScrollPositionRegistry()
    var context = ResolveContext(identity: ownerIdentity)
    context.viewGraph = usesGraph ? graph : nil
    context.draftScrollPositionRegistry = registry
    let intake = HandlerDescriptorIntake(context: context)
    var offset = RegisteredScrollOffset.zero
    ViewNodeContext.withValue(ambient) {
      intake.registerScrollPosition(
        identity: ownerIdentity, currentOffset: { offset }, applyOffset: { offset = $0 })
    }

    let expectedOwner = usesGraph ? owner : ambient
    let registration = try #require(registry.snapshot().first)
    #expect(registration.ownerViewNodeID == expectedOwner.viewNodeID)
    registration.applyOffset(RegisteredScrollOffset(x: 2, y: 7))
    #expect(offset == RegisteredScrollOffset(x: 2, y: 7))
    #expect(expectedOwner.registeredHandlers.scrollPosition.registrations.count == 1)
    if owner !== ambient {
      let otherNode = usesGraph ? ambient : owner
      #expect(otherNode.registeredHandlers.scrollPosition.registrations.isEmpty)
    }

    registry.reset()
    registry.restore(expectedOwner.registeredHandlers.scrollPosition.registrations)
    let replayed = try #require(registry.snapshot().first)
    #expect(replayed.ownerViewNodeID == expectedOwner.viewNodeID)
    #expect(replayed.currentOffset() == RegisteredScrollOffset(x: 2, y: 7))
    replayed.applyOffset(RegisteredScrollOffset(x: 3, y: 11))
    #expect(offset == RegisteredScrollOffset(x: 3, y: 11))
    registry.removeUnjustifiedRegistrations { nodeID in
      nodeID == expectedOwner.viewNodeID ? expectedOwner.registeredHandlers : nil
    }
    #expect(registry.snapshot().count == 1)
    registry.removeUnjustifiedRegistrations { _ in nil }
    #expect(registry.snapshot().isEmpty)
  }

  @Test("preferringAuthoringScope: the construction scope beats the ambient")
  func preferringAuthoringScopeOrder() {
    let intake = withAmbientScope {
      HandlerDescriptorIntake(
        context: context,
        preferringAuthoringScope: stateOwnerScope(ownerIdentity)
      )
    }
    #expect(intake.dispatchScope?.viewIdentity == ownerIdentity)

    let fallback = withAmbientScope {
      HandlerDescriptorIntake(context: context, preferringAuthoringScope: nil)
    }
    #expect(fallback.dispatchScope?.viewIdentity == ambientIdentity)
  }

  @Test("fallbackAuthoringScope: the ambient beats the construction scope")
  func fallbackAuthoringScopeOrder() {
    let intake = withAmbientScope {
      HandlerDescriptorIntake(
        context: context,
        fallbackAuthoringScope: stateOwnerScope(ownerIdentity)
      )
    }
    #expect(intake.dispatchScope?.viewIdentity == ambientIdentity)

    let fallback = HandlerDescriptorIntake(
      context: context,
      fallbackAuthoringScope: stateOwnerScope(ownerIdentity)
    )
    #expect(fallback.dispatchScope?.viewIdentity == ownerIdentity)
  }

  @Test("preferringSnapshot: the stored snapshot beats the ambient")
  func preferringSnapshotOrder() {
    let snapshot = ImperativeStateOwnerScopeSnapshot(stateOwnerScope(ownerIdentity))
    let intake = withAmbientScope {
      HandlerDescriptorIntake(context: context, preferringSnapshot: snapshot)
    }
    #expect(intake.dispatchScope?.viewIdentity == ownerIdentity)

    let fallback = withAmbientScope {
      HandlerDescriptorIntake(context: context, preferringSnapshot: nil)
    }
    #expect(fallback.dispatchScope?.viewIdentity == ambientIdentity)
  }

  @Test("every initializer stamps the resolve context's environment over the winner")
  func everyInitializerStampsTheContextEnvironment() {
    let context = context
    let owner = stateOwnerScope(ownerIdentity)
    let snapshot = ImperativeStateOwnerScopeSnapshot(owner)
    let intakes: [HandlerDescriptorIntake] = withAmbientScope {
      [
        HandlerDescriptorIntake(context: context, preferringAuthoringScope: owner),
        HandlerDescriptorIntake(context: context, fallbackAuthoringScope: owner),
        HandlerDescriptorIntake(context: context, preferringSnapshot: snapshot),
      ]
    }
    for intake in intakes {
      #expect(intake.dispatchScope?.environmentValues == context.environmentValues)
    }
  }
}
