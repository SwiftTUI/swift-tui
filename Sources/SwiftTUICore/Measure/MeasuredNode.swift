package struct ChildAllocation: Equatable, Sendable {
  package var identity: Identity
  package var size: CellSize

  package init(identity: Identity, size: CellSize) {
    self.identity = identity
    self.size = size
  }
}

/// The proposals a container issued to one child during its measure
/// (plan 2026-08-11-006 Stage 0): the observed reality the cutoff's
/// coverage certificate tests against, replacing the D10 behavior
/// allowlist's structural proxy for "we know every proposal the parent
/// will issue". Deduplicated; capped at
/// ``ChildIssuedProposalRecord/maximumProposals`` with `overflowed` set
/// so an incomplete record denies coverage loudly instead of sampling.
package struct ChildIssuedProposalRecord: Equatable, Sendable {
  package static let maximumProposals = 8

  package var identity: Identity
  package var proposals: [ProposedSize]
  package var overflowed: Bool

  package init(
    identity: Identity,
    proposals: [ProposedSize] = [],
    overflowed: Bool = false
  ) {
    self.identity = identity
    self.proposals = proposals
    self.overflowed = overflowed
  }

  package mutating func record(_ proposal: ProposedSize) {
    guard !proposals.contains(proposal) else {
      return
    }
    guard proposals.count < Self.maximumProposals else {
      overflowed = true
      return
    }
    proposals.append(proposal)
  }
}

/// Container-specific placement information captured during measure.
package struct ContainerAllocationSnapshot: Equatable, Sendable {
  package var childSizes: [ChildAllocation]
  package var selectedChildIndex: Int?
  package var lazyStack: LazyStackAllocationSnapshot?
  package var hostedCollection: HostedCollectionAllocationSnapshot?
  /// Index-parallel with `childSizes` when present (plan 2026-08-11-006).
  /// `nil` on products built before the records existed and on windowed
  /// products (which store no child measurements).
  package var childIssuedProposals: [ChildIssuedProposalRecord]?

  package init(
    childSizes: [ChildAllocation] = [],
    selectedChildIndex: Int? = nil,
    lazyStack: LazyStackAllocationSnapshot? = nil,
    hostedCollection: HostedCollectionAllocationSnapshot? = nil,
    childIssuedProposals: [ChildIssuedProposalRecord]? = nil
  ) {
    self.childSizes = childSizes
    self.selectedChildIndex = selectedChildIndex
    self.lazyStack = lazyStack
    self.hostedCollection = hostedCollection
    self.childIssuedProposals = childIssuedProposals
  }
}

/// The separator edges a realized collection row hides with
/// `listRowSeparator(.hidden)`. A separator between two rows is hidden when
/// the upper row hides its bottom edge or the lower row hides its top edge.
package struct HiddenRowSeparatorEdges: Equatable, Sendable {
  package var top: Bool
  package var bottom: Bool

  package init(top: Bool, bottom: Bool) {
    self.top = top
    self.bottom = bottom
  }
}

/// The rows whose FOLLOWING separator is hidden, from per-row hidden edges.
package func hiddenRowSeparators(
  from edges: [Int: HiddenRowSeparatorEdges],
  rowCount: Int
) -> Set<Int> {
  var hidden: Set<Int> = []
  for (index, edge) in edges {
    if edge.bottom, index >= 0, index < rowCount - 1 { hidden.insert(index) }
    if edge.top, index > 0, index < rowCount { hidden.insert(index - 1) }
  }
  return hidden
}

/// Realized source indices for a node-hosted List or Table measurement.
/// Child measurements are index-parallel with this bounded list.
package struct HostedCollectionAllocationSnapshot: Equatable, Sendable {
  package var sourceIndices: [Int]
  package var tableColumnWidths: [Int]?
  /// The window this measurement was taken for, when it came from an enclosing
  /// scroll layout's measure-viewport hint rather than from a finite proposal.
  /// A hint-derived product is valid only for its window, and the scroll
  /// layout's reuse signature is deliberately position-free, so the retained
  /// gate recomputes the window and denies reuse on mismatch. `nil` on the
  /// finite path or when a vacuous hint required exhaustive measurement.
  package var measuredWindow: Range<Int>?
  /// Whether measurement consulted a viewport, including an exhaustive result
  /// from a zero-length viewport. Keep only the dependency bit: exhaustive
  /// products re-measure, and windowed products validate their stored window.
  /// This fits beside the optional range without growing MeasuredNode.
  package var consumesMeasureViewport: Bool
  /// Display lines per row used to derive `measuredWindow`.
  package var estimatedRowStride: Int?
  /// The height-aware visible layout, derived ONCE here from the measured row
  /// heights and carried forward. Placement translates it into absolute
  /// coordinates and hands it to draw and semantics, so the four phases share
  /// one product instead of each re-deriving its own (register item D19).
  /// Origin-zero: placement owns the translation.
  package var listLayout: ListVisibleLayout?
  /// The table twin of ``listLayout``, on the same terms.
  package var tableLayout: TableVisibleLayout?
  /// Every row known to be taller than one cell, by row index: the realized
  /// rows' measured heights merged over the heights earlier frames retained.
  /// A row the window no longer realizes keeps its last measured height, so the
  /// collection's content extent and row positions do not change as the
  /// window slides. Rows never measured count as one cell.
  package var tallRowHeights: [Int: Int]
  /// Every viewport-backed table row known to hide a separator edge, by row
  /// index, retained like ``tallRowHeights``: realized rows replace their
  /// entries, and rows never realized are assumed to draw both separators.
  package var hiddenRowSeparatorEdges: [Int: HiddenRowSeparatorEdges]

  package init(
    sourceIndices: [Int],
    tableColumnWidths: [Int]? = nil,
    measuredWindow: Range<Int>? = nil,
    consumesMeasureViewport: Bool = false,
    estimatedRowStride: Int? = nil,
    listLayout: ListVisibleLayout? = nil,
    tableLayout: TableVisibleLayout? = nil,
    tallRowHeights: [Int: Int] = [:],
    hiddenRowSeparatorEdges: [Int: HiddenRowSeparatorEdges] = [:]
  ) {
    self.sourceIndices = sourceIndices
    self.tableColumnWidths = tableColumnWidths
    self.measuredWindow = measuredWindow
    self.consumesMeasureViewport = consumesMeasureViewport
    self.estimatedRowStride = estimatedRowStride
    self.listLayout = listLayout
    self.tableLayout = tableLayout
    self.tallRowHeights = tallRowHeights
    self.hiddenRowSeparatorEdges = hiddenRowSeparatorEdges
  }
}

/// Allocation state captured for lazy stacks.
package struct LazyStackFragmentAllocation: Equatable, Sendable {
  package var elementIndex: Int
  package var fragmentIndex: Int
  package var identity: Identity
  package var mainOffset: Int
  package var measurement: MeasuredNode
}

package struct LazyStackAllocationSnapshot: Equatable, Sendable {
  // Keep optional window products out of MeasuredNode's recursive inline
  // footprint. Immutable storage preserves value semantics across retained frames.
  private struct WindowData: Equatable, Sendable {
    var fragments: [LazyStackFragmentAllocation]?
    var correctedContentOffset: Int?
    var exactElementIndices: Set<Int> = []
    var hint: MeasureViewportHint?
    var claimedHint: MeasureViewportHint?
  }
  private final class WindowStorage: Equatable, Sendable {
    let value: WindowData
    init(_ value: WindowData) { self.value = value }
    static func == (lhs: WindowStorage, rhs: WindowStorage) -> Bool {
      lhs === rhs || lhs.value == rhs.value
    }
  }
  private var windowStorage: WindowStorage?
  private mutating func updateWindow(_ update: (inout WindowData) -> Void) {
    var value = windowStorage?.value ?? WindowData()
    update(&value)
    windowStorage = WindowStorage(value)
  }
  /// Exact fragments, separately addressed from logical-element estimates.
  package var fragments: [LazyStackFragmentAllocation]? {
    get { windowStorage?.value.fragments }
    set { updateWindow { $0.fragments = newValue } }
  }
  package var correctedContentOffset: Int? {
    get { windowStorage?.value.correctedContentOffset }
    set { updateWindow { $0.correctedContentOffset = newValue } }
  }
  package var exactElementIndices: Set<Int> {
    get { windowStorage?.value.exactElementIndices ?? [] }
    set { updateWindow { $0.exactElementIndices = newValue } }
  }
  package var axis: Axis
  package var childMainOffsets: [Int]
  package var childMainLengths: [Int]
  /// Index-parallel child identities, captured from the already-materialized
  /// children the allocation measured. Placement uses them to publish
  /// estimated scroll targets for children outside the visible window — a
  /// `scrollTo` aimed at a never-placed lazy row has no placed frame to
  /// resolve against, but its allocation offset is exactly the frame it
  /// would get if placed.
  package var childIdentities: [Identity]
  package var contentMainLength: Int
  package var crossLeading: Int
  package var crossTrailing: Int
  /// Whether the measured cross-axis line sits half a cell past
  /// `crossLeading` (``AlignmentLine/isHalfCell``).
  package var crossLineIsHalfCell: Bool
  /// The cross-axis alignment line the allocation measured.
  package var crossLine: AlignmentLine {
    AlignmentLine(
      leading: crossLeading, trailing: crossTrailing, isHalfCell: crossLineIsHalfCell)
  }
  /// The envelope of measured logical elements when this snapshot was built under
  /// a measure-viewport hint (proposal 2026-07-13-002 Stage 2.2); `nil`
  /// means exhaustive. The exact-element set, rather than every index in the
  /// envelope, identifies observed elements. Other entries are estimates. A windowed
  /// product is only valid for its window: the measurement-reuse gate
  /// denies reuse whenever the current hint differs from ``windowHint``.
  package var measuredWindow: Range<Int>?
  /// The per-row main-axis stride (estimated row extent + spacing) the
  /// out-of-window entries were synthesized with. Derived as the running
  /// mean of the rows actually measured in the window (seeded from the
  /// previous frame's product, else an element-0 probe), so heterogeneous
  /// content converges toward its true mean instead of trusting element 0
  /// (scroll-latency Stage 2, plan 2026-07-31-002). Next frame's window
  /// anchor starts from this value.
  package var estimatedRowStride: Int?
  /// The measure-viewport hint this windowed product was built under.
  /// Retained reuse requires the current hint to equal it exactly: the
  /// window and the stored stride are only mutually consistent for the hint
  /// they were derived from, and any offset change re-windows anyway.
  /// `nil` on exhaustive products.
  package var windowHint: MeasureViewportHint? {
    get { windowStorage?.value.hint }
    set { updateWindow { $0.hint = newValue } }
  }
  /// The in-scope measure-viewport hint an EXHAUSTIVE product's measurement
  /// claimed without windowing it: a zero-length viewport on the stack's axis
  /// (a scroll layout's first, zero-height round) or the negative-gap
  /// fallback. `nil` on windowed products (see ``windowHint``), on claim-denied
  /// products and when no hint on the axis was in scope.
  ///
  /// Such a product still depends on the viewport: the same proposal under a
  /// finite hint windows, and serving the product skips the claim, so a later
  /// indexed container would claim and window instead (STUI-1269). It is
  /// valid only for this hint, like a windowed product.
  package var claimedHint: MeasureViewportHint? {
    get { windowStorage?.value.claimedHint }
    set { updateWindow { $0.claimedHint = newValue } }
  }
  /// Whether this product's measurement consumed a measure-viewport hint:
  /// it windowed against one, or claimed one it could not window.
  package var consumesMeasureViewport: Bool {
    measuredWindow != nil || claimedHint != nil
  }

  package init(
    axis: Axis,
    childMainOffsets: [Int] = [],
    childMainLengths: [Int] = [],
    childIdentities: [Identity] = [],
    contentMainLength: Int = 0,
    crossLeading: Int = 0,
    crossTrailing: Int = 0,
    crossLineIsHalfCell: Bool = false,
    measuredWindow: Range<Int>? = nil,
    estimatedRowStride: Int? = nil,
    windowHint: MeasureViewportHint? = nil
  ) {
    self.axis = axis
    self.childMainOffsets = childMainOffsets
    self.childMainLengths = childMainLengths
    self.childIdentities = childIdentities
    self.contentMainLength = contentMainLength
    self.crossLeading = crossLeading
    self.crossTrailing = crossTrailing
    self.crossLineIsHalfCell = crossLineIsHalfCell
    self.measuredWindow = measuredWindow
    self.estimatedRowStride = estimatedRowStride
    self.windowHint = windowHint
  }
}

/// Viewport information used by lazy stack placement helpers.
package typealias LazyStackViewportContext = ScrollViewportContext

/// A resolved node after the measure phase has chosen concrete sizes.
///
/// Measure owns the proposal, measured size, child measurements, and
/// container-allocation snapshots used by placement. `identity` is carried from
/// resolve only to correlate retained cache entries and child placement; this
/// type does not carry resolved metadata forward to later phases.
package struct MeasuredNode: Equatable, Sendable {
  package var viewNodeID: ViewNodeID?
  package var identity: Identity
  package var proposal: ProposedSize
  /// True when any sizing input came from a hintless lazy ideal estimate.
  /// Approximation propagates through wrappers even when children are elided.
  package private(set) var isEstimateDerived: Bool
  package var measuredSize: CellSize
  /// The measurements of this node's children, in child order. What they are
  /// depends on the container.
  ///
  /// For a built-in container they are the inputs to its own size: each child,
  /// measured at the proposal that the container gave it. Placement reads them
  /// back. An indexed lazy stack stores none, and so does a node whose content
  /// is realized during layout (`LayoutRealizedContentBoundary`).
  ///
  /// For a custom layout they are a pre-measure: every child, measured once at
  /// the container's own proposal (with the container's fixed size applied),
  /// before the layout is asked for its size
  /// (`CustomLayoutHandle.preMeasureChildren`). The container's size comes from
  /// the layout's `sizeThatFits`, so these are not its inputs, and the probes
  /// that `sizeThatFits` makes are not here. Placement measures each child
  /// again at the proposal that the layout gives it in `placeSubviews`.
  #if os(WASI)
    @SegmentedChildren
  #endif
  package var childMeasurements: [MeasuredNode] {
    didSet {
      isEstimateDerived = isEstimateDerived || childMeasurements.contains { $0.isEstimateDerived }
      recomputeSubtreeNodeCount()
    }
  }
  package var containerAllocationSnapshot: ContainerAllocationSnapshot? {
    didSet { recomputeSubtreeNodeCount() }
  }
  /// A viewport is a measurement input even when only a descendant consumes
  /// it. Wrappers must not turn windowed allocations into proposal-only cache
  /// entries, which would replay the old viewport's geometry and anchor correction.
  package private(set) var containsWindowedMeasurement = false
  /// Whether this subtree's measurement consumed a measure-viewport hint:
  /// ``containsWindowedMeasurement``, or an exhaustive lazy stack or hosted
  /// collection that consulted a hint it could not window.
  /// Such a product is valid only for its hint, so no proposal-keyed reuse may
  /// serve it: a serve would skip the claim (STUI-1269).
  package private(set) var consumesMeasureViewport = false
  package private(set) var subtreeNodeCount: Int

  package init(
    viewNodeID: ViewNodeID? = nil,
    identity: Identity,
    proposal: ProposedSize,
    measuredSize: CellSize,
    childMeasurements: [MeasuredNode] = [],
    containerAllocationSnapshot: ContainerAllocationSnapshot? = nil,
    isEstimateDerived: Bool = false
  ) {
    self.viewNodeID = viewNodeID
    self.identity = identity
    self.proposal = proposal
    self.isEstimateDerived =
      isEstimateDerived || childMeasurements.contains { $0.isEstimateDerived }
    self.measuredSize = measuredSize
    self.childMeasurements = childMeasurements
    self.containerAllocationSnapshot = containerAllocationSnapshot
    subtreeNodeCount = 1
    recomputeSubtreeNodeCount()
  }

  package init(
    identity: Identity,
    proposal: ProposedSize,
    measuredSize: CellSize,
    childMeasurements: [MeasuredNode] = [],
    containerAllocationSnapshot: ContainerAllocationSnapshot? = nil,
    isEstimateDerived: Bool = false
  ) {
    self.viewNodeID = nil
    self.identity = identity
    self.proposal = proposal
    self.isEstimateDerived =
      isEstimateDerived || childMeasurements.contains { $0.isEstimateDerived }
    self.measuredSize = measuredSize
    self.childMeasurements = childMeasurements
    self.containerAllocationSnapshot = containerAllocationSnapshot
    subtreeNodeCount = 1
    recomputeSubtreeNodeCount()
  }

  private mutating func recomputeSubtreeNodeCount() {
    subtreeNodeCount = 1 + childMeasurements.reduce(0) { $0 + $1.subtreeNodeCount }
    containsWindowedMeasurement =
      containerAllocationSnapshot?.lazyStack?.measuredWindow != nil
      || containerAllocationSnapshot?.hostedCollection?.measuredWindow != nil
      || childMeasurements.contains { $0.containsWindowedMeasurement }
    consumesMeasureViewport =
      containsWindowedMeasurement
      || containerAllocationSnapshot?.lazyStack?.claimedHint != nil
      || containerAllocationSnapshot?.hostedCollection?.consumesMeasureViewport == true
      || childMeasurements.contains { $0.consumesMeasureViewport }
  }

  /// Explicit, iterative `==`.
  ///
  /// The synthesized conformance recursed through `childMeasurements`' array
  /// equality — invisible at the call site, and reached from the frame tail by
  /// `previousMeasured == measured` in `reusedPlacement`, on the same small
  /// worker stack that overflowed `isEquivalentForMeasurement` in production
  /// (45ffdc44). Same field set; conjunct order is not observable.
  ///
  /// `subtreeNodeCount` is compared first as an O(1) early-out the synthesized
  /// form could not have: it is maintained on every `childMeasurements` write,
  /// so unequal counts prove unequal subtrees without walking either.
  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.isEqual(to: rhs)
  }

  package func isEqual(
    to other: Self,
    recorder: RetainedValidationRecorder? = nil
  ) -> Bool {
    var work = RetainedValidationWork()
    guard let recorder else {
      // recursion-allowed: one-time dispatch to the generic iterative overload.
      return isEqual(to: other, mode: SkipComparisonWork.self, work: &work)
    }
    defer { recorder.merge(work) }
    // recursion-allowed: one-time dispatch to the generic iterative overload.
    return isEqual(to: other, mode: CountComparisonWork.self, work: &work)
  }

  private func isEqual<Mode: ComparisonWorkMode>(
    to other: Self,
    mode: Mode.Type,
    work: inout RetainedValidationWork
  ) -> Bool {
    let lhs = self
    let rhs = other
    var pending: [(Self, Self)] = [(lhs, rhs)]
    while let (lhs, rhs) = pending.popLast() {
      if Mode.isEnabled { work.measuredEqualityNodes += 1 }
      guard Self.haveEqualNodeFields(lhs, rhs) else { return false }
      for index in lhs.childMeasurements.indices.reversed() {
        pending.append((lhs.childMeasurements[index], rhs.childMeasurements[index]))
      }
    }
    return true
  }

  /// The retained index compares children separately so it can propagate a
  /// changed leaf to its ancestors without re-comparing the entire subtree.
  static func haveEqualNodeFields(_ lhs: Self, _ rhs: Self) -> Bool {
    guard
      lhs.subtreeNodeCount == rhs.subtreeNodeCount,
      lhs.isEstimateDerived == rhs.isEstimateDerived,
      lhs.viewNodeID == rhs.viewNodeID,
      lhs.identity == rhs.identity,
      lhs.proposal == rhs.proposal,
      lhs.measuredSize == rhs.measuredSize,
      lhs.containerAllocationSnapshot == rhs.containerAllocationSnapshot,
      lhs.childMeasurements.count == rhs.childMeasurements.count
    else {
      return false
    }
    return true
  }
}

extension MeasuredNode: DeeplyNestedValueTree {
  package var _treeChildren: [MeasuredNode] {
    get { childMeasurements }
    set { childMeasurements = newValue }
  }
}

/// Interface implemented by low-level custom layouts.

#if os(WASI)
  extension MeasuredNode: SegmentedTreeNode {
    package var unprotectedChildDepth: UInt8 { $childMeasurements }
  }
#endif
