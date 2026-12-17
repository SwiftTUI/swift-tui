/// Marks the protected input leaf. Its screen-space placement and the
/// viewport of the enclosing scroll view are committed under this identity.
private enum TextInputContentOwnerKey {}
private enum TextInputLayoutContentKey {}

extension LayoutMetadata {
  package var textInputPresentation: TextInputLayoutContent? {
    layoutValue(
      for: ObjectIdentifier(TextInputLayoutContentKey.self), as: TextInputLayoutContent.self)
  }

  package func presentingTextInput(_ presentation: TextInputLayoutContent) -> Self {
    settingLayoutValue(
      presentation, for: ObjectIdentifier(TextInputLayoutContentKey.self),
      debugName: "text-input-presentation", debugValue: presentation.isField ? "field" : "editor")
  }

  package var textInputContentOwner: Identity? {
    layoutValue(for: ObjectIdentifier(TextInputContentOwnerKey.self), as: Identity.self)
  }

  package func holdingTextInputContent(of identity: Identity) -> Self {
    settingLayoutValue(
      identity, for: ObjectIdentifier(TextInputContentOwnerKey.self),
      debugName: "text-input-content-owner", debugValue: identity.path)
  }
}
