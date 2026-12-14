public import SwiftTUICore

/// A terminal-native geometry proxy.
public struct GeometryProxy: Equatable, Sendable {
  /// The terminal-cell extent assigned to the current geometry scope.
  public var size: CellSize
  public var safeAreaInsets: EdgeInsets
  public var cellPixelMetrics: CellPixelMetrics
  public var pointerInputCapabilities: PointerInputCapabilities
  package var bounds: CellRect
  package var placedFrameTable: PlacedFrameTable

  package init(
    bounds: CellRect,
    safeAreaInsets: EdgeInsets = .zero,
    cellPixelMetrics: CellPixelMetrics = .estimated,
    pointerInputCapabilities: PointerInputCapabilities = .cellOnly,
    placedFrameTable: PlacedFrameTable = .init()
  ) {
    size = bounds.size
    self.safeAreaInsets = safeAreaInsets
    self.cellPixelMetrics = cellPixelMetrics
    self.pointerInputCapabilities = pointerInputCapabilities
    self.bounds = bounds
    self.placedFrameTable = placedFrameTable
  }

  /// Returns this geometry scope's frame in the supplied coordinate space.
  public func frame(
    in coordinateSpace: CoordinateSpace
  ) -> Rect {
    coordinateSpace.resolve(
      terminalRect: bounds.continuous,
      targetRect: bounds,
      namedCoordinateSpaces: placedFrameTable.namedCoordinateSpaces,
      diagnosticsRecorder: placedFrameTable.diagnosticsRecorder
    )
  }

  /// Resolves a bounds anchor in this proxy's local coordinate space.
  public subscript(anchor: Anchor<Rect>) -> Rect {
    guard let sourceFrame = placedFrameTable.frame(for: anchor.payload) else {
      return .zero
    }

    switch anchor.payload.kind {
    case .bounds:
      return localRect(sourceFrame.continuous)
    case .point:
      return .zero
    }
  }

  /// Resolves a point anchor in this proxy's local coordinate space.
  public subscript(anchor: Anchor<Point>) -> Point {
    guard let sourceFrame = placedFrameTable.frame(for: anchor.payload) else {
      return .zero
    }

    switch anchor.payload.kind {
    case .bounds:
      return .zero
    case .point(let unitPoint):
      return localPoint(
        Point(
          x: Double(sourceFrame.origin.x) + Double(sourceFrame.size.width) * unitPoint.x,
          y: Double(sourceFrame.origin.y) + Double(sourceFrame.size.height) * unitPoint.y
        )
      )
    }
  }

  private func localRect(
    _ rect: Rect
  ) -> Rect {
    Rect(
      origin: localPoint(rect.origin),
      size: rect.size
    )
  }

  private func localPoint(
    _ point: Point
  ) -> Point {
    Point(
      x: point.x - Double(bounds.origin.x),
      y: point.y - Double(bounds.origin.y)
    )
  }
}

/// Gives its content the geometry of the place that it received.
///
/// A reader accepts the size that its parent proposes. On an axis where the
/// parent proposes no finite size, the reader takes 10 cells. The content is made after the reader is placed, so
/// the proxy has the final size and position.
public struct GeometryReader<Content: View>: PrimitiveView, ResolvableView {
  private let content: (GeometryProxy) -> Content

  public init(
    @ViewBuilder content: @escaping (GeometryProxy) -> Content
  ) {
    self.content = content
  }

  package func resolveElements(
    in context: ResolveContext
  ) -> [ResolvedNode] {
    let stateOwnerScope = makeLayoutRealizedStateOwnerScope()
    let realizer = GeometryReaderLayoutDependentContent(
      content: content,
      context: context,
      stateOwnerScope: stateOwnerScope
    )
    let boundary = LayoutRealizedContentBoundary(
      identity: context.identity,
      sizingPolicy: .fillsProposal(
        unspecifiedIdeal: CellSize(width: 10, height: 10)
      ),
      safeAreaInsets: context.environmentValues.safeAreaInsets,
      cellPixelMetrics: context.environmentValues.cellPixelMetrics,
      pointerInputCapabilities: context.environmentValues.pointerInputCapabilities,
      debugName: "GeometryReader",
      handle: LayoutDependentContentHandle(realizer)
    )
    return [
      ResolvedNode(
        identity: context.identity,
        kind: .view(.geometryReader),
        environmentSnapshot: context.environment,
        transactionSnapshot: context.transaction,
        layoutRealizedContent: boundary
      )
    ]
  }
}

@MainActor
private final class GeometryReaderLayoutDependentContent<Content: View>:
  LayoutDependentContentRealizer
{
  private let content: (GeometryProxy) -> Content
  private let context: ResolveContext
  private let stateOwnerScope: StateOwnerScope?

  init(
    content: @escaping (GeometryProxy) -> Content,
    context: ResolveContext,
    stateOwnerScope: StateOwnerScope?
  ) {
    self.content = content
    self.context = context
    self.stateOwnerScope = stateOwnerScope
  }

  func realize(
    in realizationContext: LayoutRealizationContext
  ) -> [ResolvedNode] {
    let stateOwnerScope = liveStateOwnerScope()
    let proxy = GeometryProxy(
      bounds: realizationContext.bounds,
      safeAreaInsets: realizationContext.safeAreaInsets,
      cellPixelMetrics: realizationContext.cellPixelMetrics,
      pointerInputCapabilities: realizationContext.pointerInputCapabilities,
      placedFrameTable: realizationContext.placedFrameTable
    )
    let view = withStateOwnerScope(stateOwnerScope) {
      ViewNodeContext.withCurrentValue(stateOwnerScope?.viewNode) {
        context.trackingObservableAccess {
          content(proxy)
        }
      }
    }
    let contentContext =
      context
      .child(component: .named("content"))
      .settingEnvironment(\.safeAreaInsets, to: realizationContext.safeAreaInsets)
    let resolved = resolveNode(
      view.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
      in: contentContext,
      stateOwnerScopeOverride: stateOwnerScope
    )
    context.viewGraph?.installLayoutRealizedChildren(
      for: realizationContext.boundaryIdentity,
      children: [resolved]
    )
    return [resolved]
  }

  private func liveStateOwnerScope() -> StateOwnerScope? {
    guard var stateOwnerScope else {
      return nil
    }
    if stateOwnerScope.viewNode == nil,
      let authoringNodeID = stateOwnerScope.authoringNodeID,
      let liveNode = context.viewGraph?.nodeForViewNodeID(authoringNodeID)
    {
      stateOwnerScope.viewNode = liveNode
    }
    return stateOwnerScope
  }
}
