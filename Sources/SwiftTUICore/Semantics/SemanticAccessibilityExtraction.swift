@_spi(Testing) import SwiftTUIPrimitives

package struct AccessibilityVisualLabelRoutes: Sendable {
  package var inferredRolesByTraversalOrdinal: [Int: AccessibilityRole] = [:]
  package var claimedVisualTraversalOrdinals: Set<Int> = []
}

struct TextInputAccessibilityEntry {
  let anchor: CellPoint
  let textInput: AccessibilityTextInput?
}

/// One stop of the emission walk: a placed node and what it inherits from
/// the nodes above it.
private struct EmissionFrame {
  var node: PlacedNode
  /// The nearest emitted ancestor, under which this node's own node hangs.
  var emittedParentIdentity: Identity?
  /// The row count of the enclosing list.
  var listCount: Int?
  /// Whether the enclosing collection is read-only.
  var collectionReadOnly: Bool?
  var language: String?
}

/// What the emission walk reads and never changes.
private struct EmissionInputs {
  var survey: AccessibilityNamingSurvey
  var focusIdentities: Set<Identity>
  /// The first focus route of each identity, matching focus traversal.
  var focusRoutes: [Identity: FocusRegion]
  var textInputEntries: [Identity: TextInputAccessibilityEntry]
}

private struct EmissionState {
  var nodes: [AccessibilityNode] = []
  /// For each expanded primitive's trigger, the container emitted for it.
  var expansionContentParents: [Identity: Identity] = [:]
  /// Where each disclosure content region sits in `nodes`.
  var disclosureRegionIndices: [Identity: Int] = [:]
  var disclosureRegionsByControl: [Identity: [Identity]] = [:]
  /// The disclosure triggers that still need their `controls` relationship.
  var disclosureTriggerIndices: [Int] = []
  var nextTraversalOrdinal = 0
  var stack: [EmissionFrame] = []
}

private struct AccessibilityEmission {
  var nodes: [AccessibilityNode]
  /// For each expanded primitive's trigger, the container emitted for it.
  var expansionContainers: [Identity: Identity]
}

extension SemanticExtractor {
  func accessibilityNodesAndVisualLabelRoutes(
    from root: PlacedNode,
    textInputViewports: [Identity: TextInputViewport] = [:],
    focusRegions: [FocusRegion],
    modalScopeIdentities: Set<Identity>? = nil
  ) -> (nodes: [AccessibilityNode], visualLabelRoutes: AccessibilityVisualLabelRoutes) {
    let focusIdentities = accessibilityFocusIdentities(from: focusRegions)
    let survey = accessibilityNamingSurvey(from: root, focusIdentities: focusIdentities)
    var emission = emittedAccessibilityNodes(
      from: root, textInputViewports: textInputViewports, survey: survey,
      focusRegions: focusRegions, focusIdentities: focusIdentities)
    emission.nodes = applyingAccessibilityStructure(
      to: emission.nodes, structures: survey.structures)
    // Apply authored child behavior to the whole primitive first. Afterwards
    // its surviving content moves outside the trigger's branch for valid button ARIA.
    reparentExpansionContent(in: &emission.nodes, containers: emission.expansionContainers)
    assignMenuCommandRoles(in: &emission.nodes)
    if let modalScopeIdentities {
      restrictToModalScope(modalScopeIdentities, nodes: &emission.nodes)
    }
    resolveAccessibilityReferences(in: &emission.nodes)
    return (emission.nodes, survey.visualLabelRoutes)
  }

  /// The emission pass: walks the placed tree parents-first and builds the
  /// accessibility node list from what the naming pass decided.
  private func emittedAccessibilityNodes(
    from root: PlacedNode,
    textInputViewports: [Identity: TextInputViewport],
    survey: AccessibilityNamingSurvey,
    focusRegions: [FocusRegion],
    focusIdentities: Set<Identity>
  ) -> AccessibilityEmission {
    // Keep the first route, matching focus traversal, and index once for all
    // rich-text segments rather than scanning every focus region per link.
    var focusRoutes: [Identity: FocusRegion] = [:]
    for region in focusRegions where focusRoutes[region.identity] == nil {
      focusRoutes[region.identity] = region
    }
    let inputs = EmissionInputs(
      survey: survey,
      focusIdentities: focusIdentities,
      focusRoutes: focusRoutes,
      textInputEntries: textInputAccessibilityEntries(
        from: root, textInputViewports: textInputViewports)
    )
    var state = EmissionState()
    state.stack.append(
      EmissionFrame(
        node: root, emittedParentIdentity: nil, listCount: nil, collectionReadOnly: nil,
        language: nil))
    while let frame = state.stack.popLast() {
      emitAccessibilityNodes(for: frame, inputs: inputs, state: &state)
    }
    for index in state.disclosureTriggerIndices {
      let controls = state.disclosureRegionsByControl[state.nodes[index].identity] ?? []
      state.nodes[index].properties = (state.nodes[index].properties ?? .init()).merging(
        .init(controls: controls))
    }
    return AccessibilityEmission(
      nodes: state.nodes, expansionContainers: state.expansionContentParents)
  }

  /// Emits everything one placed node publishes — its disclosure region, its
  /// collection item and its own node — then schedules its children.
  private func emitAccessibilityNodes(
    for frame: EmissionFrame,
    inputs: EmissionInputs,
    state: inout EmissionState
  ) {
    let node = frame.node
    let traversalOrdinal = state.nextTraversalOrdinal
    state.nextTraversalOrdinal += 1
    if node.isTransient || node.semanticMetadata.accessibilityHidden {
      return
    }

    let emits = inputs.survey.emittedSubtrees.contains(node.identity)
    // A structural wrapper can route content without emitting its own node.
    var childParentIdentity =
      node.semanticMetadata.accessibilityStructure?.parent
      ?? frame.emittedParentIdentity
    let language = node.semanticMetadata.accessibilityProperties?.language ?? frame.language
    if let region = emitDisclosureRegion(
      for: node, parentIdentity: childParentIdentity, language: frame.language, state: &state)
    {
      childParentIdentity = region
    }
    var listCount = frame.listCount
    let collectionReadOnly =
      node.semanticMetadata.hostedCollectionContainer != nil
      ? node.semanticMetadata.accessibilityProperties?.readOnly : frame.collectionReadOnly
    var emittedHostedOutlineItem = false
    if case .list(let payload) = node.drawPayload {
      listCount = payload.virtualRowCount ?? payload.items.filter { $0.kind == .row }.count
    }
    if emits,
      let item = listAccessibilityItem(
        for: node, parent: frame.emittedParentIdentity, count: listCount)
    {
      state.nodes.append(item)
      state.nodes.append(
        contentsOf: collectionSelectionNodes(
          for: node, parent: item.identity, readOnly: collectionReadOnly))
      childParentIdentity = item.identity
      // The collection already supplied this structural item and its level.
      // Re-emitting the outline row's listitem role would duplicate the item
      // and put a listitem directly inside another listitem without a list.
      emittedHostedOutlineItem = node.semanticMetadata.accessibilityRole == .custom("listitem")
    }
    if emits && !emittedHostedOutlineItem,
      emitOwnAccessibilityNode(
        for: node, traversalOrdinal: traversalOrdinal, parentIdentity: childParentIdentity,
        language: language, collectionReadOnly: collectionReadOnly, inputs: inputs,
        state: &state)
    {
      childParentIdentity = node.identity
    }

    for child in node.children.reversed() {
      state.stack.append(
        EmissionFrame(
          node: child, emittedParentIdentity: childParentIdentity, listCount: listCount,
          collectionReadOnly: collectionReadOnly, language: language))
    }
  }

  /// Emits the region of expanded disclosure content a node belongs to, or
  /// grows the region when an earlier placement already emitted it. Returns
  /// the region's identity, under which the node's subtree hangs, or `nil`
  /// when the node is not disclosure content.
  private func emitDisclosureRegion(
    for node: PlacedNode,
    parentIdentity: Identity?,
    language: String?,
    state: inout EmissionState
  ) -> Identity? {
    guard let content = node.semanticMetadata.accessibilityStructure?.disclosureContent else {
      return nil
    }
    let identity = content.identity.strippingEntityOccurrences
    if let index = state.disclosureRegionIndices[identity] {
      state.nodes[index].rect = state.nodes[index].rect.union(semanticBounds(for: node))
    } else {
      let owner = content.controlIdentity.strippingEntityOccurrences
      var region = AccessibilityNode(
        identity: identity, parentIdentity: parentIdentity?.strippingEntityOccurrences,
        rect: semanticBounds(for: node), role: .region)
      region.isEnabled = content.isEnabled
      region.properties = .init(language: language, labelledBy: [owner])
      state.disclosureRegionIndices[identity] = state.nodes.count
      state.disclosureRegionsByControl[owner, default: []].append(identity)
      state.nodes.append(region)
    }
    return identity
  }

  /// Emits a node's own accessibility node together with the synthetic nodes
  /// that belong with it: expansion container, collection navigation, tabs,
  /// inline text and links, table headers and row selection. Returns whether
  /// the node published one.
  private func emitOwnAccessibilityNode(
    for node: PlacedNode,
    traversalOrdinal: Int,
    parentIdentity: Identity?,
    language: String?,
    collectionReadOnly: Bool?,
    inputs: EmissionInputs,
    state: inout EmissionState
  ) -> Bool {
    let textRoute = inputs.survey.textRoutes[traversalOrdinal] ?? .independent
    let hasEmittedChild = accessibilityHasEmittedChild(
      for: node,
      emittedSubtrees: inputs.survey.emittedSubtrees
    )
    guard
      var accessibilityNode = accessibilityNode(
        for: node,
        parentIdentity: parentIdentity,
        hasEmittedChild: hasEmittedChild,
        focusIdentities: inputs.focusIdentities,
        textInputEntries: inputs.textInputEntries,
        inferredVisualRole:
          inputs.survey.visualLabelRoutes.inferredRolesByTraversalOrdinal[traversalOrdinal],
        authoredLabel: inputs.survey.authoredLabels[traversalOrdinal],
        authoredValue: inputs.survey.authoredValues[traversalOrdinal],
        textRoute: textRoute
      )
    else { return false }
    applyTextProperties(
      to: &accessibilityNode, for: node, language: language, textRoute: textRoute)
    let inlineNodes = inlineAccessibilityNodes(
      for: node, parent: accessibilityNode, focusRoutes: inputs.focusRoutes,
      textRoute: textRoute)
    if !inlineNodes.isEmpty { accessibilityNode.label = nil }
    if node.semanticMetadata.accessibilityStructure?.tabs != nil,
      accessibilityNode.role == .tabView
    {
      accessibilityNode.role = .group
    }
    let expansionNodes = expansionAccessibilityNodes(for: node, original: accessibilityNode)
    if let expansion = node.semanticMetadata.accessibilityStructure?.expansion,
      expansion.popup != .menu, expansion.expanded,
      accessibilityNode.properties?.controls == nil
    {
      // Regions are discovered at their visible slot placements. Authored
      // controls overrides still win, and final reference resolution drops
      // regions consumed by grouping or excluded by modal presentation.
      state.disclosureTriggerIndices.append(state.nodes.count + 1)
    }
    let isTableRow =
      if case .tableRow = node.semanticMetadata.hostedCollectionItem?.role { true } else { false }
    if isTableRow {
      installCollectionReview(on: &accessibilityNode, for: node)
    }
    state.nodes.append(contentsOf: expansionNodes ?? [accessibilityNode])
    state.nodes.append(
      contentsOf: collectionNavigationNodes(for: node, parent: accessibilityNode))
    state.nodes.append(contentsOf: tabAccessibilityNodes(for: node, parent: accessibilityNode))
    state.nodes.append(contentsOf: inlineNodes)
    state.nodes.append(
      contentsOf: tableAccessibilityHeaders(for: node, parent: accessibilityNode))
    if isTableRow {
      state.nodes.append(
        contentsOf: collectionSelectionNodes(
          for: node, parent: accessibilityNode.identity, readOnly: collectionReadOnly))
    }
    if let container = expansionNodes?.first {
      state.expansionContentParents[accessibilityNode.identity] = container.identity
    }
    return true
  }

  /// Completes a node's text properties: the language it inherits, and the
  /// text kind of independent source text.
  private func applyTextProperties(
    to accessibilityNode: inout AccessibilityNode,
    for node: PlacedNode,
    language: String?,
    textRoute: AccessibilityTextRoute
  ) {
    if let language, accessibilityNode.properties?.language == nil {
      accessibilityNode.properties = (accessibilityNode.properties ?? .init()).merging(
        .init(language: language))
    }
    // Independent source text has real text content in semantic hosts.
    // Authored group names and primitive labels remain names; ordinary
    // Text does not acquire an inferred paragraph boundary.
    if textRoute == .independent,
      node.semanticMetadata.accessibilityRole == nil,
      node.semanticMetadata.accessibilityLabel == nil,
      accessibilityTextLabel(from: node.drawPayload) != nil,
      accessibilityNode.properties?.textKind == nil
    {
      accessibilityNode.properties = (accessibilityNode.properties ?? .init()).merging(
        .init(textKind: node.semanticMetadata.isParagraph ? .paragraph : .plain))
    }
  }

  /// Rich text contributes prose and links once, in authored run order. Links
  /// reuse the primitive's existing placed focus routes and open-link handlers.
  private func inlineAccessibilityNodes(
    for node: PlacedNode, parent: AccessibilityNode, focusRoutes: [Identity: FocusRegion],
    textRoute: AccessibilityTextRoute
  ) -> [AccessibilityNode] {
    guard textRoute == .independent,
      node.semanticMetadata.accessibilityLabel == nil,
      node.semanticMetadata.accessibilityControl == nil,
      case .richText(let payload) = node.drawPayload,
      payload.runs.contains(where: { $0.linkIdentifier != nil })
    else { return [] }
    var segments: [(id: String?, destination: LinkDestination?, text: String, opensLink: Bool)] = []
    for run in payload.runs {
      if let last = segments.indices.last, segments[last].id == run.linkIdentifier {
        segments[last].text += run.text
      } else {
        segments.append((run.linkIdentifier, run.destination, run.text, run.opensLinkInHost))
      }
    }
    return segments.enumerated().compactMap { index, segment -> AccessibilityNode? in
      guard !segment.text.allSatisfy(\.isWhitespace) else { return nil }
      let identity =
        segment.id.map { inlineLinkIdentity(parent: node.identity, identifier: $0) }
        ?? node.identity.child(.indexed("AccessibilityText", index: index))
      let route = segment.id == nil ? nil : focusRoutes[identity]
      var child = AccessibilityNode(
        viewNodeID: segment.id == nil ? nil : node.viewNodeID,
        identity: identity.strippingEntityOccurrences, parentIdentity: parent.identity,
        rect: route?.rect ?? parent.rect, role: segment.id == nil ? .group : .link,
        label: segment.text)
      child.isEnabled = parent.isEnabled
      child.properties = AccessibilityProperties(
        readOnly: parent.properties?.readOnly, language: parent.properties?.language,
        textKind: segment.id == nil ? .plain : nil)
      if let destination = segment.destination, segment.id != nil {
        child.control = .init(
          actions: [.focus, .activate], value: .text(destination.rawValue),
          opensLink: segment.opensLink)
        if let owner = node.viewNodeID {
          child.typedActionTarget = .node(owner: owner, identity: identity)
          child.actionIdentity = identity
        }
      }
      return child
    }
  }

  func accessibilityWarnings(
    from root: PlacedNode,
    visualLabelRoutes: AccessibilityVisualLabelRoutes
  ) -> [AccessibilityWarning] {
    var warnings: [AccessibilityWarning] = []
    var nextTraversalOrdinal = 0
    var stack = [root]

    while let node = stack.popLast() {
      let traversalOrdinal = nextTraversalOrdinal
      nextTraversalOrdinal += 1
      if node.isTransient || node.semanticMetadata.accessibilityHidden {
        continue
      }

      if let visualContent = node.semanticMetadata.accessibilityVisualContent,
        accessibilityVisualContentIsUnlabeled(node),
        !visualLabelRoutes.claimedVisualTraversalOrdinals.contains(traversalOrdinal)
      {
        warnings.append(
          AccessibilityWarning(
            identity: node.identity,
            kind: visualContent.kind,
            message:
              "\(visualContent.kind) omitted from accessibility output; add accessibilityLabel(...) for a simple description, accessibilityRepresentation { ... } for data and operations, or accessibilityHidden(true) for decoration."
          )
        )
      }

      for child in node.children.reversed() {
        stack.append(child)
      }
    }

    return warnings
  }

  private func accessibilityFocusIdentities(
    from focusRegions: [FocusRegion]
  ) -> Set<Identity> {
    var identities: Set<Identity> = []
    for region in focusRegions {
      identities.insert(region.identity)
      for scopeIdentity in region.scopePath {
        identities.insert(scopeIdentity)
      }
    }
    return identities
  }

  func accessibilityHasEmittedChild(
    for node: PlacedNode,
    emittedSubtrees: Set<Identity>
  ) -> Bool {
    node.children.contains { !$0.isTransient && emittedSubtrees.contains($0.identity) }
  }

  func accessibilitySelfIsRelevant(
    _ node: PlacedNode,
    focusIdentities: Set<Identity>,
    textInputEntries: [Identity: TextInputAccessibilityEntry] = [:],
    textRoute: AccessibilityTextRoute = .independent
  ) -> Bool {
    if textRoute == .primitiveOwned || accessibilityVisualContentIsUnlabeled(node) {
      return false
    }

    return node.semanticMetadata.accessibilityRole != nil
      || node.semanticMetadata.accessibilityControl != nil
      || node.semanticMetadata.accessibilityStructure?.children != nil
      || node.semanticMetadata.accessibilityLabel != nil
      || node.semanticMetadata.usesAuthoredAccessibilityLabel
      || (textRoute == .independent
        && hasNonEmptyAccessibilityLabel(accessibilityTextLabel(from: node.drawPayload)))
      || node.semanticMetadata.accessibilityProperties != nil
      || node.semanticMetadata.accessibilityHint != nil
      || node.semanticMetadata.accessibilityLiveRegion != nil
      || node.semanticMetadata.accessibilityCursorAnchor != nil
      || textInputEntries[node.identity] != nil
      || focusIdentities.contains(node.identity)
  }

  private func accessibilityNode(
    for node: PlacedNode,
    parentIdentity: Identity?,
    hasEmittedChild: Bool,
    focusIdentities: Set<Identity>,
    textInputEntries: [Identity: TextInputAccessibilityEntry],
    inferredVisualRole: AccessibilityRole?,
    authoredLabel: String?,
    authoredValue: String?,
    textRoute: AccessibilityTextRoute
  ) -> AccessibilityNode? {
    let selfIsRelevant = accessibilitySelfIsRelevant(
      node,
      focusIdentities: focusIdentities,
      textInputEntries: textInputEntries,
      textRoute: textRoute
    )
    guard
      let role = accessibilityRole(
        for: node,
        isRelevant: selfIsRelevant,
        hasEmittedChild: hasEmittedChild,
        inferredVisualRole: inferredVisualRole
      )
    else {
      return nil
    }

    let isPrimitiveOwned = textRoute == .primitiveOwned
    // An explicitly named container replaces only automatic descendant text.
    // Existing explicit child names/roles/hints still form independent items.
    let infersTextLabel =
      textRoute == .independent || (!isPrimitiveOwned && selfIsRelevant)
    var result = AccessibilityNode(
      // Static reading items have no retained owner. Allocation IDs differ
      // between fresh and retained graphs; controls and live regions need
      // them for stale-target rejection and per-owner attribution.
      viewNodeID: node.semanticMetadata.accessibilityControl != nil
        || node.semanticMetadata.accessibilityLiveRegion != nil ? node.viewNodeID : nil,
      // Reported identity is occurrence-free: duplicate siblings compare
      // equal, as authored, and owner attribution rides `viewNodeID`.
      // Internal lookups (cursor anchors, focus relevance) stay on the raw
      // occurrence-qualified identity.
      identity: node.identity.strippingEntityOccurrences,
      parentIdentity: node.semanticMetadata.accessibilityStructure?.parent?
        .strippingEntityOccurrences
        ?? parentIdentity?.strippingEntityOccurrences,
      rect: semanticBounds(for: node),
      role: role,
      label: isPrimitiveOwned
        ? nil
        : node.semanticMetadata.accessibilityLabel ?? authoredLabel
          ?? accessibilityLabel(for: node, role: role, infersTextLabel: infersTextLabel),
      hint: isPrimitiveOwned ? nil : node.semanticMetadata.accessibilityHint,
      // Hidden subtrees were already pruned. A hidden label decoration must
      // not hide its visible control (or ancestors) in the browser.
      hidden: false,
      liveRegion: isPrimitiveOwned ? nil : node.semanticMetadata.accessibilityLiveRegion,
      cursorAnchor: textInputEntries[node.identity]?.anchor
        ?? accessibilityCursorAnchor(for: node)
    )
    if node.identity != result.identity { result.occurrenceIdentity = node.identity }
    result.textInput = role == .secureField ? nil : textInputEntries[node.identity]?.textInput
    result.properties =
      isPrimitiveOwned ? nil : node.semanticMetadata.accessibilityProperties
    if !isPrimitiveOwned, let authoredValue {
      let valueProperties = AccessibilityProperties(valueDescription: authoredValue)
      result.properties = result.properties.map { valueProperties.merging($0) } ?? valueProperties
    }
    result.navigationCategories =
      node.semanticMetadata.accessibilityStructure?.navigationCategories ?? []
    result.control = node.semanticMetadata.accessibilityControl
    if result.control?.selection?.pattern == .menu,
      let trigger = accessibilityRouteRects(
        for: node, tokens: [pickerTriggerIdentity(for: node.identity): "trigger"])["trigger"]
    {
      // The native popup owns its option geometry. Its closed control must
      // stay on the placed trigger even when terminal focus expands the
      // painted menu beneath it; the whole container includes unrelated rows.
      result.rect = trigger
    }
    if let selection = result.control?.selection,
      selection.pattern == .radioGroup || selection.pattern == .segmented
    {
      result.selectionOptionRects = accessibilitySelectionOptionRects(
        for: node, selection: selection)
    }
    result.isEnabled = node.environmentSnapshot.style.isEnabled
    if let owner = node.viewNodeID, result.control != nil {
      result.typedActionTarget = .node(owner: owner, identity: node.identity)
      result.actionIdentity = node.identity
    }
    return result
  }

  private func accessibilitySelectionOptionRects(
    for owner: PlacedNode, selection: AccessibilitySelection
  ) -> [String: CellRect] {
    let tokens = Dictionary(
      uniqueKeysWithValues: selection.options.enumerated().map {
        (pickerOptionIdentity(for: owner.identity, index: $0.offset), $0.element.id)
      })
    return accessibilityRouteRects(for: owner, tokens: tokens)
  }

  private func accessibilityRouteRects(
    for owner: PlacedNode, tokens: [Identity: String]
  ) -> [String: CellRect] {
    var result: [String: CellRect] = [:]
    var stack: [(PlacedNode, CellRect?)] = [(owner, nil)]
    while let (node, inheritedClip) = stack.popLast() {
      if node.isTransient || node.semanticMetadata.accessibilityHidden { continue }
      var clip = inheritedClip
      if let next = node.clipBounds {
        if let previous = clip {
          guard let combined = previous.intersection(next) else { continue }
          clip = combined
        } else {
          clip = next
        }
      }
      if let token = tokens[node.semanticMetadata.explicitRouteIdentity ?? node.identity],
        result[token] == nil
      {
        let bounds = semanticBounds(for: node)
        let visibleBounds: CellRect? = if let clip { bounds.intersection(clip) } else { bounds }
        if let bounds = visibleBounds, !bounds.isEmpty {
          result[token] = bounds
        }
      }
      if let viewport = node.scrollViewportRect {
        if let previous = clip {
          guard let combined = previous.intersection(viewport) else { continue }
          clip = combined
        } else {
          clip = viewport
        }
      }
      for child in node.children.reversed() { stack.append((child, clip)) }
    }
    return result
  }

  private func textInputAccessibilityEntries(
    from root: PlacedNode, textInputViewports: [Identity: TextInputViewport]
  ) -> [Identity: TextInputAccessibilityEntry] {
    var anchors: [Identity: TextInputAccessibilityEntry] = [:]
    var stack = [root]

    while let node = stack.popLast() {
      if node.isTransient || node.semanticMetadata.accessibilityHidden {
        continue
      }

      if let route = node.semanticMetadata.textInputAccessibilityCursorAnchor {
        let bounds = semanticBounds(for: node)
        if let presentation = node.layoutMetadata.textInputPresentation {
          let viewport =
            textInputViewports[route.ownerIdentity]
            ?? .init(viewportRect: bounds, contentBounds: bounds)
          anchors[route.ownerIdentity] = placedTextInput(
            presentation, viewport: viewport, exposesSource: route.text != nil)
          continue
        }
        let anchor = route.anchor
        anchors[route.ownerIdentity] = TextInputAccessibilityEntry(
          anchor: CellPoint(x: bounds.origin.x + anchor.x, y: bounds.origin.y + anchor.y),
          textInput: route.text.map(accessibilityTextInput)
        )
      }

      for child in node.children.reversed() {
        stack.append(child)
      }
    }

    return anchors
  }

  private func accessibilityRole(
    for node: PlacedNode,
    isRelevant: Bool,
    hasEmittedChild: Bool,
    inferredVisualRole: AccessibilityRole?
  ) -> AccessibilityRole? {
    if isRelevant, let role = node.semanticMetadata.accessibilityRole {
      return role
    }
    if isRelevant, let inferredVisualRole {
      return inferredVisualRole
    }
    if isRelevant || hasEmittedChild {
      return .group
    }
    return nil
  }

  private func accessibilityLabel(
    for node: PlacedNode,
    role: AccessibilityRole,
    infersTextLabel: Bool
  ) -> String? {
    if let label = node.semanticMetadata.accessibilityLabel {
      return label
    }
    if infersTextLabel, accessibilityRoleInfersTextLabel(role),
      let textLabel = accessibilityTextLabel(from: node.drawPayload)
    {
      return textLabel
    }
    if accessibilityRoleInfersTabLabel(role),
      let tabLabel = node.semanticMetadata.tabItemLabel
    {
      return tabLabel.title
    }
    return nil
  }

  private func accessibilityRoleInfersTextLabel(
    _ role: AccessibilityRole
  ) -> Bool {
    switch role {
    case .group, .button, .link, .tab, .menuItem, .heading, .status:
      true
    default:
      false
    }
  }

  private func accessibilityRoleInfersTabLabel(
    _ role: AccessibilityRole
  ) -> Bool {
    switch role {
    case .tab, .tabPanel, .tabView:
      true
    default:
      false
    }
  }

  func accessibilityTextLabel(
    from payload: DrawPayload
  ) -> String? {
    let label: String?
    switch payload {
    case .text(let value):
      label = value
    case .richText(let payload):
      label = payload.visibleText
    case .textFigure(let payload):
      label = payload.content
    case .none, .image, .shape, .rule, .list, .table, .canvas,
      .foreignSurface:
      label = nil
    }
    guard let label, !label.isEmpty else {
      return nil
    }
    return label
  }

  private func accessibilityCursorAnchor(
    for node: PlacedNode
  ) -> CellPoint? {
    guard let anchor = node.semanticMetadata.accessibilityCursorAnchor else {
      return nil
    }
    let bounds = semanticBounds(for: node)
    // Authored offsets can be arbitrary Int values. Keep the anchor in the
    // semantic cell bounds and reserve one coordinate for 1×1 reveal rectangles
    // and the terminal's one-based cursor encoding.
    func coordinate(origin: Int, offset: Int, extent: Int) -> Int {
      let upper = max(1, extent) - 1
      let local = min(max(0, offset), upper)
      let (absolute, overflow) = origin.addingReportingOverflow(local)
      return min(overflow ? Int.max - 1 : absolute, Int.max - 1)
    }
    return CellPoint(
      x: coordinate(origin: bounds.origin.x, offset: anchor.x, extent: bounds.size.width),
      y: coordinate(origin: bounds.origin.y, offset: anchor.y, extent: bounds.size.height)
    )
  }

  func accessibilityVisualContentIsUnlabeled(
    _ node: PlacedNode
  ) -> Bool {
    guard node.semanticMetadata.accessibilityVisualContent != nil else {
      return false
    }
    return !hasNonEmptyAccessibilityLabel(node.semanticMetadata.accessibilityLabel)
  }

  /// Naming a container or giving it a Back/Dismiss operation does not
  /// consume its document content as a control's decorative chrome.
  func accessibilityRolePreservesContent(_ role: AccessibilityRole?) -> Bool {
    switch role {
    case .sheet, .confirmationDialog, .alert, .popover, .region, .tabPanel, .status,
      .scrollView, .scrollViewWithIndicators:
      true
    default: false
    }
  }

  func accessibilityOwnsControlChrome(_ node: PlacedNode) -> Bool {
    // A collection's focus route supports scrolling/selection; it does not own
    // the authored content of its rows as control chrome.
    if node.semanticMetadata.hostedCollectionContainer != nil { return false }
    if let control = node.semanticMetadata.accessibilityControl,
      control.actions.contains(where: {
        [.focus, .activate, .setValue, .editText, .selectText, .increment, .decrement].contains($0)
      })
    {
      return true
    }
    switch node.semanticMetadata.accessibilityRole {
    case .button, .checkbox, .disclosureGroup, .link, .menuItem, .picker,
      .progressBar, .secureField, .slider, .stepper, .tab, .textEditor, .textField, .toggle:
      return true
    default:
      return node.semanticMetadata.usesAuthoredAccessibilityLabel
        && node.semanticMetadata.accessibilityRole != nil
    }
  }

  func hasNonEmptyAccessibilityLabel(
    _ label: String?
  ) -> Bool {
    guard let label else {
      return false
    }
    return label.unicodeScalars.contains { scalar in
      switch scalar.value {
      case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20:
        false
      default:
        true
      }
    }
  }

}
