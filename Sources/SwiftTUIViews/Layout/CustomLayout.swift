public import SwiftTUICore

/// Declares a typed value exchanged between a parent layout and its subviews.
public protocol LayoutValueKey {
  associatedtype Value: Sendable
  static var defaultValue: Value { get }
}

/// Container-level traits a ``Layout`` declares about itself.
///
/// A layout's traits are read at authoring time, before the container's
/// children resolve, so children can adapt to the container the way they
/// adapt to a built-in stack. Today the one trait is ``stackOrientation``.
public struct LayoutProperties: Sendable, Equatable {
  /// The axis this layout arranges its subviews along when it behaves like a
  /// stack, or `nil` when it does not.
  ///
  /// Children read this exactly as they read a built-in stack's axis:
  /// ``Spacer`` grows only along it and ``Divider`` draws across it. `nil`
  /// means "not a stack" — a `Spacer` is then flexible on both axes, as it
  /// is in a `ZStack`. ``HStackLayout`` declares `.horizontal` and
  /// ``VStackLayout`` `.vertical`; the default is `nil`.
  public var stackOrientation: Axis?

  public init(stackOrientation: Axis? = nil) {
    self.stackOrientation = stackOrientation
  }
}

// `LayoutSubviewPlacementRecord`, `LayoutSubviewPlacementRecorder`,
// `defaultPlacement`, and `placedOrigin` live in
// `CustomLayoutPlacementGeometry.swift`.

/// A layout-facing handle for a resolved child view.
public struct LayoutSubview {
  fileprivate let child: ResolvedNode
  fileprivate let engine: LayoutEngine
  fileprivate let placementRecorder: LayoutSubviewPlacementRecorder?
  fileprivate let passContext: LayoutPassContext?

  // Widened from `fileprivate` to file-internal so the layout proxies in
  // `CustomLayoutErasure.swift` can construct `LayoutSubview` values.
  init(
    child: ResolvedNode,
    engine: LayoutEngine,
    placementRecorder: LayoutSubviewPlacementRecorder? = nil,
    passContext: LayoutPassContext? = nil
  ) {
    self.child = child
    self.engine = engine
    self.placementRecorder = placementRecorder
    self.passContext = passContext
  }

  /// The values this child supplied with ``View/containerValue(_:_:)``.
  public var containerValues: ContainerValues {
    child.containerValues
  }

  /// The child's declared layout priority.
  public var layoutPriority: Double {
    child.containerLayoutPriority
  }

  /// Whether the child resists horizontal compression.
  public var fixedSizeHorizontal: Bool {
    child.withContainerLayoutMetadata { $0.fixedSizeHorizontal }
  }

  /// Whether the child resists vertical compression.
  public var fixedSizeVertical: Bool {
    child.withContainerLayoutMetadata { $0.fixedSizeVertical }
  }

  /// The current pass's rendered frame for an already placed source. Layouts
  /// using this cross-subtree input must leave `placementReuseSignature` nil.
  /// Reading at placement keeps geometry-dependent positioning separate from
  /// content resolution and its preferences, state, and lifecycle ownership.
  package func renderedFrame(for identity: Identity) -> CellRect? {
    passContext?.placedFrameTable.renderedFrame(for: identity)
  }

  /// The child's preferred surrounding spacing.
  ///
  /// For a child that is itself a custom-layout container this is the
  /// container's declared ``Layout/spacing(subviews:cache:)`` (with any
  /// modifier-carried spacing on top), so a layout that keeps the default
  /// `spacing` composes nested declarations upward.
  public var spacing: ViewSpacing {
    ViewSpacing(engine.effectiveSpacing(for: child, passContext: passContext))
  }

  public subscript<K: LayoutValueKey>(key: K.Type) -> K.Value {
    child.withContainerLayoutMetadata {
      $0.layoutValue(for: ObjectIdentifier(K.self), as: K.Value.self)
    } ?? K.defaultValue
  }

  /// Measures the child under `proposal`.
  public func sizeThatFits(_ proposal: ProposedViewSize) -> LayoutSize {
    // Branching oracle (plan 2026-08-11-004): every author-initiated subview
    // measure is a custom child request — the unbounded `A` in the custom
    // family's `>= 2N + A` shape. The engine's default grade says which
    // author phase this is: probe inside `sizeThatFits`, commit inside
    // `placeSubviews`. The identity/proposal pair also feeds the
    // issued-proposal record (plan 2026-08-11-006) when a custom
    // measurement frame is open.
    passContext?.recordCustomChildMeasureRequest(
      grade: engine.defaultMeasurementGrade,
      childIdentity: child.identity,
      proposal: proposal
    )
    return engine.measure(
      child,
      proposal: proposal,
      passContext: passContext
    ).measuredSize
  }

  /// Like ``sizeThatFits(_:)``, but declares the measure-time viewport the
  /// calling scroll layout will show this content through, so lazy
  /// containers in the subtree can bound realization and measurement to the
  /// visible band (proposal 2026-07-13-002 Stage 2.2). The hint is scoped to
  /// exactly this measurement.
  package func sizeThatFits(
    _ proposal: ProposedViewSize,
    measureViewport hint: MeasureViewportHint?
  ) -> LayoutSize {
    guard let passContext, let hint else {
      return sizeThatFits(proposal)
    }
    passContext.recordCustomChildMeasureRequest(
      grade: engine.defaultMeasurementGrade,
      childIdentity: child.identity,
      proposal: proposal
    )
    return passContext.withMeasureViewportHint(hint) {
      engine.measure(
        child,
        proposal: proposal,
        passContext: passContext
      ).measuredSize
    }
  }

  /// Returns layout dimensions for the child under `proposal`.
  public func dimensions(in proposal: ProposedViewSize) -> ViewDimensions {
    engine.dimensions(
      of: child,
      proposal: proposal,
      passContext: passContext
    )
  }

  /// Places the child at `position` using `anchor` and `proposal`.
  public func place(
    at position: LayoutPoint,
    anchor: Alignment = .topLeading,
    proposal: ProposedViewSize
  ) {
    place(
      at: position,
      anchor: anchor,
      proposal: proposal,
      viewportContext: nil
    )
  }

  package func place(
    at position: LayoutPoint,
    anchor: Alignment = .topLeading,
    proposal: ProposedViewSize,
    viewportContext: ScrollViewportContext?
  ) {
    placementRecorder?.record(
      identity: child.identity,
      placement: .init(
        position: position,
        anchor: anchor,
        proposal: proposal,
        exactSize: nil,
        viewportContext: viewportContext
      )
    )
  }

  func place(
    at position: LayoutPoint,
    proposal: ProposedViewSize,
    exactSize: LayoutSize
  ) {
    placementRecorder?.record(
      identity: child.identity,
      placement: .init(
        position: position,
        anchor: .topLeading,
        proposal: proposal,
        exactSize: exactSize,
        viewportContext: nil
      )
    )
  }
}

func builtinLayoutSize(
  behavior: LayoutBehavior,
  proposal: ProposedViewSize,
  subviews: LayoutSubviews
) -> LayoutSize {
  guard let first = subviews.first else {
    return .zero
  }
  return first.engine.measureBuiltinLayout(
    behavior: behavior,
    children: subviews.map(\.child),
    proposal: proposal,
    passContext: first.passContext
  ).measuredSize
}

func placeBuiltinLayoutSubviews(
  behavior: LayoutBehavior,
  in bounds: LayoutRect,
  proposal: ProposedViewSize,
  subviews: LayoutSubviews
) {
  guard let first = subviews.first else {
    return
  }
  let placements = first.engine.placeBuiltinLayout(
    behavior: behavior,
    children: subviews.map(\.child),
    proposal: proposal,
    in: bounds,
    passContext: first.passContext
  )
  precondition(
    placements.count == subviews.count,
    "builtin Layout delegation produced a mismatched child placement count"
  )
  for (subview, placement) in zip(subviews, placements) {
    subview.place(
      at: placement.bounds.origin,
      proposal: placement.proposal,
      exactSize: placement.bounds.size
    )
  }
}

/// A layout that declares the measure-time viewport it shows its content
/// through (a scroll layout), so lazy containers below it can window
/// realization and measurement (proposal 2026-07-13-002 Stage 2.2). The
/// custom-layout machinery consults this at engine measure entries that
/// bypass the layout's own `sizeThatFits` (the child pre-measure).
protocol MeasureViewportDeclaringLayout {
  func declaredMeasureViewport(for proposal: ProposedViewSize) -> MeasureViewportHint?
}

/// Convenience alias used by custom layout implementations.
public typealias LayoutSubviews = [LayoutSubview]
/// A custom layout algorithm.
///
/// A layout is a `Sendable` value. SwiftTUI can evaluate
/// ``sizeThatFits(proposal:subviews:cache:)`` and
/// ``placeSubviews(in:proposal:subviews:cache:)`` on the frame-tail layout
/// worker, away from the main actor. Store only value-semantic,
/// concurrency-safe state in a layout. Read mutable app state before
/// constructing the layout and pass the resolved values in.
public protocol Layout: Sendable {
  /// Cached state for measure/place layout passes.
  ///
  /// SwiftTUI shares this cache between ``sizeThatFits(proposal:subviews:cache:)``
  /// and ``placeSubviews(in:proposal:subviews:cache:)`` for one container
  /// identity and proposal within a pass, and persists the placement-final
  /// value across frames per identity and proposal when the frame commits —
  /// matching SwiftUI's contract that caches survive between passes. A
  /// persisted cache always passes through
  /// ``updateCache(_:subviews:)`` before reuse, so a layout that keeps the
  /// protocol's default `updateCache` (which rebuilds via
  /// ``makeCache(subviews:)``) observes no reuse; override `updateCache`
  /// with an incremental refresh to benefit. Persistence assumes the
  /// documented contract: value-semantic, pass-independent state derived
  /// from the subviews. A cache is never reused across structural changes
  /// or invalidations of the container's subtree, and debug builds verify
  /// every persisted reuse against a fresh `makeCache` pass
  /// (`layout.persistedCacheDivergence`). The cache must be `Sendable`
  /// because layout passes can run on the frame-tail worker.
  associatedtype Cache: Sendable = Void

  /// A stable signature for measurement reuse across frames, or `nil` to opt
  /// out of cross-frame measurement reuse.
  ///
  /// Include every layout value field that can change measurement. Two layout
  /// Instances with the same measurement signature can reuse retained
  /// measurement work.
  var measurementReuseSignature: String? { get }

  /// A stable signature for placement reuse across frames, or `nil` to opt
  /// out of cross-frame placement reuse.
  ///
  /// Include every layout value field that can change placement. Two layout
  /// instances with the same placement signature can reuse retained placement
  /// work.
  var placementReuseSignature: String? { get }

  /// Creates the cache for this layout when no shared or persisted value
  /// exists.
  func makeCache(subviews: LayoutSubviews) -> Cache

  /// Refreshes a cache before measurement or placement — including a cache
  /// persisted from an earlier frame. The default implementation rebuilds
  /// through ``makeCache(subviews:)``; override it with an incremental
  /// refresh to benefit from cross-frame persistence.
  func updateCache(
    _ cache: inout Cache,
    subviews: LayoutSubviews
  )

  /// Returns the measured size of this layout.
  /// It can write data needed later in
  /// ``placeSubviews(in:proposal:subviews:cache:)`` to `cache`.
  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> LayoutSize

  /// Places this layout's subviews using the same pass-local cache produced for
  /// measurement when measurement and placement happen in the same pass.
  func placeSubviews(
    in bounds: LayoutRect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  )

  // MARK: Container contract

  /// Container-level traits of this layout — today its stack orientation.
  ///
  /// The declared orientation is installed before the container's children
  /// resolve, so a `Spacer` or `Divider` inside a custom layout behaves as
  /// it does inside the equivalent built-in stack. The default declares no
  /// orientation, which clears any axis inherited from an enclosing stack.
  static var layoutProperties: LayoutProperties { get }

  /// The spacing this container prefers around itself, as seen by the
  /// container's parent when it negotiates the gap to a sibling.
  ///
  /// The default returns the union of the subviews' ``LayoutSubview/spacing``
  /// values: a container of ordinary views presents no preference of its
  /// own, and a container that nests another custom layout passes that
  /// layout's declaration upward. The engine asks once per layout pass. The
  /// answer must be a function of `subviews` and of the layout's own fields
  /// (include those fields in ``measurementReuseSignature``). `cache` is a
  /// freshly made cache for this call; mutations to it are discarded.
  func spacing(subviews: LayoutSubviews, cache: inout Cache) -> ViewSpacing

  /// The container's own value for a horizontal alignment `guide`, or `nil`
  /// to use the guide's default for the container's size.
  ///
  /// A parent that aligns this container by `guide` — a
  /// `VStack(alignment:)`, a `.frame(alignment:)`, an overlay — reads this
  /// answer before falling back to the default. `bounds` is the container's
  /// own frame with a zero origin, so return the guide in the container's
  /// coordinate space, exactly as an `alignmentGuide(_:computeValue:)`
  /// closure does; `proposal` is the proposal the container was measured
  /// under, and `cache` is the cache prepared for that proposal (mutations
  /// are discarded). An `alignmentGuide` modifier applied to the container
  /// takes precedence over this answer. The engine asks at most once per
  /// guide per pass.
  func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: LayoutRect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Int?

  /// The container's own value for a vertical alignment `guide`, or `nil`
  /// to use the guide's default. See the horizontal overload.
  func explicitAlignment(
    of guide: VerticalAlignment,
    in bounds: LayoutRect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Int?
}

extension Layout {
  /// Layouts opt out of cross-frame measurement reuse by default.
  public var measurementReuseSignature: String? { nil }

  /// Layouts opt out of cross-frame placement reuse by default.
  public var placementReuseSignature: String? { nil }

  public func updateCache(
    _ cache: inout Cache,
    subviews: LayoutSubviews
  ) {
    cache = makeCache(subviews: subviews)
  }

  /// Layouts declare no stack orientation by default.
  public static var layoutProperties: LayoutProperties { LayoutProperties() }

  /// The union of the subviews' spacing preferences.
  public func spacing(subviews: LayoutSubviews, cache _: inout Cache) -> ViewSpacing {
    subviews.reduce(into: ViewSpacing()) { union, subview in
      union.formUnion(subview.spacing)
    }
  }

  /// Layouts answer no explicit horizontal guides by default.
  public func explicitAlignment(
    of _: HorizontalAlignment,
    in _: LayoutRect,
    proposal _: ProposedViewSize,
    subviews _: LayoutSubviews,
    cache _: inout Cache
  ) -> Int? {
    nil
  }

  /// Layouts answer no explicit vertical guides by default.
  public func explicitAlignment(
    of _: VerticalAlignment,
    in _: LayoutRect,
    proposal _: ProposedViewSize,
    subviews _: LayoutSubviews,
    cache _: inout Cache
  ) -> Int? {
    nil
  }

  @MainActor
  public func callAsFunction<Content: View>(
    @ViewBuilder content: () -> Content
  ) -> some View {
    return LayoutContainer(
      layout: AnyLayout(self),
      authoringScope: currentStateOwnerScope(),
      content: content()
    )
  }
}

extension Layout where Cache == Void {
  public func makeCache(subviews _: LayoutSubviews) {}
}

protocol BuiltinLayoutBehaviorProviding {
  var builtinLayoutBehavior: LayoutBehavior { get }
}

package protocol StackMinimumLayoutProviding {
  /// The structural minimum a stack must allocate this layout along `axis`,
  /// or `nil` for "fully compressible". `idealSize` is the layout's ideal
  /// measurement; `contentMinimum` is the derived structural minimum of its
  /// children — the two differ exactly when the ideal was measured
  /// unconstrained (a vertical scroll view's content measures unwrapped at
  /// an unspecified width, but compresses to its children's minimum).
  func stackMinimumMainSize(
    axis: SwiftTUICore.Axis,
    idealSize: LayoutSize,
    contentMinimum: Int
  ) -> Int?
}

package protocol StackExpansionLayoutProviding {
  /// Axes on which this container can absorb an unbounded stack offer,
  /// independently of its content. An absent axis leaves the ordinary
  /// content-derived maximum in force. Explicit frames and fixedSize still
  /// constrain the container at the parent allocation boundary.
  var stackExpansionAxes: AxisSet { get }
}

// `AnyLayoutBox`, `ConcreteAnyLayoutBox`, and `LayoutWorkerProxy` live in
// `CustomLayoutErasure.swift`.

/// A type-erased custom layout.
public struct AnyLayout: Layout {
  /// The type-erased cache storage used by `AnyLayout`.
  public struct Cache: Sendable {
    fileprivate var storage: any Sendable
  }

  private let box: any AnyLayoutBox
  private let customLayoutHandle: CustomLayoutHandle?

  /// Reuses the underlying box from another `AnyLayout`.
  public init(_ layout: AnyLayout) {
    box = layout.box
    customLayoutHandle = layout.customLayoutHandle
  }

  /// Erases a concrete layout type.
  @MainActor
  public init<L: Layout>(_ layout: L) {
    let box = ConcreteAnyLayoutBox(layout: layout)
    self.box = box
    if box.builtinLayoutBehavior == nil {
      let workerProxy = LayoutWorkerProxy(layout: layout)
      customLayoutHandle = CustomLayoutHandle(
        workerProxy,
        measurementReuseSignature: layout.measurementReuseSignature,
        placementReuseSignature: layout.placementReuseSignature,
        workerProxy: workerProxy,
        stackExpansionAxes: (layout as? any StackExpansionLayoutProviding)?.stackExpansionAxes
          ?? [],
        stackMinimumMainSizeHandler: {
          engine, node, idealMeasurement, axis, contentMinimum, passContext in
          workerProxy.stackMinimumMainSize(
            engine: engine,
            node: node,
            idealMeasurement: idealMeasurement,
            axis: axis,
            contentMinimum: contentMinimum,
            passContext: passContext
          )
        },
        preferredSpacingHandler: { engine, node, passContext in
          workerProxy.preferredSpacing(
            engine: engine,
            node: node,
            passContext: passContext
          )
        },
        explicitHorizontalAlignmentHandler: { engine, node, measured, guide, passContext in
          workerProxy.explicitAlignment(
            engine: engine,
            node: node,
            measured: measured,
            horizontalGuide: guide,
            passContext: passContext
          )
        },
        explicitVerticalAlignmentHandler: { engine, node, measured, guide, passContext in
          workerProxy.explicitAlignment(
            engine: engine,
            node: node,
            measured: measured,
            verticalGuide: guide,
            passContext: passContext
          )
        }
      )
    } else {
      customLayoutHandle = nil
    }
  }

  /// Forwards the erased layout's measurement reuse signature.
  public var measurementReuseSignature: String? {
    box.measurementReuseSignature
  }

  /// Forwards the erased layout's placement reuse signature.
  public var placementReuseSignature: String? {
    box.placementReuseSignature
  }

  /// The erased layout's traits. `AnyLayout`'s own static
  /// ``Layout/layoutProperties`` stays the default because the traits are
  /// only known per erased instance; `LayoutContainer` reads this instead.
  package var resolvedLayoutProperties: LayoutProperties {
    box.layoutProperties
  }

  /// Forwards the erased layout's preferred spacing.
  public func spacing(subviews: LayoutSubviews, cache: inout Cache) -> ViewSpacing {
    box.spacing(subviews: subviews, cache: &cache.storage)
  }

  /// Forwards the erased layout's explicit horizontal alignment answer.
  public func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: LayoutRect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Int? {
    box.explicitAlignment(
      of: guide,
      in: bounds,
      proposal: proposal,
      subviews: subviews,
      cache: &cache.storage
    )
  }

  /// Forwards the erased layout's explicit vertical alignment answer.
  public func explicitAlignment(
    of guide: VerticalAlignment,
    in bounds: LayoutRect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Int? {
    box.explicitAlignment(
      of: guide,
      in: bounds,
      proposal: proposal,
      subviews: subviews,
      cache: &cache.storage
    )
  }

  // Widened from `fileprivate` to file-internal so `LayoutContainer` (in
  // `CustomLayoutErasure.swift`) can read the layout's debug name.
  var concreteType: ObjectIdentifier { box.concreteType }

  var debugName: String {
    box.debugName
  }

  package var resolvedBehavior: LayoutBehavior {
    if let builtinLayoutBehavior = box.builtinLayoutBehavior {
      return builtinLayoutBehavior
    }
    return .custom(customLayoutHandle!)
  }

  public func makeCache(subviews: LayoutSubviews) -> Cache {
    Cache(storage: box.makeCache(subviews: subviews))
  }

  public func updateCache(
    _ cache: inout Cache,
    subviews: LayoutSubviews
  ) {
    box.updateCache(&cache.storage, subviews: subviews)
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> LayoutSize {
    box.sizeThatFits(
      proposal: proposal,
      subviews: subviews,
      cache: &cache.storage
    )
  }

  public func placeSubviews(
    in bounds: LayoutRect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) {
    box.placeSubviews(
      in: bounds,
      proposal: proposal,
      subviews: subviews,
      cache: &cache.storage
    )
  }
}

extension AnyLayout {
  @MainActor
  public func callAsFunction<Content: View>(
    @ViewBuilder content: () -> Content
  ) -> some View {
    return LayoutContainer(
      layout: self,
      authoringScope: currentStateOwnerScope(),
      content: content()
    )
  }
}

// `LayoutContainer` lives in `CustomLayoutErasure.swift`.
