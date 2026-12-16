import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Implicit structural memoization, end to end: a read-free boundary view that
/// is NOT `Equatable` gets its subtree reused by the memo gate when its view
/// value is unchanged — through the per-type comparison plan (field tier /
/// byte tier) rather than an author opt-in. Companion to
/// `EquatableBoundaryReuseTests` (the opt-in tier) and
/// `MemoComparisonPlanTests` (the plan builder).
@MainActor
@Suite
struct ImplicitMemoReuseTests {
  private final class CaptureLog {
    var passes = 0
    var read: (() -> Bool)?
    var write: (() -> Void)?
  }

  private struct CaptureProbe: DynamicProperty, CaptureBindableDynamicProperty {
    let log: CaptureLog
    mutating func bindCapture(_ context: DynamicPropertyCaptureContext) {
      log.passes += 1
    }
    func update(in context: DynamicPropertyContext) -> DynamicPropertyUpdateResult { .unchanged }
  }

  private struct CaptureBoundary: View, @MainActor Equatable {
    var probe: CaptureProbe
    @FocusState var focus: Bool
    @Environment(\.isEnabled) var enabled

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.probe.log === rhs.probe.log }

    var body: some View {
      probe.log.read = { focus }
      probe.log.write = { focus = true }
      return Text(enabled ? "capture enabled" : "capture disabled")
    }
  }

  @Test("a retained dynamic-property boundary adds zero capture passes and keeps its closures")
  func retainedBoundaryDoesNotCaptureAgain() throws {
    struct Root: View {
      let phase: Int
      let log: CaptureLog
      var body: some View {
        VStack {
          CaptureBoundary(probe: CaptureProbe(log: log)).equatable()
          Text("phase \(phase)")
        }
      }
    }
    let log = CaptureLog()
    let renderer = DefaultRenderer()
    let identity = testIdentity("capture-reuse")
    _ = renderer.render(Root(phase: 0, log: log), context: .init(identity: identity))
    let passes = log.passes
    #expect(passes > 0)
    let read = try #require(log.read)
    let write = try #require(log.write)
    let retained = renderer.render(
      Root(phase: 1, log: log),
      context: .init(identity: identity, invalidatedIdentities: [identity]))
    #expect(retained.diagnostics.work.resolvedNodesReused > 0)
    #expect(log.passes == passes)
    #expect(retained.rasterSurface.lines.joined().contains("phase 1"))
    #expect(!read())
    write()
    #expect(read())
  }

  private struct Decorate: ViewModifier {
    let phase: Int

    func body(content: Content) -> some View {
      HStack(spacing: 0) {
        content
        Text(" phase \(phase)")
      }
    }
  }

  @Test(
    "a composed modifier reuses its content only while the hosted value is unchanged",
    arguments: [true, false])
  func composedModifierReusesUnchangedContent(invalidateRoot: Bool) {
    struct Hosted: View {
      let title: String
      static var passes = 0

      var body: some View {
        Hosted.passes += 1
        return Text(title)
      }
    }
    let renderer = DefaultRenderer()
    let id = testIdentity("decorated")
    func frame(_ title: String, _ phase: Int) -> RenderResult {
      renderer.render(
        Hosted(title: title).modifier(Decorate(phase: phase)),
        context: .init(identity: id, invalidatedIdentities: invalidateRoot ? [id] : []))
    }
    _ = frame("first", 0)
    let initial = Hosted.passes
    #expect(initial > 0)
    let second = frame("first", 1)
    #expect(second.rasterSurface.lines.joined().contains("first phase 1"))
    #expect(Hosted.passes == initial)
    #expect(second.diagnostics.work.resolvedNodesReused > 0)
    let third = frame("second", 2)
    #expect(third.rasterSurface.lines.joined().contains("second phase 2"))
    #expect(Hosted.passes > initial)
  }

  @Test("a modifier cannot hide a forwarded dynamic-property update behind value equality")
  func composedModifierRunsForwardedUpdates() {
    struct Readout: DynamicProperty {
      let log: CaptureLog
      var value = 0

      mutating func update(in context: DynamicPropertyContext) -> DynamicPropertyUpdateResult {
        value = log.passes
        return .changed
      }
    }
    struct Hosted: View, @MainActor Equatable {
      var input: Readout
      static func == (lhs: Self, rhs: Self) -> Bool { lhs.input.log === rhs.input.log }
      var body: some View { Text("value \(input.value)") }
    }
    let log = CaptureLog()
    let renderer = DefaultRenderer()
    let id = testIdentity("decorated")
    let hosted = Hosted(input: Readout(log: log))
    _ = renderer.render(hosted.modifier(Decorate(phase: 0)), context: .init(identity: id))
    log.passes = 7
    let next = renderer.render(
      hosted.modifier(Decorate(phase: 1)),
      context: .init(identity: id, invalidatedIdentities: [id]))
    #expect(next.rasterSurface.lines.joined().contains("value 7 phase 1"))
  }

  @Test("a carrier compares the author's structural position and the concrete base")
  func composedModifierChecksAuthoringScope() {
    typealias Content = ViewModifierContent<Decorate>
    func scope(_ row: Int) -> CapturedSubviewScope {
      CapturedSubviewScope(
        from: StateOwnerScope(
          viewIdentity: testIdentity("Author"),
          structuralIdentity: testIdentity("Author", "Row\(row)"),
          focusedValues: .init()))
    }
    let first = Content(base: Text("same"), authoringScope: scope(1))
    let same = Content(base: Text("same"), authoringScope: scope(1))
    let moved = Content(base: Text("same"), authoringScope: scope(2))
    let replaced = Content(base: EmptyView(), authoringScope: scope(1))
    let opaque = Content(
      base: ClosureChrome(title: "same", onSelect: {}), authoringScope: scope(1))
    #expect(MemoComparisonPlanCache.hasPlan(for: Content.self))
    #expect(MemoValueComparator.compareForReuse(first, same) == .equal)
    #expect(MemoValueComparator.diagnosticReflectiveCompare(first, same) == .equal)
    #expect(MemoValueComparator.compareForReuse(first, moved) == .changed)
    #expect(MemoValueComparator.diagnosticReflectiveCompare(first, moved) == .changed)
    #expect(MemoValueComparator.compareForReuse(first, replaced) == .changed)
    #expect(MemoValueComparator.compareForReuse(opaque, opaque) == nil)
  }

  @Test("a forced render refreshes a reference held inside the modifier's base")
  func composedModifierRejectsReferenceOnlyWitness() {
    struct Storage { let log: CaptureLog }
    struct Hosted: View {
      let storage: Storage
      var body: some View { Text("value \(storage.log.passes)") }
    }
    let log = CaptureLog()
    let renderer = DefaultRenderer()
    let context = ResolveContext(identity: testIdentity("decorated"))
    let hosted = Hosted(storage: Storage(log: log))
    _ = renderer.render(hosted.modifier(Decorate(phase: 0)), context: context)
    log.passes = 7
    let refreshed = renderer.render(hosted.modifier(Decorate(phase: 1)), context: context)
    #expect(refreshed.rasterSurface.lines.joined().contains("value 7 phase 1"))
  }

  @Test("an environment change still reaches a reader beneath unchanged modifier content")
  func composedModifierRespectsDescendantReads() {
    struct Reader: View {
      @Environment(\.isEnabled) var enabled
      var body: some View { Text(enabled ? "enabled" : "disabled") }
    }
    struct Hosted: View {
      var body: some View { VStack { Reader() } }
    }
    let first = Hosted().modifier(Decorate(phase: 0)).disabled(false)
    let second = Hosted().modifier(Decorate(phase: 1)).disabled(true)
    let frame = renderTwoFrames(first: first, second: second)
    #expect(frame.rasterSurface.lines.joined().contains("disabled phase 1"))
  }

  /// Field-tier boundary: a `String` field keeps the type non-POD, and it
  /// deliberately does NOT conform to `Equatable`.
  private struct FieldChrome: View {
    let title: String
    let width: Int

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        Text("Chrome:\(title):\(width)")
        Text("Static")
      }
    }
  }

  /// Byte-tier boundary: packed POD stored properties, not `Equatable`.
  private struct PodChrome: View {
    let count: Int
    let scale: Double

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        Text("Pod:\(count):\(scale)")
        Text("Static")
      }
    }
  }

  /// Unplannable boundary: the stored closure keeps the type off every tier.
  private struct ClosureChrome: View {
    let title: String
    let onSelect: () -> Void

    var body: some View {
      Text("Closure:\(title)")
    }
  }

  private func renderTwoFrames<Root: View>(
    first: Root,
    second: Root
  ) -> RenderResult {
    let renderer = DefaultRenderer(layoutEngine: .init(cache: MeasurementCache()))
    let rootIdentity = testIdentity("Root")
    _ = renderer.render(first, context: .init(identity: rootIdentity))
    return renderer.render(
      second,
      context: .init(identity: rootIdentity, invalidatedIdentities: [rootIdentity])
    )
  }

  @Test("a non-Equatable field-tier boundary reuses its unchanged subtree")
  func fieldTierBoundaryReuses() {
    struct Root: View {
      let dynamic: String
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          FieldChrome(title: "fixed", width: 4)
          Text(dynamic)
        }
      }
    }

    let frame = renderTwoFrames(
      first: Root(dynamic: "v1"),
      second: Root(dynamic: "v2")
    )
    let rendered = frame.rasterSurface.lines.joined(separator: "\n")
    #expect(rendered.contains("Chrome:fixed:4"))
    #expect(rendered.contains("v2"))
    #expect(!rendered.contains("v1"))
    // The whole chrome subtree (its node, the VStack, both Texts) is served
    // by the memo gate without any Equatable conformance.
    #expect(frame.diagnostics.work.resolvedNodesReused > 1)
  }

  @Test("a byte-tier boundary reuses its unchanged subtree")
  func byteTierBoundaryReuses() {
    struct Root: View {
      let dynamic: String
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          PodChrome(count: 3, scale: 1.5)
          Text(dynamic)
        }
      }
    }

    let frame = renderTwoFrames(
      first: Root(dynamic: "v1"),
      second: Root(dynamic: "v2")
    )
    let rendered = frame.rasterSurface.lines.joined(separator: "\n")
    #expect(rendered.contains("Pod:3:1.5"))
    #expect(rendered.contains("v2"))
    #expect(frame.diagnostics.work.resolvedNodesReused > 1)
  }

  @Test("a changed boundary value recomputes and renders fresh content")
  func changedBoundaryRecomputes() {
    struct Root: View {
      let title: String
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          FieldChrome(title: title, width: 4)
          Text("tail")
        }
      }
    }

    let frame = renderTwoFrames(
      first: Root(title: "before"),
      second: Root(title: "after")
    )
    let rendered = frame.rasterSurface.lines.joined(separator: "\n")
    // Soundness end to end: no stale chrome may survive the value change.
    #expect(rendered.contains("Chrome:after:4"))
    #expect(!rendered.contains("Chrome:before:4"))
  }

  @Test("a class-box boundary refreshes mutated contents on a forced re-render")
  func classBoxBoundaryRefreshesOnForcedRerender() {
    final class ContentBox {
      var value = "before"
    }
    struct BoxedChrome: View {
      let box: ContentBox
      var body: some View {
        Text("Boxed:\(box.value)")
      }
    }
    struct Root: View {
      let box: ContentBox
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          BoxedChrome(box: box)
          Text("tail")
        }
      }
    }

    let renderer = DefaultRenderer(layoutEngine: .init(cache: MeasurementCache()))
    let rootIdentity = testIdentity("Root")
    let box = ContentBox()
    _ = renderer.render(Root(box: box), context: .init(identity: rootIdentity))
    box.value = "after"
    // A forced re-render (empty, uncertified invalidation set) exists to
    // refresh exactly this out-of-band channel: the reference-identity plan
    // must not serve the stale committed subtree.
    let second = renderer.render(Root(box: box), context: .init(identity: rootIdentity))
    let rendered = second.rasterSurface.lines.joined(separator: "\n")
    #expect(rendered.contains("Boxed:after"))
    #expect(!rendered.contains("Boxed:before"))
  }

  @Test("an unplannable closure-bearing boundary still renders correctly")
  func closureBoundaryStillRecomputes() {
    struct Root: View {
      let dynamic: String
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          ClosureChrome(title: "fixed", onSelect: {})
          Text(dynamic)
        }
      }
    }

    let frame = renderTwoFrames(
      first: Root(dynamic: "v1"),
      second: Root(dynamic: "v2")
    )
    let rendered = frame.rasterSurface.lines.joined(separator: "\n")
    #expect(rendered.contains("Closure:fixed"))
    #expect(rendered.contains("v2"))
    #expect(!rendered.contains("v1"))
  }
}
