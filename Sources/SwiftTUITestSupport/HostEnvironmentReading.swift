package import SwiftTUICore
package import SwiftTUIRuntime

/// What a view learns about the host that shows it.
///
/// A host states its size, its colours, its cell pixel size and its pointer
/// input to the run loop. The run loop turns them into environment values and
/// into the colours of the raster. This value holds both, after one frame of a
/// real run loop on the host, so a test can compare hosts of different kinds.
package struct HostEnvironmentReading: Equatable, Sendable {
  package var size: CellSize
  package var appearance: TerminalAppearance
  package var theme: Theme?
  package var cellPixelMetrics: CellPixelMetrics
  package var pointer: PointerInputCapabilities
  /// The colour of a glyph that the view drew with `.tint`.
  package var tintInk: Color?
  /// The colour behind a glyph that the view drew on `.background`.
  package var backgroundInk: Color?

  /// Renders one frame on `host` and reads what its view learned.
  @MainActor
  package static func afterOneFrame(
    on host: any PresentationSurfaceMetricsProvider
  ) throws -> HostEnvironmentReading? {
    let root = Identity(components: ["HostEnvironmentReading"])
    var reading: HostEnvironmentReading?
    let loop = SwiftTUIRuntime.RunLoop(
      rootIdentity: root, presentationSurface: host, terminalInputReader: ClosedInput(),
      stateContainer: StateContainer(initialState: 0, invalidationIdentities: [root]),
      focusTracker: FocusTracker(invalidationIdentities: [root])
    ) { _, _ in HostEnvironmentProbe { reading = $0 } }
    defer { loop.endManuallyDrivenSession() }
    var frames = 0
    loop.scheduler.requestInvalidation(of: [root])
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let cells = loop.previousPresentedRasterSurface?.cells.flatMap { $0 } ?? []
    reading?.tintInk = cells.first { $0.character == "T" }?.style?.foregroundColor
    reading?.backgroundInk = cells.first { $0.character == "B" }?.style?.backgroundColor
    return reading
  }

  private final class ClosedInput: TerminalInputReading {
    func inputEvents() -> AsyncStream<InputEvent> { AsyncStream { $0.finish() } }
  }
}

/// Reports the host's environment values each time that it is drawn, and draws
/// one glyph for each colour that a reading holds.
package struct HostEnvironmentProbe: View {
  @Environment(\.terminalSize) private var size
  @Environment(\.terminalAppearance) private var appearance
  @Environment(\.theme) private var theme
  @Environment(\.cellPixelMetrics) private var cellPixelMetrics
  @Environment(\.pointerInputCapabilities) private var pointer

  private let record: @MainActor (HostEnvironmentReading) -> Void

  package init(record: @escaping @MainActor (HostEnvironmentReading) -> Void) {
    self.record = record
  }

  package var body: some View {
    let _ = record(
      HostEnvironmentReading(
        size: size, appearance: appearance, theme: theme, cellPixelMetrics: cellPixelMetrics,
        pointer: pointer))
    HStack(spacing: 0) {
      Text("T").foregroundStyle(.tint)
      Text("B").cellBackground(.background)
    }
  }
}
