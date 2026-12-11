import SwiftTUICore

/// Selects one declared tab and renders a terminal-native tab strip above the
/// active content.
public struct TabView<SelectionValue: Hashable, Content: View>: PrimitiveView,
  IterativeResolvableView
{
  public var selection: Binding<SelectionValue>
  private var content: Content
  private let authoringScope: AuthoringContext?

  public init(
    selection: Binding<SelectionValue>,
    @ViewBuilder content: () -> Content
  ) {
    self.selection = selection
    self.content = content()
    authoringScope = currentAuthoringContext()
  }

  package func makeResolveWork(
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return withDynamicPropertyUpdateScope(self, for: context) {
      resolvedNode(in: context).map { [$0] }
    }
  }
}

extension TabView {
  private struct AccessibilityTokens: Sendable {
    var next: UInt64 = 0
    var current: [TabDormantKey: UInt64] = [:]
    mutating func assign(_ options: [TabOption]) -> [UInt64] {
      var retained: [TabDormantKey: UInt64] = [:]
      let values = options.map { option in
        let value: UInt64
        if let existing = current[option.dormantKey] {
          value = existing
        } else {
          next += 1
          value = next
        }
        retained[option.dormantKey] = value
        return value
      }
      current = retained
      return values
    }
  }

  private struct TabOption: Sendable {
    var tag: SelectionTag
    var label: TabItemLabel
    var contentPayload: LazySubviewPayload?
    var tagOccurrence: Int

    var dormantKey: TabDormantKey {
      TabDormantKey(
        value: tag.identityValue,
        includeOptional: tag.includeOptional,
        occurrence: tagOccurrence
      )
    }
  }

  /// Environment-derived inputs, read once at the start of the resolve.
  private struct EnvironmentInputs {
    var styleEnvironment: StyleEnvironmentSnapshot
    var isFocused: Bool
    var showsFocusEffect: Bool
    var isEnabled: Bool
  }

  /// The declared options, which of them is selected, and the selected
  /// option's dormant-state bookkeeping.
  private struct ResolvedTabs {
    var options: [TabOption]
    /// Whether the options changed since the previous resolve.
    var optionsChurned: Bool
    var selectedIndex: Int?
    var selectedDormantKey: TabDormantKey?
    var dormantSelection: TabDormancy.Selection
    /// A divergence between the declared children and their paired payloads.
    var traversalDivergence: DeclaredChildTraversalDivergence?
    /// One issue per child excluded for having no structurally visible tag.
    var excludedIssues: [RuntimeIssue]
  }

  /// What the environment's tab style decided for this frame.
  private struct ResolvedStyle {
    var configuration: TabViewStyleConfiguration
    var presentation: TabViewStylePresentation
    /// The strip cursor, while the tab view holds focus.
    var focusedIndex: Int?
  }

  private func resolvedNode(
    in context: ResolveContext
  ) -> ResolveWork<ResolvedNode> {
    let inputs = EnvironmentInputs(
      styleEnvironment: context.environmentValues.styleEnvironmentSnapshot,
      isFocused:
        context.environmentValues.focusedIdentity(comparedAgainst: [context.identity])
        == context.identity,
      showsFocusEffect: context.environmentValues.isFocusEffectEnabled,
      isEnabled: context.environmentValues.isEnabled
    )
    let ownerNode = ViewNodeContext.current ?? context.viewGraph?.nodeForIdentity(context.identity)
    let tabs = resolvedTabs(ownerNode: ownerNode, in: context)
    let semanticTabs = accessibilityTabs(
      for: tabs.options, selectedIndex: tabs.selectedIndex, ownerNode: ownerNode, in: context)
    let focusedIndex = focusedTabIndex(
      among: tabs, isFocused: inputs.isFocused, ownerNode: ownerNode)
    let tabStyle = context.environmentValues.tabViewStyle
    let styleConfiguration = styleConfiguration(
      for: tabs, focusedIndex: focusedIndex, inputs: inputs, ownerNode: ownerNode, in: context)
    let style = ResolvedStyle(
      configuration: styleConfiguration,
      presentation: tabStyle.validatedPresentation(
        for: styleConfiguration,
        identity: context.identity
      ),
      focusedIndex: focusedIndex
    )
    resetDepartedOverflowMenu(for: style.presentation, ownerNode: ownerNode)
    declareFocusPresentationSlots(
      for: style.presentation, optionIndices: tabs.options.indices, in: context)
    if inputs.isEnabled {
      registerInteractions(
        for: tabs, presentation: style.presentation,
        accessibilityTargets: semanticTabs.map(\.identity), ownerNode: ownerNode, in: context)
    }

    let bodyConfiguration = bodyConfiguration(
      for: tabs, style: style, showsFocus: inputs.isFocused && inputs.showsFocusEffect,
      ownerNode: ownerNode, in: context)
    var tabBodyContext = context.child(component: .named("TabBody"))
    if tabs.optionsChurned || tabs.dormantSelection.restoreActiveContent != nil {
      // Options or style changed across a re-resolve. Force the style body to
      // recompute even if the TabView node reused across an `.id`-island seam,
      // so the rendered chrome (route/label bindings) follows the new options
      // instead of being served stale by value-blind retained reuse.
      tabBodyContext.withinChurnedSubtree = true
    }
    return tabStyle.resolveBody(
      configuration: bodyConfiguration,
      in: tabBodyContext
    ).map { child in
      node(hosting: child, tabs: tabs, semanticTabs: semanticTabs, in: context)
    }
  }

  /// Peeks the declared options, finds the selected one and prepares its
  /// dormant state.
  private func resolvedTabs(
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) -> ResolvedTabs {
    var traversalDivergence: DeclaredChildTraversalDivergence?
    var excludedIssues: [RuntimeIssue] = []
    let options = resolvedOptions(
      in: context.child(component: .named("TabOptions")),
      divergence: &traversalDivergence,
      excludedIssues: &excludedIssues
    )
    let optionsChurned = TabSelectionState.updateOptions(
      in: ownerNode, tags: options.map(\.tag), labels: options.map(\.label))
    let selectedIndex = selectedOptionIndex(among: options)
    let selectedDormantKey = selectedIndex.map { options[$0].dormantKey }
    let dormantSelection = TabDormancy.prepare(
      in: context, ownerNode: ownerNode,
      declaredDormantKeys: options.map(\.dormantKey), selectedDormantKey: selectedDormantKey)
    return ResolvedTabs(
      options: options,
      optionsChurned: optionsChurned,
      selectedIndex: selectedIndex,
      selectedDormantKey: selectedDormantKey,
      dormantSelection: dormantSelection,
      traversalDivergence: traversalDivergence,
      excludedIssues: excludedIssues
    )
  }

  /// The strip cursor while the tab view holds focus: the stored cursor when
  /// it still names an option, else the selected option.
  private func focusedTabIndex(
    among tabs: ResolvedTabs,
    isFocused: Bool,
    ownerNode: SwiftTUICore.ViewNode?
  ) -> Int? {
    guard isFocused else { return nil }
    return TabSelectionState.resolvedFocusedTabIndex(
      storedIndex: TabSelectionState.storedFocusedTabIndex(
        in: ownerNode, tags: tabs.options.map(\.tag)),
      selectedIndex: tabs.selectedIndex,
      optionCount: tabs.options.count
    )
  }

  /// Describes the options, selection and focus to the tab style.
  private func styleConfiguration(
    for tabs: ResolvedTabs,
    focusedIndex: Int?,
    inputs: EnvironmentInputs,
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) -> TabViewStyleConfiguration {
    TabViewStyleConfiguration(
      options: tabs.options.map { .init(label: $0.label) },
      selectedIndex: tabs.selectedIndex,
      focusedIndex: focusedIndex,
      isFocused: inputs.isFocused,
      showsFocusEffect: inputs.showsFocusEffect,
      styleEnvironment: inputs.styleEnvironment,
      availableWidth: tabViewAvailableWidth(in: context),
      isOverflowMenuExpanded: TabSelectionState.storedTabOverflowMenuExpanded(in: ownerNode)
    )
  }

  private func resetDepartedOverflowMenu(
    for presentation: TabViewStylePresentation,
    ownerNode: SwiftTUICore.ViewNode?
  ) {
    if presentation.overflowMenu == nil,
      TabSelectionState.storedTabOverflowMenuExpanded(in: ownerNode)
    {
      // The overflow surface departed (the options now fit, or were
      // removed): clear the expanded flag silently so a future overflow
      // surface starts collapsed instead of resurrecting this one. Nothing
      // rendered this frame reads the flag while no surface exists, so no
      // invalidation is owed.
      TabSelectionState.resetOverflow(in: ownerNode)
    }
  }

  private func registerInteractions(
    for tabs: ResolvedTabs,
    presentation: TabViewStylePresentation,
    accessibilityTargets: [Identity],
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) {
    let interactions = TabViewInteractions(
      context: context,
      binding: selection,
      ownerNode: ownerNode,
      // Input handlers capture tags only. Capturing the option array also owns
      // every deferred payload's authored State seeds through retained chrome.
      orderedTags: tabs.options.map(\.tag),
      selectedIndex: tabs.selectedIndex,
      presentation: presentation
    )
    let intake = HandlerDescriptorIntake(
      context: context,
      fallbackAuthoringScope: authoringScope
    )
    interactions.register(with: intake, accessibilityTargets: accessibilityTargets)
    if context.localPointerHandlerRegistry != nil {
      interactions.registerPointerRoutes(with: intake)
    }
  }

  /// What the style's body renders: the strip items, the overflow trigger and
  /// the selected option's deferred content.
  private func bodyConfiguration(
    for tabs: ResolvedTabs,
    style: ResolvedStyle,
    showsFocus: Bool,
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) -> TabViewStyleBodyConfiguration {
    let options = tabs.options
    let activeContentPayload =
      tabs.selectedIndex.flatMap { index in
        options.indices.contains(index) ? options[index].contentPayload : nil
      }
    let styleItems = options.indices.map { index in
      TabViewStyleItemConfiguration(
        index: index,
        label: options[index].label,
        isSelected: tabs.selectedIndex == index,
        isFocused: showsFocus && style.focusedIndex == index,
        controlIdentity: context.identity
      )
    }
    let overflowTrigger = style.presentation.overflowMenu.map { overflow in
      TabViewOverflowTriggerConfiguration(
        label: overflow.triggerLabel,
        isSelected: overflow.isTriggerSelected,
        isFocused: overflow.isTriggerFocused,
        isExpanded: overflow.isExpanded,
        overflowIndices: overflow.overflowIndices,
        leadingWidth: overflow.triggerLeadingWidth,
        controlIdentity: context.identity
      )
    }
    return TabViewStyleBodyConfiguration(
      styleConfiguration: style.configuration,
      presentation: style.presentation,
      items: styleItems,
      overflowTrigger: overflowTrigger,
      content: .init(
        payload: activeContentPayload,
        controlIdentity: context.identity,
        payloadEntityIdentity: tabs.dormantSelection.entityIdentity,
        payloadStructuralIdentity: tabs.dormantSelection.structuralIdentity,
        restoreActiveContent: tabs.dormantSelection.restoreActiveContent,
        dormantArchiveLocatorSink: TabDormancy.makeLocatorSink(
          ownerNode: ownerNode,
          key: tabs.selectedDormantKey
        )
      )
    )
  }

  /// Wraps the style's resolved body in the tab view's own node.
  private func node(
    hosting child: ResolvedNode,
    tabs: ResolvedTabs,
    semanticTabs: [AccessibilityTabMetadata],
    in context: ResolveContext
  ) -> ResolvedNode {
    var node = ResolvedNode(
      identity: context.identity,
      kind: .view(.tabView),
      children: [child],
      environmentSnapshot: context.environment,
      transactionSnapshot: context.transaction,
      semanticMetadata: tabViewSemanticMetadata()
    )
    var structure = AccessibilityStructure()
    structure.tabs = semanticTabs
    node.semanticMetadata.accessibilityStructure = structure
    if let dormantArchiveRefreshRequest = tabs.dormantSelection.refreshRequest {
      node.preferenceValues[DormantTabArchiveRefreshPreferenceKey.self] = [
        dormantArchiveRefreshRequest
      ]
    }
    reportOptionIssues(on: &node, tabs: tabs, in: context)
    return node
  }

  /// The option the bound selection names, else the first declared option.
  private func selectedOptionIndex(among options: [TabOption]) -> Int? {
    // An authored Binding(get:set:) may read the enclosing view's State.
    // Resolve that read in its authoring scope while retaining this tab's
    // reader attribution; the tab node does not own the enclosing State.
    let selectedValue = withAuthoringContext(authoringScope ?? currentAuthoringContext()) {
      selection.wrappedValue
    }
    return options.firstIndex { option in
      pickerSelectionMatches(option.tag, selection: selectedValue)
    }
      ?? options.indices.first
  }

  /// One assistive tab per option. Each tab's identity carries a token that
  /// stays with the option's tag across resolves, so reordering or removing
  /// options never hands one tab's assistive identity to another.
  private func accessibilityTabs(
    for options: [TabOption],
    selectedIndex: Int?,
    ownerNode: SwiftTUICore.ViewNode?,
    in context: ResolveContext
  ) -> [AccessibilityTabMetadata] {
    var semanticTokens =
      ownerNode?.stateSlot(
        ordinal: StateSlotOrdinals.tabAccessibilityTokens, seed: AccessibilityTokens())
      ?? AccessibilityTokens()
    let tokens = semanticTokens.assign(options)
    ownerNode?.setStateSlotSilently(
      ordinal: StateSlotOrdinals.tabAccessibilityTokens, value: semanticTokens)
    return options.indices.map { index in
      AccessibilityTabMetadata(
        identity: context.identity.child(.init(rawValue: "AccessibilityTab\(tokens[index])")),
        visualIdentity: tabItemIdentity(for: context.identity, index: index),
        label: options[index].label.displayText, selected: selectedIndex == index)
    }
  }

  /// Declares the strip item routes as focus-presentation *value-verified*
  /// slots.
  ///
  /// Their configurations carry every focus-derived input (`isFocused`), so
  /// on a focus/press move onto/off this control an item whose value compares
  /// `Equatable`-equal is provably unchanged and may memo-reuse instead of
  /// recomputing — while the flipped item's compare fails and recomputes.
  /// Mirrors the certified state-write cone
  /// (`stripFocusInvalidationIdentities`): visible items, the overflow
  /// trigger, and the expanded overflow items.
  private func declareFocusPresentationSlots(
    for presentation: TabViewStylePresentation,
    optionIndices: Range<Int>,
    in context: ResolveContext
  ) {
    guard let viewGraph = context.viewGraph else { return }
    for index in presentation.visibleOptionIndices
    where optionIndices.contains(index) {
      viewGraph.declareFocusPresentationValueVerifiedSlot(
        tabItemIdentity(for: context.identity, index: index),
        forControl: context.identity
      )
    }
    guard let overflow = presentation.overflowMenu else { return }
    viewGraph.declareFocusPresentationValueVerifiedSlot(
      tabOverflowTriggerIdentity(for: context.identity),
      forControl: context.identity
    )
    guard overflow.isExpanded else { return }
    for index in overflow.overflowIndices
    where optionIndices.contains(index) {
      viewGraph.declareFocusPresentationValueVerifiedSlot(
        tabOverflowItemIdentity(for: context.identity, index: index),
        forControl: context.identity
      )
    }
  }

  /// Reports what was wrong with the declared options on the resolved node:
  /// a traversal divergence, duplicate tags, and children excluded for
  /// having no structurally visible tag.
  private func reportOptionIssues(
    on node: inout ResolvedNode,
    tabs: ResolvedTabs,
    in context: ResolveContext
  ) {
    if let divergence = tabs.traversalDivergence {
      // Observability-first, like the F166 placement mismatch: a tab showing a
      // sibling's body is better reported than crashed, and the report names
      // the shape that produced it.
      node.mergeRuntimeIssues([
        divergence.runtimeIssue(container: "TabView", identity: context.identity)
      ])
    }
    let optionIssues =
      duplicateTagIssues(in: tabs.options, identity: context.identity) + tabs.excludedIssues
    guard !optionIssues.isEmpty else { return }
    for issue in node.mergeRuntimeIssues(optionIssues) {
      context.viewGraph?.recordFrameRuntimeIssue(issue)
    }
  }

  private func duplicateTagIssues(
    in options: [TabOption],
    identity: Identity
  ) -> [RuntimeIssue] {
    options.compactMap { option -> RuntimeIssue? in
      guard option.tagOccurrence > 0 else {
        return nil
      }
      return RuntimeIssue(
        severity: .warning,
        code: .Tab.duplicateTag,
        message:
          "TabView declared duplicate selection tag \(option.tag.identityComponent) "
          + "at occurrence \(option.tagOccurrence); dormant state is isolated by occurrence, "
          + "but unique stable tags are required for supported selection semantics.",
        identity: identity,
        source: "TabView"
      )
    }
  }

  private func resolvedOptions(
    in context: ResolveContext,
    divergence: inout DeclaredChildTraversalDivergence?,
    excludedIssues: inout [RuntimeIssue]
  ) -> [TabOption] {
    // Peek each declared child's metadata (tab label + tag) without resolving
    // it, and carry the deferred payload that will resolve it if selected.
    // Only the active tab's payload enters the resolve pipeline — inactive
    // tabs never call `beginEvaluation`, so their `.onAppear` / `.task`
    // handlers do not fire until selected.
    let declared = pairedLazyDeclaredChildren(
      from: content,
      in: context.child(component: .named("TabOptions")),
      kindName: .tab,
      debugName: "TabBody",
      lifecyclePolicy: .dormantStatePreserving
    )
    divergence = declared.divergence

    // Untagged children are dropped, but their declared position is not: the
    // payload was already paired by declared index, so a tagless child cannot
    // shift its siblings' content.
    var resolved: [TabOption] = []
    for (index, child) in declared.children.enumerated() {
      let entry = peekTabChildMetadata(from: child.view)
      guard let tag = entry.tag else {
        excludedIssues.append(
          RuntimeIssue(
            severity: .warning, code: .Tab.missingStructuralTag,
            message:
              "TabView excluded child \(index): its selection tag is not structurally visible. "
              + "Declare Tab directly in the builder, or attach .tag to the child wrapper.",
            identity: context.identity, source: "TabView"))
        continue
      }

      let occurrence = resolved.lazy.filter { $0.tag == tag }.count
      resolved.append(
        TabOption(
          tag: tag,
          label: entry.label ?? TabItemLabel("Tab \(index + 1)"),
          contentPayload: child.payload,
          tagOccurrence: occurrence
        )
      )
    }
    return resolved
  }

}

// Tab metadata peeking — `PeekedTabChildMetadata`, the `TabMetadataPeekingView`
// / `TabDeclarationView` protocols, and `peekTabChildMetadata` — lives in
// `TabMetadataPeeking.swift`.

@MainActor
private func tabViewAvailableWidth(
  in context: ResolveContext
) -> Int {
  let environmentWidth = max(
    0,
    context.environmentValues.terminalSize.width
      - context.environmentValues.safeAreaInsets.horizontal
  )
  let proposalWidth: Int? =
    if case .finite(let width) = context.effectiveProposal.width {
      max(0, width)
    } else {
      nil
    }

  return proposalWidth.map { min($0, environmentWidth) } ?? environmentWidth
}

private func tabViewSemanticMetadata() -> SemanticMetadata {
  // The root action is keyboard-only. Built-in and custom tab styles expose
  // pointer routes for tab labels and overflow controls; the root must not
  // turn active-tab background clicks into tab activations.
  .init(
    isFocusable: true,
    focusInteractions: .activate,
    participatesInPointerHitTesting: true,
    accessibilityRole: .tabView,
    explicitInteractionRect: CellRect(origin: .zero, size: .zero)
  )
}

// The tab metadata-peeking protocols and conformances live in
// `TabMetadataPeeking.swift`.
