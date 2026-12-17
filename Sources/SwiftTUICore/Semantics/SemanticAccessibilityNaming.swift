@_spi(Testing) import SwiftTUIPrimitives

// The naming pass of accessibility extraction. It walks the placed tree once,
// finishing children before their parent, and decides what only a subtree can
// answer: the name a control takes from its label slot, the unlabeled image an
// enclosing name stands for, and which nodes publish anything at all. The
// emission pass (`SemanticAccessibilityExtraction.swift`) then builds the
// accessibility nodes parents-first from these answers.

/// The route by which a node's text reaches assistive technology.
enum AccessibilityTextRoute {
  /// The text is read as content in its own right.
  case independent
  /// An ancestor's explicit label already names the text.
  case namedAncestor
  /// The text is chrome of a control or other primitive, which speaks for it.
  case primitiveOwned
}

/// What the naming pass learned about a placed tree.
///
/// Per-node facts are keyed by traversal ordinal: the node's position in a
/// depth-first, parents-first walk that counts every node it reaches,
/// including a hidden one, but does not descend into a hidden node.
struct AccessibilityNamingSurvey {
  var visualLabelRoutes = AccessibilityVisualLabelRoutes()
  /// The name each control or `Label` takes from its authored label slot.
  var authoredLabels: [Int: String] = [:]
  /// The value description each control takes from its authored value slot.
  var authoredValues: [Int: String] = [:]
  /// The nodes whose subtree publishes at least one accessibility node.
  var emittedSubtrees: Set<Identity> = []
  var structures: [Identity: AccessibilityStructure] = [:]
  /// The nodes whose text is not independent; an absent node's text is.
  var textRoutes: [Int: AccessibilityTextRoute] = [:]
}

private struct AccessibilityVisualCandidate: Sendable {
  var traversalOrdinal: Int
  var role: AccessibilityRole
}

private enum AccessibilityVisualCandidateSummary: Sendable {
  case none
  case unique(AccessibilityVisualCandidate)
  case ambiguous

  mutating func merge(_ other: Self) {
    switch (self, other) {
    case (_, .none):
      break
    case (.none, _):
      self = other
    case (.unique, .unique), (.unique, .ambiguous), (.ambiguous, .unique),
      (.ambiguous, .ambiguous):
      self = .ambiguous
    }
  }

  /// An ambiguous summary keeps no members, so it stays ambiguous: an
  /// unclaimed sibling can then only warn, never be claimed further up.
  mutating func remove(_ candidate: AccessibilityVisualCandidate) {
    if case .unique(let unique) = self, unique.traversalOrdinal == candidate.traversalOrdinal {
      self = .none
    }
  }
}

private struct AuthoredAccessibilityLabelSummary {
  struct Source {
    var continuesPrevious: Bool
    var text: [String]
    var acceptsContinuation = true
  }

  var text: [String] = []
  var source: Source?
  var valueSource: Source?

  mutating func merge(_ other: Self) {
    text.append(contentsOf: other.text)
    Self.mergeSource(&source, other.source)
    Self.mergeSource(&valueSource, other.valueSource)
  }

  /// Closes the slots a named node owns, then opens the ones the node roots.
  mutating func updateSlots(for metadata: SemanticMetadata) {
    // Nested controls and Label own their slots. Their chrome and sources
    // must not escape to an enclosing control's name.
    if metadata.usesAuthoredAccessibilityLabel || metadata.accessibilityLabel != nil {
      source = nil
      valueSource = nil
    }
    if let labelSource = metadata.accessibilityLabelSource {
      source = .init(continuesPrevious: labelSource == .continuation, text: text)
    }
    if case .source(let valueLabelSource) = metadata.accessibilityValueLabel {
      valueSource = .init(continuesPrevious: valueLabelSource == .continuation, text: text)
    }
  }

  private static func mergeSource(_ source: inout Source?, _ otherSource: Source?) {
    if source?.acceptsContinuation == true, let otherSource,
      otherSource.continuesPrevious
    {
      source?.text.append(contentsOf: otherSource.text)
      source?.acceptsContinuation = otherSource.acceptsContinuation
    } else if source != nil, let otherSource, !otherSource.continuesPrevious {
      // A repeated placement starts another slot. Ignore that entire slot,
      // including its later roots, rather than appending its continuation.
      source?.acceptsContinuation = false
    } else {
      source = source ?? otherSource
    }
  }
}

/// One stop of the naming walk. A node is visited twice: first with no
/// ordinal, to be entered, then with the ordinal it was given, to be finished
/// once every node beneath it has been.
private struct NamingFrame {
  var node: PlacedNode
  var traversalOrdinal: Int?
  var parentTraversalOrdinal: Int?
  /// Whether the node sits inside an authored label or value slot, whose text
  /// is gathered into the owning control's name.
  var collectingLabel: Bool
  var textRoute: AccessibilityTextRoute
}

private struct NamingState {
  var survey = AccessibilityNamingSurvey()
  /// The unlabeled visual content beneath each node that an enclosing name
  /// may still claim, reported by the node's finished children.
  var visualCandidateSummaries: [Int: AccessibilityVisualCandidateSummary] = [:]
  /// The subset of those candidates inside an authored label slot.
  var slotCandidateSummaries: [Int: AccessibilityVisualCandidateSummary] = [:]
  /// The label text and slot sources reported by each node's finished children.
  var labelSummaries: [Int: AuthoredAccessibilityLabelSummary] = [:]
  var nextTraversalOrdinal = 0
  var stack: [NamingFrame] = []
}

extension SemanticExtractor {
  func accessibilityNamingSurvey(
    from root: PlacedNode,
    focusIdentities: Set<Identity>
  ) -> AccessibilityNamingSurvey {
    var state = NamingState()
    state.stack.append(
      NamingFrame(
        node: root, traversalOrdinal: nil, parentTraversalOrdinal: nil, collectingLabel: false,
        textRoute: .independent))
    while let frame = state.stack.popLast() {
      if let traversalOrdinal = frame.traversalOrdinal {
        finishNaming(
          frame, traversalOrdinal: traversalOrdinal, focusIdentities: focusIdentities,
          state: &state)
      } else {
        beginNaming(frame, state: &state)
      }
    }
    return state.survey
  }

  /// Enters a node: numbers it, decides how its own and its children's text
  /// is routed, and schedules its children ahead of its own finish.
  private func beginNaming(_ frame: NamingFrame, state: inout NamingState) {
    let node = frame.node
    let traversalOrdinal = state.nextTraversalOrdinal
    state.nextTraversalOrdinal += 1
    if node.isTransient || node.semanticMetadata.accessibilityHidden {
      return
    }

    let metadata = node.semanticMetadata
    if let structure = metadata.accessibilityStructure {
      state.survey.structures[node.identity] = structure
    }
    let isValueSource: Bool
    if case .source = metadata.accessibilityValueLabel {
      isValueSource = true
    } else {
      isValueSource = false
    }
    let collectingLabel =
      frame.collectingLabel || metadata.accessibilityLabelSource != nil || isValueSource
    // A nested primitive retains its own actions and name. Authored content
    // reopens reading inside a DisclosureGroup/Menu, while label slots and
    // the rest of a primitive's style remain represented by its owner.
    // Read-only progress embedded in style chrome (including the circular
    // progress style's Spinner) belongs to the containing primitive.
    let ownsControl =
      accessibilityOwnsControlChrome(node)
      && !(frame.textRoute == .primitiveOwned
        && metadata.accessibilityRole == .progressBar)
    let textRoute: AccessibilityTextRoute
    if metadata.textInputAccessibilityCursorAnchor != nil,
      node.layoutMetadata.textInputContentOwner != nil
    {
      // A scroll view normally reopens reading for its document. Here the
      // owner already publishes the value and editing operations. Reading
      // the projection again would repeat the text or expose a secure mask.
      textRoute = .primitiveOwned
    } else {
      textRoute = metadata.isAccessibilityContent || ownsControl ? .independent : frame.textRoute
    }
    if textRoute != .independent {
      state.survey.textRoutes[traversalOrdinal] = textRoute
    }
    let childRoute = childTextRoute(
      under: metadata, textRoute: textRoute, ownsControl: ownsControl)
    state.stack.append(
      NamingFrame(
        node: node, traversalOrdinal: traversalOrdinal,
        parentTraversalOrdinal: frame.parentTraversalOrdinal, collectingLabel: collectingLabel,
        textRoute: textRoute))
    for child in node.children.reversed() {
      state.stack.append(
        NamingFrame(
          node: child, traversalOrdinal: nil, parentTraversalOrdinal: traversalOrdinal,
          collectingLabel: collectingLabel, textRoute: childRoute))
    }
  }

  /// The route of the text in a node's children, given the route of the
  /// node's own text.
  private func childTextRoute(
    under metadata: SemanticMetadata,
    textRoute: AccessibilityTextRoute,
    ownsControl: Bool
  ) -> AccessibilityTextRoute {
    if metadata.hostedCollectionContainer != nil
      || accessibilityRolePreservesContent(metadata.accessibilityRole)
      || metadata.accessibilityStructure?.children == .contain
    {
      .independent
    } else if textRoute == .primitiveOwned || ownsControl
      || metadata.usesAuthoredAccessibilityLabel
    {
      .primitiveOwned
    } else if metadata.accessibilityLabel != nil || textRoute == .namedAncestor {
      .namedAncestor
    } else {
      .independent
    }
  }

  /// Finishes a node once its subtree has reported: settles its name, the
  /// visual content that name claims, and whether its subtree is emitted.
  private func finishNaming(
    _ frame: NamingFrame,
    traversalOrdinal: Int,
    focusIdentities: Set<Identity>,
    state: inout NamingState
  ) {
    // Bind the node and its metadata once for the whole finish: binding
    // either copies it, and this runs for every node of the tree.
    let node = frame.node
    let metadata = node.semanticMetadata
    summarizeName(
      of: node, metadata: metadata, frame: frame, traversalOrdinal: traversalOrdinal,
      state: &state)
    claimVisualCandidates(
      for: node, metadata: metadata, parentTraversalOrdinal: frame.parentTraversalOrdinal,
      traversalOrdinal: traversalOrdinal, state: &state)

    let hasEmittedChild = accessibilityHasEmittedChild(
      for: node,
      emittedSubtrees: state.survey.emittedSubtrees
    )
    // A selectable collection row publishes its structural item and its
    // selection button even when its content publishes nothing, such as a
    // row that is only a shape (STUI-1291).
    if accessibilitySelfIsRelevant(
      node, focusIdentities: focusIdentities,
      textRoute: frame.textRoute
    )
      || hasEmittedChild || metadata.accessibilityStructure?.disclosureContent != nil
      || metadata.hostedCollectionItem?.selection != nil
    {
      state.survey.emittedSubtrees.insert(node.identity)
    }
  }

  /// Settles the node's own name and value from what its children reported,
  /// then reports the node's label text and slot sources to its parent.
  private func summarizeName(
    of node: PlacedNode,
    metadata: SemanticMetadata,
    frame: NamingFrame,
    traversalOrdinal: Int,
    state: inout NamingState
  ) {
    var labelSummary =
      state.labelSummaries.removeValue(forKey: traversalOrdinal)
      ?? AuthoredAccessibilityLabelSummary()
    if let explicit = metadata.accessibilityLabel {
      labelSummary.text = explicit.isEmpty ? [] : [explicit]
    } else if metadata.usesAuthoredAccessibilityLabel {
      let label =
        labelSummary.source?.text.joined(separator: " ") ?? metadata.accessibilityTitle
      if let label { state.survey.authoredLabels[traversalOrdinal] = label }
      labelSummary.text = label.map { $0.isEmpty ? [] : [$0] } ?? []
    } else if frame.collectingLabel,
      let text = accessibilityTextLabel(from: node.drawPayload)
    {
      labelSummary.text.insert(text, at: 0)
    }
    if case .owner(let fallback) = metadata.accessibilityValueLabel {
      state.survey.authoredValues[traversalOrdinal] =
        labelSummary.valueSource?.text.joined(separator: " ") ?? fallback
    }
    labelSummary.updateSlots(for: metadata)
    if !frame.collectingLabel { labelSummary.text = [] }
    if let parent = frame.parentTraversalOrdinal {
      state.labelSummaries[parent, default: .init()].merge(labelSummary)
    }
  }

  /// Lets the node's name claim the one unlabeled image beneath it, then
  /// reports the candidates still unclaimed to its parent.
  private func claimVisualCandidates(
    for node: PlacedNode,
    metadata: SemanticMetadata,
    parentTraversalOrdinal: Int?,
    traversalOrdinal: Int,
    state: inout NamingState
  ) {
    var visualCandidateSummary: AccessibilityVisualCandidateSummary = .none
    if metadata.accessibilityRole == .image,
      accessibilityVisualContentIsUnlabeled(node)
    {
      visualCandidateSummary = .unique(
        AccessibilityVisualCandidate(
          traversalOrdinal: traversalOrdinal,
          role: .image
        )
      )
    }
    if let childSummary = state.visualCandidateSummaries.removeValue(
      forKey: traversalOrdinal
    ) {
      visualCandidateSummary.merge(childSummary)
    }
    var slotCandidateSummary =
      state.slotCandidateSummaries.removeValue(forKey: traversalOrdinal) ?? .none
    let claimableSummary = claimableVisualCandidates(
      under: metadata, authoredLabel: state.survey.authoredLabels[traversalOrdinal],
      visual: visualCandidateSummary, slot: slotCandidateSummary)
    if case .unique(let candidate) = claimableSummary {
      state.survey.visualLabelRoutes.inferredRolesByTraversalOrdinal[traversalOrdinal] =
        candidate.role
      state.survey.visualLabelRoutes.claimedVisualTraversalOrdinals.insert(
        candidate.traversalOrdinal
      )
      visualCandidateSummary.remove(candidate)
    }
    // A named node owns its slot; a slot root puts its subtree in the slot
    // of the control that authored it.
    if metadata.usesAuthoredAccessibilityLabel || metadata.accessibilityLabel != nil {
      slotCandidateSummary = .none
    }
    if metadata.accessibilityLabelSource != nil {
      slotCandidateSummary = visualCandidateSummary
    }
    if let parentTraversalOrdinal {
      state.visualCandidateSummaries[parentTraversalOrdinal, default: .none].merge(
        visualCandidateSummary
      )
      state.slotCandidateSummaries[parentTraversalOrdinal, default: .none].merge(
        slotCandidateSummary
      )
    }
  }

  /// The visual candidates a node's name may claim.
  ///
  /// An explicit label names everything beneath it. An authored name names
  /// only the label slot: the rest of a control is chrome or content, such as
  /// a DisclosureGroup's expanded content. A Label has no role or content, so
  /// its icon is part of what its title names.
  private func claimableVisualCandidates(
    under metadata: SemanticMetadata,
    authoredLabel: String?,
    visual visualCandidateSummary: AccessibilityVisualCandidateSummary,
    slot slotCandidateSummary: AccessibilityVisualCandidateSummary
  ) -> AccessibilityVisualCandidateSummary {
    if let explicit = metadata.accessibilityLabel {
      hasNonEmptyAccessibilityLabel(explicit) ? visualCandidateSummary : .none
    } else if hasNonEmptyAccessibilityLabel(authoredLabel) {
      metadata.accessibilityRole == nil ? visualCandidateSummary : slotCandidateSummary
    } else {
      .none
    }
  }
}
