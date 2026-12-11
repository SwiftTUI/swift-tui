// The negative fixture for `ResolvedIdentity`
// (`Sources/SwiftTUIGraph/Resolve/ResolvedIdentity.swift`). This file MUST
// fail to compile, and only on the lines marked `expect-error`:
// `Scripts/check_resolved_identity_type.sh` requires an error on each marked
// line and none anywhere else.
//
// A view node has two names. `ViewNode.identity` is the identity that the node
// was minted at, and `ViewNode.resolvedIdentity` is the identity that the
// resolved tree names it by. The identity index answers with the second one.
// Each marked line uses one kind of name where the other kind is expected. The
// unmarked lines are the correct spellings, so the fixture also fails if the
// type rejects those.
//
// The names are `package`, so the fixture imports the module with `@testable`.

import SwiftTUIPrimitives

@testable import SwiftTUIGraph

@MainActor
func mixingTheTwoNamesDoesNotCompile(_ graph: ViewGraph, _ node: ViewNode, _ other: ViewNode) {
  // The resolved name of one node against the minted name of another.
  _ = node.resolvedIdentity == other.identity  // expect-error
  _ = node.resolvedIdentity == other.resolvedIdentity
  _ = node.identity == other.identity

  // The index answers with the resolved name, also for the node itself.
  _ = graph.identityByNodeID[node.viewNodeID] == node.identity  // expect-error
  _ = graph.identityByNodeID[node.viewNodeID] == node.resolvedIdentity

  // A resolved name is not an `Identity`: the crossing has to be written.
  let _: Identity = node.resolvedIdentity  // expect-error
  _ = graph.nodeIDByIdentity[node.resolvedIdentity]  // expect-error
  let _: Identity = node.resolvedIdentity.rawValue
  _ = graph.nodeIDByIdentity[node.resolvedIdentity.rawValue]

  // A minted name does not become a resolved name without the initializer.
  let _: ResolvedIdentity = node.identity  // expect-error
  let _: ResolvedIdentity = ResolvedIdentity(rawValue: node.identity)
}
