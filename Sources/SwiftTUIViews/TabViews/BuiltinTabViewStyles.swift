@_spi(Testing) import SwiftTUICore

extension AutomaticTabViewStyle: TabViewStyle {
  /// The label reported in snapshots and diagnostics,
  /// `"AnyTabViewStyle.automatic"`.
  public var snapshotLabel: String {
    "AnyTabViewStyle.automatic"
  }

  /// Resolves a two-row strip with every option visible and no overflow menu.
  ///
  /// - Parameter configuration: The tab state; only its option count is read.
  /// - Returns: A resolved style with `stripHeight` 2 and every option index
  ///   visible.
  @MainActor
  public func resolveStyle(
    for configuration: TabViewStyleConfiguration
  ) -> ResolvedTabViewStyle {
    .init(
      stripHeight: 2,
      visibleOptionIndices: Array(configuration.options.indices),
      overflowMenu: nil
    )
  }

  /// Renders the underline strip above the active tab's content.
  ///
  /// - Parameter configuration: The items, resolved style, and content slot for
  ///   this resolve.
  /// - Returns: A vertical stack of the tab labels with their rules, then
  ///   ``TabViewStyleBodyConfiguration/content``.
  @MainActor
  public func makeBody(
    configuration: TabViewStyleBodyConfiguration
  ) -> some View {
    UnderlineTabStyleBody(configuration: configuration)
  }
}

extension UnderlineTabViewStyle: TabViewStyle {
  /// The label reported in snapshots and diagnostics,
  /// `"AnyTabViewStyle.underline"`.
  public var snapshotLabel: String {
    "AnyTabViewStyle.underline"
  }

  /// Resolves a two-row strip with every option visible and no overflow menu.
  ///
  /// - Parameter configuration: The tab state; only its option count is read.
  /// - Returns: A resolved style with `stripHeight` 2 and every option index
  ///   visible.
  @MainActor
  public func resolveStyle(
    for configuration: TabViewStyleConfiguration
  ) -> ResolvedTabViewStyle {
    .init(
      stripHeight: 2,
      visibleOptionIndices: Array(configuration.options.indices),
      overflowMenu: nil
    )
  }

  /// Renders the underline strip above the active tab's content.
  ///
  /// Each visible item is wrapped in its pointer route, drawn as its label on
  /// one row and a block rule on the next, and the focused item is drawn on an
  /// accent surface.
  ///
  /// - Parameter configuration: The items, resolved style, and content slot for
  ///   this resolve.
  /// - Returns: A vertical stack of the tab labels with their rules, then
  ///   ``TabViewStyleBodyConfiguration/content``.
  @MainActor
  public func makeBody(
    configuration: TabViewStyleBodyConfiguration
  ) -> some View {
    UnderlineTabStyleBody(configuration: configuration)
  }
}

extension LiteralTabsTabViewStyle: TabViewStyle {
  /// The label reported in snapshots and diagnostics,
  /// `"AnyTabViewStyle.literalTabs"`.
  public var snapshotLabel: String {
    "AnyTabViewStyle.literalTabs"
  }

  /// Resolves a three-row strip, moving the tabs that do not fit into an
  /// overflow menu.
  ///
  /// Every option stays visible while there is one option, or while the tab
  /// widths fit ``TabViewStyleConfiguration/availableWidth``. Otherwise it keeps
  /// the leading tabs that fit alongside the trigger and puts the rest behind an
  /// overflow menu, whose trigger label, padding, background, border tone, and
  /// radius it fills in from the focus state.
  ///
  /// - Parameter configuration: The tab state, including the available width,
  ///   the selection, the focused option, and whether the menu is expanded.
  /// - Returns: A resolved style with `stripHeight` 3 and, when the tabs do not
  ///   fit, an overflow menu.
  @MainActor
  public func resolveStyle(
    for configuration: TabViewStyleConfiguration
  ) -> ResolvedTabViewStyle {
    let stripHeight = 3
    guard configuration.options.count > 1 else {
      return .init(
        stripHeight: stripHeight,
        visibleOptionIndices: Array(configuration.options.indices),
        overflowMenu: nil
      )
    }

    let tabWidths = configuration.options.map { literalTabWidth(label: $0.label.displayText) }
    let totalWidth = tabWidths.reduce(0, +)
    guard totalWidth > configuration.availableWidth else {
      return .init(
        stripHeight: stripHeight,
        visibleOptionIndices: Array(configuration.options.indices),
        overflowMenu: nil
      )
    }

    let overflowTriggerWidth = literalTabWidth(label: literalTabOverflowCollapsedGlyph)
    var visibleIndices: [Int] = []
    var usedWidth = 0

    for index in configuration.options.indices {
      let remainingCount = configuration.options.count - (index + 1)
      let widthWithCurrentTab = usedWidth + tabWidths[index]
      let requiredWidth =
        widthWithCurrentTab + (remainingCount > 0 ? overflowTriggerWidth : 0)
      if requiredWidth <= configuration.availableWidth {
        visibleIndices.append(index)
        usedWidth = widthWithCurrentTab
      } else {
        break
      }
    }

    let overflowIndices = Array(configuration.options.indices.dropFirst(visibleIndices.count))
    guard !overflowIndices.isEmpty else {
      return .init(
        stripHeight: stripHeight,
        visibleOptionIndices: Array(configuration.options.indices),
        overflowMenu: nil
      )
    }

    let selectedOverflowIndex: Int? =
      if let selectedIndex = configuration.selectedIndex,
        overflowIndices.contains(selectedIndex)
      {
        selectedIndex
      } else {
        nil
      }
    let focusedOverflowIndex: Int? =
      if let focusedIndex = configuration.focusedIndex,
        overflowIndices.contains(focusedIndex)
      {
        focusedIndex
      } else {
        nil
      }

    let overflowMenu = ResolvedTabViewOverflowMenu(
      triggerLeadingWidth: usedWidth,
      overflowIndices: overflowIndices,
      isExpanded: configuration.isOverflowMenuExpanded,
      selectedOverflowIndex: selectedOverflowIndex,
      focusedOverflowIndex: focusedOverflowIndex,
      triggerLabel: literalTabOverflowTriggerLabel(
        isExpanded: configuration.isOverflowMenuExpanded,
        isSelected: selectedOverflowIndex != nil
      ),
      contentPadding: .init(horizontal: 1, vertical: 1),
      backgroundStyle: AnyShapeStyle(.background),
      borderStyle: AnyShapeStyle(
        configuration.isFocused && configuration.showsFocusEffect
          ? .terminalBorder(.accent)
          : .terminalBorder(.neutral)
      ),
      borderInset: 1,
      cornerRadius: 1
    )

    return .init(
      stripHeight: stripHeight,
      visibleOptionIndices: visibleIndices,
      overflowMenu: overflowMenu
    )
  }

  /// Renders the literal-tab strip, its overflow trigger, and, while the menu
  /// is expanded, the overflow menu over the content.
  ///
  /// - Parameter configuration: The items, resolved style, overflow trigger, and
  ///   content slot for this resolve.
  /// - Returns: The strip above ``TabViewStyleBodyConfiguration/content``, with
  ///   an expanded overflow menu overlaid beneath the trigger when there is one.
  @MainActor
  public func makeBody(
    configuration: TabViewStyleBodyConfiguration
  ) -> some View {
    LiteralTabsTabStyleBody(configuration: configuration)
  }
}

extension PowerlineTabViewStyle: TabViewStyle {
  /// The label reported in snapshots and diagnostics,
  /// `"AnyTabViewStyle.powerline"`.
  public var snapshotLabel: String {
    "AnyTabViewStyle.powerline"
  }

  /// Resolves a one-row strip with every option visible and no overflow menu.
  ///
  /// - Parameter configuration: The tab state; only its option count is read.
  /// - Returns: A resolved style with `stripHeight` 1 and every option index
  ///   visible.
  @MainActor
  public func resolveStyle(
    for configuration: TabViewStyleConfiguration
  ) -> ResolvedTabViewStyle {
    .init(
      stripHeight: 1,
      visibleOptionIndices: Array(configuration.options.indices),
      overflowMenu: nil
    )
  }

  /// Renders the powerline strip above the active tab's content.
  ///
  /// Each visible item is wrapped in its pointer route and drawn as its label
  /// followed by a separator, which is `◤` on the selected tab, `◢` on the tab
  /// before it, and a dimmed `╱` elsewhere.
  ///
  /// - Parameter configuration: The items, resolved style, and content slot for
  ///   this resolve.
  /// - Returns: The one-row segment strip, then
  ///   ``TabViewStyleBodyConfiguration/content``.
  @MainActor
  public func makeBody(
    configuration: TabViewStyleBodyConfiguration
  ) -> some View {
    PowerlineTabStyleBody(configuration: configuration)
  }
}

private struct UnderlineTabStyleBody: View {
  let configuration: TabViewStyleBodyConfiguration

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 0) {
        ForEach(Array(configuration.visibleItems.indices), id: \.self) { index in
          let item = configuration.visibleItems[index]
          item.route {
            UnderlineTabStyleItemView(item: item)
          }
        }
        Spacer(minLength: 0)
      }
      .frame(height: configuration.resolvedStyle.stripHeight, alignment: .leading)

      configuration.content
    }
  }
}

private struct PowerlineTabStyleBody: View {
  let configuration: TabViewStyleBodyConfiguration

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 0) {
        ForEach(Array(configuration.visibleItems.indices), id: \.self) { index in
          let item = configuration.visibleItems[index]
          item.route {
            PowerlineTabStyleItemView(
              item: item,
              showsTrailingSeparator: item.index < configuration.items.count - 1,
              trailingSeparatorStyle: powerlineSeparatorStyle(
                index: item.index,
                activeIndex: configuration.selectedIndex ?? 0
              ),
              styleEnvironment: configuration.styleEnvironment
            )
          }
        }
        Spacer(minLength: 0)
      }
      .frame(height: configuration.resolvedStyle.stripHeight, alignment: .leading)

      configuration.content
    }
  }
}

private struct LiteralTabsTabStyleBody: View {
  let configuration: TabViewStyleBodyConfiguration

  var body: some View {
    ZStack(alignment: .topLeading) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 0) {
          ForEach(Array(configuration.visibleItems.indices), id: \.self) { index in
            let item = configuration.visibleItems[index]
            item.route {
              LiteralTabsTabStyleItemView(item: item)
            }
          }

          if let trigger = configuration.overflowTrigger {
            trigger.route {
              LiteralTabsOverflowTriggerView(trigger: trigger)
            }
          }

          Spacer(minLength: 0)
        }
        .frame(height: configuration.resolvedStyle.stripHeight, alignment: .leading)
        .background {
          LiteralTabsStripBackgroundView(resolvedStyle: configuration.resolvedStyle)
        }

        configuration.content
      }

      if configuration.overflowTrigger?.isExpanded == true {
        HStack(alignment: .top, spacing: 0) {
          Spacer(minLength: 0)
            .frame(width: literalTabsOverflowMenuLeadingWidth(configuration: configuration))
          LiteralTabsOverflowMenuView(configuration: configuration)
          Spacer(minLength: 0)
        }
        .padding(
          .init(
            top: configuration.resolvedStyle.stripHeight,
            leading: 0,
            bottom: 0,
            trailing: 0
          )
        )
      }
    }
  }
}

/// `Equatable` memo boundary: stores only the item configuration, so an
/// unchanged item under a `TabView` focus/press move (a value-verified slot)
/// or an invalidated ancestor is value-verified-reused instead of recomputed.
private struct UnderlineTabStyleItemView: View, Equatable {
  let item: TabViewStyleItemConfiguration

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      underlineTabItem(
        label: item.label.displayText,
        isSelected: item.isSelected,
        tone: .accent
      )
      underlineRuleSegment(
        label: item.label.displayText,
        isSelected: item.isSelected,
        isFocused: item.isFocused,
        tone: .accent
      )
    }
    .background {
      if item.isFocused {
        Rectangle()
          .fill(AnyShapeStyle(.terminalSurface(.accent)))
      }
    }
  }
}

/// `Equatable` memo boundary (see ``UnderlineTabStyleItemView``): the body
/// inputs derived from the whole-strip configuration (trailing separator
/// presence/style, style environment) are precomputed by the strip body and
/// stored as plain values so equality covers them.
private struct PowerlineTabStyleItemView: View, Equatable {
  let item: TabViewStyleItemConfiguration
  let showsTrailingSeparator: Bool
  let trailingSeparatorStyle: PowerlineSeparatorStyle
  let styleEnvironment: StyleEnvironmentSnapshot

  var body: some View {
    powerlineTabItem(
      label: item.label.displayText,
      isSelected: item.isSelected,
      showsTrailingSeparator: showsTrailingSeparator,
      trailingSeparatorStyle: trailingSeparatorStyle,
      tone: .accent,
      styleEnvironment: styleEnvironment
    )
    .background {
      if item.isFocused {
        Rectangle()
          .fill(AnyShapeStyle(.terminalSurface(.accent)))
      }
    }
  }
}

/// `Equatable` memo boundary (see ``UnderlineTabStyleItemView``).
private struct LiteralTabsTabStyleItemView: View, Equatable {
  let item: TabViewStyleItemConfiguration

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      literalTabItem(label: item.label.displayText)
      literalTabRuleSegment(
        label: item.label.displayText,
        isSelected: item.isSelected,
        tone: .accent
      )
      literalTabBottomChrome(
        label: item.label.displayText,
        isSelected: item.isSelected,
        tone: .accent
      )
    }
    .background {
      if item.isFocused {
        Rectangle()
          .fill(AnyShapeStyle(.terminalSurface(.accent)))
      }
    }
    .fixedSize(horizontal: true, vertical: true)
  }
}

/// `Equatable` memo boundary (see ``UnderlineTabStyleItemView``).
private struct LiteralTabsOverflowTriggerView: View, Equatable {
  let trigger: TabViewOverflowTriggerConfiguration

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      literalTabItem(label: trigger.label)
      literalTabRuleSegment(
        label: trigger.label,
        isSelected: trigger.isSelected,
        tone: .accent
      )
      literalTabBottomChrome(
        label: trigger.label,
        isSelected: trigger.isSelected,
        tone: .accent
      )
    }
    .background {
      if trigger.isFocused {
        Rectangle()
          .fill(AnyShapeStyle(.terminalSurface(.accent)))
      }
    }
    .fixedSize(horizontal: true, vertical: true)
  }
}

private struct LiteralTabsStripBackgroundView: View {
  let resolvedStyle: ResolvedTabViewStyle

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Spacer(minLength: 0)
        .frame(height: resolvedStyle.stripHeight - 1)
      // Single-line `─` rule that completes the box-drawing tab chrome
      // (╭─╮ │ │ ┴──┴) along the bottom of the strip. Resolved as its own
      // leaf node rather than via `Divider` so we can pin the foreground
      // color to `.foreground` without leaking `DrawMetadata` through a
      // public Divider parameter.
      LiteralTabsStripBaseRule()
        .frame(maxWidth: .infinity, minHeight: 1, maxHeight: 1, alignment: .leading)
    }
  }
}

private struct LiteralTabsStripBaseRule: PrimitiveView, ResolvableView {
  func resolveElements(in context: ResolveContext) -> [ResolvedNode] {
    var drawMetadata = DrawMetadata()
    drawMetadata.foregroundStyle = .semantic(.foreground)
    drawMetadata.leafStackAxis = context.environmentValues.stackAxis
    return [
      resolveLeafNode(
        kindName: .literalTabsStripBaseRule,
        intrinsicSize: .init(width: 1, height: 1),
        drawMetadata: drawMetadata,
        drawPayload: .rule(.single),
        in: context
      )
    ]
  }
}

/// `Equatable` memo boundary (see ``UnderlineTabStyleItemView``): the menu
/// width derived from the whole option list is precomputed by the menu body
/// and stored as a plain value so equality covers it.
private struct LiteralTabsOverflowMenuRowView: View, Equatable {
  let item: TabViewStyleItemConfiguration
  let styleEnvironment: StyleEnvironmentSnapshot
  let rowMinWidth: Int

  var body: some View {
    let rowChrome = styleEnvironment.rowChrome(
      isEnabled: true,
      isFocused: item.isFocused,
      isSelected: item.isSelected
    )

    return makeControlFocusRow(
      showsRail: item.isFocused || item.isSelected,
      railStyle: rowChrome.borderStyle,
      isHighlighted: item.isFocused || item.isSelected,
      backgroundStyle: rowChrome.backgroundStyle,
      reservesRailSpaceWhenHidden: true
    ) {
      Text(item.label.displayText)
        .lineLimit(1)
    }
    .foregroundStyle(rowChrome.foregroundStyle)
    .drawMetadata(.init(opacity: rowChrome.opacity))
    .frame(
      minWidth: .finite(rowMinWidth),
      alignment: .leading
    )
  }
}

private struct LiteralTabsOverflowMenuView: View {
  let configuration: TabViewStyleBodyConfiguration

  var body: some View {
    let rowMinWidth = literalTabOverflowMenuWidth(
      options: configuration.options,
      overflowIndices: configuration.resolvedStyle.overflowMenu?.overflowIndices ?? []
    )
    return VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(configuration.overflowItems.indices), id: \.self) { index in
        let item = configuration.overflowItems[index]
        item.overflowRoute {
          LiteralTabsOverflowMenuRowView(
            item: item,
            styleEnvironment: configuration.styleEnvironment,
            rowMinWidth: rowMinWidth
          )
        }
      }
    }
    .padding(configuration.resolvedStyle.overflowMenu?.resolvedContentPadding ?? .zero)
    .background {
      if let overflow = configuration.resolvedStyle.overflowMenu,
        let backgroundStyle = overflow.backgroundStyle
      {
        Rectangle()
          .fill(backgroundStyle)
      }
    }
    .overlay {
      if let overflow = configuration.resolvedStyle.overflowMenu,
        let borderStyle = overflow.borderStyle
      {
        if let backgroundStyle = overflow.backgroundStyle {
          RoundedRectangle(cornerRadius: overflow.cornerRadius)
            .strokeBorder(borderStyle, background: BorderBackgroundStyle(backgroundStyle))
        } else {
          RoundedRectangle(cornerRadius: overflow.cornerRadius)
            .strokeBorder(borderStyle)
        }
      }
    }
    .fixedSize(horizontal: true, vertical: true)
  }
}

@MainActor
private func underlineTabItem(
  label: String,
  isSelected: Bool,
  tone: TerminalTone
) -> some View {
  let foreground: AnyShapeStyle =
    if isSelected {
      AnyShapeStyle(.terminalAccent(tone))
    } else {
      .semantic(.foreground)
    }

  return Text("\(label) ")
    .lineLimit(1)
    .foregroundStyle(foreground)
    .drawMetadata(.init(opacity: 1.0))
}

@MainActor
private func underlineRuleSegment(
  label: String,
  isSelected: Bool,
  isFocused: Bool,
  tone: TerminalTone
) -> some View {
  let width = tabLabelCellWidth(label)
  let glyph: Character =
    if isSelected && isFocused {
      "▄"
    } else if isSelected || isFocused {
      "▂"
    } else {
      "▁"
    }
  let foreground: AnyShapeStyle =
    if isSelected {
      AnyShapeStyle(.terminalAccent(tone))
    } else if isFocused {
      .semantic(.foreground)
    } else {
      .semantic(.separator)
    }

  return Text("\(String(repeating: glyph, count: width)) ")
    .lineLimit(1)
    .foregroundStyle(foreground)
    .frame(height: 1, alignment: .leading)
}

@MainActor
private func literalTabItem(
  label: String
) -> some View {
  let interiorWidth = tabLabelCellWidth(label) + 2
  let topText = "╭" + String(repeating: "─", count: interiorWidth) + "╮"

  return Text(topText)
    .lineLimit(1)
    .foregroundStyle(AnyShapeStyle(.foreground))
    .drawMetadata(.init(opacity: 1.0))
}

@MainActor
private func literalTabRuleSegment(
  label: String,
  isSelected: Bool,
  tone: TerminalTone
) -> some View {
  let labelForeground: AnyShapeStyle =
    if isSelected {
      AnyShapeStyle(.terminalAccent(tone))
    } else {
      .semantic(.foreground)
    }

  return HStack(alignment: .top, spacing: 0) {
    Text("│ ")
      .lineLimit(1)
      .foregroundStyle(AnyShapeStyle(.foreground))
      .drawMetadata(.init(opacity: 1.0))
    Text(label)
      .lineLimit(1)
      .foregroundStyle(labelForeground)
      .drawMetadata(.init(opacity: 1.0))
    Text(" │")
      .lineLimit(1)
      .foregroundStyle(AnyShapeStyle(.foreground))
      .drawMetadata(.init(opacity: 1.0))
  }
  .frame(height: 1, alignment: .leading)
}

@MainActor
private func literalTabBottomChrome(
  label: String,
  isSelected: Bool,
  tone _: TerminalTone
) -> some View {
  let interiorWidth = tabLabelCellWidth(label) + 2
  let text =
    if isSelected {
      "┘" + String(repeating: " ", count: interiorWidth) + "└"
    } else {
      "┴" + String(repeating: "─", count: interiorWidth) + "┴"
    }

  return Text(text)
    .lineLimit(1)
    .foregroundStyle(AnyShapeStyle(.foreground))
    .drawMetadata(.init(opacity: 1.0))
    .frame(height: 1, alignment: .leading)
}

@MainActor
private func powerlineTabItem(
  label: String,
  isSelected: Bool,
  showsTrailingSeparator: Bool,
  trailingSeparatorStyle: PowerlineSeparatorStyle,
  tone: TerminalTone,
  styleEnvironment: StyleEnvironmentSnapshot
) -> some View {
  let selectedBackgroundColor = powerlineSelectedBackgroundColor(
    tone: tone,
    styleEnvironment: styleEnvironment
  ).accessibilityContrasting(with: styleEnvironment.theme.background, target: 4.5)
  let selectedBackgroundStyle = AnyShapeStyle(selectedBackgroundColor)
  let selectedForegroundStyle = AnyShapeStyle(
    contrastingForegroundColor(on: selectedBackgroundColor)
  )
  let foreground: AnyShapeStyle =
    if isSelected {
      selectedForegroundStyle
    } else {
      .semantic(.foreground)
    }
  let separatorForeground: AnyShapeStyle =
    trailingSeparatorStyle == .plain
    ? .semantic(.separator)
    : selectedBackgroundStyle

  return HStack(alignment: .top, spacing: 0) {
    Text("\(label) ")
      .lineLimit(1)
      .foregroundStyle(foreground)
      .background {
        if isSelected {
          Rectangle().fill(selectedBackgroundStyle)
        }
      }
      .drawMetadata(.init(opacity: 1.0))
    if showsTrailingSeparator {
      Text(trailingSeparatorStyle.glyph)
        .lineLimit(1)
        .foregroundStyle(separatorForeground)
        .drawMetadata(.init(opacity: trailingSeparatorStyle.opacity))
    }
  }
}

private enum PowerlineSeparatorStyle {
  case plain
  case selectedLeading
  case selectedTrailing

  var glyph: String {
    switch self {
    case .plain:
      "╱"
    case .selectedLeading:
      "◢"
    case .selectedTrailing:
      "◤"
    }
  }

  var opacity: Double {
    switch self {
    case .plain:
      0.6
    case .selectedLeading, .selectedTrailing:
      1.0
    }
  }
}

private func powerlineSeparatorStyle(
  index: Int,
  activeIndex: Int
) -> PowerlineSeparatorStyle {
  if index == activeIndex {
    .selectedTrailing
  } else if index + 1 == activeIndex {
    .selectedLeading
  } else {
    .plain
  }
}

private func powerlineSelectedBackgroundColor(
  tone: TerminalTone,
  styleEnvironment: StyleEnvironmentSnapshot
) -> Color {
  switch tone {
  case .accent:
    styleEnvironment.appearance.tintColor
  case .info:
    styleEnvironment.theme.color(for: .info)
  case .success:
    styleEnvironment.theme.color(for: .success)
  case .warning:
    styleEnvironment.theme.color(for: .warning)
  case .danger:
    styleEnvironment.theme.color(for: .danger)
  case .neutral:
    styleEnvironment.theme.color(for: .selection)
  }
}

private func contrastingForegroundColor(
  on backgroundColor: Color
) -> Color {
  let whiteContrast = Color.white.contrastRatio(to: backgroundColor)
  let blackContrast = Color.black.contrastRatio(to: backgroundColor)
  return whiteContrast >= blackContrast ? .white : .black
}

private func tabLabelCellWidth(
  _ label: String
) -> Int {
  layoutText(for: label, width: nil).size.width
}

private let literalTabOverflowCollapsedGlyph = "▾"
private let literalTabOverflowExpandedGlyph = "▴"
private let literalTabOverflowSelectedGlyph = "▼"
private let literalTabOverflowExpandedSelectedGlyph = "▲"

private func literalTabOverflowTriggerLabel(
  isExpanded: Bool,
  isSelected: Bool
) -> String {
  switch (isExpanded, isSelected) {
  case (false, false):
    literalTabOverflowCollapsedGlyph
  case (true, false):
    literalTabOverflowExpandedGlyph
  case (false, true):
    literalTabOverflowSelectedGlyph
  case (true, true):
    literalTabOverflowExpandedSelectedGlyph
  }
}

private func literalTabOverflowMenuWidth(
  options: [TabViewStyleOption],
  overflowIndices: [Int]
) -> Int {
  let maxLabelWidth =
    overflowIndices
    .map { tabLabelCellWidth(options[$0].label.displayText) }
    .max() ?? 0
  return maxLabelWidth + 2
}

private func literalTabsOverflowMenuLeadingWidth(
  configuration: TabViewStyleBodyConfiguration
) -> Int {
  guard let trigger = configuration.overflowTrigger,
    let overflow = configuration.resolvedStyle.overflowMenu
  else {
    return 0
  }

  let menuWidth =
    literalTabOverflowMenuWidth(
      options: configuration.options,
      overflowIndices: overflow.overflowIndices
    ) + overflow.resolvedContentPadding.horizontal
  let triggerTrailingEdge = trigger.leadingWidth + literalTabWidth(label: trigger.label)
  let rightAlignedLeading = triggerTrailingEdge - menuWidth
  let maxLeading = configuration.availableWidth - menuWidth
  return max(0, min(rightAlignedLeading, maxLeading))
}

private func literalTabWidth(
  label: String
) -> Int {
  tabLabelCellWidth(label) + 4
}
