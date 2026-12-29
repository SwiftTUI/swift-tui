@_spi(Launch) public import SwiftTUIRuntime

#if os(Linux)
  public import FoundationEssentials
#else
  public import Foundation
#endif

extension SwiftTUIOptions {
  /// Resolves parsed flags + env vars into a `RuntimeConfiguration`.
  ///
  /// Precedence: explicit CLI flag > env var > TTY auto-detect > framework default.
  /// `--no-color` always wins over `--force-color`. `--accessible` implies
  /// `--reduce-motion --cursor-follows-focus`.
  /// Web sessions always send surface frames, overriding JSON output.
  public func runtimeConfiguration(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    isStdoutTTY: Bool = standardOutputIsATTY()
  ) -> RuntimeConfiguration {
    // Apply the explicit color choice before resolving the reader fallback.
    let color: RuntimeConfiguration.ColorMode? = noColor ? .never : forceColor ? .always : nil
    // Select the browser host before applying locale-dependent terminal defaults.
    var hostEnvironment = environment
    if web { hostEnvironment[LaunchEnvironment.web] = "1" }
    let baseline = RuntimeConfiguration.detect(
      environment: hostEnvironment, isStdoutTTY: isStdoutTTY, colorOverride: color)

    // Apply the remaining CLI choices over the environment baseline.
    // Optional parsed values preserve presence even for explicit defaults.
    var glyphs = baseline.glyphs
    var motion = baseline.motion
    var stableOutput = baseline.stableOutput
    var output = baseline.output
    var cursorFollowsFocus = baseline.cursorFollowsFocus
    var preferences = baseline.accessibilityPreferences
    if let motionPreference {
      preferences.reduceMotion = motionPreference.boolValue
      motion = motionPreference == .on ? .reduced : .normal
    }
    if let contrastPreference {
      preferences.contrast = contrastPreference.boolValue.map { $0 ? .increased : .standard }
    }
    if let differentiateWithoutColor {
      preferences.differentiateWithoutColor = differentiateWithoutColor.boolValue
    }
    if let reduceTransparency { preferences.reduceTransparency = reduceTransparency.boolValue }
    if let accessibilityPalette {
      preferences.accessibilityPalette = AccessibilityPalette(rawValue: accessibilityPalette)
    }

    // --accessible expands to --reduce-motion --cursor-follows-focus.
    let effectiveReduceMotion = reduceMotion || accessible
    let effectiveCursorFollowsFocus = self.cursorFollowsFocus || accessible

    // Glyphs: --ascii overrides baseline.
    if ascii {
      glyphs = .ascii
    }

    // Motion: --reduce-motion (or --accessible) overrides baseline.
    if effectiveReduceMotion {
      motion = .reduced
    }
    if self.stableOutput {
      stableOutput = true
    }

    // Cursor focus-following: opt-in for TUI output.
    if effectiveCursorFollowsFocus {
      cursorFollowsFocus = true
    }

    // Output: --json overrides the baseline output mode.
    if json {
      output = .json
    }

    // Web: present iff --web or env var set; CLI values override env var values.
    let web: RuntimeConfiguration.WebConfig? = {
      guard self.web || baseline.web != nil else { return nil }
      let inherited = baseline.web ?? RuntimeConfiguration.WebConfig()
      return RuntimeConfiguration.WebConfig(
        port: parsedPort ?? inherited.port,
        bind: parsedBind ?? inherited.bind,
        openBrowser: parsedOpen ?? inherited.openBrowser,
        sceneID: scene.map { $0.isEmpty ? nil : WindowIdentifier($0) } ?? inherited.sceneID
      )
    }()

    // Debug: --debug overrides baseline.
    let debug = self.debug || baseline.debug

    var configuration = baseline
    configuration.glyphs = glyphs
    configuration.motion = motion
    configuration.stableOutput = stableOutput
    configuration.output = web == nil ? output : .tui
    configuration.web = web
    configuration.debug = debug
    configuration.cursorFollowsFocus = cursorFollowsFocus
    configuration.companion =
      companion.flatMap { RuntimeConfiguration.CompanionMode(rawValue: $0.rawValue) }
      ?? baseline.companion
    configuration.companionPort = companionPort ?? baseline.companionPort
    configuration.printCompanionURL = companionURL
    configuration.terminalReader = reader ?? baseline.terminalReader
    configuration.keyboardReporting =
      baseline.keyboardReporting == .classic ? .classic : keyboardReporting ?? .automatic
    configuration.keyboardProtocolHint = keyboardProtocolHint
    configuration.inspectKeyboard = inspectKeyboard
    configuration.accessibilityPreferences = preferences
    return configuration
  }
}
