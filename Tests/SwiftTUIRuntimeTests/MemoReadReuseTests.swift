import Observation
import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite(.serialized)
struct MemoReadReuseTests {
  @Test("an idle editor's changed decorations invalidate its ancestor's memo certificate")
  func editorProjectionChanges() throws {
    let id = testIdentity("SearchField")
    let probe = ReadProbe()
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("EditorCertificates"), size: .init(width: 25, height: 7)
    ) {
      EditorRoot(probe: probe, id: id)
    }
    defer { harness.shutdown() }
    func hasSpellingMark() throws -> Bool {
      let raster = try #require(harness.runLoop.previousPresentedRasterSurface)
      return raster.styleRuns.contains { $0.style.underlineStyle?.pattern == .curly }
    }

    _ = try harness.renderAfterExternalMutation()
    let before = probe.evaluations
    let controller = try #require(
      harness.runLoop.liveKeyHandlerRegistry.textEditor(identity: id) as? TextInputController)
    let session = controller.session
    let version = try #require(session.memoReadVersion)
    let owned = withOwnedDormantStateSlot { AnyStateSlot(session) }
    let optional = withTransientDormantStateSlot { AnyStateSlot(Optional(session)) }
    #expect(owned.memoReadVersion == nil)
    #expect(optional.memoReadVersion == nil)
    _ = try harness.renderAfterExternalMutation()
    if !stackLeanResolveProfile { #expect(probe.evaluations == before) }
    #expect(session.memoReadVersion === version)
    #expect(try !hasSpellingMark())

    // Change only the session's visual projection. No binding or slot was replaced.
    session.spellingRanges = [0..<3]
    #expect(session.memoReadVersion !== version)
    _ = try harness.renderAfterExternalMutation()
    #expect(probe.evaluations > before)
    #expect(try hasSpellingMark())

    // An unchanged version check still needs to record the text slot read.
    let text = try #require(probe.text)
    text.wrappedValue = "updated"
    let changed = try harness.render()
    #expect(changed.contains("after"))
    #expect(changed.contains("updated"))
    #expect(try !hasSpellingMark())
    _ = try harness.focus(id)
    #expect(session.memoReadVersion == nil)
  }

  @Test("arbitrary transient references cannot certify state reads")
  func transientReferenceCertificates() {
    final class Model { var value = 0 }
    let model = Model()
    let transient = withTransientDormantStateSlot { AnyStateSlot(model) }
    #expect(transient.memoReadVersion == nil)
    model.value += 1
    #expect(transient.memoReadVersion == nil)
  }

  @Test("unchanged state reads reuse and changed state agrees with fresh evaluation")
  func stateReads() {
    let retained = DefaultRenderer()
    let fresh = DefaultRenderer()
    let probe = ReadProbe()
    let oracle = ReadProbe()
    let root = testIdentity("StateCertificates")
    for tick in 0..<8 {
      if tick == 4 {
        probe.binding?.wrappedValue = 9
        oracle.binding?.wrappedValue = 9
      }
      let context = ResolveContext(identity: root, invalidatedIdentities: tick == 0 ? [] : [root])
      let result = retained.render(
        StateRoot(probe: probe, tick: tick, forceFresh: false), context: context)
      let expected = fresh.render(
        StateRoot(probe: oracle, tick: tick, forceFresh: true), context: context)
      #expect(result.rasterSurface == expected.rasterSurface)
    }
    #expect(probe.evaluations == 2)
    #expect(oracle.evaluations == 8)
  }

  @Test(
    "observable certificates remain live across memo serves and renew after a change",
    arguments: [true, false])
  func observationReads(usesBridge: Bool) {
    let renderer = DefaultRenderer()
    let probe = ReadProbe()
    let model = ReadModel()
    let bridge = ObservationBridge()
    let root = testIdentity("ObservationCertificates")
    for tick in 0..<8 {
      if tick == 4 { model.value = 9 }
      var context = ResolveContext(identity: root, invalidatedIdentities: tick == 0 ? [] : [root])
      context.observationBridge = usesBridge ? bridge : nil
      let frame = renderer.render(
        ObservationRoot(probe: probe, tick: tick).environment(model),
        context: context)
      #expect(frame.rasterSurface.lines.joined().contains("observed \(tick < 4 ? 7 : 9)"))
    }
    #expect(probe.evaluations == (usesBridge ? 2 : 8))
  }
}

@MainActor
private final class ReadProbe {
  var evaluations = 0
  var binding: Binding<Int>?
  var text: Binding<String>?
}

@MainActor @Observable
private final class ReadModel { var value = 7 }

@MainActor
private struct StateRoot: View {
  let probe: ReadProbe
  let tick: Int
  let forceFresh: Bool
  var body: some View {
    VStack {
      StateBoundary(probe: probe, nonce: forceFresh ? tick : 0)
      Text("tick \(tick)")
    }
  }
}

@MainActor
private struct StateBoundary: View, Equatable {
  let probe: ReadProbe
  let nonce: Int
  @State private var value = 7
  nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.nonce == rhs.nonce }
  var body: some View {
    probe.evaluations += 1
    probe.binding = $value
    return Text("state \(value)")
  }
}

@MainActor
private struct ObservationRoot: View {
  let probe: ReadProbe
  let tick: Int
  var body: some View {
    VStack {
      ObservationBoundary(probe: probe)
      Text("tick \(tick)")
    }
  }
}

@MainActor
private struct ObservationBoundary: View, Equatable {
  let probe: ReadProbe
  @Environment(ReadModel.self) private var model
  nonisolated static func == (lhs: Self, rhs: Self) -> Bool { true }
  var body: some View {
    probe.evaluations += 1
    return Text("observed \(model.value)")
  }
}

@MainActor
private struct EditorRoot: View {
  let probe: ReadProbe
  let id: Identity
  @State private var text = "teh"
  var body: some View {
    probe.text = $text
    return VStack {
      Text("focus").focusable()
      EditorBoundary(probe: probe, id: id, text: $text)
      EditorStatus(text: $text)
    }
  }
}

// A second reader steers invalidation directly to readers. Without one,
// the graph may fall back to reevaluating the whole owner subtree.
@MainActor
private struct EditorStatus: View {
  let text: Binding<String>
  var body: some View { Text(text.wrappedValue == "teh" ? "before" : "after") }
}

@MainActor
private struct EditorBoundary: View, Equatable {
  let probe: ReadProbe
  let id: Identity
  let text: Binding<String>
  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.probe === rhs.probe && lhs.id == rhs.id
  }
  var body: some View {
    probe.evaluations += 1
    return TextField("Search", text: text).id(id)
  }
}
