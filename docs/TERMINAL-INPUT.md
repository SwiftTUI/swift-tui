# Terminal input

SwiftTUI can distinguish only the keys a terminal forwards. A shortcut may
belong to the operating system, a terminal profile, a multiplexer or an
embedded application. Check delivery in the same pane and over the same
connection you use for editing.

## Inspect a keyboard

Launch an executable that uses SwiftTUI's standard app launcher with
`--inspect-keyboard`. For an executable named MyEditor, run

```sh
swift run MyEditor --inspect-keyboard
swift run MyEditor --inspect-keyboard --keyboard-reporting classic
```

Press Left, Control+Left, Command+Left, then Shift+Command+Right. On a Mac
with distinct reports, look for `Kitty | Command/Super+Left` and
`Kitty | Shift+Command/Super+Right`. If the chord shows `Ctrl+Character`
or no change, check terminal bindings. The prefix names the active decoder.
Even after a successful handshake the terminal may translate Command+Left
into byte `01` and the inspector will show `Kitty | Ctrl+Character`.
Escape or Control+C leaves the inspector.

The inspector uses a local, interactive terminal and a synthetic focus
target. It does not open the application's scene or a browser companion.
It displays the decoder, named keys, modifiers, repeat and lock state.
Printable keys appear as `Character`. Paste contents, associated text and
alternate layout characters stay hidden.

### Inspect bytes from a fixture

`CSI` below stands for the two bytes `1B 5B` in hex. Use a known fixture to
check how a decoder handles bytes without recording user input. In a Swift
target that depends on `SwiftTUIRuntime`, this example prints `Command+Left`.

```swift
import SwiftTUIRuntime

var decoder = KeyParser(keyboardProtocol: .kitty)
let bytes: [UInt8] = [0x1B, 0x5B, 0x31, 0x3B, 0x39, 0x44]  // CSI 1;9D
for byte in bytes {
  for press in decoder.feed([byte]) {
    if press.key == .arrowLeft && press.modifiers == .command {
      print("Command+Left")
    }
  }
}
```

Change the protocol to `.xterm` to observe `.meta` on the same bytes.
With `.classic` the parser consumes this ambiguous report without producing
a key. `TerminalInputParser` also returns mouse and paste events. Preserve
the parser across reads. Use `flush()` to resolve a pending Escape at a
timeout or finish the input stream. A read boundary can split any report.

| Bytes | Decoder | Result |
| --- | --- | --- |
| `CSI 1;9D`, `CSI 1;9C` | Kitty | Command+Left, Command+Right |
| `CSI 1;10C` | Kitty | Shift+Command+Right |
| `CSI 1;13D` | Kitty | Control+Command+Left |
| `CSI 13;9u`, `CSI 13;2u` | Kitty | Command+Return, Shift+Return |
| `CSI 97;73u` | Kitty | Command+A, Caps Lock on |
| `CSI 1;9:3D` then `x` | Kitty | Release ignored, then x |
| `CSI 1;9D` | xterm | Meta+Left |
| `CSI 1;5D`, `ESC b`, `ESC 7F` | Classic | Control+Left, Alt+B, Alt+Backspace |
| Hex `01`, `05`, `15` | Classic | Control+A, Control+E, Control+U |

## Configure delivery

Keyboard reporting and editing shortcuts are independent. Use the launcher
options or set the corresponding `RuntimeConfiguration` properties.

| Launcher option | Property | Effect |
| --- | --- | --- |
| `--keyboard-reporting automatic` | `keyboardReporting = .automatic` | Probe a direct, interactive TTY. Skip tmux and screen. This is the default. |
| `--keyboard-reporting classic` | `keyboardReporting = .classic` | Leave the keyboard mode alone. Decode classic and unambiguous enhanced input. |
| `--keyboard-reporting kitty` | `keyboardReporting = .kitty` | Also probe a multiplexer pane. Only a positive pane-local reply enables a push. |
| `--keyboard-protocol kitty` | `keyboardProtocolHint = .kitty` | Decode a known Kitty stream without sending keyboard queries or changing modes. |
| `--keyboard-protocol xterm` | `keyboardProtocolHint = .xterm` | Decode a known xterm stream without changing modes. |
| `--inspect-keyboard` | `inspectKeyboard = true` | Open the local inspector. |

A protocol hint is useful when a proxy translates keys. Set it only when
you know the encoding. The encoded modifier parameter 9 represents Super
in [Kitty](https://sw.kovidgoyal.net/kitty/keyboard-protocol/) and Meta
in [xterm](https://invisible-island.net/xterm/ctlseqs/ctlseqs.html).
SwiftTUI keeps Command/Super, Meta, Hyper, Control, Alt and Shift distinct.
Caps Lock and Num Lock are metadata. A press or repeat produces one event.

On a non-Latin layout the terminal may report the corresponding key on
the base layout. For instance, `CSI 1089::99;5u` reports Ctrl+с (Cyrillic)
with C as its base key. If the primary chord has no binding, Ctrl+C can
still copy a selection or exit. This also works in the inspector. With
Shift alone, `CSI 1092:1060:97;2u` types `Ф`. Explicit committed text
takes priority over the shifted character.

`SWIFTTUI_KITTY_KEYBOARD=0` disables keyboard negotiation. Sequential reader
mode, `TERM=dumb`, pipes and redirected input also skip it. An interactive
`TERM=dumb` starts in reader mode unless color is forced. Explicit
`--reader`, `--no-reader` or `SWIFTTUI_READER` settings take precedence.
F12 switches the reader during a session.

### macOS profiles

Some Ghostty bindings translate Command+Left and Command+Right into Control+A
and Control+E, Option+Left and Option+Right into Escape followed by b and f,
and Command+Backspace into Control+U. Keep those translations for classic
input. To try separate Command actions in an enhanced session, use these
[Ghostty bindings](https://ghostty.org/docs/config/keybind) in a test profile.

```ini
keybind = cmd+arrow_left=unbind
keybind = cmd+arrow_right=unbind
keybind = cmd+backspace=unbind
```

Validate with `ghostty +validate-config --config-file=/path/to/profile`,
open the profile and repeat the inspector check. Look for the Command/Super
modifier. Remove those three lines to restore the earlier mappings.

In Kitty, [`macos_option_as_alt left`](https://sw.kovidgoyal.net/kitty/conf/#opt-kitty.macos_option_as_alt)
assigns the left Option key to Alt shortcuts and keeps right Option available
for macOS character entry. Use `right` to swap sides. With `both`, Option-based
accent entry is unavailable to the app on either side. Restart Kitty after
changing this option. Kitty's own shortcuts can still consume chords.

## What a session sends

After entering the alternate screen SwiftTUI pauses the ordinary reader,
sends `CSI ? u` and `CSI c`, and waits for a bounded response. Zero flags
still indicate support. The first push is `CSI > 5 u` for disambiguation
and alternate keys. Readback with bit 1 active is sufficient. If a valid
response lacks bit 1, SwiftTUI pops and tries `CSI > 1 u` once. A timeout
restores the previous mode and leaves classic input available. Queries
stay inside the current pane. Each outstanding push gets one `CSI < u`
before leaving its screen. A new session probes again.

The reader replays unrelated input in order using the protocol active when
each sequence began. If a previous query left a paste or control sequence
incomplete, the session stays in classic mode. Late replies stay out of the
application. POSIX raw mode disables signal generation and software flow control
so the application can handle Control+C, Control+Z, Control+S and Control+Q.
The host restores the saved terminal attributes on exit. Windows console
records supply virtual keys, repeat counts, lock state and UTF-16 input.
The VT path also accepts classic escape sequences.

On macOS and Linux, an external `SIGTSTP` to the primary interactive CLI
uses the terminal handoff. It pauses input, restores the saved attributes
and leaves the alternate screen before stopping the app process. On
`SIGCONT` the handoff resumes, negotiates again and redraws the scene.
Typing Control+Z in raw mode still sends a key to the editor.

## Paste and clipboard delivery

Bracketed paste delivers a single text event, including any embedded key
sequences. The reader accepts up to 8 MiB of valid UTF-8. On overflow it
signals the focused editor without forwarding the payload. The editor can
show “Paste exceeds the size limit.” The reader discards the rest through
the end marker, even when the marker spans reads.

On a user clipboard action, an interactive terminal can probe
[Kitty clipboard support](https://sw.kovidgoyal.net/kitty/clipboard/)
independently with `CSI ? 5522 $ p`. OSC 5522 transfers use the text/plain MIME type,
validated base64 chunks of at most 4096 decoded bytes and a final completion
report. One request can run at a time. A denial ends the action. A timed
out or malformed transfer disables further requests on that host, so a late
packet cannot confirm another cut.

When the protocol is unavailable, a direct local desktop session can use
`pbcopy` and `pbpaste` on macOS, Unicode clipboard data on Windows, or
`wl-copy` and `wl-paste`, `xclip` or `xsel` on Linux. Linux and supporting
terminals can read the primary selection separately. SSH sessions and
multiplexer panes skip local desktop providers. Use the terminal's own Paste
action to send text when a client has no clipboard reader.

OSC 52 confirms only that bytes were sent. A cut through that fallback keeps
the source selection. A confirmed clipboard operation lets the editor check
the target and revision before deleting any text.
