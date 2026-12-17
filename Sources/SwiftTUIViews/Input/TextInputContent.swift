import SwiftTUICore

/// The protected text leaf carries the source projection through placement.
/// Neither selection nor a synthetic cursor becomes part of the measured text.
package struct TextInputContent: View, Sendable {
  let presentation: TextInputLayoutContent
  let ownerIdentity: Identity
  let accessibilityText: TextInputAccessibilityText?

  nonisolated package init(
    presentation: TextInputLayoutContent, ownerIdentity: Identity
  ) {
    self.init(
      presentation: presentation, ownerIdentity: ownerIdentity,
      accessibilityText: .init(
        text: presentation.text, anchor: presentation.selection.anchor.rawValue,
        head: presentation.selection.head.rawValue))
  }

  nonisolated package init(
    presentation: TextInputLayoutContent, ownerIdentity: Identity,
    accessibilityText: TextInputAccessibilityText?
  ) {
    self.presentation = presentation
    self.ownerIdentity = ownerIdentity
    self.accessibilityText = accessibilityText
  }

  package var body: some View {
    Text(verbatim: presentation.text)
      .layoutMetadata(
        LayoutMetadata().holdingTextInputContent(of: ownerIdentity)
          .presentingTextInput(presentation)
      )
      .semanticMetadata(
        .init(
          textInputAccessibilityCursorAnchor: .init(
            ownerIdentity: ownerIdentity, anchor: .zero, text: accessibilityText)))
  }
}
