import SwiftTUICore

package struct TextInputDisplayRun: Equatable, Sendable {
  package var text: String
  package var isSelected: Bool

  package init(
    text: String,
    isSelected: Bool
  ) {
    self.text = text
    self.isSelected = isSelected
  }
}

/// The projection consumed by a style. Painting and motion use the same
/// cache. Reconstruct runs only when a diagnostic caller requests them.
package struct TextInputDisplay: Equatable, Sendable {
  package let presentation: TextInputLayoutContent
  package let layoutMap: TextInputLayoutMap
  package let fallbackDisplayText: String

  package var displayText: String {
    presentation.cursorFollowsFocus ? presentation.text : fallbackDisplayText
  }

  package var isShowingPrompt: Bool { presentation.isPrompt }

  package var caretAnchor: CellPoint {
    layoutMap.caretPoint(for: presentation.selection.headPosition)
  }

  package var shouldDrawSyntheticCaret: Bool {
    presentation.isFocused && !presentation.cursorFollowsFocus && presentation.selection.isCollapsed
  }

  package var selectionRects: [CellRect] {
    if let selectedRange { return layoutMap.selectionRects(for: selectedRange) }
    return [.init(origin: caretAnchor, size: .init(width: 1, height: 1))]
  }

  private var selectedRange: TextRange? {
    guard presentation.isFocused, !presentation.selection.isCollapsed, !isShowingPrompt else {
      return nil
    }
    return presentation.selection.range
  }

  package init(
    value: TextInputValue,
    traits: TextInputTraits,
    prompt: String?,
    isFocused: Bool,
    cursorFollowsFocus: Bool,
    width: Int?, spellingRanges: [Range<Int>] = [],
    cache: TextInputLayoutCache = .init(),
    revision: UInt64? = nil
  ) {
    let shouldShowPrompt = value.text.isEmpty && prompt != nil
    let source =
      traits.isSecure && !shouldShowPrompt
      ? cache.maskedSource(count: value.source.count)
      : (shouldShowPrompt ? prompt ?? "" : value.text)
    let options = TextInputLayoutOptions(
      wrapping: traits.isMultiline || width != nil ? .word : .none)
    // A prompt can change independently of the editing session's revision.
    let sourceRevision = shouldShowPrompt ? nil : revision
    self.layoutMap = cache.layout(
      for: source, width: width, options: options, isPrompt: shouldShowPrompt,
      revision: sourceRevision)
    self.presentation = TextInputLayoutContent(
      text: source, selection: value.selection, options: options,
      cache: cache, isFocused: isFocused, cursorFollowsFocus: cursorFollowsFocus,
      isPrompt: shouldShowPrompt, isField: !traits.isMultiline, spellingRanges: spellingRanges,
      revision: sourceRevision)

    var fallback = source
    if isFocused && value.selection.isCollapsed && !shouldShowPrompt {
      let offset = value.selection.head.rawValue
      if offset == layoutMap.textCount {
        fallback.append("_")
      } else if !traits.isSecure && offset < layoutMap.textCount {
        let index = value.source.index(at: offset)
        if source[index].isNewline { fallback.insert("_", at: index) }
      }
    }
    self.fallbackDisplayText = fallback
  }

  package var displayRuns: [TextInputDisplayRun] {
    var runs: [TextInputDisplayRun] = []
    let selected = selectedRange
    let caret = shouldDrawSyntheticCaret ? presentation.selection.head.rawValue : nil
    for (offset, glyph) in presentation.text.enumerated() {
      let isCaret = caret == offset
      let range = TextRange(TextOffset(offset)..<TextOffset(offset + 1))
      let highlighted = selected?.intersects(range) == true || (isCaret && !glyph.isNewline)
      if isCaret && glyph.isNewline && !isShowingPrompt {
        runs.append(.init(text: "_", isSelected: false))
      }
      if let last = runs.indices.last, runs[last].isSelected == highlighted {
        runs[last].text.append(glyph)
      } else {
        runs.append(.init(text: String(glyph), isSelected: highlighted))
      }
    }
    if caret == layoutMap.textCount && !isShowingPrompt {
      runs.append(.init(text: "_", isSelected: false))
    }
    return runs
  }
}
