// Importing the host products beside `SwiftTUI` adds no second `main()` and no
// second `run()`.

import SwiftTUI
import SwiftTUIArguments
import SwiftTUICLI
import SwiftTUIRuntime
import SwiftTUIWASI
import SwiftTUIWebHost
import SwiftTUIWebHostCLI

@main
struct OptionsAppBesideHostProducts: App, SwiftTUICommand {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions
  @Option var widgets: Int = 5

  var body: some Scene {
    WindowGroup { Text("widgets: \(widgets)") }
  }
}
