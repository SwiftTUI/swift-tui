import SwiftTUICore

/// Pure source and selection operations. Every entry path uses replacement
/// here, including an empty insertion (deletion) and whole-value host edits.
package struct TextInputReducer: Sendable {
  let tokenizer: TextWordTokenizer

  package init(tokenizer: TextWordTokenizer = .unicode) {
    self.tokenizer = tokenizer
  }

  package func reduce(
    _ value: TextInputValue,
    command: TextInputCommand,
    traits: TextInputTraits,
    layout: TextInputLayoutMap?
  ) -> TextInputMutation {
    let value = value.clampingSelection()
    switch command {
    case .insertText(let text), .replaceSelection(let text):
      return replace(value, range: value.selection.range.offsets, with: text, traits: traits)
    case .deleteBackward(let granularity), .deleteForward(let granularity):
      let backward = command == .deleteBackward(granularity: granularity)
      let target: TextEditingMovement =
        switch granularity {
        case .character: backward ? .left : .right
        case .word: backward ? .previousWord : .wordEnd
        case .line: backward ? .lineStart : .lineEnd
        }
      return delete(to: target, in: value, traits: traits, layout: layout, crossLine: true)
    case .delete(let target):
      return delete(to: target, in: value, traits: traits, layout: layout)
    case .move(let movement, let selecting):
      return move(movement, in: value, selecting: selecting, layout: layout, traits: traits)
    case .setSelection(let selection):
      return select(selection, in: value)
    case .select(let unit):
      return select(selection(of: unit, in: value, layout: layout), in: value)
    case .selectAll:
      return select(.init(anchor: TextOffset(0), head: TextOffset(value.source.count)), in: value)
    case .copySelection, .cutSelection:
      guard !traits.isSecure, !value.selection.isCollapsed else { return .init(value: value) }
      let range = value.selection.range.offsets
      var mutation =
        command == .copySelection
        ? TextInputMutation(value: value)
        : replace(value, range: range, with: "", traits: traits)
      mutation.clipboardText = value.source.substring(range)
      return mutation
    case .pasteClipboard:
      return .init(value: value)
    }
  }

  package func replace(
    _ value: TextInputValue, range: Range<Int>, with text: String,
    traits: TextInputTraits, selection: TextSelection? = nil
  ) -> TextInputMutation {
    guard range.lowerBound >= 0, range.upperBound <= value.source.count else {
      return .init(value: value)
    }
    let inserted = traits.isMultiline ? text : String(text.filter { !$0.isNewline })
    let result = value.source.replacing(range, with: inserted)
    let next = TextInputValue(
      source: result.source, selection: selection ?? .caret(at: TextOffset(result.caret))
    ).clampingSelection()
    let changed = result.change.changesBytes
    return TextInputMutation(
      value: next,
      change: changed ? result.change : nil,
      changedRange: inserted.isEmpty
        ? .init(offsets: range)
        : .init(lowerBound: TextOffset(range.lowerBound), upperBound: TextOffset(result.caret)),
      insertedText: inserted, shouldWriteBinding: changed,
      shouldRequestFrame: changed || value.selection != next.selection)
  }

  /// Installs an already validated host snapshot as one reversible edit.
  func reconcile(_ value: TextInputValue, with next: TextInputValue) -> TextInputMutation {
    guard let change = value.source.change(to: next.source) else {
      return select(next.selection, in: value)
    }
    return .init(
      value: next, change: change, changedRange: .init(offsets: change.range),
      insertedText: change.inserted, shouldWriteBinding: true, shouldRequestFrame: true)
  }

  private func select(_ selection: TextSelection, in value: TextInputValue) -> TextInputMutation {
    var next = value
    next.selection = selection
    next.preferredVisualColumn = nil
    next = next.clampingSelection()
    return .init(
      value: next,
      shouldRequestFrame: value.selection != next.selection || value.preferredVisualColumn != nil)
  }

  func selection(
    of unit: TextEditingUnit, in value: TextInputValue, layout: TextInputLayoutMap?
  ) -> TextSelection {
    let position = value.selection.headPosition
    let offset = position.offset.rawValue
    let range: Range<Int>
    switch unit {
    case .word:
      range =
        value.source.word(at: offset, tokenizer: tokenizer)
        ?? offset..<min(offset + 1, value.source.count)
    case .row:
      if let layout {
        return .init(anchor: layout.rowStart(for: position), head: layout.rowEnd(for: position))
      }
      range = value.source.line(at: offset)
    case .line, .paragraph:
      range = value.source.line(at: offset, paragraph: unit == .paragraph, includingBreak: true)
    }
    return .init(anchor: TextOffset(range.lowerBound), head: TextOffset(range.upperBound))
  }

  private func delete(
    to target: TextEditingMovement, in value: TextInputValue, traits: TextInputTraits,
    layout: TextInputLayoutMap?, crossLine: Bool = false
  ) -> TextInputMutation {
    var range = value.selection.range.offsets
    if range.isEmpty {
      let head = value.selection.head.rawValue
      let destination: Int
      switch target {
      // Backspace and forward delete remove adjacent source graphemes even
      // where visually adjacent directional runs have different source order.
      case .left: destination = max(0, head - 1)
      case .right: destination = min(value.source.count, head + 1)
      default:
        destination =
          move(
            target, in: value, selecting: true, layout: layout, traits: traits
          ).value.selection.head.rawValue
      }
      if crossLine && head == destination && (target == .lineStart || target == .lineEnd) {
        return delete(
          to: target == .lineStart ? .left : .right, in: value, traits: traits, layout: layout)
      }
      range = min(head, destination)..<max(head, destination)
    }
    guard !range.isEmpty else { return .init(value: value) }
    return replace(value, range: range, with: "", traits: traits)
  }

  func move(
    _ movement: TextEditingMovement, in value: TextInputValue,
    selecting: Bool, layout: TextInputLayoutMap?, traits: TextInputTraits
  ) -> TextInputMutation {
    let source = value.source
    let head = value.selection.headPosition
    let offset = head.offset.rawValue
    var target = head
    var column: Int?
    func point(_ offset: Int) -> TextInputPosition { .init(offset: TextOffset(offset)) }
    switch movement {
    case .left, .right:
      let right = movement == .right
      if !selecting && !value.selection.isCollapsed {
        let anchor = value.selection.anchorPosition
        let anchorFirst: Bool
        if let layout {
          let a = layout.caretPoint(for: anchor)
          let b = layout.caretPoint(for: head)
          anchorFirst = a.y == b.y ? a.x < b.x : a.y < b.y
        } else {
          anchorFirst = anchor.offset < head.offset
        }
        target = anchorFirst == right ? head : anchor
      } else if let layout {
        target = layout.visualPosition(from: head, delta: right ? 1 : -1)
      } else {
        target = point(right ? min(offset + 1, source.count) : max(0, offset - 1))
      }
    case .rowStart:
      target = layout?.rowStart(for: head) ?? point(source.line(at: offset).lowerBound)
    case .rowEnd:
      target = layout?.rowEnd(for: head) ?? point(source.line(at: offset).upperBound)
    case .lineStart:
      target = point(source.line(at: offset).lowerBound)
    case .lineEnd:
      target = point(source.line(at: offset).upperBound)
    case .paragraphStart:
      var start = source.line(at: offset, paragraph: true).lowerBound
      if offset == start && start > 0 {
        start = source.line(at: start - 1, paragraph: true).lowerBound
      }
      target = point(start)
    case .paragraphEnd:
      var end = source.line(at: offset, paragraph: true).upperBound
      if offset == end && end < source.count {
        end = source.line(at: end + 1, paragraph: true).upperBound
      }
      target = point(end)
    case .documentStart:
      target = point(0)
    case .documentEnd:
      target = point(source.count)
    case .previousWord:
      let word =
        traits.isSecure
        ? nil
        : source.adjacentWord(at: offset, forward: false, tokenizer: tokenizer)
      target = point(word?.lowerBound ?? 0)
    case .wordEnd, .nextWord:
      var word =
        traits.isSecure
        ? nil
        : source.adjacentWord(at: offset, forward: true, tokenizer: tokenizer)
      if movement == .nextWord, let current = word, current.contains(offset) {
        word = source.adjacentWord(at: current.upperBound, forward: true, tokenizer: tokenizer)
      }
      target = point((movement == .nextWord ? word?.lowerBound : word?.upperBound) ?? source.count)
    case .up, .down, .pageUp, .pageDown:
      guard traits.isMultiline else { return .init(value: value) }
      let map = layout ?? TextInputLayoutMapBuilder.build(for: value.text, width: nil)
      let page = movement == .pageUp || movement == .pageDown
      let distance = page ? max(1, map.viewport.size.height - 1) : 1
      let moved = map.verticalPosition(
        from: head, delta: movement == .up || movement == .pageUp ? -distance : distance,
        preferredVisualColumn: value.preferredVisualColumn)
      target = moved.position
      column = moved.preferredVisualColumn
    }
    var next = value
    next.selection =
      selecting
      ? .init(anchor: value.selection.anchorPosition, head: target)
      : .caret(at: target)
    next.preferredVisualColumn = column
    return .init(
      value: next,
      shouldRequestFrame: next.selection != value.selection || column != value.preferredVisualColumn
    )
  }
}
