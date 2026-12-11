import SwiftTUICore

extension RunLoop {
  /// Owns acquisition bounds and continuation decisions for one drain pass.
  package enum FrameDrainPolicy {
    case initialPresentation
    case normal
    case cooperativeExit
    case signalExit

    init(exitReason: RunLoopExitReason) {
      switch exitReason {
      case .programmatic, .userExit, .inputEnded:
        self = .cooperativeExit
      case .signal:
        self = .signalExit
      }
    }

    var acquisitionLimit: Int {
      switch self {
      case .initialPresentation, .normal, .cooperativeExit:
        return RunLoop.maxFramesPerDrainPass
      case .signalExit:
        return 1
      }
    }

    var observesCallbackInvalidations: Bool {
      switch self {
      case .initialPresentation, .cooperativeExit:
        return true
      case .normal, .signalExit:
        return false
      }
    }

    var appliesWorkBudget: Bool {
      switch self {
      case .normal:
        return true
      case .initialPresentation, .cooperativeExit, .signalExit:
        return false
      }
    }

    func shouldContinue(after invalidations: FrameCallbackInvalidations) -> Bool {
      switch self {
      case .normal:
        return true
      case .signalExit:
        return false
      case .initialPresentation, .cooperativeExit:
        switch invalidations {
        case .none:
          return false
        case .observed, .unavailable:
          return true
        }
      }
    }
  }

  /// Observed callback activity, independent of the drain's reason for running.
  /// Custom schedulers cannot attribute invalidations to a callback scope.
  enum FrameCallbackInvalidations {
    case none
    case observed
    case unavailable

    /// The generation closure is lazy: normal and signal drains never read it.
    static func observe<Value>(
      under policy: FrameDrainPolicy,
      generation: () -> UInt64?,
      _ operation: () throws -> Value
    ) rethrows -> (value: Value, invalidations: Self) {
      guard policy.observesCallbackInvalidations else {
        return (try operation(), .none)
      }
      guard let before = generation() else {
        return (try operation(), .unavailable)
      }
      let value = try operation()
      return (value, generation() == before ? .none : .observed)
    }

    func merging(_ other: FrameCallbackInvalidations) -> FrameCallbackInvalidations {
      switch self {
      case .none:
        return other
      case .observed:
        return .observed
      case .unavailable:
        switch other {
        case .none, .unavailable:
          return .unavailable
        case .observed:
          return .observed
        }
      }
    }
  }

  package struct RenderIntentCoalescingDiagnostics: Equatable, Sendable {
    package var desiredGeneration: RenderIntentOrdinal
    package var coalescedEventBatches: Int
    package var coalescedWakeCauses: Set<WakeCause>
    /// Number of scheduler requests coalesced into the active frame. Values
    /// greater than one indicate the active frame absorbed additional input,
    /// invalidation, signal, external, or deadline intents before rendering.
    package var intentRequestCount: Int
  }

  enum AnimationWakeTiming {
    // When a frame overruns its nominal 33 ms budget, the controller's
    // requested deadline can already be in the past by the time the run loop
    // reaches the scheduling site. Clamp overdue deadlines slightly into the
    // future so the next tick runs on the next event-loop turn without
    // busy-looping in-place.
    static var minimumLeadTime: Duration { .milliseconds(1) }
  }

  /// Strategy state describing how the async path acquired a committed frame;
  /// the synchronous path supplies `nil` for the tail result and the decision.
  struct FrameAcquisitionState {
    var geometry: HostGeometryStamp?
    var newestDesiredAtTailResult: RenderGeneration?
    var completedFrameDropDecision: CompletedFrameDropDecision?
  }

  package func nextRenderIntentDiagnostics(
    for scheduledFrame: ScheduledFrame
  ) -> RenderIntentCoalescingDiagnostics {
    defer {
      nextRenderIntentGeneration = nextRenderIntentGeneration.next
      pendingCoalescedEventBatches = 0
      pendingCoalescedWakeCauses.removeAll(keepingCapacity: true)
    }

    return RenderIntentCoalescingDiagnostics(
      desiredGeneration: nextRenderIntentGeneration,
      coalescedEventBatches: pendingCoalescedEventBatches,
      coalescedWakeCauses: pendingCoalescedWakeCauses.union(scheduledFrame.causes),
      intentRequestCount: scheduledFrame.intentRequestCount
    )
  }

  func scheduledFrameByReconcilingExternalState(
    _ scheduledFrame: ScheduledFrame,
    currentState: State
  ) -> ScheduledFrame {
    guard previousRenderedState != currentState else {
      return scheduledFrame
    }
    var reconciled = scheduledFrame
    reconciled.causes.insert(.invalidation)
    reconciled.invalidatedIdentities.insert(rootIdentity)
    reconciled.rootEvaluationReason = .externalStateChanged
    return reconciled
  }

  /// The scheduled frame the eager focus-sync rerender pass renders.
  ///
  /// The rerender re-renders the same scheduled frame, folding in every
  /// identity invalidated since the previous pass began — resolve-time side
  /// effects that pass could not see at its head (default-focus seeding
  /// through a `@FocusState` request) plus the relocation side effects of
  /// focus-sync processing (binding-sync flips, the focus tracker's old/new
  /// notification, scroll-reveal offset writes). Their cones must conflict
  /// with retained reuse on the rerender or pre-relocation content survives
  /// the commit.
  ///
  /// The set is then resolved onto live graph targets — portal-translated
  /// first (an overlay-hosted identity maps to its live host, matching what
  /// the frame head's own translation would do), then filtered to identities
  /// the queue boundary can still resolve. A departed identity with a live
  /// ancestor is CARRIED: `ViewGraph.nodeIDsForInvalidation` remaps its
  /// evaluation onto that ancestor while the identity itself keeps its
  /// narrow ancestor-chain reuse-denial cone (F10 slice 1). Only identities
  /// with no live ancestor at all are dropped — there is no node their
  /// evaluation could target (the queue boundary would drop them anyway,
  /// census-visible), and mid-frame arrivals stay pending in the scheduler
  /// for the next frame regardless (the rerender only peeks).
  ///
  /// One exemption narrows the re-carry: a live presentation trigger leaf
  /// is dropped from the RE-CARRIED originals (never from the mid-frame
  /// relocation set). Re-carrying the trigger re-queues it dirty, which
  /// makes the frame head predict a portal reconcile escalation and root
  /// the whole rerender pass at the portal — re-resolving background and
  /// overlay a second time on every presentation open whose frame relocates
  /// focus. The leaf is childless, so its cone protects nothing; see
  /// `DefaultRenderer.droppingInertPresentationTriggerLeaves(from:)`.
  func rerenderScheduledFrame(
    from scheduledFrame: ScheduledFrame,
    convergence: FocusSyncConvergenceState
  ) -> ScheduledFrame {
    var rerender = scheduledFrame
    let reCarried = renderer.droppingInertPresentationTriggerLeaves(
      from: scheduledFrame.invalidatedIdentities
    )
    if InvalidationSourceTrace.isEnabled {
      InvalidationSourceTrace.note(
        "rerender-recarry-exempt",
        scheduledFrame.invalidatedIdentities.subtracting(reCarried)
      )
    }
    rerender.rewriteInvalidationIdentities { identities in
      renderer.rerenderInvalidationTargets(
        renderer.droppingInertPresentationTriggerLeaves(from: identities),
        contentRootIdentity: rootIdentity
      )
    }
    rerender.invalidatedIdentities.formUnion(
      renderer.rerenderInvalidationTargets(
        convergence.midFrameRelocationInvalidations,
        contentRootIdentity: rootIdentity
      )
    )
    return rerender
  }

  func mergeLifecycleCarryForward(
    _ carryForward: [LifecycleCommitEntry],
    into lifecycle: inout [LifecycleCommitEntry]
  ) {
    guard !carryForward.isEmpty else {
      return
    }
    var merged = carryForward
    LifecycleCarryForward.append(lifecycle, to: &merged, deduplicatingWithinEntries: false)
    lifecycle = merged
  }

  /// Drains gesture recognizer deadlines for a frame woken by a `.deadline`
  /// cause so recognizers that transition on this wake see their new phase
  /// reflected in the upcoming render pass.
  func drainGestureDeadlinesIfNeeded(for scheduledFrame: ScheduledFrame) {
    guard scheduledFrame.causes.contains(.deadline) else {
      return
    }
    if let triggeredDeadline = scheduledFrame.triggeredDeadline {
      drainGestureDeadlines(at: triggeredDeadline)
    } else {
      assertionFailure(
        "FrameScheduler produced .deadline cause without a triggeredDeadline; "
          + "gesture deadlines will not drain this frame."
      )
    }
  }
}
