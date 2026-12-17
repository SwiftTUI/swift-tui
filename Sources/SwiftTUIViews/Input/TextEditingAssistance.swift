import SwiftTUICore

private enum WritingResult: Sendable {
  case missing
  case marks([Range<Int>])
  case suggestions(Range<Int>, [String])
  case definition(String)
}

/// Owns an immutable snapshot for the duration of one request, never a view,
/// binding or registry. External providers receive individual tokens only.
private struct WritingRequest: Sendable {
  let services: TextEditingServices
  let source: TextInputSource
  let revision: UInt64
  let operation: TextEditingServiceRequest.Operation
  let range: Range<Int>?
  let completionWord: Range<Int>?
  let exceptions: Set<String>

  @concurrent
  func resolve() async -> WritingResult {
    if operation == .spelling {
      var marks: [Range<Int>] = []
      var checked: [String: Bool] = [:]
      for range in source.words(tokenizer: services.tokenizer) {
        if Task.isCancelled { return .missing }
        let word = source.substring(range)
        guard word.utf8.count <= 256, word.contains(where: \.isLetter),
          !exceptions.contains(word.lowercased())
        else { continue }
        if checked[word] == nil {
          let response = await services.answer(
            .init(
              operation: .spelling, locale: services.locale,
              text: word, range: range, revision: revision))
          guard case .spelledCorrectly(let result) = response else { return .missing }
          checked[word] = result
        }
        if checked[word] == false { marks.append(range) }
      }
      return .marks(marks)
    }

    guard let range else { return .missing }
    let text = source.substring(range)
    guard !text.isEmpty, text.utf8.count <= 4096 else { return .missing }
    // A provider needs only the prefix. Acceptance replaces the entire
    // token under the caret so its old suffix is never appended twice.
    let current = completionWord.map { source.substring($0) } ?? text
    var candidates: [String] = []
    func add(_ word: String) {
      guard !word.isEmpty, word.utf8.count <= 4096, word != text, word != current,
        !candidates.contains(word), candidates.count < 32
      else { return }
      candidates.append(word)
    }
    if operation == .completion {
      let prefix = text.lowercased()
      for item in source.words(tokenizer: services.tokenizer) {
        if Task.isCancelled { return .missing }
        let word = source.substring(item)
        if word.lowercased().hasPrefix(prefix) && word.lowercased() != prefix { add(word) }
      }
      for word in exceptions.sorted() where word.hasPrefix(prefix) { add(word) }
    }
    guard !Task.isCancelled else { return .missing }
    let response = await services.answer(
      .init(
        operation: operation, locale: services.locale, text: text, range: range, revision: revision)
    )
    switch response {
    case .definition(let definition) where operation == .lookup && !definition.isEmpty:
      return .definition(String(definition.prefix(16_384)))
    case .suggestions(let options) where operation != .lookup:
      for suggestion in options.prefix(32) { add(suggestion) }
    default:
      if candidates.isEmpty { return .missing }
    }
    return .suggestions(completionWord ?? range, candidates)
  }
}

extension TextInputController {
  private func wordRange() -> Range<Int>? {
    let selection = value.selection
    if !selection.isCollapsed { return selection.range.offsets }
    return value.source.word(at: selection.head.rawValue, tokenizer: tokenizer)
  }

  func requestLanguageService(_ command: TextEditingCommand) -> TextEditingResult {
    guard !isSecure else { return .unavailable }
    let operation: TextEditingServiceRequest.Operation
    switch command.operation {
    case .learnWord, .ignoreWord:
      guard let range = wordRange() else { return .unavailable }
      let word = value.source.substring(range).lowercased()
      guard word.utf8.count <= 256 else { return .unavailable }
      if command == .learnWord {
        session.learnedWords.insert(word)
      } else {
        session.ignoredWords.insert(word)
      }
      let source = value.source
      session.spellingRanges.removeAll { source.substring($0).lowercased() == word }
      status(command == .learnWord ? "Learned word" : "Ignoring word")
      return .consumed
    case .nextMisspelling where !session.spellingRanges.isEmpty:
      return nextMisspelling()
    case .nextMisspelling, .checkSpelling: operation = .spelling
    case .correctSpelling: operation = .correction
    case .complete: operation = .completion
    case .substitute: operation = .substitution
    case .lookup: operation = .lookup
    default: return .unavailable
    }
    let target = operation == .spelling ? nil : wordRange()
    let completionWord = operation == .completion && value.selection.isCollapsed ? target : nil
    let range = completionWord.map { $0.lowerBound..<value.selection.head.rawValue } ?? target
    guard operation == .spelling || range?.isEmpty == false else {
      status("Select a word first")
      return .unavailable
    }
    let request = WritingRequest(
      services: services, source: value.source, revision: revision, operation: operation,
      range: range, completionWord: completionWord,
      exceptions: session.learnedWords.union(session.ignoredWords))
    present(.loading)
    let generation = session.languageGeneration
    let focusGeneration = session.focusGeneration
    let selection = value.selection
    let id = documentID
    session.languageTask = Task { @MainActor [weak session] in
      let result = await request.resolve()
      guard !Task.isCancelled, let session, let editor = session.controller,
        session.languageGeneration == generation, session.focusGeneration == focusGeneration,
        session.panel?.kind == .loading, editor.enabled, !editor.isSecure,
        editor.documentID == id, editor.revision == request.revision,
        editor.value.selection == selection, editor.session.marked == nil,
        session.panel?.client?.clipboard.isCurrent != false,
        // A toolbar action can restore keyboard focus before the next render.
        // Check the live route, not the last rendered focus decoration.
        editor.keys?.currentFocus?() == editor.identity,
        editor.keys?.permitsEditorAction?(editor.identity) != false,
        editor.keys?.textEditor(identity: editor.identity)?.documentID == id
      else { return }
      editor.dispatch {
        guard !editor.synchronize(), editor.canPerform(command) else { return }
        editor.presentWritingResult(result, command: command)
      }
    }
    return .pending
  }

  private func presentWritingResult(_ result: WritingResult, command: TextEditingCommand) {
    session.languageTask = nil
    session.closePanel()
    switch result {
    case .missing:
      status("No \(services.name(for: command)) data for \(services.locale)")
    case .marks(let ranges):
      session.spellingRanges = ranges
      if command == .nextMisspelling {
        _ = nextMisspelling()
      } else {
        status(ranges.isEmpty ? "No spelling issues" : "\(ranges.count) spelling issues")
      }
    case .suggestions(let range, let choices):
      guard !choices.isEmpty else {
        status("No suggestions")
        return
      }
      present(.suggestions(range: range, choices: choices))
      if let text = panelPresentation.announcement { AccessibilityAnnouncer.announce(text) }
    case .definition(let definition):
      present(.definition(EditorDefinition(definition)))
      AccessibilityAnnouncer.announce(definition)
    }
  }

  private func nextMisspelling() -> TextEditingResult {
    let marks = session.spellingRanges
    let head = value.selection.range.offsets.upperBound
    guard let next = marks.first(where: { $0.lowerBound >= head }) ?? marks.first else {
      status("No spelling issues")
      return .consumed
    }
    place(.init(anchor: TextOffset(next.lowerBound), head: TextOffset(next.upperBound)))
    status("Misspelling")
    return .changed
  }

  /// Called only after a committed typing edit, before publication. The
  /// reducer records the rewrite separately, so Undo restores literal input.
  func smartEdit(after string: String) -> TextInputMutation? {
    guard !isSecure && isEditable, let last = string.last,
      options.smartQuotes || options.smartDashes || options.sentenceCapitalization
        || options.automaticCorrection
    else { return nil }
    let source = value.source
    let head = value.selection.head.rawValue
    guard head > 0, source.substring((head - 1)..<head) == String(last) else { return nil }
    let prior = source.text[..<source.index(at: head - 1)]
    func replace(_ lower: Int, with text: String) -> TextInputMutation {
      reducer.replace(value, range: lower..<head, with: text, traits: traits)
    }
    if options.smartQuotes && (last == "'" || last == "\"") {
      let opening = prior.last.map { $0.isWhitespace || "([{—".contains($0) } ?? true
      if last == "'" { return replace(head - 1, with: opening ? "‘" : "’") }
      return replace(head - 1, with: opening ? "“" : "”")
    }
    if options.smartDashes && last == "-" && prior.last == "-" {
      return replace(head - 2, with: "—")
    }
    if options.sentenceCapitalization && last.isLowercase {
      let previous = prior.reversed().first { !$0.isWhitespace || $0.isNewline }
      if previous.map({ $0.isNewline || ".!?。！？".contains($0) }) ?? true {
        return replace(head - 1, with: last.uppercased())
      }
    }
    if options.automaticCorrection && (last.isWhitespace || last.isPunctuation),
      let word = source.adjacentWord(at: head - 1, forward: false, tokenizer: tokenizer),
      word.upperBound == head - 1
    {
      let original = source.substring(word)
      let key = original.lowercased()
      guard !session.ignoredWords.contains(key), !session.learnedWords.contains(key),
        let replacement = services.automaticReplacement(for: key)
      else { return nil }
      let suggestion =
        original.first?.isUppercase == true
        ? replacement.prefix(1).uppercased() + replacement.dropFirst() : replacement
      return replace(word.lowerBound, with: suggestion + String(last))
    }
    return nil
  }
}
