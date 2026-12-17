import SwiftTUICore

/// Ephemeral state of one mounted control. Only the source and directed
/// selection live in the control's persistent state slot. Effects, document
/// identity and caches are newly allocated after a dormant tab is restored.
@MainActor
final class TextEditingSession: MemoVersionedState {
  /// Only the inactive projection can be served during an ancestor animation.
  /// Its text, selection and decorations come from the document and spelling
  /// ranges. The controller and caches are dispatch resources, not view inputs.
  private var idleVersion: StateValueIdentity?
  var memoReadVersion: StateValueIdentity? {
    guard initialized, !wasFocused, !isPublishing, marked == nil, panel == nil, status == nil,
      pointer.press == nil, languageTask == nil, clipboard == nil
    else { return nil }
    if let idleVersion { return idleVersion }
    let token = StateValueIdentity()
    idleVersion = token
    return token
  }

  struct Marked {
    var value: TextInputValue
    var owner: ObjectIdentifier?
    var revision: UInt64
  }

  struct PendingClipboard {
    var request: EditorClipboardRequest
    var local: Bool
    var selection: TextSelection
    var revision: UInt64
    var focusGeneration: UInt64
    var deadline: MonotonicInstant
  }

  let cache = TextInputLayoutCache()
  // A matching identity lets a browser distinguish an intentional typing
  // transform from an unrelated binding or selection change. Never retain
  // document bytes in an acknowledgement.
  var typingTransformation: StateValueIdentity?
  var document = TextEditingDocument(value: .init()) {
    didSet {
      idleVersion = nil
      typingTransformation = nil
    }
  }
  var documentToken = StateValueIdentity()
  var displayRevision: UInt64 = 0 {
    didSet { idleVersion = nil }
  }
  var focusGeneration: UInt64 = 0
  var bindingSource: AnyID?
  var bindingVersion: StateValueIdentity?
  var selectionVersion: StateValueIdentity?
  var selectionEcho: TextEditorSelection?
  var initialized = false
  var wasFocused = false {
    didSet {
      if oldValue != wasFocused { idleVersion = nil }
    }
  }
  var previousOptions: TextEditorOptions?
  var previousWidth: Int?
  var isPublishing = false
  var marked: Marked?
  var clipboard: PendingClipboard?
  var clipboardSequence: UInt64 = 0
  var clipboardTimeout: FrameDeadlineHandle?
  var panel: EditorPanel?
  var status: String? {
    didSet {
      if status == nil {
        statusDeadline = nil
        statusTimeout?.cancel()
      }
    }
  }
  var statusDeadline: MonotonicInstant?
  var statusTimeout: FrameDeadlineHandle?
  var convention: TextEditingConvention = .terminal
  var transport: KeyEventTransport = .unknown
  var shortcuts: EditorShortcutLabels?
  var shortcutClient: ObjectIdentifier?

  func noteClient(key: KeyEventMetadata? = nil) {
    if let key {
      convention = key.convention
      transport = key.transport
    } else if let convention = TextEditingClient.current?.convention {
      self.convention = convention
      transport = .browser
    } else {
      return
    }
    shortcutClient = transport == .browser ? TextEditingClient.current?.id : nil
  }

  var spellingRanges: [Range<Int>] = [] {
    didSet { idleVersion = nil }
  }
  var languageTask: Task<Void, Never>?
  var languageGeneration: UInt64 = 0
  private var language: TextEditingServices.LanguageConfiguration?
  var learnedWords: Set<String> = []
  var ignoredWords: Set<String> = []
  var find = EditorSearch()
  var pointer = EditorPointerState()
  weak var controller: TextInputController?

  func cancelClipboard() {
    clipboard = nil
    clipboardTimeout?.cancel()
  }

  // A removed view can leave the graph without another focus resolution.
  deinit { languageTask?.cancel() }

  func configureLanguage(_ services: TextEditingServices) {
    let configuration = services.languageConfiguration
    guard language != configuration else { return }
    if panel?.isAssistance == true { closePanel() }
    if language?.locale != configuration.locale {
      ignoredWords.removeAll()
      learnedWords.removeAll()
    }
    spellingRanges.removeAll()
    language = configuration
  }

  func cancelLanguageRequest() {
    languageTask?.cancel()
    languageTask = nil
    languageGeneration &+= 1
  }

  func closePanel() {
    panel = nil
    cancelLanguageRequest()
  }

  func endInteraction() {
    document.endInteraction()
    focusGeneration &+= 1
    cancelClipboard()
    closePanel()
    pointer.cancel()
    status = nil
  }

  func clearComposition() {
    if marked != nil {
      marked = nil
      displayRevision &+= 1
    }
  }

  /// Reconcile at resolve and again immediately before a dispatch. Binding
  /// identity distinguishes equal-valued documents. A version token can
  /// certify an unchanged @State string without walking it on every movement.
  @discardableResult
  func synchronize(
    text: Binding<String>, retained: Binding<TextInputValue>,
    selection: Binding<TextEditorSelection?>?, options: TextEditorOptions, isSecure: Bool = false
  ) -> Bool {
    guard !isPublishing else { return false }
    // Read the binding even when the stored version is current. Only this
    // read registers the editor as a dependent of an external state slot.
    let external = text.wrappedValue
    let version = text.valueIdentity?()
    let selectionStamp = selection?.valueIdentity?()
    let supplied = selection?.wrappedValue
    // A member binding inherits the entire owner's version. A store to
    // another member is not a request to move the caret. Reapplying an
    // equal selection is meaningful only for a directly owned state slot.
    let selectionChanged: Bool
    if let stamp = selectionStamp, stamp !== selectionVersion,
      let source = selection?.bindingSourceID, source == source.derivationRoot
    {
      selectionChanged = true
    } else {
      selectionChanged = selection != nil && supplied != selectionEcho
    }
    let replaced = initialized && bindingSource != text.bindingSourceID
    let unchanged = initialized && !replaced && version != nil && version === bindingVersion
    let differs = !unchanged && !external.hasSameEditingBytes(as: document.value.text)
    let reset = !initialized || replaced || differs
    if reset {
      let initial: TextInputValue
      if !initialized {
        initial = retained.wrappedValue.synchronized(with: external)
      } else {
        initial = TextInputValue(text: external)
      }
      endInteraction()
      clearComposition()
      // A secure proxy has no value mirror with which to validate pre-focus
      // input. Expire its target on external replacement. Our own published
      // writes already agree with the document and never trigger this reset.
      if replaced || (initialized && isSecure && differs) {
        documentToken = StateValueIdentity()
        learnedWords.removeAll()
      }
      ignoredWords.removeAll()
      spellingRanges.removeAll()
      find = .init()
      document = TextEditingDocument(
        value: initial, overwrite: options.overwrite,
        revision: initialized ? document.revision &+ 1 : 0)
      displayRevision &+= 1
      previousWidth = nil
    }
    if selectionChanged || (!initialized && selection != nil) {
      clearComposition()
      cancelClipboard()
      closePanel()
      pointer.cancel()
      let count = document.value.source.count
      document.place(supplied?.clamped(to: count) ?? .caret(at: TextOffset(count)))
    }
    if previousOptions != options {
      if previousOptions?.layout != options.layout { document.resetColumn() }
      if !options.isEditable {
        clearComposition()
        cancelClipboard()
        closePanel()
      }
      document.configure(options: options, previous: previousOptions)
    }
    previousOptions = options
    bindingSource = text.bindingSourceID
    bindingVersion = version
    selectionEcho = supplied
    selectionVersion = selectionStamp
    initialized = true
    return reset || selectionChanged
  }
}
