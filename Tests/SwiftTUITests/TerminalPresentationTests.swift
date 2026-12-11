import Dispatch
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

@MainActor
@Suite
struct TerminalPresentationTests {
  @Test(
    "terminal features are independent and terminal names match at family boundaries",
    arguments: [
      ("screen-256color", false, true, false),
      ("rxvt-unicode-256color", false, false, false),
      ("st-256color", false, true, false),
      ("mystery", false, false, false),
      ("not-xterm", false, false, false),
      ("xterm-256color", false, true, false),
      ("konsole-256color", true, true, true),
      ("mintty", true, true, true),
      ("putty-256color", false, true, false),
      ("tmux-256color", true, true, true),
      ("xterm-kitty", true, true, true),
    ])
  func independentTerminalFeatures(testCase: (String, Bool, Bool, Bool)) {
    let (term, links, mouse, sync) = testCase
    for windows in [false, true] {
      let profile =
        windows
        ? TerminalCapabilityProfile.detectWindowsConsole(environment: ["TERM": term], isTTY: true)
        : TerminalCapabilityProfile.detectPOSIXTerminal(environment: ["TERM": term], isTTY: true)
      #expect(profile.supportsHyperlinks == links)
      #expect(profile.supportsMouseReporting == mouse)
      #expect(profile.supportsSynchronizedOutput == sync)
    }
  }

  @Test("emulator identity refines generic TERM but cannot bypass an intervening screen")
  func terminalProgramRefinement() {
    for term in ["xterm-256color", "screen-256color", "dumb"] {
      let profile = TerminalCapabilityProfile.detectPOSIXTerminal(
        environment: ["TERM": term, "TERM_PROGRAM": "WezTerm"], isTTY: true)
      #expect(profile.supportsHyperlinks == (term == "xterm-256color"))
      #expect(profile.supportsSynchronizedOutput == (term == "xterm-256color"))
    }
  }

  @Test("capability detection prefers true color under UTF-8 terminals")
  func capabilityDetectionPrefersTrueColor() {
    let profile = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "xterm-256color",
        "COLORTERM": "truecolor",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )

    var expected = TerminalCapabilityProfile(
      glyphLevel: .unicode,
      colorLevel: .trueColor,
      emitsStyleEscapeSequences: true,
      supportsHyperlinks: false,
      supportsMouseReporting: true,
      supportsSynchronizedOutput: false
    )
    // DECSTBM/SU/SD are VT100-core: any non-dumb TTY detects them on.
    expected.supportsScrollRegions = true
    #expect(profile == expected)
  }

  @Test("capability detection disables styling for no-color and non-tty outputs")
  func capabilityDetectionDisablesStylingWhenRequested() {
    let noColorProfile = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "xterm-256color",
        "NO_COLOR": "1",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )
    let redirectedProfile = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "xterm-256color",
        "LANG": "C",
      ],
      isTTY: false
    )

    var expectedNoColor = TerminalCapabilityProfile(
      glyphLevel: .unicode,
      colorLevel: .none,
      emitsStyleEscapeSequences: false,
      supportsHyperlinks: false,
      supportsMouseReporting: true,
      supportsSynchronizedOutput: false
    )
    // NO_COLOR silences styling, not the VT100-core scroll vocabulary.
    expectedNoColor.supportsScrollRegions = true
    #expect(noColorProfile == expectedNoColor)
    #expect(
      redirectedProfile
        == .init(
          glyphLevel: .ascii,
          colorLevel: .none,
          emitsStyleEscapeSequences: false
        )
    )
  }

  @Test("capability detection enables scroll regions for any non-dumb tty")
  func capabilityDetectionTracksScrollRegionSupport() {
    let supported = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "vt100",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )
    let dumb = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "dumb",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )
    let redirected = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "xterm-256color",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: false
    )

    // DECSTBM/SU/SD predate every entry in the rich-feature term list —
    // even a bare vt100 TERM gets them; only dumb/non-tty outputs do not.
    #expect(supported.supportsScrollRegions)
    #expect(!dumb.supportsScrollRegions)
    #expect(!redirected.supportsScrollRegions)
    // Hand-built profiles stay opted out unless a caller flips the package
    // field — preview fixtures must not grow region bytes.
    #expect(!TerminalCapabilityProfile.previewUnicode.supportsScrollRegions)
  }

  @Test("capability detection enables mouse reporting only for supported tty terminals")
  func capabilityDetectionTracksMouseReportingSupport() {
    let supported = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "xterm-256color",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )
    let dumb = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "dumb",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )
    let redirected = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "xterm-256color",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: false
    )

    #expect(supported.supportsMouseReporting)
    #expect(!dumb.supportsMouseReporting)
    #expect(!redirected.supportsMouseReporting)
  }

  @Test("capability detection enables hyperlinks only for supported tty terminals")
  func capabilityDetectionTracksHyperlinkSupport() {
    let supported = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "wezterm",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )
    let dumb = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "dumb",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )
    let redirected = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "wezterm",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: false
    )

    #expect(supported.supportsHyperlinks)
    #expect(!dumb.supportsHyperlinks)
    #expect(!redirected.supportsHyperlinks)
  }

  @Test("capability detection enables synchronized output only for supported tty terminals")
  func capabilityDetectionTracksSynchronizedOutputSupport() {
    let supported = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "xterm-kitty",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )
    let dumb = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "dumb",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: true
    )
    let redirected = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: [
        "TERM": "xterm-kitty",
        "LANG": "en_US.UTF-8",
      ],
      isTTY: false
    )

    #expect(supported.supportsSynchronizedOutput)
    #expect(!dumb.supportsSynchronizedOutput)
    #expect(!redirected.supportsSynchronizedOutput)
  }

  @Test("ascii degradation is total over box drawing and block elements")
  func asciiDegradationCoversBoxDrawingAndBlockElements() {
    // U+2500–U+257F box drawing plus U+2580–U+259F block elements: the two
    // ranges the framework's chrome and the embedded figlet fonts draw from.
    // Every scalar must degrade to a drawing character, never to "?".
    let glyphs = (0x2500...0x259F).compactMap(Unicode.Scalar.init).map(Character.init)
    let content = String(glyphs) + "■"
    let frame = DefaultRenderer().render(
      Text(content),
      proposal: .init(width: glyphs.count + 8, height: nil)
    )
    let profile = TerminalCapabilityProfile(
      glyphLevel: .ascii,
      colorLevel: .none,
      emitsStyleEscapeSequences: false
    )
    let rendered = TerminalSurfaceRenderer(capabilityProfile: profile)
      .render(frame.rasterSurface)

    let allASCII = rendered.allSatisfy(\.isASCII)
    #expect(!rendered.contains("?"))
    #expect(allASCII)
  }

  @Test("figure-font strokes degrade to their drawing ascii")
  func figureFontStrokesDegradeToDrawingASCII() {
    // The exact glyphs the embedded `future` figlet font draws digits with
    // that the named degradation cases do not cover: heavy half-stubs, heavy
    // tees/crossings, and the filled square.
    let frame = DefaultRenderer().render(
      Text("╻╹╸╺┣┫┳┻╋■"),
      proposal: .init(width: 10, height: nil)
    )
    let profile = TerminalCapabilityProfile(
      glyphLevel: .ascii,
      colorLevel: .none,
      emitsStyleEscapeSequences: false
    )
    let rendered = TerminalSurfaceRenderer(capabilityProfile: profile)
      .render(frame.rasterSurface)

    #expect(rendered.contains("||--+++++#"))
  }

  @Test("windows console detection defaults to true color and unicode")
  func windowsConsoleDetectionDefaultsToTrueColorAndUnicode() {
    // No Windows shell sets TERM, COLORTERM, or a locale: the console-host
    // floor (VT-enabled ≥ 1809, controller-owned UTF-8 codepages) carries
    // the defaults. Bare conhost gets no hyperlinks or synchronized output.
    let profile = TerminalCapabilityProfile.detectWindowsConsole(
      environment: [:],
      isTTY: true
    )

    var expected = TerminalCapabilityProfile(
      glyphLevel: .unicode,
      colorLevel: .trueColor,
      emitsStyleEscapeSequences: true,
      supportsHyperlinks: false,
      supportsMouseReporting: true,
      supportsSynchronizedOutput: false
    )
    expected.supportsScrollRegions = true
    #expect(profile == expected)
  }

  @Test("windows terminal sessions add hyperlinks and synchronized output")
  func windowsConsoleDetectionRecognizesWindowsTerminal() {
    let profile = TerminalCapabilityProfile.detectWindowsConsole(
      environment: ["WT_SESSION": "1a2b3c"],
      isTTY: true
    )

    #expect(profile.colorLevel == .trueColor)
    #expect(profile.glyphLevel == .unicode)
    #expect(profile.supportsHyperlinks)
    #expect(profile.supportsSynchronizedOutput)
    #expect(profile.supportsMouseReporting)
  }

  @Test("windows console detection honors an explicit foreign TERM")
  func windowsConsoleDetectionHonorsForeignTERM() {
    // WezTerm and ssh-into-Windows sessions export their own TERM; those
    // read like the POSIX arm rather than the console-host floor.
    let wezterm = TerminalCapabilityProfile.detectWindowsConsole(
      environment: ["TERM": "xterm-256color", "COLORTERM": "truecolor", "TERM_PROGRAM": "WezTerm"],
      isTTY: true
    )
    let ansi256 = TerminalCapabilityProfile.detectWindowsConsole(
      environment: ["TERM": "xterm-256color"],
      isTTY: true
    )
    let conservative = TerminalCapabilityProfile.detectWindowsConsole(
      environment: ["TERM": "vt100"],
      isTTY: true
    )

    #expect(wezterm.colorLevel == .trueColor)
    #expect(wezterm.supportsHyperlinks)
    #expect(ansi256.colorLevel == .ansi256)
    #expect(ansi256.supportsMouseReporting)
    #expect(conservative.colorLevel == .ansi16)
    #expect(!conservative.supportsHyperlinks)
    #expect(!conservative.supportsMouseReporting)
  }

  @Test("windows console detection respects NO_COLOR, dumb, and redirects")
  func windowsConsoleDetectionRespectsOptOutsAndRedirects() {
    let noColor = TerminalCapabilityProfile.detectWindowsConsole(
      environment: ["NO_COLOR": "1"],
      isTTY: true
    )
    let dumb = TerminalCapabilityProfile.detectWindowsConsole(
      environment: ["TERM": "dumb"],
      isTTY: true
    )
    let redirected = TerminalCapabilityProfile.detectWindowsConsole(
      environment: [:],
      isTTY: false
    )

    #expect(noColor.colorLevel == .none)
    #expect(!noColor.emitsStyleEscapeSequences)
    #expect(noColor.glyphLevel == .unicode)
    #expect(dumb.colorLevel == .none)
    #expect(redirected.colorLevel == .none)
    #expect(redirected.glyphLevel == .unicode)
    #expect(!redirected.supportsScrollRegions)
  }

  // In the ncurses terminfo database (6.6), exactly the entries named
  // `*-direct` or `*-direct<N>` declare direct colour (`RGB`,
  // `colors#0x1000000`). The name alone carries 24-bit colour; COLORTERM is
  // not required. STUI-1224.
  @Test(
    "direct-colour TERM entries detect true color without COLORTERM",
    arguments: [
      "xterm-direct", "xterm-direct2", "xterm-direct16", "xterm-direct256", "foot-direct",
      "tmux-direct", "kitty-direct", "vte-direct", "vscode-direct", "ms-terminal-direct",
      "iterm2-direct", "alacritty-direct", "konsole-direct", "mintty-direct", "st-direct",
      "contour-direct", "mlterm-direct", "nsterm-direct", "pangoterm-direct", "rio-direct",
      "sun-direct", "XTERM-DIRECT",
    ])
  func directColorTerminfoEntriesAreTrueColor(term: String) {
    let posix = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: ["TERM": term, "LANG": "C.UTF-8"], isTTY: true)
    let windows = TerminalCapabilityProfile.detectWindowsConsole(
      environment: ["TERM": term], isTTY: true)
    #expect(posix.colorLevel == .trueColor)
    #expect(posix.emitsStyleEscapeSequences)
    #expect(windows.colorLevel == .trueColor)
    #expect(windows.emitsStyleEscapeSequences)
  }

  @Test("the direct-colour rung leaves the rest of the colour ladder unchanged")
  func directColorRungLeavesTheLadderUnchanged() {
    func posix(_ environment: [String: String], isTTY: Bool = true)
      -> TerminalCapabilityProfile.ColorLevel
    {
      TerminalCapabilityProfile.detectPOSIXTerminal(environment: environment, isTTY: isTTY)
        .colorLevel
    }
    func windows(_ environment: [String: String]) -> TerminalCapabilityProfile.ColorLevel {
      TerminalCapabilityProfile.detectWindowsConsole(environment: environment, isTTY: true)
        .colorLevel
    }

    // NO_COLOR, dumb and redirected output still win over a direct entry.
    #expect(posix(["TERM": "xterm-direct", "NO_COLOR": "1"]) == .none)
    #expect(posix(["TERM": "xterm-direct", "NO_COLOR": ""]) == .trueColor)
    #expect(posix(["TERM": "xterm-direct"], isTTY: false) == .none)
    #expect(posix(["TERM": "dumb", "COLORTERM": "truecolor"]) == .none)
    #expect(windows(["TERM": "xterm-direct", "NO_COLOR": "1"]) == .none)
    #expect(windows(["TERM": "dumb"]) == .none)

    // Names that only resemble a direct entry stay on their existing rung.
    let unchanged: [(String, TerminalCapabilityProfile.ColorLevel)] = [
      ("direct", .ansi16), ("xterm-directx", .ansi16), ("xterm-indirect", .ansi16),
      ("not-direct-color", .ansi16), ("xterm+direct", .ansi16), ("xterm", .ansi16),
      ("linux", .ansi16), ("vt100", .ansi16), ("", .ansi16), ("xterm-256color", .ansi256),
      ("screen.xterm-256color", .ansi256), ("rxvt-unicode-256color", .ansi256),
    ]
    for (term, level) in unchanged {
      #expect(posix(["TERM": term]) == level, "\(term)")
    }
    #expect(posix(["TERM": "xterm", "COLORTERM": "truecolor"]) == .trueColor)
    #expect(posix(["TERM": "xterm-256color", "COLORTERM": "24bit"]) == .trueColor)

    // The Windows console-host floor and foreign TERM rungs are unchanged.
    #expect(windows([:]) == .trueColor)
    #expect(windows(["TERM": "vt100"]) == .ansi16)
    #expect(windows(["TERM": "xterm-directx"]) == .ansi16)
    #expect(windows(["TERM": "xterm-256color"]) == .ansi256)

    // Only the colour rung moves: the other features keep their family answer.
    let xtermDirect = TerminalCapabilityProfile.detectPOSIXTerminal(
      environment: ["TERM": "xterm-direct"], isTTY: true)
    #expect(!xtermDirect.supportsHyperlinks)
    #expect(xtermDirect.supportsMouseReporting)
    #expect(!xtermDirect.supportsSynchronizedOutput)
    #expect(xtermDirect.supportsScrollRegions)
    for term in ["foot-direct", "tmux-direct"] {
      let family = TerminalCapabilityProfile.detectPOSIXTerminal(
        environment: ["TERM": term], isTTY: true)
      #expect(family.supportsHyperlinks, "\(term)")
      #expect(family.supportsMouseReporting, "\(term)")
      #expect(family.supportsSynchronizedOutput, "\(term)")
    }
  }

  // GNOME Terminal and other VTE terminals export VTE_VERSION (VTE renders
  // OSC 8 since 0.50, VTE_VERSION 5000); VS Code exports TERM_PROGRAM=vscode
  // (xterm.js 5.0, VS Code 1.72); Windows Terminal forwards WT_SESSION into
  // WSL through WSLENV (OSC 8 since 1.4). Each keeps a generic xterm TERM, and
  // each marker refines only the hyperlink answer. STUI-1225.
  @Test("VTE, VS Code and Windows Terminal markers add OSC 8 to a generic xterm")
  func emulatorMarkersAddHyperlinksToGenericXterm() {
    let markers: [[String: String]] = [
      ["VTE_VERSION": "7600"], ["VTE_VERSION": "5000"], ["VTE_VERSION": "07600"],
      ["TERM_PROGRAM": "vscode"], ["TERM_PROGRAM": "VSCode"],
      ["WT_SESSION": "4f8a6e7a-0000-4000-8000-000000000000"],
    ]
    for marker in markers {
      for term in ["xterm-256color", "xterm", "xterm-direct"] {
        let profile = TerminalCapabilityProfile.detectPOSIXTerminal(
          environment: marker.merging(["TERM": term]) { $1 }, isTTY: true)
        #expect(profile.supportsHyperlinks, "\(term) \(marker)")
        #expect(profile.supportsMouseReporting, "\(term) \(marker)")
        #expect(!profile.supportsSynchronizedOutput, "\(term) \(marker)")
      }
    }
  }

  @Test("emulator markers never outrank a multiplexer, a named emulator or an old VTE")
  func emulatorMarkersRespectMultiplexersAndNamedEmulators() {
    func posix(_ environment: [String: String], isTTY: Bool = true)
      -> TerminalCapabilityProfile
    {
      TerminalCapabilityProfile.detectPOSIXTerminal(environment: environment, isTTY: isTTY)
    }
    let markers: [[String: String]] = [
      ["VTE_VERSION": "7600"], ["TERM_PROGRAM": "vscode"], ["WT_SESSION": "abc"],
    ]
    for marker in markers {
      // The TERM_PROGRAM rule: a multiplexer's own TERM stays authoritative.
      for term in ["screen", "screen-256color", "screen.xterm-256color"] {
        let profile = posix(marker.merging(["TERM": term]) { $1 })
        #expect(!profile.supportsHyperlinks, "\(term) \(marker)")
        #expect(!profile.supportsSynchronizedOutput, "\(term) \(marker)")
        #expect(profile.supportsMouseReporting, "\(term) \(marker)")
      }
      let tmux = posix(marker.merging(["TERM": "tmux-256color"]) { $1 })
      #expect(tmux.supportsHyperlinks, "\(marker)")
      #expect(tmux.supportsSynchronizedOutput, "\(marker)")
      // Other explicit TERM values, dumb and redirected output are unchanged.
      for term in ["linux", "vt100", "rxvt-unicode-256color", "mystery", "dumb"] {
        #expect(!posix(marker.merging(["TERM": term]) { $1 }).supportsHyperlinks, "\(term)")
      }
      #expect(
        !posix(marker.merging(["TERM": "xterm-256color"]) { $1 }, isTTY: false)
          .supportsHyperlinks)
    }

    // tmux 3.2+ exports TERM_PROGRAM=tmux into its panes. A named emulator
    // outranks markers inherited from an outer terminal.
    for program in ["tmux", "Apple_Terminal"] {
      let named = posix([
        "TERM": "xterm-256color", "TERM_PROGRAM": program, "VTE_VERSION": "7600",
        "WT_SESSION": "abc",
      ])
      #expect(!named.supportsHyperlinks, "\(program)")
      #expect(!named.supportsSynchronizedOutput, "\(program)")
    }
    // Known emulators keep their full refinement when a marker leaked in.
    for program in ["WezTerm", "ghostty", "iTerm.app"] {
      let known = posix([
        "TERM": "xterm-256color", "TERM_PROGRAM": program, "VTE_VERSION": "7600",
      ])
      #expect(known.supportsHyperlinks, "\(program)")
      #expect(known.supportsSynchronizedOutput, "\(program)")
    }

    // VTE before 0.50, or an unreadable VTE_VERSION, does not identify OSC 8.
    for version in ["4999", "3803", "", " 7600", "0.76.0", "abc", "-7600"] {
      let old = posix(["TERM": "xterm-256color", "VTE_VERSION": version])
      #expect(!old.supportsHyperlinks, "\(version)")
    }
    // Konsole ships OSC 8 disabled by default, so KONSOLE_VERSION is no marker.
    #expect(!posix(["TERM": "xterm-256color", "KONSOLE_VERSION": "230804"]).supportsHyperlinks)
    #expect(!posix(["TERM": "xterm-256color", "TERM_PROGRAM": ""]).supportsHyperlinks)
  }

  @Test("windows console hyperlinks share the generic-xterm marker rule")
  func windowsConsoleHyperlinksShareTheMarkerRule() {
    func windows(_ environment: [String: String]) -> TerminalCapabilityProfile {
      TerminalCapabilityProfile.detectWindowsConsole(environment: environment, isTTY: true)
    }
    #expect(windows(["WT_SESSION": "abc"]).supportsHyperlinks)
    #expect(windows(["TERM": "xterm-256color", "WT_SESSION": "abc"]).supportsHyperlinks)
    #expect(!windows(["TERM": "screen-256color", "WT_SESSION": "abc"]).supportsHyperlinks)
    #expect(!windows(["TERM": "vt100", "WT_SESSION": "abc"]).supportsHyperlinks)
    #expect(!windows([:]).supportsHyperlinks)
    // An explicit generic xterm TERM reads the way the POSIX arm reads it.
    let vscode = windows(["TERM": "xterm-256color", "TERM_PROGRAM": "vscode"])
    #expect(vscode.supportsHyperlinks)
    #expect(!vscode.supportsSynchronizedOutput)
  }

  @Test("capability detection dispatches to the platform arm")
  func capabilityDetectionDispatchesToPlatformArm() {
    // An environment the two arms disagree on (no locale: the POSIX arm
    // degrades glyphs to ascii, the Windows arm stays unicode) proves the
    // public entry point serves the compiled platform's arm.
    let environment = ["TERM": "xterm-256color"]
    #if os(Windows)
      let expected = TerminalCapabilityProfile.detectWindowsConsole(
        environment: environment,
        isTTY: true
      )
    #else
      let expected = TerminalCapabilityProfile.detectPOSIXTerminal(
        environment: environment,
        isTTY: true
      )
    #endif

    let detected = TerminalCapabilityProfile.detect(
      environment: environment,
      isTTY: true
    )
    #expect(detected == expected)
  }

  @Test("appearance detection derives defaults from COLORFGBG heuristics")
  func appearanceDetectionUsesEnvironmentHeuristics() {
    let appearance = TerminalAppearance.detect(
      environment: [
        "COLORFGBG": "0;15"
      ],
      capabilityProfile: .trueColor
    )

    #expect(appearance.foregroundColor == TerminalAppearance.defaultPalette[0])
    #expect(appearance.backgroundColor == TerminalAppearance.defaultPalette[15])
    #expect(appearance.tintColor == TerminalAppearance.defaultPalette[4])
    #expect(appearance.source == .environmentHeuristics)
  }

  @Test("appearance detection prefers active query results over heuristics")
  func appearanceDetectionPrefersActiveQueryResults() {
    let appearance = TerminalAppearance.detect(
      environment: [
        "COLORFGBG": "15;0"
      ],
      capabilityProfile: .trueColor
    ) { query in
      switch query {
      case .foreground:
        hexColor("#111213")
      case .background:
        hexColor("#F8F7F6")
      case .palette(let index):
        index == 4 ? Color.magenta : nil
      }
    }

    #expect(appearance.foregroundColor == hexColor("#111213"))
    #expect(appearance.backgroundColor == hexColor("#F8F7F6"))
    #expect(appearance.tintColor == Color.magenta)
    #expect(appearance.source == AppearanceSource.activeQuery)
  }

  @Test("appearance query ignores invalid UTF-8 responses")
  func appearanceQueryIgnoresInvalidUTF8Responses() {
    let response = TerminalAppearanceQuery.foreground.extractResponse(
      from: [0x1B, 0x5D, 0x31, 0x30, 0x3B, 0xFF, 0x07]
    )

    #expect(response == nil)
  }

  @Test("ansi16 renderer lowers accent emphasis into escape sequences")
  func ansi16RendererLowersStyledRuns() {
    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .ansi16
    ).render(
      RasterSurface(
        size: .init(width: 2, height: 1),
        lines: ["Hi"],
        styleRuns: [
          .init(
            x: 0,
            y: 0,
            length: 2,
            style: ResolvedTextStyle(
              foregroundColor: .cyan,
              emphasis: .bold
            )
          )
        ]
      )
    )

    #expect(rendered == "\u{001B}[1;36mHi\u{001B}[0m")
  }

  @Test("true-color renderer lowers semantic color tokens to RGB escapes")
  func trueColorRendererLowersSemanticTokens() {
    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .trueColor
    ).render(
      RasterSurface(
        size: .init(width: 2, height: 1),
        lines: ["Hi"],
        styleRuns: [
          .init(
            x: 0,
            y: 0,
            length: 2,
            style: ResolvedTextStyle(
              foregroundColor: .cyan,
              backgroundColor: hexColor("#112233")
            )
          )
        ]
      )
    )

    #expect(rendered == "\u{001B}[38;2;86;182;194;48;2;17;34;51mHi\u{001B}[0m")
  }

  @Test("renderer composites outermost alpha backgrounds over the theme fallback")
  func rendererUsesThemeFallbackForOutermostAlphaBackgrounds() {
    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .trueColor
    ).render(
      RasterSurface(
        size: .init(width: 1, height: 1),
        cells: [
          [
            RasterCell(
              character: " ",
              style: .init(backgroundColor: Color.black.opacity(0.1))
            )
          ]
        ]
      )
    )

    #expect(rendered == "\u{001B}[48;2;24;28;35m \u{001B}[0m")
  }

  @Test("renderer composites outermost alpha backgrounds over terminal background")
  func rendererCompositesOutermostAlphaBackgroundsOverTerminalBackground() {
    let terminalBackground = hexColor("#F8F7F6")
    let expectedBackground =
      terminalBackground
      .mixed(with: .black, amount: 0.1)
      .withAlpha(1)

    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .trueColor,
      terminalBackgroundColor: terminalBackground
    ).render(
      RasterSurface(
        size: .init(width: 1, height: 1),
        cells: [
          [
            RasterCell(
              character: " ",
              style: .init(backgroundColor: Color.black.opacity(0.1))
            )
          ]
        ]
      )
    )

    #expect(rendered == "\(trueColorBackgroundSequence(for: expectedBackground)) \u{001B}[0m")
  }

  @Test("presentation planner composites incremental alpha backgrounds over terminal background")
  func presentationPlannerCompositesIncrementalAlphaBackgroundsOverTerminalBackground() {
    let terminalBackground = hexColor("#F8F7F6")
    let expectedBackground =
      terminalBackground
      .mixed(with: .black, amount: 0.1)
      .withAlpha(1)
    let previousSurface = RasterSurface(size: .init(width: 1, height: 1), lines: [" "])
    let currentSurface = RasterSurface(
      size: .init(width: 1, height: 1),
      cells: [
        [
          RasterCell(
            character: " ",
            style: .init(backgroundColor: Color.black.opacity(0.1))
          )
        ]
      ]
    )

    let plan = TerminalPresentationPlanner(
      capabilityProfile: .trueColor,
      terminalBackgroundColor: terminalBackground
    ).plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface
    )

    #expect(plan.strategy == .incremental)
    #expect(
      plan.rowBatches.first?.renderedBatch
        == "\(trueColorBackgroundSequence(for: expectedBackground)) \u{001B}[0m"
    )
  }

  @Test("renderer sanitizes terminal control characters in unicode mode")
  func rendererSanitizesControlCharactersInUnicodeMode() {
    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .trueColor
    ).render(
      RasterSurface(
        size: .init(width: 3, height: 1),
        lines: ["A\u{001B}B"]
      )
    )

    #expect(rendered == "A�B")
  }

  @Test("renderer sanitizes terminal control characters in ascii mode")
  func rendererSanitizesControlCharactersInASCIIMode() {
    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .previewASCII
    ).render(
      RasterSurface(
        size: .init(width: 3, height: 1),
        lines: ["A\u{001B}B"]
      )
    )

    #expect(rendered == "A?B")
  }

  @Test("ascii renderer degrades rounded borders and wide glyphs deterministically")
  func asciiRendererDegradesUnicodeDrawing() {
    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .previewASCII
    ).render(
      RasterSurface(
        size: .init(width: 4, height: 3),
        lines: [
          "╭─╮",
          "│界│",
          "╰─╯",
        ]
      )
    )

    #expect(rendered == "+-+\r\n|??|\r\n+-+")
  }

  @Test("ascii renderer degrades floating scrollbar thumb glyphs")
  func asciiRendererDegradesFloatingScrollbarThumbGlyphs() {
    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .previewASCII
    ).render(
      RasterSurface(
        size: .init(width: 3, height: 1),
        lines: ["▐▂█"]
      )
    )

    #expect(rendered == "|-#")
  }

  @Test("renderer emits OSC 8 hyperlinks on full repaint and preserves style ordering")
  func rendererEmitsHyperlinksOnFullRepaint() {
    let renderer = TerminalSurfaceRenderer(
      capabilityProfile: .trueColor
    )
    let surface = RasterSurface(
      size: .init(width: 2, height: 1),
      cells: [
        [
          RasterCell(
            character: "H",
            style: .init(
              foregroundColor: .cyan,
              emphasis: .bold
            ),
            hyperlink: "https://example.com"
          ),
          RasterCell(
            character: "i",
            style: .init(
              foregroundColor: .cyan,
              emphasis: .bold
            ),
            hyperlink: "https://example.com"
          ),
        ]
      ]
    )

    #expect(
      renderer.render(surface)
        == "\u{001B}]8;;https://example.com\u{001B}\\\u{001B}[1;38;2;86;182;194mHi\u{001B}]8;;\u{001B}\\\u{001B}[0m"
    )
  }

  @Test("renderer carries style and hyperlink state across row batches")
  func rendererCarriesStyleAndHyperlinkStateAcrossRowBatches() {
    let renderer = TerminalSurfaceRenderer(
      capabilityProfile: .ansi16
    )
    let row = [
      RasterCell(
        character: "X",
        style: .init(foregroundColor: .cyan),
        hyperlink: "https://one.example"
      ),
      RasterCell(character: " "),
      RasterCell(
        character: "Y",
        style: .init(foregroundColor: .magenta),
        hyperlink: "https://two.example"
      ),
    ]

    let batch = renderer.renderRowBatch(
      row: 0,
      currentRow: row,
      spans: [0..<1, 2..<3]
    )

    #expect(
      batch
        == .init(
          row: 0,
          anchorColumn: 0,
          renderedBatch:
            "\u{001B}]8;;https://one.example\u{001B}\\\u{001B}[36mX"
            + "\u{001B}[1C"
            + "\u{001B}]8;;\u{001B}\\\u{001B}]8;;https://two.example\u{001B}\\"
            + "\u{001B}[0m\u{001B}[95mY\u{001B}]8;;\u{001B}\\\u{001B}[0m",
          spanUpdates: [
            .init(
              row: 0,
              column: 0,
              renderedSpan: "\u{001B}]8;;https://one.example\u{001B}\\\u{001B}[36mX",
              cellsChanged: 1
            ),
            .init(
              row: 0,
              column: 2,
              renderedSpan:
                "\u{001B}]8;;\u{001B}\\\u{001B}]8;;https://two.example\u{001B}\\"
                + "\u{001B}[0m\u{001B}[95mY",
              cellsChanged: 1
            ),
          ]
        )
    )
  }

  @Test("renderer strips control scalars from OSC 8 hyperlink destinations")
  func rendererStripsControlScalarsFromHyperlinkDestinations() {
    let renderer = TerminalSurfaceRenderer(
      capabilityProfile: .trueColor
    )
    let surface = RasterSurface(
      size: .init(width: 1, height: 1),
      cells: [
        [
          RasterCell(
            character: "X",
            hyperlink: "https://safe.example/\u{001B}\\\u{0007}ok"
          )
        ]
      ]
    )

    #expect(
      renderer.render(surface)
        == "\u{001B}]8;;https://safe.example/ok\u{001B}\\X\u{001B}]8;;\u{001B}\\"
    )
  }

  @Test("renderer omits hyperlink escapes when hyperlink support is disabled")
  func rendererOmitsHyperlinksWhenUnsupported() {
    let renderer = TerminalSurfaceRenderer(
      capabilityProfile: .previewUnicode
    )
    let surface = RasterSurface(
      size: .init(width: 4, height: 1),
      cells: [
        [
          RasterCell(character: "L", hyperlink: "https://example.com"),
          RasterCell(character: "i", hyperlink: "https://example.com"),
          RasterCell(character: "n", hyperlink: "https://example.com"),
          RasterCell(character: "k", hyperlink: "https://example.com"),
        ]
      ]
    )

    #expect(renderer.render(surface) == "Link")
  }

  @Test("STUI-1150: full repaint writes linked trailing blanks so the terminal receives the link")
  func fullRepaintKeepsLinkedTrailingBlanks() throws {
    let link = "https://example.com/a"
    let open = "\u{001B}]8;;\(link)\u{001B}\\"
    let close = "\u{001B}]8;;\u{001B}\\"
    var surface = RasterSurface(size: .init(width: 12, height: 1), lines: ["go"])
    surface.cells[0][10].hyperlink = link
    surface.cells[0][11].hyperlink = link
    let trueColor = TerminalSurfaceRenderer(capabilityProfile: .trueColor)

    #expect(
      trueColor.render(surface) == "go" + String(repeating: " ", count: 8) + open + "  " + close)

    let controller = PresentationMockTerminalController(isTTY: true)
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .trueColor
    )
    let metrics = try host.present(surface)
    try host.drainPendingPresentation()
    #expect(metrics.strategy == .fullRepaint)
    #expect(controller.writes.joined().contains(open + "  " + close))

    // Without link support, and without links, trailing blanks stay trimmed.
    #expect(TerminalSurfaceRenderer(capabilityProfile: .previewUnicode).render(surface) == "go")
    var unlinked = surface
    unlinked.cells[0][10].hyperlink = nil
    unlinked.cells[0][11].hyperlink = nil
    #expect(trueColor.render(unlinked) == "go")
    // A styled trailing space is still written with its style.
    var styled = unlinked
    styled.cells[0][11].style = .init(backgroundColor: .blue)
    let styledRow = trueColor.render(styled)
    #expect(styledRow.hasPrefix("go" + String(repeating: " ", count: 9) + "\u{001B}[48;"))
    #expect(styledRow.hasSuffix(" \u{001B}[0m"))
  }

  @Test("STUI-1152: OSC 8 destinations percent-encode bytes outside printable ASCII")
  func hyperlinkDestinationsArePercentEncoded() {
    let renderer = TerminalSurfaceRenderer(capabilityProfile: .trueColor)
    func emitted(_ destination: String) -> String {
      renderer.render(
        RasterSurface(
          size: .init(width: 1, height: 1),
          cells: [[RasterCell(character: "X", hyperlink: destination)]]))
    }
    func linked(_ destination: String) -> String {
      "\u{001B}]8;;\(destination)\u{001B}\\X\u{001B}]8;;\u{001B}\\"
    }

    #expect(emitted("https://example.com/café") == linked("https://example.com/caf%C3%A9"))
    #expect(
      emitted("https://例え.jp/😀")
        == linked("https://%E4%BE%8B%E3%81%88.jp/%F0%9F%98%80"))
    // Control and bidi scalars are removed, not encoded.
    #expect(emitted("https://e.x/\u{202E}é\u{009C}z") == linked("https://e.x/%C3%A9z"))
    // Bytes 32 through 126 pass unchanged, so an encoded destination is not
    // encoded again.
    let ascii = "https://example.com/caf%C3%A9?q=a b;c\\d"
    #expect(emitted(ascii) == linked(ascii))
  }

  @Test("presentation planner falls back to full repaint when size attachments or metadata differ")
  func presentationPlannerFallsBackOnSurfaceMismatch() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["alpha", "bravo"],
      attachments: ["asset-a"],
      imageAttachments: [
        .init(
          identity: testIdentity("Root", "Image"),
          bounds: .init(origin: .zero, size: .init(width: 1, height: 1)),
          source: .path("asset-a.png"),
          resolvedReference: .filePath("/tmp/asset-a.png"),
          pixelSize: .init(width: 8, height: 8),
          isResizable: false,
          scalingMode: .stretch
        )
      ],
      metadata: ["theme": "light"]
    )

    let variants: [RasterSurface] = [
      .init(
        size: .init(width: 9, height: 2),
        lines: ["alpha", "bravo"],
        attachments: ["asset-a"],
        metadata: ["theme": "light"]
      ),
      .init(
        size: .init(width: 8, height: 2),
        lines: ["alpha", "bravo"],
        attachments: ["asset-b"],
        imageAttachments: previousSurface.imageAttachments,
        metadata: ["theme": "light"]
      ),
      .init(
        size: .init(width: 8, height: 2),
        lines: ["alpha", "bravo"],
        attachments: ["asset-a"],
        imageAttachments: previousSurface.imageAttachments,
        metadata: ["theme": "dark"]
      ),
    ]

    for surface in variants {
      let plan = planner.plan(
        previousSurface: previousSurface,
        currentSurface: surface
      )

      #expect(plan.strategy == .fullRepaint)
      #expect(plan.rowBatches.isEmpty)
      #expect(plan.linesTouched == surface.size.height)
      #expect(plan.cellsChanged == max(0, surface.size.width) * max(0, surface.size.height))
    }
  }

  @Test("kitty graphics mismatches keep text planning incremental and request a graphics replay")
  func kittyGraphicsMismatchesKeepTextPlanningIncremental() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode,
      graphicsCapabilities: .init(
        supportedProtocols: [.kitty],
        preferredProtocol: .kitty
      )
    )
    let previousSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["alpha", "bravo"],
      imageAttachments: [
        .init(
          identity: testIdentity("Root", "Image"),
          bounds: .init(origin: .zero, size: .init(width: 1, height: 1)),
          source: .path("asset-a.png"),
          resolvedReference: .filePath("/tmp/asset-a.png"),
          pixelSize: .init(width: 8, height: 8),
          isResizable: false,
          scalingMode: .stretch
        )
      ]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["alpha", "bravo"],
      imageAttachments: [
        .init(
          identity: testIdentity("Root", "Image"),
          bounds: .init(origin: .init(x: 0, y: 1), size: .init(width: 1, height: 1)),
          source: .path("asset-a.png"),
          resolvedReference: .filePath("/tmp/asset-a.png"),
          pixelSize: .init(width: 8, height: 8),
          isResizable: false,
          scalingMode: .stretch
        )
      ]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface
    )

    #expect(plan.strategy == .incremental)
    #expect(plan.rowBatches.isEmpty)
    #expect(
      plan.graphicsReplay
        == .init(
          scope: .full,
          attachmentsToReplay: currentSurface.imageAttachments
        )
    )
    #expect(plan.linesTouched == 0)
    #expect(plan.cellsChanged == 0)
  }

  @Test("non-kitty graphics mismatches still fall back to a full repaint")
  func nonKittyGraphicsMismatchesStillFallBackToFullRepaint() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode,
      graphicsCapabilities: .init(
        supportedProtocols: [.sixel],
        preferredProtocol: .sixel
      )
    )
    let previousSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["alpha", "bravo"],
      imageAttachments: [
        .init(
          identity: testIdentity("Root", "Image"),
          bounds: .init(origin: .zero, size: .init(width: 1, height: 1)),
          source: .path("asset-a.png"),
          resolvedReference: .filePath("/tmp/asset-a.png"),
          pixelSize: .init(width: 8, height: 8),
          isResizable: false,
          scalingMode: .stretch
        )
      ]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["alpha", "bravo"],
      imageAttachments: [
        .init(
          identity: testIdentity("Root", "Image"),
          bounds: .init(origin: .init(x: 0, y: 1), size: .init(width: 1, height: 1)),
          source: .path("asset-a.png"),
          resolvedReference: .filePath("/tmp/asset-a.png"),
          pixelSize: .init(width: 8, height: 8),
          isResizable: false,
          scalingMode: .stretch
        )
      ]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface
    )

    #expect(plan.strategy == .fullRepaint)
    #expect(plan.graphicsReplay == .none)
  }

  @Test("presentation damage normalizes overlapping row ranges")
  func presentationDamageNormalizesOverlappingRowRanges() {
    let damage = PresentationDamage(
      textRows: [
        .init(row: 2, columnRanges: [0..<2, 1..<4]),
        .init(row: 2, columnRanges: [4..<6]),
        .init(row: 2, columnRanges: [7..<9]),
      ]
    )

    #expect(
      damage.textRows == [
        .init(row: 2, columnRanges: [0..<6, 7..<9])
      ]
    )
    #expect(damage.dirtyRows == [2])
  }

  @Test("presentation planner accepts range-aware damage hints while staying row compatible")
  func presentationPlannerAcceptsRangeAwareDamageHints() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 8, height: 3),
      lines: ["alpha", "bravo", "charlie"]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 8, height: 3),
      lines: ["alpXa", "bravo", "chZrlXe"]
    )
    let damage = PresentationDamage(
      textRows: [
        .init(row: 2, columnRanges: [5..<6])
      ]
    )

    #expect(damage.columnRanges(for: 2) == [5..<6])
    #expect(damage.dirtyRows == [2])

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface,
      damage: damage
    )

    #expect(plan.strategy == .incremental)
    #expect(
      plan.rowBatches == [
        .init(
          row: 2,
          anchorColumn: 5,
          renderedBatch: "X",
          spanUpdates: [
            .init(row: 2, column: 5, renderedSpan: "X", cellsChanged: 1)
          ]
        )
      ]
    )
    #expect(plan.linesTouched == 1)
    #expect(plan.cellsChanged == 1)
  }

  @Test("presentation planner emits a narrow span for a mid-row edit")
  func presentationPlannerEmitsNarrowSpanForMidRowEdit() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["alpha", "same"]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["alpXa", "same"]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface
    )

    #expect(plan.strategy == .incremental)
    #expect(
      plan.rowBatches == [
        .init(
          row: 0,
          anchorColumn: 3,
          renderedBatch: "X",
          spanUpdates: [
            .init(row: 0, column: 3, renderedSpan: "X", cellsChanged: 1)
          ]
        )
      ])
    #expect(plan.linesTouched == 1)
    #expect(plan.cellsChanged == 1)
  }

  @Test("presentation planner only diffs hinted rows when damage is provided")
  func presentationPlannerOnlyDiffsHintedRows() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 8, height: 3),
      lines: ["alpha", "bravo", "charlie"]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 8, height: 3),
      lines: ["alpXa", "bravo", "charlXe"]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface,
      damage: .init(dirtyRows: [2])
    )

    #expect(plan.strategy == .incremental)
    #expect(
      plan.rowBatches == [
        .init(
          row: 2,
          anchorColumn: 5,
          renderedBatch: "X",
          spanUpdates: [
            .init(row: 2, column: 5, renderedSpan: "X", cellsChanged: 1)
          ]
        )
      ])
    #expect(plan.linesTouched == 1)
    #expect(plan.cellsChanged == 1)
  }

  @Test("presentation planner clears trailing text when the row shrinks")
  func presentationPlannerClearsTrailingTailWhenTextShrinks() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 8, height: 1),
      lines: ["alphabet"]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 8, height: 1),
      lines: ["alph"]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface
    )

    #expect(plan.strategy == .incremental)
    #expect(
      plan.rowBatches == [
        .init(
          row: 0,
          anchorColumn: 4,
          renderedBatch: "    ",
          spanUpdates: [
            .init(row: 0, column: 4, renderedSpan: "    ", cellsChanged: 4)
          ]
        )
      ])
    #expect(plan.linesTouched == 1)
    #expect(plan.cellsChanged == 4)
  }

  @Test("row batches lower trailing tail clears into erase-to-end-of-line safely")
  func rowBatchesLowerTrailingTailClearsIntoEraseToEndOfLineSafely() {
    let trailingClearBatch = TerminalPresentationPlan.RowBatch(
      row: 0,
      anchorColumn: 4,
      renderedBatch: "    ",
      spanUpdates: [
        .init(row: 0, column: 4, renderedSpan: "    ", cellsChanged: 4)
      ]
    )
    let disjointBatch = TerminalPresentationPlan.RowBatch(
      row: 0,
      anchorColumn: 2,
      renderedBatch: "X\u{001B}[2CY",
      spanUpdates: [
        .init(row: 0, column: 2, renderedSpan: "X", cellsChanged: 1),
        .init(row: 0, column: 5, renderedSpan: "Y", cellsChanged: 1),
      ]
    )

    #expect(
      trailingClearBatch.canLowerToEraseToEndOfLine(surfaceWidth: 8)
    )
    #expect(
      !disjointBatch.canLowerToEraseToEndOfLine(surfaceWidth: 8)
    )
  }

  @Test("presentation planner widens continuation cell diffs to glyph boundaries")
  func presentationPlannerWidensContinuationCellDiffs() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 4, height: 1),
      cells: [
        [
          .init(character: "a"),
          .init(
            character: "界",
            spanWidth: 2,
            style: .init(foregroundColor: .cyan)
          ),
          .init(
            character: " ",
            spanWidth: 0,
            continuationLeadX: 1,
            style: .init(foregroundColor: .cyan)
          ),
          .init(character: "b"),
        ]
      ]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 4, height: 1),
      cells: [
        [
          .init(character: "a"),
          .init(
            character: "界",
            spanWidth: 2,
            style: .init(foregroundColor: .magenta)
          ),
          .init(
            character: " ",
            spanWidth: 0,
            continuationLeadX: 1,
            style: .init(foregroundColor: .magenta)
          ),
          .init(character: "b"),
        ]
      ]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface
    )

    #expect(plan.strategy == .incremental)
    #expect(
      plan.rowBatches == [
        .init(
          row: 0,
          anchorColumn: 1,
          renderedBatch: "界",
          spanUpdates: [
            .init(row: 0, column: 1, renderedSpan: "界", cellsChanged: 2)
          ]
        )
      ])
    #expect(plan.cellsChanged == 2)
  }

  @Test("presentation planner preserves wide glyph normalization with damage hints")
  func presentationPlannerPreservesWideGlyphNormalizationWithDamageHints() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 4, height: 1),
      cells: [
        [
          .init(character: "a"),
          .init(
            character: "界",
            spanWidth: 2,
            style: .init(foregroundColor: .cyan)
          ),
          .init(
            character: " ",
            spanWidth: 0,
            continuationLeadX: 1,
            style: .init(foregroundColor: .cyan)
          ),
          .init(character: "b"),
        ]
      ]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 4, height: 1),
      cells: [
        [
          .init(character: "a"),
          .init(
            character: "界",
            spanWidth: 2,
            style: .init(foregroundColor: .magenta)
          ),
          .init(
            character: " ",
            spanWidth: 0,
            continuationLeadX: 1,
            style: .init(foregroundColor: .magenta)
          ),
          .init(character: "b"),
        ]
      ]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface,
      damage: .init(dirtyRows: [0])
    )

    #expect(plan.strategy == .incremental)
    #expect(
      plan.rowBatches == [
        .init(
          row: 0,
          anchorColumn: 1,
          renderedBatch: "界",
          spanUpdates: [
            .init(row: 0, column: 1, renderedSpan: "界", cellsChanged: 2)
          ]
        )
      ])
    #expect(plan.cellsChanged == 2)
  }

  @Test("presentation planner orders multiple spans from left to right")
  func presentationPlannerOrdersMultipleSpansLeftToRight() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 8, height: 1),
      lines: ["abcd1234"]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 8, height: 1),
      lines: ["abXd12Y4"]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface
    )

    #expect(plan.strategy == .incremental)
    #expect(
      plan.rowBatches == [
        .init(
          row: 0,
          anchorColumn: 2,
          renderedBatch: "X\u{001B}[3CY",
          spanUpdates: [
            .init(row: 0, column: 2, renderedSpan: "X", cellsChanged: 1),
            .init(row: 0, column: 6, renderedSpan: "Y", cellsChanged: 1),
          ]
        )
      ])
    #expect(plan.linesTouched == 1)
    #expect(plan.cellsChanged == 2)
  }

  @Test("presentation planner limits incremental work to hinted dirty rows")
  func presentationPlannerLimitsIncrementalWorkToHintedDirtyRows() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["same", "beta"]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["same", "beXa"]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface,
      damage: .init(dirtyRows: [1])
    )

    #expect(plan.strategy == .incremental)
    #expect(
      plan.rowBatches == [
        .init(
          row: 1,
          anchorColumn: 2,
          renderedBatch: "X",
          spanUpdates: [
            .init(row: 1, column: 2, renderedSpan: "X", cellsChanged: 1)
          ]
        )
      ])
    #expect(plan.linesTouched == 1)
    #expect(plan.cellsChanged == 1)
  }

  @Test("presentation planner ignores damage hints when surfaces are incompatible")
  func presentationPlannerIgnoresDamageHintsForIncompatibleSurfaces() {
    let planner = TerminalPresentationPlanner(
      capabilityProfile: .previewUnicode
    )
    let previousSurface = RasterSurface(
      size: .init(width: 4, height: 1),
      lines: ["same"],
      attachments: ["previous"]
    )
    let currentSurface = RasterSurface(
      size: .init(width: 4, height: 1),
      lines: ["diff"],
      attachments: ["current"]
    )

    let plan = planner.plan(
      previousSurface: previousSurface,
      currentSurface: currentSurface,
      damage: .init(dirtyRows: [0])
    )

    #expect(plan.strategy == .fullRepaint)
    #expect(plan.rowBatches.isEmpty)
  }

  @Test("terminal host presents styled surfaces through the capability-aware renderer")
  func terminalHostPresentsStyledSurfaces() throws {
    let controller = PresentationMockTerminalController(isTTY: true)
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .ansi256
    )

    let surface = RasterSurface(
      size: .init(width: 5, height: 1),
      lines: ["demo"],
      styleRuns: [
        .init(
          x: 0,
          y: 0,
          length: 4,
          style: ResolvedTextStyle(
            foregroundColor: .cyan,
            emphasis: .bold
          )
        )
      ]
    )
    let metrics = try host.present(surface)
    try host.drainPendingPresentation()

    #expect(
      controller.writes == [
        "\u{001B}[2J\u{001B}[1;1H\u{001B}[1;38;5;73mdemo\u{001B}[0m"
      ])
    #expect(metrics.bytesWritten == controller.writes.joined().utf8.count)
    #expect(metrics.linesTouched == 1)
    #expect(metrics.cellsChanged == 5)
    #expect(metrics.strategy == .fullRepaint)
    #expect(metrics.usedFullRepaint)
  }

  @MainActor
  @Test("terminal host writes OSC 52 clipboard requests")
  func terminalHostWritesOSC52ClipboardRequests() throws {
    let controller = PresentationMockTerminalController(isTTY: true)
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .previewUnicode
    )

    try host.writeClipboard("copy me")

    #expect(controller.writes == ["\u{001B}]52;c;Y29weSBtZQ==\u{0007}"])
  }

  @Test("terminal host full repaint uses explicit row addressing after full-width rows")
  func terminalHostFullRepaintUsesExplicitRowAddressingForSubsequentRows() throws {
    let controller = PresentationMockTerminalController(isTTY: true)
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .previewUnicode
    )

    let surface = RasterSurface(
      size: .init(width: 4, height: 2),
      lines: ["ABCD", "EFGH"]
    )
    let metrics = try host.present(surface)
    try host.drainPendingPresentation()

    #expect(
      controller.writes == [
        "\u{001B}[2J\u{001B}[1;1HABCD\u{001B}[2;1HEFGH"
      ])
    #expect(metrics.bytesWritten == controller.writes.joined().utf8.count)
    #expect(metrics.strategy == .fullRepaint)
  }

  @Test("terminal host uses incremental row diffs after the first presentation")
  func terminalHostUsesIncrementalRowDiffsAfterFirstPresentation() throws {
    let controller = PresentationMockTerminalController(isTTY: true)
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .previewUnicode
    )

    let initialSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["alpha", "same"]
    )
    _ = try host.present(initialSurface)
    try host.drainPendingPresentation()

    let writesBeforeUpdate = controller.writes.count
    let updatedSurface = RasterSurface(
      size: .init(width: 8, height: 2),
      lines: ["alpXa", "same"]
    )
    let metrics = try host.present(updatedSurface)
    try host.drainPendingPresentation()
    let incrementalWrites = Array(controller.writes.dropFirst(writesBeforeUpdate))

    #expect(
      incrementalWrites == [
        "\u{001B}[1;4HX"
      ])
    #expect(metrics.strategy == .incremental)
    #expect(metrics.linesTouched == 1)
    #expect(metrics.cellsChanged == 1)
    #expect(metrics.bytesWritten == incrementalWrites.joined().utf8.count)
  }

  @Test("multi-row incremental presentations are wrapped in synchronized output")
  func multiRowIncrementalPresentationsAreWrappedInSynchronizedOutput() throws {
    let controller = PresentationMockTerminalController(isTTY: true)
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: Self.synchronizedOutputProfile
    )

    _ = try host.present(
      RasterSurface(
        size: .init(width: 8, height: 3),
        lines: ["alpha", "bravo", "charlie"]
      ))
    try host.drainPendingPresentation()

    let writesBeforeUpdate = controller.writes.count
    let metrics = try host.present(
      RasterSurface(
        size: .init(width: 8, height: 3),
        lines: ["alpXa", "bravo", "chaXlie"]
      ))
    try host.drainPendingPresentation()
    let incrementalOutput = controller.writes.dropFirst(writesBeforeUpdate).joined()

    #expect(metrics.strategy == .incremental)
    #expect(metrics.linesTouched == 2)
    #expect(metrics.usedSynchronizedOutput)
    #expect(incrementalOutput.hasPrefix("\u{001B}[?2026h"))
    #expect(incrementalOutput.hasSuffix("\u{001B}[?2026l"))
    #expect(metrics.bytesWritten == incrementalOutput.utf8.count)
  }

  @Test("a single-batch incremental presentation is not wrapped in synchronized output")
  func singleBatchIncrementalPresentationIsNotWrapped() throws {
    let controller = PresentationMockTerminalController(isTTY: true)
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: Self.synchronizedOutputProfile
    )

    _ = try host.present(
      RasterSurface(
        size: .init(width: 8, height: 2),
        lines: ["alpha", "same"]
      ))
    try host.drainPendingPresentation()

    let writesBeforeUpdate = controller.writes.count
    let metrics = try host.present(
      RasterSurface(
        size: .init(width: 8, height: 2),
        lines: ["alpXa", "same"]
      ))
    try host.drainPendingPresentation()
    let incrementalWrites = Array(controller.writes.dropFirst(writesBeforeUpdate))

    #expect(metrics.strategy == .incremental)
    #expect(!metrics.usedSynchronizedOutput)
    #expect(incrementalWrites == ["\u{001B}[1;4HX"])
  }

  @Test("incremental synchronized-output wrapping requires the capability")
  func incrementalSynchronizedOutputWrappingRequiresCapability() throws {
    let controller = PresentationMockTerminalController(isTTY: true)
    let host = POSIXTerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .previewUnicode
    )

    _ = try host.present(
      RasterSurface(
        size: .init(width: 8, height: 3),
        lines: ["alpha", "bravo", "charlie"]
      ))
    try host.drainPendingPresentation()

    let writesBeforeUpdate = controller.writes.count
    let metrics = try host.present(
      RasterSurface(
        size: .init(width: 8, height: 3),
        lines: ["alpXa", "bravo", "chaXlie"]
      ))
    try host.drainPendingPresentation()
    let incrementalOutput = controller.writes.dropFirst(writesBeforeUpdate).joined()

    #expect(metrics.strategy == .incremental)
    #expect(!metrics.usedSynchronizedOutput)
    #expect(!incrementalOutput.contains("\u{001B}[?2026"))
  }

  @Test("synchronized-output gating keys on the plan's row-batch count")
  func synchronizedOutputGatingKeysOnRowBatchCount() {
    let profile = Self.synchronizedOutputProfile
    let singleBatch = TerminalPresentationPlan.incremental(
      rowBatches: [
        .init(row: 0, anchorColumn: 0, renderedBatch: "X", spanUpdates: [])
      ],
      graphicsReplay: .none,
      surfaceSize: .init(width: 8, height: 2)
    )
    let multiBatch = TerminalPresentationPlan.incremental(
      rowBatches: [
        .init(row: 0, anchorColumn: 0, renderedBatch: "X", spanUpdates: []),
        .init(row: 1, anchorColumn: 0, renderedBatch: "Y", spanUpdates: []),
      ],
      graphicsReplay: .none,
      surfaceSize: .init(width: 8, height: 2)
    )

    #expect(
      !TerminalHostEscapeSequences.usesSynchronizedOutput(
        for: "X", plan: singleBatch, capabilityProfile: profile
      ))
    #expect(
      TerminalHostEscapeSequences.usesSynchronizedOutput(
        for: "XY", plan: multiBatch, capabilityProfile: profile
      ))
    #expect(
      TerminalHostEscapeSequences.usesSynchronizedOutput(
        for: "full",
        plan: .fullRepaint(surfaceSize: .init(width: 8, height: 2)),
        capabilityProfile: profile
      ))
    // Empty output never wraps: there is nothing a refresh could tear.
    #expect(
      !TerminalHostEscapeSequences.usesSynchronizedOutput(
        for: "", plan: multiBatch, capabilityProfile: profile
      ))
  }

  private static let synchronizedOutputProfile = TerminalCapabilityProfile(
    glyphLevel: .unicode,
    colorLevel: .none,
    emitsStyleEscapeSequences: false,
    supportsSynchronizedOutput: true
  )

  @Test("POSIX terminal controller retries writes after nonblocking backpressure")
  func posixTerminalControllerRetriesWritesAfterBackpressure() throws {
    // Body excluded from Windows builds (Windows plan, Stage 6 item 3):
    // drives the POSIX controller through nonblocking-pipe backpressure;
    // the type and the fd semantics are POSIX-only.
    #if !os(Windows)
      var descriptors: [Int32] = [0, 0]
      #expect(openTestPipe(&descriptors) == 0)

      let readDescriptor = descriptors[0]
      let writeDescriptor = descriptors[1]
      var didCloseReadDescriptor = false
      var didCloseWriteDescriptor = false
      defer {
        if !didCloseReadDescriptor {
          closeTestDescriptor(readDescriptor)
        }
        if !didCloseWriteDescriptor {
          closeTestDescriptor(writeDescriptor)
        }
      }

      let currentFlags = fcntl(writeDescriptor, F_GETFL)
      #expect(currentFlags >= 0)
      #expect(fcntl(writeDescriptor, F_SETFL, currentFlags | O_NONBLOCK) >= 0)

      let fillerByte: UInt8 = 0x78
      try fillPipeUntilWouldBlock(
        writeDescriptor: writeDescriptor,
        chunk: Array(repeating: fillerByte, count: 1024)
      )

      // This is a synchronous test that drives genuine *blocking* POSIX read/
      // write syscalls on real `DispatchQueue.global()` threads. A blocking
      // semaphore is the correct primitive to coordinate them — the async
      // test-sync signals cannot bridge blocking syscall threads — so these four
      // semaphores are a deliberate, permanent exception to the test-sync ratchet.
      let drainStarted = DispatchSemaphore(value: 0)
      let allowDrain = DispatchSemaphore(value: 0)
      let drainFinished = DispatchSemaphore(value: 0)
      DispatchQueue.global().async {
        drainStarted.signal()
        allowDrain.wait()
        var buffer = Array(repeating: UInt8(0), count: 8192)
        _ = unsafe read(readDescriptor, &buffer, buffer.count)
        drainFinished.signal()
      }

      drainStarted.wait()

      let controller = POSIXTerminalController()
      let writeFinished = DispatchSemaphore(value: 0)
      let writeResult = LockedBox<Result<Void, any Error>?>(nil)
      DispatchQueue.global().async {
        writeResult.withLock { result in
          result = Result {
            try controller.write("ok", to: writeDescriptor)
          }
        }
        writeFinished.signal()
      }

      // Deliberate negative check: the pipe is full and the drain is gated, so
      // the write must still be blocked. This asserts a non-event, so it is
      // necessarily bounded by a short wait rather than an awaitable signal.
      #expect(writeFinished.wait(timeout: .now() + .milliseconds(50)) == .timedOut)
      allowDrain.signal()

      drainFinished.wait()
      writeFinished.wait()
      let completedWrite = try #require(writeResult.value)
      #expect(throws: Never.self) {
        try completedWrite.get()
      }

      closeTestDescriptor(writeDescriptor)
      didCloseWriteDescriptor = true

      let remainingBytes = try readAllBytes(from: readDescriptor)
      closeTestDescriptor(readDescriptor)
      didCloseReadDescriptor = true

      #expect(remainingBytes.suffix(2) == Array("ok".utf8))
    #endif
  }

  @Test("ansi renderer lowers italic plus typed underline and strikethrough decorations")
  func ansiRendererLowersDecorationCodes() {
    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .ansi16
    ).render(
      RasterSurface(
        size: .init(width: 2, height: 1),
        lines: ["Hi"],
        styleRuns: [
          .init(
            x: 0,
            y: 0,
            length: 2,
            style: .init(
              foregroundColor: .white,
              emphasis: .italic,
              underlineStyle: .init(pattern: .dashDot, color: .yellow),
              strikethroughStyle: .init(pattern: .dot, color: .red)
            )
          )
        ]
      )
    )

    #expect(rendered == "\u{001B}[3;4:5;9;97mHi\u{001B}[0m")
  }

  @Test("truecolor renderer lowers extended underline styles and colors")
  func trueColorRendererLowersExtendedUnderlineStylesAndColors() {
    let rendered = TerminalSurfaceRenderer(
      capabilityProfile: .trueColor
    ).render(
      RasterSurface(
        size: .init(width: 2, height: 1),
        lines: ["Hi"],
        styleRuns: [
          .init(
            x: 0,
            y: 0,
            length: 2,
            style: .init(
              foregroundColor: .white,
              underlineStyle: .init(pattern: .curly, color: .red)
            )
          )
        ]
      )
    )

    #expect(rendered == "\u{001B}[4:3;38;2;255;255;255;58;2;224;87;87mHi\u{001B}[0m")
  }

  @Test("protocol extension present falls back to a full repaint")
  func protocolExtensionPresentFallsBackToFullRepaint() throws {
    let host = FallbackPresentationHost(
      surfaceSize: .init(width: 6, height: 2),
      capabilityProfile: .previewUnicode
    )
    let surface = RasterSurface(
      size: .init(width: 6, height: 2),
      lines: ["demo", "ui"]
    )

    let metrics = try host.present(surface)

    #expect(
      host.writes == [
        "\u{001B}[2J",
        "\u{001B}[1;1H",
        "demo",
        "\u{001B}[2;1H",
        "ui",
      ])
    #expect(metrics.strategy == .fullRepaint)
    #expect(metrics.usedFullRepaint)
    #expect(metrics.bytesWritten == host.writes.joined().utf8.count)
  }
}

private final class PresentationMockTerminalController: TerminalControlling {
  private let isTTYValue: Bool
  private let writesStorage = LockedBox<[String]>([])

  private(set) var writes: [String] {
    get { writesStorage.value }
    set { writesStorage.value = newValue }
  }

  init(isTTY: Bool) {
    isTTYValue = isTTY
  }

  func isATTY(_: Int32) -> Bool {
    isTTYValue
  }

  func enterRawMode(input _: Int32, output _: Int32) throws -> TerminalModeSnapshot {
    TerminalModeSnapshot()
  }

  func restore(_: TerminalModeSnapshot, input _: Int32, output _: Int32) throws {}

  func windowSize(of _: Int32) throws -> CellSize {
    .init(width: 80, height: 24)
  }

  func write(_ output: String, to _: Int32) throws {
    writesStorage.withLock { $0.append(output) }
  }

  func read(
    from _: Int32,
    maxBytes _: Int,
    timeoutMilliseconds _: Int
  ) throws -> [UInt8] {
    []
  }
}

// POSIX halves of the backpressure test above (Stage 6 item 3).
#if !os(Windows)
  private func fillPipeUntilWouldBlock(
    writeDescriptor: Int32,
    chunk: [UInt8]
  ) throws {
    try chunk.withUnsafeBytes { rawBuffer in
      guard let baseAddress = rawBuffer.baseAddress else {
        return
      }

      while true {
        let result = unsafe write(writeDescriptor, baseAddress, chunk.count)
        if result > 0 {
          continue
        }
        if result < 0, errno == EAGAIN || errno == EWOULDBLOCK {
          return
        }
        if result < 0, errno == EINTR {
          continue
        }
        throw TerminalHostError.failedToWrite(errno: errno)
      }
    }
  }

  private func readAllBytes(
    from fileDescriptor: Int32
  ) throws -> [UInt8] {
    var collected: [UInt8] = []

    while true {
      var buffer = Array(repeating: UInt8(0), count: 4096)
      let bytesRead = unsafe read(fileDescriptor, &buffer, buffer.count)
      if bytesRead > 0 {
        collected.append(contentsOf: buffer.prefix(Int(bytesRead)))
        continue
      }
      if bytesRead == 0 {
        return collected
      }
      if errno == EINTR {
        continue
      }
      throw TerminalHostError.failedToWrite(errno: errno)
    }
  }
#endif

private func trueColorBackgroundSequence(
  for color: Color
) -> String {
  "\u{001B}[48;2;\(terminalColorByte(color.red));\(terminalColorByte(color.green));\(terminalColorByte(color.blue))m"
}

private func terminalColorByte(
  _ value: Double
) -> Int {
  Int(value * 255)
}

private final class FallbackPresentationHost: PresentationSurface {
  let surfaceSize: CellSize
  let capabilityProfile: TerminalCapabilityProfile
  let appearance: TerminalAppearance

  private(set) var writes: [String] = []

  init(
    surfaceSize: CellSize,
    capabilityProfile: TerminalCapabilityProfile
  ) {
    self.surfaceSize = surfaceSize
    self.capabilityProfile = capabilityProfile
    self.appearance = TerminalAppearance.detect(
      environment: [:],
      capabilityProfile: capabilityProfile
    )
  }

  func enableRawMode() throws {}

  func disableRawMode() throws {}

  func write(_ output: String) throws {
    writes.append(output)
  }

  func clearScreen() throws {
    writes.append("\u{001B}[2J")
  }

  func moveCursor(to point: CellPoint) throws {
    let row = max(1, point.y + 1)
    let column = max(1, point.x + 1)
    writes.append("\u{001B}[\(row);\(column)H")
  }
}
