// Must not compile: `SwiftTUICLI` declares no entry point.

import SwiftTUICLI

@main
struct TerminalAtMain: App {
  var body: some Scene {
    WindowGroup { Text("TerminalAtMain") }
  }
}
