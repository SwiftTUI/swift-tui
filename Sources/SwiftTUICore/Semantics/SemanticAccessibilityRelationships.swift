@_spi(Testing) import SwiftTUIPrimitives

// Whole-list passes over emitted accessibility nodes. Each runs once every
// node exists, because each relates a node to nodes emitted from other
// branches of the placed tree. Nodes arrive in emission order, parents before
// their children.

extension SemanticExtractor {
  /// Moves the content of each expanded primitive out of its trigger's branch
  /// and into the primitive's container, for valid button ARIA.
  /// `containers` maps a trigger to the container emitted for it.
  func reparentExpansionContent(
    in nodes: inout [AccessibilityNode],
    containers: [Identity: Identity]
  ) {
    for index in nodes.indices {
      if let parent = nodes[index].parentIdentity, let container = containers[parent] {
        nodes[index].parentIdentity = container
      }
    }
  }

  /// Gives controls inside a menu their command roles.
  ///
  /// Command roles follow semantic menu ancestry, including portal-hosted
  /// commands and nested menus. Ordinary controls outside menus keep their
  /// role.
  func assignMenuCommandRoles(in nodes: inout [AccessibilityNode]) {
    var menuMembership: [Identity: Bool] = [:]
    for index in nodes.indices {
      let insideMenu = nodes[index].parentIdentity.flatMap { menuMembership[$0] } ?? false
      menuMembership[nodes[index].identity] = nodes[index].role == .menu || insideMenu
      if insideMenu {
        if nodes[index].role == .button {
          nodes[index].role = .menuItem
        } else if nodes[index].role == .toggle {
          nodes[index].role = .custom("menuitemcheckbox")
        }
      }
    }
  }

  /// Keeps only the nodes of the presented modal and marks its surface modal.
  ///
  /// The deepest presented modal owns semantic review, including static
  /// content. Synthetic collection/text children inherit that membership.
  /// Run this before relationship resolution so background references drop.
  func restrictToModalScope(
    _ modalScopeIdentities: Set<Identity>,
    nodes: inout [AccessibilityNode]
  ) {
    var allowed = Set(modalScopeIdentities.map(\.strippingEntityOccurrences))
    nodes = nodes.filter { node in
      if allowed.contains(node.identity) { return true }
      if let parent = node.parentIdentity, allowed.contains(parent) {
        allowed.insert(node.identity)
        return true
      }
      return false
    }
    for index in nodes.indices
    where [.sheet, .confirmationDialog, .alert, .popover].contains(nodes[index].role) {
      nodes[index].properties = (nodes[index].properties ?? .init()).merging(.init(modal: true))
    }
    let retained = Set(nodes.map(\.identity))
    for index in nodes.indices {
      if let parent = nodes[index].parentIdentity, !retained.contains(parent) {
        nodes[index].parentIdentity = nil
      }
    }
  }

  /// Resolves each node's references to the nodes that survived, dropping a
  /// reference to a node that did not, to the node itself, or to an ambiguous
  /// anchor.
  ///
  /// Public `.id` values participate in graph scoping; they are not exported
  /// semantic IDs. Explicit anchors let authors relate peers without knowing
  /// their structural path. Ambiguous anchors cannot name an arbitrary peer.
  func resolveAccessibilityReferences(in nodes: inout [AccessibilityNode]) {
    let identities = Set(nodes.map(\.identity))
    var anchors: [Identity: Identity] = [:]
    var ambiguousAnchors: Set<Identity> = []
    for node in nodes {
      if let anchor = node.properties?.identifier {
        if let existing = anchors[anchor], existing != node.identity {
          ambiguousAnchors.insert(anchor)
        } else {
          anchors[anchor] = node.identity
        }
      }
    }
    for index in nodes.indices {
      let source = nodes[index].identity
      nodes[index].properties = nodes[index].properties?.resolvingReferences { target in
        guard !ambiguousAnchors.contains(target) else { return nil }
        let identity = anchors[target] ?? target.strippingEntityOccurrences
        return identity != source && identities.contains(identity) ? identity : nil
      }
    }
  }
}
