public import SwiftTUICore

/// A gesture that recognizes a press held for at least `minimumDuration`.
///
/// `Value == Bool` matches the SwiftUI structure.
/// The recognizer changes to `.ended` if the deadline occurs while the pointer is pressed.
/// It changes to `.failed` if the pointer lifts early or moves past `maximumDistance`.
///
/// ## Terminal-faithful defaults
///
/// `maximumDistance` defaults to `0` cells. Unlike SwiftUI's 10-point
/// default, any continuous cell movement fails the gesture. Pass a positive
/// value to allow pointer drift.
public struct LongPressGesture: Gesture {
  public typealias Value = Bool
  public typealias Body = Never

  public let minimumDuration: Duration
  public let maximumDistance: Double

  public init(
    minimumDuration: Duration = .milliseconds(500),
    maximumDistance: Double = 0
  ) {
    self.minimumDuration = minimumDuration
    self.maximumDistance = maximumDistance
  }

  public static var _needsPointerCapture: Bool { true }

  public var body: Never { neverBody() }

  public func _makeRecognizer(
    context: GestureRecognizerBuildContext
  ) -> AnyGestureRecognizer {
    let deadline = context.makeDeadline()
    return AnyGestureRecognizer(
      LongPressGestureRecognizer(
        minimumDuration: minimumDuration,
        maximumDistance: maximumDistance,
        requestDeadline: { deadline.request($0) },
        cancelDeadline: { deadline.cancel() }
      )
    )
  }
}

@MainActor
final class LongPressGestureRecognizer: GestureRecognizer {
  typealias Value = Bool

  let minimumDuration: Duration
  let maximumDistance: Double
  let requestDeadline: @MainActor @Sendable (MonotonicInstant) -> Void
  private let cancelDeadline: @MainActor @Sendable () -> Void
  private(set) var phase: GestureRecognizerPhase = .possible
  private var pressStart: Point?
  private var deadline: MonotonicInstant?
  private var endedValue: Bool?

  func reArm() {
    guard phase.isTerminal else { return }
    phase = .possible
    pressStart = nil
    deadline = nil
    endedValue = nil
  }

  init(
    minimumDuration: Duration,
    maximumDistance: Double,
    requestDeadline: @escaping @MainActor @Sendable (MonotonicInstant) -> Void,
    cancelDeadline: @escaping @MainActor @Sendable () -> Void = {}
  ) {
    self.minimumDuration = minimumDuration
    self.maximumDistance = maximumDistance
    self.requestDeadline = requestDeadline
    self.cancelDeadline = cancelDeadline
  }

  var isActive: Bool {
    pressStart != nil && !phase.isTerminal
  }

  func replay(events: [LocalPointerEvent]) -> GestureRecognizerEventDisposition {
    replayLatestPress(events: events)
  }

  func handle(event: LocalPointerEvent) -> GestureRecognizerEventDisposition {
    guard !phase.isTerminal else { return .ignored }
    let location = event.location.location
    switch event.kind {
    case .down(.primary):
      pressStart = location
      let target = event.timestamp.advanced(by: minimumDuration)
      deadline = target
      requestDeadline(target)
      return .handled
    case .dragged(.primary):
      guard let start = pressStart else { return .ignored }
      let dx = abs(location.x - start.x)
      let dy = abs(location.y - start.y)
      if dx > maximumDistance || dy > maximumDistance {
        cancelDeadline()
        phase = .failed
        return .failed
      }
      return .handled
    case .up(.primary):
      cancelDeadline()
      guard phase == .possible else {
        return .ignored
      }

      // Deadline wakes are scheduler-driven, so a legitimate long press can
      // still release before the runtime drains the pending deadline frame.
      // Honor the timestamp on the release event and finalize here when the
      // hold duration already crossed the scheduled threshold.
      if let deadline, event.timestamp >= deadline {
        phase = .ended
        endedValue = true
        return .handled
      }

      phase = .failed
      return .failed
    default:
      return .ignored
    }
  }

  func handleDeadline(at instant: MonotonicInstant) -> Bool {
    guard !phase.isTerminal,
      let deadline,
      instant >= deadline
    else { return false }
    cancelDeadline()
    phase = .ended
    endedValue = true
    return true
  }

  func currentValue() -> Bool? { endedValue }

  func tearDown() {
    cancelDeadline()
    if !phase.isTerminal {
      phase = .cancelled
    }
  }
}
