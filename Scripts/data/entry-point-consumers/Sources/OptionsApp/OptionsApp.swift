// An app with options of its own.

import SwiftTUI

@main
struct OptionsApp: App, SwiftTUICommand {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions
  @Option var widgets: Int = 5

  var body: some Scene {
    WindowGroup { Text("widgets: \(widgets)") }
      .terminalPlacement(.fullScreen)
  }
}
