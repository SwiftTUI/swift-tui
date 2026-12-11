import SwiftTUICore

package protocol TerminalCursorFocusHost: TerminalCommandHost {
  /// Presents the frame with its final cursor state. Terminal wrappers forward
  /// the scope so the host that owns the output bytes can batch both.
  func withCursorFocus(
    at point: CellPoint?, presenting frame: () throws -> HostOutputMetrics
  ) throws -> HostOutputMetrics
  func presentAccessibilityCursorFocus(at point: CellPoint?) throws
}

extension TerminalCursorFocusHost {
  package func withCursorFocus(
    at point: CellPoint?, presenting frame: () throws -> HostOutputMetrics
  ) throws -> HostOutputMetrics {
    let metrics = try frame()
    try presentAccessibilityCursorFocus(at: point)
    return metrics
  }

  package func presentAccessibilityCursorFocus(at point: CellPoint?) throws {
    if let point {
      try moveCursor(to: point)
      try writeInvalidatingBaseline("\u{001B}[?25h")
    } else {
      try writeInvalidatingBaseline("\u{001B}[?25l")
    }
  }
}
