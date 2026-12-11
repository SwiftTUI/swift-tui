import Testing

@testable import SwiftTUIGraph

/// F168: the overlay-entry identity scheme is single-sourced — the mint, the
/// runtime re-derivation, and the graph matchers must agree byte-for-byte.
/// This suite ties them: an identity built the way the Views-side mint
/// builds it (structural literals + the scheme's entry component) MUST be
/// recognized by the scheme's matcher and reproduced by its derivation.
@MainActor
@Suite("Presentation overlay-entry identity scheme")
struct PresentationOverlayEntryIdentitySchemeTests {
  private let portalRoot = testIdentity("App", "window")

  @Test("the mint's structural spelling matches the scheme's derivation")
  func mintSpellingMatchesDerivation() {
    // The Views-side mint spells the path with `.named` literals (they must
    // stay byte-identical to the scheme; `.named` requires StaticString).
    let minted =
      portalRoot
      .child(.named("PortalHost"))
      .child(.named("overlays"))
      .child(OverlayEntryKey.unowned("sheet-3").component)

    let derived = PresentationOverlayEntryIdentityScheme.entryIdentity(
      portalRootIdentity: portalRoot,
      entryID: .unowned("sheet-3")
    )

    #expect(minted == derived)
  }

  @Test("the matcher recognizes minted entry roots and their descendants")
  func matcherRecognizesMintAndDescendants() {
    let entry = PresentationOverlayEntryIdentityScheme.entryIdentity(
      portalRootIdentity: portalRoot,
      entryID: .unowned("sheet-3")
    )
    #expect(
      PresentationOverlayEntryIdentityScheme.isEntryIdentity(
        entry, portalRootIdentity: portalRoot, entryRootOnly: true
      )
    )
    #expect(
      PresentationOverlayEntryIdentityScheme.isEntryIdentity(
        entry.child(.init(rawValue: "VStack[0]")), portalRootIdentity: portalRoot,
        entryRootOnly: false
      )
    )
    // A descendant is NOT an entry root.
    #expect(
      !PresentationOverlayEntryIdentityScheme.isEntryIdentity(
        entry.child(.init(rawValue: "VStack[0]")), portalRootIdentity: portalRoot,
        entryRootOnly: true
      )
    )
    // The host itself is not an entry.
    #expect(
      !PresentationOverlayEntryIdentityScheme.isEntryIdentity(
        PresentationOverlayEntryIdentityScheme.hostIdentity(portalRootIdentity: portalRoot),
        portalRootIdentity: portalRoot,
        entryRootOnly: false
      )
    )
    // A foreign subtree that merely contains an "entry:"-named component is
    // not an overlay entry.
    #expect(
      !PresentationOverlayEntryIdentityScheme.isEntryIdentity(
        portalRoot.child(.named("Sidebar")).child(.named("overlays")).child(
          .named("entry:sheet-3")),
        portalRootIdentity: portalRoot,
        entryRootOnly: true
      )
    )
  }
}

/// One enum names the kind of a presentation. A token carries the kind that
/// was declared, and `coordinatorKind` gives the kind of the coordinator that
/// hosts it. The strings that the kinds produce are parts of identities, so
/// these tests pin them.
@Suite("Presentation kind")
struct PresentationKindTests {
  @Test("eight kinds map to the six coordinator kinds")
  func eightKindsMapToSixCoordinatorKinds() {
    #expect(
      PresentationKind.allCases == [
        .alert, .confirmationDialog, .menu, .sheet, .fullScreenCover, .popover, .popoverTip,
        .toast,
      ])
    #expect(
      Set(PresentationKind.allCases.map(\.coordinatorKind)) == [
        .alert, .confirmationDialog, .menu, .sheet, .popover, .toast,
      ])
    #expect(PresentationKind.fullScreenCover.coordinatorKind == .sheet)
    #expect(PresentationKind.popoverTip.coordinatorKind == .popover)
    for kind in PresentationKind.allCases {
      // A coordinator's kind is the kind of its own coordinator.
      #expect(kind.coordinatorKind.coordinatorKind == kind.coordinatorKind)
      // A kind has the entry name of its coordinator.
      #expect(kind.overlayEntryKindName == kind.coordinatorKind.overlayEntryKindName)
    }
  }

  @Test("the six overlay entry names keep their spelling")
  func overlayEntryNamesKeepTheirSpelling() {
    #expect(PresentationKind.alert.overlayEntryKindName == "AlertPresentation")
    #expect(
      PresentationKind.confirmationDialog.overlayEntryKindName
        == "ConfirmationDialogPresentation")
    #expect(PresentationKind.sheet.overlayEntryKindName == "SheetPresentation")
    #expect(PresentationKind.popover.overlayEntryKindName == "PopoverPresentation")
    #expect(PresentationKind.menu.overlayEntryKindName == "MenuPresentation")
    #expect(PresentationKind.toast.overlayEntryKindName == "ToastPresentation")

    let owner = PortalEntryID(
      sourceIdentity: testIdentity("Scene", "Owner"), token: .family(.fullScreenCover)
    ).ownerStableKey
    #expect(
      OverlayEntryKey.presentation(.sheet, owner).description == "SheetPresentation:\(owner)")
    #expect(owner.description.hasSuffix("#fullScreenCover"))
  }

  @Test("a token keeps its spelling and gives its kind")
  func tokenKeepsItsSpellingAndGivesItsKind() {
    #expect(
      PresentationKind.allCases.map(\.rawValue) == [
        "alert", "confirmationDialog", "menu", "sheet", "fullScreenCover", "popover",
        "popoverTip", "toast",
      ])
    #expect(PresentationToken.family(.sheet).description == "sheet")
    #expect(PresentationToken.family(.fullScreenCover).description == "fullScreenCover")
    #expect(PresentationToken.item(.popoverTip, AnyID(3)).description == "popoverTip:3")
    #expect(PresentationToken.toast(ordinal: 0).description == "toast")
    #expect(PresentationToken.toast(ordinal: 2).description == "toast[2]")
    #expect(PresentationToken.imperative("palette").description == "palette")

    #expect(PresentationToken.family(.alert).kind == .alert)
    #expect(PresentationToken.item(.popoverTip, AnyID(3)).kind == .popoverTip)
    #expect(PresentationToken.toast(ordinal: 2).kind == .toast)
    #expect(PresentationToken.imperative("palette").kind == nil)
  }
}
