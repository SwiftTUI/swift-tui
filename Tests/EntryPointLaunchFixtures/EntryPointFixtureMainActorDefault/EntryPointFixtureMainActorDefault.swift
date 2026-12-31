import SwiftTUI

// Regression fixture for `EntryPointLaunchTests`: an app in a module that is
// isolated to the main actor by default.
//
// This target is built with `.defaultIsolation(MainActor.self)` (see
// Package.swift), as an Xcode app template sets it. `App`, `Scene` and `View`
// are nonisolated protocols, so every conformance here is inferred main-actor
// isolated. The source names no isolation, and views use a main-actor model
// directly. The launch test asserts the marker renders.
//
// The app does not conform to `SwiftTUICommand`. That protocol refines
// swift-argument-parser's, which require `SendableMetatype`, so the compiler
// makes such a type nonisolated in this module and its `body` cannot use
// main-actor views. An app here that parses arguments keeps a separate command
// type, whose `run()` launches the app.
@main
struct EntryPointFixtureMainActorDefault: App {
  var body: some Scene {
    WindowGroup {
      CounterView(model: CounterModel())
    }
  }
}

final class CounterModel {
  var count = 0

  func increment() { count += 1 }
}

struct CounterView: View {
  let model: CounterModel
  @State private var taps = 0

  var body: some View {
    VStack {
      Text("DEFAULTISOLATIONOK \(model.count)")
      Button("Add") {
        model.increment()
        taps += 1
      }
    }
    .task { model.increment() }
  }
}
