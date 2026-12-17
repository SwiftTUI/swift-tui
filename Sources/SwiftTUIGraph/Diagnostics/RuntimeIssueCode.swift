extension RuntimeIssue {
  /// An extensible host-facing diagnostic identifier.
  public struct Code: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral,
    CustomStringConvertible
  {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.init(rawValue: value) }
    public var description: String { rawValue }

    // Preserve the two spellings already published to hosts on the string seam.
    init(wireValue: String) {
      switch wireValue {
      case "companion-client-outdated": self = .Companion.clientOutdated
      case "windows.stack-floor-lean-profile": self = .Windows.stackFloorLeanProfile
      default: self.init(rawValue: wireValue)
      }
    }

    var wireValue: String {
      switch self {
      case .Companion.clientOutdated: "companion-client-outdated"
      case .Windows.stackFloorLeanProfile: "windows.stack-floor-lean-profile"
      default: rawValue
      }
    }

    public enum Argument {
      /// The application passed a value that SwiftTUI cannot use, so SwiftTUI
      /// uses another one. The reason names the argument, and the message says
      /// what SwiftTUI uses.
      public static let invalidValue = Code(rawValue: "argument.invalidValue")
    }

    public enum Binding {
      /// A binding to the value of an optional was read after the optional became
      /// `nil`. The read answers the value that the binding was made with.
      public static let readAfterNil = Code(rawValue: "binding.readAfterNil")
    }

    /// The default clipboard actions. The reason says why they could not act.
    public enum Clipboard {
      /// The text did not reach the clipboard, and the action answered `false`.
      public static let writeFailed = Code(rawValue: "clipboard.writeFailed")
      /// The clipboard could not be read, so a paste inserted nothing.
      public static let readFailed = Code(rawValue: "clipboard.readFailed")
    }

    public enum Collection {
      public static let ambiguousSelectionTag = Code(rawValue: "collection.ambiguousSelectionTag")
      public static let incompatibleSelectionTag = Code(
        rawValue: "collection.incompatibleSelectionTag")
      public static let missingSelectionTag = Code(rawValue: "collection.missingSelectionTag")
      public static let varyingRowCount = Code(rawValue: "collection.varyingRowCount")
    }

    public enum Companion {
      public static let clientOutdated = Code(rawValue: "companion.clientOutdated")
      /// The browser did not take a frame of a scene that a terminal shows
      /// too. The terminal got the frame.
      public static let presentFailed = Code(rawValue: "companion.presentFailed")
    }

    public enum Configuration {
      /// A `SWIFTTUI_*` variable holds a value that has no meaning, so the
      /// setting keeps its default. The reason names the variable.
      public static let unrecognizedValue = Code(rawValue: "configuration.unrecognizedValue")
    }

    public enum ForEach {
      /// The iterator of the collection gave another number of elements than its
      /// indices. `ForEach` shows the elements that have both.
      public static let inconsistentCollection = Code(
        rawValue: "forEach.inconsistentCollection")

      public static let staleElementBindingWrite = Code(
        rawValue: "forEach.staleElementBindingWrite")

      /// A row binding was read after its element left the collection. The read
      /// answers the element that the row was made with.
      public static let staleElementBindingRead = Code(
        rawValue: "forEach.staleElementBindingRead")
    }

    public enum Host {
      public static let geometryStalePointer = Code(rawValue: "host.geometry.stalePointer")
    }

    /// The replacement of the application's code during `swifttui-dev`.
    public enum HotReload {
      /// A view lost state in a reload, so that state starts again with its
      /// initial value. The detail names each slot and says why.
      public static let stateNotRestored = Code(rawValue: "hotReload.stateNotRestored")
    }

    public enum Identity {
      public static let duplicateEntity = Code(rawValue: "identity.duplicateEntity")
    }

    public enum Image {
      public static let unresolvedSource = Code(rawValue: "image.unresolvedSource")
    }

    public enum Input {
      /// An explicit submit shortcut lacks an enclosing submit handler.
      public static let missingSubmitAction = Code(rawValue: "input.missingSubmitAction")
      /// A read of the scene's input failed, so the input ended as if it had
      /// reached its end. The detail holds the `errno`.
      public static let readFailed = Code(rawValue: "input.readFailed")
      /// The host sent a record that SwiftTUI cannot read, so the parser
      /// dropped it. The reason names the record and what is wrong with it.
      public static let unreadableHostRecord = Code(rawValue: "input.unreadableHostRecord")
      /// The terminal sent bytes that have no meaning, so the parser dropped
      /// them. The reason says what is wrong with them.
      public static let unreadableTerminalInput = Code(rawValue: "input.unreadableTerminalInput")
    }

    public enum KeyCommand {
      public static let modifierlessIgnored = Code(rawValue: "keyCommand.modifierlessIgnored")
      public static let requiresEnhancedKeyboard = Code(
        rawValue: "keyCommand.requiresEnhancedKeyboard")
    }

    public enum LatePreference {
      public static let reconciliationLimitExceeded = Code(
        rawValue: "latePreference.reconciliationLimitExceeded")
    }

    public enum Layout {
      public static let customLayoutDepthLimitExceeded = Code(
        rawValue: "layout.customLayoutDepthLimitExceeded")
      public static let insetBorderOccludesContent = Code(
        rawValue: "layout.insetBorderOccludesContent")
      public static let persistedCacheDivergence = Code(rawValue: "layout.persistedCacheDivergence")
      public static let placementChildMismatch = Code(rawValue: "layout.placementChildMismatch")
    }

    public enum Lifecycle {
      public static let appearHandlerSkipped = Code(rawValue: "lifecycle.appearHandlerSkipped")
      public static let changeHandlerSkipped = Code(rawValue: "lifecycle.changeHandlerSkipped")
      public static let disappearHandlerSkipped = Code(
        rawValue: "lifecycle.disappearHandlerSkipped")
      public static let taskStartSkipped = Code(rawValue: "lifecycle.taskStartSkipped")
      public static let userExitUnsupported = Code(rawValue: "lifecycle.userExitUnsupported")
    }

    /// The default open-link action.
    public enum Link {
      /// The link was not opened, and the action answered `false`. The reason
      /// says why, and the detail has the scheme of the link.
      public static let notOpened = Code(rawValue: "link.notOpened")
    }

    public enum Navigation {
      public static let depthLimitExceeded = Code(rawValue: "navigation.depthLimitExceeded")
      public static let missingValueDestination = Code(
        rawValue: "navigation.missingValueDestination")
      public static let multipleActiveDestinations = Code(
        rawValue: "navigation.multipleActiveDestinations")
    }

    public enum Panel {
      /// `panel()` was called outside the body of a view, so the panel has no
      /// identity of its own.
      public static let missingAuthoringScope = Code(rawValue: "panel.missingAuthoringScope")
    }

    public enum Picker {
      public static let unrepresentableOptionContent = Code(
        rawValue: "picker.unrepresentableOptionContent")
    }

    public enum Presentation {
      public static let mutationDuringViewUpdate = Code(
        rawValue: "presentation.mutationDuringViewUpdate")
    }

    public enum Profile {
      /// Profiling was asked for a record that it does not write. The reason
      /// says what is missing.
      public static let notRecorded = Code(rawValue: "profile.notRecorded")
    }

    public enum State {
      /// A view wrote state during body evaluation. The write stores its value without requesting another frame.
      public static let mutationDuringViewUpdate = Code(rawValue: "state.mutationDuringViewUpdate")
      public static let duplicateSlotClaim = Code(rawValue: "state.duplicateSlotClaim")
      public static let imperativeSeedFallback = Code(rawValue: "state.imperativeSeedFallback")
    }

    public enum Structure {
      public static let declaredChildTraversalMismatch = Code(
        rawValue: "structure.declaredChildTraversalMismatch")
      /// A proposed or existing parent link would make a node its own ancestor.
      public static let parentCycle = Code(rawValue: "structure.parentCycle")
    }

    public enum Style {
      public static let duplicateContent = Code(rawValue: "style.duplicateContent")
      public static let duplicateRoute = Code(rawValue: "style.duplicateRoute")
      public static let invalidResolution = Code(rawValue: "style.invalidResolution")
      /// Two values of a custom style could not be compared, so the views that the
      /// style applies to were resolved again. The issue arises once for each type
      /// of style.
      public static let reuseDenied = Code(rawValue: "style.reuseDenied")
      public static let missingRequiredRoute = Code(rawValue: "style.missingRequiredRoute")
    }

    public enum Tab {
      public static let dormantStateUnsupportedValue = Code(
        rawValue: "tab.dormantStateUnsupportedValue")
      public static let duplicateTag = Code(rawValue: "tab.duplicateTag")
      public static let missingStructuralTag = Code(rawValue: "tab.missingStructuralTag")
    }

    public enum Terminal {
      /// A terminal did not take what a scene wrote to it, and the scene runs
      /// without that terminal. The reason says what the scene was doing.
      public static let outputFailed = Code(rawValue: "terminal.outputFailed")
      /// The modes of the terminal could not be restored at the end of a
      /// session.
      public static let restoreFailed = Code(rawValue: "terminal.restoreFailed")
      /// A capability query could not be sent, or its reply could not be read.
      /// SwiftTUI uses what it knows without the query. A terminal that gives
      /// no reply does not support the capability, which is not an issue.
      public static let queryFailed = Code(rawValue: "terminal.queryFailed")
      /// The terminal answered a query with a value that has no meaning.
      public static let unreadableReply = Code(rawValue: "terminal.unreadableReply")
    }

    public enum Text {
      /// A text figure could not be drawn in its font, so it shows the plain
      /// text. The reason names the font.
      public static let figureNotRendered = Code(rawValue: "text.figureNotRendered")
    }

    public enum Toolbar {
      public static let unhostedItems = Code(rawValue: "toolbar.unhostedItems")
    }

    /// Issues about custom `Transition` bodies.
    public enum Transition {
      /// A view exists only in the `willAppear` phase of a transition body.
      /// An insertion shows the views of the identity phase, so that view is
      /// never displayed.
      public static let phaseOnlyView = Code(rawValue: "transition.phaseOnlyView")
      /// The removal of a transition body could not find where the body
      /// placed its content in the departing view, so the body does not play.
      public static let removalContentNotFound = Code(
        rawValue: "transition.removalContentNotFound")
      /// The `didDisappear` phase of a transition body writes an environment
      /// value for its content that the identity phase does not. The
      /// departing content was resolved before the removal and does not see
      /// it.
      public static let removalEnvironmentIgnored = Code(
        rawValue: "transition.removalEnvironmentIgnored")
      /// A view exists only in the `didDisappear` phase of a transition body
      /// and declares lifecycle handlers, tasks or interaction handlers. A
      /// removal draws that view and never runs its handlers.
      public static let removalHandlersIgnored = Code(
        rawValue: "transition.removalHandlersIgnored")
      /// A built-in move or scale transition was applied inside a transition
      /// body with a value the body cannot render.
      public static let unsupportedBuiltInBody = Code(
        rawValue: "transition.unsupportedBuiltInBody")
    }

    /// The connection between the web host and a browser.
    public enum WebHost {
      /// A connection could not be accepted. The listener tries again.
      public static let acceptFailed = Code(rawValue: "webHost.acceptFailed")
      /// A request was refused, or the connection of a client was ended. The
      /// reason says why.
      public static let clientRejected = Code(rawValue: "webHost.clientRejected")
      /// The listener ended while the application still runs.
      public static let listenerStopped = Code(rawValue: "webHost.listenerStopped")
      /// A record could not be sent, so the connection of the client ended.
      public static let sendFailed = Code(rawValue: "webHost.sendFailed")
    }

    public enum Windows {
      public static let stackFloorLeanProfile = Code(rawValue: "windows.stackFloorLeanProfile")
    }

    package static func soundness(_ kind: SoundnessViolationKind) -> Self {
      Self(rawValue: "soundness.\(kind.issueName)")
    }
  }
}
