import SwiftTUICore

/// A local dictionary. Entries are compared without regard to capitalization.
public struct TextEditingDictionary: Sendable {
  let words: Set<String>
  let replacements: [String: String]
  let definitions: [String: String]
  private let ordered: [String]

  /// Creates a dictionary for a language supplied by the application.
  public init(
    words: Set<String>, replacements: [String: String] = [:], definitions: [String: String] = [:]
  ) {
    self.words = Set(words.lazy.map { $0.lowercased() })
    ordered = self.words.sorted()
    func folded(_ entries: [String: String]) -> [String: String] {
      var result: [String: String] = [:]
      for key in entries.keys.sorted() { result[key.lowercased()] = entries[key] }
      return result
    }
    self.replacements = folded(replacements)
    self.definitions = folded(definitions)
  }

  /// Loads one word per line, ignoring blank lines and surrounding whitespace.
  /// The caller provides the contents so hosts can use a resource or a user dictionary.
  public init(
    wordList: String, replacements: [String: String] = [:], definitions: [String: String] = [:]
  ) {
    var words: Set<String> = []
    for line in wordList.split(whereSeparator: \.isNewline) {
      guard let first = line.firstIndex(where: { !$0.isWhitespace }),
        let last = line.lastIndex(where: { !$0.isWhitespace })
      else { continue }
      words.insert(String(line[first...last]))
    }
    self.init(words: words, replacements: replacements, definitions: definitions)
  }

  fileprivate static let commonCorrections = [
    "teh": "the", "adn": "and", "recieve": "receive", "wierd": "weird",
    "adress": "address", "definately": "definitely", "dont": "don't", "cantt": "can't",
    "thier": "their", "becuase": "because", "seperate": "separate", "taht": "that",
  ]

  /// The bundled US English spelling list, common corrections and a small glossary.
  /// Loaded lazily on first use. See EnglishWords-Notice.txt for attribution.
  public static let english: Self = {
    var word: [UInt8] = []
    var words: Set<String> = []
    for byte in encodedEnglish.utf8 {
      if (65...90).contains(byte) {
        if !word.isEmpty { words.insert(String(decoding: word, as: UTF8.self)) }
        word = Array(String(decoding: word, as: UTF8.self).prefix(Int(byte - 65)).utf8)
      } else if byte > 32 {
        word.append(byte)
      }
    }
    if !word.isEmpty { words.insert(String(decoding: word, as: UTF8.self)) }
    words.formUnion(["swifttui", "emoji", "unicode"])
    return Self(
      words: words,
      replacements: commonCorrections,
      definitions: [
        "caret": "The position where the next character will be inserted.",
        "clipboard": "Storage for text or other content copied between locations.",
        "cursor": "A visible indicator of the current position on a display.",
        "editor": "A program or control for changing a document.",
        "grapheme": "A unit of written text perceived as one character.",
        "selection": "The range of text an editing command will act on.",
        "swift": "Moving quickly. Also a programming language.",
        "terminal": "An interface for exchanging text with a running program.",
        "undo": "To reverse the effect of an earlier change.",
      ])
  }()

  func completions(for prefix: String) -> [String] {
    guard !prefix.isEmpty else { return [] }
    var lower = 0
    var upper = ordered.count
    while lower < upper {
      let midpoint = (lower + upper) / 2
      if ordered[midpoint] <= prefix { lower = midpoint + 1 } else { upper = midpoint }
    }
    return Array(ordered[lower...].prefix(12).prefix { $0.hasPrefix(prefix) })
  }

  func suggestions(for word: String) -> [String] {
    let preferred = replacements[word]
    var result = preferred.map { [$0] } ?? []
    guard !word.isEmpty, word.utf8.count <= 64 else { return result }
    let letters = Array(word)
    // A single deletion, substitution, insertion or adjacent transposition.
    // Work in Characters to handle supplied non-Latin dictionaries too.
    for candidate in ordered {
      if Task.isCancelled || result.count >= 12 { break }
      guard candidate != preferred, candidate != word,
        abs(candidate.count - letters.count) <= 1
      else { continue }
      let other = Array(candidate)
      let shorter = other.count <= letters.count ? other : letters
      let longer = other.count <= letters.count ? letters : other
      let first = shorter.indices.first { shorter[$0] != longer[$0] } ?? shorter.count
      if shorter.count != longer.count {
        if shorter[first...].elementsEqual(longer[(first + 1)...]) { result.append(candidate) }
      } else if first < shorter.count {
        if shorter[(first + 1)...].elementsEqual(longer[(first + 1)...])
          || (first + 1 < shorter.count && shorter[first] == longer[first + 1]
            && shorter[first + 1] == longer[first]
            && shorter[(first + 2)...].elementsEqual(longer[(first + 2)...]))
        {
          result.append(candidate)
        }
      }
    }
    return result
  }
}

/// A scoped language operation. Context is limited to the token being checked.
public struct TextEditingServiceRequest: Sendable {
  /// The kind of data the editor needs.
  public enum Operation: String, Hashable, Sendable, CaseIterable {
    /// Check one token.
    case spelling
    /// Suggest corrections for one token.
    case correction
    /// Complete a prefix.
    case completion
    /// Look up an explicit replacement.
    case substitution
    /// Retrieve a definition.
    case lookup
  }

  /// Requested operation.
  public let operation: Operation
  /// Language tag selected by the application.
  public let locale: String
  /// The token or prefix at the requested range.
  public let text: String
  /// Source range in Swift Character offsets.
  public let range: Range<Int>
  /// Version of the requesting document.
  public let revision: UInt64
}

/// Data returned by a writing service. Only the editor applies replacements.
public enum TextEditingServiceResponse: Sendable, Equatable {
  /// This language, operation or entry is unavailable.
  case unavailable
  /// Result of a spelling check.
  case spelledCorrectly(Bool)
  /// Candidates in priority order.
  case suggestions([String])
  /// Plain text for the definition panel.
  case definition(String)
}

/// A local writing service or an explicitly installed host provider.
///
/// The default has no external dependency and sends no text off device.
/// A custom provider only receives requests for operations it declares.
public struct TextEditingServices: Sendable {
  /// An asynchronous provider of language data, such as the host's spelling service.
  public typealias Provider =
    @Sendable (TextEditingServiceRequest) async -> TextEditingServiceResponse

  /// Language tag passed to the provider.
  public let locale: String
  /// Word boundaries used by navigation, search, selection and writing services.
  public var tokenizer: TextWordTokenizer
  /// Localized names keyed by stable command ID.
  public var commandNames: [String: String]
  /// Operations implemented by the supplied provider.
  public let operations: Set<TextEditingServiceRequest.Operation>
  let provider: Provider?
  private let supplied: TextEditingDictionary?

  /// Uses a supplied dictionary, or the bundled list for English. Other
  /// locales retain document completion even when no list is installed.
  public init(
    locale: String = "en-US", dictionary: TextEditingDictionary? = nil,
    tokenizer: TextWordTokenizer = .unicode, commandNames: [String: String] = [:],
    operations: Set<TextEditingServiceRequest.Operation> = [], provider: Provider? = nil
  ) {
    self.locale = locale
    self.supplied = dictionary
    self.tokenizer = tokenizer
    self.commandNames = commandNames
    self.operations = provider == nil ? [] : operations
    self.provider = provider
  }

  /// Returns the localized label, falling back to the built-in English name.
  public func name(for command: TextEditingCommand) -> String {
    guard let name = commandNames[command.id], !name.isEmpty else { return command.displayName }
    return name
  }

  // Track the value inputs that affect results, excluding labels and closures.
  // These collections share storage with the caller. Reading the supplied
  // dictionary directly also keeps the default English list lazy.
  struct LanguageConfiguration: Equatable {
    let locale: String
    let operations: Set<TextEditingServiceRequest.Operation>
    let tokenizer: TextWordTokenizer.Configuration
    let words: Set<String>?
    let replacements: [String: String]?
    let definitions: [String: String]?
  }

  var languageConfiguration: LanguageConfiguration {
    .init(
      locale: locale, operations: operations, tokenizer: tokenizer.configuration,
      words: supplied?.words, replacements: supplied?.replacements,
      definitions: supplied?.definitions)
  }

  private var usesEnglish: Bool {
    locale.prefix { $0 != "-" && $0 != "_" }.lowercased() == "en"
  }

  var dictionary: TextEditingDictionary? {
    supplied ?? (usesEnglish ? .english : nil)
  }

  // Do not load the spelling list on the main actor when typing a space.
  func automaticReplacement(for word: String) -> String? {
    if let supplied { return supplied.replacements[word] }
    return usesEnglish ? TextEditingDictionary.commonCorrections[word] : nil
  }

  func answer(_ request: TextEditingServiceRequest) async -> TextEditingServiceResponse {
    if let provider, operations.contains(request.operation) {
      return await provider(request)
    }
    guard let dictionary else { return .unavailable }
    let word = request.text.lowercased()
    switch request.operation {
    case .spelling: return .spelledCorrectly(dictionary.words.contains(word))
    case .correction: return .suggestions(dictionary.suggestions(for: word))
    case .completion: return .suggestions(dictionary.completions(for: word))
    case .substitution: return .suggestions(dictionary.replacements[word].map { [$0] } ?? [])
    case .lookup: return dictionary.definitions[word].map { .definition($0) } ?? .unavailable
    }
  }
}

private enum TextEditingServicesKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue = TextEditingServices()
}

extension EnvironmentValues {
  /// The writing services used by text controls in this environment.
  public var textEditingServices: TextEditingServices {
    get { self[TextEditingServicesKey.self] }
    set { self[TextEditingServicesKey.self] = newValue }
  }
}

extension View {
  /// Supplies local dictionaries, command names or a language provider to descendant editors.
  @MainActor
  public func textEditingServices(_ services: TextEditingServices) -> some View {
    environment(\.textEditingServices, services)
  }
}
