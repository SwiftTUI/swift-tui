/// Why pixels do not make a frame, or frames do not make a sequence.
public enum AnimatedImageError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The size of a frame is not above 0, or it is too large to count its pixels.
  case invalidPixelSize(PixelSize)
  /// A frame has a number of pixels that is not its width times its height.
  case pixelCountMismatch(expected: Int, actual: Int)
  /// A sequence has no frames.
  case noFrames
  /// The frames of a sequence do not all have one size.
  case frameSizeMismatch
  /// A sequence does not have one delay for each frame.
  case delayCountMismatch(frames: Int, delays: Int)
  /// The delay of a frame is not above 0.
  case invalidFrameDelay(Duration)
  /// The frame rate is not a finite number above 0.
  case invalidFrameRate(Double)
  /// The loop count is not in `0...65535`, the range that GIF has.
  case invalidLoopCount(Int)

  public var description: String {
    switch self {
    case .invalidPixelSize(let size):
      "A frame cannot have \(size.width) by \(size.height) pixels."
    case .pixelCountMismatch(let expected, let actual):
      "A frame of this size needs \(expected) pixels, and it got \(actual)."
    case .noFrames: "A sequence needs at least one frame."
    case .frameSizeMismatch: "The frames of a sequence need one common pixel size."
    case .delayCountMismatch(let frames, let delays):
      "A sequence needs one delay for each frame. It got \(frames) frames and \(delays) delays."
    case .invalidFrameDelay(let delay): "A frame delay needs to be above 0, and it was \(delay)."
    case .invalidFrameRate(let rate): "A frame rate needs to be above 0, and it was \(rate)."
    case .invalidLoopCount(let count): "A loop count needs to be in 0...65535, and it was \(count)."
    }
  }
}
