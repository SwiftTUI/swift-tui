import SwiftTUIRuntime

#if os(macOS)
  import AppKit
  import CoreServices
#endif

extension TextEditingServices {
  /// Opts a terminal application's editors into the host's writing tools.
  ///
  /// On macOS spelling, corrections and completions use the requested language
  /// in the system spell checker. Definitions use the user's active dictionaries.
  /// Without a locale, the current system locale is used. Each request sends
  /// one token or the explicit selection to these services. Substitution uses
  /// the local table. Other platforms use the portable dictionaries.
  public static func system(locale: String? = nil) -> Self {
    #if os(macOS)
      Self(
        locale: locale ?? Locale.current.identifier,
        operations: [.spelling, .correction, .completion, .lookup]
      ) { request in
        await NativeWritingTools.answer(request)
      }
    #else
      Self(locale: locale ?? "en-US")
    #endif
  }
}

#if os(macOS)
  @MainActor
  private enum NativeWritingTools {
    static func answer(_ request: TextEditingServiceRequest) -> TextEditingServiceResponse {
      let word = request.text
      guard !word.isEmpty, !Task.isCancelled else { return .unavailable }
      let range = NSRange(location: 0, length: word.utf16.count)
      if request.operation == .lookup {
        // Dictionary Services returns a retained string for the supplied CFString's
        // complete UTF-16 range. Consume that ownership once, before returning.
        guard
          let value = unsafe DCSCopyTextDefinition(
            nil, word as CFString, CFRange(location: 0, length: range.length))
        else { return .unavailable }
        let definition = unsafe value.takeRetainedValue() as String
        return .definition(definition)
      }

      let checker = NSSpellChecker.shared
      let requested = request.locale.prefix { $0 != "@" }.lowercased()
        .replacingOccurrences(of: "-", with: "_")
      let base = String(requested.prefix { $0 != "_" })
      let available = checker.availableLanguages
      guard
        let language = available.first(where: { $0.lowercased() == requested })
          ?? available.first(where: { $0.lowercased() == base })
      else { return .unavailable }
      let tag = NSSpellChecker.uniqueSpellDocumentTag()
      defer { checker.closeSpellDocument(withTag: tag) }
      switch request.operation {
      case .spelling:
        // The optional word-count out parameter is unused. No pointer escapes.
        let misspelling = unsafe checker.checkSpelling(
          of: word, startingAt: 0, language: language, wrap: false,
          inSpellDocumentWithTag: tag, wordCount: nil)
        return .spelledCorrectly(misspelling.location == NSNotFound)
      case .correction:
        return .suggestions(
          checker.guesses(
            forWordRange: range, in: word, language: language, inSpellDocumentWithTag: tag) ?? [])
      case .completion:
        return .suggestions(
          checker.completions(
            forPartialWordRange: range, in: word, language: language, inSpellDocumentWithTag: tag)
            ?? [])
      case .lookup, .substitution: return .unavailable
      }
    }
  }
#endif
