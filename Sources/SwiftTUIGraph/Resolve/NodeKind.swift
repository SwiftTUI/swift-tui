/// Identifies the high-level role of a node in the resolved tree.
package enum NodeKind: Hashable, Sendable {
  case root
  case scene(String)
  case view(ViewKind)
}

/// The framework roles used by layout, drawing, and structural reconciliation.
/// A user layout with the same display name remains a different kind.
package struct ViewKind: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  package let name: String
  private enum Origin: Hashable, Sendable {
    case framework, customLayout
    case shape(ObjectIdentifier)
  }
  private let origin: Origin

  package init(_ name: String, custom: Bool = false) {
    self.name = name
    self.origin = custom ? .customLayout : .framework
  }

  package init(shapeType: Any.Type) {
    self.name = String(describing: shapeType)
    self.origin = .shape(ObjectIdentifier(shapeType))
  }

  package var description: String { name }
  package var debugDescription: String { String(reflecting: name) }

  package static let accessibilityRepresentation = Self("AccessibilityRepresentation")
  package static let anyView = Self("AnyView")
  package static let anyViewPayload = Self("AnyViewPayload")
  package static let authoredAccessibilitySlot = Self("AuthoredAccessibilitySlot")
  package static let background = Self("Background")
  package static let border = Self("Border")
  package static let builtinLayoutDelegation = Self("BuiltinLayoutDelegation")
  package static let button = Self("Button")
  package static let canvas = Self("Canvas")
  package static let capturedSubviewSequence = Self("CapturedSubviewSequence")
  package static let cell = Self("Cell")
  package static let containerSafeArea = Self("ContainerSafeArea")
  package static let controlGroup = Self("ControlGroup")
  package static let disclosureContent = Self("DisclosureContent")
  package static let disclosureGroup = Self("DisclosureGroup")
  package static let divider = Self("Divider")
  package static let emptyToolbarStrip = Self("EmptyToolbarStrip")
  package static let emptyView = Self("EmptyView")
  package static let equatableView = Self("EquatableView")
  package static let explicitIdentityHost = Self("ExplicitIdentityHost")
  package static let flexibleFrame = Self("FlexibleFrame")
  package static let foreignSurface = Self("ForeignSurface")
  package static let frame = Self("Frame")
  package static let geometryReader = Self("GeometryReader")
  package static let group = Self("Group")
  package static let groupBox = Self("GroupBox")
  package static let hStack = Self("HStack")
  package static let hostedTableCell = Self("HostedTableCell")
  package static let ignoreSafeArea = Self("IgnoreSafeArea")
  package static let image = Self("Image")
  package static let label = Self("Label")
  package static let labeledContent = Self("LabeledContent")
  package static let layout = Self("Layout")
  package static let lazyHStack = Self("LazyHStack")
  package static let lazyVStack = Self("LazyVStack")
  package static let link = Self("Link")
  package static let list = Self("List")
  package static let listContent = Self("ListContent")
  package static let listSectionBreak = Self("ListSectionBreak")
  package static let literalTabsStripBaseRule = Self("LiteralTabsStripBaseRule")
  package static let menu = Self("Menu")
  package static let menuState = Self("MenuState")
  package static let navigationDestination = Self("NavigationDestination")
  package static let navigationStack = Self("NavigationStack")
  package static let offset = Self("Offset")
  package static let outlineRow = Self("OutlineRow")
  package static let overlay = Self("Overlay")
  package static let overlayStack = Self("OverlayStack")
  package static let overlayStackOverlays = Self("OverlayStackOverlays")
  package static let padding = Self("Padding")
  package static let paletteStyleHost = Self("PaletteStyleHost")
  package static let panel = Self("Panel")
  package static let picker = Self("Picker")
  package static let placeholderContent = Self("PlaceholderContent")
  package static let placeholderRestore = Self("PlaceholderRestore")
  package static let pointerRoute = Self("PointerRoute")
  package static let position = Self("Position")
  package static let presentation = Self("Presentation")
  package static let presentationContent = Self("PresentationContent")
  package static let presentationMessage = Self("PresentationMessage")
  package static let presentationPortalRoot = Self("PresentationPortalRoot")
  package static let progressView = Self("ProgressView")
  package static let rowSource = Self("RowSource")
  package static let safeAreaInset = Self("SafeAreaInset")
  package static let safeAreaPadding = Self("SafeAreaPadding")
  package static let scopedTransaction = Self("ScopedTransaction")
  package static let scrollView = Self("ScrollView")
  package static let section = Self("Section")
  package static let secureField = Self("SecureField")
  package static let slider = Self("Slider")
  package static let spacer = Self("Spacer")
  package static let stepper = Self("Stepper")
  package static let tab = Self("Tab")
  package static let tabContentEntityHost = Self("TabContentEntityHost")
  package static let tabView = Self("TabView")
  package static let table = Self("Table")
  package static let tableContent = Self("TableContent")
  package static let tableRow = Self("TableRow")
  package static let text = Self("Text")
  package static let textEditor = Self("TextEditor")
  package static let textEditorContentWidthProbe = Self("TextEditorContentWidthProbe")
  package static let textField = Self("TextField")
  package static let textFigure = Self("TextFigure")
  package static let toastContent = Self("ToastContent")
  package static let toggle = Self("Toggle")
  package static let toolbarContent = Self("ToolbarContent")
  package static let toolbarInset = Self("ToolbarInset")
  package static let toolbarScope = Self("ToolbarScope")
  /// The boundary a `Transition` body's `content` placement resolves to: one
  /// pass-through node whose single child is the content.
  package static let transitionContent = Self("TransitionContent")
  /// The leaf that stands in for the content when a `Transition` body is
  /// evaluated in a phase that is not on screen. It never reaches a
  /// committed tree.
  package static let transitionContentStandIn = Self("TransitionContentStandIn")
  package static let transitionOffset = Self("TransitionOffset")
  package static let unknown = Self("Unknown")
  package static let vStack = Self("VStack")
  package static let viewThatFits = Self("ViewThatFits")
  package static let zStack = Self("ZStack")
  package static let presentationTrigger = Self("__presentationTrigger")
}
