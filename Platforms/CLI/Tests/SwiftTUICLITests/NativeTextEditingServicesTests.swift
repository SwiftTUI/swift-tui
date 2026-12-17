import Testing

@testable import SwiftTUITerminalCLI
@testable import SwiftTUIViews

struct NativeTextEditingServicesTests {
  @Test("The system provider is explicit and never changes the requested language")
  func optIn() async {
    let defaultServices = TextEditingServices()
    #expect(defaultServices.operations.isEmpty)
    let services = TextEditingServices.system(locale: "und-XX")
    #expect(services.locale == "und-XX")
    #if os(macOS)
      #expect(services.operations == [.spelling, .correction, .completion, .lookup])
    #else
      #expect(services.operations.isEmpty)
    #endif
    let response = await services.answer(
      .init(operation: .spelling, locale: services.locale, text: "word", range: 0..<4, revision: 1))
    #expect(response == .unavailable)
  }

  @Test("A locale dictionary accepts Unicode word lists with mixed line endings")
  func localWords() async {
    let services = TextEditingServices(
      locale: "sv-SE", dictionary: .init(wordList: " Ångström\r\näpple  \n\nöl\r\t ord \n"))
    func check(_ word: String) async -> TextEditingServiceResponse {
      await services.answer(
        .init(
          operation: .spelling, locale: services.locale, text: word, range: 0..<word.count,
          revision: 1))
    }
    for word in ["ångström", "ÄPPLE", "Öl", "ord"] {
      let result = await check(word)
      #expect(result == .spelledCorrectly(true))
    }
    let result = await check("apple")
    #expect(result == .spelledCorrectly(false))
  }
}
