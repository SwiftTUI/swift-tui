// Compiles, because swift-argument-parser supplies a `main()`, and must not
// launch: `SwiftTUICLI` supplies no `run()`.

import SwiftTUIArguments
import SwiftTUICLI

@main
struct TerminalOptionsWithoutRun: App, SwiftTUICommand {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions
  @Option var widgets: Int = 5

  var body: some Scene {
    WindowGroup { Text("widgets: \(widgets)") }
  }
}
