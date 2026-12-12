import SwiftTUIViews

// This file is also typechecked separately using only the public Views module.
struct ConsumerPromptStyle: PromptStyle, Equatable {
  var inset: Int = 2
  var invalid = false
  func resolveStyle(for configuration: PromptStyleConfiguration)
    -> ResolvedPromptSurfaceStyle
  {
    var resolvedStyle = configuration.defaultResolvedStyle
    resolvedStyle.contentInsets = .init(horizontal: inset, vertical: 1)
    resolvedStyle.backgroundStyle = AnyShapeStyle(.blue)
    resolvedStyle.borderStyle = AnyShapeStyle(.yellow)
    if invalid { resolvedStyle.scrollMaximumHeight = -1 }
    return resolvedStyle
  }
}

struct ConsumerFullScreenCoverStyle: FullScreenCoverStyle, Equatable {
  var inset: Int = 2
  func resolveStyle(for configuration: FullScreenCoverStyleConfiguration)
    -> ResolvedFullScreenSurfaceStyle
  {
    var resolvedStyle = configuration.defaultResolvedStyle
    resolvedStyle.contentInsets = .init(horizontal: inset, vertical: inset)
    resolvedStyle.backgroundStyle = AnyShapeStyle(.blue)
    return resolvedStyle
  }
}

struct ConsumerPopoverStyle: PopoverStyle, Equatable {
  var inset: Int = 2
  var invalid = false
  func resolveStyle(for configuration: PopoverStyleConfiguration)
    -> ResolvedAnchoredSurfaceStyle
  {
    var resolvedStyle = configuration.defaultResolvedStyle
    resolvedStyle.contentInsets = .init(horizontal: inset, vertical: 1)
    resolvedStyle.backgroundStyle = AnyShapeStyle(.blue)
    resolvedStyle.borderStyle = AnyShapeStyle(.yellow)
    if invalid { resolvedStyle.maximumHeight = 0 }
    return resolvedStyle
  }
}

struct ConsumerPortalSheetStyle: SheetStyle, Equatable {
  var dropdown = false
  var invalid = false
  func resolveStyle(for configuration: SheetStyleConfiguration)
    -> ResolvedSheetSurfaceStyle
  {
    var resolvedStyle = configuration.defaultResolvedStyle
    resolvedStyle.container = dropdown ? .dropdown : .standard
    resolvedStyle.contentInsets = .init(horizontal: 2, vertical: 1)
    resolvedStyle.backgroundStyle = AnyShapeStyle(.blue)
    resolvedStyle.borderStyle = AnyShapeStyle(.yellow)
    if invalid { resolvedStyle.backdropOpacity = .nan }
    return resolvedStyle
  }
}
