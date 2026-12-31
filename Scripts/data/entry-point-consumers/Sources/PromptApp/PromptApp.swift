import SwiftTUI

@main
struct PromptApp: App {
  var body: some Scene {
    WindowGroup(id: "prompt") { CounterPrompt() }
      .terminalPlacement(.inline(rows: 3))
      .exitOnKey(.escape)
  }
}

struct CounterPrompt: View {
  @State private var count = 0

  var body: some View {
    Button("Count \(count)") { count += 1 }
  }
}
