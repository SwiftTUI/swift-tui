// An app on the combined terminal and web product alone installs the web host and
// calls the launcher.

import SwiftTUIWebHostCLI

@main
struct WebHostApp: App {
  var body: some Scene {
    WindowGroup { Text("WebHostApp") }
  }

  static func main() async throws {
    SwiftTUILauncher.installWebHost()
    try await SwiftTUILauncher.run(Self.self)
  }
}
