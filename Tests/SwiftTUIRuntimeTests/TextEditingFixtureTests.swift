import Foundation
@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// The same source, coordinates and disposition for the terminal byte
/// stream, console VT and the logical keyboard records of both browser maps.
@MainActor
@Suite("Portable editing vectors", .serialized)
struct TextEditingFixtureTests {
  private struct Vector: Decodable {
    let name: String
    let width: Int
    let text: String
    let anchor: Int
    let head: Int
    let inputs: [Input]
    let result: Result

    struct Result: Decodable {
      let text: String
      let anchor: Int
      let head: Int
      let upstream: Bool
      let x: Int
      let y: Int
      let utf16Anchor: Int
      let utf16Head: Int
      let handled: Bool
    }

    struct Input: Decodable {
      enum Dialect: String, Decodable { case kitty, classic, windows, apple, desktop }
      let dialect: Dialect
      let bytes: String?
      let keys: [[String]]?

      func presses() throws -> [KeyPress] {
        switch dialect {
        case .classic, .kitty, .windows:
          var parser = TerminalInputParser(
            mouseCoordinateMode: .cells, keyboardProtocol: dialect == .kitty ? .kitty : .classic,
            windowsConsole: dialect == .windows)
          let stream = try #require(bytes)
          return stream.utf8.flatMap { parser.feed([$0]) }.compactMap { event in
            guard case .key(let press) = event else {
              Issue.record("Expected a key in \(dialect) input")
              return nil
            }
            return press
          }
        case .apple, .desktop:
          let events = try #require(keys)
          return try events.map { fields in
            let symbol = try #require(fields.first)
            let key: Key
            switch symbol {
            case "Left": key = .arrowLeft
            case "Right": key = .arrowRight
            case "Home": key = .home
            case "End": key = .end
            default:
              let character = try #require(symbol.first)
              #expect(symbol.count == 1)
              key = .character(character)
            }
            var modifiers: EventModifiers = []
            for name in fields.dropFirst() {
              switch name {
              case "ctrl": modifiers.insert(.ctrl)
              case "shift": modifiers.insert(.shift)
              case "command": modifiers.insert(.command)
              default: Issue.record("Unknown modifier \(name)")
              }
            }
            return KeyPress(
              key, modifiers: modifiers,
              metadata: .init(
                convention: dialect == .apple ? .apple : .desktop, transport: .browser))
          }
        }
      }
    }
  }

  @Test("fixture inputs agree on source bytes, direction, affinity, caret and consumption")
  func vectors() throws {
    let path = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Fixtures/TextEditing.json")
    let vectors = try JSONDecoder().decode([Vector].self, from: Data(contentsOf: path))
    #expect(!vectors.isEmpty)
    for vector in vectors {
      for input in vector.inputs {
        let label = "\(vector.name) via \(input.dialect.rawValue)"
        let probe = EditingRuntimeProbe(
          vector.text, selection: .init(anchor: vector.anchor, head: vector.head))
        let harness = try probe.harness(size: .init(width: vector.width, height: 3))
        defer { harness.shutdown() }
        let expected = vector.result
        let keys = try input.presses()
        #expect(!keys.isEmpty, "\(label)")
        for press in keys {
          let editor = try probe.editor(harness)
          let handled = editor.handle(press)
          #expect(handled == expected.handled, "\(label)")
        }
        _ = try harness.render()
        let editor = try probe.editor(harness)
        #expect(probe.text.utf8.elementsEqual(expected.text.utf8), "\(label)")
        #expect(editor.value.selection.anchor.rawValue == expected.anchor, "\(label)")
        #expect(editor.value.selection.head.rawValue == expected.head, "\(label)")
        #expect((editor.value.selection.headAffinity == .upstream) == expected.upstream, "\(label)")
        let node = try #require(
          harness.runLoop.presentedSemanticSnapshot.accessibilityNodes.first {
            $0.identity == probe.identity
          })
        let snapshot = try #require(node.textInput)
        let lower = min(expected.utf16Anchor, expected.utf16Head)
        let upper = max(expected.utf16Anchor, expected.utf16Head)
        #expect(snapshot.selection == lower..<upper, "\(label)")
        #expect(snapshot.insertionOffset == expected.utf16Head, "\(label)")
        #expect(snapshot.caretBounds?.origin == .init(x: expected.x, y: expected.y), "\(label)")
      }
    }
  }
}
