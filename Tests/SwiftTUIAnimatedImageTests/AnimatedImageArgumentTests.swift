import SwiftTUI
import Testing

@testable import SwiftTUIAnimatedImage

/// What the animated image types do with pixels and frames that do not fit.
@Suite("Invalid arguments of an animated image")
struct AnimatedImageArgumentTests {
  enum BadArgument: String, CaseIterable, Codable, Sendable {
    case pixelSize, pixelCount, noFrames, frameSizes, delayCount, delay, frameRate, loopCount
    case changedLoopCount, changedFrames

    func use() {
      let pixel = AnimatedImagePixel(red: 1, green: 2, blue: 3)
      let frame = AnimatedImageFrame(width: 1, height: 1, pixels: [pixel])
      var sequence = AnimatedImageSequence(frames: [frame], framesPerSecond: 10)
      switch self {
      case .pixelSize: _ = AnimatedImageFrame(width: 0, height: 0, pixels: [])
      case .pixelCount: _ = AnimatedImageFrame(width: 2, height: 1, pixels: [pixel])
      case .noFrames: _ = AnimatedImageSequence(frames: [], framesPerSecond: 10)
      case .frameSizes:
        let other = AnimatedImageFrame(width: 2, height: 1, pixels: [pixel, pixel])
        _ = AnimatedImageSequence(frames: [frame, other], framesPerSecond: 10)
      case .delayCount: _ = AnimatedImageSequence(frames: [frame], frameDelays: [])
      case .delay: _ = AnimatedImageSequence(frames: [frame], frameDelays: [.zero])
      case .frameRate: _ = AnimatedImageSequence(frames: [frame], framesPerSecond: .nan)
      case .loopCount:
        _ = AnimatedImageSequence(frames: [frame], framesPerSecond: 10, loopCount: -1)
      case .changedLoopCount: sequence.loopCount = 65536
      case .changedFrames: sequence.frames = []
      }
    }
  }

  @Test("parts that do not fit end the process", arguments: BadArgument.allCases)
  func traps(_ argument: BadArgument) async {
    await #expect(processExitsWith: .failure) { [argument] in argument.use() }
  }
}
