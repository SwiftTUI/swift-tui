public import SwiftTUICore

/// Ordered pointer samples captured during the current gesture.
///
/// The sample `location` is expressed in the gesture value's coordinate space.
/// The `pointer` retains the original event-level provenance for callers that
/// need to inspect precision, containing cell, or raw host/protocol pixels.
///
/// `PointerPath` is complete for one in-flight gesture: samples are retained
/// from pointer-down through the current value and cleared when the recognizer
/// tears down. To keep the samples after the gesture, save them in app state.
/// A committed sketch stroke is one example.
public struct PointerPath: Equatable, Hashable, Sendable, RandomAccessCollection {
  public struct Sample: Equatable, Hashable, Sendable {
    /// The button held during this sample.
    public enum Button: Hashable, Sendable {
      /// The primary button or a touch.
      case primary
      /// The middle button.
      case middle
      /// The secondary button.
      case secondary
    }

    /// Modifiers held at event time.
    public var modifiers: EventModifiers
    /// Active button at event time.
    public var button: Button
    /// Host pointer identifier, or zero for a single anonymous pointer.
    public var pointerID: Int
    /// Consecutive click count, or zero when the device omits it.
    public var clickCount: Int
    /// Whether the event originated on a touch screen.
    public var isTouch: Bool
    /// Host layout revision used to produce the sample.
    public var geometryRevision: UInt64?

    /// The sample location in the gesture value's coordinate space.
    public var location: Point
    /// The monotonic timestamp attached to the pointer event.
    public var time: MonotonicInstant
    /// The original pointer event location and precision provenance.
    public var pointer: PointerLocation

    /// Creates a sample with its event-time button, modifiers and pointer identity.
    /// Supply a geometry revision when the source can identify the presented frame.
    public init(
      location: Point,
      time: MonotonicInstant,
      pointer: PointerLocation,
      modifiers: EventModifiers = [], button: Button = .primary,
      pointerID: Int = 0, clickCount: Int = 0, isTouch: Bool = false,
      geometryRevision: UInt64? = nil
    ) {
      self.modifiers = modifiers
      self.button = button
      self.pointerID = pointerID
      self.clickCount = clickCount
      self.isTouch = isTouch
      self.geometryRevision = geometryRevision
      self.location = location
      self.time = time
      self.pointer = pointer
    }
  }

  private var samples: [Sample]

  public init(
    _ samples: [Sample] = []
  ) {
    self.samples = samples
  }

  public var startIndex: Int { samples.startIndex }
  public var endIndex: Int { samples.endIndex }

  public subscript(position: Int) -> Sample {
    samples[position]
  }
}
