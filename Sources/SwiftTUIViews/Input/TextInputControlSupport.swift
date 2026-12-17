import SwiftTUICore

@MainActor
func registerTextInputBinding(
  _ binding: Binding<String>,
  value: Binding<TextInputValue>,
  session: TextEditingSession,
  selection: Binding<TextEditorSelection?>? = nil,
  traits: TextInputTraits,
  isFocused: Bool,
  authoringScope: StateOwnerScope?,
  in context: ResolveContext
) -> TextInputController {
  let intake = HandlerDescriptorIntake(
    context: context, fallbackAuthoringScope: authoringScope)
  let editor = TextInputController(
    text: binding, retained: value, session: session, selection: selection, traits: traits,
    isFocused: isFocused, dispatch: intake.deferredDispatch, context: context)
  guard editor.enabled else { return editor }
  intake.registerAction(
    identity: context.identity, accessibilityHandler: { editor.accessibility($0) },
    handler: { false })
  intake.registerKeyPressHandler(
    identity: context.identity, requiresFocusedTarget: true, editor: editor
  ) { editor.handle($0) }
  intake.registerPasteHandler(identity: context.identity) { editor.paste($0) }
  editor.registerPointer(using: intake, in: context)
  return editor
}

/// One dispatch target for built-in controls, accessibility actions, menus,
/// native edits, and pointer interactions. Stored handlers own this object.
/// References to the registries that own them are weak.
@MainActor
final class TextInputController: TextEditingEndpoint {
  let text: Binding<String>
  let retained: Binding<TextInputValue>
  let selection: Binding<TextEditorSelection?>?
  let traits: TextInputTraits
  let reader: TextEditorReaderScope?
  let session: TextEditingSession
  let identity: Identity
  let options: TextEditorOptions
  let map: TextEditingKeymap
  let services: TextEditingServices
  let boundary: TextEditorBoundaryAction?
  let submit: SubmitAction?
  let writeClipboard: ClipboardWriteAction
  let readClipboard: ClipboardReadAction
  let dispatch: HandlerDescriptorIntake.DeferredDispatch
  let enabled: Bool
  let focused: Bool
  let token: StateValueIdentity
  weak var graph: ViewGraph?
  weak var keys: KeyHandlerRegistry?
  weak var scroll: ScrollPositionRegistry?
  weak var invalidator: (any Invalidating)?
  func now() -> MonotonicInstant { keys?.editingClock?() ?? .now() }

  var value: TextInputValue { session.document.value }
  var displayValue: TextInputValue { session.marked?.value ?? value }
  var documentID: ObjectIdentifier { ObjectIdentifier(token) }
  var revision: UInt64 { session.document.revision }
  var isSecure: Bool { traits.isSecure }
  var isEditable: Bool { enabled && options.isEditable }
  var clipboardRequest: EditorClipboardRequest? { session.clipboard?.request }
  var viewport: TextInputViewport? { graph?.committedTextInputViewports[identity] }
  var tokenizer: TextWordTokenizer { isSecure ? .unicode : services.tokenizer }
  var reducer: TextInputReducer { TextInputReducer(tokenizer: tokenizer) }
  var appClipboard: TextEditingClipboard? {
    TextEditingClient.current?.clipboard ?? session.panel?.client?.clipboard
      ?? keys?.editingClipboard
  }

  init(
    text: Binding<String>, retained: Binding<TextInputValue>, session: TextEditingSession,
    selection: Binding<TextEditorSelection?>?, traits: TextInputTraits, isFocused: Bool,
    dispatch: HandlerDescriptorIntake.DeferredDispatch, context: ResolveContext
  ) {
    self.text = text
    self.retained = retained
    self.selection = selection
    self.session = session
    self.traits = traits
    self.dispatch = dispatch
    identity = context.identity
    graph = context.viewGraph
    keys = context.liveKeyHandlerRegistry
    scroll = context.liveScrollPositionRegistry
    invalidator = context.invalidationProxy?.invalidator
    let environment = context.environmentValues
    reader = traits.isSecure ? nil : environment.textEditorReaderScope
    enabled = environment.isEnabled
    focused = isFocused && enabled
    options = environment.textEditorOptions
    map = environment.textEditingKeymap
    services = environment.textEditingServices
    boundary = environment.editorBoundaryAction
    submit = environment.submitAction
    readClipboard = environment.clipboardReadAction
    writeClipboard = environment.clipboardWriteAction

    // Establish the persistent slot as a render dependency even when a
    // versioned external binding certifies an unchanged document.
    _ = retained.wrappedValue
    let wasInitialized = session.initialized
    let changed = session.synchronize(
      text: text, retained: retained, selection: selection, options: options,
      isSecure: traits.isSecure)
    token = session.documentToken
    if !traits.isSecure { session.configureLanguage(services) }
    session.controller = self
    if session.pointer.timer == nil { session.pointer.timer = context.makeGestureDeadline?() }
    if session.clipboardTimeout == nil { session.clipboardTimeout = context.makeGestureDeadline?() }
    if session.statusTimeout == nil { session.statusTimeout = context.makeGestureDeadline?() }
    if !enabled || (session.wasFocused && !focused) {
      session.endInteraction()
      if !enabled { session.clearComposition() } else { finalizeCompositionAfterFocusLoss() }
    }
    let wasFocused = session.wasFocused
    session.wasFocused = focused
    if changed, let selection, let supplied = selection.wrappedValue {
      let effective = TextEditorSelection(value.selection)
      if supplied != effective {
        // Publishing while resolving a view would be a render-time write.
        // The task rechecks both the target and the external request.
        let expected = revision
        Task { @MainActor [weak session] in
          guard let self = session?.controller, self.revision == expected,
            self.token === session?.documentToken, self.selection?.wrappedValue == supplied,
            self.value.selection == effective.clamped(to: self.value.source.count)
          else { return }
          self.publishSelection()
        }
      }
    }
    if focused && (changed || !wasInitialized || !wasFocused) { reveal() }
  }

  func commitEditorFocus() -> Set<Identity> {
    guard enabled, let reader else { return [] }
    reader.register(self)
    return reader.observers
  }

  func synchronize() -> Bool {
    let changed = session.synchronize(
      text: text, retained: retained, selection: selection, options: options,
      isSecure: traits.isSecure)
    if changed { reveal() }
    return changed
  }

  func invalidate() {
    var affected: Set<Identity> = [identity]
    if let reader { affected.formUnion(reader.observers) }
    invalidator?.requestInvalidation(of: affected)
  }

  func reveal() {
    if traits.isMultiline { scroll?.requestTextInputReveal(identity) }
  }

  func layout() -> TextInputLayoutMap? {
    guard !isSecure else { return nil }
    let configuration = traits.isMultiline ? options.layout : .init(wrapping: .none)
    let current = viewport
    let width = current?.viewportRect.size.width
    if width != session.previousWidth {
      session.document.resetColumn()
      session.previousWidth = width
    }
    return session.cache.layout(
      for: displayValue.text, viewport: current, options: configuration,
      revision: session.displayRevision)
  }

  /// Publish only a final source and selection. Set the echo before calling
  /// application code, then reconcile a transformed binding before the next
  /// operation can observe an invalid undo chain.
  func publish(_ mutation: TextInputMutation, from original: TextInputValue) {
    guard !session.isPublishing else { return }
    session.isPublishing = true
    session.status = nil
    if mutation.shouldWriteBinding {
      session.displayRevision &+= 1
      session.cancelClipboard()
      session.cancelLanguageRequest()
      session.spellingRanges.removeAll()
      session.pointer.cancel()
      if let change = mutation.change, !isSecure {
        session.cache.recordChange(
          from: original.text, to: value.text, replacing: change.range, with: change.inserted,
          revision: session.displayRevision)
      }
      let expected = value.text
      text.wrappedValue = expected
      let accepted = text.wrappedValue
      if !accepted.hasSameEditingBytes(as: expected) {
        session.document = TextEditingDocument(
          value: .init(text: accepted), overwrite: options.overwrite, revision: revision &+ 1)
        session.displayRevision &+= 1
        session.closePanel()
      }
      session.bindingVersion = text.valueIdentity?()
      if session.document.historyWasBroken { status("Edit exceeds the undo limit") }
    }
    if original.selection != value.selection {
      session.cancelClipboard()
      session.cancelLanguageRequest()
    }
    if mutation.shouldWriteBinding || original.selection != value.selection
      || original.preferredVisualColumn != value.preferredVisualColumn
    {
      retained.wrappedValue = value
      publishSelection()
    }
    session.isPublishing = false
    reveal()
    if mutation.shouldRequestFrame { invalidate() }
  }

  func publishSelection() {
    guard let selection else { return }
    let effective = TextEditorSelection(value.selection)
    guard selection.wrappedValue != effective else { return }
    session.selectionEcho = effective
    selection.wrappedValue = effective
    session.selectionVersion = selection.valueIdentity?()
  }

  func place(_ selection: TextSelection) {
    let original = value
    session.document.place(selection)
    publish(.init(value: value, shouldRequestFrame: true), from: original)
  }

  func applyMutation(_ mutation: TextInputMutation) {
    guard !mutation.shouldWriteBinding || isEditable else { return }
    let original = value
    session.document.apply(mutation, traits: traits, options: options, now: now())
    publish(mutation, from: original)
  }

  func status(_ text: String) {
    if !isSecure {
      session.status = text
      let deadline = now().advanced(by: .seconds(3))
      session.statusDeadline = deadline
      session.statusTimeout?.request(deadline)
      AccessibilityAnnouncer.announce(text)
    }
    invalidate()
  }

  func scrollByCommand(_ direction: TextEditingScroll) {
    guard let layout = layout() else { return }
    let page = max(1, layout.viewport.size.height - 1)
    let owner = viewport?.scrollIdentity ?? identity
    switch direction {
    case .start: _ = scroll?.scrollTo(y: 0, scopeIdentity: owner)
    case .end: _ = scroll?.scrollTo(y: layout.contentSize.height, scopeIdentity: owner)
    case .up: _ = scroll?.scrollBy(y: -1, scopeIdentity: owner)
    case .down: _ = scroll?.scrollBy(y: 1, scopeIdentity: owner)
    case .pageUp: _ = scroll?.scrollBy(y: -page, scopeIdentity: owner)
    case .pageDown: _ = scroll?.scrollBy(y: page, scopeIdentity: owner)
    }
    invalidate()
  }
}
