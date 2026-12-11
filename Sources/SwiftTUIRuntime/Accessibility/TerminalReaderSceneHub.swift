import SwiftTUICore

/// Routes reader input to existing scene owners. No graph, state or action token is copied.
@MainActor
package final class TerminalReaderSceneHub {
  private struct Entry {
    var id: WindowIdentifier
    var title: String?
    var host: TerminalReaderHost
    var input: SharedSceneInputReader
  }
  private var entries: [Entry] = []
  private var selected = 0

  package init(endpoints: [SharedSceneEndpoint]) {
    entries = endpoints.compactMap { endpoint in
      guard let host = endpoint.host.terminal as? TerminalReaderHost else { return nil }
      return .init(
        id: endpoint.descriptor.id, title: endpoint.descriptor.title,
        host: host, input: endpoint.input)
    }
  }

  package var selectedHost: TerminalReaderHost? {
    entries.indices.contains(selected) ? entries[selected].host : nil
  }
  package var listing: String {
    "Scenes:\n"
      + entries.enumerated().map {
        "\($0.offset == selected ? "Current: " : "")\(TerminalReaderModel.safe($0.element.id.rawValue))"
          + ($0.element.title.map { " — " + TerminalReaderModel.safe($0) } ?? "")
      }.joined(separator: "\n") + "\nUse scene ID to review and operate a scene."
  }

  package func select(_ id: WindowIdentifier) -> String {
    guard let index = entries.firstIndex(where: { $0.id == id }) else {
      return "Unknown scene. " + listing
    }
    reset()
    selected = index
    guard let primary = entries.first else { return "No scenes available." }
    if index != 0 {
      primary.host.suppressReaderPresentation = true
      entries[index].host.externalReaderOutput =
        primary.host.terminal as? any TerminalCommandHost
    }
    return "Scene \(TerminalReaderModel.safe(id.rawValue)).\n"
      + entries[index].host.commands.model.read()
  }

  package func route(_ events: [InputEvent]) -> [InputEvent] {
    guard selected != 0, entries.indices.contains(selected) else { return events }
    for event in events { entries[selected].input.sendReaderEvent(event) }
    return []
  }

  package func reset() {
    for entry in entries {
      entry.host.externalReaderOutput = nil
      entry.host.suppressReaderPresentation = false
      entry.host.commands.editor = nil
      entry.host.commandIsBeingTyped = false
    }
    selected = 0
  }
}
