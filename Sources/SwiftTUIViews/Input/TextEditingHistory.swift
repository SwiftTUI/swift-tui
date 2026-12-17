import SwiftTUICore

/// A bounded history of byte-exact source patches. A group owns its original
/// and final selection, including affinity and the preferred cell column.
package struct TextEditingHistory: Sendable {
  package enum Kind: Sendable {
    case typing, backward, forward, isolated
  }

  private struct Position: Sendable {
    var selection: TextSelection
    var column: Int?

    init(_ value: TextInputValue) {
      selection = value.selection
      column = value.preferredVisualColumn
    }

    func applying(to source: TextInputSource) -> TextInputValue {
      TextInputValue(source: source, selection: selection, preferredVisualColumn: column)
    }
  }

  private struct Group: Sendable {
    var before: Position
    var after: Position
    var changes: [TextSourceChange]
    var bytes: Int

    mutating func append(_ change: TextSourceChange, endingAt value: TextInputValue) {
      // Insertions, forward deletions and overwrite can extend the last
      // patch. Use byte offsets so grapheme joins do not change adjacency.
      if let index = changes.indices.last,
        changes[index].byte + changes[index].inserted.utf8.count == change.byte
      {
        changes[index].removed.append(contentsOf: change.removed)
        changes[index].inserted.append(contentsOf: change.inserted)
      } else if let index = changes.indices.last, change.inserted.isEmpty,
        changes[index].inserted.isEmpty,
        change.byte + change.removed.utf8.count == changes[index].byte,
        changes[index].removed.utf8.count < 4096
      {
        // Bound the work per prepend during a long series of backspaces.
        changes[index].byte = change.byte
        changes[index].removed = change.removed + changes[index].removed
      } else {
        changes.append(change)
      }
      bytes += change.byteCount
      after = Position(value)
    }
  }

  private var undoStack: [Group] = []
  private var redoStack: [Group] = []
  private var groupKind: Kind = .isolated
  private var lastEdit = MonotonicInstant.zero
  package private(set) var retainedBytes = 0

  package var canUndo: Bool { !undoStack.isEmpty }
  package var canRedo: Bool { !redoStack.isEmpty }
  package var transactionCount: Int { undoStack.count + redoStack.count }

  package init() {}

  package mutating func finishGroup() { groupKind = .isolated }

  package mutating func enforceLimits(_ options: TextEditorOptions) {
    while transactionCount > max(0, options.historyLimit)
      || retainedBytes > max(0, options.historyByteLimit)
    {
      if !undoStack.isEmpty {
        retainedBytes -= undoStack.removeFirst().bytes
      } else if !redoStack.isEmpty {
        retainedBytes -= redoStack.removeFirst().bytes
      } else {
        break
      }
    }
  }

  /// False means this edit broke the history chain by exceeding the budget.
  @discardableResult
  package mutating func record(
    before: TextInputValue, after: TextInputValue, change: TextSourceChange,
    kind: Kind, now: MonotonicInstant, options: TextEditorOptions
  ) -> Bool {
    guard options.historyLimit > 0, options.historyByteLimit > 0 else {
      self = Self()
      return true
    }
    for discarded in redoStack { retainedBytes -= discarded.bytes }
    redoStack.removeAll(keepingCapacity: true)
    let elapsed = lastEdit.duration(to: now)
    let joins =
      kind != .isolated && kind == groupKind
      && elapsed >= .zero && elapsed <= .milliseconds(750)
      && before.selection.isCollapsed && undoStack.last?.after.selection == before.selection
    if joins, let index = undoStack.indices.last {
      undoStack[index].append(change, endingAt: after)
    } else {
      undoStack.append(
        Group(
          before: Position(before), after: Position(after), changes: [change],
          bytes: change.byteCount))
    }
    retainedBytes += change.byteCount
    groupKind = kind
    lastEdit = now
    enforceLimits(options)
    if !canUndo { finishGroup() }
    return canUndo
  }

  package mutating func undo(_ value: TextInputValue) -> TextInputValue? {
    guard let group = undoStack.popLast() else { return nil }
    finishGroup()
    var source = value.source
    for change in group.changes.reversed() {
      source = source.replacingBytes(change, reversed: true).source
    }
    redoStack.append(group)
    return group.before.applying(to: source)
  }

  package mutating func redo(_ value: TextInputValue) -> TextInputValue? {
    guard let group = redoStack.popLast() else { return nil }
    finishGroup()
    var source = value.source
    for change in group.changes {
      source = source.replacingBytes(change, reversed: false).source
    }
    undoStack.append(group)
    return group.after.applying(to: source)
  }
}
