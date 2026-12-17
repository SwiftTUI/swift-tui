import SwiftTUICore

extension RuntimeConfiguration {
  /// Builds a `RuntimeConfiguration` from environment variables and TTY status.
  ///
  /// Delegates to `TerminalCapabilityProfile.detect(environment:isTTY:)` for vars
  /// it already reads (`NO_COLOR`, `TERM`, `COLORTERM`, `LANG`/`LC_*`).
  /// This resolver owns `SWIFTTUI_*`, `FORCE_COLOR`, `CLICOLOR`, `CLICOLOR_FORCE`, and `CI`.
  ///
  /// Precedence within env-var resolution:
  /// 1. Nonempty `NO_COLOR` always wins over `FORCE_COLOR`; an empty value is ignored
  /// 2. Enabled force variables override `CLICOLOR=0`; otherwise it disables color.
  /// 3. `SWIFTTUI_ACCESSIBLE=1` is shorthand for `SWIFTTUI_REDUCE_MOTION=1`
  ///    plus `SWIFTTUI_CURSOR_FOLLOWS_FOCUS=1`, and wins over explicit `0`
  ///    values on those two variables
  /// 4. CLI flags (in `SwiftTUIArguments`) layer on top of this result
  ///
  /// A `SWIFTTUI_*` variable whose value has no meaning keeps its default and
  /// adds an issue to ``issues``. A blank value counts as no value.
  public static func detect(
    environment: [String: String],
    isStdoutTTY: Bool
  ) -> RuntimeConfiguration {
    detect(environment: environment, isStdoutTTY: isStdoutTTY, colorOverride: nil)
  }

  // An explicit color choice affects the automatic reader fallback as
  // well as the palette. Keep this decision in one place for both launchers.
  package static func detect(
    environment: [String: String],
    isStdoutTTY: Bool,
    colorOverride: ColorMode?
  ) -> RuntimeConfiguration {
    let profile = TerminalCapabilityProfile.detect(environment: environment, isTTY: isStdoutTTY)

    // Color resolution. NO_COLOR > FORCE_COLOR/CLICOLOR_FORCE > CLICOLOR=0 > TTY auto.
    let color: ColorMode =
      colorOverride
      ?? {
        if let noColor = environment["NO_COLOR"], !noColor.isEmpty { return .never }
        let forcesColor = [environment["FORCE_COLOR"], environment["CLICOLOR_FORCE"]]
          .compactMap { $0?.lowercased() }
          .contains { !$0.isEmpty && $0 != "0" && $0 != "false" }
        if forcesColor { return .always }
        if environment["CLICOLOR"] == "0" { return .never }
        // Honor TerminalCapabilityProfile's TTY-derived decision:
        return profile.colorLevel == .none ? .never : .auto
      }()

    // Glyphs: directly mirror TerminalCapabilityProfile.detect.
    let glyphs: GlyphMode = profile.glyphLevel == .ascii ? .ascii : .unicode

    // Stable output: non-TTY or CI suppresses built-in motion for deterministic
    // capture, but it is not exposed to app code as an accessibility preference.
    let isCI = environment["CI"].map { !$0.isEmpty && $0 != "false" && $0 != "0" } ?? false
    var stableOutput = isCI || !isStdoutTTY
    var motion: MotionMode = .normal

    // Output mode.
    var output: OutputMode = .tui
    var glyphsResolved = glyphs

    var reader = EnvironmentValueReader { environment[$0] }
    func preference(_ key: SwiftTUIEnvironmentVariable) -> Bool? { reader.preference(key) }

    // SWIFTTUI_* family — overlay on top of the above.
    if preference(.ascii) == true {
      glyphsResolved = .ascii
    }
    if preference(.reduceMotion) == true { motion = .reduced }
    var cursorFollowsFocus = preference(.cursorFollowsFocus) ?? false
    // SWIFTTUI_ACCESSIBLE is a convenience alias for reduced motion plus
    // cursor-follows-focus. It wins over explicit `0` values on either.
    if preference(.accessible) == true {
      motion = .reduced
      cursorFollowsFocus = true
    }
    if preference(.json) == true {
      output = .json
    }

    // Web config.
    func port(_ key: SwiftTUIEnvironmentVariable) -> Int {
      reader.value(key, expecting: "a number from 0 to 65535") { text in
        Int(text).flatMap { (0...65535).contains($0) ? $0 : nil }
      } ?? 0
    }
    let web: WebConfig? = {
      guard preference(.web) == true else { return nil }
      let port = port(.port)
      let bind = environment[.bind] ?? "127.0.0.1"
      let requestedOpen = preference(.open) ?? false
      let disabledOpen = preference(.noOpen) ?? false
      let openBrowser = requestedOpen && !disabledOpen
      let sceneID = environment[.webScene].flatMap { value in
        value.isEmpty ? nil : WindowIdentifier(value)
      }
      return WebConfig(port: port, bind: bind, openBrowser: openBrowser, sceneID: sceneID)
    }()

    // Hosted viewers are interactive even when the server has no terminal.
    if web != nil { stableOutput = false }
    stableOutput = preference(.stableOutput) ?? stableOutput

    let debug = preference(.debug) ?? false

    var configuration = RuntimeConfiguration(
      color: color,
      glyphs: glyphsResolved,
      motion: motion,
      stableOutput: stableOutput,
      // A hosted session presents surface frames; JSON is a terminal output mode.
      output: web == nil ? output : .tui,
      web: web,
      debug: debug,
      cursorFollowsFocus: cursorFollowsFocus
    )
    configuration.accessibilityPreferences = .init(
      reduceMotion: preference(.reduceMotion),
      contrast: preference(.increaseContrast).map { $0 ? .increased : .standard },
      differentiateWithoutColor: preference(.differentiateWithoutColor),
      reduceTransparency: preference(.reduceTransparency),
      accessibilityPalette: reader.value(
        .accessibilityPalette,
        expecting: AccessibilityPalette.allCases.map(\.rawValue).joined(separator: ", "),
        AccessibilityPalette.init(rawValue:)))
    configuration.companion =
      reader.value(.companion, expecting: "auto, on or off", CompanionMode.init(rawValue:)) ?? .auto
    configuration.companionPort = port(.companionPort)
    // Interactive dumb terminals default to the reader unless the caller
    // requested color. An explicit reader preference always wins.
    configuration.terminalReader =
      preference(.reader)
      ?? (isStdoutTTY && color != .always && environment["TERM"]?.lowercased() == "dumb")
    if FeatureFlags.booleanValue(environment[.kittyKeyboard]) == false {
      configuration.keyboardReporting = .classic
    }

    reader.checkProcessSettings()
    configuration.issues = reader.issues
    return configuration
  }
}
