/// Displays a finite pre-composed image sequence.
public struct AnimatedImage: View {
  /// The sequence, or `nil` when the frames that the view was made with do not
  /// make one. The view then draws nothing and raises the runtime issue
  /// `argument.invalidValue`.
  public var sequence: AnimatedImageSequence?
  private var problem: AnimatedImageError?
  @State private var frameIndex = 0
  @State private var activeSequence: AnimatedImageSequence?

  public init(
    _ sequence: AnimatedImageSequence
  ) {
    self.sequence = sequence
  }

  public init(
    frames: [AnimatedImageFrame],
    framesPerSecond: Double
  ) {
    self.init { () throws(AnimatedImageError) in
      try AnimatedImageSequence(frames: frames, framesPerSecond: framesPerSecond)
    }
  }

  public init(
    frames: [AnimatedImageFrame],
    frameDelays: [Duration]
  ) {
    self.init { () throws(AnimatedImageError) in
      try AnimatedImageSequence(frames: frames, frameDelays: frameDelays)
    }
  }

  private init(making sequence: () throws(AnimatedImageError) -> AnimatedImageSequence) {
    do {
      self.sequence = try sequence()
    } catch {
      // recovery-reported: argument.invalidValue, when the body is evaluated.
      problem = error
    }
  }

  public init(
    gifData data: [UInt8]
  ) throws {
    self.init(try AnimatedGIF.decode(data: data))
  }

  public init(
    gifContentsOf path: String
  ) throws {
    self.init(try AnimatedGIF.decode(contentsOf: path))
  }

  public var body: some View {
    let _ = reportMissingSequence()
    EnvironmentReader(\.renderingReduceMotion) { accessibilityReduceMotion in
      if let sequence {
        animatedImageBody(sequence, accessibilityReduceMotion: accessibilityReduceMotion)
      }
    }
  }

  private func reportMissingSequence() {
    guard sequence == nil, let problem else { return }
    RuntimeIssueMailbox.record(
      .invalidArgument(.animatedImageFrames, detail: problem.description))
  }

  @ViewBuilder
  private func animatedImageBody(
    _ sequence: AnimatedImageSequence, accessibilityReduceMotion: Bool
  ) -> some View {
    let frameIndex = accessibilityReduceMotion ? 0 : boundedFrameIndex(in: sequence)
    let image = Image(data: sequence.encodedImageData(at: frameIndex))
    if sequence.frames.count > 1 && !accessibilityReduceMotion {
      image.task(id: sequence) { @MainActor in
        await play(sequence)
      }
    } else {
      image
    }
  }

  private func boundedFrameIndex(in sequence: AnimatedImageSequence) -> Int {
    activeSequence == sequence ? min(frameIndex, sequence.frames.count - 1) : 0
  }

  @MainActor
  private func play(_ sequence: AnimatedImageSequence) async {
    await AnimatedImagePlayback.run(
      sequence,
      onFrame: { index in
        activeSequence = sequence
        frameIndex = index
      })
  }
}
