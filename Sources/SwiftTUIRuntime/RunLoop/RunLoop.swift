import SwiftTUICore
import SwiftTUIViews

@MainActor
/// Drives an interactive terminal session for a state-backed view tree.
public final class RunLoop<State: Equatable & Sendable, Content: View>:
  AccessibilityAnnouncementSink
{
  package let rootIdentity: Identity
  package let renderer: DefaultRenderer
  package var hotReloadSession: HotReloadSession?
  #if DEBUG && (os(macOS) || os(Linux))
    package var hotReloadLoader: HotReloadLoader?
    package var hotReloadLoadRequested = false
  #endif
  package let host: any HostMetricsProvider
  package let terminalInputReader: any TerminalInputReading
  package let signalReader: (any SignalReading)?
  package lazy var momentumDeadline = scheduler.makeDeadlineHandle()
  package lazy var animationDeadline = scheduler.makeDeadlineHandle()
  package let scheduler: any FrameScheduling
  package let sceneStateStore: SceneStateStore<State>
  package let focusTracker: FocusTracker
  package let focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)?
  package let keyHandler: StateKeyHandler<State>?
  package let viewBuilder: DeferredStateBodyBuilder<State, Content>
  package let environment: EnvironmentSnapshot
  package let environmentValues: EnvironmentValues
  package let runtimeConfiguration: RuntimeConfiguration
  package let proposalOverride: ProposedSize?
  package let exitKeyBindings: ExitKeyBindings
  package let liveActionRegistry = ActionRegistry()
  package let livePointerHandlerRegistry = PointerHandlerRegistry()
  package let liveGestureRegistry = GestureRegistry()
  package let liveGestureStateRegistry = GestureStateRegistry()
  package let liveDefaultFocusRegistry = DefaultFocusRegistry()
  package let liveFocusBindingRegistry = FocusBindingRegistry()
  package let liveFocusedValuesRegistry = FocusedValuesRegistry()
  package let liveScrollPositionRegistry = ScrollPositionRegistry()
  package let livePreferenceObservationRegistry = PreferenceObservationRegistry()
  package let liveKeyHandlerRegistry = KeyHandlerRegistry()
  package let liveTerminationRegistry = TerminationRegistry()
  package let liveLifecycleRegistry = LifecycleRegistry()
  package let liveTaskRegistry = TaskRegistry()
  package let liveCommandRegistry = CommandRegistry()
  package let liveDropDestinationRegistry = DropDestinationRegistry()
  package let lifecycleCoordinator = LifecycleCoordinator()
  package var progressProbe: RunLoopProgressProbe?
  /// Retains the tracker's invalidation filter: `FocusTracker.invalidator` is
  /// weak, and the filter must outlive the install (see
  /// ``installFocusTrackerInvalidator()``).
  // Visibility note: internal (not `private`) so the focus-narrowing seam in
  // `RunLoop+Rendering.swift` can read pending move endpoints and clear them
  // at the committed-frame boundary.
  var focusTrackerInvalidationFilter: FocusIndicatorInvalidationFilter?
  package var pendingAccessibilityAnnouncements: [AccessibilityAnnouncement] = []
  package let observationBridge = ObservationBridge()
  package let renderSuspensionDiagnostics = RenderSuspensionDiagnostics()
  /// Source-read, pull, and pump-enqueue counters for the `ingress_*`
  /// diagnostic columns (STUI-618). Recorded by the event pump's delivery
  /// closures, drained by each committed frame's sample.
  package let ingressDiagnostics = IngressDiagnostics()
  /// Optional elapsed-work bound on a drain pass with an event pump attached
  /// (plan 2026-09-24-001 §4D, STUI-618): once a pass has acquired a frame
  /// and this much frame-clock time has elapsed since that first
  /// acquisition, the pass returns to input handling before acquiring
  /// another. `nil` (the default) leaves only the acquisition-count bound.
  ///
  /// Off by default because the per-acquisition pull and pending-input check
  /// already give a pulling reader its service opportunity at every frame
  /// boundary. Native stream copy tasks run independently of MainActor; on
  /// a single-threaded cooperative executor they still need a suspension,
  /// which a bare pass return does not provide. The plan reserves this bound
  /// for "where measurement still shows a gap". Setting it splits
  /// a short follow-up chain across passes on a slow machine, which the
  /// outer loop re-enters at once. The cooperative exit flush ignores it.
  package var drainPassWorkBudget: Duration?
  package var terminalHandoffInProgress = false
  package var terminalRenderPassInProgress = false
  package var terminalRenderPassWaiters: [CheckedContinuation<Void, Never>] = []
  package var isSessionActive = false
  package var hasPendingProgrammaticTermination = false
  package var nextTerminalHandoffSessionGeneration: UInt64 = 0
  package var activeTerminalHandoffSessionGeneration: UInt64?

  /// The snapshot that input routes against. It is the snapshot of the frame
  /// being applied, or a focus-convergence candidate that awaits a rerender, so
  /// it can be ahead of what a host was given.
  package var routingSemanticSnapshot = SemanticSnapshot()
  /// The snapshot of the last frame that was presented to a host, and the
  /// authority for accessibility action tokens. A focus-convergence candidate
  /// may replace `routingSemanticSnapshot`, but it cannot issue tokens.
  package var presentedSemanticSnapshot = SemanticSnapshot()
  package var accessibilityTargetLifetimes = AccessibilityTargetLifetimes()
  package let accessibilityFocusCoordinator = AccessibilityFocusCoordinator()
  /// The most recent keyboard focus traversal, kept until the next input
  /// event. If the region the traversal landed on vanishes from the semantic
  /// snapshot before any further input — a control that disables itself as a
  /// consequence of receiving focus (e.g. a button whose enablement reads a
  /// `@FocusedValue` published by the field that just lost focus) — focus
  /// continues in the traversal direction instead of being re-seated
  /// backward into the scope, which would trap the Tab cycle. See
  /// ``processFocusSyncIteration(_:convergence:)``.
  package var pendingFocusTraversal: PendingFocusTraversal?
  /// A collection key selected a target that scrolling has not realized yet.
  /// Consumed at the next focus sync and guarded by the producing graph owner.
  package var pendingKeyFocus: PendingKeyFocus?
  /// The most recent click-focus move, kept until the next input event. If
  /// the region the click landed on vanishes from the semantic snapshot
  /// before any further input — the same self-revoking class as
  /// ``pendingFocusTraversal`` — focus returns to the control focused when
  /// the press began instead of being re-seated into the scope. See
  /// ``processFocusSyncIteration(_:convergence:)``.
  package var pendingClickFocusRestore: PendingClickFocusRestore?
  package var currentFocusIndicator: FocusIndicator = .none
  package var currentFocusedValues = FocusedValues()
  package var previousPreferenceObservations: [PreferenceObservationRegistrationSnapshot] = []
  /// The control that a pointer holds down. A key sets no pressed identity:
  /// Return and Space run the focused control's action and press nothing.
  package var pressedIdentity: Identity?
  /// Pointer-routing state — the armed/captured route, the custom-handler flag,
  /// and the press origin — owned as one value so every reset moves the whole
  /// tuple coherently and a missed field can't mis-route the next gesture. See
  /// ``PointerInteractionState``.
  package var pointerInteraction = PointerInteractionState()
  package var currentInputOrigin: InputOrigin? { InputDispatchContext.origin }
  package var pointerInputOrigin: InputOrigin?
  /// The newest geometry that the run loop has read from the host. The run loop
  /// reads it before it dispatches a pointer event and before it renders, so it
  /// can change before any frame uses it. A change cancels a pointer interaction
  /// that is in progress. See ``reconcileHostGeometry(_:)``.
  package var observedHostGeometry: HostGeometryStamp?
  /// The geometry of the last committed frame, which is the geometry of the
  /// regions that a pointer event is tested against. Between a report and the
  /// frame that answers it, this is older than ``observedHostGeometry``, and
  /// ``acceptsHostPointer(_:)`` then rejects the events that need both to agree.
  package var appliedHostGeometry: HostGeometryStamp?
  package var rejectedHostGeometryPointerCount: UInt64 = 0
  package var cancelledHostGeometryGestureCount: UInt64 = 0
  /// Run-loop-owned scroll momentum (fling) physics. Ticked on the animation
  /// deadline cadence and fed integer offset deltas into
  /// `liveScrollPositionRegistry`; momentum is physics, not an animation tween,
  /// so it deliberately does not route through the animation controller. See
  /// `RunLoop+ScrollMomentum.swift`.
  package let scrollMomentum = ScrollMomentumController()
  /// Samples the captured scroll-pan pointer stream so a release at `.up` can
  /// seed a fling from a coalescing-robust trailing-window velocity estimate.
  package var scrollPanVelocitySampler = PointerVelocitySampler()
  package var hoveredPointerRoute: OwnedRoute?
  package var hoveredPointerHandlers: [PointerHandlerRegistry.HoverHandler] = []
  /// The most recent pointer event's location. Hover is recomputed only on
  /// pointer events; the focus-sync hover reconcile re-hit-tests this stored
  /// location after a frame moves geometry under a stationary pointer.
  package var lastPointerLocation: PointerLocation?
  package var terminalPointerHoverEnabled = false
  package var postActionInvalidationIdentities: Set<Identity> = []
  package var previousRenderedState: State?
  /// Focus identity committed by the previous frame. Compared at the start of
  /// each frame to scope retained-reuse suppression to affected readers and
  /// focus members in `retainedReuseSuppressionScopeForFrame()`. Focus is
  /// deliberately excluded from `EnvironmentSnapshot` equality, so a reused
  /// focus-reading subtree would otherwise show stale focus.
  package var previousFrameFocusIdentity: Identity?
  /// Press identity committed by the previous frame. Tracked for the same
  /// scoped retained-reuse safety gate as focus.
  package var previousFramePressedIdentity: Identity?
  package var nextRenderIntentGeneration: RenderIntentOrdinal = 1
  /// `nextRenderIntentGeneration` as it was when the run loop last asked the
  /// event pump for a wake at once. The ordinal moves on with each frame
  /// the frame driver acquires, so an equal value means that none was
  /// acquired since. See `requestNextWake(using:acquiredFrames:)`.
  package var renderIntentGenerationAtLastImmediateWake: RenderIntentOrdinal?
  /// Puts a wake into the event pump of the session that is running, so the
  /// run loop looks at the scheduler again. `nil` outside `run()`.
  package var eventPumpWake: (@Sendable () -> Void)?
  package var pendingCoalescedEventBatches = 0
  package var pendingCoalescedWakeCauses: Set<WakeCause> = []
  package var cancelledRenderCount = 0
  /// Consecutive frames that ended `FrameEnding.cancelledBeforeStart`: a newer
  /// render intent cancelled the queued tail. A stale-baseline skip is another
  /// ending and does not count. The forward-progress bound for the pre-start
  /// cancel path: once
  /// this reaches ``maxConsecutivePreStartCancels``, the next queued tail is
  /// not cancellable and runs to its commit-or-drop decision. Without the
  /// bound, a prepared frame whose commit would stop an invalidation source
  /// (a tab leave carrying the leaving tab's `taskCancel`) can be superseded
  /// by that source on every cycle, forever — the gallery tab-leave livelock
  /// (report 2026-07-05-001). Reset on any outcome that ran a tail
  /// (committed, dropped) or otherwise made progress (elided commit,
  /// stale-baseline skip after a sibling's commit).
  package var consecutivePreStartCancelCount = 0
  /// Mirror of `CompletedFramePolicy.maxConsecutiveVisualOnlyDrops` for the
  /// cancelled-before-start path: after this many consecutive pre-start
  /// cancels the next tail must run. The completed-frame policy then still
  /// decides commit-vs-drop, so input coalescing degrades gracefully (a
  /// forced tail that is genuinely visual-only and superseded is dropped,
  /// itself bounded by `progress_starvation`).
  package static var maxConsecutivePreStartCancels: Int { 2 }
  package var nextSemanticFrameSequence: SemanticFrameSequence = 0
  /// Whether the terminal cursor focus policy's last write showed the
  /// hardware cursor, so the default policy hides only a cursor it showed.
  package var terminalCursorFocusShowsCursor = false
  /// The acknowledgement of the last correlated accessibility request, stamped
  /// on every presented semantic frame. Scoped to one host geometry
  /// session: `reconcileHostGeometry(_:)` clears it when the session changes.
  package var latestAccessibilityActionResponse: AccessibilityActionResponse?
  /// The control whose text a host input method currently marks as composing.
  /// A composition belongs to keyboard focus: once focus is elsewhere,
  /// `finishTextCompositionIfFocusMoved()` commits it.
  package var textCompositionIdentity: Identity?
  /// Arrivals of the inputs dispatched since the last frame acquisition
  /// whose dispatch asked the scheduler for work (see
  /// ``handle(_:)``). Transferred into the frame at acquisition and
  /// reported as this frame's `answered_inputs` / `input_to_commit_*`
  /// columns. Carried back when a frame is skipped or elided: nothing was
  /// presented, so those inputs are still unanswered and belong to whichever
  /// frame does present.
  package var pendingAnsweredInputs: AnsweredInputs?
  // Schedulers without input attribution still owe a present after input.
  // Keep that obligation separate from the optional diagnostic envelope.
  var pendingUnattributedInput = false
  /// The injected scheduler's request-tally probe, resolved once. `nil` for a
  /// scheduler that does not conform, in which case no input is attributed
  /// and the latency columns stay empty.
  package let schedulerIntentTally: (any IntentRequestTallying)?
  package var previousPresentedRasterSurface: RasterSurface?
  /// The instant the previous acquisition animated to. `deriveFrameInstant`
  /// clamps each new frame instant to be no earlier than this, so animation
  /// time never runs backwards whatever clock closure a driver installs; the
  /// diagnostics derive the per-frame animation-time delta from it.
  package var previousFrameInstant: MonotonicInstant?
  /// Scroll state of the previously *presented* frame — the baseline the
  /// scroll-translation candidate (R2.2) diffs against. `nil` until a frame
  /// with scroll routes presents, and cleared again by a route-free frame.
  package var previousPresentedScrollLedger: ScrollTranslationFrameLedger?
  package var deferredLifecycleCarryForward: [LifecycleCommitEntry] = []
  /// The issues this run loop has reported, each once, with their repeats.
  package var reportedRuntimeIssues = RuntimeIssueTally()
  /// One source supplies both the session baseline and subsequent samples.
  package var readSoundnessCounters: () -> SoundnessCounterSnapshot = { .current() }
  package var lastSeenSoundnessViolationCounts = SoundnessViolationCounts()

  /// Test seam for the **frame clock**: the one clock everything inside a
  /// frame's lifetime reads. Production reads the real monotonic clock; a
  /// runtime test can pin it to a frozen or stepped instant to drive virtual
  /// time deterministically — an off-screen animation's auto-rescheduled
  /// deadlines all land in the real future relative to a frozen `t0`, so they
  /// stay invisible to the drain and cannot perturb frame counts under load.
  ///
  /// Sampled **once per frame**, at the consume, and carried from there as
  /// `frameInstant` (the consume reading, made non-decreasing across
  /// acquisitions — see `deriveFrameInstant`; deadline-triggered frames no
  /// longer animate to their scheduled instant, STUI-618). Every
  /// frame-scoped consumer reads that value rather than the clock: readiness,
  /// the animation timestamp, deadline re-arms, superseded-batch parks, and
  /// the pre-start-cancel / supersession gates. Re-sampling inside a frame is
  /// the defect this seam exists to prevent — the gate deciding a frame's fate
  /// and the consume it gates must agree about what time it is, and under a
  /// virtual clock two samples do not.
  ///
  /// Real-time *waiting* is deliberately outside: the event-pump sleeps, the
  /// outer wake computation, `waitForPendingFrame`, and input/pointer event
  /// stamping all still use the wall clock, because they are about the real
  /// world rather than about this frame.
  ///
  /// So are the *between-frames* readiness probes — `run()`'s
  /// `hasPendingFrame(at:)` checks, its wake request
  /// (`requestNextWake(using:acquiredFrames:)`) and the event pump's
  /// `hadReadyFrameBeforeEvent` — which ask "is there work at all" with no
  /// frame in hand, and predate this seam. They are consistent in production
  /// (where this closure *is* the wall clock) but not under a pinned one: a
  /// far-future `frameClock` makes the drain consume frames the outer probe
  /// says are not ready, and a `frameClock` behind the wall clock leaves a
  /// deadline that the outer probe sees as due and the drain does not take.
  /// For such a deadline the run loop wakes itself once and then waits, so a
  /// test that pins the clock and runs the full loop does not spin. It gets
  /// the deadline's frame by moving the clock and then asking the scheduler
  /// for a frame, which wakes the loop. Most runtime tests that pin the clock
  /// drive the drain directly rather than through `run()`. If one that runs
  /// the full loop needs the two clocks to agree, route these probes through
  /// the seam rather than debugging the frame counts.
  /// See `swift-tui-org/docs/swift-tui/KNOWN-TEST-FLAKES.md`.
  package var frameClock: () -> MonotonicInstant = { .now() }
  /// A virtual clock may advance its baseline only after a successful acquisition.
  /// Observation reads and unsuccessful readiness probes do not consume a step.
  package var frameClockDidAcquire: ((MonotonicInstant) -> Void)?

  /// Active per-frame diagnostics sink. Installed by the profiling product (via
  /// ``ProfilingRegistry``) or by a runner (via `SceneSessionResources.frameSink`)
  /// when the session is constructed. When `nil` the per-frame emit path is a
  /// single branch and no diagnostics work runs.
  package var frameSink: (any FrameDiagnosticSink)?

  /// Registration tokens for this session's graph-scoped occupancy providers.
  /// Released on deinit, which deregisters them — so a leaked run loop keeps its
  /// providers registered and shows up in `MemoryMetricRegistry.providerCount`.
  private var memoryMetricTokens: [MemoryMetricRegistry.Token] = []

  /// Where the runtime issues of this run loop go. A host with a channel of
  /// its own sets it before ``run()``.
  public var runtimeIssueSink: RuntimeIssueSink = .runLog

  /// Rendering pipeline used by the interactive run loop.
  public var renderMode: RuntimeRenderMode

  package init(
    rootIdentity: Identity,
    renderer: DefaultRenderer,
    host: any HostMetricsProvider,
    terminalInputReader: any TerminalInputReading,
    signalReader: (any SignalReading)? = nil,
    scheduler: any FrameScheduling = FrameScheduler(),
    sceneStateStore: SceneStateStore<State>,
    focusTracker: FocusTracker,
    focusIndicatorHandler: (@MainActor @Sendable (FocusIndicator) -> Void)? = nil,
    keyHandler: StateKeyHandler<State>? = nil,
    environment: EnvironmentSnapshot = .init(),
    environmentValues: EnvironmentValues = .init(),
    runtimeConfiguration: RuntimeConfiguration = .default,
    proposal: ProposedSize? = nil,
    exitKeyBindings: ExitKeyBindings = .default,
    viewBuilder: DeferredStateBodyBuilder<State, Content>
  ) {
    self.rootIdentity = rootIdentity
    self.renderer = renderer
    // A host surface never receives more cells than it has (STUI-796).
    renderer.boundRasterSurfaceToProposal()
    self.host = host
    self.terminalInputReader = terminalInputReader
    self.signalReader = signalReader
    self.scheduler = scheduler
    schedulerIntentTally = scheduler as? any IntentRequestTallying
    self.sceneStateStore = sceneStateStore
    self.focusTracker = focusTracker
    self.focusIndicatorHandler = focusIndicatorHandler
    self.keyHandler = keyHandler
    self.environment = environment
    self.environmentValues = environmentValues
    self.runtimeConfiguration = runtimeConfiguration
    self.proposalOverride = proposal
    self.exitKeyBindings = exitKeyBindings
    self.viewBuilder = viewBuilder
    renderMode = .environmentDefault()
    let renderSuspensionDiagnostics = self.renderSuspensionDiagnostics
    self.renderer.setFrameRenderSuspensionHooks(
      .init(
        onBegin: { [renderSuspensionDiagnostics] in
          renderSuspensionDiagnostics.beginSuspension()
        },
        onEnd: { [renderSuspensionDiagnostics] in
          renderSuspensionDiagnostics.endSuspension()
        }
      )
    )
    registerMemoryMetricProviders()
    // A scroll command that defers to the next layout requests that frame.
    liveScrollPositionRegistry.deferredCommandInvalidator = scheduler
  }

  private func registerMemoryMetricProviders() {
    let viewGraph = renderer.viewGraph
    memoryMetricTokens.append(
      MemoryMetricRegistry.shared.register(
        ClosureMemoryMetricProvider { [weak viewGraph] in
          guard let viewGraph else {
            return MemoryMetricSnapshot(name: "ViewGraph.nodesByIdentity", count: 0)
          }
          return viewGraph.memoryMetricSnapshot
        }
      )
    )

    let animationController = renderer.internalAnimationController
    memoryMetricTokens.append(
      MemoryMetricRegistry.shared.register(
        ClosureMemoryMetricProvider { [weak animationController] in
          guard let animationController else {
            return MemoryMetricSnapshot(name: "AnimationController.activeAnimations", count: 0)
          }
          return animationController.memoryMetricSnapshot
        }
      )
    )

    if let measurementCache = renderer.layoutEngine.cache {
      memoryMetricTokens.append(
        MemoryMetricRegistry.shared.register(
          ClosureMemoryMetricProvider { [weak measurementCache] in
            guard let measurementCache else {
              return MemoryMetricSnapshot(name: "MeasurementCache.entriesByNodeID", count: 0)
            }
            let metrics = measurementCache.metrics
            return MemoryMetricSnapshot(
              name: "MeasurementCache.entriesByNodeID",
              count: measurementCache.count,
              detail: [
                "lookups": metrics.lookups,
                "hits": metrics.hits,
                "misses": metrics.misses,
              ]
            )
          }
        )
      )
    }

    if let customLayoutCacheStore = renderer.customLayoutCacheStore {
      memoryMetricTokens.append(
        MemoryMetricRegistry.shared.register(
          ClosureMemoryMetricProvider { [weak customLayoutCacheStore] in
            guard let customLayoutCacheStore else {
              return MemoryMetricSnapshot(
                name: "CustomLayoutCacheStore.entriesByIdentity", count: 0)
            }
            let metrics = customLayoutCacheStore.metrics
            return MemoryMetricSnapshot(
              name: "CustomLayoutCacheStore.entriesByIdentity",
              count: customLayoutCacheStore.count,
              detail: [
                "lookups": metrics.lookups,
                "serves": metrics.serves,
                "misses": metrics.misses,
              ]
            )
          }
        )
      )
    }

    let frameTailRenderer = renderer.frameTailRenderer
    memoryMetricTokens.append(
      MemoryMetricRegistry.shared.register(
        ClosureMemoryMetricProvider { [weak frameTailRenderer] in
          guard let frameTailRenderer else {
            return MemoryMetricSnapshot(name: "RetainedFrameIndex.placedByNodeID", count: 0)
          }
          return frameTailRenderer.memoryMetricSnapshot
        }
      )
    )
  }

  @MainActor
  /// Runs the interactive session until input ends, a quit condition occurs, or
  /// the session is cancelled.
  public func run() async throws -> RunLoopResult<State> {
    // Install the renderer's animation controller as task-local
    // registration storage so concurrent hosted scenes cannot steal
    // each other's animation, transition, or completion registrations.
    let animationController = renderer.internalAnimationController
    let terminalHandoff = runtimeTerminalHandoffAction()
    return try await TerminalHandoffAction.$current.withValue(terminalHandoff) {
      try await AccessibilityAnnouncementStorage.withSink(self) {
        try await AnimationRegistrationStorage.withSink(animationController) {
          try await TransitionRegistrationStorage.withSink(animationController) {
            try await AnimationCompletionStorage.withSink(animationController) {
              try await runWithInstalledAnimationSinks()
            }
          }
        }
      }
    }
  }

  /// Re-establishes, synchronously, the ambient registration scope ``run()``
  /// installs — for a caller that re-enters this run loop's work from OUTSIDE
  /// the run task.
  ///
  /// ``run()`` binds the animation / transition / completion sinks, the
  /// accessibility-announcement sink, and the terminal-handoff action as
  /// **task-locals of its own task**, so everything it drives inherits them:
  /// event dispatch, frames, and — because an unstructured `Task` copies the
  /// creating task's locals — the `.task` bodies those frames start.
  ///
  /// A synchronous re-entry has no such task to inherit from. The Android host
  /// is the one that does this: with `renderMode == .sync` an input arrives
  /// through the JNI `send_input` call on the Android main thread and reaches
  /// `directWake` directly, not through the loop's `await`ing event pump. Every
  /// registration made under that call — a `withAnimation` in a button action,
  /// or one in a `.task` body belonging to a view the frame just mounted —
  /// then read its sink as `nil`. The registrations are optional-chained, so
  /// they were dropped in silence: the authored `Animation` never reached the
  /// controller (the default curve played instead) and the completion closure
  /// was never registered, so nothing ever fired it. In the counter demo that
  /// wedged the "one ripple at a time" guard closed for the life of the
  /// process — one ripple per launch, no error anywhere.
  ///
  /// Any future synchronous re-entry point belongs inside this scope too.
  @MainActor
  package func withRuntimeRegistrationScope<Result>(
    _ operation: () throws -> Result
  ) rethrows -> Result {
    let animationController = renderer.internalAnimationController
    return try TerminalHandoffAction.$current.withValue(runtimeTerminalHandoffAction()) {
      try AccessibilityAnnouncementStorage.withSink(self) {
        try AnimationRegistrationStorage.withSink(animationController) {
          try TransitionRegistrationStorage.withSink(animationController) {
            try AnimationCompletionStorage.withSink(animationController) {
              try operation()
            }
          }
        }
      }
    }
  }

  /// Installs the focus tracker's invalidator: the scheduler, behind a filter
  /// that drops move notifications for identities whose recompute the
  /// retained-reuse suppression scope already covers (or that need none):
  /// controls with declared focus-indicator-inert slots, and identities
  /// with no runtime-focus reader on their root path (chrome-only members —
  /// the raw identity invalidation would conflict-deny a subtree nothing in
  /// which can vary with the move). Package so test harnesses that drive
  /// frames without `run()` install the same wiring.
  package func installFocusTrackerInvalidator() {
    let renderer = renderer
    let filter = FocusIndicatorInvalidationFilter(
      base: scheduler
    ) { identity in
      renderer.hasFocusIndicatorInertSlots(for: identity)
        || !renderer.hasRuntimeFocusReaderOnPath(to: identity)
    }
    focusTrackerInvalidationFilter = filter
    focusTracker.invalidator = filter
  }

  private func runWithInstalledAnimationSinks() async throws -> RunLoopResult<State> {
    // See ``SoundnessViolationCounts/currentTotals(from:)``: report only
    // violations recorded during this run loop's own lifetime.
    lastSeenSoundnessViolationCounts = .currentTotals(from: readSoundnessCounters())
    // Runs after all session cleanup, even if the setup or a present throws.
    // Shutdown can record violations without leaving a frame to apply.
    defer { finishRuntimeIssueReporting() }
    // The first frame reports them, or the line above when there is none.
    for issue in runtimeConfiguration.issues { RuntimeIssueMailbox.record(issue) }
    sceneStateStore.invalidator = scheduler
    isSessionActive = true
    installFocusTrackerInvalidator()
    observationBridge.attachInvalidator(scheduler)

    let usesRawTerminalMode = runtimeConfiguration.output == .tui
    let terminalCommandHost =
      host as? any TerminalCommandHost
    // Installed before `enterSession()` can throw, so a failed entry retires the
    // run loop's session too. A host whose entry failed rolls back its own
    // partial state and is not asked to leave a terminal session that it never
    // entered.
    var enteredRawTerminalMode = false
    defer {
      isSessionActive = false
      hasPendingProgrammaticTermination = false
      lifecycleCoordinator.shutdown()
      deactivateTerminalHandoffSession()
      if enteredRawTerminalMode {
        do { try terminalCommandHost?.exitSession() } catch {
          // recovery-reported: terminal.restoreFailed
          if let issue = RuntimeIssue.terminalRestoreFailed(error) { reportRuntimeIssue(issue) }
        }
      }
    }
    if usesRawTerminalMode {
      try terminalCommandHost?.enterSession()
      enteredRawTerminalMode = true
      synchronizeInputCapabilities()
      if terminalCommandHost != nil {
        activateTerminalHandoffSession()
      }
    }

    #if os(Android)
      let directPumpState = AndroidDirectRunLoopPumpState<EventPump>()
      let eventPump = makeEventPump(directWake: makeDirectWake(reportingTo: directPumpState))
      directPumpState.eventPump = eventPump
      var session = EventLoopSession(eventPump: eventPump, directPumpState: directPumpState)
    #else
      let eventPump = makeEventPump()
      var session = EventLoopSession(eventPump: eventPump)
    #endif
    renderIntentGenerationAtLastImmediateWake = nil
    eventPumpWake = eventPump.wakeNow
    defer {
      eventPumpWake = nil
      eventPump.cancel()
    }
    var iterator = eventPump.stream.makeAsyncIterator()

    scheduler.requestInvalidation(of: [rootIdentity])
    try await presentFrames(in: &session, eventPump: nil, drainPolicy: .initialPresent)

    // After the initial render establishes the view tree and evaluator
    // closures, enable selective dirty evaluation for subsequent frames.
    // This avoids full root re-evaluation when only small subtrees change.
    renderer.enableSelectiveEvaluation()

    requestNextWake(using: eventPump, acquiredFrames: session.acquiredFrames)

    if let exitReason = consumeProgrammaticTerminationRequest() {
      return try await finishProgrammaticTermination(exitReason, in: &session)
    }

    if let result = try await pullStartupInput(in: &session) {
      return result
    }

    session.syncDirectPumpFrames()
    while await iterator.next() != nil {
      session.syncDirectPumpFrames()
      if let result = try await serviceWake(in: &session) {
        return result
      }
    }

    session.syncDirectPumpFrames()
    _ = terminationDisposition(for: .inputEnded)
    return sessionResult(of: session, exitReason: .inputEnded)
  }

  package func synchronizeInputCapabilities() {
    guard let provider = host as? any TerminalInputCapabilityProviding,
      let configurableReader = terminalInputReader as? any TerminalInputCapabilityConfiguring
    else {
      return
    }
    configurableReader.updateInputCapabilities(provider.resolvedInputCapabilities)
  }

}

final class KeyboardInputAdapter: TerminalInputReading {
  private let inputReader: any InputReading

  init(inputReader: any InputReading) {
    self.inputReader = inputReader
  }

  func inputEvents() -> AsyncStream<InputEvent> {
    let keyEvents = inputReader.events()
    return makeTaskBackedAsyncStream { continuation in
      for await keyPress in keyEvents {
        continuation.yield(InputEvent.key(keyPress))
      }
      continuation.finish()
    }
  }
}
