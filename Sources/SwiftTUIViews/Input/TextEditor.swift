import SwiftTUICore

/// A multiline plain-text editor with directed selection, history and remappable commands.
///
/// A displayed row may end at a soft wrap. Use a selection binding to preserve
/// which side of a wrap owns the caret. Use a distinct view identity for
/// each document when switching between anonymous bindings with equal values.
public struct TextEditor: PrimitiveView, IterativeResolvableView {
  /// The document being edited.
  public var text: Binding<String>
  private let selection: Binding<TextEditorSelection?>?
  @State private var scrollPosition = ScrollCellOffset.zero
  @State private var textInputValue = TextInputValue()
  @State(initialValueFactory: { TextEditingSession() }, dormantPolicy: .transient)
  private var editingSession: TextEditingSession
  private let authoringScope: StateOwnerScope?

  /// Creates an editor with its initial caret at the end of the document.
  public init(text: Binding<String>) {
    self.text = text
    selection = nil
    authoringScope = currentStateOwnerScope()
  }

  /// Creates an editor with a two-way selection. Set the selection to nil
  /// to request the natural caret at the end without changing focus.
  public init(text: Binding<String>, selection: Binding<TextEditorSelection?>) {
    self.text = text
    self.selection = selection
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
    let ownerIdentity = context.identity
    let editor = registerTextInputBinding(
      text, value: $textInputValue, session: editingSession, selection: selection,
      traits: .multiline, isFocused: isFocused, authoringScope: authoringScope, in: context)
    let synchronizedValue = editor.displayValue
    let options = editor.options.layout
    let panel = editor.panelPresentation
    let presentation = TextInputLayoutContent(
      text: synchronizedValue.text, selection: synchronizedValue.selection,
      options: options, cache: editingSession.cache,
      isFocused: isFocused && !panel.capturesInput, cursorFollowsFocus: cursorFollowsFocus,
      spellingRanges: editingSession.spellingRanges, revision: editingSession.displayRevision)

    let position = $scrollPosition
    let configuration = TextEditorStyleConfiguration(
      editorContent: .init(stateOwnerScope: authoringScope) {
        ScrollView(
          options.wrapping == .none ? [.horizontal, .vertical] : .vertical, position: position
        ) {
          TextInputContent(presentation: presentation, ownerIdentity: ownerIdentity)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(chrome.foregroundStyle)
            .opacity(chrome.opacity)
        }
        .fittingContent()
        .focusable(false)
        // Wrapping, scrolling, and the caret map remain one protected slot.
        // Measuring inside the viewport also handles arbitrary style padding.
        .ambientTextAttributesReset()
        .overlay(alignment: panel.alignment) { panel }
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
      metadata = editor.accessibilityMetadata(metadata)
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
