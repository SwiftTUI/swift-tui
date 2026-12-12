/// A fully-composited frame in an animated image sequence.
public struct AnimatedImageFrame: Equatable, Hashable, Sendable {
  public let pixelSize: PixelSize
  /// The pixels, row by row.
  public let pixels: [AnimatedImagePixel]

  /// - Throws: ``AnimatedImageError`` when the size is not above 0, or when the
  ///   pixels do not fill it.
  public init(
    pixelSize: PixelSize,
    pixels: [AnimatedImagePixel]
  ) throws(AnimatedImageError) {
    let (count, overflow) = pixelSize.width.multipliedReportingOverflow(by: pixelSize.height)
    guard pixelSize.width > 0, pixelSize.height > 0, !overflow else {
      throw .invalidPixelSize(pixelSize)
    }
    guard pixels.count == count else {
      throw .pixelCountMismatch(expected: count, actual: pixels.count)
    }
    self.pixelSize = pixelSize
    self.pixels = pixels
  }

  public init(
    width: Int,
    height: Int,
    pixels: [AnimatedImagePixel]
  ) throws(AnimatedImageError) {
    try self.init(
      pixelSize: PixelSize(width: width, height: height),
      pixels: pixels
    )
  }

  /// PNG bytes for rendering this frame through `Image(data:)`.
  public var imageData: [UInt8] {
    AnimatedImagePNGEncoder.encode(frame: self)
  }
}
