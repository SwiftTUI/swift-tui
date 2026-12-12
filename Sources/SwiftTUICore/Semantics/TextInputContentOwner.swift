/// Marks the node whose placed width is the width that a multiline text input
/// wraps its text at. Semantic extraction records that width under the
/// identity of the text input; see ``SemanticSnapshot/textInputContentWidths``.
private enum TextInputContentOwnerKey {}

extension LayoutMetadata {
  package var textInputContentOwner: Identity? {
    layoutValue(for: ObjectIdentifier(TextInputContentOwnerKey.self), as: Identity.self)
  }

  package func holdingTextInputContent(of identity: Identity) -> Self {
    settingLayoutValue(
      identity, for: ObjectIdentifier(TextInputContentOwnerKey.self),
      debugName: "text-input-content-owner", debugValue: identity.path)
  }
}
