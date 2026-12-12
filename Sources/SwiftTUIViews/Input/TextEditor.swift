import SwiftTUICore

/// A focusable multiline text editor that accepts terminal keyboard input.
public struct TextEditor: PrimitiveView, IterativeResolvableView {
  public var text: Binding<String>
  @State private var scrollPosition = ScrollCellOffset.zero
  @State private var textInputValue = TextInputValue()
  private let authoringScope: StateOwnerScope?

  public init(text: Binding<String>) {
    self.text = text
    authoringScope = currentStateOwnerScope()
  }

  package func makeResolveWork(
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    return withDynamicPropertyUpdateScope(self, for: context) {
      resolvedNode(in: context).map { [$0] }
    }
  }
}

extension TextEditor {
  private func resolvedNode(
    in context: ResolveContext
  ) -> ResolveWork<ResolvedNode> {
    let styleEnvironment = context.environmentValues.styleEnvironmentSnapshot
    let isFocused =
      context.environmentValues.focusedIdentity(comparedAgainst: [context.identity])
      == context.identity
    let showsFocusEffect = context.environmentValues.isFocusEffectEnabled
    let isEnabled = context.environmentValues.isEnabled
    let cursorFollowsFocus = context.environmentValues.cursorFollowsFocus
    let chrome = textInputChrome(
      styleEnvironment: styleEnvironment,
      isEnabled: isEnabled,
      isFocused: isFocused && showsFocusEffect
    )
    let synchronizedValue = textInputValue.synchronized(with: text.wrappedValue)

    // The movement layout map must wrap at the same width the inner `Text`
    // actually renders at, so Up/Down move the caret by VISUAL line. That width
    // is only known after layout places the editor, so the closure reads it at
    // key-dispatch time from the last committed frame, which is the frame on
    // the screen. It is `nil` (unwrapped, one visual line per logical line)
    // only before the first commit.
    let ownerIdentity = context.identity
    let graph = context.viewGraph
    registerTextInputBinding(
      text,
      value: $textInputValue,
      traits: .multiline,
      layout: { [weak graph] value in
        TextInputDisplay(
          value: value,
          traits: .multiline,
          prompt: nil,
          isFocused: isFocused,
          cursorFollowsFocus: cursorFollowsFocus,
          width: graph?.committedTextInputContentWidths[ownerIdentity]
        ).layoutMap
      },
      authoringScope: authoringScope,
      in: context
    )

    // Text performs visible wrapping. Carry the source caret offset to semantic
    // extraction, where the current placed width is available even on the first
    // frame and immediately after a resize.
    let display = TextInputDisplay(
      value: synchronizedValue,
      traits: .multiline,
      prompt: nil,
      isFocused: isFocused,
      cursorFollowsFocus: cursorFollowsFocus,
      width: nil
    )

    let position = $scrollPosition
    let configuration = TextEditorStyleConfiguration(
      editorContent: .init(stateOwnerScope: authoringScope) {
        ScrollView(.vertical, position: position) {
          VStack(alignment: .leading, spacing: 0) {
            TextInputContent(
              displayText: display.displayText,
              displayRuns: display.displayRuns,
              ownerIdentity: ownerIdentity,
              caretAnchor: display.caretAnchor,
              wrappedCaretOffset: synchronizedValue.selection.head.rawValue,
              accessibilityText: .init(
                text: synchronizedValue.text,
                anchor: synchronizedValue.selection.anchor.rawValue,
                head: synchronizedValue.selection.head.rawValue,
                displayText: display.displayText)
            )
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(chrome.foregroundStyle)
            .opacity(chrome.opacity)
          }
          // The caret map must wrap at the width the text is placed at. The
          // scroll body proposes its viewport minus a reserved indicator
          // track and any scroll-style insets, which the ScrollView's own
          // width does not reflect, so the content fills that proposal and
          // names the editor whose width it has.
          .frame(maxWidth: .infinity, alignment: .leading)
          .layoutMetadata(LayoutMetadata().holdingTextInputContent(of: ownerIdentity))
        }
        .fittingContent()
        .focusable(false)
        // Wrapping, scrolling, and the caret map remain one protected slot.
        // Measuring inside the viewport also handles arbitrary style padding.
        .ambientTextAttributesReset()
      },
      isEnabled: isEnabled,
      isFocused: isFocused,
      showsFocusEffect: showsFocusEffect,
      styleEnvironment: styleEnvironment
    )
    return context.environmentValues.textEditorStyle.resolveBody(
      configuration: configuration, in: context.child(component: .named("TextEditorBody"))
    ).map { child in

      var metadata = focusableControlMetadata(
        focusInteractions: .edit,
        accessibilityRole: .textEditor
      )
      // The editor is ONE focus stop. Its body embeds a ScrollView, whose content
      // (and transient scroll indicator) would otherwise emit their own top-level
      // focus regions — putting the editor's internals on the Tab ring. Seal the
      // descendants: the editor's own region stays, wheel scrolling still routes
      // through the scroll role, and caret-driven scrolling uses the editor's own
      // scroll-position binding, none of which need descendant focus regions.
      metadata.sealsFocusDescendants = true
      metadata.accessibilityControl = .init(
        actions: [.focus, .setValue, .editText, .selectText], value: .text(text.wrappedValue))
      return ResolvedNode(
        identity: context.identity,
        kind: .view(.textEditor),
        children: [child],
        environmentSnapshot: context.environment,
        transactionSnapshot: context.transaction,
        semanticMetadata: metadata
      )

    }
  }
}
