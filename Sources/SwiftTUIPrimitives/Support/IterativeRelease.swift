import Synchronization

/// On a browser worker, releasing a child array can exhaust the engine's call
/// stack even when every visitor uses a worklist. A retained index, a layout
/// snapshot or a checkpoint can be the last owner. Intercept the release at
/// the shared storage so it works independently of dictionary iteration order.
package final class IterativeRelease<Value: Sendable>: Sendable {
  private let storage: Mutex<Value?>

  package init(_ value: Value) {
    storage = Mutex(value)
  }

  package var value: Value {
    storage.withLock { $0! }
  }

  deinit {
    // Hand off the last reference before starting the drain. Re-entrant
    // destructors only enqueue. No user deinitializer runs under a queue lock.
    let shouldDrain = storage.withLock { value in
      let start = ReleaseQueue.enqueue(value!)
      value = nil
      return start
    }
    if shouldDrain {
      while let next = ReleaseQueue.pop() {
        withExtendedLifetime(next) {}
      }
    }
  }
}

private enum ReleaseQueue {
  // One synchronous drain per WASI instance, shared across payload types.
  private static let pending = Mutex<[any Sendable]?>(nil)

  static func enqueue(_ value: some Sendable) -> Bool {
    pending.withLock { queue in
      if queue == nil {
        queue = [value]
        return true
      }
      queue!.append(value)
      return false
    }
  }

  static func pop() -> (any Sendable)? {
    pending.withLock { queue in
      if let next = queue?.popLast() { return next }
      queue = nil
      return nil
    }
  }
}

/// Keep plain array access on shallow subtrees. Along every path, at most
/// eight child buffers can be released before the next iterative boundary.
/// The stride controls ownership only. It never changes the visible tree.
@propertyWrapper
package struct SegmentedChildren<Node: SegmentedTreeNode>: Sendable {
  private enum Storage: Sendable {
    case direct([Node], UInt8)
    case boundary(IterativeRelease<[Node]>)
  }
  private var storage: Storage

  package init(wrappedValue children: [Node]) {
    var depth: UInt8 = 0
    for child in children {
      let childDepth = child.unprotectedChildDepth
      if childDepth >= 7 {
        storage = .boundary(.init(children))
        return
      }
      depth = max(depth, childDepth + 1)
    }
    storage = .direct(children, depth)
  }

  package var wrappedValue: [Node] {
    get {
      switch storage {
      case .direct(let children, _): return children
      case .boundary(let box): return box.value
      }
    }
    set { self = Self(wrappedValue: newValue) }
    _modify {
      // Transfer the buffer for an in-place edit, then recompute the longest
      // path even if the caller removed or replaced its deepest child.
      var children = wrappedValue
      storage = .direct([], 0)
      defer { self = Self(wrappedValue: children) }
      yield &children
    }
  }

  package var projectedValue: UInt8 {
    if case .direct(_, let depth) = storage { return depth }
    return 0
  }
}

extension SegmentedChildren: Equatable where Node: Equatable {
  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.wrappedValue == rhs.wrappedValue
  }
}

package protocol SegmentedTreeNode: Sendable {
  var unprotectedChildDepth: UInt8 { get }
}
