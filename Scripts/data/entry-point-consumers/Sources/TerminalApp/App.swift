// An app on the terminal product alone calls its runner.

import SwiftTUICLI

@main
struct TerminalApp: App {
  var body: some Scene {
    WindowGroup { Text("Ready") }
      .terminalPlacement(.bottom(rows: 6))
  }

  static func main() async {
    await TerminalRunner.run(Self.self)
  }
}
