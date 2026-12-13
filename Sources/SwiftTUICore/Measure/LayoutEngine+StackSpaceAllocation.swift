/// Sequential SwiftUI-parity stack main-axis allocation.
///
/// Children are offered space one at a time: priority groups descending
/// (children in lower-priority groups are guaranteed only their
/// structural minimums), and within a group in increasing estimated
/// flexibility so rigid children respond first and flexible children
/// absorb what remains before spacers. Every offer is re-measured and the child's
/// actual response feeds back into the remaining budget, so max caps,
/// `.fixedSize` subtrees, and estimate misses never strand space. A
/// trailing run of unbounded children gets balanced shares in two
/// batches, first content and then spacers. Each batch spreads its
/// remainder symmetrically.
struct StackSequentialAllocationPlan {
  /// Child indices in allocation order: priority descending, then
  /// estimated flexibility ascending, with spacers last at each priority.
  var order: [Int]
  /// Structural minimum main sizes, indexed by child.
  var minimums: [Int]
  /// Estimated maximum main sizes, indexed by child; `nil` = unbounded.
  var maximums: [Int?]
  /// Ideal-pass main sizes, indexed by child.
  var ideals: [Int]
  /// For each order position, the position one past the end of its
  /// priority group.
  var groupEndPositions: [Int]
  /// For each order position, the summed minimums of every child in
  /// lower-priority groups — space the current group must leave behind.
  var reservedLowerMinimums: [Int]
  /// For each order position, the summed ideal sizes of it and every
  /// later member of its priority group. While the available budget
  /// covers this, the group is in surplus and no member yields below
  /// its ideal (measure-time truncation makes under-offers lossy, so
  /// equal division must not undercut rigid children only to hand the
  /// slack to a more flexible sibling).
  var groupIdealSuffixes: [Int]
  /// Minimum space owed to this and later members of the same priority group.
  var groupMinimumSuffixes: [Int]
  /// For each order position, whether it and every later member of its
  /// group are unbounded (eligible for balanced batch allocation).
  var unboundedTailFromPosition: [Bool]
  /// The number of children other than along-axis spacers left in the
  /// group. They divide the budget beyond the spacer minimums in deficit
  /// and when they can expand without a bound.
  var contentCounts: [Int]
  /// For each order position, the summed minimums of the along-axis
  /// spacers from it to the group end.
  var spacerSuffixMinimums: [Int]
}

/// Sequential-allocation bookkeeping for one stack measure.
///
/// Deliberately a class: the state flows linearly through the measurement
/// work stack (exactly one work item references it at a time), but a popped
/// work item keeps its enum payload alive through the whole switch body — as
/// a struct, every per-child `measurements` write re-copied the O(n) arrays
/// through the multiply-referenced buffers, turning stack allocation into
/// O(n²) element copies per measure. Reference semantics make each step's
/// mutation in-place; `plan` is immutable after construction.
final class StackSequentialAllocationState {
  let plan: StackSequentialAllocationPlan
  /// The stack container's measurement grade: allocation offers are
  /// commit-grade sites, so each offer issues at exactly this grade
  /// (sticky-downward under a probe-graded container).
  let grade: MeasurementGrade
  /// Next order position to offer space to.
  var position: Int
  /// Main-axis cells not yet consumed by processed children.
  var remainingMain: Int
  /// Offered main sizes, indexed by child. Spacers commit to this value
  /// (their own measurement never absorbs the offer).
  var allocatedMainSizes: [Int]
  /// Collected allocation-pass measurements, indexed by child.
  var measurements: [MeasuredNode?]

  init(
    plan: StackSequentialAllocationPlan,
    grade: MeasurementGrade,
    position: Int,
    remainingMain: Int,
    allocatedMainSizes: [Int],
    measurements: [MeasuredNode?]
  ) {
    self.plan = plan
    self.grade = grade
    self.position = position
    self.remainingMain = remainingMain
    self.allocatedMainSizes = allocatedMainSizes
    self.measurements = measurements
  }
}

extension LayoutEngine {
  func makeStackAllocationPlan(
    children: [ResolvedNode],
    idealMeasurements: [MeasuredNode],
    axis: Axis
  ) -> StackSequentialAllocationPlan {
    let minimums = children.indices.map {
      minimumMainSize(
        for: children[$0],
        idealMeasurement: idealMeasurements[$0],
        axis: axis
      )
    }
    let maximums = children.indices.map {
      derivedMaximumMainSize(
        for: children[$0],
        idealMeasurement: idealMeasurements[$0],
        axis: axis
      )
    }
    let ideals = idealMeasurements.map {
      mainDimension(of: $0.measuredSize, for: axis)
    }
    let flexibilities: [Int?] = children.indices.map { index in
      maximums[index].map { max(0, SaturatingConversion.subtracting($0, minimums[index])) }
    }
    // An unknown custom response is not a promise to absorb its entire offer.
    // Measure it before proven absorbers so its unused share remains available.
    let needsResponse = children.indices.map {
      maximums[$0] == nil && stackAllocationNeedsMeasuredResponse(children[$0], axis: axis)
    }

    // Cross-axis and fixed spacers stay with the bounded children.
    let spacers = children.indices.map {
      maximums[$0] == nil && isStackSpacer(children[$0], axis: axis)
    }

    let order = children.indices.sorted { lhs, rhs in
      let leftPriority = children[lhs].containerLayoutPriority
      let rightPriority = children[rhs].containerLayoutPriority
      if leftPriority != rightPriority {
        return leftPriority > rightPriority
      }
      switch (flexibilities[lhs], flexibilities[rhs]) {
      case (.some(let left), .some(let right)) where left != right:
        return left < right
      case (.some, .none):
        return true
      case (.none, .some):
        return false
      case (.none, .none) where spacers[lhs] != spacers[rhs]:
        return !spacers[lhs]
      case (.none, .none) where needsResponse[lhs] != needsResponse[rhs]:
        return needsResponse[lhs]
      default:
        return lhs < rhs
      }
    }

    var groupEndPositions = [Int](repeating: order.count, count: order.count)
    var groupStart = 0
    while groupStart < order.count {
      let priority = children[order[groupStart]].containerLayoutPriority
      var groupEnd = groupStart
      while groupEnd < order.count,
        children[order[groupEnd]].containerLayoutPriority == priority
      {
        groupEnd += 1
      }
      for position in groupStart..<groupEnd {
        groupEndPositions[position] = groupEnd
      }
      groupStart = groupEnd
    }

    var suffixMinimums = [Int](repeating: 0, count: order.count + 1)
    for position in order.indices.reversed() {
      suffixMinimums[position] = SaturatingConversion.adding(
        suffixMinimums[position + 1], minimums[order[position]])
    }
    let reservedLowerMinimums = order.indices.map {
      suffixMinimums[groupEndPositions[$0]]
    }
    let groupMinimumSuffixes = order.indices.map {
      SaturatingConversion.subtracting(suffixMinimums[$0], suffixMinimums[groupEndPositions[$0]])
    }

    var suffixIdeals = [Int](repeating: 0, count: order.count + 1)
    for position in order.indices.reversed() {
      suffixIdeals[position] = SaturatingConversion.adding(
        suffixIdeals[position + 1], ideals[order[position]])
    }
    let groupIdealSuffixes = order.indices.map {
      SaturatingConversion.subtracting(suffixIdeals[$0], suffixIdeals[groupEndPositions[$0]])
    }

    var unboundedTailFromPosition = [Bool](repeating: false, count: order.count)
    for position in order.indices.reversed() {
      guard maximums[order[position]] == nil, !needsResponse[order[position]] else {
        continue
      }
      let next = position + 1
      unboundedTailFromPosition[position] =
        next == groupEndPositions[position] || unboundedTailFromPosition[next]
    }

    var contentCounts = [Int](repeating: 0, count: order.count)
    var spacerSuffixMinimums = [Int](repeating: 0, count: order.count)
    for position in order.indices.reversed() {
      let childIndex = order[position]
      let isAxisSpacer = spacers[childIndex]
      let next = position + 1
      let (nextClaimants, nextSpacerMinimums) =
        next < groupEndPositions[position]
        ? (contentCounts[next], spacerSuffixMinimums[next])
        : (0, 0)
      contentCounts[position] = nextClaimants + (isAxisSpacer ? 0 : 1)
      spacerSuffixMinimums[position] = SaturatingConversion.adding(
        nextSpacerMinimums, isAxisSpacer ? minimums[childIndex] : 0)
    }

    return StackSequentialAllocationPlan(
      order: order,
      minimums: minimums,
      maximums: maximums,
      ideals: ideals,
      groupEndPositions: groupEndPositions,
      reservedLowerMinimums: reservedLowerMinimums,
      groupIdealSuffixes: groupIdealSuffixes,
      groupMinimumSuffixes: groupMinimumSuffixes,
      unboundedTailFromPosition: unboundedTailFromPosition,
      contentCounts: contentCounts,
      spacerSuffixMinimums: spacerSuffixMinimums
    )
  }

  private func stackAllocationNeedsMeasuredResponse(_ node: ResolvedNode, axis: Axis) -> Bool {
    var work = [node]
    while let current = work.popLast() {
      if current.layoutRealizedContent != nil { return true }
      if case .custom = current.layoutBehavior { return true }
      if case .flexibleFrame(_, _, let maxW, _, _, let maxH, _) = current.layoutBehavior,
        case .infinity = axis == .horizontal ? maxW : maxH
      {
        continue
      }
      // Indexed rows have their own allocation product; inspecting their
      // content here must not realize an offscreen dataset.
      if current.usesIndexedChildSource { continue }
      work.append(contentsOf: current.children)
    }
    return false
  }

  /// Advances the sequential allocation: finishes the stack when every
  /// child has been offered space, batch-allocates a trailing unbounded
  /// run, or offers the next child its share and schedules its
  /// measurement followed by a `.stackAllocateStep` continuation.
  func continueStackAllocation(
    _ node: ResolvedNode,
    originalProposal: ProposedSize,
    effectiveProposal: ProposedSize,
    children: [ResolvedNode],
    axis: Axis,
    state: StackSequentialAllocationState,
    passContext: LayoutPassContext?,
    localMetrics: inout LayoutWorkMetrics,
    work: inout [MeasurementWorkItem],
    results: inout [MeasuredNode]
  ) {
    let plan = state.plan

    guard state.position < plan.order.count else {
      completeStackAllocation(
        node,
        originalProposal: originalProposal,
        effectiveProposal: effectiveProposal,
        children: children,
        axis: axis,
        state: state,
        passContext: passContext,
        localMetrics: &localMetrics,
        work: &work,
        results: &results
      )
      return
    }

    let position = state.position
    let cross = crossDimension(of: effectiveProposal, for: axis)
    let childIndex = plan.order[position]
    let available = max(
      0, SaturatingConversion.subtracting(state.remainingMain, plan.reservedLowerMinimums[position])
    )
    // SwiftUI gives List, Table, Color, GeometryReader and TextEditor
    // everything beyond a spacer's minimum, as it does for ScrollView on
    // its scrolling axis. A fitting SwiftTUI editor can still return less.
    // Keep unbounded content and spacers in separate batches even when
    // the content has zero ideal size. Spacers split the remainder.
    let contentCount = plan.contentCounts[position]
    let contentBudget = max(
      0, SaturatingConversion.subtracting(available, plan.spacerSuffixMinimums[position]))

    if plan.unboundedTailFromPosition[position] {
      let end = contentCount > 0 ? position + contentCount : plan.groupEndPositions[position]
      let run = position..<end
      let budget = contentCount > 0 ? contentBudget : available
      let runChildIndices = run.map { plan.order[$0] }
      let runIdealTotal = SaturatingConversion.sum(runChildIndices.lazy.map { plan.ideals[$0] })
      let targets: [Int]
      if budget >= runIdealTotal {
        // Surplus: equal division from zero (SwiftUI's treatment of
        // unbounded children), floored at each member's ideal so a
        // content-bearing member is never undercut.
        targets = surplusBatchTargets(
          available: budget,
          floors: runChildIndices.map { max(plan.minimums[$0], plan.ideals[$0]) }
        )
      } else {
        // Deficit: compress from ideals in proportion to what each
        // member can give up.
        targets = deficitBatchTargets(
          available: budget,
          ideals: runChildIndices.map { plan.ideals[$0] },
          minimums: runChildIndices.map { plan.minimums[$0] }
        )
      }

      // Unbounded children size exactly to their offer, so consumption
      // is known at scheduling time; the batch finish item only merges
      // measurements.
      var consumed = 0
      for (offset, runPosition) in run.enumerated() {
        let childIndex = plan.order[runPosition]
        state.allocatedMainSizes[childIndex] = targets[offset]
        consumed = SaturatingConversion.adding(consumed, targets[offset])
      }
      state.remainingMain = max(0, SaturatingConversion.subtracting(state.remainingMain, consumed))
      state.position = run.upperBound

      localMetrics.branching.builtinChildMeasureRequests += run.count
      if state.grade == .probe {
        localMetrics.branching.builtinChildMeasureRequestsProbe += run.count
      }
      work.append(
        .finishStackAllocationBatch(
          node,
          originalProposal: originalProposal,
          effectiveProposal: effectiveProposal,
          children: children,
          axis: axis,
          state: state,
          batchPositions: run
        )
      )
      for runPosition in run.reversed() {
        let childIndex = plan.order[runPosition]
        work.append(
          .measure(
            children[childIndex],
            stackProposal(
              axis: axis,
              main: .finite(state.allocatedMainSizes[childIndex]),
              cross: cross
            ),
            state.grade
          )
        )
      }
      return
    }

    let groupCountLeft = plan.groupEndPositions[position] - position
    let inSurplus = available >= plan.groupIdealSuffixes[position]
    // Round-half-up division: plain floor division would concentrate a
    // deficit's rounding loss on the earliest children (e.g. 4 cells
    // over 5 children offers the first child 0), while rounding keeps
    // per-step offers balanced; the response feedback absorbs any
    // cumulative drift on later children.
    // A flexible child with a measured response, like a ScrollView,
    // gets the same offer as the unbounded batch above.
    let share: Int
    if contentCount > 0 && (!inSurplus || plan.maximums[childIndex] == nil) {
      share = roundedHalfUpShare(of: contentBudget, among: contentCount)
    } else {
      share = roundedHalfUpShare(of: available, among: groupCountLeft)
    }
    // In surplus, no group member yields below its ideal: unlike
    // SwiftUI (where text responds larger than a lean offer), measure
    // here truncates, so an equal-division offer below a rigid child's
    // ideal would lose content only to hand the slack to a more
    // flexible sibling.
    let floorSize =
      inSurplus
      ? max(plan.minimums[childIndex], plan.ideals[childIndex])
      : plan.minimums[childIndex]
    var offer = max(share, floorSize)
    if !inSurplus {
      // Earlier flexible siblings cannot spend a later sibling's minimum.
      // Keep the current floor when the deficit itself is impossible, so
      // fitting the proposal never takes precedence over structural minima.
      let laterMinimums = SaturatingConversion.subtracting(
        plan.groupMinimumSuffixes[position], plan.minimums[childIndex])
      offer = min(offer, max(floorSize, SaturatingConversion.subtracting(available, laterMinimums)))
    }
    if let cap = plan.maximums[childIndex] {
      offer = min(offer, cap)
    }
    state.allocatedMainSizes[childIndex] = offer

    localMetrics.branching.builtinChildMeasureRequests += 1
    if state.grade == .probe {
      localMetrics.branching.builtinChildMeasureRequestsProbe += 1
    }
    work.append(
      .stackAllocateStep(
        node,
        originalProposal: originalProposal,
        effectiveProposal: effectiveProposal,
        children: children,
        axis: axis,
        state: state
      )
    )
    work.append(
      .measure(
        children[childIndex],
        stackProposal(axis: axis, main: .finite(offer), cross: cross),
        state.grade
      )
    )
  }

  func completeStackAllocation(
    _ node: ResolvedNode,
    originalProposal: ProposedSize,
    effectiveProposal: ProposedSize,
    children: [ResolvedNode],
    axis: Axis,
    state: StackSequentialAllocationState,
    passContext: LayoutPassContext?,
    localMetrics: inout LayoutWorkMetrics,
    work: inout [MeasurementWorkItem],
    results: inout [MeasuredNode]
  ) {
    var allocatedMeasurements = state.measurements.compactMap { $0 }
    precondition(
      allocatedMeasurements.count == children.count,
      "stack allocation completed with missing child measurements"
    )

    for index in children.indices where isStackSpacer(children[index], axis: axis) {
      allocatedMeasurements[index].measuredSize = settingMainDimension(
        of: allocatedMeasurements[index].measuredSize,
        for: axis,
        to: state.allocatedMainSizes[index]
      )
    }

    guard case .unspecified = crossDimension(of: effectiveProposal, for: axis) else {
      results.append(
        makeMeasuredNode(
          for: node,
          originalProposal: originalProposal,
          effectiveProposal: effectiveProposal,
          childMeasurements: allocatedMeasurements,
          selectedChildIndex: nil,
          issuedProposals: stackIssuedProposalRecords(
            children: children,
            axis: axis,
            effectiveProposal: effectiveProposal,
            finalMeasurements: allocatedMeasurements
          ),
          passContext: passContext
        )
      )
      return
    }

    scheduleStackCrossReconciliation(
      node,
      originalProposal: originalProposal,
      effectiveProposal: effectiveProposal,
      children: children,
      axis: axis,
      measurements: allocatedMeasurements,
      grade: state.grade,
      passContext: passContext,
      localMetrics: &localMetrics,
      work: &work,
      results: &results
    )
  }

  /// Equal division of `available` with balanced remainder placement,
  /// where no member drops below its floor. Members whose floor exceeds
  /// the equal share are pinned at their floor and the rest re-divide
  /// what remains (bounded fair share). Callers guarantee
  /// `available >= floors.reduce(0, +)`.
  private func surplusBatchTargets(
    available: Int,
    floors: [Int]
  ) -> [Int] {
    var targets = [Int?](repeating: nil, count: floors.count)

    while true {
      let freeOffsets = targets.indices.filter { targets[$0] == nil }
      guard !freeOffsets.isEmpty else {
        return targets.map { $0 ?? 0 }
      }
      let budget = SaturatingConversion.subtracting(
        available, SaturatingConversion.sum(targets.compactMap { $0 }))
      let base = budget / freeOffsets.count
      let pinned = freeOffsets.filter { floors[$0] > base }
      guard pinned.isEmpty else {
        for offset in pinned {
          targets[offset] = floors[offset]
        }
        continue
      }
      var shares = [Int](repeating: base, count: freeOffsets.count)
      for extra in evenlyDistributedOffsets(
        count: freeOffsets.count,
        picks: budget % freeOffsets.count
      ) {
        shares[extra] += 1
      }
      for (position, offset) in freeOffsets.enumerated() {
        targets[offset] = shares[position]
      }
      return targets.map { $0 ?? 0 }
    }
  }

  /// Compression from ideals in proportion to each member's give
  /// (ideal − minimum), with balanced remainder placement — the
  /// historical deficit distribution.
  private func deficitBatchTargets(
    available: Int,
    ideals: [Int],
    minimums: [Int]
  ) -> [Int] {
    let overflow = SaturatingConversion.subtracting(SaturatingConversion.sum(ideals), available)
    let compressibles = ideals.indices.map {
      max(0, SaturatingConversion.subtracting(ideals[$0], minimums[$0]))
    }
    let totalCompressible = SaturatingConversion.sum(compressibles)

    guard overflow < totalCompressible else {
      return minimums
    }

    var reductions = [Int](repeating: 0, count: ideals.count)
    var distributed = 0
    for offset in ideals.indices {
      // `overflow < totalCompressible`, so the quotient is at most the
      // member's give; the full-width product cannot overflow on the way.
      let reduction = SaturatingConversion.multiplied(
        overflow, by: compressibles[offset], dividedBy: totalCompressible)
      reductions[offset] = reduction
      distributed = SaturatingConversion.adding(distributed, reduction)
    }

    let remainder = SaturatingConversion.subtracting(overflow, distributed)
    if remainder > 0 {
      let eligibleOffsets = ideals.indices.filter {
        reductions[$0] < compressibles[$0]
      }
      for offset in evenlyDistributedOffsets(
        count: eligibleOffsets.count,
        picks: min(remainder, eligibleOffsets.count)
      ) {
        reductions[eligibleOffsets[offset]] += 1
      }
    }

    return ideals.indices.map {
      max(minimums[$0], SaturatingConversion.subtracting(ideals[$0], reductions[$0]))
    }
  }

  /// `amount / count` rounded half up, which is `(2 * amount + count) / (2 * count)`
  /// computed without doubling `amount`: that expression overflows once
  /// `amount` exceeds `Int.max / 2` (STUI-780). Equal to it for every
  /// non-negative `amount` it could compute.
  func roundedHalfUpShare(of amount: Int, among count: Int) -> Int {
    let (quotient, remainder) = amount.quotientAndRemainder(dividingBy: count)
    return remainder >= count - remainder ? quotient + 1 : quotient
  }

  package func evenlyDistributedOffsets(
    count: Int,
    picks: Int
  ) -> [Int] {
    guard count > 0, picks > 0 else {
      return []
    }

    return (0..<picks).map { pick in
      ((pick * 2 + 1) * count) / (picks * 2)
    }
  }
}
