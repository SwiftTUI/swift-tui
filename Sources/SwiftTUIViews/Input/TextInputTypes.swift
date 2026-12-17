import SwiftTUICore

/// Text and editing state owned by text input controls.
package struct TextInputValue: Equatable, MemoReplacementValue {
  package let source: TextInputSource
  package var text: String { source.text }
  package var selection: TextSelection
  package var preferredVisualColumn: Int?

  package init(
    text: String = "",
    selection: TextSelection? = nil,
    preferredVisualColumn: Int? = nil
  ) {
    self.init(
      source: TextInputSource(text), selection: selection,
      preferredVisualColumn: preferredVisualColumn)
  }

  package init(
    source: TextInputSource, selection: TextSelection? = nil,
    preferredVisualColumn: Int? = nil
  ) {
    self.source = source
    self.selection = selection ?? .caret(at: TextOffset(source.count))
    self.preferredVisualColumn = preferredVisualColumn
  }

  package func synchronized(with externalText: String) -> TextInputValue {
    guard !externalText.hasSameEditingBytes(as: text) else {
      return clampingSelection()
    }

    if externalText == text {
      // Preserve a valid source selection across a byte-only normalization
      // of an archived value. The live session tracks replacements separately.
      return TextInputValue(
        text: externalText, selection: selection, preferredVisualColumn: preferredVisualColumn
      ).clampingSelection()
    }
    // The external text diverged from the control's own editing state: the
    // binding was written programmatically or retargeted to a different
    // source. The retained caret describes an offset into the OLD text, so
    // carrying it over lands mid-string in unrelated content — start fresh
    // with the caret at the end, exactly as an initial bind does.
    return TextInputValue(text: externalText)
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.selection == rhs.selection && lhs.preferredVisualColumn == rhs.preferredVisualColumn
      && lhs.text.hasSameEditingBytes(as: rhs.text)
  }

  package func clampingSelection() -> TextInputValue {
    let upperBound = TextOffset(source.count)
    let clampedRange = selection.range.clamped(to: upperBound)
    var copy = self
    copy.selection = TextSelection(
      anchor: min(selection.anchor, clampedRange.upperBound),
      head: min(selection.head, clampedRange.upperBound),
      anchorAffinity: selection.anchorAffinity, headAffinity: selection.headAffinity
    )
    return copy
  }
}

package enum TextInputSubmitBehavior: Equatable, Sendable {
  case submit
  case newline
}

/// Static behavior for a text input control.
package struct TextInputTraits: Equatable, Sendable {
  package var isMultiline: Bool
  package var isSecure: Bool
  package var acceptsTab: Bool
  package var submitBehavior: TextInputSubmitBehavior
  package var lineLimit: Int?

  package init(
    isMultiline: Bool,
    isSecure: Bool = false,
    acceptsTab: Bool = false,
    submitBehavior: TextInputSubmitBehavior = .submit,
    lineLimit: Int? = nil
  ) {
    self.isMultiline = isMultiline
    self.isSecure = isSecure
    self.acceptsTab = acceptsTab
    self.submitBehavior = submitBehavior
    self.lineLimit = lineLimit
  }

  package static let singleLine = TextInputTraits(isMultiline: false)
  package static let multiline = TextInputTraits(
    isMultiline: true,
    submitBehavior: .newline
  )
  package static let secureField = TextInputTraits(
    isMultiline: false,
    isSecure: true
  )
}

package enum TextGranularity: Equatable, Sendable {
  case character
  case word
  case line
}

package enum TextInputCommand: Equatable, Sendable {
  case insertText(String)
  case deleteBackward(granularity: TextGranularity)
  case deleteForward(granularity: TextGranularity)
  case move(TextEditingMovement, selecting: Bool)
  case delete(to: TextEditingMovement)
  case select(TextEditingUnit)
  case replaceSelection(String)
  case setSelection(TextSelection)
  case selectAll
  case copySelection
  case cutSelection
  case pasteClipboard
}

package struct TextInputMutation: Equatable, Sendable {
  package var value: TextInputValue
  package var change: TextSourceChange?
  package var changedRange: TextRange?
  package var insertedText: String
  var overwroteText = false
  package var clipboardText: String?
  package var shouldWriteBinding: Bool
  package var shouldRequestFrame: Bool

  package init(
    value: TextInputValue,
    change: TextSourceChange? = nil,
    changedRange: TextRange? = nil,
    insertedText: String = "",
    clipboardText: String? = nil,
    shouldWriteBinding: Bool = false,
    shouldRequestFrame: Bool = false
  ) {
    self.value = value
    self.change = change
    self.changedRange = changedRange
    self.insertedText = insertedText
    self.clipboardText = clipboardText
    self.shouldWriteBinding = shouldWriteBinding
    self.shouldRequestFrame = shouldRequestFrame
  }
}
