// Must not compile: an app without arguments has no synchronous `main()`.

import SwiftTUI

struct SynchronousCall: App {
  var body: some Scene {
    WindowGroup { Text("SynchronousCall") }
  }
}

SynchronousCall.main()
