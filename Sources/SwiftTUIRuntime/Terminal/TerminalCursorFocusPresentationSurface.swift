import SwiftTUICore

package protocol TerminalCursorFocusPresentationSurface: TerminalCommandPresentationSurface {
  /// Presents the frame with its final cursor state. Terminal wrappers forward
  /// the scope so the host that owns the output bytes can batch both.
  func withCursorFocus(
    at point: CellPoint?, presenting frame: () throws -> PresentationMetrics
  ) throws -> PresentationMetrics
  func presentAccessibilityCursorFocus(at point: CellPoint?) throws
}

extension TerminalCursorFocusPresentationSurface {
  package func withCursorFocus(
    at point: CellPoint?, presenting frame: () throws -> PresentationMetrics
  ) throws -> PresentationMetrics {
    let metrics = try frame()
    try presentAccessibilityCursorFocus(at: point)
    return metrics
  }

  package func presentAccessibilityCursorFocus(at point: CellPoint?) throws {
    if let point {
      try moveCursor(to: point)
      try write("\u{001B}[?25h")
    } else {
      try write("\u{001B}[?25l")
    }
  }
}
