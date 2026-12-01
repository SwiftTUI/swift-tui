import SwiftTUI
@_spi(Testing) import SwiftTUITestSupport
import Testing

@MainActor
@Suite(.serialized)
struct AccessibilityRepresentationAnimationReuseTests {
  @Test("an unchanged representation and sibling controls are served while the meter animates")
  func meterAnimationBodyCounts() throws {
    let counts = MeterBodyCounts()
    let host = try RunLoopTestHarness(size: .init(width: 40, height: 6)) {
      MeterScreen(counts: counts)
    }
    defer { host.shutdown() }
    try host.press(KeyPress(.space))
    // The first wake leaves the write transaction. Subsequent samples share
    // transaction intent, so only the animated site needs a new body.
    #expect(try host.advanceToNextWake())
    let firstSample = (counts.meter, counts.representation, counts.sibling)
    for _ in 0..<64 {
      if try !host.advanceToNextWake() { break }
    }
    #expect(host.nextWake == nil)
    #expect(counts.meter - firstSample.0 > 10, "meter bodies: \(counts.meter)")
    if animatableProbeEvaluatesSelectively {
      #expect(
        counts.representation == firstSample.1, "representation bodies: \(counts.representation)")
      #expect(counts.sibling == firstSample.2, "sibling bodies: \(counts.sibling)")
    }
    #expect(host.lines.contains { $0.contains("############") })
  }
}

@MainActor
private final class MeterBodyCounts {
  var meter = 0
  var representation = 0
  var sibling = 0
}

private struct MeterScreen: View {
  @State private var grown = false
  let counts: MeterBodyCounts

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("animate").focusable().onKeyPress(.space) { _ in
        withAnimation(.linear(duration: .milliseconds(500))) { grown.toggle() }
        return .handled
      }
      MeterTrack(level: grown ? 12 : 1, counts: counts)
    }
  }
}

private struct MeterTrack: View, Animatable {
  var level: Double
  let counts: MeterBodyCounts
  nonisolated var animatableData: Double {
    get { level }
    set { level = newValue }
  }
  var body: some View {
    let _ = counts.meter += 1
    VStack(alignment: .leading, spacing: 0) {
      Text(String(repeating: "#", count: Int(level.rounded())))
        .accessibilityRepresentation {
          MeterRepresentation(counts: counts)
        }
      MeterSibling(counts: counts)
    }
  }
}

// Ordinary authored representation with no custom equality witness.
private struct MeterRepresentation: View {
  let counts: MeterBodyCounts

  var body: some View {
    let _ = counts.representation += 1
    MeterControls()
  }
}

private struct MeterSibling: View, Equatable {
  let counts: MeterBodyCounts

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.counts === rhs.counts
  }

  var body: some View {
    let _ = counts.sibling += 1
    MeterControls()
  }
}

private struct MeterControls: View {
  // A chart review tracks its current selection as an optional identifier.
  @State private var selection: String?

  var body: some View {
    VStack {
      Stepper(selection ?? "Steps", value: .constant(2), in: 0...10)
      TextField("Search", text: .constant("")).onSubmit { selection = "Found" }
    }
  }
}
