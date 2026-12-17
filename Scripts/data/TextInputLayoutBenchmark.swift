// Run via Scripts/benchmark_text_input_layout.sh. Timing is diagnostic.
// Check the amount of layout work independently of machine speed.
import SwiftTUICore

#if EDITOR_RUNTIME_BENCHMARK
  @_spi(Testing) import SwiftTUITestSupport
  import SwiftTUIViews
#endif

#if canImport(Darwin)
  import Darwin

  private func heap() -> (bytes: Int, blocks: Int) {
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    return (stats.size_in_use, Int(stats.blocks_in_use))
  }
#endif

private func measure(_ name: String, _ action: () throws -> Void) rethrows {
  #if canImport(Darwin)
    let start = heap()
  #endif
  let elapsed = try ContinuousClock().measure { try action() }
  #if canImport(Darwin)
    let end = heap()
    print(
      name, elapsed, "live heap delta", end.bytes - start.bytes, "bytes,",
      end.blocks - start.blocks, "blocks")
  #else
    print(name, elapsed)
  #endif
}

private enum BenchmarkError: Error {
  case unnecessaryReflow
  case missedParagraphReflow
  case missingEditorFrame
}

private func exercise(_ label: String, _ source: String, reusesWordRows: Bool = false) throws {
  var text = source
  let cache = TextInputLayoutCache()
  var revision: UInt64 = 1
  var count = 0
  print(label, "source graphemes", text.count)
  measure("Cold layout") {
    count = cache.layout(for: text, width: 80, revision: revision).textCount
  }
  var checksum = 0
  measure("100000 cached positions") {
    for i in 0..<100_000 {
      let map = cache.layout(for: text, width: 80, revision: revision)
      let position = TextInputPosition(offset: .init((i * 8191) % count))
      let next = map.visualPosition(from: position, delta: 1)
      let point = map.caretPoint(for: next)
      let hit = map.nearestPosition(to: point)
      checksum &+= map.utf16Offset(for: hit.offset)
    }
  }
  print("Position checksum", checksum, "reflows", cache.reflowCount)
  guard cache.reflowCount == 1 else { throw BenchmarkError.unnecessaryReflow }

  func edit(_ insertion: String) {
    let original = text
    let offset = count / 2
    text.insert(contentsOf: insertion, at: text.index(text.startIndex, offsetBy: offset))
    revision += 1
    cache.recordChange(
      from: original, to: text, replacing: offset..<offset, with: insertion, revision: revision)
    count = cache.layout(for: text, width: 80, revision: revision).textCount
  }
  measure("20 single-character insertions") { for _ in 0..<20 { edit("x") } }
  let paste = String(repeating: "inserted paragraph.\n", count: 500)
  measure("Paste 10000 characters") { edit(paste) }
  measure("Resize from 80 to 48 cells") {
    _ = cache.layout(for: text, width: 48, revision: revision)
  }
  print(
    "Edited graphemes", count, "reflows", cache.reflowCount, "incremental",
    cache.incrementalReflowCount, "reused full rows", cache.reusedRowGeometryCount)
  guard cache.incrementalReflowCount == 21 else { throw BenchmarkError.missedParagraphReflow }
  guard !reusesWordRows || cache.reusedRowGeometryCount > 0 else {
    throw BenchmarkError.unnecessaryReflow
  }
}

private let paragraphs = String(
  repeating: "012345678901234567890123456789012345678\n", count: 5000)
private let token = String(repeating: "0123456789", count: 20000)
private let prose = String(repeating: "Swift TUI editor drafts. ", count: 8000)
try exercise("5000 paragraphs", paragraphs)
try exercise("Single paragraph", token, reusesWordRows: true)
try exercise("Continuous prose", prose, reusesWordRows: true)

#if EDITOR_RUNTIME_BENCHMARK
  private struct EditableDraft: View {
    @State private var text: String
    init(_ source: String) { _text = State(initialValue: source) }
    var body: some View { TextEditor(text: $text).textEditorStyle(.plain) }
  }

  private struct PositionedDraft: View {
    @State private var text: String
    @State private var selection: TextEditorSelection?
    init(_ source: String, offset: Int) {
      _text = State(initialValue: source)
      _selection = State(initialValue: .caret(at: offset))
    }
    var body: some View {
      TextEditor(text: $text, selection: $selection).textEditorStyle(.plain)
    }
  }

  @MainActor
  private func runtime<Content: View>(
    _ label: String, editable: Bool = false, @ViewBuilder content: @escaping () -> Content
  ) throws {
    let start = ContinuousClock.now
    let harness = try RunLoopTestHarness(size: .init(width: 80, height: 24), content: content)
    defer { harness.shutdown() }
    print(label, "initial frame", ContinuousClock.now - start)
    try harness.press(.init(.arrowLeft))
    let before = harness.frameCount
    try measure("100 arrow keys including rendered frames") {
      for i in 0..<100 {
        try harness.press(.init(i.isMultiple(of: 2) ? .arrowLeft : .arrowRight))
      }
    }
    let frames = harness.frameCount - before
    print("Navigation frames", frames)
    guard frames >= 100 else { throw BenchmarkError.missingEditorFrame }
    if editable {
      try measure("20 keystrokes") {
        for _ in 0..<20 { try harness.press(.init(.character("x"))) }
      }
      guard harness.lines.contains(where: { $0.contains("xxxxx") }) else {
        throw BenchmarkError.missingEditorFrame
      }
      try measure("Paste 10000 characters") {
        try harness.paste(String(repeating: "inserted paragraph.\n", count: 500))
      }
      try measure("Resize") { try harness.resize(to: .init(width: 48, height: 24)) }
    }
  }

  private let short = String(paragraphs.prefix(2000))
  try runtime("2000 characters") { EditableDraft(short) }
  try runtime("5000 paragraphs", editable: true) { EditableDraft(paragraphs) }
  try runtime("Single paragraph", editable: true) { EditableDraft(token) }
  try runtime("Continuous prose", editable: true) { EditableDraft(prose) }
  try runtime("Prose midpoint", editable: true) { PositionedDraft(prose, offset: 100_000) }
  try runtime("Unversioned binding") {
    TextEditor(text: .constant(paragraphs)).textEditorStyle(.plain)
  }
#endif
