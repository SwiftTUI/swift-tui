# ``SwiftTUI``

Build a terminal app with SwiftUI-style views and a choice of terminal and browser launchers.

## Choose the primary terminal window

Use a single placement per launch. Omitting the modifier runs the app full screen.

```swift
WindowGroup { Text("Ready") }
```

For a picker that stays at the bottom of the normal screen, reserve rows there.

```swift
WindowGroup { Text("Ready") }
  .terminalPlacement(.bottom(rows: 6))
```

For a short prompt where the shell left its cursor, use inline placement.

```swift
WindowGroup(id: "prompt") { CounterPrompt() }
  .terminalPlacement(.inline(rows: 3))
  .exitOnKey(.escape)
```

Start inline at the end of output. On a fresh line the prompt starts in column one.
After a partial line it starts on the next row and scrolls as needed. If the terminal
cannot report an unambiguous position, the host reserves fresh rows at the bottom.
On orderly exit the shell resumes at the first reserved row if the host still owns it.
Otherwise the host advances to a fresh line.

Both bounded choices need a positive count and exclusive use of an interactive macOS
or Linux terminal. The host limits the count to available space. A browser companion
can shrink the shared grid. A smaller inline grid starts at the first reserved row.
A smaller bottom grid still touches the last terminal row. F12 switches to reader output and
releases the rows. Returning to the grid acquires space again.

Resizing can move shell text into a former app row. The host leaves old frames alone
and redraws in fresh rows after the resize settles. Older content can remain visible
or in scrollback. Avoid secrets. See the
[terminal placement guide](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.12/docs/HOSTS-AND-PLATFORMS.md#terminal-placement)
for the full behavior.

## Topics

### Distribution

- <doc:SmallerReleaseBuilds>
