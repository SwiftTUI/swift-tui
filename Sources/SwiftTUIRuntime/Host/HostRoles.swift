import SwiftTUICore

/// What a host wrote for one presented frame.
public struct HostOutputMetrics: Equatable, Sendable {
  /// How the host wrote the frame.
  public enum Strategy: String, Equatable, Sendable {
    case fullRepaint
    case incremental
  }

  public enum GraphicsReplayScope: String, Equatable, Sendable {
    case none
    case targeted
    case full
  }

  public enum EditOperationLowering: String, Equatable, Sendable {
    case none
    case eraseToEndOfLine
  }

  public var bytesWritten: Int
  public var linesTouched: Int
  public var cellsChanged: Int
  public var strategy: Strategy
  public var usedSynchronizedOutput: Bool
  public var graphicsReplayScope: GraphicsReplayScope
  public var graphicsAttachmentsReplayed: Int
  public var editOperationLowering: EditOperationLowering
  public var editOperationCount: Int
  /// How many scroll-region translations (DECSTBM + SU/SD + reset) the
  /// frame's emission carried — 0 for every non-translated frame. Kept
  /// `package` (set post-init by the emission builder) so the public metrics
  /// surface stays frozen; `frame-diagnostics.tsv` reports it as
  /// `present_scroll_region`.
  package var scrollRegionOperationCount = 0

  public init(
    bytesWritten: Int = 0,
    linesTouched: Int = 0,
    cellsChanged: Int = 0,
    strategy: Strategy = .fullRepaint,
    usedSynchronizedOutput: Bool = false,
    graphicsReplayScope: GraphicsReplayScope = .none,
    graphicsAttachmentsReplayed: Int = 0,
    editOperationLowering: EditOperationLowering = .none,
    editOperationCount: Int = 0
  ) {
    self.bytesWritten = max(0, bytesWritten)
    self.linesTouched = max(0, linesTouched)
    self.cellsChanged = max(0, cellsChanged)
    self.strategy = strategy
    self.usedSynchronizedOutput = usedSynchronizedOutput
    self.graphicsReplayScope = graphicsReplayScope
    self.graphicsAttachmentsReplayed = max(0, graphicsAttachmentsReplayed)
    self.editOperationLowering = editOperationLowering
    self.editOperationCount = max(0, editOperationCount)
  }

  public var usedFullRepaint: Bool {
    strategy == .fullRepaint
  }

  // `package`: lets the shared recording host in SwiftTUITestSupport
  // synthesize a result without re-deriving write steps. Stays
  // below `public` — not API surface, just same-package (test-support) reach.
  package static func fullRepaint(
    for surface: RasterSurface,
    capabilityProfile: TerminalCapabilityProfile,
    origin: CellPoint = .zero
  ) -> Self {
    let cellCount = max(0, surface.size.width) * max(0, surface.size.height)
    let writeSteps = fullRepaintWriteSteps(
      for: surface,
      capabilityProfile: capabilityProfile
    )
    var bytesWritten = fullRepaintBytesWritten(
      writeSteps: writeSteps,
      origin: origin
    )
    if capabilityProfile.supportsSynchronizedOutput, bytesWritten > 0 {
      bytesWritten += "\u{001B}[?2026h".utf8.count
      bytesWritten += "\u{001B}[?2026l".utf8.count
    }

    return Self(
      bytesWritten: bytesWritten,
      linesTouched: max(0, surface.size.height),
      cellsChanged: cellCount,
      strategy: .fullRepaint,
      usedSynchronizedOutput: capabilityProfile.supportsSynchronizedOutput,
      graphicsReplayScope: surface.imageAttachments.isEmpty ? .none : .full,
      graphicsAttachmentsReplayed: surface.imageAttachments.count
    )
  }

  @_spi(Host) public static func rasterHostMetrics(
    for surface: RasterSurface,
    damage: HostDamage?,
    bytesWritten: Int = 0,
    graphicsReplayScope: GraphicsReplayScope? = nil,
    graphicsAttachmentsReplayed: Int? = nil
  ) -> Self {
    let defaultGraphicsScope: GraphicsReplayScope =
      if damage == nil || damage?.requiresFullGraphicsReplay == true {
        surface.imageAttachments.isEmpty ? .none : .full
      } else if damage?.graphicsInvalidation.isEmpty == false {
        .targeted
      } else {
        .none
      }
    let replayedAttachments =
      graphicsAttachmentsReplayed
      ?? (defaultGraphicsScope == .none ? 0 : surface.imageAttachments.count)

    guard let damage, !damage.requiresFullTextRepaint else {
      return Self(
        bytesWritten: bytesWritten,
        linesTouched: max(0, surface.size.height),
        cellsChanged: max(0, surface.size.width) * max(0, surface.size.height),
        strategy: .fullRepaint,
        graphicsReplayScope: graphicsReplayScope ?? defaultGraphicsScope,
        graphicsAttachmentsReplayed: replayedAttachments
      )
    }

    let cellsChanged = damage.textRows.reduce(0) { partial, row in
      if row.columnRanges.isEmpty {
        return partial + max(0, surface.size.width)
      }
      return partial
        + row.columnRanges.reduce(0) { rowPartial, range in
          rowPartial + max(0, range.upperBound - range.lowerBound)
        }
    }

    return Self(
      bytesWritten: bytesWritten,
      linesTouched: damage.textRows.count,
      cellsChanged: cellsChanged,
      strategy: .incremental,
      graphicsReplayScope: graphicsReplayScope ?? defaultGraphicsScope,
      graphicsAttachmentsReplayed: replayedAttachments
    )
  }
}

/// Provides the metrics needed to resolve and lay out frames.
///
/// Metrics providers can be terminal devices, web transports, native raster
/// hosts, or pure semantic-frame consumers. This role asks only what each of
/// them can answer. The questions that only a terminal can answer are in
/// ``TerminalHost``.
public protocol HostMetricsProvider: AnyObject {
  var surfaceSize: CellSize { get }
  var theme: Theme? { get }
  /// The size of one cell in pixels, or `nil` when the host does not know it.
  var cellPixelSize: PixelSize? { get }
  var pointerInputCapabilities: PointerInputCapabilities { get }
  /// Whether a configured exit key may end this host's interactive session.
  /// Retained browser and native hosts keep running and report a runtime error instead.
  var supportsUserExit: Bool { get }
}

/// Terminal-control role for hosts that emit terminal bytes.
public protocol TerminalCommandHost: AnyObject {
  /// Takes the terminal for an interactive session: raw mode, the alternate
  /// screen, mouse reports, bracketed paste and the keyboard protocol.
  func enterSession() throws
  /// Gives the terminal back in the state that ``enterSession()`` found.
  func exitSession() throws
  /// Writes bytes that no frame planned. The host then no longer knows what
  /// the screen shows, so it writes the next frame in full.
  func writeInvalidatingBaseline(_ output: String) throws
  func clearScreen() throws
  func moveCursor(to point: CellPoint) throws
  func setPointerHoverEnabled(_ enabled: Bool) throws
}

/// Presents committed raster frames.
public protocol RasterHost: AnyObject {
  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics
}

/// A host that is a terminal: it gives metrics, takes terminal commands and
/// presents raster frames.
///
/// Non-terminal hosts must conform only to the narrower roles that they require.
/// These roles include ``HostMetricsProvider`` and `SemanticFrameHost`.
public protocol TerminalHost:
  HostMetricsProvider, TerminalCommandHost,
  RasterHost
{
  // The run loop of the command-line runner does not hold a `TerminalHost`
  // with the `tui` output. It holds a `SharedSceneHost`, which has a
  // `TerminalReaderHost` inside, which has the `POSIXTerminalHost` inside
  // (`TerminalSceneSupervisor`). The two outer hosts are no `TerminalHost`: they
  // take a `SemanticFrame`. Each keeps the next host in `terminal`. Code that
  // needs a requirement of this protocol must look there.
  // docs/ARCHITECTURE.md, "The hosts around the terminal's host", says what
  // each host is for.

  /// The glyphs, the colours and the escape sequences that the terminal takes.
  var capabilityProfile: TerminalCapabilityProfile { get }
  /// The colours that the terminal has before the app writes to it.
  var appearance: TerminalAppearance { get }
  /// The graphics protocols of the terminal and its limits for images.
  var graphicsCapabilities: TerminalGraphicsCapabilities { get }
}

package protocol DamageAwareHost: RasterHost {
  @discardableResult
  func present(
    _ surface: RasterSurface,
    damage: HostDamage?
  ) throws -> HostOutputMetrics
}

/// The parts of a semantic frame that a host asks for.
public struct HostFrameOptions: OptionSet, Sendable {
  public let rawValue: UInt8

  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

  /// The host can use raster damage hints to avoid full repaint work.
  public static let rasterDamage = Self(rawValue: 1 << 0)

  /// The host consumes the frame's accessibility tree.
  public static let accessibilityTree = Self(rawValue: 1 << 1)

  /// The host can publish imperative accessibility announcements.
  public static let accessibilityAnnouncements = Self(rawValue: 1 << 2)

  /// The host consumes interaction regions for host-side routing.
  public static let interactionRouting = Self(rawValue: 1 << 3)

  /// The host consumes focus regions or focused identity.
  public static let focusRouting = Self(rawValue: 1 << 4)

  /// The default options of a host that consumes semantic frames.
  public static let standard: Self = [
    .rasterDamage,
    .accessibilityTree,
    .accessibilityAnnouncements,
    .interactionRouting,
    .focusRouting,
  ]
}

/// The number of one ``SemanticFrame`` in the order in which its producer gave
/// the frames to the host.
///
/// A number only means something next to another number of the same producer.
/// It is not a render generation, and it is not the generation of a record on
/// a host wire. A type of its own keeps the counters apart.
public struct SemanticFrameSequence: Comparable, Hashable, Sendable {
  public var rawValue: UInt64

  public init(rawValue: UInt64) {
    self.rawValue = rawValue
  }

  /// The number of the next frame. Wraps at the top of the range.
  public var next: Self {
    Self(rawValue: rawValue &+ 1)
  }

  public static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

extension SemanticFrameSequence: ExpressibleByIntegerLiteral {
  public init(integerLiteral value: UInt64) {
    rawValue = value
  }
}

extension SemanticFrameSequence: CustomStringConvertible {
  public var description: String {
    String(rawValue)
  }
}

/// A committed raster frame plus the semantic data needed by non-terminal hosts.
///
/// ``sequence`` is monotonically increasing for each runtime producer. Hosts
/// can use it to detect stale asynchronous work without inferring freshness
/// from callback ordering.
///
/// ``rasterDamage`` names the cells that changed since the frame that the host
/// was last given. It says nothing about the semantics. The runtime can commit
/// a frame and not present it, so the host's last frame is not always the one
/// that was committed before this one. `nil` means that any cell can have
/// changed.
///
/// ``preferredLayoutSize`` is the measured window content size before the
/// host's raster surface minimum is applied. Native hosts can use it as an
/// ideal size when negotiating with an outer layout system.
public struct SemanticFrame: Equatable, Sendable {
  package var hostGeometryStamp: HostGeometryStamp?
  public var sequence: SemanticFrameSequence
  public var raster: RasterSurface
  public var semantics: SemanticSnapshot
  public var focusedIdentity: Identity?
  public var rasterDamage: HostDamage?
  public var preferredLayoutSize: CellSize?

  public init(
    sequence: SemanticFrameSequence,
    raster: RasterSurface,
    semantics: SemanticSnapshot,
    focusedIdentity: Identity?,
    rasterDamage: HostDamage? = nil,
    preferredLayoutSize: CellSize? = nil
  ) {
    self.sequence = sequence
    self.raster = raster
    self.semantics = semantics
    self.focusedIdentity = focusedIdentity
    self.rasterDamage = rasterDamage
    self.preferredLayoutSize = preferredLayoutSize
  }
}

@_spi(Host)
public protocol SemanticFrameHost:
  HostMetricsProvider
{
  var hostFrameOptions: HostFrameOptions { get }

  @discardableResult
  func present(_ frame: SemanticFrame) throws -> HostOutputMetrics
}

extension SemanticFrameHost {
  public var hostFrameOptions: HostFrameOptions {
    .standard
  }
}

extension HostMetricsProvider {
  public var supportsUserExit: Bool {
    false
  }

  public var theme: Theme? {
    nil
  }

  public var cellPixelSize: PixelSize? {
    nil
  }

  public var pointerInputCapabilities: PointerInputCapabilities {
    .cellOnly
  }
}

extension TerminalCommandHost {
  public func setPointerHoverEnabled(_: Bool) throws {}
}

extension TerminalHost {
  public var supportsUserExit: Bool {
    true
  }

  public var theme: Theme? {
    nil
  }

  public var graphicsCapabilities: TerminalGraphicsCapabilities {
    .none
  }

  public var cellPixelSize: PixelSize? {
    graphicsCapabilities.cellPixelSize
  }

  public var pointerInputCapabilities: PointerInputCapabilities {
    .cellOnly
  }

  public func setPointerHoverEnabled(_: Bool) throws {}

  @discardableResult
  public func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    let origin = CellPoint.zero
    let writeSteps = fullRepaintWriteSteps(
      for: surface,
      capabilityProfile: capabilityProfile,
      terminalBackgroundColor: appearance.backgroundColor
    )
    let metrics = HostOutputMetrics(
      bytesWritten: fullRepaintBytesWritten(
        writeSteps: writeSteps,
        origin: origin
      ),
      linesTouched: max(0, surface.size.height),
      cellsChanged: max(0, surface.size.width) * max(0, surface.size.height),
      strategy: .fullRepaint
    )

    try clearScreen()
    try moveCursor(to: origin)

    for writeStep in writeSteps {
      try writeInvalidatingBaseline(writeStep)
    }
    return metrics
  }
}
