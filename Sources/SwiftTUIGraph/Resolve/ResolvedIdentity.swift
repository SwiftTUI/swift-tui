/// The identity that the resolved tree names a view node by.
///
/// A view node has two names, and both are `Identity` values:
///
/// - `ViewNode.identity` is the identity that the node was minted at. It does
///   not change while the node lives.
/// - `ViewNode.resolvedIdentity` is the identity of the node's committed
///   `ResolvedNode`. It differs from the first name when a resolve gives the
///   node's output another identity: an explicit `.id(_:)` re-roots it, a
///   one-child body flattens into the child, a custom resolvable view rewrites
///   it, or an entity route moves the node to another position.
///
/// A comparison of the first name of one node with the second name of another
/// compiles when both are plain `Identity` values, and its answer means
/// nothing. An oracle that took one node's name from the identity index and
/// compared it with the `identity` of a node object reported defects in a
/// healthy graph for that reason. This type keeps the second name apart, so
/// that such a comparison does not compile.
///
/// Most consumers accept both names: the identity index has an entry for each,
/// and invalidation is checked against each. Code that passes the resolved name
/// to such a consumer, or that compares the two names of one node on purpose,
/// reads `rawValue`. That read marks the crossing.
package struct ResolvedIdentity: Hashable, Sendable, CustomStringConvertible {
  package let rawValue: Identity

  package init(rawValue: Identity) {
    self.rawValue = rawValue
  }

  package var description: String {
    rawValue.description
  }
}
