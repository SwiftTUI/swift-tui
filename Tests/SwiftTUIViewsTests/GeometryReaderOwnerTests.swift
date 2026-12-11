import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph
@testable import SwiftTUIViews

/// A `GeometryReader` keeps the ID of the node that owns its content, and
/// looks that node up when layout realizes the content.
@MainActor
struct GeometryReaderOwnerTests {
  @Test("a reader from a discarded frame does not adopt a node of a later frame")
  func discardedReaderDoesNotAdoptLaterNode() throws {
    let graph = ViewGraph()
    graph.beginFrame()
    let baseline = graph.makeCheckpoint()
    let capture = ReaderOwnerCapture()
    let boundary = try #require(
      resolveReader(capturing: capture, in: graph).layoutRealizedContent)
    graph.restoreCheckpoint(baseline)

    graph.beginFrame()
    for index in 0..<8 {
      _ = graph.prepareDynamicPropertyUpdate(identity: testIdentity("Later", "\(index)"))
    }
    _ = boundary.handle.realize(in: realization(of: boundary))

    #expect(capture.realizations == 1)
    #expect(capture.ownerNodeIDs.isEmpty)
  }

  @Test("a reader finds the owner that is still in the graph")
  func readerFindsLiveOwner() throws {
    let graph = ViewGraph()
    graph.beginFrame()
    let capture = ReaderOwnerCapture()
    let boundary = try #require(
      resolveReader(capturing: capture, in: graph).layoutRealizedContent)
    _ = boundary.handle.realize(in: realization(of: boundary))

    let owner = try #require(capture.ownerNodeIDs.first)
    #expect(graph.nodeForViewNodeID(owner) != nil)
  }

  private func resolveReader(
    capturing capture: ReaderOwnerCapture,
    in graph: ViewGraph
  ) -> ResolvedNode {
    var context = ResolveContext(
      identity: testIdentity("ReaderOwner"),
      environmentValues: .init(),
      applyEnvironmentValues: true
    )
    context.viewGraph = graph
    var node = Resolver().resolve(ReaderOwnerProbe(capture: capture), in: context)
    while node.layoutRealizedContent == nil, let child = node.children.first {
      node = child
    }
    return node
  }

  private func realization(of boundary: LayoutRealizedContentBoundary) -> LayoutRealizationContext {
    LayoutRealizationContext(
      boundaryIdentity: boundary.identity,
      proposal: .init(width: 10, height: 2),
      bounds: .init(origin: .zero, size: .init(width: 10, height: 2)),
      safeAreaInsets: boundary.safeAreaInsets,
      cellPixelMetrics: boundary.cellPixelMetrics,
      pointerInputCapabilities: boundary.pointerInputCapabilities
    )
  }
}

@MainActor
private final class ReaderOwnerCapture {
  var realizations = 0
  var ownerNodeIDs: [ViewNodeID] = []

  func record() {
    realizations += 1
    if let owner = currentStateOwnerScope()?.viewNode {
      ownerNodeIDs.append(owner.viewNodeID)
    }
  }
}

private struct ReaderOwnerProbe: View {
  let capture: ReaderOwnerCapture

  var body: some View {
    GeometryReader { _ in
      let _ = capture.record()
      return Text("content")
    }
  }
}
