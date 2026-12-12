import SwiftTUICore

/// A view that drives its content with a value interpolated along keyframes.
///
/// Matches SwiftUI's `KeyframeAnimator`. Two modes:
///
/// ### Trigger mode
///
/// `init(initialValue:trigger:content:keyframes:)` runs the keyframes once
/// each time `trigger` changes. The initial appearance is not a change: the
/// content renders at `initialValue` until the first trigger change. A change
/// mid-flight restarts the keyframes from the *current* interpolated value
/// (and carries its velocity into a leading cubic or spring keyframe), so a
/// quick double trigger never jumps back to the start.
///
/// ```swift
/// struct Marker { var y = 0.0; var opacity = 1.0 }
///
/// @State private var taps = 0
/// KeyframeAnimator(initialValue: Marker(), trigger: taps) { marker in
///   Text("★")
///     .offset(x: 0, y: Int(marker.y.rounded()))
///     .opacity(marker.opacity)
/// } keyframes: { _ in
///   KeyframeTrack(\.y) {
///     CubicKeyframe(-3, duration: .milliseconds(400))
///     SpringKeyframe(0, spring: .bouncy)
///   }
///   KeyframeTrack(\.opacity) {
///     LinearKeyframe(0.4, duration: .milliseconds(200))
///     LinearKeyframe(1, duration: .milliseconds(600))
///   }
/// }
/// Button("bounce") { taps += 1 }
/// ```
///
/// ### Repeating mode
///
/// `init(initialValue:repeating:content:keyframes:)` starts on appearance;
/// with `repeating: true` (the default) the keyframes loop from
/// `initialValue` for as long as the view is on screen, and with
/// `repeating: false` they run once.
///
/// ### How it animates
///
/// The animator re-evaluates `content` on the ``AnimationTimelineSchedule``
/// cadence (about 20 updates per second) with a fresh value each time, the
/// way ``TimelineView`` does, and every state write it makes snaps. The
/// content subtree does not take part in implicit animation: an enclosing
/// `withAnimation` scope or ``View/animation(_:value:)`` cannot layer a
/// curve on top of the keyframe-driven values, and transitions inside the
/// content are suppressed. Keep `content` cheap; it runs on every tick.
///
/// `Int` properties step (`VectorArithmetic` scaling truncates); prefer
/// `Double` tracks and round in `content`.
///
/// ### Reduce motion
///
/// Enabling reduce motion during a triggered run settles its original
/// timeline at its end value. Restoring motion does not replay that trigger.
///
/// Under reduce motion a trigger change writes the keyframes' end value at
/// once, and repeating mode rests at `initialValue` without starting a task.
/// A non-repeating run started on appearance shows its end value from the
/// first frame, and one that reduce motion settles mid-run lands there too.
/// Restoring motion does not replay it.
public struct KeyframeAnimator<Value: Sendable, KeyframePath: Keyframes, Content: View>: View
where KeyframePath.Value == Value {
  private enum Mode {
    case trigger(KeyframeTriggerKey)
    case onAppear(repeating: Bool)
  }

  private let initialValue: Value
  private let mode: Mode
  private let content: @MainActor (Value) -> Content
  private let keyframes: @MainActor (Value) -> KeyframePath
  /// The state owner scope of the body that created `content`. The closure
  /// is evaluated inside this animator's body, where the ambient context is
  /// the animator's own; a `@State` the enclosing view owns must still read
  /// through the enclosing owner (the ``EnvironmentReader`` shape), or it
  /// mints a seed-valued location under the animator's node.
  private let contentStateOwnerScope: StateOwnerScope?

  @State private var value: Value
  /// The initial trigger or the trigger the last run started for. Archived
  /// with the view, so a dormant-tab re-mount whose trigger did not change
  /// does not replay.
  @State private var lastRunTrigger: KeyframeTriggerKey?
  /// The timeline in flight, for retrigger continuity.
  @State private var flight: KeyframeFlight<Value>?
  /// Whether reduce motion settled a non-repeating appearance run at its
  /// end, so restoring motion leaves it there.
  @State private var oneShotSettled = false

  /// Creates an animator that runs its keyframes once per `trigger` change.
  public init(
    initialValue: Value,
    trigger: some Equatable,
    @ViewBuilder content: @escaping @MainActor (Value) -> Content,
    @KeyframesBuilder<Value> keyframes: @escaping @MainActor (Value) -> KeyframePath
  ) {
    self.initialValue = initialValue
    let triggerKey = KeyframeTriggerKey(trigger)
    mode = .trigger(triggerKey)
    self.content = content
    self.keyframes = keyframes
    contentStateOwnerScope = currentStateOwnerScope()
    _value = State(wrappedValue: initialValue)
    // Mount must establish the baseline before its task can be cancelled by
    // a trigger change. Existing graph state still wins on body re-evaluation
    // and dormant-tab restoration.
    _lastRunTrigger = State(wrappedValue: triggerKey)
  }

  /// Creates an animator that starts on appearance and, when `repeating`,
  /// loops for as long as the view is on screen.
  public init(
    initialValue: Value,
    repeating: Bool = true,
    @ViewBuilder content: @escaping @MainActor (Value) -> Content,
    @KeyframesBuilder<Value> keyframes: @escaping @MainActor (Value) -> KeyframePath
  ) {
    self.initialValue = initialValue
    mode = .onAppear(repeating: repeating)
    self.content = content
    self.keyframes = keyframes
    contentStateOwnerScope = currentStateOwnerScope()
    _value = State(wrappedValue: initialValue)
  }

  public var body: some View {
    EnvironmentReader(\.renderingReduceMotion) { reduceMotion in
      animatorBody(reduceMotion: reduceMotion)
    }
  }

  @ViewBuilder
  private func animatorBody(reduceMotion: Bool) -> some View {
    // Touch the task-written state in body so each slot binds to this
    // instance during body evaluation (the PhaseAnimator/TimelineView
    // trick): a first access from inside `.task` would land on the seed.
    _ = lastRunTrigger
    _ = flight
    _ = oneShotSettled
    switch mode {
    case .trigger(let trigger):
      keyframeContent
        .task(id: KeyframeTriggerTaskKey(trigger: trigger, reduceMotion: reduceMotion)) {
          @MainActor in
          await runTriggered(trigger, reduceMotion: reduceMotion)
        }
    case .onAppear(let repeating):
      if reduceMotion {
        if !repeating {
          // A single run has an end, so it shows there at once, as a trigger
          // change does, rather than resting at a start the keyframes leave.
          let end = oneShotSettled ? value : oneShotEndValue
          keyframeContent(showing: end)
            .task { @MainActor in
              guard !Task.isCancelled, !oneShotSettled else { return }
              value = end
              flight = nil
              oneShotSettled = true
            }
        } else if flight != nil {
          keyframeContent
            .task { @MainActor in
              guard !Task.isCancelled else { return }
              value = initialValue
              flight = nil
            }
        } else {
          keyframeContent
        }
      } else if !repeating, oneShotSettled {
        keyframeContent
      } else {
        keyframeContent
          .task { @MainActor in
            await runFromAppearance(repeating: repeating)
          }
      }
    }
  }

  /// The content under an authored `disablesAnimations` transaction: every
  /// node below carries a `.disabled` snapshot the controller consults before
  /// any frame segment, so keyframe-driven slots never pick up an ancestor's
  /// animation.
  private var keyframeContent: some View {
    // Read this animator's own slot under its own context, then evaluate the
    // enclosing view's closure under the context that authored it.
    keyframeContent(showing: value)
  }

  private func keyframeContent(showing current: Value) -> some View {
    withStateOwnerScope(contentStateOwnerScope) { content(current) }
      .transaction { $0.disablesAnimations = true }
  }

  /// Where a non-repeating appearance run ends: the end of the run in
  /// flight, or of a fresh run from `initialValue`.
  private var oneShotEndValue: Value {
    let timeline =
      flight?.timeline
      ?? KeyframeTimeline(initialValue: initialValue, keyframes: keyframes(initialValue))
    return timeline.value(time: timeline.duration)
  }

  // MARK: - Drivers

  @MainActor
  private func runTriggered(_ trigger: KeyframeTriggerKey, reduceMotion: Bool) async {
    guard let previous = lastRunTrigger else {
      // Defensively establish a baseline for uninitialized trigger history.
      lastRunTrigger = trigger
      return
    }
    guard previous != trigger else {
      // A policy restart must settle the original timeline. Rebuilding from
      // the current value would change relative keyframe endpoints.
      if reduceMotion, let inFlight = flight {
        value = inFlight.timeline.value(time: inFlight.timeline.duration)
        flight = nil
      }
      // Other unchanged-trigger replays (including dormant tabs) stay quiet.
      return
    }
    lastRunTrigger = trigger

    let start = MonotonicInstant.now()
    var timeline = KeyframeTimeline(initialValue: value, keyframes: keyframes(value))
    if let inFlight = flight {
      // Retrigger mid-flight: start from the current value with its velocity.
      timeline = timeline.continuing(
        from: inFlight.timeline,
        at: inFlight.start.duration(to: start)
      )
    }
    if reduceMotion {
      flight = nil
      value = timeline.value(time: timeline.duration)
      return
    }
    flight = KeyframeFlight(timeline: timeline, start: start)
    await drive(timeline, from: start, repeating: false)
  }

  @MainActor
  private func runFromAppearance(repeating: Bool) async {
    let start = MonotonicInstant.now()
    let timeline = KeyframeTimeline(
      initialValue: initialValue,
      keyframes: keyframes(initialValue)
    )
    flight = KeyframeFlight(timeline: timeline, start: start)
    await drive(timeline, from: start, repeating: repeating)
  }

  /// Ticks `timeline` on the animation schedule from `start`, writing the
  /// sampled value each tick and, when not repeating, the end value exactly
  /// once. Lag recovery follows ``TimelineView``: a tick that is already due
  /// renders now and re-anchors the grid so the loop always suspends before
  /// its next write.
  @MainActor
  private func drive(
    _ timeline: KeyframeTimeline<Value>,
    from start: MonotonicInstant,
    repeating: Bool
  ) async {
    let duration = timeline.duration
    guard duration > .zero else {
      value = timeline.value(time: .zero)
      flight = nil
      return
    }
    let cycleSeconds = duration.totalSeconds
    let schedule = AnimationTimelineSchedule()
    var iterator = schedule.entries(from: start, mode: .normal).makeIterator()
    // The start instant itself carries the value already on screen.
    _ = iterator.next()

    while !Task.isCancelled {
      guard let next = iterator.next() else { return }
      let now = MonotonicInstant.now()
      let tick: MonotonicInstant
      switch timelineTickPlan(delay: now.duration(to: next)) {
      case .sleep(let delay):
        // recovery-ok: cancelled, and the code below asks for that.
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled else { return }
        tick = next
      case .renderNowAndReanchor:
        tick = now
        iterator = schedule.entries(from: now, mode: .normal).makeIterator()
        _ = iterator.next()
      }

      var elapsed = start.duration(to: tick)
      if repeating {
        elapsed = .seconds(elapsed.totalSeconds.truncatingRemainder(dividingBy: cycleSeconds))
      } else if elapsed >= duration {
        value = timeline.value(time: duration)
        flight = nil
        return
      }
      value = timeline.value(time: elapsed)
    }
  }
}

// MARK: - Support types

/// A timeline in flight and the instant it started, kept in view state so a
/// retrigger can sample the outgoing velocity.
struct KeyframeFlight<Value> {
  var timeline: KeyframeTimeline<Value>
  var start: MonotonicInstant
}

/// Value-equality key over an opened `Equatable` trigger (the
/// `TimelineView.TaskKey` shape): the trigger keeps SwiftUI's `some Equatable`
/// bound, and comparison opens the concrete type so distinct values never
/// alias. A changed trigger type compares unequal.
struct KeyframeTriggerKey: Equatable {
  let base: any Equatable

  init(_ base: some Equatable) {
    self.base = base
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    func open<T: Equatable>(_ lhsBase: T) -> Bool {
      guard let rhsBase = rhs.base as? T else {
        return false
      }
      return lhsBase == rhsBase
    }
    return open(lhs.base)
  }
}

/// The `.task(id:)` key for trigger mode: the trigger plus the reduce-motion
/// arm, so a motion-policy flip restarts the driver with the right behavior.
struct KeyframeTriggerTaskKey: Equatable {
  let trigger: KeyframeTriggerKey
  let reduceMotion: Bool
}
