public import SwiftTUICore

/// The resolved runtime configuration for a SwiftTUI runner.
/// Argument parsers and environment-variable resolvers produce this value.
/// `TerminalRunner.run(_:configuration:)` and peer runners consume it.
/// This value is Foundation-free, `Sendable`, and value-typed.
public struct RuntimeConfiguration: Sendable, Equatable {
  /// Explicit session choices take precedence over host detection.
  public var accessibilityPreferences = AccessibilityPreferences()

  /// Whether an interactive terminal session offers a loopback browser companion.
  public enum CompanionMode: String, Sendable, Equatable {
    case auto, on, off
  }

  public var companion: CompanionMode = .auto
  /// Companion listener port; zero asks the OS for an available loopback port.
  public var companionPort: Int = 0
  /// Custom browser bundle directory for both the companion and browser-only launch.
  /// `nil` serves the packaged Canvas-only accessibility surface. Build a bundle
  /// with `swifttui-web build:web --renderer dom` to opt into experimental DOM rendering.
  public var browserAssetsPath: String?
  /// Prints companion URLs for running instances of this executable, then exits.
  public var printCompanionURL = false
  /// Starts the sequential terminal reader. F12 also switches modes in a running app.
  public var terminalReader = false

  public enum ColorMode: String, Sendable, Equatable {
    /// Auto-detect from TTY status and env vars (`NO_COLOR`, `FORCE_COLOR`, ...).
    case auto
    /// Force color on regardless of TTY status.
    case always
    /// Disable color regardless of TTY status.
    case never
  }

  public enum GlyphMode: String, Sendable, Equatable {
    /// Allow the full Unicode glyph repertoire including box-drawing and emoji.
    case unicode
    /// Restrict output to 7-bit ASCII glyphs (no box-drawing, emoji, or non-ASCII Unicode).
    case ascii
  }

  public enum MotionMode: String, Sendable, Equatable {
    /// Animations and spinners run as authored.
    case normal
    /// Suppresses animations and spinners.
    /// It also applies accessibility and `prefers-reduced-motion` behavior.
    case reduced
  }

  public enum OutputMode: String, Sendable, Equatable {
    /// Render the SwiftTUI surface to the terminal.
    case tui
    /// Emit JSON instead of a TUI (consumer-defined where supported).
    case json
  }

  /// The configuration for a runner that serves a SwiftTUI app over HTTP, such as the embedded web host.
  public struct WebConfig: Sendable, Equatable {
    /// TCP port. `0` means OS-assigned ephemeral port.
    public let port: Int
    /// Bind address. Defaults to `127.0.0.1` (loopback only).
    public let bind: String
    /// Whether the runner automatically opens the user browser when it starts the server.
    public let openBrowser: Bool
    /// Optional scene identifier to launch when serving over WebHost.
    public let sceneID: WindowIdentifier?

    public init(
      port: Int = 0,
      bind: String = "127.0.0.1",
      openBrowser: Bool = false,
      sceneID: WindowIdentifier? = nil
    ) {
      self.port = port
      self.bind = bind
      self.openBrowser = openBrowser
      self.sceneID = sceneID
    }
  }

  /// Color rendering mode.
  public var color: ColorMode
  /// Glyph repertoire.
  public var glyphs: GlyphMode
  /// Animation/motion policy.
  public var motion: MotionMode
  /// Whether renderers should produce deterministic captured output.
  ///
  /// Stable output suppresses built-in animation without claiming that the
  /// user enabled an accessibility preference. Environment detection enables
  /// it for CI and redirected stdout.
  public var stableOutput: Bool
  /// Top-level output strategy (TUI render or JSON).
  public var output: OutputMode
  /// If this value is not `nil`, the runner serves the app over HTTP.
  /// The runner can use HTTP instead of a local terminal, or it can use both.
  public var web: WebConfig?
  /// Enable framework-internal debug instrumentation (frame timings, render-tree diagnostics).
  public var debug: Bool
  /// Move the terminal hardware cursor to the focused accessibility node with each TUI commit.
  public var cursorFollowsFocus: Bool
  /// What was wrong with the values that this configuration was made from, such
  /// as an environment variable with an unknown value. No session exists yet
  /// when a configuration is made, so it carries its issues, and the first
  /// frame reports them.
  public package(set) var issues: [RuntimeIssue] = []

  public init(
    color: ColorMode = .auto,
    glyphs: GlyphMode = .unicode,
    motion: MotionMode = .normal,
    stableOutput: Bool = false,
    output: OutputMode = .tui,
    web: WebConfig? = nil,
    debug: Bool = false,
    cursorFollowsFocus: Bool = false
  ) {
    self.color = color
    self.glyphs = glyphs
    self.motion = motion
    self.stableOutput = stableOutput
    self.output = output
    self.web = web
    self.debug = debug
    self.cursorFollowsFocus = cursorFollowsFocus
  }

  /// This configuration for a further scene of the same launch. The first
  /// scene reports the issues for both.
  package var withoutIssues: RuntimeConfiguration {
    var configuration = self
    configuration.issues = []
    return configuration
  }

  /// The framework's documented defaults: unicode, normal motion, auto color, TUI output.
  public static let `default` = RuntimeConfiguration()
}
