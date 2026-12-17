import SwiftTUICore

/// A mouse button recognized by the input parser.
public enum MouseButton: Equatable, Sendable {
  case primary
  case middle
  case secondary
}

/// A normalized mouse event emitted by the terminal input parser.
public struct MouseEvent: Equatable, Sendable {
  /// Keyboard modifiers that accompanied the mouse event.
  public typealias Modifiers = EventModifiers

  /// The action represented by the mouse event.
  public enum Kind: Equatable, Sendable {
    case down(MouseButton)
    case up(MouseButton)
    /// End the current pointer stream without activation or release momentum.
    case cancelled
    case moved
    case dragged(MouseButton)
    case scrolled(deltaX: Int, deltaY: Int)
  }

  /// Captured at input ingress and retained through the application queue.
  package var hostGeometryStamp: HostGeometryStamp?
  /// Zero means the device does not report an identifier or tap count.
  package var pointerID = 0
  package var clickCount = 0
  package var isTouch = false

  public var kind: Kind
  public var location: PointerLocation
  public var modifiers: Modifiers
  /// When the event occurred, on the runtime's monotonic clock.
  ///
  /// Threaded into the `LocalPointerEvent` the run loop dispatches, where
  /// gestures derive drag velocity from the interval between events. Tests
  /// stamp deterministic values so velocity does not depend on wall-clock
  /// spacing between scripted events.
  public var timestamp: MonotonicInstant

  public init(
    kind: Kind,
    location: PointerLocation,
    modifiers: Modifiers = [],
    timestamp: MonotonicInstant = .now()
  ) {
    self.kind = kind
    self.location = location
    self.modifiers = modifiers
    self.timestamp = timestamp
  }

  /// Builds a cell-only fallback event for the cell containing `location`.
  ///
  /// For fractional input, pass a `PointerLocation` directly.
  public init(
    kind: Kind,
    location: Point,
    modifiers: Modifiers = [],
    timestamp: MonotonicInstant = .now()
  ) {
    self.init(
      kind: kind,
      location: .cellFallback(location.containingCell),
      modifiers: modifiers,
      timestamp: timestamp
    )
  }

  /// Equality deliberately ignores `timestamp`.
  /// It records *when* an event occurred, not *what* the event is.
  /// Two events are equal if they have the same kind, location, and modifiers.
  /// Thus, a parser or coalescer test does not need to specify wall-clock arrival times.
  public static func == (lhs: MouseEvent, rhs: MouseEvent) -> Bool {
    lhs.kind == rhs.kind
      && lhs.location == rhs.location
      && lhs.modifiers == rhs.modifiers
      && lhs.pointerID == rhs.pointerID && lhs.clickCount == rhs.clickCount
      && lhs.isTouch == rhs.isTouch
      && lhs.hostGeometryStamp == rhs.hostGeometryStamp
  }
}

/// A bracketed-paste burst emitted by the terminal between
/// `ESC[200~` and `ESC[201~`. The `content` is the raw payload with
/// no terminal framing. Callers decide how to interpret the bytes.
/// They send a file drop to `.dropDestination` destinations.
/// They send ordinary pasted text back as character `KeyPress` events.
public struct PasteEvent: Equatable, Sendable {
  public var content: String

  public init(content: String) {
    self.content = content
  }

  /// A runtime reader delivers a size rejection in input order. Carry no
  /// source text and keep the event distinct from an intentional empty paste.
  package private(set) var rejected = false

  package static let oversized: Self = {
    var event = Self(content: "")
    event.rejected = true
    return event
  }()
}

/// A normalized terminal input event.
public enum InputEvent: Equatable, Sendable {
  case key(KeyPress)
  case mouse(MouseEvent)
  case paste(PasteEvent)
  case accessibility(AccessibilityActionRequest)
  case drop(paths: [DroppedPath], context: DropContext)

  /// Convenience for creating a key event with optional modifiers.
  public static func key(
    _ key: Key,
    modifiers: EventModifiers = []
  ) -> Self {
    .key(KeyPress(key, modifiers: modifiers))
  }
}
