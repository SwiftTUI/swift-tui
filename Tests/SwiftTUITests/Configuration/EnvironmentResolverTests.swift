import Testing

@testable import SwiftTUIRuntime

struct EnvironmentResolverTests {
  @Test(
    "headless web sessions animate unless capture is explicitly requested",
    arguments: [false, true], [false, true])
  func webStableOutput(isTTY: Bool, ci: Bool) {
    var env = ["SWIFTTUI_WEB": "1", "CI": ci ? "true" : "false"]
    #expect(!RuntimeConfiguration.detect(environment: env, isStdoutTTY: isTTY).stableOutput)
    env["SWIFTTUI_STABLE_OUTPUT"] = "1"
    #expect(RuntimeConfiguration.detect(environment: env, isStdoutTTY: isTTY).stableOutput)
    env["SWIFTTUI_STABLE_OUTPUT"] = "0"
    env["SWIFTTUI_REDUCE_MOTION"] = "1"
    let reduced = RuntimeConfiguration.detect(environment: env, isStdoutTTY: isTTY)
    #expect(!reduced.stableOutput)
    #expect(reduced.motion == .reduced)
    env.removeValue(forKey: "SWIFTTUI_STABLE_OUTPUT")
    env["SWIFTTUI_WEB"] = "0"
    #expect(
      RuntimeConfiguration.detect(environment: env, isStdoutTTY: isTTY).stableOutput
        == (ci || !isTTY))
  }

  @Test("web sessions override terminal JSON output")
  func webOverridesJSON() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["SWIFTTUI_WEB": "1", "SWIFTTUI_JSON": "1"], isStdoutTTY: false)
    #expect(configuration.web != nil)
    #expect(configuration.output == .tui)
  }

  @Test(
    "Invalid environment ports fall back to automatic allocation",
    arguments: ["", "invalid", "-1", "65536", "70000", "99999", "999999999999999999999999"])
  func invalidEnvironmentPorts(value: String) {
    let configuration = RuntimeConfiguration.detect(
      environment: [
        "SWIFTTUI_COMPANION_PORT": value, "SWIFTTUI_WEB": "1", "SWIFTTUI_PORT": value,
      ], isStdoutTTY: true)
    #expect(configuration.companionPort == 0)
    #expect(configuration.web?.port == 0)
  }

  @Test(
    "A variable with an unknown value keeps its default and adds an issue that names it",
    arguments: [
      ("SWIFTTUI_REDUCE_MOTION", "maybe"), ("SWIFTTUI_WEB", "on please"),
      ("SWIFTTUI_COMPANION", "sometimes"), ("SWIFTTUI_COMPANION_PORT", "70000"),
      ("SWIFTTUI_ACCESSIBILITY_PALETTE", "sepia"), ("SWIFTTUI_RENDER_MODE", "fast"),
      ("SWIFTTUI_SOUNDNESS_PROBE", "2x"), ("SWIFTTUI_KITTY_KEYBOARD", "legacy"),
      ("SWIFTTUI_REUSE_TRACE", "file"), ("SWIFTTUI_TRACE", "hologram"),
      ("SWIFTTUI_TRACE", "memo@none"),
    ])
  func unknownValueAddsAnIssue(name: String, value: String) throws {
    var configuration = RuntimeConfiguration.detect(environment: [name: value], isStdoutTTY: true)
    #expect(configuration.issues.count == 1)
    let issue = try #require(configuration.issues.first)
    #expect(issue.typedCode == .Configuration.unrecognizedValue)
    #expect(issue.origin == .system)
    #expect(issue.reason?.rawValue == name)
    #expect(issue.detail == value)
    #expect(issue.message.contains(name))
    configuration.issues = []
    #expect(configuration == RuntimeConfiguration.detect(environment: [:], isStdoutTTY: true))
  }

  @Test("Each variable with an unknown value has an issue of its own")
  func unknownValuesAddOneIssueEach() {
    let configuration = RuntimeConfiguration.detect(
      environment: [
        "SWIFTTUI_ASCII": "x", "SWIFTTUI_JSON": "x", "SWIFTTUI_WEB": "1", "SWIFTTUI_PORT": "x",
      ], isStdoutTTY: true)
    #expect(
      configuration.issues.compactMap(\.reason?.rawValue)
        == ["SWIFTTUI_ASCII", "SWIFTTUI_JSON", "SWIFTTUI_PORT"])
    #expect(configuration.withoutIssues.issues.isEmpty)
  }

  @Test("Blank values and known values add no issue")
  func acceptedValuesAddNoIssue() {
    for environment in [
      [:], ["SWIFTTUI_REDUCE_MOTION": " ", "SWIFTTUI_COMPANION": "", "SWIFTTUI_PORT": ""],
      [
        "SWIFTTUI_REDUCE_MOTION": "Yes", "SWIFTTUI_COMPANION": "off",
        "SWIFTTUI_COMPANION_PORT": "8080", "SWIFTTUI_RENDER_MODE": "async-no-drop",
        "SWIFTTUI_SCROLL_BLIT": "0", "SWIFTTUI_UNKNOWN_NAME": "anything",
        "SWIFTTUI_TRACE": "memo@256, reuse,frame-diagnostics",
      ],
    ] {
      let configuration = RuntimeConfiguration.detect(environment: environment, isStdoutTTY: true)
      #expect(configuration.issues.isEmpty, "\(configuration.issues)")
    }
  }

  @Test("Valid environment ports retain their value", arguments: [0, 1, 9321, 65535])
  func validEnvironmentPorts(port: Int) {
    let configuration = RuntimeConfiguration.detect(
      environment: [
        "SWIFTTUI_COMPANION_PORT": String(port), "SWIFTTUI_WEB": "1",
        "SWIFTTUI_PORT": String(port),
      ], isStdoutTTY: true)
    #expect(configuration.companionPort == port)
    #expect(configuration.web?.port == port)
  }

  @Test("Empty environment + TTY produces default-ish configuration")
  func emptyEnvironmentTTY() {
    let configuration = RuntimeConfiguration.detect(environment: [:], isStdoutTTY: true)
    #expect(configuration.color == .auto)
    #if os(Windows)
      // The Windows console arm never keys glyphs on locale — the session
      // controller owns the UTF-8 codepages — so an empty environment
      // resolves unicode (Windows plan, Stage 6 item 10).
      #expect(configuration.glyphs == .unicode)
    #else
      #expect(configuration.glyphs == .ascii)  // No UTF-8 in locale → ascii fallback (matches TerminalCapabilityProfile.detect)
    #endif
    #expect(configuration.motion == .normal)
    #expect(configuration.stableOutput == false)
    #expect(configuration.debug == false)
  }

  @Test("Empty environment + non-TTY suppresses color and uses stable output")
  func emptyEnvironmentNoTTY() {
    let configuration = RuntimeConfiguration.detect(environment: [:], isStdoutTTY: false)
    #expect(configuration.color == .never)
    #expect(configuration.motion == .normal)
    #expect(configuration.stableOutput == true)
  }

  @Test("NO_COLOR forces color off")
  func noColorEnvVar() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["NO_COLOR": "1"], isStdoutTTY: true)
    #expect(configuration.color == .never)
  }

  @Test("FORCE_COLOR with non-TTY still forces color on")
  func forceColorEnvVar() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["FORCE_COLOR": "1"], isStdoutTTY: false)
    #expect(configuration.color == .always)
  }

  @Test("Empty NO_COLOR preserves automatic and forced color")
  func emptyNoColorEnvVar() {
    #expect(
      RuntimeConfiguration.detect(environment: ["NO_COLOR": ""], isStdoutTTY: true).color
        == .auto)
    #expect(
      RuntimeConfiguration.detect(environment: ["NO_COLOR": ""], isStdoutTTY: false).color
        == .never)
    for forceVariable in ["FORCE_COLOR", "CLICOLOR_FORCE"] {
      #expect(
        RuntimeConfiguration.detect(
          environment: ["NO_COLOR": "", forceVariable: "1"], isStdoutTTY: true
        ).color == .always)
    }
  }

  @Test("Only nonempty NO_COLOR disables POSIX and Windows color", arguments: ["", "0", "1"])
  func noColorCapabilityProfiles(value: String) {
    let environment = ["NO_COLOR": value, "TERM": "xterm-256color", "COLORTERM": "truecolor"]
    let profiles = [
      TerminalCapabilityProfile.detectPOSIXTerminal(environment: environment, isTTY: true),
      TerminalCapabilityProfile.detectWindowsConsole(environment: environment, isTTY: true),
    ]
    for profile in profiles {
      #expect(profile.colorLevel == (value.isEmpty ? .trueColor : .none))
      #expect(profile.emitsStyleEscapeSequences == value.isEmpty)
    }
  }

  @Test("NO_COLOR wins over FORCE_COLOR")
  func noColorWinsOverForceColor() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["NO_COLOR": "1", "FORCE_COLOR": "1"], isStdoutTTY: true)
    #expect(configuration.color == .never)
  }

  @Test("CLICOLOR=0 disables color")
  func cliColorZero() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["CLICOLOR": "0"], isStdoutTTY: true)
    #expect(configuration.color == .never)
  }

  @Test("CLICOLOR_FORCE=1 forces color on")
  func cliColorForce() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["CLICOLOR_FORCE": "1"], isStdoutTTY: false)
    #expect(configuration.color == .always)
  }

  @Test("CI=true triggers stable output without changing accessibility motion")
  func ciTriggersStableOutput() {
    let configuration = RuntimeConfiguration.detect(environment: ["CI": "true"], isStdoutTTY: true)
    #expect(configuration.motion == .normal)
    #expect(configuration.stableOutput == true)
    #expect(configuration.output == .tui)
  }

  @Test("LANG=C forces ASCII glyphs")
  func langCForcesAscii() {
    let configuration = RuntimeConfiguration.detect(environment: ["LANG": "C"], isStdoutTTY: true)
    #if os(Windows)
      // The Windows console arm ignores POSIX locale variables entirely
      // (Windows plan, Stage 6 item 10); LANG=C is a POSIX-only signal.
      #expect(configuration.glyphs == .unicode)
    #else
      #expect(configuration.glyphs == .ascii)
    #endif
  }

  @Test("LANG with UTF-8 enables unicode glyphs")
  func langUtf8EnablesUnicode() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["LANG": "en_US.UTF-8"], isStdoutTTY: true)
    #expect(configuration.glyphs == .unicode)
  }

  @Test("SWIFTTUI_ACCESSIBLE=1 implies reduced motion and cursor-follows-focus")
  func swiftTUIAccessible() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["SWIFTTUI_ACCESSIBLE": "1", "LANG": "en_US.UTF-8"], isStdoutTTY: true)
    #expect(configuration.output == .tui)
    #expect(configuration.motion == .reduced)
    #expect(configuration.cursorFollowsFocus == true)
    #expect(configuration.glyphs == .unicode)
  }

  @Test("SWIFTTUI_ASCII=1 sets ASCII glyphs")
  func swiftTUIAscii() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["SWIFTTUI_ASCII": "1"], isStdoutTTY: true)
    #expect(configuration.glyphs == .ascii)
  }

  @Test("SWIFTTUI_REDUCE_MOTION=1 sets reduced motion")
  func swiftTUIReduceMotion() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["SWIFTTUI_REDUCE_MOTION": "1"], isStdoutTTY: true)
    #expect(configuration.motion == .reduced)
  }

  @Test("SWIFTTUI_DEBUG=1 sets debug=true")
  func swiftTUIDebug() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["SWIFTTUI_DEBUG": "1"], isStdoutTTY: true)
    #expect(configuration.debug == true)
  }

  @Test("SWIFTTUI_WEB=1 with default port produces WebConfig")
  func swiftTUIWeb() {
    let configuration = RuntimeConfiguration.detect(
      environment: [
        "SWIFTTUI_WEB": "1", "SWIFTTUI_PORT": "9999", "SWIFTTUI_BIND": "0.0.0.0",
        "SWIFTTUI_NO_OPEN": "1",
      ],
      isStdoutTTY: true)
    #expect(configuration.web?.port == 9999)
    #expect(configuration.web?.bind == "0.0.0.0")
    #expect(configuration.web?.openBrowser == false)
  }

  @Test("SWIFTTUI_JSON=1 sets output to .json")
  func swiftTUIJson() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["SWIFTTUI_JSON": "1"], isStdoutTTY: true)
    #expect(configuration.output == .json)
  }

  @Test("SWIFTTUI_CURSOR_FOLLOWS_FOCUS=1 sets cursorFollowsFocus=true")
  func swiftTUICursorFollowsFocus() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["SWIFTTUI_CURSOR_FOLLOWS_FOCUS": "1"], isStdoutTTY: true)
    #expect(configuration.cursorFollowsFocus == true)
  }

  @Test("CI stable output remains independent of an explicit accessibility opt-out")
  func ciWithExplicitMotionOff() {
    let configuration = RuntimeConfiguration.detect(
      environment: ["CI": "true", "SWIFTTUI_REDUCE_MOTION": "0"], isStdoutTTY: true)
    #expect(configuration.motion == .normal)
    #expect(configuration.stableOutput == true)
  }

  @Test("SWIFTTUI_STABLE_OUTPUT overrides automatic capture policy")
  func explicitStableOutputOverride() {
    let disabled = RuntimeConfiguration.detect(
      environment: ["CI": "true", "SWIFTTUI_STABLE_OUTPUT": "0"],
      isStdoutTTY: false
    )
    let enabled = RuntimeConfiguration.detect(
      environment: ["SWIFTTUI_STABLE_OUTPUT": "1"],
      isStdoutTTY: true
    )
    #expect(disabled.motion == .normal)
    #expect(disabled.stableOutput == false)
    #expect(enabled.motion == .normal)
    #expect(enabled.stableOutput == true)
  }

  @Test("SWIFTTUI_JSON and SWIFTTUI_ACCESSIBLE compose when both set")
  func swiftTUIJsonComposesWithAccessible() {
    let configuration = RuntimeConfiguration.detect(
      environment: [
        "SWIFTTUI_ACCESSIBLE": "1",
        "SWIFTTUI_JSON": "1",
        "LANG": "en_US.UTF-8",
      ], isStdoutTTY: true)
    #expect(configuration.output == .json)
    #expect(configuration.motion == .reduced)
    #expect(configuration.cursorFollowsFocus == true)
  }

  @Test("SWIFTTUI_ACCESSIBLE=1 implications ignore explicit env opt-outs")
  func swiftTUIAccessibleIgnoresEnvOptOuts() {
    let configuration = RuntimeConfiguration.detect(
      environment: [
        "SWIFTTUI_ACCESSIBLE": "1",
        "SWIFTTUI_REDUCE_MOTION": "0",
        "SWIFTTUI_CURSOR_FOLLOWS_FOCUS": "0",
        "LANG": "en_US.UTF-8",
      ], isStdoutTTY: true)
    #expect(configuration.output == .tui)
    #expect(configuration.motion == .reduced)
    #expect(configuration.cursorFollowsFocus == true)
  }
}
