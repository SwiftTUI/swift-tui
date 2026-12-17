import SwiftTUI
import Testing

@testable import SwiftTUIArguments

struct SwiftTUIOptionsResolutionTests {
  @Test("Keyboard negotiation, proxy hints and the kill switch resolve independently")
  func keyboardReporting() throws {
    let defaults = try SwiftTUIOptions.parse([]).runtimeConfiguration(
      environment: [:], isStdoutTTY: true)
    #expect(defaults.keyboardReporting == .automatic)
    #expect(defaults.keyboardProtocolHint == nil)
    #expect(!defaults.inspectKeyboard)
    let options = try SwiftTUIOptions.parse([
      "--keyboard-reporting", "kitty", "--keyboard-protocol", "xterm", "--inspect-keyboard",
    ])
    let explicit = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(explicit.keyboardReporting == .kitty)
    #expect(explicit.keyboardProtocolHint == .xterm)
    #expect(explicit.inspectKeyboard)
    let disabled = options.runtimeConfiguration(
      environment: ["SWIFTTUI_KITTY_KEYBOARD": "0"], isStdoutTTY: true)
    #expect(disabled.keyboardReporting == .classic)
    #expect(disabled.keyboardProtocolHint == .xterm)
    #expect(throws: (any Error).self) {
      try SwiftTUIOptions.parse(["--keyboard-protocol", "guess"])
    }
    #expect(throws: (any Error).self) {
      try SwiftTUIOptions.parse(["--keyboard-reporting", "xterm"])
    }
  }

  @Test("Explicit reader settings win over forced color on limited terminals")
  func limitedTerminalColorPreference() throws {
    func usesReader(_ args: [String], _ environment: [String: String]) throws -> Bool {
      try SwiftTUIOptions.parse(args).runtimeConfiguration(
        environment: environment.merging(["TERM": "dumb"]) { $1 }, isStdoutTTY: true
      ).terminalReader
    }
    let forced = ["FORCE_COLOR": "1"]
    #expect(try !usesReader([], forced))
    #expect(try !usesReader([], ["CLICOLOR_FORCE": "1"]))
    #expect(try usesReader([], ["FORCE_COLOR": "1", "NO_COLOR": "1"]))
    #expect(try !usesReader(["--force-color"], [:]))
    #expect(try usesReader(["--no-color"], forced))
    #expect(try usesReader(["--reader"], forced))
    #expect(try usesReader(["--force-color"], ["SWIFTTUI_READER": "1"]))
  }

  @Test("An interactive dumb terminal defaults to the reader unless explicitly disabled")
  func readerOnLimitedTerminal() throws {
    let environment = ["TERM": "dumb"]
    let options = try SwiftTUIOptions.parse([])
    #expect(
      options.runtimeConfiguration(environment: environment, isStdoutTTY: true).terminalReader)
    #expect(
      !options.runtimeConfiguration(environment: environment, isStdoutTTY: false).terminalReader)
    let explicit = try SwiftTUIOptions.parse(["--no-reader"])
    #expect(
      !explicit.runtimeConfiguration(environment: environment, isStdoutTTY: true).terminalReader)
  }

  @Test(
    "web presentation wins over JSON from flags or environment", arguments: [false, true],
    [false, true])
  func webOverridesJSON(webFlag: Bool, jsonFlag: Bool) throws {
    var environment: [String: String] = [:]
    var flags: [String] = []
    if webFlag { flags.append("--web") } else { environment["SWIFTTUI_WEB"] = "1" }
    if jsonFlag { flags.append("--json") } else { environment["SWIFTTUI_JSON"] = "1" }
    let configuration = try SwiftTUIOptions.parse(flags).runtimeConfiguration(
      environment: environment, isStdoutTTY: false)
    #expect(configuration.web != nil)
    #expect(configuration.output == .tui)
  }

  @Test(
    "web defaults inherit independently and explicit defaults override", arguments: [false, true])
  func webOptionPresence(explicitWeb: Bool) throws {
    let prefix = explicitWeb ? ["--web"] : []
    let environment = [
      "SWIFTTUI_WEB": "1", "SWIFTTUI_PORT": "9000", "SWIFTTUI_BIND": "::1",
      "SWIFTTUI_OPEN": "1", "SWIFTTUI_WEB_SCENE": "inherited",
    ]
    let inherited = try SwiftTUIOptions.parse(prefix).runtimeConfiguration(
      environment: environment, isStdoutTTY: false
    ).web
    #expect(inherited?.port == 9000)
    #expect(inherited?.bind == "::1")
    #expect(inherited?.openBrowser == true)
    #expect(inherited?.sceneID == WindowIdentifier("inherited"))
    let explicit = try SwiftTUIOptions.parse(
      prefix + [
        "--port", "0", "--bind", "127.0.0.1", "--no-open", "--scene", "",
      ]
    ).runtimeConfiguration(environment: environment, isStdoutTTY: false).web
    #expect(explicit?.port == 0)
    #expect(explicit?.bind == "127.0.0.1")
    #expect(explicit?.openBrowser == false)
    #expect(explicit?.sceneID == nil)
  }

  @Test("reader launch choice is inherited from the environment and explicitly overridable")
  func readerChoice() throws {
    let defaults = try SwiftTUIOptions.parse([])
    #expect(!defaults.runtimeConfiguration(environment: [:], isStdoutTTY: true).terminalReader)
    #expect(
      defaults.runtimeConfiguration(environment: ["SWIFTTUI_READER": "1"], isStdoutTTY: true)
        .terminalReader)
    let enabled = try SwiftTUIOptions.parse(["--reader"])
    #expect(
      enabled.runtimeConfiguration(environment: ["SWIFTTUI_READER": "0"], isStdoutTTY: true)
        .terminalReader)
    let disabled = try SwiftTUIOptions.parse(["--no-reader"])
    #expect(
      !disabled.runtimeConfiguration(environment: ["SWIFTTUI_READER": "1"], isStdoutTTY: true)
        .terminalReader)
  }
  @Test("All defaults, empty env, TTY → auto color, unicode, normal motion")
  func defaultsTTY() throws {
    let options = try SwiftTUIOptions.parse([])
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(configuration.color == .auto)
    #if os(Windows)
      // The Windows console arm never keys glyphs on locale — the session
      // controller owns the UTF-8 codepages — so an empty environment
      // resolves unicode (Windows plan, Stage 6 item 10).
      #expect(configuration.glyphs == .unicode)
    #else
      #expect(configuration.glyphs == .ascii)  // No UTF-8 in locale
    #endif
    #expect(configuration.motion == .normal)
    #expect(configuration.stableOutput == false)
  }

  @Test("--stable-output suppresses capture motion without changing accessibility")
  func cliStableOutputIsIndependent() throws {
    var options = try SwiftTUIOptions.parse([])
    options.stableOutput = true
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(configuration.motion == .normal)
    #expect(configuration.stableOutput == true)
  }

  @Test("CI baseline remains stable when --reduce-motion is absent")
  func ciStableOutputIsIndependent() throws {
    let options = try SwiftTUIOptions.parse([])
    let configuration = options.runtimeConfiguration(
      environment: ["CI": "true"], isStdoutTTY: true)
    #expect(configuration.motion == .normal)
    #expect(configuration.stableOutput == true)
  }

  @Test("--no-color flag wins regardless of env or TTY")
  func cliNoColorWinsOverEnv() throws {
    var options = try SwiftTUIOptions.parse([])
    options.noColor = true
    let configuration = options.runtimeConfiguration(
      environment: ["FORCE_COLOR": "1"], isStdoutTTY: true)
    #expect(configuration.color == .never)
  }

  @Test("--force-color flag forces color even on non-TTY")
  func cliForceColorOnNonTTY() throws {
    var options = try SwiftTUIOptions.parse([])
    options.forceColor = true
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: false)
    #expect(configuration.color == .always)
  }

  @Test("--no-color wins over --force-color")
  func cliNoColorWinsOverForceColor() throws {
    var options = try SwiftTUIOptions.parse([])
    options.noColor = true
    options.forceColor = true
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(configuration.color == .never)
  }

  @Test("--accessible implies reduce-motion and cursor-follows-focus")
  func cliAccessibleImpliesPolicy() throws {
    var options = try SwiftTUIOptions.parse([])
    options.accessible = true
    let configuration = options.runtimeConfiguration(
      environment: ["LANG": "en_US.UTF-8"], isStdoutTTY: true)
    #expect(configuration.output == .tui)
    #expect(configuration.motion == .reduced)
    #expect(configuration.cursorFollowsFocus == true)
  }

  @Test("--json sets output mode to .json")
  func cliJsonSetsOutput() throws {
    var options = try SwiftTUIOptions.parse([])
    options.json = true
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(configuration.output == .json)
  }

  @Test("--cursor-follows-focus enables terminal cursor focus-following")
  func cliCursorFollowsFocus() throws {
    var options = try SwiftTUIOptions.parse([])
    options.cursorFollowsFocus = true
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(configuration.cursorFollowsFocus == true)
  }

  @Test("SWIFTTUI_CURSOR_FOLLOWS_FOCUS is honored when CLI flag is default")
  func envCursorFollowsFocusHonoredWhenCLIDefault() throws {
    let options = try SwiftTUIOptions.parse([])
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_CURSOR_FOLLOWS_FOCUS": "1"], isStdoutTTY: true)
    #expect(configuration.cursorFollowsFocus == true)
  }

  @Test("--json and --accessible compose: JSON output with accessible policy")
  func cliJsonComposesWithAccessible() throws {
    var options = try SwiftTUIOptions.parse([])
    options.accessible = true
    options.json = true
    let configuration = options.runtimeConfiguration(
      environment: ["LANG": "en_US.UTF-8"], isStdoutTTY: true)
    #expect(configuration.output == .json)
    #expect(configuration.motion == .reduced)
    #expect(configuration.cursorFollowsFocus == true)
  }

  @Test("--accessible composes with SWIFTTUI_JSON=1")
  func cliAccessibleComposesWithEnvJson() throws {
    var options = try SwiftTUIOptions.parse([])
    options.accessible = true
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_JSON": "1", "LANG": "en_US.UTF-8"], isStdoutTTY: true)
    #expect(configuration.output == .json)
    #expect(configuration.motion == .reduced)
    #expect(configuration.cursorFollowsFocus == true)
  }

  @Test("--accessible implications ignore env opt-outs")
  func cliAccessibleIgnoresEnvOptOuts() throws {
    var options = try SwiftTUIOptions.parse([])
    options.accessible = true
    let configuration = options.runtimeConfiguration(
      environment: [
        "SWIFTTUI_REDUCE_MOTION": "0",
        "SWIFTTUI_CURSOR_FOLLOWS_FOCUS": "0",
        "LANG": "en_US.UTF-8",
      ], isStdoutTTY: true)
    #expect(configuration.output == .tui)
    #expect(configuration.motion == .reduced)
    #expect(configuration.cursorFollowsFocus == true)
  }

  @Test("--json composes with SWIFTTUI_ACCESSIBLE=1")
  func cliJsonComposesWithEnvAccessible() throws {
    var options = try SwiftTUIOptions.parse([])
    options.json = true
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_ACCESSIBLE": "1", "LANG": "en_US.UTF-8"], isStdoutTTY: true)
    #expect(configuration.output == .json)
    #expect(configuration.motion == .reduced)
    #expect(configuration.cursorFollowsFocus == true)
  }

  @Test("--web --port 9000 --bind 0.0.0.0 produces WebConfig")
  func cliWebProducesWebConfig() throws {
    var options = try SwiftTUIOptions.parse([])
    options.web = true
    options.port = 9000
    options.bind = "0.0.0.0"
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(configuration.web?.port == 9000)
    #expect(configuration.web?.bind == "0.0.0.0")
    #expect(configuration.web?.openBrowser == false)
    #expect(configuration.web?.sceneID == nil)
  }

  @Test("--web --scene details produces WebConfig with scene id")
  func cliWebSceneProducesWebConfigWithSceneID() throws {
    var options = try SwiftTUIOptions.parse([])
    options.web = true
    options.scene = "details"
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(configuration.web?.sceneID == WindowIdentifier("details"))
  }

  @Test("--web --open produces WebConfig with browser open enabled")
  func cliWebOpenProducesWebConfigWithOpenEnabled() throws {
    var options = try SwiftTUIOptions.parse([])
    options.web = true
    options.open = true
    let configuration = options.runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(configuration.web?.openBrowser == true)
  }

  @Test("SWIFTTUI_WEB and SWIFTTUI_OPEN produce WebConfig with browser open enabled")
  func envWebOpenProducesWebConfigWithOpenEnabled() throws {
    let options = try SwiftTUIOptions.parse([])
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_WEB": "1", "SWIFTTUI_OPEN": "1"],
      isStdoutTTY: true
    )
    #expect(configuration.web?.openBrowser == true)
  }

  @Test("SWIFTTUI_WEB_SCENE produces WebConfig with scene id")
  func envWebSceneProducesWebConfigWithSceneID() throws {
    let options = try SwiftTUIOptions.parse([])
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_WEB": "1", "SWIFTTUI_WEB_SCENE": "details"],
      isStdoutTTY: true
    )
    #expect(configuration.web?.sceneID == WindowIdentifier("details"))
  }

  @Test("SWIFTTUI_WEB defaults browser open to false")
  func envWebDefaultsBrowserOpenToFalse() throws {
    let options = try SwiftTUIOptions.parse([])
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_WEB": "1"],
      isStdoutTTY: true
    )
    #expect(configuration.web?.openBrowser == false)
  }

  @Test("SWIFTTUI_OPEN=0 keeps browser open disabled")
  func envOpenZeroKeepsBrowserOpenDisabled() throws {
    let options = try SwiftTUIOptions.parse([])
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_WEB": "1", "SWIFTTUI_OPEN": "0"],
      isStdoutTTY: true
    )
    #expect(configuration.web?.openBrowser == false)
  }

  @Test("SWIFTTUI_NO_OPEN explicitly disables browser open")
  func envNoOpenOverridesOpen() throws {
    let options = try SwiftTUIOptions.parse([])
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_WEB": "1", "SWIFTTUI_OPEN": "1", "SWIFTTUI_NO_OPEN": "1"],
      isStdoutTTY: true
    )
    #expect(configuration.web?.openBrowser == false)
  }

  @Test("Env var honored when CLI flag is default")
  func envVarHonoredWhenCLIDefault() throws {
    let options = try SwiftTUIOptions.parse([])
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_DEBUG": "1"], isStdoutTTY: true)
    #expect(configuration.debug == true)
  }

  @Test("CLI flag overrides env var")
  func cliOverridesEnv() throws {
    var options = try SwiftTUIOptions.parse([])
    options.debug = true
    let configuration = options.runtimeConfiguration(
      environment: ["SWIFTTUI_DEBUG": "0"], isStdoutTTY: true)
    #expect(configuration.debug == true)
  }

}

extension SwiftTUIOptionsResolutionTests {
  @Test("explicit accessibility choices override environment and auto returns to host detection")
  func explicitAccessibilityPreferences() throws {
    let environment = [
      "SWIFTTUI_REDUCE_MOTION": "1", "SWIFTTUI_INCREASE_CONTRAST": "1",
      "SWIFTTUI_DIFFERENTIATE_WITHOUT_COLOR": "1", "SWIFTTUI_REDUCE_TRANSPARENCY": "1",
      "SWIFTTUI_ACCESSIBILITY_PALETTE": "monochrome",
    ]
    let off = try SwiftTUIOptions.parse([
      "--motion-preference", "off", "--contrast-preference", "off",
      "--differentiate-without-color", "off", "--reduce-transparency", "off",
      "--accessibility-palette", "standard",
    ]).runtimeConfiguration(environment: environment, isStdoutTTY: true)
    #expect(off.motion == .normal)
    #expect(
      off.accessibilityPreferences
        == .init(
          reduceMotion: false, contrast: .standard,
          differentiateWithoutColor: false, reduceTransparency: false,
          accessibilityPalette: .standard))
    let automatic = try SwiftTUIOptions.parse([
      "--motion-preference", "auto", "--contrast-preference", "auto",
      "--differentiate-without-color", "auto", "--reduce-transparency", "auto",
      "--accessibility-palette", "auto",
    ]).runtimeConfiguration(environment: environment, isStdoutTTY: true)
    #expect(automatic.motion == .normal)
    #expect(automatic.accessibilityPreferences == .init())
    let accessible = try SwiftTUIOptions.parse(["--motion-preference", "off", "--accessible"])
      .runtimeConfiguration(environment: [:], isStdoutTTY: true)
    #expect(accessible.motion == .reduced)
    #expect(throws: (any Error).self) {
      try SwiftTUIOptions.parse(["--accessibility-palette", "unknown"])
    }
  }
}

@Test("companion choices override environment including explicit ephemeral port")
func companionChoiceResolution() throws {
  let environment = ["SWIFTTUI_COMPANION": "off", "SWIFTTUI_COMPANION_PORT": "9321"]
  let defaults = try SwiftTUIOptions.parse([]).runtimeConfiguration(
    environment: environment, isStdoutTTY: true)
  #expect(defaults.companion == .off && defaults.companionPort == 9321)
  let explicit = try SwiftTUIOptions.parse([
    "--companion", "auto", "--companion-port", "0", "--companion-url",
  ])
  .runtimeConfiguration(environment: environment, isStdoutTTY: true)
  #expect(explicit.companion == .auto && explicit.companionPort == 0 && explicit.printCompanionURL)
  #expect(throws: (any Error).self) { try SwiftTUIOptions.parse(["--companion-port", "65536"]) }
}

@Test("options keep the issues that the environment's values raised")
func optionsKeepEnvironmentIssues() throws {
  let configuration = try SwiftTUIOptions.parse(["--ascii"]).runtimeConfiguration(
    environment: ["SWIFTTUI_COMPANION": "sometimes"], isStdoutTTY: true)
  #expect(configuration.glyphs == .ascii)
  #expect(configuration.issues.map(\.detail) == ["sometimes"])
}
