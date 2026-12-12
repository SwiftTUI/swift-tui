// What the evaluation of this node read: state slots, environment keys and
// observable objects.

extension ViewNode {
  /// Records a state-read dependency on *this* node's tracker. The reader evaluating
  /// the body records the dependency even when another node owns the slot.
  package func recordStateReadDependency(
    _ key: GraphStateSlotKey, version: StateValueIdentity? = nil
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordStateRead(key, version: version)
    #if DEBUG
      if BodyChangeScope.current?.tracker === ownerGraph?.debugBodyChanges {
        BodyChangeScope.current?.stateRead(key)
      }
    #endif
  }

  package func recordObservationCertificate(_ certificate: MemoObservationCertificate) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordObservationCertificate(certificate)
  }

  package func recordEnvironmentRead(
    _ key: ObjectIdentifier
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordEnvironmentRead(key)
    #if DEBUG
      if BodyChangeScope.current?.tracker === ownerGraph?.debugBodyChanges {
        BodyChangeScope.current?.environmentRead(key)
      }
    #endif
  }

  package func recordEnvironmentWrite(
    _ key: ObjectIdentifier
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordEnvironmentWrite(key)
  }

  package func recordObservableRead(
    _ key: ObjectIdentifier
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordObservableRead(key)
  }

  package func recordFocusComparisonTargets(
    _ targets: Set<Identity>
  ) {
    recordDependencyTrackerMutation()
    dependencyTracker.recordFocusComparisonTargets(targets)
  }
}
