public import Foundation
public import SwiftTUIRuntime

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
    // Step 1: Establish the env-var-derived baseline.
    let baseline = RuntimeConfiguration.detect(
      environment: environment, isStdoutTTY: isStdoutTTY)

    // Step 2: Apply explicit CLI choices over the environment baseline.
    // Optional parsed values preserve presence even for explicit defaults.
    var color = baseline.color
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

    // Color: --no-color > --force-color, both override baseline.
    if noColor {
      color = .never
    } else if forceColor {
      color = .always
    }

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

    var configuration = RuntimeConfiguration(
      color: color,
      glyphs: glyphs,
      motion: motion,
      stableOutput: stableOutput,
      output: web == nil ? output : .tui,
      web: web,
      debug: debug,
      cursorFollowsFocus: cursorFollowsFocus
    )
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
    configuration.issues = baseline.issues
    return configuration
  }
}
