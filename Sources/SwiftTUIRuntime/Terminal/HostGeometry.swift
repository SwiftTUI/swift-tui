import SwiftTUICore

/// The revision of the geometry that a host reports. The host raises it with
/// each geometry request, and a frame echoes the revision that it was laid out
/// for. Zero means that no revisioned geometry has arrived.
///
/// A type of its own, so that a revision is not mixed with the geometry
/// session, with the viewport revision, or with the transport epoch and
/// generation. UInt64 is deliberate: the accepted JavaScript-safe range
/// exceeds Int on wasm32.
package struct HostGeometryRevision: Comparable, Hashable, Sendable {
  package var rawValue: UInt64

  package init(rawValue: UInt64) {
    self.rawValue = rawValue
  }

  package static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

extension HostGeometryRevision: ExpressibleByIntegerLiteral {
  package init(integerLiteral value: UInt64) {
    rawValue = value
  }
}

extension HostGeometryRevision: CustomStringConvertible {
  package var description: String {
    String(rawValue)
  }
}

/// Geometry input is separate from transport epoch/generation.
package struct HostGeometryRequest: Equatable, Sendable {
  package static let maximumRevision: UInt64 = 9_007_199_254_740_991
  package static let maximumCellPitch = 8192
  package let revision: HostGeometryRevision
  package let size: CellSize
  package let cellPixelSize: PixelSize
  package let paragraphSpacing: Int

  package init?(
    revision: HostGeometryRevision, size: CellSize, cellPixelSize: PixelSize,
    paragraphSpacing: Int = 0
  ) {
    guard revision.rawValue > 0, revision.rawValue <= Self.maximumRevision,
      size.width > 0, size.height > 0, HostWireBudget.admits(size),
      cellPixelSize.width > 0, cellPixelSize.height > 0,
      cellPixelSize.width <= Self.maximumCellPitch,
      cellPixelSize.height <= Self.maximumCellPitch,
      (0...Self.maximumCellPitch).contains(paragraphSpacing)
    else { return nil }
    self.revision = revision
    self.size = size
    self.cellPixelSize = cellPixelSize
    self.paragraphSpacing = paragraphSpacing
  }
}

/// The session component stays inside Swift. It prevents queued input from a
/// retired WebSocket connection matching another connection's numeric revision.
package struct HostGeometryStamp: Equatable, Sendable {
  package let session: UInt64
  package let revision: HostGeometryRevision
  /// Producer-owned cell layout changes, including common grid and paragraph spacing.
  package let viewportRevision: UInt64?

  package init(
    session: UInt64, revision: HostGeometryRevision, viewportRevision: UInt64? = nil
  ) {
    self.session = session
    self.revision = revision
    self.viewportRevision = viewportRevision
  }
}

/// Captured once before a layout acquisition, including asynchronous renders.
/// Resolve context and size proposal must consume the same configuration.
package struct HostLayoutConfiguration: Sendable {
  package let size: CellSize
  package let appearance: TerminalAppearance
  package let theme: Theme?
  package let cellPixelSize: PixelSize?
  package let pointer: PointerInputCapabilities
  package let geometry: HostGeometryStamp?
  package let reduceMotion: Bool?
  package let accessibilityPreferences: AccessibilityPreferences
  package let paragraphSpacing: Int

  package init(
    size: CellSize,
    appearance: TerminalAppearance,
    theme: Theme?,
    cellPixelSize: PixelSize?,
    pointer: PointerInputCapabilities,
    geometry: HostGeometryStamp? = nil,
    reduceMotion: Bool? = nil,
    accessibilityPreferences: AccessibilityPreferences = .init(),
    paragraphSpacing: Int = 0
  ) {
    self.size = size
    self.appearance = appearance
    self.theme = theme
    self.cellPixelSize = cellPixelSize
    self.pointer = pointer
    self.geometry = geometry
    self.reduceMotion = reduceMotion
    self.accessibilityPreferences = accessibilityPreferences
    self.paragraphSpacing = paragraphSpacing
  }
}

/// A host that gives its whole layout configuration in one capture. A host with
/// a configuration lock takes the capture under it, so the values belong
/// together. This is also how a host that is not a terminal states its colours.
package protocol LayoutConfigurationHost: HostMetricsProvider {
  func captureHostLayoutConfiguration() -> HostLayoutConfiguration
}

extension HostMetricsProvider {
  package func hostLayoutConfiguration() -> HostLayoutConfiguration {
    if let host = self as? any LayoutConfigurationHost {
      return host.captureHostLayoutConfiguration()
    }
    return HostLayoutConfiguration(
      size: surfaceSize,
      appearance: (self as? any TerminalHost)?.appearance ?? .fallback,
      theme: theme, cellPixelSize: cellPixelSize, pointer: pointerInputCapabilities
    )
  }
}
