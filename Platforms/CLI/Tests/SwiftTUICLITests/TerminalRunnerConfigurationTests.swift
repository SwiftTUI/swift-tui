import SwiftTUIRuntime
import Testing

@testable import SwiftTUITerminalCLI

@Suite(.serialized)
struct TerminalRunnerConfigurationTests {
  @Test("The local keyboard inspector hides every source of text")
  func inspectKeyboard() throws {
    var parser = KeyParser(keyboardProtocol: .kitty)
    let bytes = Array("\u{1B}[120:88:122;202:2;115:101:99:114:101:116u\u{1B}[1;13D".utf8)
    let events = parser.feed(bytes)
    try #require(events.count == 2)
    #expect(events[0].committedText == "secret")
    #expect(
      TerminalKeyboardInspector.summary(events[0])
        == "Kitty | Shift+Command/Super+Character | Repeat | Caps Lock | Num Lock")
    #expect(TerminalKeyboardInspector.summary(events[1]) == "Kitty | Ctrl+Command/Super+Left")
    #expect(parser.feed(Array("\u{1B}[200~password\u{1B}[201~".utf8)).isEmpty)
  }

  @Test("The inspector yields to the same exit chord on a different keyboard layout")
  func inspectorExits() throws {
    var parser = KeyParser(keyboardProtocol: .kitty)
    let keys = parser.feed(Array("\u{1B}[1089::99;5u\u{1B}[1089::99;13u\u{1B}[67;69u".utf8))
    try #require(keys.count == 3)
    #expect(TerminalKeyboardInspector.exitKeys.contains(keys[0]))
    #expect(!TerminalKeyboardInspector.exitKeys.contains(keys[1]))
    #expect(TerminalKeyboardInspector.exitKeys.contains(keys[2]))
  }

  @Test("Keyboard inspection disables remote output, diagnostic bundles and the reader")
  func localOnly() {
    var config = RuntimeConfiguration(web: .init(), debug: true)
    config.companion = .on
    config.terminalReader = true
    config.inspectKeyboard = true
    #expect(!TerminalRunner.shouldStartCompanion(configuration: config, isInteractive: true))
    let local = TerminalKeyboardInspector.localConfiguration(config)
    #expect(local.web == nil && local.companion == .off)
    #expect(!local.terminalReader && !local.debug)
  }

  @Test("TerminalRunner.run(_:configuration:) overload exists and accepts RuntimeConfiguration")
  func acceptsConfiguration() async {
    // Reference the overload via its metatype. Compile-time anchor only;
    // never executed.
    if false {
      let app = NeverApp()
      try? await TerminalRunner.run(app, configuration: .default)
      try? await TerminalRunner.run(NeverApp.self, configuration: .default)
    }
    _ = RuntimeConfiguration.default
  }

  @Test("TerminalRunner rejects web mode when WebHost is not linked")
  func rejectsWebModeWhenWebHostNotLinked() async {
    do {
      try await TerminalRunner.run(NeverApp(), configuration: .init(web: .init()))
      Issue.record("Expected TerminalRunner to reject web mode.")
    } catch let error as TerminalRunnerError {
      let expected =
        "--web requires the web host, but this executable did not install it. "
        + "Link the SwiftTUI" + "WebHostCLI product and call "
        + "SwiftTUILauncher.installWebHost() before SwiftTUILauncher.run(...), or remove --web."
      #expect(error == .webHostNotLinked)
      #expect(error.description == expected)
    } catch {
      Issue.record("Expected TerminalRunnerError.webHostNotLinked, got \(error).")
    }
  }
}

@MainActor
private struct NeverApp: App {
  var body: some Scene {
    // Tests never construct or run this app; the references inside `if false`
    // exist purely to make the overload's signature a compile-time anchor.
    WindowGroup { EmptyView() }
  }
}
