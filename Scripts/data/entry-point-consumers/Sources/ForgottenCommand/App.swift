// Compiles, and must not launch: the app declares options and does not conform to
// `SwiftTUICommand`, so nothing parses them.

import SwiftTUI

@main
struct ForgottenCommand: App {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions
  @Option var widgets: Int = 5

  var body: some Scene {
    WindowGroup { Text("widgets: \(widgets)") }
  }
}
