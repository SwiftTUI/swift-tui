// The file that holds `@main` does not import `SwiftTUI`, but another file of
// the module does. `MemberImportVisibility` decides whether that is enough.

import SwiftTUIRuntime

@main
struct ImportInAnotherFile: App {
  var body: some Scene {
    WindowGroup { Caption() }
  }
}
