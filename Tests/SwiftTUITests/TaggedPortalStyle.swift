import SwiftTUIViews

struct TaggedPortalStyle: PromptStyle, FullScreenCoverStyle, PopoverStyle, Equatable {
  let tag: String
  func resolveStyle(for configuration: PromptStyleConfiguration)
    -> ResolvedPromptSurfaceStyle
  {
    configuration.defaultResolvedStyle
  }
  func resolveStyle(for configuration: FullScreenCoverStyleConfiguration)
    -> ResolvedFullScreenSurfaceStyle
  {
    configuration.defaultResolvedStyle
  }
  func resolveStyle(for configuration: PopoverStyleConfiguration)
    -> ResolvedAnchoredSurfaceStyle
  {
    configuration.defaultResolvedStyle
  }
  var snapshotLabel: String { tag }
}
