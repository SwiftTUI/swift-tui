// An app declared in a library that knows no host.

public import SwiftTUIRuntime

public struct SharedApp: App {
  public init() {}

  public var body: some Scene {
    WindowGroup { Text("SharedApp") }
  }
}
