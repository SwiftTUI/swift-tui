import Foundation
import SwiftTUI
import SwiftTUIArguments
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUITerminalCLI

@MainActor
struct RenderOnceTests {
  @Test func asciiUserOverride() throws {
    let options = try SwiftTUIOptions.parse(["--ascii", "--no-color"])
    let output = RenderOnce.render(
      VStack(alignment: .leading, spacing: 0) {
        Toggle("Wi-Fi", isOn: .constant(true))
        Toggle("Sound", isOn: .constant(true)).toggleStyle(.checkbox)
      },
      width: 11, options: options,
      environment: ["LANG": "en_US.UTF-8", "SWIFTTUI_GLYPHS": "legacy"], isStdoutTTY: false)
    #expect(output.contains("(*) Wi-Fi"), "\(output)")
    #expect(output.contains("[x] Sound"), "\(output)")
    let allASCII = output.allSatisfy(\.isASCII)
    #expect(allASCII)
  }
  @Test func basicUserOverride() throws {
    let output = RenderOnce.render(
      Toggle("Sound", isOn: .constant(true)).toggleStyle(.checkbox),
      width: 11, options: try SwiftTUIOptions.parse(["--no-color"]),
      environment: ["LANG": "C", "SWIFTTUI_GLYPHS": "basic"], isStdoutTTY: false)
    #expect(output.contains("[x] Sound"), "\(output)")
  }

  @Test("one-shot motion distinguishes deterministic capture from an accessibility preference")
  func motionPolicy() throws {
    func render(
      _ flags: [String] = [], environment: [String: String] = [:], tty: Bool = true
    ) throws -> String {
      RenderOnce.render(
        LaunchPreferencesProbe(), width: 48,
        options: try SwiftTUIOptions.parse(["--no-color"] + flags),
        environment: environment, isStdoutTTY: tty)
    }

    #expect(try render().contains("full reduce=false"))
    #expect(try render(tty: false).contains("none reduce=false"))
    #expect(try render(environment: ["CI": "1"]).contains("none reduce=false"))
    #expect(try render(["--stable-output"]).contains("none reduce=false"))
    let interactive = try render(environment: ["SWIFTTUI_STABLE_OUTPUT": "0"], tty: false)
    #expect(interactive.contains("full reduce=false"))
    #expect(try render(["--reduce-motion"]).contains("reduced reduce=true"))
    #expect(try render(["--accessible"]).contains("reduced reduce=true"))
    #expect(try render(["--stable-output", "--reduce-motion"]).contains("none reduce=true"))
    let overridden = try render(
      ["--motion-preference", "off", "--differentiate-without-color", "on"],
      environment: ["SWIFTTUI_REDUCE_MOTION": "1"])
    #expect(overridden.contains("full reduce=false cues=true"))
  }

  @Test("a reduced-motion terminal frame uses the static ASCII working mark")
  func reducedSpinner() throws {
    let options = try SwiftTUIOptions.parse(["--ascii", "--no-color", "--reduce-motion"])
    let output = RenderOnce.render(
      Spinner(), width: 8, options: options, environment: [:], isStdoutTTY: true)
    #expect(output.contains("*"))
  }

  @Test func browserIgnoresTerminalLocale() throws {
    let browser = try SwiftTUIOptions.parse(["--web"])
    let automatic = browser.runtimeConfiguration(environment: ["LANG": "C"], isStdoutTTY: false)
    let fromEnvironment = try SwiftTUIOptions.parse([]).runtimeConfiguration(
      environment: ["LANG": "C", "SWIFTTUI_WEB": "1"], isStdoutTTY: false)
    #expect(automatic.glyphs == fromEnvironment.glyphs)
    #expect(automatic.glyphs == .unicode)
    #expect(
      browser.runtimeConfiguration(environment: ["SWIFTTUI_ASCII": "1"], isStdoutTTY: false).glyphs
        == .ascii)
    #expect(
      browser.runtimeConfiguration(environment: ["SWIFTTUI_GLYPHS": "basic"], isStdoutTTY: false)
        .glyphs == .basic)
    let forcedASCII = try SwiftTUIOptions.parse(["--web", "--ascii"])
    #expect(
      forcedASCII.runtimeConfiguration(
        environment: ["SWIFTTUI_GLYPHS": "legacy"], isStdoutTTY: false
      ).glyphs == .ascii)
  }

  @Test("only CRLF row boundaries change, including blank and trailing rows")
  func normalizedRows() {
    for raw in ["", "\r\n\r\n", "a\rb\nc\r\n", "雪\r\n\u{1B}[31m🌱\u{1B}[0m\r\n\r\n"] {
      let expected = raw.replacingOccurrences(of: "\r\n", with: "\n")
      #expect(RenderOnce.normalizedRows(raw).utf8.elementsEqual(expected.utf8))
    }
  }

  @Test("width resolution prefers the live viewport and falls back on query failure")
  func terminalWidthPrecedence() {
    #expect(RenderOnce.resolveTerminalWidth(environment: ["COLUMNS": "80"], liveWidth: 132) == 132)
    #expect(RenderOnce.resolveTerminalWidth(environment: ["COLUMNS": "120"], liveWidth: nil) == 120)
    #expect(RenderOnce.resolveTerminalWidth(environment: ["COLUMNS": "120"], liveWidth: 0) == 120)
    for columns in ["", "0", "-1", "invalid"] {
      #expect(
        RenderOnce.resolveTerminalWidth(environment: ["COLUMNS": columns], liveWidth: nil) == 80)
    }
  }

  @Test("RenderOnce.render emits text for a plain view")
  func rendersPlainText() throws {
    let output = RenderOnce.render(
      Text("hello gitviz"),
      width: 40,
      options: try plainOptions(),
      environment: [:],
      isStdoutTTY: false
    )
    #expect(output.contains("hello gitviz"))
    // Non-interactive emission must not contain \r\n.
    #expect(!output.contains("\r\n"))
  }

  @Test("a runtime issue goes to the run log, and not into the output")
  func issuesStayOutOfTheOutput() throws {
    let options = try plainOptions()
    let (output, reports) = try withRunLogCapture {
      RenderOnce.render(
        VStack { ForEach(["same", "same"], id: \.self) { Text($0) } },
        width: 20, options: options, environment: ["SWIFTTUI_COMPANION": "sometimes"],
        isStdoutTTY: false)
    }
    #expect(reports.contains("[identity.duplicateEntity]"), "\(reports)")
    #expect(reports.contains("[configuration.unrecognizedValue]"), "\(reports)")
    #expect(output.split(separator: "\n").allSatisfy { $0.hasPrefix("same") }, "\(output)")
  }

  @Test("RenderOnce.resolveTerminalWidth returns a positive value")
  func resolvedWidthFallback() {
    let width = RenderOnce.resolveTerminalWidth(environment: [:])
    #expect(width > 0)
  }

  @Test("RenderOnce.resolveTerminalWidth honors $COLUMNS")
  func resolvedWidthFromColumns() {
    // ioctl may still succeed against the test runner's controlling
    // terminal, so this test only guarantees that the public resolver
    // returns something positive; $COLUMNS is the second-priority fallback.
    let width = RenderOnce.resolveTerminalWidth(environment: ["COLUMNS": "120"])
    #expect(width > 0)
  }

  @Test("RenderOnce.render disables color when --no-color is set")
  func noColorOptionDisablesEscapeSequences() throws {
    let options = try SwiftTUIOptions.parse(["--no-color"])
    let output = RenderOnce.render(
      Text("plain"),
      width: 20,
      options: options,
      environment: [:],
      isStdoutTTY: true
    )
    #expect(!output.contains("\u{001B}["))
  }

  @Test("RenderOnce.render respects NO_COLOR env var")
  func noColorEnvDisablesEscapeSequences() throws {
    let options = try SwiftTUIOptions.parse([])
    let output = RenderOnce.render(
      Text("plain"),
      width: 20,
      options: options,
      environment: ["NO_COLOR": "1"],
      isStdoutTTY: true
    )
    #expect(!output.contains("\u{001B}["))
  }

  @Test("RenderOnce.render with default options (nil) does not crash")
  func defaultOptionsResolve() {
    let output = RenderOnce.render(
      Text("default"),
      width: 20,
      options: nil,
      environment: [:],
      isStdoutTTY: false
    )
    #expect(output.contains("default"))
  }

  private func plainOptions() throws -> SwiftTUIOptions {
    try SwiftTUIOptions.parse(["--no-color", "--ascii"])
  }
}

private struct LaunchPreferencesProbe: View {
  @Environment(\.motionLevel) private var level
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.accessibilityDifferentiateWithoutColor) private var cues

  var body: some View {
    Text(verbatim: "\(level.rawValue) reduce=\(reduced) cues=\(cues)")
  }
}
