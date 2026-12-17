/// A single event on its way to the run loop, with what the runtime knows
/// about how it came in.
///
/// This is the one envelope of an event. A reader makes it, the event pump
/// queues it, and the run loop dispatches it. Each stage fills in the fields
/// it knows and leaves the others `nil`:
///
/// - A reader that keeps provenance (``ScopedInputReading``) sets `origin`,
///   and `lease` and `admission` where it has them.
/// - The event pump sets `arrival` when it queues the event.
///
/// The payload type of an input, ``InputEvent``, is public and carries none
/// of this.
///
/// Declared at module scope (rather than nested in the generic
/// `RunLoop<State, Content>`) so its metatype stays `Sendable`. No field
/// depends on the run loop's generic parameters, and nesting it would force the
/// non-`Sendable` `Content.Type` metatype to be captured by the `@Sendable`
/// direct-handler closures in `makeEventPump` (see `RunLoop+EventPump.swift`).
package struct RuntimeEvent: Sendable {
  /// What happened.
  package enum Payload: Sendable {
    case input(InputEvent)
    /// A versioned browser operation cannot be projected into a standalone
    /// InputEvent without losing the checks it requires at dispatch.
    case editing(BrowserEditingInput)
    case inputEnded
    case signal(RuntimeSignal)
  }

  package var payload: Payload
  /// The host the input came from. `nil` when the reader does not say.
  package var origin: InputOrigin?
  /// The connection that produced the input. A connection can retire while
  /// its input is still queued; see ``isCurrent``.
  package var lease: InputConnectionLease?
  /// The ingress reservation that this event holds until its last queued or
  /// dispatched copy is gone.
  package var admission: InputAdmission?
  /// When the event pump queued the event, and how many raw arrivals it
  /// stands for. `nil` for an event that did not pass through the pump.
  package var arrival: InputArrival?

  package init(
    _ payload: Payload,
    origin: InputOrigin? = nil,
    lease: InputConnectionLease? = nil,
    admission: InputAdmission? = nil,
    arrival: InputArrival? = nil
  ) {
    self.payload = payload
    self.origin = origin
    self.lease = lease
    self.admission = admission
    self.arrival = arrival
  }

  /// An input, with the provenance that its reader knows.
  package static func input(
    _ event: InputEvent,
    origin: InputOrigin? = nil,
    lease: InputConnectionLease? = nil,
    admission: InputAdmission? = nil
  ) -> RuntimeEvent {
    RuntimeEvent(.input(event), origin: origin, lease: lease, admission: admission)
  }

  package static func editing(
    _ input: BrowserEditingInput, lease: InputConnectionLease, admission: InputAdmission? = nil
  ) -> RuntimeEvent {
    RuntimeEvent(.editing(input), origin: .browser, lease: lease, admission: admission)
  }

  /// The end of the input stream.
  package static var inputEnded: RuntimeEvent { RuntimeEvent(.inputEnded) }

  package static func signal(_ signal: RuntimeSignal) -> RuntimeEvent {
    RuntimeEvent(.signal(signal))
  }

  /// The input that this event carries, when it carries one.
  package var input: InputEvent? {
    guard case .input(let event) = payload else { return nil }
    return event
  }

  /// Whether the connection that produced this event is still live. An event
  /// with no lease is always current.
  package var isCurrent: Bool { lease?.isCurrent ?? true }
}

extension RuntimeEvent {
  var coalescibleMouse: MouseEvent? {
    guard case .input(.mouse(let mouse)) = payload, mouse.isCoalescible else { return nil }
    return mouse
  }
}
