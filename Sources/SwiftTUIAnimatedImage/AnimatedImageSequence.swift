import Synchronization

/// Lazily-populated per-frame PNG byte cache (F153). Reference storage is
/// shared by value copies of the owning sequence, whose frames never change.
private final class EncodedFrameStore: Sendable {
  private let slots = Mutex<[[UInt8]?]>([])

  func encodedData(
    at index: Int,
    frameCount: Int,
    encode: () -> [UInt8]
  ) -> [UInt8] {
    let cached = slots.withLock { slots in
      slots.indices.contains(index) ? slots[index] : nil
    }
    if let cached {
      return cached
    }
    let encoded = encode()
    slots.withLock { slots in
      if slots.count != frameCount {
        slots = Array(repeating: nil, count: frameCount)
      }
      if slots.indices.contains(index) {
        slots[index] = encoded
      }
    }
    return encoded
  }
}

/// A finite set of pre-composed frames and display delays.
///
/// Its parts depend on each other, so a sequence does not change. Make another
/// one from ``frames``, ``frameDelays`` and ``loopCount`` to change a part.
public struct AnimatedImageSequence: Equatable, Hashable, Sendable {
  /// The frames: at least one, all of one pixel size.
  public let frames: [AnimatedImageFrame]
  internal let delayNanoseconds: [UInt64]
  /// GIF repeat count: `nil` means play once, `0` repeats forever, and a
  /// positive value repeats that many times after the initial play.
  /// Valid finite repeat counts are 1...65535. Programmatic initializers
  /// without this argument retain their historical infinite-loop default.
  public let loopCount: Int?
  private let encodedFrameStore = EncodedFrameStore()

  /// PNG bytes for the frame at `index`, encoded once per frame (F153):
  /// playback loops and body re-evaluations reuse the cached encoding
  /// instead of re-running the encoder on every tick.
  internal func encodedImageData(at index: Int) -> [UInt8] {
    encodedFrameStore.encodedData(at: index, frameCount: frames.count) {
      frames[index].imageData
    }
  }

  // The encoded-frame store is derived data and deliberately excluded: equality and hashing speak for the
  // authored value — frames and delays — exactly as the synthesized
  // conformances did before the cache existed.
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.frames == rhs.frames && lhs.delayNanoseconds == rhs.delayNanoseconds
      && lhs.loopCount == rhs.loopCount
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(frames)
    hasher.combine(delayNanoseconds)
    hasher.combine(loopCount)
  }

  public var frameDelays: [Duration] {
    delayNanoseconds.map { delay in
      let clamped = delay > UInt64(Int64.max) ? Int64.max : Int64(delay)
      return .nanoseconds(clamped)
    }
  }

  /// - Throws: ``AnimatedImageError`` when there are no frames, when their sizes
  ///   differ, or when the rate is not a finite number above 0.
  public init(
    frames: [AnimatedImageFrame],
    framesPerSecond: Double
  ) throws(AnimatedImageError) {
    try self.init(frames: frames, framesPerSecond: framesPerSecond, loopCount: 0)
  }

  /// - Throws: ``AnimatedImageError`` when there are no frames, when their sizes
  ///   differ, when the rate is not a finite number above 0, or when the loop
  ///   count is not in `0...65535`.
  public init(
    frames: [AnimatedImageFrame], framesPerSecond: Double, loopCount: Int?
  ) throws(AnimatedImageError) {
    guard framesPerSecond.isFinite, framesPerSecond > 0 else {
      throw .invalidFrameRate(framesPerSecond)
    }
    let period = (1_000_000_000.0 / framesPerSecond).rounded()
    // A period past `UInt64` nanoseconds saturates like an enormous
    // `frameDelays` duration. `Double(UInt64.max)` rounds up to 2^64, the
    // first value that does not convert.
    let delay = period >= Double(UInt64.max) ? UInt64.max : UInt64(max(1, period))
    try self.init(
      frames: frames,
      delayNanoseconds: Array(repeating: delay, count: frames.count), loopCount: loopCount
    )
  }

  /// - Throws: ``AnimatedImageError`` when there are no frames, when their sizes
  ///   differ, or when there is not one delay above 0 for each frame.
  public init(
    frames: [AnimatedImageFrame],
    frameDelays: [Duration]
  ) throws(AnimatedImageError) {
    try self.init(frames: frames, frameDelays: frameDelays, loopCount: 0)
  }

  /// - Throws: ``AnimatedImageError`` when there are no frames, when their sizes
  ///   differ, when there is not one delay above 0 for each frame, or when the
  ///   loop count is not in `0...65535`.
  public init(
    frames: [AnimatedImageFrame], frameDelays: [Duration], loopCount: Int?
  ) throws(AnimatedImageError) {
    if let delay = frameDelays.first(where: { $0 <= .zero }) {
      throw .invalidFrameDelay(delay)
    }
    try self.init(
      frames: frames,
      delayNanoseconds: frameDelays.map(Self.nanoseconds), loopCount: loopCount
    )
  }

  internal init(
    frames: [AnimatedImageFrame],
    delayNanoseconds: [UInt64], loopCount: Int? = 0
  ) throws(AnimatedImageError) {
    guard let size = frames.first?.pixelSize else { throw .noFrames }
    guard frames.allSatisfy({ $0.pixelSize == size }) else { throw .frameSizeMismatch }
    guard frames.count == delayNanoseconds.count else {
      throw .delayCountMismatch(frames: frames.count, delays: delayNanoseconds.count)
    }
    if let loopCount, !(0...65535).contains(loopCount) { throw .invalidLoopCount(loopCount) }
    self.frames = frames
    self.delayNanoseconds = delayNanoseconds.map { max(1, $0) }
    self.loopCount = loopCount
  }

  private static func nanoseconds(
    for duration: Duration
  ) -> UInt64 {
    let components = duration.components

    let seconds = components.seconds > 0 ? UInt64(components.seconds) : 0
    let secondNanoseconds: UInt64
    if seconds > UInt64.max / 1_000_000_000 {
      secondNanoseconds = UInt64.max
    } else {
      secondNanoseconds = seconds * 1_000_000_000
    }

    let attoseconds = components.attoseconds > 0 ? UInt64(components.attoseconds) : 0
    let fractionalNanoseconds = (attoseconds + 999_999_999) / 1_000_000_000

    let (total, overflow) = secondNanoseconds.addingReportingOverflow(fractionalNanoseconds)
    return overflow ? UInt64.max : max(1, total)
  }
}
