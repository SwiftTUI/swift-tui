// Must not compile: `SwiftTUIWebHostCLI` declares no entry point.

import SwiftTUIWebHostCLI

@main
struct WebHostAtMain: App {
  var body: some Scene {
    WindowGroup { Text("WebHostAtMain") }
  }
}
