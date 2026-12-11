import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Resolved toast styles pass through the shared misuse channel: an invalid
/// value reports one `style.invalidResolution` issue and the info
/// style renders for that resolve, while a valid custom value is
/// honored as resolved.
@MainActor
@Suite(.serialized)
struct ToastStyleValidationTests {
  /// Width bounds out of order: the surface must fall back rather than hand
  /// layout an inverted frame.
  private struct InvertedWidthToastStyle: ToastStyle {
    var snapshotLabel: String { "InvertedWidthToastStyle" }

    func resolveStyle(
      for _: ToastStyleConfiguration
    ) -> ResolvedToastStyle {
      ResolvedToastStyle(icon: "!", minWidth: 40, maxWidth: 10)
    }
  }

  private struct StarToastStyle: ToastStyle {
    var snapshotLabel: String { "StarToastStyle" }

    func resolveStyle(
      for _: ToastStyleConfiguration
    ) -> ResolvedToastStyle {
      ResolvedToastStyle(icon: "★", minWidth: 24, maxWidth: 48)
    }
  }

  private struct ToastRoot: View {
    let style: AnyToastStyle

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        Text("base")
      }
      .toast("hello", isPresented: .constant(true), style: style, duration: nil)
    }
  }

  private func render(_ style: AnyToastStyle, identity: String) -> RenderSnapshot {
    DefaultRenderer().render(
      ToastRoot(style: style),
      context: .init(identity: testIdentity(identity)),
      proposal: .init(width: 60, height: 20)
    )
  }

  private func surface(of artifacts: RenderSnapshot) -> String {
    artifacts.rasterSurface.lines.joined(separator: "\n")
  }

  private func styleIssues(in artifacts: RenderSnapshot) -> [RuntimeIssue] {
    artifacts.diagnostics.runtime.issues.filter { $0.typedCode == .Style.invalidResolution }
  }

  @Test("inverted width bounds render the info style and report one issue")
  func invertedWidthsFallBackAndReport() throws {
    let artifacts = render(
      AnyToastStyle(InvertedWidthToastStyle()),
      identity: "ToastInvertedWidths"
    )
    let rendered = surface(of: artifacts)
    #expect(rendered.contains("hello"))
    #expect(rendered.contains("ℹ"))
    #expect(!rendered.contains("!"))
    let issues = styleIssues(in: artifacts)
    let issue = try #require(issues.first)
    #expect(issues.count == 1)
    #expect(issue.message.contains("ToastStyle InvertedWidthToastStyle"))
    #expect(issue.message.contains("widths"))
  }

  @Test("a valid custom style is honored without an issue")
  func validCustomStyleIsHonored() {
    let artifacts = render(AnyToastStyle(StarToastStyle()), identity: "ToastValidCustom")
    let rendered = surface(of: artifacts)
    #expect(rendered.contains("hello"))
    #expect(rendered.contains("★"))
    #expect(!rendered.contains("ℹ"))
    #expect(styleIssues(in: artifacts).isEmpty)
  }

  @Test("validation names each rule the value breaks")
  func validationProblemsCoverEachRule() {
    let terminal = CellSize(width: 80, height: 24)
    #expect(ResolvedToastStyle().validationProblems(fitting: terminal).isEmpty)
    #expect(ResolvedToastStyle(contentPadding: .init(top: -1)).validationProblems.count == 1)
    #expect(ResolvedToastStyle(minWidth: 40, maxWidth: 10).validationProblems.count == 1)
    #expect(ResolvedToastStyle(maxWidth: 0).validationProblems.count == 1)
    #expect(ResolvedToastStyle(minHeight: 4, idealHeight: 3).validationProblems.count == 1)
    #expect(ResolvedToastStyle(idealHeight: 6, maxHeight: 5).validationProblems.count == 1)
    #expect(ResolvedToastStyle(icon: "").validationProblems.count == 1)
    #expect(ResolvedToastStyle(icon: "a\nb").validationProblems.count == 1)
    #expect(ResolvedToastStyle(icon: "★").validationProblems.isEmpty)
    // Padding larger than the terminal is only misuse once a terminal is
    // known; the terminal-independent rules pass it.
    let wide = ResolvedToastStyle(contentPadding: .init(horizontal: 40))
    #expect(wide.validationProblems.isEmpty)
    #expect(wide.validationProblems(fitting: terminal).count == 1)
    let tall = ResolvedToastStyle(contentPadding: .init(vertical: 12))
    #expect(tall.validationProblems(fitting: terminal).count == 1)
    #expect(tall.validationProblems(fitting: .init(width: 0, height: 0)).isEmpty)
  }
}
