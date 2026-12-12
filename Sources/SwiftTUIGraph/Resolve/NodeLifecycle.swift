/// Where a node is in its life, as the graph recorded it.
///
/// This is a record for diagnostics: the teardown-coherence message and the
/// debug snapshot print it. No handler runs because of it. The graph collects
/// the lifecycle events of a frame in a list of its own. They become
/// `CommitEffects.lifecycle`, and the run loop's `LifecycleCoordinator` runs
/// the actions and tasks from there.
package enum NodeLifecycleState: Equatable, Sendable {
  case appearing
  case alive
  case disappearing
}
