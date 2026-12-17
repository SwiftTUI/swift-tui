package enum ChildDiffOp: Equatable, Sendable {
  case matched(oldIndex: Int, newIndex: Int)
  case moved(oldIndex: Int, newIndex: Int)
  case inserted(newIndex: Int)
  case removed(oldIndex: Int)
}

/// Pairs each occurrence at most once in expected O(old.count + new.count)
/// time and linear space. The graph checks identity on both matched and moved
/// pairs, so it needs all survivors but no minimum edit script.
package func diffChildren(
  old: [ChildDescriptor],
  new: [ChildDescriptor]
) -> [ChildDiffOp] {
  // A re-resolved parent usually keeps its children. Skip indexing in that
  // case, including when only the runtime identities have changed.
  if old.count == new.count, old.elementsEqual(new) {
    return old.indices.map { .matched(oldIndex: $0, newIndex: $0) }
  }
  if old.isEmpty {
    return new.indices.map { .inserted(newIndex: $0) }
  }
  if new.isEmpty {
    return old.indices.reversed().map { .removed(oldIndex: $0) }
  }

  var newIndexByOld = [Int?](repeating: nil, count: old.count)
  var used = [Bool](repeating: false, count: new.count)

  // A nil type discriminator matches any type of the same kind. Pair typed
  // children first, preferring exact types, then let legacy children take
  // any remaining compatible slot. This keeps a wildcard from stealing the
  // only possible match of a typed sibling.
  func pair(typed: Bool) {
    guard old.contains(where: { ($0.typeDiscriminator != nil) == typed }) else { return }
    var available: [ChildDescriptor.MatchKey: [Int]] = [:]
    // Reverse the queues so popLast consumes duplicates in document order.
    for index in new.indices.reversed() where !used[index] {
      available[new[index].matchKey(includingType: typed), default: []].append(index)
    }
    for index in old.indices where (old[index].typeDiscriminator != nil) == typed {
      var key = old[index].matchKey(includingType: typed)
      var match = available[key]?.popLast()
      if match == nil && typed {
        key.type = nil
        match = available[key]?.popLast()
      }
      if let match {
        newIndexByOld[index] = match
        used[match] = true
      }
    }
  }
  pair(typed: true)
  pair(typed: false)

  // Keep same-position pairs fixed. Between them, greedily keep a sequence
  // of increasing new offsets and label crossing pairs as moves.
  var fixed = old.indices.filter { newIndexByOld[$0] == $0 }
  var nextMatch = new.endIndex
  var operations: [ChildDiffOp] = []
  operations.reserveCapacity(max(old.count, new.count))
  for index in old.indices.reversed() {
    guard let target = newIndexByOld[index] else {
      operations.append(.removed(oldIndex: index))
      continue
    }
    if index == target { fixed.removeLast() }
    if target < nextMatch && target > (fixed.last ?? -1) {
      operations.append(.matched(oldIndex: index, newIndex: target))
      nextMatch = target
    } else {
      operations.append(.moved(oldIndex: index, newIndex: target))
    }
  }
  for index in new.indices where !used[index] {
    operations.append(.inserted(newIndex: index))
  }
  return operations
}
