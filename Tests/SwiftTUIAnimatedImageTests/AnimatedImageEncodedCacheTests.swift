import Testing

@testable import SwiftTUIAnimatedImage

/// F153 — `AnimatedImageSequence` caches each frame's encoded PNG bytes so
/// playback ticks stop re-running the encoder. These tests pin the cache
/// contract: cached bytes match a fresh encode, and repeated reads serve the
/// same storage.
@Suite
struct AnimatedImageEncodedCacheTests {
  private static func makeFrame(seed: UInt8) throws -> AnimatedImageFrame {
    let width = 8
    let height = 4
    let pixels = (0..<(width * height)).map { ordinal in
      AnimatedImagePixel(
        red: UInt8((ordinal + Int(seed)) % 256),
        green: seed,
        blue: UInt8(ordinal % 256),
        alpha: 255
      )
    }
    return try AnimatedImageFrame(width: width, height: height, pixels: pixels)
  }

  @Test("cached bytes match a fresh per-frame encode")
  func cachedBytesMatchFreshEncode() throws {
    let sequence = try AnimatedImageSequence(
      frames: [Self.makeFrame(seed: 1), Self.makeFrame(seed: 2)],
      framesPerSecond: 30
    )
    for index in sequence.frames.indices {
      #expect(sequence.encodedImageData(at: index) == sequence.frames[index].imageData)
    }
  }

  @Test("repeated reads serve the cached encoding")
  func repeatedReadsServeCachedStorage() throws {
    let sequence = try AnimatedImageSequence(
      frames: [Self.makeFrame(seed: 3)],
      framesPerSecond: 30
    )
    let first = sequence.encodedImageData(at: 0)
    let second = sequence.encodedImageData(at: 0)
    // Same storage instance proves the second read was a cache hit rather
    // than a fresh encode (equal values could come from either).
    #expect(
      first.withUnsafeBufferPointer { firstBuffer in
        second.withUnsafeBufferPointer { secondBuffer in
          unsafe firstBuffer.baseAddress == secondBuffer.baseAddress
        }
      }
    )
  }

  @Test("a sequence made from another one's parts has bytes of its own")
  func sequencesStayIsolated() throws {
    let original = try AnimatedImageSequence(
      frames: [Self.makeFrame(seed: 6)],
      framesPerSecond: 30
    )
    _ = original.encodedImageData(at: 0)
    let changed = try AnimatedImageSequence(
      frames: [Self.makeFrame(seed: 7)], frameDelays: original.frameDelays,
      loopCount: original.loopCount)
    #expect(original.encodedImageData(at: 0) == original.frames[0].imageData)
    #expect(changed.encodedImageData(at: 0) == changed.frames[0].imageData)
    #expect(original.encodedImageData(at: 0) != changed.encodedImageData(at: 0))
  }

  @Test("equality and hashing ignore the cache population state")
  func equalitySpeaksForAuthoredValue() throws {
    let populated = try AnimatedImageSequence(
      frames: [Self.makeFrame(seed: 8)],
      framesPerSecond: 30
    )
    _ = populated.encodedImageData(at: 0)
    let fresh = try AnimatedImageSequence(
      frames: [Self.makeFrame(seed: 8)],
      framesPerSecond: 30
    )
    #expect(populated == fresh)
    #expect(populated.hashValue == fresh.hashValue)
  }
}
