extension LayoutEngine {
  package func measureIterative(
    _ resolved: ResolvedNode,
    proposal: ProposedSize,
    passContext: LayoutPassContext?,
    allowsRootReuse: Bool = true,
    grade: MeasurementGrade = .commit
  ) -> MeasuredNode {
    var work: [MeasurementWorkItem] = [
      allowsRootReuse
        ? .measure(resolved, proposal, grade) : .measureFresh(resolved, proposal, grade)
    ]
    var results: [MeasuredNode] = []
    var localMetrics = LayoutWorkMetrics()

    while let item = work.popLast() {
      localMetrics.measurementWorkStackSteps += 1

      // Two-level dispatch on purpose. This frame is live across every
      // custom-layout and hosted-collection re-entry (the author callback
      // calls `measure` on the native stack), and -Onone allocates every
      // case's pattern bindings statically, so one switch over all the
      // finish items cost about 50 KiB per nesting level (63 KiB under
      // AddressSanitizer) on the frame-tail worker. Only `.measure` and
      // `.measureFresh` can re-enter; the finish items run through
      // `finishMeasurementWorkItem`, whose frame is popped before the next
      // item, and the leaf finish every chain ends in has its own small
      // frame so the tip's peak is not every finish case's bindings
      // (STUI-1133).
      switch item {
      case .measure(let node, let proposal, let grade):
        scheduleMeasurement(
          of: node,
          proposal: proposal,
          allowsReuse: true,
          grade: grade,
          passContext: passContext,
          localMetrics: &localMetrics,
          work: &work,
          results: &results
        )
      case .measureFresh(let node, let proposal, let grade):
        scheduleMeasurement(
          of: node,
          proposal: proposal,
          allowsReuse: false,
          grade: grade,
          passContext: passContext,
          localMetrics: &localMetrics,
          work: &work,
          results: &results
        )
      case .finishNode:
        finishNodeWorkItem(item, passContext: passContext, results: &results)
      default:
        finishMeasurementWorkItem(
          item,
          passContext: passContext,
          localMetrics: &localMetrics,
          work: &work,
          results: &results
        )
      }
    }

    precondition(results.count == 1, "measurement work stack left \(results.count) roots")
    passContext?.updateWorkMetrics {
      $0.measurementWorkStackSteps += localMetrics.measurementWorkStackSteps
      $0.measuredNodesComputed += localMetrics.measuredNodesComputed
      $0.measuredNodesReused += localMetrics.measuredNodesReused
      $0.branching.merge(localMetrics.branching)
    }
    return results[0]
  }

  /// The `.finishNode` item: the leaf and built-in container finish that
  /// ends every chain. Its own frame keeps the tip's peak at this frame plus
  /// `makeMeasuredNode` rather than every finish case's bindings.
  private func finishNodeWorkItem(
    _ item: MeasurementWorkItem,
    passContext: LayoutPassContext?,
    results: inout [MeasuredNode]
  ) {
    guard
      case .finishNode(let node, let originalProposal, let effectiveProposal, let childCount) =
        item
    else {
      preconditionFailure("finishNodeWorkItem takes a .finishNode item")
    }
    let childMeasurements = popMeasurements(from: &results, count: childCount)
    results.append(
      makeMeasuredNode(
        for: node,
        originalProposal: originalProposal,
        effectiveProposal: effectiveProposal,
        childMeasurements: childMeasurements,
        selectedChildIndex: nil,
        passContext: passContext
      )
    )
  }

  /// Runs one remaining finish item of the measurement work stack: the cases
  /// that combine already-measured children or stage more work, none of
  /// which re-enters the engine on the native stack. Separate from
  /// `measureIterative` so their statically allocated bindings are not live
  /// across a custom-layout re-entry (see the dispatch there).
  private func finishMeasurementWorkItem(
    _ item: MeasurementWorkItem,
    passContext: LayoutPassContext?,
    localMetrics: inout LayoutWorkMetrics,
    work: inout [MeasurementWorkItem],
    results: inout [MeasuredNode]
  ) {
    switch item {
    case .measure, .measureFresh, .finishNode:
      preconditionFailure("dispatched by measureIterative")
    case .finishSafeAreaInsetAdornment(
      let node,
      let originalProposal,
      let effectiveProposal,
      let edge,
      let spacing,
      let safeArea,
      let grade
    ):
      finishSafeAreaInsetAdornmentMeasurement(
        node,
        originalProposal: originalProposal,
        effectiveProposal: effectiveProposal,
        edge: edge,
        spacing: spacing,
        safeArea: safeArea,
        grade: grade,
        localMetrics: &localMetrics,
        work: &work,
        results: &results
      )
    case .finishSafeAreaInset(
      let node,
      let originalProposal,
      let effectiveProposal,
      let insetMeasurement
    ):
      let baseMeasurement = popMeasurement(from: &results)
      results.append(
        makeMeasuredNode(
          for: node,
          originalProposal: originalProposal,
          effectiveProposal: effectiveProposal,
          childMeasurements: [baseMeasurement, insetMeasurement],
          selectedChildIndex: nil,
          passContext: passContext
        )
      )
    case .finishDecorationPrimary(
      let node,
      let originalProposal,
      let effectiveProposal,
      let primaryIndex,
      let grade
    ):
      let primaryMeasurement = popMeasurement(from: &results)
      let decorationProposal = ProposedSize(
        width: .finite(primaryMeasurement.measuredSize.width),
        height: .finite(primaryMeasurement.measuredSize.height)
      )
      let decorationIndices = node.children.indices.filter { $0 != primaryIndex }
      localMetrics.branching.builtinChildMeasureRequests += decorationIndices.count
      if grade == .probe {
        localMetrics.branching.builtinChildMeasureRequestsProbe += decorationIndices.count
      }
      work.append(
        .finishDecoration(
          node,
          originalProposal: originalProposal,
          effectiveProposal: effectiveProposal,
          primaryIndex: primaryIndex,
          primaryMeasurement: primaryMeasurement,
          decorationIndices: Array(decorationIndices)
        )
      )
      for index in decorationIndices.reversed() {
        work.append(.measure(node.children[index], decorationProposal, grade))
      }
    case .finishDecoration(
      let node,
      let originalProposal,
      let effectiveProposal,
      let primaryIndex,
      let primaryMeasurement,
      let decorationIndices
    ):
      finishDecorationMeasurement(
        node,
        originalProposal: originalProposal,
        effectiveProposal: effectiveProposal,
        primaryIndex: primaryIndex,
        primaryMeasurement: primaryMeasurement,
        decorationIndices: decorationIndices,
        passContext: passContext,
        results: &results
      )
    case .finishViewThatFitsChildren(
      let node,
      let originalProposal,
      let effectiveProposal,
      let axes,
      let childCount
    ):
      let childMeasurements = popMeasurements(from: &results, count: childCount)
      guard !node.children.isEmpty else {
        results.append(
          makeMeasuredNode(
            for: node,
            originalProposal: originalProposal,
            effectiveProposal: effectiveProposal,
            childMeasurements: childMeasurements,
            selectedChildIndex: nil,
            passContext: passContext
          )
        )
        break
      }

      let fitProbe = proposalByRelaxingAxes(effectiveProposal, axes: axes)
      localMetrics.branching.builtinChildMeasureRequests += 1
      localMetrics.branching.builtinChildMeasureRequestsProbe += 1
      work.append(
        .finishViewThatFitsProbe(
          node,
          originalProposal: originalProposal,
          effectiveProposal: effectiveProposal,
          axes: axes,
          childMeasurements: childMeasurements,
          probeIndex: 0
        )
      )
      work.append(.measure(node.children[0], fitProbe, .probe))
    case .finishViewThatFitsProbe(
      let node,
      let originalProposal,
      let effectiveProposal,
      let axes,
      let childMeasurements,
      let probeIndex
    ):
      let idealMeasurement = popMeasurement(from: &results)
      if fits(idealMeasurement.measuredSize, within: effectiveProposal, axes: axes)
        || probeIndex == node.children.indices.last
      {
        results.append(
          makeMeasuredNode(
            for: node,
            originalProposal: originalProposal,
            effectiveProposal: effectiveProposal,
            childMeasurements: childMeasurements,
            selectedChildIndex: probeIndex,
            issuedProposals: viewThatFitsIssuedProposalRecords(
              children: node.children,
              effectiveProposal: effectiveProposal,
              axes: axes,
              probedThrough: probeIndex
            ),
            passContext: passContext
          )
        )
      } else {
        let nextIndex = probeIndex + 1
        let fitProbe = proposalByRelaxingAxes(effectiveProposal, axes: axes)
        localMetrics.branching.builtinChildMeasureRequests += 1
        localMetrics.branching.builtinChildMeasureRequestsProbe += 1
        work.append(
          .finishViewThatFitsProbe(
            node,
            originalProposal: originalProposal,
            effectiveProposal: effectiveProposal,
            axes: axes,
            childMeasurements: childMeasurements,
            probeIndex: nextIndex
          )
        )
        work.append(.measure(node.children[nextIndex], fitProbe, .probe))
      }
    case .finishStackIdeal(
      let node,
      let originalProposal,
      let effectiveProposal,
      let children,
      let axis,
      let spacing,
      let childCount,
      let grade
    ):
      let idealMeasurements = popMeasurements(from: &results, count: childCount)
      scheduleStackAfterIdealMeasurements(
        node,
        originalProposal: originalProposal,
        effectiveProposal: effectiveProposal,
        children: children,
        axis: axis,
        spacing: spacing,
        idealMeasurements: idealMeasurements,
        grade: grade,
        passContext: passContext,
        localMetrics: &localMetrics,
        work: &work,
        results: &results
      )
    case .stackAllocateStep(
      let node,
      let originalProposal,
      let effectiveProposal,
      let children,
      let axis,
      let state
    ):
      let measurement = popMeasurement(from: &results)
      let childIndex = state.plan.order[state.position]
      state.measurements[childIndex] = measurement
      // Spacers never absorb their offer themselves — their committed
      // size is the allocated value (forced at completion), so charge
      // that; everyone else charges the actual measured response.
      let consumed =
        isStackSpacer(children[childIndex], axis: axis)
        ? state.allocatedMainSizes[childIndex]
        : mainDimension(of: measurement.measuredSize, for: axis)
      // A negative padding can make a child's response negative.
      state.remainingMain = max(
        0, SaturatingConversion.subtracting(state.remainingMain, consumed))
      state.position += 1
      continueStackAllocation(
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
    case .finishStackAllocationBatch(
      let node,
      let originalProposal,
      let effectiveProposal,
      let children,
      let axis,
      let state,
      let batchPositions
    ):
      // Batch consumption was charged at scheduling time (unbounded
      // children size exactly to their offer); only merge results.
      let batchMeasurements = popMeasurements(from: &results, count: batchPositions.count)
      for (offset, position) in batchPositions.enumerated() {
        state.measurements[state.plan.order[position]] = batchMeasurements[offset]
      }
      continueStackAllocation(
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
    case .finishStackReconciliation(
      let node,
      let originalProposal,
      let effectiveProposal,
      let children,
      let axis,
      var measurements,
      let replacementIndices
    ):
      let replacements = popMeasurements(from: &results, count: replacementIndices.count)
      let issuedProposals = stackReconciliationIssuedProposalRecords(
        children: children,
        axis: axis,
        effectiveProposal: effectiveProposal,
        preReconciliationMeasurements: measurements,
        replacementIndices: replacementIndices,
        replacements: replacements
      )
      for (index, measurement) in zip(replacementIndices, replacements) {
        var reconciled = measurement
        if isStackSpacer(children[index], axis: axis) {
          reconciled.measuredSize = settingMainDimension(
            of: reconciled.measuredSize, for: axis,
            to: mainDimension(of: measurements[index].measuredSize, for: axis))
        }
        measurements[index] = reconciled
      }
      results.append(
        makeMeasuredNode(
          for: node,
          originalProposal: originalProposal,
          effectiveProposal: effectiveProposal,
          childMeasurements: measurements,
          selectedChildIndex: nil,
          issuedProposals: issuedProposals,
          passContext: passContext
        )
      )
    case .finishCompositionalLazyStack(let context, let indices, let elements, let childCount):
      let measurements = popMeasurements(from: &results, count: childCount)
      finishCompositionalLazyStack(
        context: context, indices: indices, elements: elements,
        measurements: measurements, passContext: passContext, localMetrics: &localMetrics,
        work: &work, results: &results)
    case .finishLazyStackIdealEstimate(
      let node,
      let originalProposal,
      let effectiveProposal,
      let axis,
      let spacing,
      let count,
      let childCount
    ):
      let probes = popMeasurements(from: &results, count: childCount)
      let main = SaturatingConversion.adding(
        SaturatingConversion.sum(probes.map { mainDimension(of: $0.measuredSize, for: axis) }),
        SaturatingConversion.multiplying(max(0, childCount - 1), spacing))
      let cross = probes.reduce(0) { max($0, crossDimension(of: $1.measuredSize, for: axis)) }
      let probeMeasurement = MeasuredNode(
        identity: node.identity, proposal: originalProposal,
        measuredSize: axis == .vertical
          ? CellSize(width: cross, height: main)
          : CellSize(width: main, height: cross), childMeasurements: [])
      results.append(
        finishLazyStackIdealEstimate(
          node,
          originalProposal: originalProposal,
          effectiveProposal: effectiveProposal,
          axis: axis,
          spacing: spacing,
          count: count,
          probeMeasurement: probeMeasurement
        )
      )
    }
  }

  private func scheduleMeasurement(
    of node: ResolvedNode,
    proposal: ProposedSize,
    allowsReuse: Bool,
    grade: MeasurementGrade,
    passContext: LayoutPassContext?,
    localMetrics: inout LayoutWorkMetrics,
    work: inout [MeasurementWorkItem],
    results: inout [MeasuredNode]
  ) {
    let hasInvalidatedIndexedDescendant =
      allowsReuse
      && hasInvalidatedIndexedDescendant(
        for: node,
        passContext: passContext
      )

    if allowsReuse,
      let retained = reusedMeasurement(
        for: node,
        proposal: proposal,
        layoutReuse: passContext?.measureSessionForReuse,
        hasInvalidatedIndexedDescendant: hasInvalidatedIndexedDescendant,
        passContext: passContext
      )
    {
      localMetrics.measuredNodesReused += retained.subtreeNodeCount
      results.append(retained)
      return
    }

    if allowsReuse, !hasInvalidatedIndexedDescendant,
      let cached = cache?.lookup(
        resolved: node, proposal: proposal, recorder: passContext?.retainedValidationRecorder)
    {
      localMetrics.measuredNodesReused += cached.subtreeNodeCount
      results.append(cached)
      return
    }

    localMetrics.measuredNodesComputed += 1

    if let boundary = node.layoutRealizedContent {
      let measured = MeasuredNode(
        viewNodeID: node.viewNodeID,
        identity: node.identity,
        proposal: proposal,
        measuredSize: boundary.sizingPolicy.measuredSize(for: proposal),
        childMeasurements: [],
        containerAllocationSnapshot: nil
      )
      cache?.store(measured, for: node)
      results.append(measured)
      return
    }

    let effectiveProposal = proposalApplyingFixedSizeMetadata(
      node.layoutMetadata,
      to: proposal
    )

    if let windowed = windowedHostedCollectionMeasurement(
      for: node,
      originalProposal: proposal,
      effectiveProposal: effectiveProposal,
      passContext: passContext
    ) {
      results.append(windowed)
      return
    }

    // Branching-oracle counting (plan 2026-08-11-004 Stage 0) lives in a
    // helper on purpose: this function's frame is live across custom-layout
    // re-entry on the small frame-tail worker stack, and -Onone allocates
    // every inline temporary statically, so pattern-match copies here would
    // multiply by nesting depth. The helper's temporaries are transient.
    recordScheduledContainerComputation(for: node, grade: grade, into: &localMetrics)

    // The built-in arms only stage work items and are popped before the next
    // item; the custom arm is live across the author callback's re-entry.
    // Keeping them apart leaves only the custom arm's temporaries on the
    // re-entry chain (STUI-1133; see `measureIterative`).
    switch node.layoutBehavior {
    case .custom:
      scheduleCustomLayoutMeasurement(
        of: node,
        proposal: proposal,
        effectiveProposal: effectiveProposal,
        grade: grade,
        passContext: passContext,
        results: &results
      )
    case .intrinsic, .stack, .lazyStack, .overlay, .padding, .safeAreaIgnoring, .safeAreaInset,
      .border, .frame, .offset, .position, .flexibleFrame, .decoration, .viewThatFits:
      scheduleBuiltInMeasurement(
        of: node,
        proposal: proposal,
        effectiveProposal: effectiveProposal,
        grade: grade,
        passContext: passContext,
        localMetrics: &localMetrics,
        work: &work,
        results: &results
      )
    }
  }

  /// Stages a built-in layout's child measurements on the work stack. Never
  /// re-enters the engine, so its frame — every arm's temporaries, allocated
  /// statically at -Onone — is gone before the next work item runs.
  private func scheduleBuiltInMeasurement(
    of node: ResolvedNode,
    proposal: ProposedSize,
    effectiveProposal: ProposedSize,
    grade: MeasurementGrade,
    passContext: LayoutPassContext?,
    localMetrics: inout LayoutWorkMetrics,
    work: inout [MeasurementWorkItem],
    results: inout [MeasuredNode]
  ) {
    switch node.layoutBehavior {
    case .intrinsic, .overlay, .offset, .position:
      // Collections constrain their viewport, not the vertical extent of
      // authored rows and section chrome. Measuring eager children against
      // that viewport loses overflow before scroll geometry can account for it.
      var childProposal = effectiveProposal
      if case .intrinsic = node.layoutBehavior,
        node.semanticMetadata.hostedCollectionContainer != nil
      {
        childProposal.height = .unspecified
      }
      scheduleChildren(
        node.children,
        proposal: childProposal,
        grade: grade,
        finish: .finishNode(
          node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          childCount: node.children.count
        ),
        localMetrics: &localMetrics,
        work: &work
      )
    case .stack(let axis, let spacing, horizontalAlignment: _, verticalAlignment: _),
      .lazyStack(let axis, let spacing, horizontalAlignment: _, verticalAlignment: _):
      // Windowed lazy measurement (Stage 2.2): under a scroll-declared
      // measure viewport, an eligible indexed-source lazy stack realizes and
      // measures only the visible band — the exhaustive scheduling below
      // realizes EVERY element. Ineligible shapes fall through unchanged;
      // the band measures through the work stack (never native re-entry —
      // the frame-tail worker's stack is small).
      if case .lazyStack = node.layoutBehavior,
        scheduleWindowedLazyStackMeasurement(
          for: node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          grade: grade,
          passContext: passContext,
          localMetrics: &localMetrics,
          work: &work
        )
      {
        return
      }
      // Hintless ideal round of an indexed lazy stack (R4-C): serve the
      // offering estimate instead of realizing every element.
      if case .lazyStack = node.layoutBehavior,
        scheduleLazyStackIdealEstimate(
          for: node,
          grade: grade,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          passContext: passContext,
          localMetrics: &localMetrics,
          work: &work,
          results: &results
        )
      {
        return
      }
      scheduleExhaustiveStackMeasurement(
        for: node,
        originalProposal: proposal,
        effectiveProposal: effectiveProposal,
        axis: axis,
        spacing: spacing,
        grade: grade,
        localMetrics: &localMetrics,
        work: &work
      )
    case .padding(let insets):
      let childProposal = inset(effectiveProposal, by: insets)
      scheduleChildren(
        node.children,
        proposal: childProposal,
        grade: grade,
        finish: .finishNode(
          node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          childCount: node.children.count
        ),
        localMetrics: &localMetrics,
        work: &work
      )
    case .safeAreaIgnoring(let insets, _):
      let childProposal = outset(effectiveProposal, by: insets)
      scheduleChildren(
        node.children,
        proposal: childProposal,
        grade: grade,
        finish: .finishNode(
          node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          childCount: node.children.count
        ),
        localMetrics: &localMetrics,
        work: &work
      )
    case .safeAreaInset(let edge, _, let spacing, let safeArea):
      guard node.children.count >= 2 else {
        scheduleChildren(
          node.children,
          proposal: effectiveProposal,
          grade: grade,
          finish: .finishNode(
            node,
            originalProposal: proposal,
            effectiveProposal: effectiveProposal,
            childCount: node.children.count
          ),
          localMetrics: &localMetrics,
          work: &work
        )
        return
      }

      let insetProposal = safeAreaInsetAdornmentProposal(
        effectiveProposal,
        edge: edge
      )
      localMetrics.branching.builtinChildMeasureRequests += 1
      if grade == .probe {
        localMetrics.branching.builtinChildMeasureRequestsProbe += 1
      }
      work.append(
        .finishSafeAreaInsetAdornment(
          node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          edge: edge,
          spacing: spacing,
          safeArea: safeArea,
          grade: grade
        )
      )
      work.append(.measure(node.children[1], insetProposal, grade))
    case .border(let set, let placement, _, _, _, _, let sides):
      let insets = borderLayoutInsets(
        set: set,
        placement: placement,
        sides: sides
      )
      let childProposal = inset(effectiveProposal, by: insets)
      scheduleChildren(
        node.children,
        proposal: childProposal,
        grade: grade,
        finish: .finishNode(
          node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          childCount: node.children.count
        ),
        localMetrics: &localMetrics,
        work: &work
      )
    case .frame(let width, let height, _):
      let childProposal = ProposedSize(
        width: width.map(ProposedDimension.finite) ?? effectiveProposal.width,
        height: height.map(ProposedDimension.finite) ?? effectiveProposal.height
      )
      scheduleChildren(
        node.children,
        proposal: childProposal,
        grade: grade,
        finish: .finishNode(
          node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          childCount: node.children.count
        ),
        localMetrics: &localMetrics,
        work: &work
      )
    case .flexibleFrame(let minW, let idealW, let maxW, let minH, let idealH, let maxH, _):
      let childProposal = ProposedSize(
        width: flexibleFrameChildProposalDimension(
          proposal: effectiveProposal.width,
          min: minW,
          ideal: idealW,
          max: maxW
        ),
        height: flexibleFrameChildProposalDimension(
          proposal: effectiveProposal.height,
          min: minH,
          ideal: idealH,
          max: maxH
        )
      )
      scheduleChildren(
        node.children,
        proposal: childProposal,
        grade: grade,
        finish: .finishNode(
          node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          childCount: node.children.count
        ),
        localMetrics: &localMetrics,
        work: &work
      )
    case .decoration(let primaryIndex, _):
      guard node.children.indices.contains(primaryIndex) else {
        scheduleChildren(
          node.children,
          proposal: effectiveProposal,
          grade: grade,
          finish: .finishNode(
            node,
            originalProposal: proposal,
            effectiveProposal: effectiveProposal,
            childCount: node.children.count
          ),
          localMetrics: &localMetrics,
          work: &work
        )
        return
      }

      localMetrics.branching.builtinChildMeasureRequests += 1
      if grade == .probe {
        localMetrics.branching.builtinChildMeasureRequestsProbe += 1
      }
      work.append(
        .finishDecorationPrimary(
          node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          primaryIndex: primaryIndex,
          grade: grade
        )
      )
      work.append(.measure(node.children[primaryIndex], effectiveProposal, grade))
    case .viewThatFits(let axes):
      scheduleChildren(
        node.children,
        proposal: effectiveProposal,
        grade: grade,
        finish: .finishViewThatFitsChildren(
          node,
          originalProposal: proposal,
          effectiveProposal: effectiveProposal,
          axes: axes,
          childCount: node.children.count
        ),
        localMetrics: &localMetrics,
        work: &work
      )
    case .custom:
      preconditionFailure("custom layouts are scheduled by scheduleCustomLayoutMeasurement")
    }
  }

  /// Measures a custom layout: the pre-measure round and the author's
  /// `sizeThatFits` both re-enter the engine on the native stack, so this
  /// frame is live for the whole nested chain and holds only what that
  /// needs.
  private func scheduleCustomLayoutMeasurement(
    of node: ResolvedNode,
    proposal: ProposedSize,
    effectiveProposal: ProposedSize,
    grade: MeasurementGrade,
    passContext: LayoutPassContext?,
    results: inout [MeasuredNode]
  ) {
    guard case .custom(let token) = node.layoutBehavior,
      let handle = token as? CustomLayoutHandle
    else {
      preconditionFailure("LayoutBehavior.custom must carry a CustomLayoutHandle")
    }
    guard
      passContext?.enterCustomLayoutCompatibilityBoundary(
        identity: node.identity,
        debugName: handle.debugName,
        phase: .measurement
      ) ?? true
    else {
      results.append(
        MeasuredNode(
          viewNodeID: node.viewNodeID,
          identity: node.identity,
          proposal: proposal,
          measuredSize: .zero,
          childMeasurements: [],
          containerAllocationSnapshot: nil
        )
      )
      return
    }
    defer {
      passContext?.exitCustomLayoutCompatibilityBoundary()
    }
    // Author probes recorded during measureContainer land on this frame
    // and drain into the container's issued-proposal snapshot (plan
    // 2026-08-11-006 Stage 0). Popped before the boundary exit (defers
    // run LIFO).
    passContext?.pushIssuedProposalProbeFrame()
    defer {
      passContext?.popIssuedProposalProbeFrame()
    }

    // Sticky-downward grade across the native re-entry: the pre-measure's
    // `engine.measure` calls inherit this item's grade through the engine
    // value's default, so no ambient state crosses the worker offload.
    let childMeasurements = handle.preMeasureChildren(
      engine: withDefaultMeasurementGrade(grade),
      node: node,
      proposal: effectiveProposal,
      passContext: passContext
    )
    let measured = makeMeasuredNode(
      for: node,
      originalProposal: proposal,
      effectiveProposal: effectiveProposal,
      childMeasurements: childMeasurements,
      selectedChildIndex: nil,
      passContext: passContext
    )
    results.append(measured)
  }

  /// The `.finishSafeAreaInsetAdornment` case body, extracted so its inset
  /// math and work-item staging stay off `measureIterative`'s
  /// re-entry-live frame (-Onone allocates every case's temporaries
  /// statically; the frame-tail worker stack is small).
  private func finishSafeAreaInsetAdornmentMeasurement(
    _ node: ResolvedNode,
    originalProposal: ProposedSize,
    effectiveProposal: ProposedSize,
    edge: Edge,
    spacing: Int,
    safeArea: EdgeInsets,
    grade: MeasurementGrade,
    localMetrics: inout LayoutWorkMetrics,
    work: inout [MeasurementWorkItem],
    results: inout [MeasuredNode]
  ) {
    let insetMeasurement = popMeasurement(from: &results)
    let consumedInsets = safeAreaInsetConsumedInsets(
      edge: edge,
      contentSize: insetMeasurement.measuredSize,
      spacing: spacing,
      safeArea: safeArea
    )
    let baseProposal = inset(effectiveProposal, by: consumedInsets)
    localMetrics.branching.builtinChildMeasureRequests += 1
    if grade == .probe {
      localMetrics.branching.builtinChildMeasureRequestsProbe += 1
    }
    work.append(
      .finishSafeAreaInset(
        node,
        originalProposal: originalProposal,
        effectiveProposal: effectiveProposal,
        insetMeasurement: insetMeasurement
      )
    )
    work.append(.measure(node.children[0], baseProposal, grade))
  }

  /// The `.finishDecoration` case body, extracted for the same frame-size
  /// reason as `finishSafeAreaInsetAdornmentMeasurement`.
  private func finishDecorationMeasurement(
    _ node: ResolvedNode,
    originalProposal: ProposedSize,
    effectiveProposal: ProposedSize,
    primaryIndex: Int,
    primaryMeasurement: MeasuredNode,
    decorationIndices: [Int],
    passContext: LayoutPassContext?,
    results: inout [MeasuredNode]
  ) {
    let decorationMeasurements = popMeasurements(
      from: &results,
      count: decorationIndices.count
    )
    var measuredChildren = [MeasuredNode?](repeating: nil, count: node.children.count)
    measuredChildren[primaryIndex] = primaryMeasurement
    for (index, measurement) in zip(decorationIndices, decorationMeasurements) {
      measuredChildren[index] = measurement
    }
    results.append(
      makeMeasuredNode(
        for: node,
        originalProposal: originalProposal,
        effectiveProposal: effectiveProposal,
        childMeasurements: measuredChildren.compactMap { $0 },
        selectedChildIndex: nil,
        passContext: passContext
      )
    )
  }

  /// Branching-oracle counting (plan 2026-08-11-004 Stage 0): one container
  /// computation per non-served measure of a node that issues child
  /// requests, split built-in vs custom. Custom containers also count their
  /// pre-measure round (each child requested once at the container
  /// proposal); author probes count at their own issue site
  /// (`LayoutSubview.sizeThatFits`). Leaves appear in neither numerator nor
  /// denominator. Kept out of `scheduleMeasurement` so its enum and array
  /// temporaries stay off the re-entry-live frame.
  private func recordScheduledContainerComputation(
    for node: ResolvedNode,
    grade: MeasurementGrade,
    into localMetrics: inout LayoutWorkMetrics
  ) {
    switch node.layoutBehavior {
    case .custom:
      if !node.children.isEmpty {
        localMetrics.branching.customContainerMeasureComputations += 1
        localMetrics.branching.customChildMeasureRequests += node.children.count
        if grade == .probe {
          localMetrics.branching.customChildMeasureRequestsProbe += node.children.count
        }
      }
    case .intrinsic, .stack, .lazyStack, .overlay, .padding, .safeAreaIgnoring, .safeAreaInset,
      .border, .frame, .offset, .position, .flexibleFrame, .decoration, .viewThatFits:
      if !node.children.isEmpty || node.indexedChildSource != nil {
        localMetrics.branching.builtinContainerMeasureComputations += 1
      }
    }
  }
}
