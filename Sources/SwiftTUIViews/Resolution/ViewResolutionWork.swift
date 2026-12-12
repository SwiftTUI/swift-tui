import SwiftTUICore

@MainActor
func resolveNodeWork<V: View>(
  _ view: V,
  in context: ResolveContext,
  stateOwnerScopeOverride: StateOwnerScope? = nil,
  rebuilding: ViewEvaluationProducer<V>? = nil
) -> ResolveWork<ResolvedNode> {
  let context = context.enteringCollectionContent(V.self)
  // A per-element modifier reaches the same resolve and replay entry points
  // as a modifier written directly on the declared child.
  if context.elementModifier != nil, let element = takingElementModifier(V.self, in: context) {
    return element.modifier.resolveElement(
      view, in: element.context, stateOwnerScopeOverride: stateOwnerScopeOverride,
      rebuilding: rebuilding)
  }
  return .deferred {
    let forwardedPreparation = ForwardedDynamicPropertyPreparationScope.begin()
    let context = context.applyingCurrentFrameResolveInputs()
    // The producer owns the iteration's outer resolve. A forwarded exact-ID
    // modifier below it must not redirect a replay onto its inner state owner.
    // Its positional route remains active through transparent modifier
    // interiors, just as it does during the original iteration resolve.
    let routeIdentity = rebuilding?.entityIdentity ?? entityRouteIdentity(for: view, in: context)
    // The update pass runs `update(in:)` in place (plan 2026-08-30-001), so it
    // needs the copy the body will consume — not the authored `view`. Only the
    // two `resolveElementsWork` calls below take `prepared`; the reuse door, the
    // memo witness, the stored evaluator, and deferred work all keep `view`,
    // because those compare or replay the value the author wrote.
    var working = view
    let dynamicPropertyUpdateResult = prepareDynamicProperties(
      of: &working,
      in: context,
      routeIdentity: routeIdentity,
      stateOwnerScopeOverride: stateOwnerScopeOverride
    )
    // Immutable from here so `resolveFresh` captures it by value rather than
    // boxing a mutable capture.
    let prepared = working
    context.viewGraph?.setSuppressesStructuralLifecycle(
      context.suppressesStructuralLifecycle
        || context.collectsRowSources
          && context.viewGraph?.node(at: context.identity)
            .map { context.isRowOfCollection($0.committed) } == true,
      for: context.identity
    )
    // Subtree reuse goes through the graph's one door: the order of retained
    // reuse and memo reuse, profile/suppression policy, the memo exemption, and
    // the graph-side accept plumbing live in `ViewGraph.reuseResolvedSubtree` next to the
    // `CommittedFreshness` stamps. This entry point only assembles the seam
    // inputs from the context and tallies a serve.
    let suppressesRetainedReuse = context.effectiveSuppressesRetainedReuse(
      at: context.identity
    )
    // suppresses-value-verified ⊆ suppresses-retained, so the extra walk only
    // runs for identities the broad gate already denied.
    let suppressesValueVerifiedReuse =
      suppressesRetainedReuse
      && context.effectiveSuppressesValueVerifiedReuse(at: context.identity)
    if let decision = context.viewGraph?.reuseResolvedSubtree(
      inputs: ReuseDecisionInputs(
        identity: context.identity,
        invalidatedIdentities: context.effectiveInvalidatedIdentities,
        invalidationSummary: context.effectiveInvalidationSummary,
        environment: context.environment,
        transaction: context.transaction,
        allowsEmptyInvalidation:
          context.effectiveFiniteSuppressionScopeNamesForcedEvaluation,
        invalidator: context.invalidationProxy?.invalidator,
        // Focus/press env keys are excluded from `environmentSnapshot` equality
        // (they change every focus move) — see the door's field doc.
        uncoveredEnvironmentKeys: EnvironmentValues.runtimeFocusStateDependencyKeys,
        suppressesRetainedReuse: suppressesRetainedReuse,
        suppressesValueVerifiedReuse: suppressesValueVerifiedReuse,
        withinChurnedSubtree: context.withinChurnedSubtree,
        structuralPath: context.structuralPath,
        runtimeRegistrations: context.runtimeRegistrations,
        dynamicPropertyUpdateResult: dynamicPropertyUpdateResult
      ),
      viewValue: view
    ) {
      // Even equal output may have come from a new producer/model. Keep that
      // producer current on reuse, while collapsed inner resolves leave the
      // outer evaluation owner's closure intact.
      if let rebuilding,
        let graphNode = context.viewGraph?.nodeForEntityIdentity(rebuilding.entityIdentity),
        !graphNode.isEvaluating
      {
        installViewEvaluator(
          for: view,
          in: context,
          on: graphNode,
          stateOwnerScopeOverride: stateOwnerScopeOverride,
          rebuilding: rebuilding
        )
      }
      let served = decision.servedSubtree
      context.recordResolvedReuse(count: served.subtreeNodeCount)
      ForwardedDynamicPropertyPreparationScope.end(forwardedPreparation)
      return .value(served)
    }

    // Observe the same lookup and freshness as the reuse door, before
    // beginEvaluation resets dirty state and marks the occurrence visited.
    let memoObservation = beginMemoObservation(
      view,
      graphNode: context.viewGraph?.node(at: context.identity),
      context: context,
      dynamicPropertyUpdateResult: dynamicPropertyUpdateResult
    )
    let graphNode = context.viewGraph?.beginEvaluation(
      identity: context.identity,
      entityIdentity: routeIdentity,
      invalidator: context.invalidationProxy?.invalidator,
      suppressesStructuralLifecycle: context.suppressesStructuralLifecycle
    )
    if let graphNode, graphNode.isAtOutermostEvaluationDepth {
      installViewEvaluator(
        for: view,
        in: context,
        on: graphNode,
        stateOwnerScopeOverride: stateOwnerScopeOverride,
        rebuilding: rebuilding
      )
    }
    // The node's evaluation takes the transaction of a write to its state,
    // which names the node's indexed identity (its output's after a
    // flattening re-key) rather than this context's (STUI-1335).
    let evaluationContext =
      graphNode.map { context.stampingFrameTransaction(forEvaluationOf: $0) } ?? context
    let resolveFresh = { () -> ResolveWork<ResolvedNode> in
      context.recordResolvedComputation()
      let erased: Any = view
      var defaultFocusOrdinalTracker: DefaultFocusOrdinalTracker?
      graphNode?.beginRegistrationCapture()
      let elementsWork = ViewUpdateGuard.withViewUpdate {
        EnvironmentValuesStorage.binding(context.environmentValues) {
          ViewNodeContext.withCurrentValue(graphNode) {
            if erased is any ResolvableView {
              // Capture binding (plan 2026-08-20-001) happens inside
              // `lowerOrEvaluateBody`'s resolvable branch — the funnel this
              // call and every resolvable bypass route share — under the same
              // owner rule the container's own update scope applies. Fresh
              // evaluations only by construction: reuse serves never reach
              // `lowerOrEvaluateBody`, and the stored evaluator and
              // continuation closures capture the authored `view` and
              // re-prepare and re-bind on re-entry. `memoViewValue` below
              // stashes that authored `view` so memo comparison sees authored
              // values — never a capture, and never a dynamic property's
              // in-place update (plan 2026-08-30-001).
              let resolve = {
                resolveElementsWork(prepared, in: evaluationContext).map {
                  normalizeResolvedElements($0, in: context, loneForEachElementKeepsGroup: true)
                }
              }

              guard let stateOwnerScopeOverride else {
                return resolve()
              }

              let stateOwnerScope = rebasedStateOwnerScope(
                stateOwnerScopeOverride,
                viewNode: graphNode
              )
              return withStateOwnerScope(stateOwnerScope) {
                resolve()
              }
            }

            let stateOwnerScope =
              stateOwnerScopeOverride.map {
                rebasedStateOwnerScope($0, viewNode: graphNode)
              }
              ?? makeStateOwnerScope(
                for: context,
                viewNode: graphNode
              )
            return withStateOwnerScope(stateOwnerScope) {
              defaultFocusOrdinalTracker = stateOwnerScope.defaultFocusOrdinalTracker
              return resolveElementsWork(prepared, in: evaluationContext).map {
                normalizeResolvedElements($0, in: context, loneForEachElementKeepsGroup: true)
              }
            }
          }
        }
      }
      return elementsWork.map { completed in
        graphNode?.endRegistrationCapture()
        var resolved = completed
        let accessedStateSlots = defaultFocusOrdinalTracker?.nextOrdinal ?? 0
        assignEntityIdentityOccurrences(to: &resolved._storedChildren)
        if let rebuilding {
          // Commit the same entity metadata used by initial ForEach consumption.
          // Applying it before finishEvaluation also updates child routes when
          // the produced value is a Group.
          resolved.attachResolvedForEachEntity(
            rebuilding.entityIdentity,
            at: rebuilding.structuralPath
          )
        }
        if case .uncertified = dynamicPropertyUpdateResult {
          // Direct certification is authoritative input to the subtree summary;
          // layout and child recomputes cannot launder it back to reusable.
          resolved.directDynamicPropertyReuseCertified = false
        }
        if let graphNode {
          if context.isRowOfCollection(resolved) {
            graphNode.setSuppressesStructuralLifecycle(true)
          }
          if let committed = context.viewGraph?.finishEvaluation(
            graphNode,
            resolved: resolved,
            accessedStateSlots: accessedStateSlots
          ) {
            resolved = committed
          } else {
            resolved.viewNodeID = graphNode.viewNodeID
            resolved.recomputeSubtreeRuntimeNodeIDsStamped()
          }
        }
        resolved.structuralPath = context.structuralPath
        // Shadow oracle: a would-skip node's freshly recomputed output must equal
        // the prior authored output; a mismatch is the soundness alarm. Then stash
        // this frame's view value for next frame's comparison.
        if let memoObservation {
          finishMemoObservation(memoObservation, newResolved: resolved, in: context.viewGraph)
        }
        if shouldCaptureMemoViewValue(view, in: context.viewGraph) {
          graphNode?.memoViewValue = view
          // Parent collections and transparent modifiers can subsequently
          // decorate the committed snapshot. Keep the output paired with this
          // exact view witness for the sampled body-comparison oracle.
          graphNode?.memoObservedOutput =
            MemoSkipTrace.observes(context.viewGraph) ? resolved : nil
        } else if graphNode?.memoViewValue != nil {
          // Not capturing must CLEAR, not leave the previous value standing. This
          // node's committed output now belongs to the view resolved this frame,
          // so a value stashed by an earlier frame is no longer a witness for it:
          // a later frame whose value compares equal to that stale witness would
          // pass the memo gate and be served this frame's foreign committed
          // snapshot. Under a stable `.id` alternating between an unplannable and
          // a plannable body that is exactly what happened — the unplannable frame
          // left the plannable frame's value in place, and the next plannable
          // frame matched it and was served the unplannable frame's output.
          // Guarded on non-nil so the common never-captured node pays no
          // checkpoint mutation.
          graphNode?.memoViewValue = nil
          graphNode?.memoObservedOutput = nil
        }
        return resolved
      }
    }

    let resolved: ResolveWork<ResolvedNode>
    if let graphNode, let graph = context.viewGraph {
      graph.reportResolvedLifetimeNode(graphNode)
      let frame = ResolveLifetimeScopeFrame(graph: graph, hostNodeID: graphNode.viewNodeID)
      resolved = ResolveLifetimeScopeContext.$current.withValue(frame) {
        resolveFresh().map { result in
          graph.closeResolveLifetimeScope(frame)
          return result
        }
      }
    } else {
      resolved = resolveFresh()
    }
    return resolved.map { result in
      context.viewGraph?.reportResolvedLifetimeResult(result)
      ForwardedDynamicPropertyPreparationScope.end(forwardedPreparation)
      return result
    }
  }
}

@MainActor
package func resolveElementsWork<V: View>(
  _ view: V, in context: ResolveContext
) -> ResolveWork<[ResolvedNode]> {
  let context = context.enteringCollectionContent(V.self)
  if context.elementModifier != nil, let element = takingElementModifier(V.self, in: context) {
    return element.modifier.resolveElementList(view, in: element.context)
  }
  return .deferred {
    // An enclosing `ModifiedContent` that animates as a whole has already
    // written this view's `animatableData`. The mark is for this view alone,
    // so it stops here whatever the view turns out to be.
    guard context.animatableDataPresentedByEnclosure else {
      return lowerOrEvaluateBody(view, in: context, isAnimatableSite: true)
    }
    var context = context
    context.animatableDataPresentedByEnclosure = false
    return lowerOrEvaluateBody(view, in: context, isAnimatableSite: false)
  }
}

/// Resolves a view to its elements: a primitive through its own resolve work,
/// a composed view through its body.
///
/// This is the one place a `View.body` is evaluated, so it is where a view or
/// a modifier that conforms to `Animatable` gets the data to evaluate with
/// (`AnimatableSiteResolver`). A type that does not conform pays one cached
/// lookup.
@MainActor
private func lowerOrEvaluateBody<V: View>(
  _ view: V,
  in context: ResolveContext,
  isAnimatableSite: Bool
) -> ResolveWork<[ResolvedNode]> {
  if let resolvable = view as? any ResolvableView {
    let bound: Any = bindingResolvableDynamicPropertyCaptures(view, in: context)
    return ((bound as? any ResolvableView) ?? resolvable).makeResolveWork(in: context)
  }
  let bound = bindingBodyDynamicPropertyCaptures(view, in: context)
  if context.collectsRowSources, let outline = bound as? any IndexedChildSourceView,
    let rows = rowSourceNode(
      in: context, makeSource: { outline.indexedChildSource(in: $0) as? any CollectionRowSource })
  {
    return .value([rows])
  }
  let siteKind = isAnimatableSite ? AnimatableSiteDetection.kind(of: V.self) : .none
  if case .none = siteKind {
    return resolveBodyElements(of: bound, in: context)
  }
  // Only the copy the body consumes takes the presented data. The caller's
  // value, which the reuse door, the memo witness and the stored evaluator
  // hold, stays the one the author wrote.
  let site = AnimatableSiteResolver.presenting(bound, kind: siteKind, in: context)
  return resolveBodyElements(of: site.view, in: site.bodyContext)
}

@MainActor
private func resolveBodyElements<V: View>(
  of bound: V,
  in context: ResolveContext
) -> ResolveWork<[ResolvedNode]> {
  // Ambient-wins is load-bearing here: capture-hosted content (tab bodies,
  // scoped payloads, dirty-frontier evaluator re-runs) deliberately
  // evaluates under a reinstalled enclosing scope, and re-scoping at this
  // boundary detaches those bodies' captured @State from their true owner
  // (verified by ButtonFocusStabilityTests' TabView delete regression).
  // The multi-mount aliasing this would otherwise allow (one view VALUE
  // mounted at several identities sharing one state owner) is handled at
  // the chain-content seam instead: an identity modifier's per-mount
  // rebase survives the inner chains' capture reinstall via
  // `StateOwnerScope.rebasedFromOwnerNodeID` (see
  // `ModifierResolveInputs.applyStateOwnerScope`).
  let authoring = currentStateOwnerScope() ?? makeStateOwnerScope(for: context)
  noteAuthoredBody(of: V.self)
  return withStateOwnerScope(authoring) {
    #if DEBUG
      let body = withBodyChangeScope(bound, kind: .view) {
        context.trackingObservableAccess { bound.body }
      }
    #else
      let body = context.trackingObservableAccess { bound.body }
    #endif
    return resolveElementsWork(body, in: context)
  }
}

/// Records on the evaluating node that the body of an application's `type` is
/// about to run there, so that an issue the body raises can name the type.
@MainActor
private func noteAuthoredBody<V: View>(of type: V.Type) {
  let author = AuthoredBodyType.author(ofBodyOf: type) {
    (type as? any AnimatableModifierForwarding.Type)?.forwardedModifierType ?? type
  }
  if let author {
    ViewNodeContext.current?.authoredBodyType = author
  }
}

extension View {
  package func resolveWork(in context: ResolveContext) -> ResolveWork<ResolvedNode> {
    resolveNodeWork(self, in: context)
  }

  package func resolveElementsWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    // Module-qualified: inside a `View`, this member hides the free function
    // of the same base name.
    SwiftTUIViews.resolveElementsWork(self, in: context)
  }
}
