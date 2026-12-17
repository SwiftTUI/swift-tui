public import SwiftTUICore

/// An immutable set of exact overrides over an editing convention.
///
/// The automatic map resolves independently for each delivered event. A
/// terminal's keyboard reporting mode never changes its editing convention.
public struct TextEditingKeymap: Equatable, Sendable {
  private enum Base: Sendable {
    case automatic, terminal, classic, apple, desktop, unknownBrowser, empty
  }

  private typealias Table = [KeyPress: TextEditingCommand]
  private let base: Base
  private var overrides: Table = [:]

  private init(_ base: Base) { self.base = base }

  /// Resolves a convention for the input source of each event.
  public static let automatic = Self(.automatic)
  /// Terminal navigation, including Control-A and Control-E for displayed row edges.
  public static let terminal = Self(.terminal)
  /// Terminal shortcuts with Control-A restored to Select All.
  public static let classic = Self(.classic)
  /// Command shortcuts and Option-based word navigation.
  public static let apple = Self(.apple)
  /// Control shortcuts and desktop navigation.
  public static let desktop = Self(.desktop)
  /// Accepts ordinary committed text and paste without any preset shortcuts.
  public static let empty = Self(.empty)

  /// Replaces a single chord. The last binding for that chord wins.
  public func binding(
    _ key: Key, modifiers: EventModifiers = [], to command: TextEditingCommand
  ) -> Self {
    var result = self
    result.overrides[KeyPress(key, modifiers: modifiers).shortcut] = command
    return result
  }

  /// Restores this chord's preset behavior without changing other overrides.
  public func removingOverride(_ key: Key, modifiers: EventModifiers = []) -> Self {
    var result = self
    result.overrides.removeValue(forKey: KeyPress(key, modifiers: modifiers).shortcut)
    return result
  }

  /// Sets both a movement and its Shift-extending counterpart.
  public func movement(
    _ key: Key, modifiers: EventModifiers = [], to destination: TextEditingMovement
  ) -> Self {
    binding(key, modifiers: modifiers.subtracting(.shift), to: .move(destination))
      .binding(key, modifiers: modifiers.union(.shift), to: .move(destination, extending: true))
  }

  /// Returns the action for an exact chord, including custom bindings.
  /// The automatic map uses the event's originating keyboard convention.
  /// Unbound printable characters are handled by the control as ordinary text.
  public func command(for keyPress: KeyPress) -> TextEditingCommand? {
    let chord = keyPress.shortcut
    if let exact = overrides[chord] { return exact }
    if let baseKey = keyPress.alternateShortcut, let alternate = overrides[baseKey] {
      return alternate
    }
    let table = preset(for: keyPress.metadata.convention)
    if let exact = table[chord] { return exact }
    guard let baseKey = keyPress.alternateShortcut else { return nil }
    return table[baseKey]
  }

  /// Returns a sorted list of chords assigned to a command. Without an input
  /// event, the automatic map uses terminal conventions.
  public func shortcuts(for command: TextEditingCommand) -> [KeyPress] {
    bindings(for: .terminal).compactMap { $0.value == command ? $0.key : nil }
      .sorted { $0.shortcutLabel < $1.shortcutLabel }
  }

  package func resolve(
    _ press: KeyPress, traits: TextInputTraits, options: TextEditorOptions
  ) -> TextEditingCommand? {
    if let exact = overrides[press.shortcut] { return exact }
    if let baseKey = press.alternateShortcut, let alternate = overrides[baseKey] {
      return alternate
    }
    if base != .empty {
      if press.key == .return && press.modifiers.isEmpty && !traits.isMultiline { return .submit }
      if press.key == .tab && traits.isMultiline {
        switch (options.tab, press.modifiers) {
        case (.literal, []), (.soft, []): return .insertTab
        case (.indent, []): return .indent
        case (.indent, .shift): return .outdent
        default: break
        }
      }
    }
    if let result = command(for: press) {
      if result == .insertNewline, !traits.isMultiline { return nil }
      return result
    }
    return nil
  }

  package func bindings(for convention: TextEditingConvention) -> [KeyPress: TextEditingCommand] {
    var result = preset(for: convention)
    for (key, action) in overrides {
      if action == .passThrough { result.removeValue(forKey: key) } else { result[key] = action }
    }
    return result
  }

  package func hasOverride(for press: KeyPress) -> Bool {
    overrides[press.shortcut] != nil
      || press.alternateShortcut.map { overrides[$0] != nil } == true
  }

  private func preset(for convention: TextEditingConvention) -> Table {
    switch base {
    case .automatic:
      switch convention {
      case .terminal: Self.terminalBindings
      case .apple: Self.appleBindings
      case .desktop: Self.desktopBindings
      case .unknownBrowser: Self.browserBindings
      }
    case .terminal: Self.terminalBindings
    case .classic: Self.classicBindings
    case .apple: Self.appleBindings
    case .desktop: Self.desktopBindings
    case .unknownBrowser: Self.browserBindings
    case .empty: [:]
    }
  }

  private static let terminalBindings = compile(.terminal)
  private static let classicBindings = compile(.classic)
  private static let appleBindings = compile(.apple)
  private static let desktopBindings = compile(.desktop)
  private static let browserBindings = compile(.unknownBrowser)

  private static func compile(_ base: Base) -> Table {
    var table: Table = [:]
    func bind(_ key: Key, _ modifiers: EventModifiers, _ command: TextEditingCommand) {
      table[KeyPress(key, modifiers: modifiers)] = command
    }
    func move(_ key: Key, _ modifiers: EventModifiers, _ destination: TextEditingMovement) {
      bind(key, modifiers, .move(destination))
      bind(key, modifiers.union(.shift), .move(destination, extending: true))
    }
    func editing(_ modifier: EventModifiers) {
      bind(.character("c"), modifier, .copy)
      bind(.character("x"), modifier, .cut)
      bind(.character("v"), modifier, .paste)
      bind(.character("z"), modifier, .undo)
      bind(.character("z"), modifier.union(.shift), .redo)
    }
    func words(_ modifier: EventModifiers, _ forward: TextEditingMovement) {
      move(.arrowLeft, modifier, .previousWord)
      move(.arrowRight, modifier, forward)
      bind(.backspace, modifier, .delete(to: .previousWord))
      bind(.delete, modifier, .delete(to: forward))
    }

    let terminal = base == .terminal || base == .classic
    let desktop = base == .desktop || base == .unknownBrowser
    move(.arrowLeft, [], .left)
    move(.arrowRight, [], .right)
    move(.arrowUp, [], .up)
    move(.arrowDown, [], .down)
    for modifiers: EventModifiers in [[], .shift] {
      bind(.backspace, modifiers, .delete(to: .left))
      bind(.delete, modifiers, .delete(to: .right))
      bind(.return, modifiers, .insertNewline)
    }
    bind(.return, .alt, .insertNewline)
    if base != .apple {
      move(.home, [], .rowStart)
      move(.end, [], .rowEnd)
      move(.home, .ctrl, .documentStart)
      move(.end, .ctrl, .documentEnd)
      move(.pageUp, [], .pageUp)
      move(.pageDown, [], .pageDown)
      move(.arrowUp, .ctrl, .paragraphStart)
      move(.arrowDown, .ctrl, .paragraphEnd)
      editing(.ctrl)
      words(.ctrl, .nextWord)
    }
    if base != .desktop {
      move(.arrowLeft, .command, .rowStart)
      move(.arrowRight, .command, .rowEnd)
      move(.arrowUp, .command, .documentStart)
      move(.arrowDown, .command, .documentEnd)
      bind(.backspace, .command, .delete(to: .rowStart))
      bind(.delete, .command, .delete(to: .rowEnd))
      bind(.character("a"), .command, .selectAll)
      editing(.command)
      bind(.character("f"), .command, .find)
      bind(.character("f"), [.command, .alt], .replace)
      bind(.character("g"), .command, .findNext)
      bind(.character("g"), [.command, .shift], .findPrevious)
    }
    if terminal || base == .apple {
      move(.character("b"), .ctrl, .left)
      move(.character("f"), .ctrl, .right)
      move(.character("p"), .ctrl, .up)
      move(.character("n"), .ctrl, .down)
      move(.character("a"), .ctrl, terminal ? .rowStart : .paragraphStart)
      move(.character("e"), .ctrl, terminal ? .rowEnd : .paragraphEnd)
      move(.arrowUp, .alt, .paragraphStart)
      move(.arrowDown, .alt, .paragraphEnd)
      words(.alt, .wordEnd)
      bind(.character("h"), .ctrl, .delete(to: .left))
      bind(.character("d"), .ctrl, .delete(to: .right))
      bind(.character("u"), .ctrl, .killToParagraphStart)
      bind(.character("k"), .ctrl, .killToParagraphEnd)
      bind(.character("y"), .ctrl, .yank)
      bind(.character("t"), .ctrl, .transposeCharacters)
      bind(.character("o"), .ctrl, .openLine)
    }
    if terminal {
      move(.character("b"), .alt, .previousWord)
      move(.character("f"), .alt, .wordEnd)
      bind(.character("a"), .alt, .selectAll)
      bind(.character("w"), .ctrl, .delete(to: .previousWord))
      bind(.character("d"), .alt, .delete(to: .wordEnd))
      bind(.character("/"), .alt, .complete)
      bind(.character("g"), .ctrl, .editMenu)
      bind(.functionKey(4), [], .editMenu)
      bind(.space, .ctrl, .toggleSelection)
      bind(.functionKey(2), [], .toggleSelection)
      if base == .classic {
        bind(.character("a"), .ctrl, .selectAll)
        bind(.character("a"), [.ctrl, .shift], .selectAll)
      }
    } else {
      bind(.functionKey(10), .shift, .editMenu)
    }
    if base == .apple {
      bind(.home, [], .scroll(.start))
      bind(.end, [], .scroll(.end))
      bind(.home, .shift, .move(.documentStart, extending: true))
      bind(.end, .shift, .move(.documentEnd, extending: true))
      bind(.pageUp, [], .scroll(.pageUp))
      bind(.pageDown, [], .scroll(.pageDown))
      bind(.pageUp, .shift, .move(.pageUp, extending: true))
      bind(.pageDown, .shift, .move(.pageDown, extending: true))
      move(.pageUp, .alt, .pageUp)
      move(.pageDown, .alt, .pageDown)
      bind(.escape, .alt, .complete)
    }
    if desktop {
      bind(.character("a"), .ctrl, .selectAll)
      bind(.character("y"), .ctrl, .redo)
      bind(.insert, [], .toggleOverwrite)
      bind(.insert, .ctrl, .copy)
      bind(.delete, .shift, .cut)
      bind(.insert, .shift, .paste)
      bind(.character("f"), .ctrl, .find)
      bind(.functionKey(3), [], .findNext)
      bind(.functionKey(3), .shift, .findPrevious)
      bind(.character("h"), .ctrl, .replace)
      bind(.space, .ctrl, .complete)
    }
    return table
  }
}

extension KeyPress {
  /// A readable label for a shortcut in a menu or a keyboard reference.
  public var shortcutLabel: String {
    var parts: [String] = []
    if modifiers.contains(.ctrl) { parts.append("Ctrl") }
    if modifiers.contains(.alt) { parts.append("Alt") }
    if modifiers.contains(.shift) { parts.append("Shift") }
    if modifiers.contains(.command) { parts.append("Command") }
    if modifiers.contains(.hyper) { parts.append("Hyper") }
    if modifiers.contains(.meta) { parts.append("Meta") }
    let name: String =
      switch key {
      case .character(let c): c.uppercased()
      case .return: "Return"
      case .space: "Space"
      case .tab: "Tab"
      case .arrowLeft: "Left"
      case .arrowRight: "Right"
      case .arrowUp: "Up"
      case .arrowDown: "Down"
      case .backspace: "Backspace"
      case .escape: "Escape"
      case .home: "Home"
      case .end: "End"
      case .insert: "Insert"
      case .delete: "Delete"
      case .pageUp: "Page Up"
      case .pageDown: "Page Down"
      case .functionKey(let index): "F\(index)"
      }
    parts.append(name)
    return parts.joined(separator: "+")
  }
}

/// Group the delivered labels once per effective map. Availability changes
/// with the selection and history and is always evaluated separately.
struct EditorShortcutLabels {
  let map: TextEditingKeymap
  let convention: TextEditingConvention
  let transport: KeyEventTransport
  let multiline: Bool
  let tab: TextEditorOptions.TabBehavior
  var labels: [TextEditingCommand: [String]] = [:]

  func canLabel(_ key: KeyPress) -> Bool {
    switch transport {
    case .unknown:
      // A shared scene can start before any keyboard is attached.
      // A terminal chord would be misleading on a Windows or browser host.
      return false
    case .classic, .xterm:
      if key.modifiers == .ctrl, case .character(let letter) = key.key {
        return letter.isASCII && letter.isLetter && !"hijm".contains(letter)
      }
      return key.modifiers.isEmpty
    case .windows:
      return key.modifiers.intersection([.command, .hyper, .meta]).isEmpty
    case .browser:
      if convention == .unknownBrowser, !key.modifiers.isEmpty { return false }
      return canDeliverInBrowser(key.shortcut)
    case .kitty: return true
    }
  }

  // Match browserKey and reservedBrowserKey in the web host. Never suggest a
  // shortcut that the browser retains for navigation or native text input.
  private func canDeliverInBrowser(_ press: KeyPress) -> Bool {
    let key = press.key
    let modifiers = press.modifiers
    guard modifiers.intersection([.hyper, .meta]).isEmpty else { return false }
    let alt = modifiers.contains(.alt)
    let control = modifiers.contains(.ctrl)
    let command = modifiers.contains(.command)
    let apple = convention == .apple
    if case .functionKey(let n) = key,
      !(1...24).contains(n) || [5, 6, 11, 12].contains(n)
    {
      return false
    }
    if alt {
      if key == .functionKey(4) || key == .tab || key == .escape { return false }
      if !apple && (key == .arrowLeft || key == .arrowRight) { return false }
      if apple && !command && !control {
        if case .character = key { return false }
        if key == .space { return false }
      }
    }
    if control {
      if key == .tab || key == .pageUp || key == .pageDown || key == .escape { return false }
      if alt && key == .delete { return false }
    }
    if command && (key == .escape || (control && key == .character("f"))) { return false }
    guard command || (control && !apple) else { return true }
    if key == .tab || key == .space { return false }
    guard case .character(let c) = key else { return true }
    if " qwtnrlhjduop[]{}=+-_,.0123456789".contains(c) { return false }
    if command && "m`~".contains(c) { return false }
    if modifiers.contains(.shift) && "icb".contains(c) { return false }
    if alt && "ijc".contains(c) { return false }
    return true
  }
}

extension TextInputController {
  func shortcutLabels(for command: TextEditingCommand) -> [String] {
    guard canPerform(command) else { return [] }
    return shortcutLabels[command] ?? []
  }

  var shortcutLabels: [TextEditingCommand: [String]] {
    if let cache = session.shortcuts, cache.map == map, cache.tab == options.tab,
      cache.multiline == traits.isMultiline, cache.convention == session.convention,
      cache.transport == session.transport
    {
      return cache.labels
    }
    var cache = EditorShortcutLabels(
      map: map, convention: session.convention, transport: session.transport,
      multiline: traits.isMultiline, tab: options.tab)
    // Do not include temporary extra bindings from the open panel.
    var keys = Set(map.bindings(for: session.convention).keys)
    keys.insert(.init(.tab))
    keys.insert(.init(.tab, modifiers: .shift))
    for var key in keys where cache.canLabel(key) {
      key.metadata.convention = session.convention
      guard let command = map.resolve(key, traits: traits, options: options),
        command != .passThrough, command != .consume
      else { continue }
      let label = key.shortcutLabel
      cache.labels[command, default: []].append(label)
      if command == .toggleSelection {
        // Only the currently available action survives canPerform(_:).
        cache.labels[.startSelection, default: []].append(label)
        cache.labels[.finishSelection, default: []].append(label)
      }
    }
    cache.labels = cache.labels.mapValues { $0.sorted() }
    session.shortcuts = cache
    return cache.labels
  }
}
