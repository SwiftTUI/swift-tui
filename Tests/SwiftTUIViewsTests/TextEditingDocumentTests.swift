import Testing

@testable import SwiftTUICore
@testable import SwiftTUIViews

@Suite("Editing conventions, source indices and reversible mutations")
struct TextEditingDocumentTests {
  @MainActor
  @Test("storing an unrelated sibling leaves a projected selection undisturbed")
  func projectedSelectionKeepsInteraction() {
    struct Form {
      var text = "abc"
      var selection: TextEditorSelection? = .caret(at: 1)
      var count = 0
    }
    let form = State(wrappedValue: Form())
    let session = TextEditingSession()
    func update() -> Bool {
      session.synchronize(
        text: form.projectedValue.text, retained: .constant(.init()),
        selection: form.projectedValue.selection, options: .init())
    }

    #expect(update())
    _ = session.document.perform(.startSelection, traits: .multiline, options: .init(), layout: nil)
    #expect(session.document.isSelecting)
    form.wrappedValue.count += 1
    #expect(!update())
    #expect(session.document.isSelecting)

    form.wrappedValue.selection = .caret(at: 2)
    #expect(update())
    #expect(!session.document.isSelecting)
    #expect(session.document.value.selection.head.rawValue == 2)
  }

  @MainActor
  @Test("only a direct selection store can explicitly reapply the same placement")
  func selectionStoreIdentity() {
    let session = TextEditingSession()
    let selection = State<TextEditorSelection?>(wrappedValue: .caret(at: 1))
    func update(_ binding: Binding<TextEditorSelection?>) -> Bool {
      session.synchronize(
        text: .constant("abc"), retained: .constant(.init()),
        selection: binding, options: .init())
    }

    #expect(update(selection.projectedValue))
    _ = session.document.perform(.startSelection, traits: .multiline, options: .init(), layout: nil)
    selection.wrappedValue = .caret(at: 1)
    #expect(update(selection.projectedValue))
    #expect(!session.document.isSelecting)

    _ = session.document.perform(.startSelection, traits: .multiline, options: .init(), layout: nil)
    #expect(!update(.constant(.caret(at: 1))))
    #expect(!update(.constant(.caret(at: 1))))
    #expect(session.document.isSelecting)
  }

  @Test("each event carries its convention independently of keyboard reporting")
  func conventions() {
    #expect(EventModifiers.command.rawValue == 8)
    #expect(EventModifiers.superKey == .command)
    #expect(EventModifiers.hyper.rawValue == 16)
    #expect(EventModifiers.meta.rawValue == 32)
    let map = TextEditingKeymap.automatic
    let variants: [(TextEditingConvention, TextEditingCommand)] = [
      (.terminal, .move(.rowStart)), (.apple, .move(.paragraphStart)),
      (.desktop, .selectAll), (.unknownBrowser, .selectAll),
    ]
    for (convention, expected) in variants {
      for transport: KeyEventTransport in [.classic, .kitty, .windows, .browser] {
        let press = KeyPress(
          .character("A"), modifiers: .ctrl,
          metadata: .init(
            convention: convention, isRepeat: true, capsLock: true, transport: transport))
        #expect(map.command(for: press) == expected)
      }
    }
    #expect(TextEditingKeymap.apple.command(for: .init(.pageDown)) == .scroll(.pageDown))
    #expect(TextEditingKeymap.desktop.command(for: .init(.delete, modifiers: .shift)) == .cut)
    #expect(
      TextEditingKeymap.apple.command(for: .init(.arrowRight, modifiers: .alt))
        == .move(.wordEnd))
    #expect(
      TextEditingKeymap.desktop.command(for: .init(.arrowRight, modifiers: .ctrl))
        == .move(.nextWord))
    #expect(TextEditingKeymap.terminal.command(for: .init(.arrowRight, modifiers: .meta)) == nil)
    #expect(TextEditingKeymap.terminal.command(for: .init(.arrowRight, modifiers: .hyper)) == nil)
  }

  @Test("browser shortcut hints omit reserved actions and Option characters")
  func browserShortcutHints() {
    func hints(_ convention: TextEditingConvention) -> EditorShortcutLabels {
      EditorShortcutLabels(
        map: .automatic, convention: convention, transport: .browser,
        multiline: true, tab: .traverse)
    }
    let desktop = hints(.desktop)
    let apple = hints(.apple)
    for key in [
      KeyPress(.character("W"), modifiers: .command),
      KeyPress(.character("i"), modifiers: [.command, .shift]),
      KeyPress(.escape, modifiers: .alt),
      KeyPress(.tab, modifiers: .ctrl),
      KeyPress(.functionKey(12)),
    ] {
      #expect(!desktop.canLabel(key))
      #expect(!apple.canLabel(key))
    }
    #expect(!desktop.canLabel(.init(.character("h"), modifiers: .ctrl)))
    #expect(!desktop.canLabel(.init(.character("l"), modifiers: .ctrl)))
    #expect(!desktop.canLabel(.init(.arrowLeft, modifiers: .alt)))
    #expect(desktop.canLabel(.init(.character("f"), modifiers: .ctrl)))
    #expect(!apple.canLabel(.init(.character("e"), modifiers: .alt)))
    #expect(!apple.canLabel(.init(.space, modifiers: [.shift, .alt])))
    #expect(apple.canLabel(.init(.character("h"), modifiers: .ctrl)))
    #expect(apple.canLabel(.init(.arrowLeft, modifiers: .alt)))
    #expect(apple.canLabel(.init(.character("f"), modifiers: [.command, .alt])))
  }

  @Test("replacing identical text ends persistent selection without recording an edit")
  func identicalReplacement() {
    for typing in [true, false] {
      var document = TextEditingDocument(value: .init(text: "ab"))
      func send(_ command: TextEditingCommand, typing: Bool = false) {
        _ = document.perform(
          command, traits: .multiline, options: .init(), layout: nil, typing: typing)
      }
      send(.move(.documentStart))
      send(.startSelection)
      send(.move(.right))
      #expect(document.value.selection.range.offsets == 0..<1)
      send(.insertText("a"), typing: typing)
      #expect(!document.isSelecting)
      #expect(document.revision == 0)
      #expect(!document.history.canUndo)
      send(.move(.right))
      #expect(document.value.selection == .caret(at: TextOffset(2)))
    }
  }

  @Test("exact overrides are immutable, modifier-specific and have stable help identifiers")
  func overrides() {
    let original = TextEditingKeymap.automatic
    let left = KeyPress(.arrowLeft, modifiers: .command)
    let shifted = KeyPress(.arrowLeft, modifiers: [.shift, .command])
    let custom = original.movement(.arrowLeft, modifiers: .command, to: .lineStart)
      .binding(.arrowLeft, modifiers: .command, to: .consume)
      .binding(.arrowLeft, modifiers: .command, to: .passThrough)
    #expect(custom.command(for: left) == .passThrough)
    #expect(custom.command(for: shifted) == .move(.lineStart, extending: true))
    #expect(custom.command(for: .init(.home)) == .move(.rowStart))
    #expect(original.command(for: left) == .move(.rowStart))
    #expect(
      custom.removingOverride(.arrowLeft, modifiers: .command).command(for: left)
        == .move(.rowStart))
    #expect(TextEditingKeymap.empty.command(for: .init(.return)) == nil)
    let ids = TextEditingCommand.menuCommands.map(\.id)
    #expect(Set(ids).count == ids.count)
    #expect(ids.contains("move.rowStart"))
    let alternative = KeyPress(
      .character("ф"), modifiers: .ctrl,
      metadata: .init(
        baseKey: .character("a"), committedText: "ф"))
    #expect(custom.command(for: alternative) == .move(.rowStart))
    #expect(
      custom.binding(.character("ф"), modifiers: .ctrl, to: .undo)
        .command(for: alternative) == .undo)
    #expect(alternative.committedCharacters == "ф")
  }

  @Test(
    "insertion groups close on timeout, navigation, a new edit after undo, or explicit boundaries")
  func groups() {
    var document = TextEditingDocument(value: .init())
    func send(_ command: TextEditingCommand, _ time: Int, typing: Bool = true) {
      _ = document.perform(
        command, traits: .multiline, options: .init(), layout: nil,
        typing: typing, now: .init(offset: .milliseconds(time)))
    }
    send(.insertText("e"), 0)
    send(.insertText("\u{301}"), 750)
    send(.insertText("x"), 1501)
    #expect(document.history.transactionCount == 2)
    send(.undo, 1502)
    #expect(document.value.text.utf8.elementsEqual("e\u{301}".utf8))
    send(.move(.left), 1503)
    #expect(document.history.canRedo)
    send(.insertText("a"), 1504)
    #expect(!document.history.canRedo)
    send(.insertText("!"), 1505, typing: false)
    send(.undo, 1506)
    #expect(document.value.text == "aé")
    send(.undo, 1507)
    #expect(document.value.selection == .caret(at: TextOffset(0)))
    send(.undo, 1508)
    #expect(document.value.text.isEmpty)
    send(.redo, 1509)
    #expect(document.value.text.utf8.elementsEqual("e\u{301}".utf8))
  }

  @Test("typing over a directed selection starts one new undo group")
  func typedReplacementGroup() {
    var document = TextEditingDocument(value: .init(text: "alpha mistake"))
    func send(_ command: TextEditingCommand, typing: Bool = true) {
      _ = document.perform(
        command, traits: .multiline, options: .init(), layout: nil,
        typing: typing, now: .zero)
    }
    send(.insertText("!"))
    let selection = TextSelection(
      anchor: .init(13), head: .init(6), anchorAffinity: .upstream, headAffinity: .downstream)
    document.place(selection)
    for letter in "fixed" { send(.insertText(String(letter))) }
    #expect(document.value.text == "alpha fixed!")
    #expect(document.history.transactionCount == 2)
    send(.undo)
    #expect(document.value.text == "alpha mistake!")
    #expect(document.value.selection == selection)
    send(.redo)
    #expect(document.value.text == "alpha fixed!")
    #expect(document.value.selection == .caret(at: .init(11)))
    // A paste or IME commit always ends the group, including over a selection.
    document.place(selection)
    send(.insertText("pasted"), typing: false)
    send(.insertText("x"))
    send(.undo)
    #expect(document.value.text == "alpha pasted")
    send(.undo)
    #expect(document.value.text == "alpha fixed!")
  }

  @Test("Unicode patches round-trip original bytes, directional endpoints and sparse UTF-16 stops")
  func editSequences() throws {
    let fragments = [
      "a", "ß", "👩", "\u{200D}", "👧", "\u{301}", "🇵", "🇱", "👩🏽‍🍳", "語",
      "\r\n", "\n", "\r", "١", "म्", "क", "\t", " ", "🏽", "é", "e\u{301}", "",
    ]
    var seed: UInt64 = 0x971_9C88_1D2
    func next(_ count: Int) -> Int {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int((seed >> 16) % UInt64(count))
    }
    var reference = String(repeating: "👩🏽‍🍳a\r\n🇸🇪e\u{301}漢", count: 68)
    var document = TextEditingDocument(value: .init(text: reference))
    let options = TextEditorOptions(historyLimit: 512)
    var entries: [(TextInputValue, TextInputValue)] = []
    for round in 0..<400 {
      let count = reference.count
      let start = next(count + 1)
      let end = min(count, start + next(4))
      let insertion = fragments[next(fragments.count)] + fragments[next(fragments.count)]
      let backwards = next(2) == 0
      let selection = TextSelection(
        anchor: TextOffset(backwards ? end : start), head: TextOffset(backwards ? start : end),
        anchorAffinity: .upstream, headAffinity: .downstream)
      document.place(selection)
      let original = document.value
      let prefix = Array(reference.prefix(start).utf8)
      let suffix = reference.dropFirst(end).utf8
      let bytes = prefix + Array(insertion.utf8) + Array(suffix)
      reference = String(decoding: bytes, as: UTF8.self)
      let mutation = document.perform(
        .insertText(insertion), traits: .multiline, options: options, layout: nil)
      let result = try #require(mutation)
      #expect(document.value.text.utf8.elementsEqual(reference.utf8), "round \(round)")
      #expect(document.value.source.count == reference.count)
      #expect(document.value.source.utf16Count == reference.utf16.count)
      let stop = next(reference.count + 1)
      let utf16 = reference.prefix(stop).utf16.count
      #expect(document.value.source.utf16Offset(at: stop) == utf16)
      #expect(document.value.source.offset(utf16: utf16) == stop)
      let insertedEnd = prefix.count + insertion.utf8.count
      var caret = 0
      var occupied = 0
      for character in reference where occupied < insertedEnd {
        occupied += character.utf8.count
        caret += 1
      }
      #expect(document.value.selection.head.rawValue == caret)
      if result.shouldWriteBinding {
        entries.append((original, document.value))
        let patch = try #require(original.source.change(to: document.value.source))
        let replay = original.source.replacingBytes(patch, reversed: false)
        let restored = document.value.source.replacingBytes(patch, reversed: true)
        #expect(replay.source.text.utf8.elementsEqual(reference.utf8))
        #expect(restored.source.text.utf8.elementsEqual(original.text.utf8))
      } else {
        #expect(original.source.change(to: document.value.source) == nil)
      }
    }
    for entry in entries.reversed() {
      _ = document.perform(.undo, traits: .multiline, options: options, layout: nil)
      #expect(document.value == entry.0)
    }
    for entry in entries {
      _ = document.perform(.redo, traits: .multiline, options: options, layout: nil)
      #expect(document.value == entry.1)
    }
  }

  @Test(
    "repeated forward deletes, backspaces and overwrite each round-trip as one byte-exact group")
  func repeatedChanges() {
    let original = String(repeating: "👨🏿‍🚀e\u{301}語", count: 249)
    let options = TextEditorOptions(overwrite: true)
    for command: TextEditingCommand in [.delete(to: .left), .delete(to: .right), .insertText("ß")] {
      let start = command == .delete(to: .left) ? original.count : 0
      let value = TextInputValue(text: original, selection: .caret(at: TextOffset(start)))
      var document = TextEditingDocument(value: value, overwrite: true)
      for _ in original {
        _ = document.perform(
          command, traits: .multiline, options: options, layout: nil, typing: true, now: .zero)
      }
      let expected =
        command == .insertText("ß") ? String(repeating: "ß", count: original.count) : ""
      #expect(document.value.text == expected)
      #expect(document.history.transactionCount == 1)
      #expect(document.history.retainedBytes == original.utf8.count + expected.utf8.count)
      _ = document.perform(.undo, traits: .multiline, options: options, layout: nil)
      #expect(document.value == value)
      _ = document.perform(.redo, traits: .multiline, options: options, layout: nil)
      #expect(document.value.text == expected)
    }
  }

  @Test("complete snapshots retain only the changed graphemes even across Unicode joins")
  func compactReconciliation() throws {
    let prefix = String(repeating: "👩🏽‍🍳\n", count: 1024)
    let suffix = String(repeating: "🇸🇪é", count: 1024)
    for (old, new) in [("é", "e\u{301}"), ("", "\u{301}"), ("xy", ""), ("", "Z"), ("c", "ß")] {
      let before = TextInputValue(text: prefix + old + suffix)
      let after = TextInputValue(text: prefix + new + suffix)
      let change = TextInputReducer().reconcile(before, with: after)
      let patch = try #require(change.change)
      #expect(patch.byteCount == old.utf8.count + new.utf8.count)
      var document = TextEditingDocument(value: before)
      let options = TextEditorOptions(historyByteLimit: 12)
      document.apply(change, traits: .multiline, options: options, now: .zero)
      #expect(document.history.retainedBytes == patch.byteCount)
      _ = document.perform(.undo, traits: .multiline, options: options, layout: nil)
      #expect(document.value == before)
      _ = document.perform(.redo, traits: .multiline, options: options, layout: nil)
      #expect(document.value == after)
    }
  }

  @Test("history budgets evict whole transactions and break at an oversized edit")
  func budgets() {
    let options = TextEditorOptions(historyLimit: 2, historyByteLimit: 5)
    var document = TextEditingDocument(value: .init())
    for string in ["a", "b", "é"] {
      _ = document.perform(.insertText(string), traits: .multiline, options: options, layout: nil)
    }
    #expect(document.history.retainedBytes == 3)
    #expect(document.history.transactionCount == 2)
    _ = document.perform(.insertText("too big"), traits: .multiline, options: options, layout: nil)
    #expect(document.historyWasBroken)
    #expect(!document.history.canUndo)
    #expect(document.history.retainedBytes == 0)
  }

  @Test("kills span a separator, accumulate in order and yank in one step")
  func kills() {
    var document = TextEditingDocument(
      value: .init(text: "one\r\ntwo", selection: .caret(at: TextOffset(1))))
    func send(_ command: TextEditingCommand) {
      _ = document.perform(command, traits: .multiline, options: .init(), layout: nil)
    }
    send(.killToParagraphEnd)
    send(.killToParagraphEnd)
    send(.killToParagraphStart)
    #expect(document.value.text == "two")
    #expect(document.yankBuffer == "one\r\n")
    send(.yank)
    #expect(document.value.text == "one\r\ntwo")
    send(.undo)
    #expect(document.value.text == "two")
    send(.move(.documentEnd))
    send(.killToParagraphStart)
    #expect(document.yankBuffer == "two")
  }

  @Test("indenting a reverse selection excludes a final line touched only at its start")
  func indentation() {
    let initial = TextInputValue(
      text: "a\nb\nc", selection: .init(anchor: .init(4), head: .init(0)))
    var document = TextEditingDocument(value: initial)
    let options = TextEditorOptions(tabWidth: 2, tab: .indent)
    _ = document.perform(.indent, traits: .multiline, options: options, layout: nil)
    #expect(document.value.text == "  a\n  b\nc")
    #expect(document.value.selection.anchor > document.value.selection.head)
    _ = document.perform(.undo, traits: .multiline, options: options, layout: nil)
    #expect(document.value == initial)
  }

  @Test("source search accepts complete folded graphemes and nonoverlapping whole words")
  func search() {
    var search = EditorSearch(query: "ss")
    let source = TextInputSource("ß s ss SSS É e\u{301}")
    search.update(in: source, startingAt: 0, tokenizer: .unicode)
    #expect(search.ranges == [0..<1, 4..<6, 7..<9])
    search.query = "s"
    search.wholeWords = true
    search.update(in: source, startingAt: 6, tokenizer: .unicode)
    #expect(search.ranges == [2..<3])
    #expect(search.wrapped)
    search.query = "é"
    search.update(in: source, startingAt: 0, tokenizer: .unicode)
    #expect(search.ranges == [11..<12, 13..<14])
    search.matchesCase = true
    search.update(in: source, startingAt: 0, tokenizer: .unicode)
    #expect(search.ranges == [13..<14])
    search.query = ""
    search.update(in: source, startingAt: 0, tokenizer: .unicode)
    #expect(search.ranges.isEmpty)
  }

  @Test("case folding keeps grapheme ranges and distinguishes dotless i")
  func foldedFind() {
    var search = EditorSearch(query: "ss")
    let sharps = TextInputSource("ẞ ß SS")
    search.update(in: sharps, startingAt: 0, tokenizer: .unicode)
    #expect(search.ranges == [0..<1, 2..<3, 4..<6])
    search.query = "ẞ"
    search.update(in: sharps, startingAt: 0, tokenizer: .unicode)
    #expect(search.ranges == [0..<1, 2..<3, 4..<6])
    search.query = "i"
    let vowels = TextInputValue(text: "I ı i İ")
    search.update(in: vowels.source, startingAt: 0, tokenizer: .unicode)
    #expect(search.ranges == [0..<1, 4..<5])
    let replacement = search.replacement(
      in: vowels, with: "X", all: true, traits: .multiline, reducer: .init())
    #expect(replacement?.value.text == "X ı X İ")
  }

  @Test("secure fields cannot retain cleartext in history, yank or writing commands")
  func secure() {
    var document = TextEditingDocument(value: .init(text: "private"))
    _ = document.perform(.selectAll, traits: .secureField, options: .init(), layout: nil)
    for command: TextEditingCommand in [
      .copy, .cut, .copyWithinApp, .killToParagraphStart,
      .killToParagraphEnd, .lookup, .find, .pasteLiterally, .editMenu, .checkSpelling, .undo, .redo,
    ] {
      #expect(!document.canPerform(command, traits: .secureField, options: .init()))
    }
    _ = document.perform(.insertText("secret"), traits: .secureField, options: .init(), layout: nil)
    #expect(document.value.text == "secret")
    #expect(document.yankBuffer.isEmpty)
    #expect(document.history.retainedBytes == 0)
  }

  @Test("sparse separators follow edits, including CRLF and Unicode paragraph distinctions")
  func sparseRuns() {
    var text = String(repeating: "one  two\nabc\u{2028}👩‍🚀\u{2029}last\r\n", count: 51)
    text += String(repeating: "長", count: 701)
    var source = TextInputSource(text)
    for (start, count, replacement) in [
      (130, 1, "😃\r\n"), (126, 137, "\u{2028}\n"), (0, 5, "a\r"), (511, 0, "\n\n"),
      (300, 200, String(repeating: "ab ", count: 126)), (64, 2, "\u{301}"),
    ] {
      let lower = text.index(text.startIndex, offsetBy: start)
      let upper = text.index(lower, offsetBy: count)
      text.replaceSubrange(lower..<upper, with: replacement)
      source = source.replacing(start..<(start + count), with: replacement).source
      let characters = Array(text)
      #expect(characters.count == source.count)
      for offset in stride(from: 0, through: characters.count, by: 17) {
        for separator: TextInputSource.Separator in [
          .line, .paragraph, .whitespace, .nonWhitespace,
        ] {
          let expectedStart =
            characters[..<offset].lastIndex(where: separator.matches).map { $0 + 1 } ?? 0
          let expectedEnd =
            characters[offset...].firstIndex(where: separator.matches) ?? characters.count
          let result = source.run(at: offset, separatedBy: separator)
          #expect(result == expectedStart..<expectedEnd)
        }
      }
    }
  }

  @Test(
    "repeated movement across a large run reuses its tokenizer until source or tokenizer changes")
  func largeToken() throws {
    let text = String(repeating: "a", count: 20_000)
    let source = TextInputSource(text)
    let count = PlatformLock(uncheckedState: 0)
    let first = TextWordTokenizer { _ in
      count.withLock { $0 += 1 }
      return [0..<5, 5..<20_000]
    }
    let second = TextWordTokenizer { _ in [0..<10, 10..<20_000] }
    for _ in 0..<20 {
      #expect(source.adjacentWord(at: 2, forward: true, tokenizer: first) == 0..<5)
      #expect(source.adjacentWord(at: 19_999, forward: false, tokenizer: first) == 5..<20_000)
    }
    let calls = count.withLock { $0 }
    #expect(calls == 1)
    #expect(source.adjacentWord(at: 2, forward: true, tokenizer: second) == 0..<10)
    let changed = source.replacing(5..<5, with: " ").source
    #expect(changed.adjacentWord(at: 0, forward: true) == 0..<5)
    #expect(changed.adjacentWord(at: 5, forward: true) == 6..<20_001)
  }

  @Test("portable dictionary supplies suggestions, replacements and explicit missing language data")
  func dictionaries() async {
    let service = TextEditingServices()
    let request = TextEditingServiceRequest(
      operation: .spelling, locale: "en-US", text: "correct", range: 0..<7, revision: 1)
    #expect(await service.answer(request) == .spelledCorrectly(true))
    #expect(await TextEditingServices(locale: "und").answer(request) == .unavailable)
    let english = TextEditingDictionary.english
    #expect(english.words.count > 85_000)
    #expect(english.suggestions(for: "teh").first == "the")
    #expect(english.completions(for: "lett").contains("letter"))
    let custom = TextEditingDictionary(words: ["café", "casa", "case"])
    #expect(custom.suggestions(for: "csa").contains("casa"))
    #expect(custom.suggestions(for: "cafe").contains("café"))
  }
}
