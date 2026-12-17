import SwiftTUICore

/// In-process acknowledgements cannot be overwritten by a browser action in the same frame.
package protocol TerminalReaderResponseReceiving: AnyObject {
  @discardableResult func receiveReaderResponse(_ response: AccessibilityActionResponse) -> Bool
}

/// Output-only wrapper. The existing run loop continues to own state and dispatch.
package final class TerminalReaderHost: LayoutConfigurationHost,
  SemanticFrameHost, TerminalCommandHost,
  TerminalCursorFocusHost, TerminalInputCapabilityProviding,
  ClipboardWritingHost, ClipboardReadingHost,
  TerminalReaderResponseReceiving
{
  package let terminal: any HostMetricsProvider
  package var commands = TerminalReaderCommands()
  package private(set) var isReading: Bool
  package var commandIsBeingTyped = false
  package var externalReaderOutput: (any TerminalCommandHost)?
  package var suppressReaderOutput = false
  private var queuedNotices: [String] = []
  private var response: AccessibilityActionResponse?
  private var lastFrame: SemanticFrame?

  package init(terminal: any HostMetricsProvider, enabled: Bool) {
    self.terminal = terminal
    isReading = enabled
    #if !canImport(WASILibc)
      (terminal as? POSIXTerminalHost)?.readerMode = enabled
    #endif
  }

  package var surfaceSize: CellSize { terminal.surfaceSize }
  package var theme: Theme? { terminal.theme }
  package var cellPixelSize: PixelSize? { terminal.cellPixelSize }
  package var pointerInputCapabilities: PointerInputCapabilities {
    terminal.pointerInputCapabilities
  }
  package var supportsUserExit: Bool { terminal.supportsUserExit }
  package var resolvedInputCapabilities: ResolvedTerminalInputCapabilities {
    (terminal as? any TerminalInputCapabilityProviding)?.resolvedInputCapabilities ?? .init()
  }
  private var output: (any TerminalCommandHost)? {
    externalReaderOutput ?? terminal as? any TerminalCommandHost
  }
  package func captureHostLayoutConfiguration() -> HostLayoutConfiguration {
    terminal.hostLayoutConfiguration()
  }

  package func enterSession() throws {
    try output?.enterSession()
    if isReading { try emit("Sequential terminal reader. Type help then Enter for commands.") }
  }
  package func exitSession() throws {
    commands.editor = nil
    try output?.exitSession()
  }
  package func writeInvalidatingBaseline(_ text: String) throws {
    if !isReading { try output?.writeInvalidatingBaseline(text) }
  }
  package func clearScreen() throws { if !isReading { try output?.clearScreen() } }
  package func moveCursor(to point: CellPoint) throws {
    if !isReading { try output?.moveCursor(to: point) }
  }
  package func setPointerHoverEnabled(_ enabled: Bool) throws {
    if !isReading { try output?.setPointerHoverEnabled(enabled) }
  }
  package func withCursorFocus(
    at point: CellPoint?, presenting frame: () throws -> HostOutputMetrics
  ) throws -> HostOutputMetrics {
    guard !isReading, let target = terminal as? any TerminalCursorFocusHost else {
      return try frame()
    }
    return try target.withCursorFocus(at: point, presenting: frame)
  }

  package func presentAccessibilityCursorFocus(at point: CellPoint?) throws {
    if !isReading {
      try (terminal as? any TerminalCursorFocusHost)?
        .presentAccessibilityCursorFocus(at: point)
    }
  }

  package func setReading(_ enabled: Bool) throws {
    guard enabled != isReading else { return }
    commands.editor = nil
    commandIsBeingTyped = false
    #if !canImport(WASILibc)
      if let host = terminal as? POSIXTerminalHost {
        try host.setReaderMode(enabled)
      } else {
        try output?.exitSession()
        if !enabled { try output?.enterSession() }
      }
    #else
      try output?.exitSession()
      if !enabled { try output?.enterSession() }
    #endif
    isReading = enabled
    if enabled {
      try emit("Sequential terminal reader. Type help for commands.\n" + commands.model.read())
      try prompt()
    } else if var frame = lastFrame {
      frame.rasterDamage = nil
      _ = try presentRaster(frame)
    }
  }

  @discardableResult
  package func receiveReaderResponse(_ response: AccessibilityActionResponse) -> Bool {
    guard commands.pendingRequest?.requestID == response.requestID,
      commands.pendingRequest?.actionTarget == response.actionTarget
    else { return false }
    self.response = response
    return true
  }

  @discardableResult
  package func present(_ frame: SemanticFrame) throws -> HostOutputMetrics {
    try present(frame, terminalAttached: true)
  }

  @discardableResult
  package func present(_ frame: SemanticFrame, terminalAttached: Bool) throws
    -> HostOutputMetrics
  {
    let first = lastFrame == nil
    lastFrame = frame
    let notices = commands.model.update(frame)
    if let response,
      let acknowledgement = commands.acknowledge(response)
    {
      self.response = nil
      queuedNotices.append(acknowledgement)
    }
    if !suppressReaderOutput
      && (externalReaderOutput != nil || (terminalAttached && isReading))
    {
      if first {
        try emit(commands.model.read())
        try prompt()
      }
      queuedNotices += notices
      if queuedNotices.count > 128 { queuedNotices = Array(queuedNotices.suffix(128)) }
      if !commandIsBeingTyped && commands.editor == nil { try flushNotices() }
      return .rasterHostMetrics(for: frame.raster, damage: frame.rasterDamage)
    }
    return terminalAttached && !isReading
      ? try presentRaster(frame)
      : .rasterHostMetrics(for: frame.raster, damage: frame.rasterDamage)
  }

  private func presentRaster(_ frame: SemanticFrame) throws -> HostOutputMetrics {
    if let target = terminal as? any DamageAwareHost {
      return try target.present(frame.raster, damage: frame.rasterDamage)
    }
    if let target = terminal as? any RasterHost {
      return try target.present(frame.raster)
    }
    return .rasterHostMetrics(for: frame.raster, damage: frame.rasterDamage)
  }

  package func flushNotices() throws {
    guard !queuedNotices.isEmpty else { return }
    try output?.writeInvalidatingBaseline("\r\n")
    for notice in queuedNotices { try emit(notice) }
    queuedNotices.removeAll(keepingCapacity: true)
    try prompt()
  }
  package func emit(_ text: String) throws {
    guard !text.isEmpty else { return }
    var message = ""
    for scalar in text.unicodeScalars {
      if scalar == "\n" { message += "\r" }
      message.unicodeScalars.append(scalar)
    }
    try output?.writeInvalidatingBaseline(message + "\r\n")
  }
  package func echo(_ text: String) throws { try output?.writeInvalidatingBaseline(text) }
  package func prompt() throws {
    try output?.writeInvalidatingBaseline(
      commands.protectsInput ? "Protected command: " : "Command: ")
  }

  @MainActor @discardableResult
  package func writeClipboard(_ text: String) throws -> Bool {
    let host = externalReaderOutput.map { $0 as? any ClipboardWritingHost }
    guard let host = host ?? (terminal as? any ClipboardWritingHost) else {
      throw ClipboardFailure(.noClipboard)
    }
    return try host.writeClipboard(text)
  }
  @MainActor package func readClipboard() throws -> String? {
    let host = externalReaderOutput.map { $0 as? any ClipboardReadingHost }
    guard let host = host ?? (terminal as? any ClipboardReadingHost) else {
      throw ClipboardFailure(.noClipboard)
    }
    return try host.readClipboard()
  }

  @MainActor package func readPrimarySelection() throws -> String? {
    if let externalReaderOutput {
      return try (externalReaderOutput as? any ClipboardReadingHost)?.readPrimarySelection()
    }
    return try (terminal as? any ClipboardReadingHost)?.readPrimarySelection()
  }
}

extension TerminalReaderHost: EditorClipboardWritingHost {
  @MainActor
  package func writeEditorClipboard(_ text: String) throws -> EditorClipboardOutcome {
    let host = externalReaderOutput.map { $0 as? any ClipboardWritingHost }
    guard let host = host ?? (terminal as? any ClipboardWritingHost) else {
      throw ClipboardFailure(.noClipboard)
    }
    return try editorClipboardWrite(text, to: host)
  }
}
