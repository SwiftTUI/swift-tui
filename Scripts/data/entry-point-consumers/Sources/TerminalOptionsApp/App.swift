// An app with options on the terminal product alone calls its runner from `run()`.

import SwiftTUIArguments
import SwiftTUICLI

@main
struct TerminalOptionsApp: App, SwiftTUICommand {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions
  @Option var widgets: Int = 5

  var body: some Scene {
    WindowGroup { Text("widgets: \(widgets)") }
      .exitOnKey(.escape)
      .terminalPlacement(.inline(rows: 3))
  }

  func run() async throws {
    try await TerminalRunner.run(self, configuration: runtimeConfiguration())
  }
}
