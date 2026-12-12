import SwiftTUI
import SwiftTUICore
@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUIAnimatedImage

/// What the animated image types do with pixels and frames that do not fit. A
/// frame and a sequence draw nothing by themselves, so they throw. The view
/// has a place to draw, so it reports.
@Suite("Invalid arguments of an animated image")
struct AnimatedImageArgumentTests {
  enum BadArgument: String, CaseIterable, Sendable {
    case pixelSize, hugePixelSize, pixelCount, noFrames, frameSizes, delayCount, delay, frameRate
    case loopCount

    func use() throws(AnimatedImageError) {
      let pixel = AnimatedImagePixel(red: 1, green: 2, blue: 3)
      let frame = try AnimatedImageFrame(width: 1, height: 1, pixels: [pixel])
      switch self {
      case .pixelSize: _ = try AnimatedImageFrame(width: 0, height: 0, pixels: [])
      case .hugePixelSize: _ = try AnimatedImageFrame(width: .max, height: 2, pixels: [])
      case .pixelCount: _ = try AnimatedImageFrame(width: 2, height: 1, pixels: [pixel])
      case .noFrames: _ = try AnimatedImageSequence(frames: [], framesPerSecond: 10)
      case .frameSizes:
        let other = try AnimatedImageFrame(width: 2, height: 1, pixels: [pixel, pixel])
        _ = try AnimatedImageSequence(frames: [frame, other], framesPerSecond: 10)
      case .delayCount: _ = try AnimatedImageSequence(frames: [frame], frameDelays: [])
      case .delay: _ = try AnimatedImageSequence(frames: [frame], frameDelays: [.zero])
      case .frameRate: _ = try AnimatedImageSequence(frames: [frame], framesPerSecond: -1)
      case .loopCount:
        _ = try AnimatedImageSequence(frames: [frame], framesPerSecond: 10, loopCount: -1)
      }
    }

    var error: AnimatedImageError {
      switch self {
      case .pixelSize: .invalidPixelSize(PixelSize(width: 0, height: 0))
      case .hugePixelSize: .invalidPixelSize(PixelSize(width: .max, height: 2))
      case .pixelCount: .pixelCountMismatch(expected: 2, actual: 1)
      case .noFrames: .noFrames
      case .frameSizes: .frameSizeMismatch
      case .delayCount: .delayCountMismatch(frames: 1, delays: 0)
      case .delay: .invalidFrameDelay(.zero)
      case .frameRate: .invalidFrameRate(-1)
      case .loopCount: .invalidLoopCount(-1)
      }
    }
  }

  @Test("parts that do not fit are an error", arguments: BadArgument.allCases)
  func refused(_ argument: BadArgument) {
    #expect(throws: argument.error) { try argument.use() }
  }

  @Test("a frame rate that is not a number above 0 is an error")
  func frameRates() throws {
    let frame = try AnimatedImageFrame(
      width: 1, height: 1, pixels: [.init(red: 1, green: 2, blue: 3)])
    for rate in [Double.nan, .infinity, 0] {
      #expect(throws: AnimatedImageError.self) {
        try AnimatedImageSequence(frames: [frame], framesPerSecond: rate)
      }
    }
  }

  @Test("a view whose frames make no sequence draws nothing and reports it")
  @MainActor func view() throws {
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 6, height: 2), expecting: [.Argument.invalidValue]
    ) {
      VStack(alignment: .leading, spacing: 0) {
        AnimatedImage(frames: [], framesPerSecond: 10)
        Text("ab")
      }
    }
    #expect(harness.runtimeIssues.map(\.reason) == [.init(InvalidArgument.animatedImageFrames)])
    #expect(harness.runtimeIssues.first?.detail == AnimatedImageError.noFrames.description)
    #expect(harness.frame.lines.first?.hasPrefix("ab") == true)
  }
}
