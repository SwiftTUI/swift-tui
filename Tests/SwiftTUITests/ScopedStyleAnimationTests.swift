import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite
struct ScopedStyleAnimationTests {
  private struct RuntimeTintRows: View {
    @State private var changed = false
    @State private var visible = true
    var body: some View {
      VStack {
        Button("change") { changed.toggle() }
        Button("remove") { visible = false }
        if visible { TintRows(changed: changed, indexed: true) }
      }
    }
  }

  @Test("STUI-513: input animates realized tint and removal releases its curves")
  func runtimeTintRemoval() throws {
    let harness = try AnimatorRuntimeHarness { RuntimeTintRows() }
    defer { harness.shutdown() }
    let controller = harness.runLoop.renderer.internalAnimationController
    try withAnimationSinks(controller) { _ = try harness.clickText("change") }
    #expect(
      controller.debugStateSnapshot().activeAnimationKeys.contains {
        $0.scope == .treeSlot(.tintShapeStyle)
      })
    try withAnimationSinks(controller) { _ = try harness.clickText("remove") }
    #expect(controller.activeAnimationCount == 0)
    #expect(!controller.requiresContinuedAnimationFrames)
  }

  private struct TintRows: View {
    var changed: Bool
    var indexed: Bool
    var body: some View {
      Group {
        if indexed {
          List(0..<10, id: \.self) { Text("row \($0)").foregroundStyle(.tint) }
        } else {
          List { ForEach(0..<10, id: \.self) { Text("row \($0)").foregroundStyle(.tint) } }
        }
      }
      .animation(.linear(duration: .seconds(1))) { $0.tint(changed ? Color.blue : .red) }
    }
  }

  @Test(
    "STUI-513: scoped tint interpolates in the rows of a data List and of a builder List",
    arguments: [false, true])
  func realizedTintRows(indexed: Bool) {
    let renderer = DefaultRenderer()
    let controller = renderer.internalAnimationController
    let root = testIdentity("realized-tint")
    let start = MonotonicInstant(offset: .seconds(100))
    let proposal = ProposedSize(width: 20, height: 6)
    withAnimationSinks(controller) {
      _ = renderer.render(
        TintRows(changed: false, indexed: indexed),
        context: .init(identity: root), proposal: proposal, frameInstant: start)
      _ = renderer.render(
        TintRows(changed: true, indexed: indexed),
        context: .init(identity: root), proposal: proposal, frameInstant: start)
      let halfway = renderer.render(
        TintRows(changed: true, indexed: indexed),
        context: .init(identity: root), proposal: proposal,
        frameInstant: start.advanced(by: .milliseconds(500)))
      let colors = halfway.rasterSurface.cells.flatMap { $0 }.compactMap {
        $0.style?.foregroundColor
      }
      let expected = Color.red.interpolated(to: .blue, progress: 0.5, method: .perceptual)
      #expect(
        colors.contains {
          abs($0.red - expected.red) < 0.001 && abs($0.green - expected.green) < 0.001
            && abs($0.blue - expected.blue) < 0.001
        }, "\(Set(colors))")
      _ = renderer.render(
        TintRows(changed: true, indexed: indexed),
        context: .init(identity: root), proposal: proposal,
        frameInstant: start.advanced(by: .seconds(2)))
      #expect(controller.activeAnimationCount == 0)
    }
  }

  private struct RuntimeStyle: View {
    @State private var changed = false
    var body: some View {
      VStack {
        Button("change") { changed.toggle() }
        Rectangle().frame(width: 4, height: 1).offset(x: changed ? 4 : 0, y: 0)
          .animation(.linear(duration: .milliseconds(200))) { view in
            view.foregroundStyle(changed ? Color.blue : .red)
          }
      }
    }
  }

  @MainActor
  private final class CompletionProbe {
    var count = 0
  }

  private struct RuntimeBaseOverride: View {
    var probe: CompletionProbe
    var animated: Bool
    @State private var changed = false

    var body: some View {
      VStack {
        Button("change") {
          if animated {
            withAnimation(.linear(duration: .milliseconds(100))) {
              changed.toggle()
            } completion: {
              probe.count += 1
            }
          } else {
            changed.toggle()
          }
        }
        Rectangle().foregroundStyle(changed ? Color.green : .yellow)
          .frame(width: 4, height: 1)
          .animation(.linear(duration: .seconds(30))) { view in
            view.foregroundStyle(changed ? Color.blue : .red)
          }
      }
    }
  }

  @Test("an overridden scoped style quiesces immediately after runtime input")
  func overriddenScopeQuiesces() throws {
    let harness = try AnimatorRuntimeHarness {
      RuntimeBaseOverride(probe: CompletionProbe(), animated: false)
    }
    defer { harness.shutdown() }
    let controller = harness.runLoop.renderer.internalAnimationController
    try withAnimationSinks(controller) { _ = try harness.clickText("change") }
    #expect(controller.activeAnimationCount == 0)
    #expect(!controller.requiresContinuedAnimationFrames)
  }

  @Test("an overridden scope does not extend the outer animation completion")
  func overriddenScopeCompletionFollowsOuter() async throws {
    let probe = CompletionProbe()
    let harness = try AnimatorRuntimeHarness {
      RuntimeBaseOverride(probe: probe, animated: true)
    }
    defer { harness.shutdown() }
    let controller = harness.runLoop.renderer.internalAnimationController
    try withAnimationSinks(controller) { _ = try harness.clickText("change") }
    let boxes = controller.debugStateSnapshot().activeAnimationBoxesByKey.values
    #expect(!boxes.isEmpty)
    #expect(boxes.allSatisfy { $0.unwrap(as: Animation.self)?.totalDuration == .milliseconds(100) })
    try await harness.wait { probe.count == 1 }
    #expect(controller.activeAnimationCount == 0)
    #expect(!controller.requiresContinuedAnimationFrames)
  }

  private func expectPaintingStyleOwners(_ controller: AnimationController) throws {
    let state = controller.debugStateSnapshot()
    let tree = try #require(state.previousTreeRoot)
    for key in state.activeAnimationKeys
    where key.scope == .treeSlot(.foregroundShapeStyle) || key.scope == .treeSlot(.tintShapeStyle) {
      let node = try #require(
        AnimationTreeQueries.findResolvedSubtree(in: tree, identity: key.identity))
      #expect(node.drawPayload != .none, "nonpainting style owner: \(key.identity.path)")
    }
  }

  @Test("input starts the scoped style animation without animating base geometry")
  func runtimeInput() async throws {
    let harness = try AnimatorRuntimeHarness { RuntimeStyle() }
    defer { harness.shutdown() }
    let controller = harness.runLoop.renderer.internalAnimationController
    try withAnimationSinks(controller) { _ = try harness.clickText("change") }
    let keys = controller.debugStateSnapshot().activeAnimationKeys
    #expect(keys.contains { $0.scope == .treeSlot(.foregroundShapeStyle) })
    #expect(!keys.contains { $0.scope == .treeSlot(.offset) })
    try expectPaintingStyleOwners(controller)
    try await harness.wait { controller.activeAnimationCount == 0 }
  }

  private struct Foreground: View {
    var changed: Bool
    var explicitBase = false
    var body: some View {
      VStack {
        if explicitBase {
          Rectangle().foregroundStyle(changed ? Color.green : .yellow)
            .frame(width: 4, height: 1)
            .animation(.linear(duration: .seconds(1))) { view in
              view.foregroundStyle(changed ? Color.blue : .red)
            }
        } else {
          Rectangle().frame(width: 4, height: 1).offset(x: changed ? 4 : 0, y: 0)
            .animation(.linear(duration: .seconds(1))) { view in
              view.foregroundStyle(changed ? Color.blue : .red)
            }
        }
        Rectangle().foregroundStyle(changed ? Color.blue : .red).frame(width: 4, height: 1)
      }
    }
  }

  @Test("scoped foreground animates while base geometry and sibling styles snap")
  func foreground() throws {
    let renderer = DefaultRenderer()
    let controller = renderer.internalAnimationController
    let root = testIdentity("scoped-style")
    let start = MonotonicInstant(offset: .seconds(100))
    let proposal = ProposedSize(width: .finite(20), height: .finite(5))
    withAnimationSinks(controller) {
      _ = renderer.render(
        Foreground(changed: false), context: .init(identity: root),
        proposal: proposal, frameInstant: start)
      _ = renderer.render(
        Foreground(changed: true), context: .init(identity: root),
        proposal: proposal, frameInstant: start)
      let keys = controller.debugStateSnapshot().activeAnimationKeys
      #expect(keys.contains { $0.scope == .treeSlot(.foregroundShapeStyle) })
      #expect(!keys.contains { $0.scope == .treeSlot(.offset) })
      #expect(!keys.contains { $0.identity.path.contains("VStack[1]") })
      let halfway = renderer.render(
        Foreground(changed: true), context: .init(identity: root),
        proposal: proposal, frameInstant: start.advanced(by: .milliseconds(500)))
      let colours = halfway.rasterSurface.cells.flatMap { $0 }.flatMap {
        [$0.style?.foregroundColor, $0.style?.backgroundColor].compactMap { $0 }
      }
      #expect(colours.contains { $0 != .red && $0 != .blue })
    }
  }

  @Test("a foreground writer on the base overrides the scoped style and its provenance")
  func baseOverride() {
    let renderer = DefaultRenderer()
    let controller = renderer.internalAnimationController
    let root = testIdentity("scoped-style-override")
    let frame = withAnimationSinks(controller) {
      _ = renderer.render(
        Foreground(changed: false, explicitBase: true), context: .init(identity: root))
      return renderer.render(
        Foreground(changed: true, explicitBase: true), context: .init(identity: root))
    }
    let state = controller.debugStateSnapshot()
    #expect(state.activeAnimationKeys.isEmpty)
    for key in state.activeAnimationKeys {
      if let tree = state.previousTreeRoot,
        let node = AnimationTreeQueries.findResolvedSubtree(in: tree, identity: key.identity)
      {
        if case .shape = node.drawPayload { Issue.record("the base shape must snap") }
      }
    }
    let paints = frame.rasterSurface.cells.flatMap { $0 }.compactMap { $0.style?.backgroundColor }
    #expect(paints.contains(.green))
    #expect(!paints.contains(.yellow))
  }

  private struct Tint: View {
    var changed: Bool
    var body: some View {
      Rectangle().foregroundStyle(.tint).frame(width: 4, height: 1)
        .transaction({ $0.animation = .linear(duration: .seconds(1)) }) { view in
          view.tint(changed ? Color.blue : .red)
        }
    }
  }

  @Test("scoped transaction tint gets its own animatable style channel")
  func tint() throws {
    let renderer = DefaultRenderer()
    let controller = renderer.internalAnimationController
    let root = testIdentity("scoped-tint")
    let start = MonotonicInstant(offset: .seconds(100))
    try withAnimationSinks(controller) {
      _ = renderer.render(Tint(changed: false), context: .init(identity: root), frameInstant: start)
      _ = renderer.render(Tint(changed: true), context: .init(identity: root), frameInstant: start)
      #expect(
        controller.debugStateSnapshot().activeAnimationKeys.contains {
          $0.scope == .treeSlot(.tintShapeStyle)
        })
      try expectPaintingStyleOwners(controller)
      _ = renderer.render(
        Tint(changed: true), context: .init(identity: root),
        frameInstant: start.advanced(by: .milliseconds(1500)))
      #expect(controller.activeAnimationCount == 0)
    }
  }

  private struct Nested: View {
    var changed: Bool
    var body: some View {
      Rectangle().frame(width: 4, height: 1)
        .animation(.linear(duration: .seconds(2))) { view in
          view.foregroundStyle(changed ? Color.blue : .red)
        }
        .animation(.linear(duration: .seconds(1))) { view in
          view.tint(changed ? Color.green : .yellow)
        }
    }
  }

  @Test("nested scopes retain distinct per-style timing")
  func nestedScopes() {
    let renderer = DefaultRenderer()
    let controller = renderer.internalAnimationController
    let root = testIdentity("nested-scoped-style")
    let start = MonotonicInstant(offset: .seconds(100))
    withAnimationSinks(controller) {
      _ = renderer.render(
        Nested(changed: false), context: .init(identity: root), frameInstant: start)
      _ = renderer.render(
        Nested(changed: true), context: .init(identity: root), frameInstant: start)
    }
    let boxes = controller.debugStateSnapshot().activeAnimationBoxesByKey
    let foreground = boxes.filter { $0.key.scope == .treeSlot(.foregroundShapeStyle) }
    let tint = boxes.filter { $0.key.scope == .treeSlot(.tintShapeStyle) }
    #expect(!foreground.isEmpty && !tint.isEmpty)
    #expect(
      foreground.values.allSatisfy { $0.unwrap(as: Animation.self)?.totalDuration == .seconds(2) })
    #expect(tint.values.allSatisfy { $0.unwrap(as: Animation.self)?.totalDuration == .seconds(1) })
  }

  private struct Disabled: View {
    var changed: Bool
    var body: some View {
      Rectangle().frame(width: 4, height: 1).offset(x: changed ? 4 : 0, y: 0)
        .animation(nil) { view in view.foregroundStyle(changed ? Color.blue : .red) }
    }
  }

  @Test("a disabled scoped foreground stays separate from animated base geometry")
  func disabledScope() {
    let renderer = DefaultRenderer()
    let controller = renderer.internalAnimationController
    let root = testIdentity("disabled-scoped-style")
    let start = MonotonicInstant(offset: .seconds(100))
    var transaction = TransactionSnapshot()
    transaction.animationRequest = .animate(Animation.linear(duration: .seconds(1)).animationBox)
    withAnimationSinks(controller) {
      _ = renderer.render(
        Disabled(changed: false), context: .init(identity: root), frameInstant: start)
      _ = renderer.render(
        Disabled(changed: true), context: .init(identity: root, transaction: transaction),
        frameInstant: start)
    }
    let keys = controller.debugStateSnapshot().activeAnimationKeys
    #expect(keys.contains { $0.scope == .treeSlot(.offset) })
    #expect(!keys.contains { $0.scope == .treeSlot(.foregroundShapeStyle) })
  }
}
