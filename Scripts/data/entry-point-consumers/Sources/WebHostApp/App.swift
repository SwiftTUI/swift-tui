// An app on the combined terminal and web product alone calls its runner.

import SwiftTUIWebHostCLI

@main
struct WebHostApp: App {
  var body: some Scene {
    WindowGroup { Text("WebHostApp") }
  }

  static func main() async throws {
    try await WebHostCLIRunner.run(Self.self)
  }
}
