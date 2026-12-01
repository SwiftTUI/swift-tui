import Testing

@testable import SwiftTUICore
@testable import SwiftTUIViews

@MainActor
@Suite(.serialized)
struct AnimatableArraySiteTests {
  enum Site: CaseIterable { case view, modifier, shape }

  @Test(
    "retargeting to a different array length presents the whole target", arguments: Site.allCases)
  func retarget(_ site: Site) throws {
    let animation = Animation.linear(duration: .milliseconds(300))
    let probe = try AnimatableValueProbe(named: "array-site-\(site)") { level, log in
      let elements: [Double] = level == 2 ? [2, 3] : level == 3 ? [] : [level]
      let data = ArraySiteData(AnimatableArray(elements), level)
      switch site {
      case .view: ArraySiteView(data: data, log: log)
      case .modifier: Text("array").modifier(ArraySiteModifier(data: data, log: log))
      case .shape: ArraySiteShape(data: data, log: log).fill(.primary)
      }
    }
    defer { probe.shutdown() }
    try probe.run { _ in
      try probe.set(1, animation: animation)
      let sample = try #require(try probe.step()?.values.last)
      #expect(sample > 10 && sample < 11)
      for (target, expected) in [(2.0, 22.0), (3, 3), (0, 10)] {
        let changed = try probe.set(target, animation: animation)
        let frames = [changed] + (try probe.runToEnd())
        let samples = frames.flatMap(\.values)
        #expect(!samples.isEmpty)
        #expect(samples.allSatisfy { $0 == expected }, "\(site) samples: \(samples)")
      }
      #expect(probe.log.completions == 4)
    }
  }
}

private typealias ArraySiteData = AnimatablePair<AnimatableArray<Double>, Double>

private func sample(_ data: ArraySiteData) -> Double {
  Double(data.first.elements.count * 10) + data.second
}

private struct ArraySiteView: View, Animatable {
  var data: ArraySiteData
  let log: AnimatableValueLog
  nonisolated var animatableData: ArraySiteData {
    get { data }
    set { data = newValue }
  }
  var body: some View {
    let _ = log.values.append(sample(data))
    Text("array")
  }
}

private struct ArraySiteModifier: ViewModifier, Animatable {
  var data: ArraySiteData
  let log: AnimatableValueLog
  nonisolated var animatableData: ArraySiteData {
    get { data }
    set { data = newValue }
  }
  func body(content: Content) -> some View {
    let _ = log.values.append(sample(data))
    content
  }
}

private struct ArraySiteShape: Shape, Animatable {
  var data: ArraySiteData
  let log: AnimatableValueLog
  nonisolated var animatableData: ArraySiteData {
    get { data }
    set { data = newValue }
  }
  func path(in rect: Rect) -> Path {
    log.values.append(sample(data))
    return Path(
      Rect(
        origin: rect.origin,
        size: .init(width: rect.size.width * sample(data) / 30, height: rect.size.height)))
  }
}
