import Foundation
import SwiftTUI
@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUIAnimatedImage

@MainActor
@Suite
struct AnimatedImageTests {
  @Test("file decoding enforces the input limit at the file boundary")
  func gifFileByteLimit() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let frame = try AnimatedImageFrame(
      width: 1, height: 1, pixels: [.init(red: 1, green: 2, blue: 3)])
    let sequence = try AnimatedImageSequence(frames: [frame], framesPerSecond: 10)
    let bytes = try AnimatedGIF.encode(sequence)
    try Data(bytes).write(to: url)
    #expect(try AnimatedGIF.decode(contentsOf: url.path, byteLimit: bytes.count).frames == [frame])
    #expect(throws: (any Error).self) {
      try AnimatedGIF.decode(contentsOf: url.path, byteLimit: bytes.count - 1)
    }
  }

  #if os(macOS) || os(Linux)
    @Test("GIF byte limits also apply when reading a pipe")
    func gifStreamByteLimit() throws {
      let frame = try AnimatedImageFrame(
        width: 1, height: 1, pixels: [.init(red: 1, green: 2, blue: 3)])
      let bytes = try AnimatedGIF.encode(.init(frames: [frame], framesPerSecond: 10))
      func readPipe(limit: Int) throws -> AnimatedImageSequence {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data(bytes))
        try pipe.fileHandleForWriting.close()
        return try withExtendedLifetime(pipe) {
          try AnimatedGIF.decode(
            contentsOf: "/dev/fd/\(pipe.fileHandleForReading.fileDescriptor)", byteLimit: limit)
        }
      }
      #expect(try readPipe(limit: bytes.count).frames == [frame])
      #expect(throws: (any Error).self) { try readPipe(limit: bytes.count - 1) }
    }
  #endif

  @Test("GIF encoding and decoding round-trips pre-composed frames and delays")
  func gifEncodingAndDecodingRoundTripsFramesAndDelays() throws {
    let sequence = try AnimatedImageSequence(
      frames: [
        Self.frame(red: 255, green: 0, blue: 0),
        Self.frame(red: 0, green: 0, blue: 255),
      ],
      frameDelays: [.milliseconds(50), .milliseconds(120)]
    )

    let encoded = try AnimatedGIF.encode(sequence)
    let decoded = try AnimatedGIF.decode(data: encoded)

    #expect(decoded.frames.count == 2)
    #expect(decoded.frameDelays == [.milliseconds(50), .milliseconds(120)])
    #expect(decoded.frames.map(\.pixels) == sequence.frames.map(\.pixels))
  }

  @Test("GIF export saturates enormous frame delays without overflow")
  func saturatedGIFDelays() throws {
    let frame = try Self.frame(red: 255, green: 0, blue: 0)
    let sequences = [
      try AnimatedImageSequence(frames: [frame], framesPerSecond: Double.leastNonzeroMagnitude),
      try AnimatedImageSequence(frames: [frame], framesPerSecond: 1e-11),
      try AnimatedImageSequence(frames: [frame], frameDelays: [.seconds(Int64.max)]),
    ]
    for sequence in sequences {
      let decoded = try AnimatedGIF.decode(data: AnimatedGIF.encode(sequence))
      #expect(decoded.frameDelays == [.milliseconds(655_350)])
    }
  }

  @Test("GIF export rounds up then clamps to the format's delay range")
  func gifDelayBoundaries() throws {
    let frame = try Self.frame(red: 255, green: 0, blue: 0)
    #expect(delayCentiseconds(forNanoseconds: 0) == 1)
    #expect(delayCentiseconds(forNanoseconds: UInt64.max) == Int(UInt16.max))
    for (nanos, milliseconds): (Int64, Int) in [
      (1, 20), (10_000_000, 20), (20_000_000, 20),
      (20_000_001, 30), (655_340_000_001, 655_350),
      (655_350_000_000, 655_350), (655_350_000_001, 655_350),
    ] {
      let sequence = try AnimatedImageSequence(frames: [frame], frameDelays: [.nanoseconds(nanos)])
      let decoded = try AnimatedGIF.decode(data: AnimatedGIF.encode(sequence))
      #expect(decoded.frameDelays == [.milliseconds(milliseconds)])
    }
  }

  @Test("Repo Nyan GIF decodes every source frame as a distinct composed frame")
  func repoNyanGIFDecodesEverySourceFrameAsDistinctComposedFrame() throws {
    let sequence = try AnimatedGIF.decode(
      contentsOf: Self.repoFixturePath("Fixtures/AnimatedImage/nyan.gif")
    )
    let uniqueComposedFrames = Set(sequence.frames.map { $0.pixels })

    #expect(sequence.frames.count == 12)
    #expect(uniqueComposedFrames.count == sequence.frames.count)
    #expect(sequence.frameDelays.count == sequence.frames.count)
  }

  @Test("AnimatedImage renders supplied frames through static image attachments")
  func animatedImageRendersSuppliedFramesThroughStaticImageAttachments() throws {
    let frame = try Self.frame(red: 255, green: 255, blue: 255)
    let artifacts = DefaultRenderer().render(
      AnimatedImage(frames: [frame], framesPerSecond: 12)
    )
    let attachment = try #require(artifacts.rasterSurface.imageAttachments.first)

    #expect(artifacts.rasterSurface.imageAttachments.count == 1)
    #expect(attachment.resolvedReference == .embeddedImage(frame.imageData))
    #expect(attachment.pixelSize == .init(width: 1, height: 1))
  }

  @Test("AnimatedImage blendMode attaches compositing metadata to the current PNG frame")
  func animatedImageBlendModeAttachesCompositingMetadataToCurrentPNGFrame() throws {
    let frame = try Self.frame(red: 255, green: 255, blue: 255)
    let artifacts = DefaultRenderer().render(
      ZStack(alignment: .topLeading) {
        Rectangle().fill(Color.blue).frame(width: 1, height: 1)
        AnimatedImage(frames: [frame], framesPerSecond: 12)
          .blendMode(.multiply)
      }
    )
    let attachment = try #require(artifacts.rasterSurface.imageAttachments.first)
    let compositing = try #require(attachment.compositing)

    #expect(attachment.resolvedReference == .embeddedImage(frame.imageData))
    #expect(compositing.blendMode == .multiply)
    #expect(
      compositing.destinationBackdrop.bounds
        == .init(origin: .zero, size: .init(width: 1, height: 1))
    )
    #expect(compositing.destinationBackdrop.cells == [.init(backgroundColor: .blue, glyph: " ")])
  }

  @Test("AnimatedImage advances through every GIF-decoded frame")
  func animatedImageAdvancesThroughEveryGIFDecodedFrame() async throws {
    let frames = [
      try Self.frame(red: 255, green: 0, blue: 0),
      try Self.frame(red: 0, green: 0, blue: 255),
      try Self.frame(red: 0, green: 255, blue: 0),
      try Self.frame(red: 255, green: 255, blue: 0),
    ]
    let sequence = try AnimatedImageSequence(
      frames: frames,
      frameDelays: [
        .milliseconds(20),
        .milliseconds(20),
        .milliseconds(20),
        .milliseconds(20),
      ]
    )
    let gifDecodedSequence = try AnimatedGIF.decode(data: AnimatedGIF.encode(sequence))
    let expectedFrameReferences = gifDecodedSequence.frames.map {
      ImageAssetReference.embeddedImage($0.imageData)
    }
    let host = AnimatedImageRecordingHost(size: CellSize(width: 4, height: 2))
    let inputReader = AnimatedImageConditionalInputReader(
      frameSignal: host.frameSignal
    ) {
      expectedFrameReferences.allSatisfy { host.observedReferences.contains($0) }
    }
    let rootIdentity = Identity(components: ["animated-image.tests"])
    let terminalSize = host.surfaceSize
    var environment = EnvironmentValues()
    environment.terminalAppearance = host.appearance
    environment.terminalSize = terminalSize

    let runLoop = SwiftTUIRuntime.RunLoop(
      rootIdentity: rootIdentity,
      host: host,
      inputReader: inputReader,
      signalReader: nil,
      scheduler: FrameScheduler(),
      sceneStateStore: SceneStateStore(
        initialState: 0,
        invalidationIdentities: [rootIdentity]
      ),
      focusTracker: FocusTracker(
        invalidationIdentities: [rootIdentity]
      ),
      environmentValues: environment,
      proposal: ProposedSize(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        AnimatedImage(gifDecodedSequence)
      }
    )

    let result = try await runLoop.run()

    #expect(
      result.exitReason
        == RunLoopExitReason.userExit(KeyPress(.character("c"), modifiers: .ctrl))
    )
    for expectedReference in expectedFrameReferences {
      #expect(host.observedReferences.contains(expectedReference))
    }
    #expect(result.acquiredFrames >= expectedFrameReferences.count)
  }

  @Test(
    "AnimatedImage blendMode advances distinct GIF-decoded PNG frames with compositing metadata")
  func animatedImageBlendModeAdvancesDistinctGIFDecodedPNGFramesWithCompositingMetadata()
    async throws
  {
    let frames = [
      try Self.frame(red: 255, green: 0, blue: 0),
      try Self.frame(red: 0, green: 0, blue: 255),
      try Self.frame(red: 0, green: 255, blue: 0),
    ]
    let sequence = try AnimatedImageSequence(
      frames: frames,
      frameDelays: [
        .milliseconds(20),
        .milliseconds(20),
        .milliseconds(20),
      ]
    )
    let gifDecodedSequence = try AnimatedGIF.decode(data: AnimatedGIF.encode(sequence))
    let expectedFrameReferences = gifDecodedSequence.frames.map {
      ImageAssetReference.embeddedImage($0.imageData)
    }
    let host = AnimatedImageRecordingHost(size: CellSize(width: 4, height: 2))
    let inputReader = AnimatedImageConditionalInputReader(
      frameSignal: host.frameSignal
    ) {
      expectedFrameReferences.allSatisfy { reference in
        host.observedCompositingByReference[reference]?.blendMode == .screen
      }
    }
    let rootIdentity = Identity(components: ["animated-image.blended-gif-frames"])
    let terminalSize = host.surfaceSize
    var environment = EnvironmentValues()
    environment.terminalAppearance = host.appearance
    environment.terminalSize = terminalSize

    let runLoop = SwiftTUIRuntime.RunLoop(
      rootIdentity: rootIdentity,
      host: host,
      inputReader: inputReader,
      signalReader: nil,
      scheduler: FrameScheduler(),
      sceneStateStore: SceneStateStore(
        initialState: 0,
        invalidationIdentities: [rootIdentity]
      ),
      focusTracker: FocusTracker(
        invalidationIdentities: [rootIdentity]
      ),
      environmentValues: environment,
      proposal: ProposedSize(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        AnimatedImage(gifDecodedSequence)
          .blendMode(.screen)
      }
    )

    let result = try await runLoop.run()

    #expect(
      result.exitReason
        == RunLoopExitReason.userExit(KeyPress(.character("c"), modifiers: .ctrl))
    )
    for expectedReference in expectedFrameReferences {
      let compositing = try #require(host.observedCompositingByReference[expectedReference])
      #expect(compositing.blendMode == .screen)
    }
    #expect(result.acquiredFrames >= expectedFrameReferences.count)
  }

  @Test("AnimatedImage renders first frame without playback task under reduced motion")
  func animatedImageRendersFirstFrameWithoutPlaybackTaskUnderReducedMotion() throws {
    let frames = [
      try Self.frame(red: 255, green: 0, blue: 0),
      try Self.frame(red: 0, green: 0, blue: 255),
    ]
    let sequence = try AnimatedImageSequence(
      frames: frames,
      frameDelays: [.milliseconds(20), .milliseconds(20)]
    )
    let taskRegistry = TaskRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.accessibilityPreferences.reduceMotion = true

    let artifacts = DefaultRenderer().render(
      AnimatedImage(sequence),
      context: ResolveContext(
        identity: Identity(components: ["animated-image.reduced-motion"]),
        environmentValues: environmentValues,
        draftTaskRegistry: taskRegistry,
        applyEnvironmentValues: true
      )
    )
    let attachment = try #require(artifacts.rasterSurface.imageAttachments.first)

    #expect(taskRegistry.snapshot().isEmpty)
    #expect(attachment.resolvedReference == .embeddedImage(frames[0].imageData))
  }

  @Test("AnimatedImage uses stable first-frame output without claiming reduced motion")
  func animatedImageUsesStableOutputWithoutAccessibilityPreference() throws {
    let frames = [
      try Self.frame(red: 255, green: 0, blue: 0),
      try Self.frame(red: 0, green: 0, blue: 255),
    ]
    let sequence = try AnimatedImageSequence(
      frames: frames,
      frameDelays: [.milliseconds(20), .milliseconds(20)]
    )
    let taskRegistry = TaskRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.stableOutput = true

    let artifacts = DefaultRenderer().render(
      AnimatedImage(sequence),
      context: ResolveContext(
        identity: Identity(components: ["animated-image.stable-output"]),
        environmentValues: environmentValues,
        draftTaskRegistry: taskRegistry,
        applyEnvironmentValues: true
      )
    )
    let attachment = try #require(artifacts.rasterSurface.imageAttachments.first)

    #expect(environmentValues.accessibilityReduceMotion == false)
    #expect(taskRegistry.snapshot().isEmpty)
    #expect(attachment.resolvedReference == .embeddedImage(frames[0].imageData))
  }

  @Test("AnimatedImage blendMode renders first frame with compositing under reduced motion")
  func animatedImageBlendModeRendersFirstFrameWithCompositingUnderReducedMotion() throws {
    let frames = [
      try Self.frame(red: 255, green: 0, blue: 0),
      try Self.frame(red: 0, green: 0, blue: 255),
    ]
    let sequence = try AnimatedImageSequence(
      frames: frames,
      frameDelays: [.milliseconds(20), .milliseconds(20)]
    )
    let taskRegistry = TaskRegistry()
    var environmentValues = EnvironmentValues()
    environmentValues.accessibilityPreferences.reduceMotion = true

    let artifacts = DefaultRenderer().render(
      AnimatedImage(sequence)
        .blendMode(.multiply),
      context: ResolveContext(
        identity: Identity(components: ["animated-image.blended-reduced-motion"]),
        environmentValues: environmentValues,
        draftTaskRegistry: taskRegistry,
        applyEnvironmentValues: true
      )
    )
    let attachment = try #require(artifacts.rasterSurface.imageAttachments.first)
    let compositing = try #require(attachment.compositing)

    #expect(taskRegistry.snapshot().isEmpty)
    #expect(attachment.resolvedReference == .embeddedImage(frames[0].imageData))
    #expect(compositing.blendMode == .multiply)
  }

  private static func frame(
    red: UInt8,
    green: UInt8,
    blue: UInt8
  ) throws -> AnimatedImageFrame {
    try AnimatedImageFrame(
      width: 1,
      height: 1,
      pixels: [AnimatedImagePixel(red: red, green: green, blue: blue)]
    )
  }

  private static func repoFixturePath(
    _ name: String
  ) -> String {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent(name)
      .path
  }
}

private final class AnimatedImageRecordingHost: TerminalHost {
  let surfaceSize: CellSize
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  private(set) var observedReferences: [ImageAssetReference] = []
  private(set) var observedCompositingByReference: [ImageAssetReference: RasterImageCompositing] =
    [:]

  /// Notified after every present, so an awaited input reader can re-check its
  /// exit predicate the instant a frame lands instead of polling.
  let frameSignal = MainActorConditionSignal()

  init(size: CellSize) {
    surfaceSize = size
  }

  func enterSession() throws {}
  func exitSession() throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}
  func writeInvalidatingBaseline(_: String) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    for attachment in surface.imageAttachments {
      guard let reference = attachment.resolvedReference else {
        continue
      }
      observedReferences.append(reference)
      if let compositing = attachment.compositing {
        observedCompositingByReference[reference] = compositing
      }
    }
    // The run loop only ever presents on the MainActor; `assumeIsolated`
    // bridges this nonisolated witness to the MainActor-isolated signal.
    let frameSignal = self.frameSignal
    MainActor.assumeIsolated {
      frameSignal.notify()
    }
    return HostOutputMetrics(
      bytesWritten: 0,
      linesTouched: surface.size.height,
      cellsChanged: surface.size.width * surface.size.height,
      strategy: .fullRepaint
    )
  }
}

private final class AnimatedImageConditionalInputReader: InputReading {
  private let shouldExit: @MainActor () -> Bool
  private let frameSignal: MainActorConditionSignal

  init(
    frameSignal: MainActorConditionSignal,
    shouldExit: @escaping @MainActor () -> Bool
  ) {
    self.frameSignal = frameSignal
    self.shouldExit = shouldExit
  }

  func events() -> AsyncStream<KeyPress> {
    AsyncStream { continuation in
      let shouldExit = self.shouldExit
      let frameSignal = self.frameSignal
      let task = Task { @MainActor in
        await frameSignal.wait(until: shouldExit)
        continuation.yield(KeyPress(.character("c"), modifiers: .ctrl))
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }
}
