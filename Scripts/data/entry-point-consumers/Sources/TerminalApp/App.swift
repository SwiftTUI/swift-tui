// An app on the terminal product alone calls its runner.

import SwiftTUICLI

@main
struct TerminalApp: App {
  var body: some Scene {
    WindowGroup { Text("TerminalApp") }
  }

  static func main() async throws {
    try await TerminalRunner.run(Self.self)
  }
}
