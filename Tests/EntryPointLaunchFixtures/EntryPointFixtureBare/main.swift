import SwiftTUI

// Regression fixture for `EntryPointLaunchTests`: the trap form.
//
// A bare top-level `MyApp.main()` (no `@main`) on an app that conforms to
// `SwiftTUICommand` resolves to the synchronous `main() -> Never` diagnostic
// beside the async `main()`, instead of swift-argument-parser's synchronous
// `ParsableCommand.main()`. The launch test asserts the SwiftTUI diagnostic is
// printed and the process exits non-zero — in DEBUG and release alike. An app
// that conforms to `App` alone has no synchronous `main()`, so the compiler
// rejects the same call.
struct EntryPointFixtureBare: App, SwiftTUICommand {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions

  var body: some Scene {
    WindowGroup {
      Text("ENTRYPOINTOK")
    }
  }
}

EntryPointFixtureBare.main()
