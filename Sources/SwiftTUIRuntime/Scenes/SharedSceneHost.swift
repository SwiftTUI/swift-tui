import SwiftTUICore

/// One layout and semantic graph, presented to the terminal and its browser companion.
/// Owned by the scene's main-actor runtime, like POSIXTerminalHost itself.
package final class SharedSceneHost: LayoutConfigurationHost, BrowserEditingHost,
  SemanticFrameHost, TerminalCommandHost,
  TerminalCursorFocusHost, TerminalInputCapabilityProviding,
  ClipboardWritingHost, ClipboardReadingHost,
  TerminalReaderResponseReceiving
{
  package let terminal: any HostMetricsProvider
  package private(set) var terminalIsAttached: Bool
  private let toleratesTerminalDetach: Bool
  private var sessionRequested = false
  private var browser: (any SemanticFrameHost)?
  private var browserIsConnected: () -> Bool = { false }
  private var lastGrid: CellSize?
  private var viewportRevision: UInt64 = 1
  private var repaintTerminal = true

  package var browserEditingConnection: BrowserEditingConnection? {
    guard browserIsConnected() else { return nil }
    return (browser as? any BrowserEditingHost)?.browserEditingConnection
  }

  package init(
    terminal: any HostMetricsProvider,
    terminalIsAttached: Bool,
    toleratesTerminalDetach: Bool = false
  ) {
    self.terminal = terminal
    self.terminalIsAttached = terminalIsAttached
    self.toleratesTerminalDetach = toleratesTerminalDetach
  }

  package func attachBrowser(
    _ host: any SemanticFrameHost,
    isConnected: @escaping () -> Bool
  ) {
    browser = host
    browserIsConnected = isConnected
  }

  package func setTerminalAttached(_ attached: Bool) throws {
    guard attached else { return detachTerminal() }
    guard !terminalIsAttached else { return }
    if sessionRequested { try terminalCommands?.enterSession() }
    // Publish the transition only after its fallible preparation succeeds.
    terminalIsAttached = true
    repaintTerminal = true
  }

  package func detachTerminal() {
    guard terminalIsAttached else { return }
    if sessionRequested {
      // recovery-ok: a terminal is detached because its client left or because
      // it failed, and the failure is reported where it happened. The client
      // restores its own terminal.
      try? terminalCommands?.exitSession()
    }
    terminalIsAttached = false
    repaintTerminal = true
  }

  private var terminalCommands: (any TerminalCommandHost)? {
    terminal as? any TerminalCommandHost
  }

  package var surfaceSize: CellSize { captureHostLayoutConfiguration().size }
  package var theme: Theme? { captureHostLayoutConfiguration().theme }
  package var cellPixelSize: PixelSize? { captureHostLayoutConfiguration().cellPixelSize }
  package var pointerInputCapabilities: PointerInputCapabilities {
    captureHostLayoutConfiguration().pointer
  }
  package var supportsUserExit: Bool { terminalIsAttached && terminal.supportsUserExit }
  package var resolvedInputCapabilities: ResolvedTerminalInputCapabilities {
    (terminal as? any TerminalInputCapabilityProviding)?.resolvedInputCapabilities ?? .init()
  }

  package func captureHostLayoutConfiguration() -> HostLayoutConfiguration {
    let local = terminal.hostLayoutConfiguration()
    let connected = browserIsConnected()
    let remote = connected ? browser?.hostLayoutConfiguration() : nil
    let shown = connected ? remote ?? local : local
    var size = terminalIsAttached ? local.size : remote?.size ?? local.size
    if terminalIsAttached, connected, let remote {
      // The common grid fits both viewports. Browser enlargement can reflow it,
      // but can never expand terminal output beyond the physical terminal.
      size = .init(
        width: min(size.width, remote.size.width), height: min(size.height, remote.size.height))
    }
    if let lastGrid, lastGrid != size {
      viewportRevision += 1
      repaintTerminal = true
    }
    lastGrid = size
    let geometry = remote?.geometry.map {
      HostGeometryStamp(
        session: $0.session, revision: $0.revision, viewportRevision: viewportRevision)
    }
    return .init(
      size: size, appearance: shown.appearance, theme: shown.theme,
      cellPixelSize: terminalIsAttached ? local.cellPixelSize : shown.cellPixelSize,
      pointer: shown.pointer, geometry: geometry,
      reduceMotion: shown.reduceMotion,
      accessibilityPreferences: shown.accessibilityPreferences
        .inheriting(.init(reduceMotion: shown.reduceMotion))
        .inheriting(local.accessibilityPreferences))
  }

  package func enterSession() throws {
    if terminalIsAttached { try terminalCommands?.enterSession() }
    sessionRequested = true
  }
  package func exitSession() throws {
    sessionRequested = false
    if terminalIsAttached { try terminalCommands?.exitSession() }
  }
  package func writeInvalidatingBaseline(_ output: String) throws {
    if terminalIsAttached { try terminalCommands?.writeInvalidatingBaseline(output) }
  }
  package func clearScreen() throws {
    if terminalIsAttached { try terminalCommands?.clearScreen() }
  }
  package func moveCursor(to point: CellPoint) throws {
    if terminalIsAttached { try terminalCommands?.moveCursor(to: point) }
  }
  package func setPointerHoverEnabled(_ enabled: Bool) throws {
    if terminalIsAttached { try terminalCommands?.setPointerHoverEnabled(enabled) }
  }

  package func withCursorFocus(
    at point: CellPoint?, presenting frame: () throws -> HostOutputMetrics
  ) throws -> HostOutputMetrics {
    if terminalIsAttached, let target = terminal as? any TerminalCursorFocusHost {
      return try target.withCursorFocus(at: point, presenting: frame)
    }
    let metrics = try frame()
    try presentAccessibilityCursorFocus(at: point)
    return metrics
  }

  @discardableResult
  package func present(_ frame: SemanticFrame) throws -> HostOutputMetrics {
    var metrics = HostOutputMetrics.rasterHostMetrics(
      for: frame.raster, damage: frame.rasterDamage)
    if browserIsConnected(), let browser {
      // A companion transport can disconnect between its connection check and
      // send. Its failure does not own the terminal's frame or scene lifetime.
      do { metrics = try browser.present(frame) } catch {
        // recovery-reported: companion.presentFailed
        RuntimeIssueMailbox.record(
          RuntimeIssue(
            severity: .warning, code: .Companion.presentFailed, origin: .host,
            message: "The browser did not take a frame. The terminal shows it.",
            detail: String(describing: error)))
      }
    }
    // The terminal reader can retain a semantic frame across detachment.
    // Only the browser connection owns its clipboard text and edit grants.
    var terminalFrame = frame
    terminalFrame.semantics.browserEditing = nil
    guard terminalIsAttached else {
      if let reader = terminal as? TerminalReaderHost {
        _ = try reader.present(terminalFrame, terminalAttached: false)
      }
      return metrics
    }
    do {
      if let target = terminal as? any SemanticFrameHost {
        if repaintTerminal { terminalFrame.rasterDamage = nil }
        metrics = try target.present(terminalFrame)
      } else if let target = terminal as? any DamageAwareHost {
        metrics = try target.present(
          frame.raster, damage: repaintTerminal ? nil : frame.rasterDamage)
      } else if let target = terminal as? any RasterHost {
        metrics = try target.present(frame.raster)
      }
      repaintTerminal = false
    } catch {
      guard toleratesTerminalDetach else { throw error }
      if let issue = RuntimeIssue.terminalOutputFailed(error, during: .present) {
        RuntimeIssueMailbox.record(issue)
      }
      detachTerminal()
    }
    return metrics
  }

  @discardableResult
  package func receiveReaderResponse(_ response: AccessibilityActionResponse) -> Bool {
    (terminal as? any TerminalReaderResponseReceiving)?.receiveReaderResponse(response) ?? false
  }

  @MainActor @discardableResult
  package func writeClipboard(_ text: String) throws -> Bool {
    if InputDispatchContext.origin == .terminal,
      let reader = terminal as? TerminalReaderHost, reader.externalReaderOutput != nil
    {
      return try reader.writeClipboard(text)
    }
    let usesBrowser = InputDispatchContext.origin == .browser || !terminalIsAttached
    let host: (any HostMetricsProvider)? = usesBrowser ? browser : terminal
    guard let host = host as? any ClipboardWritingHost else {
      throw ClipboardFailure(.noClipboard)
    }
    return try host.writeClipboard(text)
  }

  @MainActor
  package func readClipboard() throws -> String? {
    try readClipboard(primary: false)
  }

  @MainActor
  package func readPrimarySelection() throws -> String? {
    try readClipboard(primary: true)
  }

  @MainActor
  private func readClipboard(primary: Bool) throws -> String? {
    // Browser paste arrives from that browser. Never read the server's clipboard
    // on behalf of an attached browser or a task launched by its input. While no
    // terminal is attached, the browser is the only client.
    guard InputDispatchContext.origin != .browser else { return nil }
    if InputDispatchContext.origin == .terminal,
      let reader = terminal as? TerminalReaderHost, reader.externalReaderOutput != nil
    {
      return try primary ? reader.readPrimarySelection() : reader.readClipboard()
    }
    guard terminalIsAttached else { return nil }
    guard let host = terminal as? any ClipboardReadingHost else {
      throw ClipboardFailure(.noClipboard)
    }
    return try primary ? host.readPrimarySelection() : host.readClipboard()
  }
}

extension SharedSceneHost: EditorClipboardWritingHost {
  @MainActor
  package func writeEditorClipboard(_ text: String) throws -> EditorClipboardOutcome {
    if InputDispatchContext.origin == .terminal,
      let reader = terminal as? TerminalReaderHost, reader.externalReaderOutput != nil
    {
      return try reader.writeEditorClipboard(text)
    }
    let usesBrowser = InputDispatchContext.origin == .browser || !terminalIsAttached
    let host: (any HostMetricsProvider)? = usesBrowser ? browser : terminal
    guard let host = host as? any ClipboardWritingHost else {
      throw ClipboardFailure(.noClipboard)
    }
    return try editorClipboardWrite(text, to: host)
  }
}
