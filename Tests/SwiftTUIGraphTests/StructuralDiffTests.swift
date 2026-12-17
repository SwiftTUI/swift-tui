import Testing

@testable import SwiftTUIGraph

@Suite
struct StructuralDiffTests {
  @Test("reorder emits a move operation and no removals or insertions")
  func reorderEmitsMove() {
    let a = keyedRow(id: 0, slot: 0)
    let b = keyedRow(id: 1, slot: 1)
    let movedA = keyedRow(id: 0, slot: 1)
    let movedB = keyedRow(id: 1, slot: 0)

    let operations = diffChildren(old: [a, b], new: [movedB, movedA])

    let moves = operations.compactMap { operation -> (Int, Int)? in
      guard case .moved(let oldIndex, let newIndex) = operation else { return nil }
      return (oldIndex, newIndex)
    }
    let matches = operations.compactMap { operation -> (Int, Int)? in
      guard case .matched(let oldIndex, let newIndex) = operation else { return nil }
      return (oldIndex, newIndex)
    }

    // Exactly one element moves; the other is matched in place at its new
    // index.  Myers is free to pick either element as the one that moved,
    // so we only assert the structural properties, not the specific pair.
    #expect(moves.count == 1)
    #expect(matches.count == 1)
    #expect(!operations.contains { if case .removed = $0 { return true } else { return false } })
    #expect(!operations.contains { if case .inserted = $0 { return true } else { return false } })

    // Whichever element moved, the move must pair an old index with a
    // different new index (i.e. it's actually a move, not a no-op).
    let move = moves[0]
    #expect(move.0 != move.1)
  }

  @Test("insertion and removal are emitted for unmatched descriptors")
  func insertionsAndRemovalsAreEmitted() {
    let old: [ChildDescriptor] = [
      keyedRow(id: 0, slot: 0),
      keyedRow(id: 1, slot: 1),
    ]
    let new: [ChildDescriptor] = [
      keyedRow(id: 1, slot: 0),
      keyedRow(id: 2, slot: 1),
    ]

    let operations = diffChildren(old: old, new: new)

    // B survives (old index 1, new index 0), A is removed, C is inserted.
    // The exact emission order depends on the stdlib; assert set membership
    // rather than list equality.
    #expect(operations.contains(.matched(oldIndex: 1, newIndex: 0)))
    #expect(operations.contains(.removed(oldIndex: 0)))
    #expect(operations.contains(.inserted(newIndex: 1)))
    #expect(operations.count == 3)
  }

  @Test("pure insertion emits only inserted operations")
  func pureInsertionEmitsOnlyInserts() {
    let old: [ChildDescriptor] = []
    let new: [ChildDescriptor] = [
      keyedRow(id: 0, slot: 0),
      keyedRow(id: 1, slot: 1),
    ]

    let operations = diffChildren(old: old, new: new)

    #expect(operations.contains(.inserted(newIndex: 0)))
    #expect(operations.contains(.inserted(newIndex: 1)))
    #expect(operations.count == 2)
  }

  @Test("pure removal emits only removed operations")
  func pureRemovalEmitsOnlyRemovals() {
    let old: [ChildDescriptor] = [
      keyedRow(id: 0, slot: 0),
      keyedRow(id: 1, slot: 1),
    ]
    let new: [ChildDescriptor] = []

    let operations = diffChildren(old: old, new: new)

    #expect(operations.contains(.removed(oldIndex: 0)))
    #expect(operations.contains(.removed(oldIndex: 1)))
    #expect(operations.count == 2)
  }

  @Test("an empty side emits its operations in CollectionDifference order")
  func emptySideKeepsCollectionDifferenceOrder() {
    let descriptors: [ChildDescriptor] = [
      keyedRow(id: 0, slot: 0),
      keyedRow(id: 1, slot: 1),
      keyedRow(id: 2, slot: 2),
    ]

    // Insertions from the lowest offset up; removals from the highest down.
    #expect(
      diffChildren(old: [], new: descriptors) == [
        .inserted(newIndex: 0),
        .inserted(newIndex: 1),
        .inserted(newIndex: 2),
      ]
    )
    #expect(
      diffChildren(old: descriptors, new: []) == [
        .removed(oldIndex: 2),
        .removed(oldIndex: 1),
        .removed(oldIndex: 0),
      ]
    )
    #expect(diffChildren(old: [], new: []).isEmpty)
  }

  @Test("equal-length lists that differ still take the general diff")
  func equalLengthListsThatDifferAreDiffed() {
    let old: [ChildDescriptor] = [
      keyedRow(id: 0, slot: 0),
      keyedRow(id: 1, slot: 1),
    ]
    let new: [ChildDescriptor] = [
      keyedRow(id: 0, slot: 0),
      keyedRow(id: 2, slot: 1),
    ]

    let operations = diffChildren(old: old, new: new)

    #expect(operations.contains(.matched(oldIndex: 0, newIndex: 0)))
    #expect(operations.contains(.removed(oldIndex: 1)))
    #expect(operations.contains(.inserted(newIndex: 1)))
    #expect(operations.count == 3)
  }

  @Test("stable ordering emits only matched operations")
  func stableOrderingEmitsOnlyMatches() {
    let descriptors: [ChildDescriptor] = [
      keyedRow(id: 0, slot: 0),
      keyedRow(id: 1, slot: 1),
      keyedRow(id: 2, slot: 2),
    ]

    let operations = diffChildren(old: descriptors, new: descriptors)

    #expect(
      operations == [
        .matched(oldIndex: 0, newIndex: 0),
        .matched(oldIndex: 1, newIndex: 1),
        .matched(oldIndex: 2, newIndex: 2),
      ]
    )
  }

  @Test("static unkeyed insertion shifts sibling identity")
  func staticUnkeyedInsertionShiftsSiblingIdentity() {
    let old: [ChildDescriptor] = [
      unkeyed(type: .view(.init("Row")), slot: 0),
      unkeyed(type: .view(.init("Row")), slot: 1),
    ]
    let new: [ChildDescriptor] = [
      unkeyed(type: .view(.init("Inserted")), slot: 0),
      unkeyed(type: .view(.init("Row")), slot: 1),
      unkeyed(type: .view(.init("Row")), slot: 2),
    ]

    let operations = diffChildren(old: old, new: new)

    #expect(operations.contains(.removed(oldIndex: 0)))
    #expect(operations.contains(.inserted(newIndex: 0)))
    #expect(operations.contains(.inserted(newIndex: 2)))
  }

  @Test("keyed insertion preserves shifted siblings")
  func keyedInsertionPreservesShiftedSiblings() {
    let old: [ChildDescriptor] = [
      keyedRow(id: 0, slot: 0),
      keyedRow(id: 1, slot: 1),
    ]
    let new: [ChildDescriptor] = [
      keyedRow(id: 2, slot: 0),
      keyedRow(id: 0, slot: 1),
      keyedRow(id: 1, slot: 2),
    ]

    let operations = diffChildren(old: old, new: new)

    #expect(operations.contains(.inserted(newIndex: 0)))
    #expect(operations.contains(.matched(oldIndex: 0, newIndex: 1)))
    #expect(operations.contains(.matched(oldIndex: 1, newIndex: 2)))
    #expect(!operations.contains { if case .removed = $0 { return true } else { return false } })
  }

  @Test("duplicate keyed ids remain deterministic with occurrence ordinals")
  func duplicateKeyedIDsUseOccurrenceOrdinals() {
    let old: [ChildDescriptor] = [
      keyedRow(id: "dup", occurrence: 0, slot: 0),
      keyedRow(id: "dup", occurrence: 1, slot: 1),
    ]
    let new: [ChildDescriptor] = [
      keyedRow(id: "dup", occurrence: 1, slot: 0),
      keyedRow(id: "dup", occurrence: 0, slot: 1),
    ]

    let operations = diffChildren(old: old, new: new)
    let removals = operations.filter {
      if case .removed = $0 { return true }
      return false
    }
    let insertions = operations.filter {
      if case .inserted = $0 { return true }
      return false
    }

    #expect(removals.isEmpty)
    #expect(insertions.isEmpty)
    #expect(operations.count == 2)
  }

  @Test("small keyed lists preserve the standard library's surviving pairs and edits")
  func compareSmallDiffs() {
    // All 40 lists of up to three rows drawn from three IDs, including
    // duplicate IDs qualified by the same occurrence ordinals as the graph.
    var lists: [[ChildDescriptor]] = [[]]
    for _ in 0..<3 {
      lists =
        [[]]
        + lists.flatMap { rows in
          (0..<3).map { id in
            let occurrence = rows.count { $0.entityIdentity?.value == AnyID(id) }
            return rows + [keyedRow(id: id, occurrence: occurrence, slot: rows.count)]
          }
        }
    }
    for old in lists {
      for new in lists {
        let expected = referenceEdits(old: old, new: new)
        let actual = diffChildren(old: old, new: new).map(asSurvivor)
        #expect(expected.count == actual.count && expected.allSatisfy(actual.contains))
      }
    }
  }

  @Test("identical descriptors consume distinct slots in document order")
  func duplicateDescriptors() {
    let a = keyedRow(id: 0, slot: 0)
    let b = keyedRow(id: 1, slot: 1)
    let operations = diffChildren(old: [a, a, b, a], new: [b, a, a]).map(asSurvivor)
    #expect(operations.count == 4)
    #expect(operations.contains(.removed(oldIndex: 3)))
    #expect(operations.contains(.matched(oldIndex: 0, newIndex: 1)))
    #expect(operations.contains(.matched(oldIndex: 1, newIndex: 2)))
    #expect(operations.contains(.matched(oldIndex: 2, newIndex: 0)))
  }

  @Test("legacy type wildcards do not conflate two incompatible types")
  func typedAndLegacyDuplicates() {
    let legacy = keyedRow(id: 0, slot: 0)
    var a = legacy
    a.typeDiscriminator = ObjectIdentifier(Int.self)
    var b = legacy
    b.typeDiscriminator = ObjectIdentifier(String.self)
    let changed = diffChildren(old: [legacy, a], new: [a, b]).map(asSurvivor)
    #expect(changed.count == 2)
    #expect(changed.contains(.matched(oldIndex: 1, newIndex: 0)))
    #expect(changed.contains(.matched(oldIndex: 0, newIndex: 1)))
    let incompatible = diffChildren(old: [a, a], new: [legacy, b])
    #expect(incompatible.contains(.removed(oldIndex: 1)))
    #expect(incompatible.contains(.inserted(newIndex: 1)))
  }

  @Test("an identity change still tears down the departed child across a move")
  func movedIdentityChange() {
    let a = keyedRow(id: 0, slot: 0)
    let b = keyedRow(id: 1, slot: 1)
    var movedA = keyedRow(id: 0, slot: 1)
    movedA.identity = testIdentity("Replacement")
    let plan = ViewGraphStructuralReconciler.removalPlan(
      oldChildDescriptors: [a, b],
      currentChildCount: 2,
      committedChildren: [resolvedRow(a), resolvedRow(b)],
      newChildren: [resolvedRow(keyedRow(id: 1, slot: 0)), resolvedRow(movedA)]
    )
    #expect(plan.removedChildren.map(\.oldIndex) == [0])
    #expect(plan.removedChildren.first?.committedSnapshot?.identity == a.identity)
  }

  @Test("replacing 10,000 children removes every old index once")
  func largeReplacement() {
    let count = 10_000
    let old = (0..<count).map { keyedRow(id: $0, slot: $0) }
    let new = (0..<count).map { keyedRow(id: $0 + count, slot: $0) }
    let operations = diffChildren(old: old, new: new)
    #expect(operations.count == 2 * count)
    #expect(
      operations.prefix(count).elementsEqual(
        old.indices.reversed().map {
          .removed(oldIndex: $0)
        }))
    #expect(operations.suffix(count).elementsEqual(new.indices.map { .inserted(newIndex: $0) }))
  }

  @Test("reversing 10,000 children retains every keyed pair")
  func largeReorder() {
    let count = 10_000
    let old = (0..<count).map { keyedRow(id: $0, slot: $0) }
    let new = (0..<count).map { keyedRow(id: count - 1 - $0, slot: $0) }
    let operations = diffChildren(old: old, new: new)
    #expect(operations.count == count)
    #expect(
      operations.allSatisfy { operation in
        switch operation {
        case .matched(let oldIndex, let newIndex), .moved(let oldIndex, let newIndex):
          oldIndex + newIndex == count - 1
        default:
          false
        }
      })
  }
}

// The graph checks identity on every survivor, regardless of which side
// of a crossing an edit script labels as moved.
private func asSurvivor(_ operation: ChildDiffOp) -> ChildDiffOp {
  if case .moved(let from, let to) = operation {
    return .matched(oldIndex: from, newIndex: to)
  }
  return operation
}

private func resolvedRow(_ descriptor: ChildDescriptor) -> ResolvedNode {
  var node = ResolvedNode(
    identity: descriptor.identity, structuralPath: descriptor.structuralPath, kind: descriptor.kind
  )
  node.entityIdentity = descriptor.entityIdentity
  node.entityStructuralPath = descriptor.entityStructuralPath
  return node
}

// The old implementation inferred moves from the standard library's edit
// script and paired the unchanged subsequence in order.
private func referenceEdits(old: [ChildDescriptor], new: [ChildDescriptor]) -> [ChildDiffOp] {
  let difference = new.difference(from: old).inferringMoves()
  var remainingOld = Set(old.indices)
  var remainingNew = Set(new.indices)
  var edits: [ChildDiffOp] = []
  for change in difference {
    switch change {
    case .remove(let from, _, let to):
      remainingOld.remove(from)
      if let to {
        edits.append(.matched(oldIndex: from, newIndex: to))
      } else {
        edits.append(.removed(oldIndex: from))
      }
    case .insert(let to, _, let from):
      remainingNew.remove(to)
      if from == nil { edits.append(.inserted(newIndex: to)) }
    }
  }
  for (from, to) in zip(remainingOld.sorted(), remainingNew.sorted()) {
    edits.append(.matched(oldIndex: from, newIndex: to))
  }
  return edits
}

private func keyedRow<ID: Hashable & Sendable>(
  id: ID,
  occurrence: Int = 0,
  slot: Int
) -> ChildDescriptor {
  let structuralPath = structuralSlot(slot)
  return ChildDescriptor(
    identity: testIdentity("Root", "ID[\(String(reflecting: id))]"),
    structuralPath: structuralPath,
    entityIdentity: EntityIdentity(id, occurrence: occurrence),
    entityStructuralPath: structuralPath,
    kind: .view(.init("Row"))
  )
}

private func unkeyed(
  type: NodeKind,
  slot: Int
) -> ChildDescriptor {
  ChildDescriptor(
    identity: testIdentity("Root", "Child[\(slot)]"),
    structuralPath: structuralSlot(slot),
    kind: type
  )
}

private func structuralSlot(_ slot: Int) -> StructuralPath {
  StructuralPath(components: [
    .init(rawValue: "Root"),
    .init(rawValue: "ForEachElement[\(slot)]"),
  ])
}
