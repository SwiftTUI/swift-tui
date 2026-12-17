import SwiftTUICore

extension TextInputReducer {
  func transpose(
    _ value: TextInputValue, words: Bool, traits: TextInputTraits
  ) -> TextInputMutation {
    guard value.selection.isCollapsed else { return .init(value: value) }
    let source = value.source
    let offset = value.selection.head.rawValue
    let line = source.line(at: offset)
    if words {
      var right = source.adjacentWord(at: offset, forward: true, tokenizer: tokenizer)
      if right == nil || (right?.lowerBound ?? 0) >= line.upperBound {
        right = source.adjacentWord(at: offset, forward: false, tokenizer: tokenizer)
      }
      guard let right, right.upperBound <= line.upperBound,
        let left = source.adjacentWord(
          at: right.lowerBound, forward: false, tokenizer: tokenizer),
        left.lowerBound >= line.lowerBound
      else { return .init(value: value) }
      let replacement =
        source.substring(right)
        + source.substring(left.upperBound..<right.lowerBound) + source.substring(left)
      return replace(
        value, range: left.lowerBound..<right.upperBound, with: replacement, traits: traits)
    }
    let upper = min(line.upperBound, offset + 1)
    guard offset > line.lowerBound, upper - line.lowerBound >= 2 else { return .init(value: value) }
    let range = (upper - 2)..<upper
    return replace(
      value, range: range, with: String(source.substring(range).reversed()), traits: traits)
  }

  func changeCase(
    _ command: TextEditingCommand, in value: TextInputValue, traits: TextInputTraits
  ) -> TextInputMutation {
    let range = value.selection.range.offsets
    guard !range.isEmpty else { return .init(value: value) }
    let selected = value.source.substring(range)
    let result: String
    switch command {
    case .uppercase: result = selected.uppercased()
    case .lowercase: result = selected.lowercased()
    default:
      let lower = TextInputSource(selected.lowercased())
      let starts = Set(lower.words(tokenizer: tokenizer).map(\.lowerBound))
      var capitalized = ""
      for (offset, character) in lower.text.enumerated() {
        if starts.contains(offset) {
          capitalized.append(contentsOf: character.uppercased())
        } else {
          capitalized.append(character)
        }
      }
      result = capitalized
    }
    var mutation = replace(value, range: range, with: result, traits: traits)
    let end = mutation.value.selection.head
    let start = value.selection.range.lowerBound
    mutation.value.selection =
      value.selection.head < value.selection.anchor
      ? .init(anchor: end, head: start) : .init(anchor: start, head: end)
    return mutation
  }

  func indent(
    _ value: TextInputValue, outdent: Bool, traits: TextInputTraits, options: TextEditorOptions
  ) -> TextInputMutation {
    let range = value.source.selectedLines(value.selection)
    let block = Array(value.source.substring(range))
    var replacement = ""
    var moves: [(start: Int, delta: Int)] = []
    var start = 0
    repeat {
      var index = start
      if outdent {
        if block.indices.contains(index), block[index] == "\t" {
          index += 1
        } else {
          while block.indices.contains(index), block[index] == " ",
            index - start < options.layout.tabWidth
          { index += 1 }
        }
        moves.append((range.lowerBound + start, start - index))
      } else {
        replacement += options.indentation
        moves.append((range.lowerBound + start, options.indentation.count))
      }
      while block.indices.contains(index) {
        let character = block[index]
        replacement.append(character)
        index += 1
        if character.isNewline { break }
      }
      start = index
    } while start < block.count
    func mapped(_ offset: TextOffset) -> TextOffset {
      var shift = 0
      for move in moves where move.start <= offset.rawValue {
        shift += max(move.start - offset.rawValue, move.delta)
      }
      return TextOffset(offset.rawValue + shift)
    }
    var selection = value.selection
    selection.anchor = mapped(selection.anchor)
    selection.head = mapped(selection.head)
    return replace(value, range: range, with: replacement, traits: traits, selection: selection)
  }

  func lines(
    _ command: TextEditingCommand, in value: TextInputValue, traits: TextInputTraits
  ) -> TextInputMutation {
    let source = value.source
    let range = source.selectedLines(value.selection)
    let block = source.substring(range)
    let starts = range.lowerBound
    let ends = range.upperBound
    func shift(_ amount: Int) -> TextSelection {
      var selection = value.selection
      selection.anchor = TextOffset(selection.anchor.rawValue + amount)
      selection.head = TextOffset(selection.head.rawValue + amount)
      return selection
    }
    // Keep each boundary separator in place even when the last line has none.
    func separated(_ text: String) -> (body: String, separator: String) {
      guard let last = text.last, last.isNewline else { return (text, "") }
      return (String(text.dropLast()), String(last))
    }
    let own = separated(block)
    switch command {
    case .deleteLine:
      let lower = own.separator.isEmpty && starts > 0 ? starts - 1 : starts
      return replace(value, range: lower..<ends, with: "", traits: traits)
    case .duplicateLine:
      let copy = own.separator.isEmpty ? "\n" + block : block
      return replace(
        value, range: ends..<ends, with: copy, traits: traits, selection: shift(copy.count))
    case .moveLinesUp:
      guard starts > 0 else { return .init(value: value) }
      let previous = source.line(at: starts - 1, includingBreak: true)
      let neighbor = separated(source.substring(previous))
      return replace(
        value, range: previous.lowerBound..<ends,
        with: own.body + neighbor.separator + neighbor.body + own.separator,
        traits: traits, selection: shift(-previous.count))
    case .moveLinesDown:
      guard !own.separator.isEmpty else { return .init(value: value) }
      let next = source.line(at: ends, includingBreak: true)
      let neighbor = separated(source.substring(next))
      return replace(
        value, range: starts..<next.upperBound,
        with: neighbor.body + own.separator + own.body + neighbor.separator,
        traits: traits, selection: shift(neighbor.body.count + 1))
    default:
      return .init(value: value)
    }
  }

  func newline(
    _ value: TextInputValue, openLine: Bool, traits: TextInputTraits, options: TextEditorOptions
  ) -> TextInputMutation {
    let range = value.selection.range.offsets
    var text = "\n"
    if options.autoIndent {
      let line = value.source.line(at: range.lowerBound)
      text += value.source.substring(line.lowerBound..<range.lowerBound).prefix {
        $0 == " " || $0 == "\t"
      }
    }
    return replace(
      value, range: range, with: text, traits: traits,
      selection: openLine ? .caret(at: TextOffset(range.lowerBound)) : nil)
  }

  func typed(
    _ text: String, into value: TextInputValue, overwrite: Bool, traits: TextInputTraits
  ) -> TextInputMutation {
    var range = value.selection.range.offsets
    if overwrite, range.isEmpty, !text.contains(where: \.isNewline) {
      let end = value.source.line(at: range.lowerBound).upperBound
      range = range.lowerBound..<min(range.lowerBound + text.count, end)
    }
    var result = replace(value, range: range, with: text, traits: traits)
    result.overwroteText = range != value.selection.range.offsets
    return result
  }

  func dropSelection(
    _ value: TextInputValue, at destination: Int, copy: Bool, traits: TextInputTraits
  ) -> TextInputMutation {
    let range = value.selection.range.offsets
    guard !range.isEmpty, !traits.isSecure, (0...value.source.count).contains(destination),
      destination < range.lowerBound || destination > range.upperBound
    else { return .init(value: value) }
    let slice = value.source.substring(range)
    let rangeToReplace: Range<Int>
    let text: String
    let start: Int
    if copy {
      rangeToReplace = destination..<destination
      text = slice
      start = destination
    } else if destination < range.lowerBound {
      rangeToReplace = destination..<range.upperBound
      text = slice + value.source.substring(destination..<range.lowerBound)
      start = destination
    } else {
      rangeToReplace = range.lowerBound..<destination
      text = value.source.substring(range.upperBound..<destination) + slice
      start = destination - range.count
    }
    return replace(
      value, range: rangeToReplace, with: text, traits: traits,
      selection: .init(anchor: TextOffset(start), head: TextOffset(start + range.count)))
  }
}
