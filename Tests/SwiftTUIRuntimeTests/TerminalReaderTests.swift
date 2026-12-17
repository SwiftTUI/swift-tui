import Foundation
import Testing

@testable import SwiftTUICore
@_spi(Launch) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite
struct TerminalReaderTests {

  @Test(
    "typed bidi controls never reach application value or editor actions", arguments: [false, true])
  func typedBidiControls(editor: Bool) throws {
    let surface = TerminalReaderHost(terminal: ReaderRecordingHost(), enabled: true)
    let input = TerminalReaderInput(source: ReaderEmptyInput(), host: surface)
    var field = node("Text", role: .textField)
    field.actionTarget = "text#1"
    field.control = .init(actions: [.setValue], value: .text(""))
    try surface.present(frame(1, [field]))
    func type(_ text: String) throws -> [InputEvent] {
      for character in text { _ = try input.process(.key(.character(character))) }
      return try input.process(.key(.return)).events
    }
    if editor { _ = try type("edit") }
    let text = "a\u{202E}\u{2066}\u{061C}\u{200F}\u{200E}b"
    let events: [InputEvent]
    if editor {
      _ = try type("insert " + text)
      events = try type("save")
    } else {
      events = try type("set " + text)
    }
    guard case .accessibility(let request) = events.first else {
      Issue.record("Expected a value action")
      return
    }
    #expect(request.action == .setValue(.text("ab")))
  }

  @Test("clearing assistive focus preserves review and consumes the request generation")
  func clearAssistiveFocusPreservesReview() {
    var model = TerminalReaderModel()
    let heading = node("Heading", role: .heading(level: 1))
    var button = node("Action", role: .button)
    button.actionTarget = "action#1"
    var snapshot = frame(1, [heading, button])
    snapshot.semantics.accessibilityFocusRequest = .init(generation: 1, target: "action#1")
    #expect(model.update(snapshot).joined().contains("Application moved assistive focus"))
    let reviewed = model.current
    snapshot.sequence = 2
    snapshot.semantics.accessibilityFocusRequest = .init(generation: 2, target: nil)
    #expect(!model.update(snapshot).joined().contains("Application moved assistive focus"))
    #expect(model.current == reviewed)
    #expect(model.update(snapshot).isEmpty)
    snapshot.sequence = 3
    snapshot.semantics.accessibilityFocusRequest = .init(generation: 3, target: "missing#1")
    #expect(model.update(snapshot).isEmpty)
    #expect(model.current == reviewed)
  }

  @Test("unnamed layout wrappers do not create stops and descendants retain meaningful hierarchy")
  func layoutWrappers() {
    var model = TerminalReaderModel()
    let heading = node("Section", role: .heading(level: 1))
    var wrapper = node("Layout", parent: "Section")
    wrapper.label = nil
    let control = node("Save", parent: "Layout", role: .button)
    _ = model.update(frame(1, [heading, wrapper, control]))
    #expect(model.chunks.count == 2)
    #expect(model.hierarchy(up: false).contains("Save"))
    #expect(model.hierarchy(up: true).contains("Section"))
  }
  @Test("duplicate reported identities remain separately readable and dispatch their own tokens")
  func duplicateIdentities() throws {
    var commands = TerminalReaderCommands()
    var first = node("Duplicate", role: .button)
    first.label = "First occurrence"
    first.actionTarget = "first#1"
    first.control = .init(actions: [.activate])
    var second = first
    second.label = "Second occurrence"
    second.actionTarget = "second#1"
    _ = commands.model.update(frame(1, [first, second]))
    #expect(commands.command("read").output.contains("First occurrence"))
    #expect(commands.command("next").output.contains("Second occurrence"))
    #expect(commands.command("activate").request?.target == "second#1")
    first.label = "Changed first"
    _ = commands.model.update(frame(2, [first, second]))
    #expect(commands.command("read").output.contains("Current 2 of 2. button. Second occurrence"))
    #expect(commands.command("previous").output.contains("Changed first"))
  }
  private func node(_ name: String, parent: String? = nil, role: AccessibilityRole = .group)
    -> AccessibilityNode
  {
    .init(
      identity: testIdentity(name), parentIdentity: parent.map { testIdentity($0) },
      rect: .init(origin: .zero, size: .init(width: 20, height: 1)), role: role, label: name)
  }
  private func frame(
    _ sequence: SemanticFrameSequence, _ nodes: [AccessibilityNode],
    announcements: [AccessibilityAnnouncement] = []
  ) -> SemanticFrame {
    .init(
      sequence: sequence, raster: .init(size: .init(width: 20, height: 4), lines: []),
      semantics: .init(accessibilityNodes: nodes, accessibilityAnnouncements: announcements),
      focusedIdentity: nil)
  }

  @Test("semantic review remains stable across repaint, updates, removals and bounded history")
  func review() {
    var reader = TerminalReaderCommands()
    let parent = node("Document", role: .heading(level: 1))
    var child = node("Paragraph", parent: "Document")
    child.label = "let retries = 3\nprint(retries)"
    _ = reader.model.update(frame(1, [parent, child]))
    #expect(reader.command("down").output.contains("print(retries)"))
    let history = reader.model.history
    child.label = "Changed"
    _ = reader.model.update(frame(2, [parent, child]))
    #expect(reader.model.currentChunk?.node.identity == child.identity)
    #expect(reader.model.history == history)
    #expect(reader.command("updates").output.contains("Changed"))
    #expect(reader.command("updates").output == "No pending updates.")
    _ = reader.model.update(frame(3, [parent, child]))
    #expect(reader.command("updates").output == "No pending updates.")
    #expect(reader.command("up").output.contains("Document"))
    #expect(reader.command("find Changed").output.contains("Changed"))
    #expect(reader.model.update(frame(4, [parent])).joined().contains("removed"))
    #expect(reader.model.currentChunk?.node.identity == parent.identity)
    for _ in 0..<150 { _ = reader.command("read") }
    #expect(reader.model.history.count == 128 && reader.model.historyEvicted)
  }

  @Test("hidden ancestors and modal scopes exclude background reading and restore review")
  func scope() {
    var model = TerminalReaderModel()
    let background = node("Background", role: .button)
    var hidden = node("Hidden")
    hidden.hidden = true
    let secret = node("Hidden descendant", parent: "Hidden")
    _ = model.update(frame(1, [background, hidden, secret]))
    #expect(model.chunks.map(\.node.identity) == [background.identity])
    var modal = node("Dialog", role: .sheet)
    modal.properties = .init(modal: true)
    let action = node("Close", parent: "Dialog", role: .button)
    _ = model.update(frame(2, [background, modal, action]))
    #expect(model.chunks.map(\.node.identity) == [modal.identity, action.identity])
    #expect(model.currentChunk?.node.identity == modal.identity)
    _ = model.update(frame(3, [background]))
    #expect(model.currentChunk?.node.identity == background.identity)
  }

  @Test("progress is coalesced while repeated and concurrent announcements retain order")
  func updates() {
    var model = TerminalReaderModel()
    var progress = node("Upload", role: .progressBar)
    progress.control = .init(actions: [], value: .number(0), minimum: 0, maximum: 3)
    _ = model.update(frame(1, [progress]))
    for index in 1...3 {
      progress.control = .init(actions: [], value: .number(Double(index)), minimum: 0, maximum: 3)
      _ = model.update(
        frame(
          .init(rawValue: UInt64(index + 1)), [progress],
          announcements: [
            .init(message: "Saved 😀"), .init(message: "Check error", politeness: .assertive),
          ]))
    }
    let output = model.takeUpdates().joined(separator: "\n")
    #expect(output.components(separatedBy: "Saved 😀").count == 4)
    #expect(output.components(separatedBy: "Check error").count == 4)
    #expect(!output.contains("progressBar. Upload. 1.0"))
    #expect(output.contains("progressBar. Upload. 3.0"))
    #expect(model.history.isEmpty)
  }

  @Test(
    "nested dialogs restore each independent review position and hidden dialogs do not trap review")
  func nestedScopes() {
    var model = TerminalReaderModel()
    let background = node("Background")
    var dialog = node("Dialog")
    dialog.properties = .init(modal: true)
    let action = node("Action", parent: "Dialog")
    var nested = node("Nested", parent: "Dialog")
    nested.properties = .init(modal: true)
    _ = model.update(frame(1, [background]))
    _ = model.update(frame(2, [background, dialog, action]))
    model.current = model.chunks.first { $0.node.identity == action.identity }?.id
    _ = model.update(frame(3, [background, dialog, action, nested]))
    #expect(model.currentChunk?.node.identity == nested.identity)
    _ = model.update(frame(4, [background, dialog, action]))
    #expect(model.currentChunk?.node.identity == action.identity)
    _ = model.update(frame(5, [background]))
    #expect(model.currentChunk?.node.identity == background.identity)
    dialog.hidden = true
    _ = model.update(frame(6, [background, dialog, nested]))
    #expect(model.chunks.map(\.node.identity) == [background.identity])
  }

  @Test("scene review uses the existing scene input and primary output without restarting state")
  func scenes() async throws {
    let primaryHost = ReaderRecordingHost()
    let secondaryHost = ReaderRecordingHost()
    let primary = TerminalReaderHost(terminal: primaryHost, enabled: true)
    let secondary = TerminalReaderHost(terminal: secondaryHost, enabled: true)
    func endpoint(_ id: String, _ surface: TerminalReaderHost) -> SharedSceneEndpoint {
      .init(
        descriptor: .init(id: .init(id), title: id, isDefault: id == "primary"),
        resources: .init(host: surface, terminalInputReader: ReaderEmptyInput()),
        isPrimary: false)
    }
    let a = endpoint("primary", primary)
    let b = endpoint("secondary", secondary)
    defer {
      a.stop()
      b.stop()
    }
    let hub = TerminalReaderSceneHub(endpoints: [a, b])
    let input = TerminalReaderInput(source: ReaderEmptyInput(), host: primary)
    input.sceneHub = hub
    var button = node("Secondary action", role: .button)
    button.actionTarget = "secondary#1"
    button.control = .init(actions: [.activate])
    try a.host.present(frame(1, [node("Primary content")]))
    try b.host.present(frame(1, [button]))
    #expect(primaryHost.output.isEmpty && secondaryHost.output.isEmpty)
    for char in "scene secondary" { _ = try input.process(.key(.character(char))) }
    _ = try input.process(.key(.return))
    #expect(primaryHost.output.contains("Secondary action"))
    for char in "activate" { _ = try input.process(.key(.character(char))) }
    #expect(try input.process(.key(.return)).events.isEmpty)
    var events = b.input.scopedInputEvents().makeAsyncIterator()
    let event = await events.next()
    if case .accessibility(let request) = event?.input {
      #expect(request.target == "secondary#1")
      b.host.receiveReaderResponse(
        .init(requestID: request.requestID!, target: request.target, result: .accepted))
    } else {
      Issue.record("Reader did not route to the retained secondary scene")
    }
    try b.host.present(frame(2, [button]))
    #expect(primaryHost.output.contains("Action accepted"))
    #expect(secondaryHost.output.isEmpty)
    #expect(
      try InputDispatchContext.$origin.withValue(.terminal) {
        try b.host.writeClipboard("review")
      })
    #expect(primaryHost.copied == "review" && secondaryHost.copied == nil)
    primaryHost.clipboard = "operator clipboard"
    #expect(try b.host.readClipboard() == nil)
    #expect(
      try InputDispatchContext.$origin.withValue(.browser) { try b.host.readClipboard() } == nil)
    #expect(primaryHost.clipboardReads == 0 && secondaryHost.clipboardReads == 0)
    #expect(
      try InputDispatchContext.$origin.withValue(.terminal) { try b.host.readClipboard() }
        == "operator clipboard")
    #expect(primaryHost.clipboardReads == 1 && secondaryHost.clipboardReads == 0)
    hub.reset()
    #expect(hub.selectedHost === primary)
    #expect(secondary.commands.model.currentChunk?.node.identity == button.identity)
  }

  @Test("long Unicode reading is paged and control sequences never reach the terminal")
  func text() {
    var model = TerminalReaderModel()
    var text = node("Prose")
    text.label = String(repeating: "a", count: 9000) + "😀 last\u{1b}[2J\u{009d}bad\u{202e}"
    _ = model.update(frame(1, [text]))
    #expect(model.read().contains("truncated"))
    #expect(model.textPage(from: 9000).contains("😀 last"))
    #expect(
      !model.textPage(from: 9000).unicodeScalars.contains {
        $0.value == 27 || $0.value == 0x9d || $0.value == 0x202e
      })
    #expect(model.find("😀 last").contains("Current 1"))
  }

  @Test("role and authored category navigation shares scope and progress announces only completion")
  func categoriesAndQuietProgress() {
    var model = TerminalReaderModel()
    model.announcesUpdates = true
    let heading = node("Introduction", role: .heading(level: 1))
    var chart = node("Chart")
    chart.navigationCategories = ["Data"]
    var progress = node("Upload", role: .progressBar)
    progress.control = .init(actions: [], value: .number(0), minimum: 0, maximum: 2)
    _ = model.update(frame(1, [heading, chart, progress]))
    #expect(model.category("Data").contains("Chart"))
    #expect(model.category("Headings").contains("Introduction"))
    progress.control = .init(actions: [], value: .number(1), minimum: 0, maximum: 2)
    #expect(model.update(frame(2, [heading, chart, progress])).isEmpty)
    progress.control = .init(actions: [], value: .number(2), minimum: 0, maximum: 2)
    #expect(model.update(frame(3, [heading, chart, progress])).joined().contains("2.0"))
  }

  @Test("oversized pasted commands are discarded as a whole and a subsequent command works")
  func inputBound() throws {
    let terminal = ReaderRecordingHost()
    let surface = TerminalReaderHost(terminal: terminal, enabled: true)
    let input = TerminalReaderInput(source: ReaderEmptyInput(), host: surface)
    try surface.present(frame(1, [node("Content")]))
    _ = try input.process(.paste(.init(content: String(repeating: "x", count: 65_537))))
    #expect(try input.process(.key(.return)).events.isEmpty)
    #expect(terminal.output.contains("was discarded"))
    _ = try input.process(.paste(.init(content: "read")))
    _ = try input.process(.key(.return))
    #expect(terminal.output.hasSuffix("Content\r\nCommand: "))
  }

  @Test("selection uses opaque option IDs and disabled actions do not issue requests")
  func actions() throws {
    var commands = TerminalReaderCommands()
    var picker = node("Choice", role: .picker)
    picker.actionTarget = "issued#1"
    picker.control = .init(
      actions: [.setValue], value: .text("opaque-a"),
      selection:
        .init(
          pattern: .menu,
          options: [
            .init(id: "opaque-a", label: "First", isEnabled: false),
            .init(id: "opaque-b", label: "Second", isEnabled: true),
          ]))
    _ = commands.model.update(frame(1, [picker]))
    #expect(commands.command("read").output.contains("First"))
    #expect(!commands.command("read").output.contains("opaque-a"))
    #expect(commands.command("choose 1").request == nil)
    let request = try #require(commands.command("choose 2").request)
    #expect(request.action == .setValue(.text("opaque-b")))
    #expect(commands.command("choose 2").request == nil)
    #expect(
      commands.acknowledge(
        .init(requestID: request.requestID!, target: request.target, result: .accepted)) != nil)
    picker.isEnabled = false
    _ = commands.model.update(frame(2, [picker]))
    #expect(commands.command("choose 2").request == nil)
  }

  @Test("editing preserves graphemes and rejects a draft after application text changes")
  func editing() throws {
    var commands = TerminalReaderCommands()
    var field = node("Editor", role: .textEditor)
    field.actionTarget = "editor#1"
    field.control = .init(actions: [.editText, .selectText], value: .text("a😀bc"))
    _ = commands.model.update(frame(1, [field]))
    _ = commands.command("edit")
    _ = commands.command("select 1 2")
    _ = commands.command("insert é")
    _ = commands.command("append-line next")
    let request = try #require(commands.command("save").request)
    #expect(request.action == .editText(.init(text: "aébc\nnext", anchor: 9, head: 9)))
    _ = commands.acknowledge(
      .init(requestID: request.requestID!, target: request.target, result: .accepted))
    _ = commands.command("edit")
    field.control = .init(actions: [.editText], value: .text("external"))
    _ = commands.model.update(frame(2, [field]))
    #expect(commands.command("save").request == nil)
    #expect(commands.editor == nil)
  }

  @Test("reader commands use the last placed width and a private history")
  func readerEditingCommands() throws {
    var commands = TerminalReaderCommands()
    var editor = node("Draft", role: .textEditor)
    editor.actionTarget = "draft#1"
    editor.control = .init(actions: [.editText, .selectText], value: .text("abcdef"))
    var initial = frame(1, [editor])
    let rect = CellRect(origin: .zero, size: .init(width: 4, height: 2))
    initial.semantics.textInputViewports[editor.identity] = .init(
      viewportRect: rect, contentBounds: rect)
    initial.semantics.textInputOptions[editor.identity] = .init(showsWrapMarkers: false)
    _ = commands.model.update(initial)
    _ = commands.command("edit")
    #expect(commands.command("commands").output.contains("move.rowStart"))
    _ = commands.command("select 2 2")
    _ = commands.command("do move.rowStart")
    _ = commands.command("do startSelection")
    let row = commands.command("do move.rowEnd").output
    #expect(row.contains("Selection 0 to 4"))
    #expect(row.contains("Row 1"))
    _ = commands.command("do copyWithinApp")
    _ = commands.command("do finishSelection")
    _ = commands.command("do move.documentEnd")
    _ = commands.command("do pasteWithinApp")
    #expect(commands.editor?.text == "abcdefabcd")
    _ = commands.command("do undo")
    #expect(commands.editor?.text == "abcdef")
    _ = commands.command("do redo")
    #expect(commands.editor?.text == "abcdefabcd")
    #expect(commands.pendingRequest == nil)
    _ = commands.command("cancel")
    #expect(commands.editor == nil)
    _ = commands.command("edit")
    #expect(commands.editor?.text == "abcdef")
    #expect(commands.command("do undo").output.contains("unavailable"))
  }

  @Test("reader overwrite is audible and applies to insert within one logical line")
  func readerOverwrite() {
    var commands = TerminalReaderCommands()
    var editor = node("Draft", role: .textEditor)
    editor.actionTarget = "draft#1"
    editor.control = .init(actions: [.editText], value: .text("a😀c\nz"))
    _ = commands.model.update(frame(1, [editor]))
    _ = commands.command("edit")
    _ = commands.command("select 1 1")
    #expect(commands.command("do toggleOverwrite").output.contains("Overwrite mode."))
    _ = commands.command("insert x")
    #expect(commands.editor?.text == "axc\nz")
    _ = commands.command("insert yz")
    #expect(commands.editor?.text == "axyz\nz")
    _ = commands.command("do undo")
    #expect(commands.editor?.text == "axc\nz")
    #expect(commands.command("read").output.contains("Overwrite mode."))
    #expect(commands.command("do toggleOverwrite").output.contains("Insert mode."))
    _ = commands.command("insert q")
    #expect(commands.editor?.text == "axqc\nz")
    _ = commands.command("do toggleOverwrite")
    _ = commands.command("select 2 0")
    _ = commands.command("insert 😀")
    #expect(commands.editor?.text == "😀qc\nz")
    #expect(commands.pendingRequest == nil)
  }

  @Test("reading without a measured viewport announces a logical line")
  func readerLogicalLine() {
    var commands = TerminalReaderCommands()
    var editor = node("Draft", role: .textEditor)
    editor.actionTarget = "draft#1"
    editor.control = .init(actions: [.selectText], value: .text("a\nb"))
    _ = commands.model.update(frame(1, [editor]))
    _ = commands.command("edit")
    #expect(commands.command("read").output.contains("Logical line 2"))
    #expect(!commands.command("commands").output.contains("insertNewline"))
    #expect(!commands.command("commands").output.contains("toggleOverwrite"))
    #expect(!commands.command("read").output.contains("Insert mode."))
    #expect(commands.command("do delete.left").output.contains("unavailable"))
    #expect(commands.editor?.text == "a\nb")
  }

  @Test("untouched protected drafts never submit an action", arguments: [false, true])
  func untouchedSecureDraft(supportsSelection: Bool) {
    var commands = TerminalReaderCommands()
    var field = node("Password", role: .secureField)
    field.actionTarget = "password#1"
    field.control = .init(actions: supportsSelection ? [.setValue, .selectText] : [.setValue])
    _ = commands.model.update(frame(1, [field]))
    _ = commands.command("edit")
    _ = commands.command("read")
    _ = commands.command("select 0 0")
    _ = commands.command("delete")
    _ = commands.command("insert")
    #expect(commands.command("save").request == nil)
    #expect(commands.pendingRequest == nil)
    #expect(commands.editor == nil)
  }

  @Test("an explicit protected replacement can clear the value", arguments: [false, true])
  func clearSecureDraft(supportsSelection: Bool) {
    var commands = TerminalReaderCommands()
    var field = node("Password", role: .secureField)
    field.actionTarget = "password#1"
    field.control = .init(actions: supportsSelection ? [.setValue, .selectText] : [.setValue])
    _ = commands.model.update(frame(1, [field]))
    _ = commands.command("edit")
    _ = commands.command("replace")
    #expect(commands.command("save").request?.action == .setValue(.text("")))
    #expect(commands.editor == nil)
  }

  @Test("protected input never echoes into output, history, pending updates or request metadata")
  func secureInput() throws {
    let terminal = ReaderRecordingHost()
    let surface = TerminalReaderHost(terminal: terminal, enabled: true)
    let input = TerminalReaderInput(source: ReaderEmptyInput(), host: surface)
    var secure = node("Password", role: .secureField)
    secure.actionTarget = "password#1"
    secure.control = .init(actions: [.setValue])
    try surface.present(frame(1, [secure]))
    func type(_ value: String) throws -> [InputEvent] {
      for char in value { _ = try input.process(.key(.character(char))) }
      return try input.process(.key(.return)).events
    }
    _ = try type("edit")
    _ = try type("replace never-print-this")
    _ = try type("read")
    let events = try type("save")
    #expect(events.count == 1)
    if case .accessibility(let request) = events.first {
      #expect(request.action == .setValue(.text("never-print-this")))
    } else {
      Issue.record("Missing secure setValue request")
    }
    #expect(!terminal.output.contains("never-print-this"))
    #expect(!surface.commands.model.history.joined().contains("never-print-this"))
    #expect(surface.commands.pendingRequest?.action == .focus)
    #expect(surface.commands.editor == nil)
  }

  @Test("saving and reopening a reader draft preserves the displayed side of a soft wrap")
  func readerWrapAffinity() throws {
    let root = testIdentity("ReaderWrap")
    let reader = TerminalReaderHost(terminal: ReaderRecordingHost(), enabled: true)
    let surface = SharedSceneHost(terminal: reader, terminalIsAttached: true)
    let input = TerminalReaderInput(source: ReaderEmptyInput(), host: reader)
    let probe = EditingRuntimeProbe("abcdef")
    let scheduler = FrameScheduler()
    let loop = RunLoop(
      rootIdentity: root, host: surface, terminalInputReader: input, scheduler: scheduler,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [root]),
      focusTracker: FocusTracker(invalidationIdentities: [root]),
      viewBuilder: { _, _ in
        TextEditor(text: probe.binding, selection: probe.selected)
          .textEditorStyle(.plain)
          .textEditorOptions(.init(showsWrapMarkers: false))
          .frame(width: 4, height: 3)
      })
    defer { loop.lifecycleCoordinator.shutdown() }
    var frames = 0
    func update() throws {
      scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    func save() throws {
      let request = try #require(reader.commands.command("save").request)
      #expect(loop.handleAccessibilityAction(request) == .accepted)
      _ = reader.commands.acknowledge(
        .init(requestID: try #require(request.requestID), target: request.target, result: .accepted)
      )
      try update()
    }

    try update()
    _ = reader.commands.command("edit")
    _ = reader.commands.command("select 2 2")
    let end = reader.commands.command("do move.rowEnd")
    #expect(end.output.contains("Selection 4 to 4 of 6 characters. Row 1."), "\(end.output)")
    try save()
    #expect(probe.writes == 0)
    #expect(probe.selection?.head == 4)
    #expect(probe.selection?.headAffinity == .upstream)
    #expect(probe.selection?.anchorAffinity == .upstream)

    _ = reader.commands.command("edit")
    #expect(reader.commands.command("read").output.contains("Row 1."))
    _ = reader.commands.command("do move.rowStart")
    #expect(reader.commands.editor?.head == 0)
    _ = reader.commands.command("insert Z")
    _ = reader.commands.command("do move.rowEnd")
    try save()
    #expect(probe.writes == 1)
    #expect(probe.text == "Zabcdef")
    #expect(probe.selection?.head == 4)
    #expect(probe.selection?.headAffinity == .upstream)
  }

  @Test("a protected reader draft belongs to one document and displayed revision")
  func readerDraftVersion() throws {
    let root = testIdentity("VersionedReader")
    let terminal = ReaderRecordingHost()
    let reader = TerminalReaderHost(terminal: terminal, enabled: true)
    let surface = SharedSceneHost(terminal: reader, terminalIsAttached: true)
    let input = TerminalReaderInput(source: ReaderEmptyInput(), host: reader)
    let probe = EditingRuntimeProbe("first")
    let scheduler = FrameScheduler()
    let loop = RunLoop(
      rootIdentity: root, host: surface, terminalInputReader: input, scheduler: scheduler,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [root]),
      focusTracker: FocusTracker(invalidationIdentities: [root]),
      viewBuilder: { _, _ in
        SecureField("Private", text: probe.binding.withBindingSource(probe.document))
      })
    defer { loop.lifecycleCoordinator.shutdown() }
    var frames = 0
    func update() throws {
      scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    func beginDraft() {
      _ = reader.commands.command("edit")
      _ = reader.commands.command("replace proposed-value")
      #expect(reader.commands.editor?.version != nil)
    }

    try update()
    beginDraft()
    probe.text = "from-another-client"
    try update()
    #expect(reader.commands.command("save").request == nil)
    #expect(reader.commands.editor == nil)

    beginDraft()
    probe.document += 1
    try update()
    #expect(reader.commands.command("save").request == nil)
    #expect(reader.commands.editor == nil)

    beginDraft()
    let queued = try #require(reader.commands.command("save").request)
    probe.text = "newer-value"
    #expect(loop.handleAccessibilityAction(queued) == .staleTarget)
    _ = reader.commands.acknowledge(
      .init(requestID: try #require(queued.requestID), target: queued.target, result: .staleTarget))
    #expect(probe.writes == 0)
    #expect(probe.text == "newer-value")

    try update()
    beginDraft()
    let valid = try #require(reader.commands.command("save").request)
    #expect(loop.handleAccessibilityAction(valid) == .accepted)
    #expect(probe.writes == 1)
    #expect(probe.text == "proposed-value")
    #expect(!terminal.output.contains("newer-value"))
    #expect(!terminal.output.contains("proposed-value"))
  }

  @Test("reader and browser share committed actions and retain per-input acknowledgements")
  func composedRuntime() throws {
    let root = testIdentity("ReaderRuntime")
    let terminal = ReaderRecordingHost()
    let reader = TerminalReaderHost(terminal: terminal, enabled: true)
    let surface = SharedSceneHost(terminal: reader, terminalIsAttached: true)
    let input = TerminalReaderInput(source: ReaderEmptyInput(), host: reader)
    var writes = 0
    let scheduler = FrameScheduler()
    let loop = RunLoop(
      rootIdentity: root, host: surface, terminalInputReader: input,
      scheduler: scheduler,
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [root]),
      focusTracker: FocusTracker(invalidationIdentities: [root]),
      viewBuilder: { _, _ in Button("Increase") { writes += 1 } })
    defer { loop.lifecycleCoordinator.shutdown() }
    var frames = 0
    scheduler.requestInvalidation(of: [root])
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    _ = reader.commands.command("find Increase")
    let request = try #require(reader.commands.command("activate").request)
    _ = loop.handle(
      .input(

        .accessibility(.init(target: request.target, action: .activate, requestID: 1)),
        origin: .browser))
    _ = loop.handle(.input(.accessibility(request), origin: .terminal))
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(writes == 2)
    #expect(loop.latestAccessibilityActionResponse?.requestID == 1)
    #expect(reader.commands.pendingRequest == nil)
    #expect(terminal.output.contains("Action accepted"))
    try reader.setReading(false)
    #expect(!terminal.frames.isEmpty)
    try reader.setReading(true)
    #expect(writes == 2)
    #expect(reader.commands.model.currentChunk?.node.label == "Increase")
    #expect(try input.process(.key(.character("c"), modifiers: .ctrl)).exit)
  }
}

private final class ReaderEmptyInput: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> { AsyncStream { $0.finish() } }
}

private final class ReaderRecordingHost: TerminalHost, ClipboardWritingHost,
  ClipboardReadingHost
{
  let surfaceSize = CellSize(width: 40, height: 12)
  let capabilityProfile = TerminalCapabilityProfile.previewUnicode
  let appearance = TerminalAppearance.fallback
  var output = ""
  var frames: [RasterSurface] = []
  var copied: String?
  var clipboard: String?
  var clipboardReads = 0
  @MainActor func readClipboard() throws -> String? {
    clipboardReads += 1
    return clipboard
  }
  @MainActor func writeClipboard(_ text: String) throws -> Bool {
    copied = text
    return true
  }
  func enterSession() throws {}
  func exitSession() throws {}
  func writeInvalidatingBaseline(_ text: String) throws { output += text }
  func clearScreen() throws {}
  func moveCursor(to point: CellPoint) throws {}
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    frames.append(surface)
    return .fullRepaint(for: surface, capabilityProfile: capabilityProfile)
  }
}
