import SwiftTUICore

/// Ephemeral state of one mounted control. Only the source and directed
/// selection live in the control's persistent state slot. Effects, document
/// identity and caches are newly allocated after a dormant tab is restored.
@MainActor
final class TextEditingSession {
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
  var document = TextEditingDocument(value: .init())
  var documentToken = StateValueIdentity()
  var displayRevision: UInt64 = 0
  var focusGeneration: UInt64 = 0
  var bindingSource: AnyID?
  var bindingVersion: StateValueIdentity?
  var selectionVersion: StateValueIdentity?
  var selectionEcho: TextEditorSelection?
  var initialized = false
  var wasFocused = false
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

  func noteClient() {
    if let convention = TextEditingClient.current?.convention {
      self.convention = convention
      transport = .browser
    }
  }
  var spellingRanges: [Range<Int>] = []
  var languageTask: Task<Void, Never>?
  var languageGeneration: UInt64 = 0
  private var language: String?
  private var providerOperations: Set<TextEditingServiceRequest.Operation> = []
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
    guard language != services.locale || providerOperations != services.operations else { return }
    if panel?.isAssistance == true { closePanel() }
    if language != services.locale {
      ignoredWords.removeAll()
      learnedWords.removeAll()
    }
    spellingRanges.removeAll()
    language = services.locale
    providerOperations = services.operations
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
    selection: Binding<TextEditorSelection?>?, options: TextEditorOptions
  ) -> Bool {
    guard !isPublishing else { return false }
    let version = text.valueIdentity?()
    let selectionStamp = selection?.valueIdentity?()
    let supplied = selection?.wrappedValue
    let selectionChanged =
      selection != nil
      && (supplied != selectionEcho
        || (selectionStamp != nil && selectionStamp !== selectionVersion))
    let replaced = initialized && bindingSource != text.bindingSourceID
    let unchanged = initialized && !replaced && version != nil && version === bindingVersion
    let external = unchanged ? document.value.text : text.wrappedValue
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
      if replaced {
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
