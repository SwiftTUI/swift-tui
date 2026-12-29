public import SwiftTUIArguments
@_spi(Launch) import SwiftTUIRuntime
@_spi(Launch) import SwiftTUITerminalHost

#if os(Linux)
  public import FoundationEssentials
#else
  public import Foundation
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(ucrt)
  import CRT
#endif

/// One-shot rendering of a SwiftTUI view tree to stdout (or to a string).
///
/// Unlike the interactive runtime, `RenderOnce` does not grab the alternate
/// screen, install signal handlers, or enter a runloop. It resolves, measures,
/// places, draws, and rasterizes the view tree once, then emits the resulting
/// cell buffer as ANSI-decorated text and returns. Output streams naturally
/// to stdout and survives piping to `less`, `tee`, or files.
///
/// Width defaults to the live terminal viewport width, then `$COLUMNS`,
/// then 80. The output keeps the content's natural extent, up to 65,536 cells
/// on either axis and 1,048,576 cells in all; content beyond that bound is
/// clipped. The view receives the resolved accessibility preferences and
/// motion level. Stable output suppresses motion independently of the user's
/// Reduce Motion preference. Color and glyph selection honor `SwiftTUIOptions`
/// and the standard environment precedence (`NO_COLOR`, `CLICOLOR`,
/// `FORCE_COLOR`, `CLICOLOR_FORCE`, `TERM=dumb`, `LANG`/`LC_*` for Unicode).
///
/// A runtime issue of the rendered tree or of the environment goes to the run
/// log and to standard error. The output never holds one.
public enum RenderOnce {
  /// Resolves, measures, places, draws, and rasters the view tree once at the requested width.
  /// Then it writes the ANSI-decorated text of the cell buffer to stdout.
  ///
  /// - Parameters:
  ///   - view: The root view to render.
  ///   - width: Output width in cells. Defaults to the live terminal width,
  ///     then `$COLUMNS`, then 80.
  ///   - options: Parsed `SwiftTUIOptions` providing color/glyph/motion policy.
  ///     Defaults to a fresh options instance (auto-detected behavior).
  ///   - environment: Process environment. Defaults to the current process.
  ///   - isStdoutTTY: Whether stdout is a TTY. Defaults to live detection.
  @MainActor
  public static func print<V: View>(
    _ view: V,
    width: Int? = nil,
    options: SwiftTUIOptions? = nil,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    isStdoutTTY: Bool = standardOutputIsTTY()
  ) {
    let output = render(
      view,
      width: width,
      options: options,
      environment: environment,
      isStdoutTTY: isStdoutTTY
    )
    Swift.print(output)
  }

  /// Same as `print` but returns the rendered string instead of writing to
  /// stdout. Useful for tests and pipelines that consume the rendered output
  /// programmatically.
  @MainActor
  public static func render<V: View>(
    _ view: V,
    width: Int? = nil,
    options: SwiftTUIOptions? = nil,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    isStdoutTTY: Bool = standardOutputIsTTY()
  ) -> String {
    let resolvedWidth = width ?? resolveTerminalWidth(environment: environment)
    // ArgumentParser-managed properties without explicit defaults aren't
    // initialized by the synthesized `init()`, so the blessed way to get a
    // defaults-only instance is `parse([])`. Fall through if even that fails.
    // recovery-ok: an empty command line has no error that a person made.
    let resolvedOptions = options ?? (try? SwiftTUIOptions.parse([])) ?? SwiftTUIOptions()
    let configuration = resolvedOptions.runtimeConfiguration(
      environment: environment,
      isStdoutTTY: isStdoutTTY
    )
    let baseProfile = TerminalCapabilityProfile.detect(
      environment: environment,
      isTTY: isStdoutTTY
    )
    let profile = baseProfile.applying(configuration)

    let renderer = DefaultRenderer()
    let frame = profile.withTextMeasurement {
      renderer.render(
        view, context: configuration.oneShotContext(for: profile),
        proposal: .init(width: resolvedWidth, height: nil)
      )
    }

    for issue in configuration.issues { RuntimeIssueSink.runLog.report(issue) }
    renderer.reportLaunchIssues(of: frame, to: .runLog)

    let surfaceRenderer = TerminalSurfaceRenderer(capabilityProfile: profile)
    let raw = surfaceRenderer.render(frame.rasterSurface)
    // TerminalSurfaceRenderer emits \r\n row separators for the interactive
    // path; non-interactive emission normalizes to \n so piping to files /
    // `less` / `tee` produces a single newline per row.
    return normalizedRows(raw)
  }

  static func normalizedRows(_ raw: String) -> String {
    raw.replacing("\r\n", with: "\n")
  }

  // MARK: - Width detection

  /// Resolves the effective terminal width using the platform console query, then `$COLUMNS`,
  /// then 80.
  public static func resolveTerminalWidth(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> Int {
    resolveTerminalWidth(environment: environment, liveWidth: liveTerminalWidth())
  }

  internal static func resolveTerminalWidth(environment: [String: String], liveWidth: Int?) -> Int {
    if let width = liveWidth, width > 0 {
      return width
    }
    if let columns = environment["COLUMNS"], let parsed = Int(columns), parsed > 0 {
      return parsed
    }
    return 80
  }

  // MARK: - TTY detection

  /// Whether stdout is connected to a terminal.
  public static func standardOutputIsTTY() -> Bool {
    #if canImport(WASILibc)
      return false
    #elseif os(Windows)
      return _isatty(STDOUT_FILENO) != 0
    #else
      return isatty(STDOUT_FILENO) != 0
    #endif
  }

  // MARK: - Platform helpers

  private static func liveTerminalWidth() -> Int? {
    #if canImport(Darwin) || canImport(Glibc) || canImport(ucrt)
      // Share the interactive host's platform controller, including Win32's
      // visible srWindow viewport rather than its scrollback buffer.
      // recovery-ok: output that is not a terminal has no width.
      return TerminalLaunch.outputWidth()
    #else
      return nil
    #endif
  }
}
