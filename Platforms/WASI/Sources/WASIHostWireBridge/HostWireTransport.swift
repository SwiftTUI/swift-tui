@_spi(Host) package import SwiftTUIRuntime
import Synchronization

package final class HostWireTransport: LayoutConfigurationHost, BrowserEditingHost,
  RasterHost, ClipboardWritingHost,
  SemanticFrameHost,
  Sendable
{
  private struct State: Sendable {
    var geometryRevision: HostGeometryRevision = 0
    var surfaceSize: CellSize
    var renderStyle: TerminalRenderStyle
    var cellPixelSize: PixelSize?
    var pointerInputCapabilities: PointerInputCapabilities
    var encodingState: HostWireEncodingState
    /// The page's last `pointer:panning=` declaration. Held separately from
    /// `pointerInputCapabilities` because the two are refreshed by different
    /// events — a resize recomputes precision from fresh cell metrics and must
    /// not discard a paradigm the page declared earlier.
    var supportsScrollPanning: Bool
  }

  private let state: Mutex<State>
  private let outputFileDescriptor: Int32
  private let writeLock = Mutex(())

  /// The host's declared wire capabilities.
  ///
  /// Ingress lifecycle: environment keys, resolved once at construction.
  /// There is no runtime declaration channel here — a browser reload
  /// re-instantiates the in-process transport rather than reconnecting, so a
  /// `caps:` record arriving on stdin is deliberately dropped by the runner.
  ///
  /// Emission is negotiated from this value and nothing else. It previously
  /// sat beside an independently-resolved `deltaEncodingEnabled` flag, which
  /// let the transport enable delta records the declaration had not asked
  /// for; the two answers are now one.
  package let wireCapabilities: HostWireCapabilities
  package let inputLease = InputConnectionLease()

  package var browserEditingConnection: BrowserEditingConnection? {
    guard wireCapabilities.editingInputV2 else { return nil }
    return .init(lease: inputLease, convention: wireCapabilities.editingConvention)
  }

  /// - Parameter announcesDebugBuild: Whether the page learns that the
  ///   application is a debug build, and so shows its runtime issues.
  package init(
    surfaceSize: CellSize,
    outputFileDescriptor: Int32 = hostWireStandardOutputFileDescriptor,
    renderStyle: TerminalRenderStyle,
    wireCapabilities: HostWireCapabilities = HostWireCapabilities(),
    announcesDebugBuild: Bool = false
  ) {
    self.outputFileDescriptor = outputFileDescriptor
    self.wireCapabilities = wireCapabilities
    state = Mutex(
      State(
        surfaceSize: HostWireBudget.initialSize(surfaceSize),
        renderStyle: renderStyle,
        cellPixelSize: nil,
        pointerInputCapabilities: Self.pointerInputCapabilities(
          for: nil,
          supportsScrollPanning: false
        ),
        encodingState: wireCapabilities.negotiatedEncodingState(
          announcesDebugBuild: announcesDebugBuild),
        supportsScrollPanning: false
      )
    )
  }

  package var surfaceSize: CellSize {
    state.withLock(\.surfaceSize)
  }

  package var appearance: TerminalAppearance {
    state.withLock(\.renderStyle.appearance)
  }

  package var theme: Theme? {
    state.withLock(\.renderStyle.theme)
  }

  package var cellPixelSize: PixelSize? {
    state.withLock(\.cellPixelSize)
  }

  package var pointerInputCapabilities: PointerInputCapabilities {
    state.withLock(\.pointerInputCapabilities)
  }

  package func captureHostLayoutConfiguration() -> HostLayoutConfiguration {
    state.withLock { state in
      HostLayoutConfiguration(
        size: state.surfaceSize, appearance: state.renderStyle.appearance,
        theme: state.renderStyle.theme, cellPixelSize: state.cellPixelSize,
        pointer: state.pointerInputCapabilities,
        geometry: HostGeometryStamp(session: 0, revision: state.geometryRevision),
        reduceMotion: state.renderStyle.reduceMotion,
        accessibilityPreferences: state.renderStyle.accessibilityPreferences
      )
    }
  }

  /// Refuse delayed, repeated or undeclared requests without mutating any layout input.
  @discardableResult
  package func updateGeometry(_ request: HostGeometryRequest) -> Bool {
    state.withLock { state in
      guard wireCapabilities.geometryRevisions, request.revision > state.geometryRevision else {
        return false
      }
      state.geometryRevision = request.revision
      state.surfaceSize = request.size
      state.cellPixelSize = request.cellPixelSize
      state.pointerInputCapabilities = Self.pointerInputCapabilities(
        for: request.cellPixelSize, supportsScrollPanning: state.supportsScrollPanning
      )
      return true
    }
  }

  package func updateSurfaceSize(
    _ surfaceSize: CellSize,
    cellPixelSize: PixelSize? = nil
  ) {
    guard HostWireBudget.admits(surfaceSize) else { return }
    state.withLock { state in
      guard state.geometryRevision == 0 else { return }
      state.surfaceSize = surfaceSize
      state.cellPixelSize = cellPixelSize
      state.pointerInputCapabilities = Self.pointerInputCapabilities(
        for: cellPixelSize,
        supportsScrollPanning: state.supportsScrollPanning
      )
    }
  }

  /// Applies the page's `pointer:` paradigm declaration.
  ///
  /// A browser serves both paradigms from one build, so this cannot be
  /// resolved from the WASI environment the way the wire capabilities are: the
  /// page reports what it sees (a coarse pointer, a touch-first device) and
  /// may report it again when that changes.
  package func updatePointerCapabilities(
    supportsScrollPanning: Bool
  ) {
    state.withLock { state in
      state.supportsScrollPanning = supportsScrollPanning
      state.pointerInputCapabilities = Self.pointerInputCapabilities(
        for: state.cellPixelSize,
        supportsScrollPanning: supportsScrollPanning
      )
    }
  }

  private static func pointerInputCapabilities(
    for cellPixelSize: PixelSize?,
    supportsScrollPanning: Bool
  ) -> PointerInputCapabilities {
    let metrics =
      if let cellPixelSize {
        CellPixelMetrics(
          width: cellPixelSize.width,
          height: cellPixelSize.height,
          source: .reported
        )
      } else {
        CellPixelMetrics.estimated
      }
    return PointerInputCapabilities(
      precision: .subCell(source: .webPixels, metrics: metrics),
      supportsHover: true,
      supportsScrollPanning: supportsScrollPanning
    )
  }

  package func updateStyle(
    _ style: TerminalRenderStyle
  ) {
    state.withLock { state in
      state.renderStyle = style
    }
  }

  package func requestResync(
    _ request: HostWireResyncRequest
  ) {
    state.withLock { state in
      state.encodingState.requestResync(request)
    }
  }

  @discardableResult
  @MainActor
  package func writeClipboard(_ text: String) throws -> Bool {
    let output = HostWireFrameEncoder.encodeClipboard(text)
    guard output != HostWireBudget.rejectionRecord else {
      throw ClipboardFailure(.overWireBudget, detail: "\(text.utf8.count) bytes")
    }
    let bytes = Array(output.utf8)
    try writeBytes(bytes)
    return true
  }

  package func notifyRuntimeIssue(_ issue: RuntimeIssue) throws {
    try writeBytes(Array(try HostWireFrameEncoder.encodeRuntimeIssue(issue).utf8))
  }

  package func notifyFrameDiagnostic(_ record: FrameDiagnosticRecord) throws {
    try writeBytes(Array(HostWireFrameEncoder.encodeFrameDiagnostic(record).utf8))
  }

  @discardableResult
  package func present(
    _ surface: RasterSurface
  ) throws -> HostOutputMetrics {
    let bytes = state.withLock { state in
      Array(
        HostWireFrameEncoder.encode(
          surface,
          damage: nil,
          fallbackBackground: state.renderStyle.appearance.backgroundColor,
          state: &state.encodingState
        ).utf8
      )
    }
    try writeBytes(bytes)
    return .rasterHostMetrics(
      for: surface,
      damage: nil,
      bytesWritten: bytes.count
    )
  }

  @discardableResult
  package func present(_ frame: SemanticFrame) throws -> HostOutputMetrics {
    let bytes = state.withLock { state in
      Array(
        HostWireFrameEncoder.encode(
          frame,
          fallbackBackground: state.renderStyle.appearance.backgroundColor,
          state: &state.encodingState
        ).utf8
      )
    }
    try writeBytes(bytes)
    return .rasterHostMetrics(
      for: frame.raster,
      damage: frame.rasterDamage,
      bytesWritten: bytes.count
    )
  }

  private func writeBytes(
    _ bytes: [UInt8]
  ) throws {
    guard !bytes.isEmpty else {
      return
    }

    try writeLock.withLock { _ in
      var written = 0
      while written < bytes.count {
        let result = bytes.withUnsafeBytes { rawBuffer in
          let baseAddress = unsafe rawBuffer.baseAddress?.advanced(by: written)
          return unsafe hostWireWrite(
            outputFileDescriptor,
            baseAddress,
            bytes.count - written
          )
        }

        if result < 0 {
          throw TerminalHostError.failedToWrite(errno: hostWireErrno)
        }

        written += result
      }
    }
  }
}
