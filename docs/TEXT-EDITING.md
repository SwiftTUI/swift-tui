# Editing text in SwiftTUI

`TextEditor(text: $body)` edits a multiline string. A plain editor includes
selection, undo, find and replace, a searchable Edit menu, and keyboard and
pointer navigation. `TextField` uses the same single-line commands.
`SecureField` masks the source and limits the available operations.

## Try the Edit menu

With the terminal or classic keymap press **Ctrl+G** or **F4**. Use
**Shift+F10** on a Windows console or with the desktop or Apple map.
In a browser focus the editor and choose **Edit** in the toolbar.
A secondary click or touch long press also works.
Type part of a command's name, choose a match with Up or Down and press
Return. Escape cancels. The menu keeps focus in the control. Typing a
filter leaves the document intact.

On a narrow row the current choice replaces the prompt. Use Page Down or
Page Up to read the rest of a long menu label. When searching on a single
row, Up or Down shows the result count. Typing brings back the query.
For a terminal without these keys use Ctrl+P and Ctrl+N for Up and Down
and Ctrl+B and Ctrl+F for Page Up and Page Down.

Try `abcdef` with the terminal keymap, four content cells and wrap markers
disabled. Place the caret between `b` and `c`. For each menu command below,
press Ctrl+G, type the name and press Return. This keeps focus in the editor
while selection mode is active.

1. Choose **Edit → Row Start**, then **Edit → Start Selection**. Press
   Ctrl+E. The selection contains `abcd`, including the last character.
2. Choose **Copy Within App**, **Finish Selection**, **Document End**,
   then **Paste Within App**. The result is `abcdefabcd`.
3. Press Ctrl+Z. Choose **Redo**, then **Find**. Type `ef` and press
   Return. Type `!` to replace the match. The result is `abcd!abcd`.
4. Press Tab to reach the next control.

Delivered Command+Left followed by Shift+Command+Right reaches the same
selection as step 1. Home followed by Shift+End also works. This exercise
needs neither mouse reporting nor access to a system clipboard.
With the default GNU screen prefix, type Ctrl+A then `a` to pass one Ctrl+A
to the application. The [portable vectors](../Fixtures/TextEditing.json)
give the input, expected bytes, caret cells and accessible UTF-16 offsets.
See [Terminal input](TERMINAL-INPUT.md) for byte traces, the keyboard
inspector, SSH, multiplexers and forwarding profiles.

## Author a composer

```swift
import SwiftTUIViews

struct Composer: View {
  @State private var draft = ""
  @State private var selection: TextEditorSelection? = nil
  let send: @MainActor @Sendable (String) -> Void

  var body: some View {
    TextEditorReader { actions in
      VStack {
        TextEditor(text: $draft, selection: $selection)
          .textEditingKeymap(
            .automatic
              .binding(.return, modifiers: .command, to: .submit)
              .binding(.return, modifiers: .ctrl, to: .submit)
              .binding(.character("k"), modifiers: .ctrl, to: .passThrough)
          )
          .onSubmit { send(draft) }

        HStack {
          Button("Edit") { actions.perform(.editMenu) }
          Button("Insert Newline") { actions.perform(.insertNewline) }
          Button("Send") { send(draft) }
        }
      }
    }
  }
}
```

Return normally inserts a newline in an editor and submits a field.
A composer can bind plain Return to `.submit`. Keep the two buttons for
keyboards that deliver the same byte for Return and Shift+Return. A submit
binding with no enclosing `.onSubmit` consumes the key and records a debug
diagnostic. IME acceptance, pasted line breaks and programmatic changes do
not invoke submit.

`TextEditorReader` gives the toolbar access to the last focused nonsecure
editor within the reader. `canPerform(_:)` checks the current target and
`perform(_:)` returns `.changed`, `.consumed`, `.pending` or `.unavailable`.
The proxy reports `.unavailable` for `.passThrough`, which applies only to
key routing. Inspect `commands`, `name(for:)` and `shortcuts(for:)` for help.
The editor omits shortcut labels until it knows the input source. Offer a
button such as **Edit** in the meantime. Moving to a toolbar keeps the target.
Focusing another editor, replacing the document, removing the control or
blocking it with a modal prevents a stale action.

Use `.onTextEditorBoundary` for application-owned draft recall. It receives
`.upAtFirstRow` or `.downAtLastRow` on an unmodified vertical arrow with a
collapsed selection. Return `.handled` when the application recalls a draft.
The editor measures the actual inner width, including the effects of a
custom `TextEditorStyle`. Place `configuration.editorContent` once in that style.

## Keys and conventions

`.automatic` resolves each key's source. TTYs use `.terminal` across SSH
and multiplexers. Windows console records use `.desktop`. A browser supplies
its local convention. An unknown browser gets desktop shortcuts plus delivered
Command aliases. A subtree can select a map explicitly. The closest map wins.

| Action | Terminal | Apple | Desktop |
| --- | --- | --- | --- |
| Move by character or row | Arrows, Ctrl+B/F and Ctrl+P/N | Same | Arrows |
| Displayed row edges | Command+Left/Right, Home/End, Ctrl+A/E | Command+Left/Right | Home/End |
| Document edges | Command+Up/Down or Ctrl+Home/End | Command+Up/Down | Ctrl+Home/End |
| Words | Alt+Left/Right, Alt+B/F, Ctrl+Left/Right | Option+Left/Right | Ctrl+Left/Right |
| Paragraphs | Alt or Ctrl with Up/Down | Option+Up/Down, Ctrl+A/E | Ctrl+Up/Down |
| Move a page | Page Up/Down | Option+Page Up/Down | Page Up/Down |
| Select all | Alt+A or Command+A | Command+A | Ctrl+A |
| Copy, cut, paste | Ctrl or Command with C/X/V | Command+C/X/V | Ctrl+C/X/V |
| Undo, redo | Ctrl+Z, Ctrl+Shift+Z or Command equivalents | Command+Z, Command+Shift+Z | Ctrl+Z, Ctrl+Y or Ctrl+Shift+Z |
| Kill to paragraph start/end, yank | Ctrl+U/K, Ctrl+Y | Same | Edit menu |
| Delete a word | Alt or Ctrl with Backspace/Delete, Ctrl+W, Alt+D | Option+Backspace/Delete | Ctrl+Backspace/Delete |
| Delete to row start/end | Command+Backspace/Delete | Same | Edit menu |
| Transpose, open line | Ctrl+T, Ctrl+O | Same | Edit menu |
| Find, next, previous | Command+F/G/Shift+G | Same | Ctrl+F, F3, Shift+F3 |
| Replace | Option+Command+F | Same | Ctrl+H |
| Complete | Alt+/ | Option+Escape, Edit menu in browsers | Ctrl+Space, Edit menu in browsers |
| Selection mode | Ctrl+Space or F2 | Edit menu | Edit menu |
| Focus traversal | Tab and Shift+Tab | Same | Same |

Add Shift to a movement to extend from the fixed anchor. Left or Right
collapses an existing selection toward that side. At the edge of a
single-line field an unmodified horizontal arrow can move directional focus.
Ctrl+Right advances to the
next word start. Alt+Right advances to the end of the current or next word.
Apple Home/End and Page Up/Down scroll without moving the caret. Their
Shift variants select to document edges or by page. The wheel and scroll
commands also leave the selection in place.

Start Selection keeps extending without Shift. Finish Selection keeps the
range. Escape collapses at the active head. Placement, editing and leaving
the editor end the mode. Ctrl+C with a selection consumes the key even
when copying fails. With no selection the terminal's exit binding can win.
An application or host may reserve a shortcut, including Ctrl+K.

In browsers use **Edit → Complete**. The host reserves Option+Escape on
the Apple map and Ctrl+Space on the desktop map. Use **Edit → Replace**
when Ctrl+H opens browser history. The menu omits known reserved shortcuts.
For a sheet containing an editor, Escape closes the Edit menu first. Another
Escape dismisses the sheet if the app allows it.

### Override an exact chord

```swift
let editing = TextEditingKeymap.automatic
  .movement(.arrowLeft, modifiers: .command, to: .lineStart)
  .binding(.character("w"), modifiers: .ctrl, to: .consume)
```

Apply `.textEditingKeymap(editing)` to the control or its container.
`movement` also binds the Shift extension. `binding` changes exactly one
chord. The last definition wins. `removingOverride` restores the base
entry. `.passThrough` lets routing continue, `.consume` handles the key
without editing. `.empty` keeps plain committed text, paste and IME input.
Scoped `.keyCommand` registrations and outer `.onKeyPress` handlers keep
their precedence. Changing the map preserves the editor's history.

### Migrating from earlier releases

| Earlier intent | Current spelling or behavior |
| --- | --- |
| Treat Ctrl as Command | Bind `.command` explicitly. Bind `.ctrl` separately when both are useful. `[.command, .ctrl]` is a third chord. `.superKey` denotes Command. Hyper and Meta are separate. |
| Ctrl+A selects all on a TTY | Use `.classic`, override Ctrl+A, or press Alt+A. A terminal translating Command+Left to Ctrl+A cannot preserve two meanings. |
| Home/End follow hard lines | Use `.movement(.home, to: .lineStart)` and `.movement(.end, to: .lineEnd)`. |
| Disable advanced keyboard reporting | Choose `keyboardReporting: .classic` or `SWIFTTUI_KITTY_KEYBOARD=0`. The editing map stays the same. |
| Maintain an app-owned editing buffer | Bind the string directly, bind selection when needed and delegate commands to `TextEditorActions`. Keep submission and recalled drafts in the app. |

## Source positions and appearance

A `TextEditorSelection` contains a fixed `anchor` and an active `head` in
Swift `Character` offsets, each with its own affinity. Its ordered `range`
is half-open. At the soft wrap after `abcd`, offset 4 with `.upstream`
affinity belongs to the first row. With `.downstream` it belongs to the
next. Typing at either inserts between `d` and `e`. Wrap markers, hidden
spaces and a painted cursor never become extra source characters.

Bind `TextEditorSelection?` to request placements. An external `nil` requests
the end. Out-of-bounds offsets are clamped. Selection-only changes preserve
history and leave focus alone. External text replacement resets history and
takes an accompanying selection or the natural end. Use `.id(documentID)`
when switching documents behind an anonymous binding, especially when
the strings have identical bytes.

`TextEditorOptions` defaults to `.word` wrapping with continuation markers.
Choose `.grapheme` to wrap without markers or `.none` for horizontal scrolling.
`writingDirection` accepts `.automatic`, `.leftToRight` and `.rightToLeft`.
Visual movement follows the displayed runs. Copy preserves source order.
An independent terminal can still choose different glyph widths or shaping.
See [the layout implementation](ARCHITECTURE.md) for the shared cell map.

Set `tab` to `.literal`, `.soft` or `.indent` to edit with Tab. In indentation
mode Shift+Tab outdents. The Edit menu retains focus traversal. `tabWidth`
defaults to four cells. `autoIndent` copies leading whitespace. Insert toggles
overwrite on desktop. Overwrite stays within a line and applies only to typing.

Click to place, Shift-click to extend, double-click to select a word and
triple-click to select a logical line. Drag outside the viewport to scroll.
Dragging selected text moves it in one edit. To copy it, hold Option with
the Apple convention or Ctrl with other conventions as you release the
button. A drop inside the selection is inert. On hosts with a primary
selection, middle-click pastes it independently of the ordinary clipboard.

## History, clipboard and paste

The default history keeps at most 100 transactions and 8 MiB of reversible
UTF-8 slices. Set `historyLimit` or `historyByteLimit` to zero to disable it.
Adjacent typing and same-direction deletions group within 750 ms. A movement,
focus change or other command finishes the group. Undo restores the directed
selection and column. Paste, drag, replacement, indentation and a committed
composition each make one transaction. An edit too large for the budget
clears the unusable chain.

A system cut removes the submitted slice only on confirmation against the
same live target, revision and selection. A send-only terminal write leaves
the selection intact. Choose **Cut Within App** for a recoverable local cut.
The bounded app clipboard belongs to this scene and input connection. A
denied read never silently pastes older app contents.

With bracketed paste, embedded keys are data. On an unframed connection
choose **Paste Literally**, paste the text and press Ctrl+G to review.
Return adds a line during capture. At review choose **Insert** or **Cancel**
and press Return. Escape discards the preview. An unframed control byte can
still imitate a user keystroke. For untrusted input prefer framed paste and
keep plain Return unbound from submission.

## Search and writing tools

Choose **Find**, **Replace** or **Replace All**. The current selection
initially fills the query. Type to replace it or press Ctrl+A then Backspace
to clear it. Ctrl+C toggles case matching and Ctrl+G toggles whole words
while the query is open. Up and Down cycle through matches with wrap
feedback. Return accepts the selected match or
opens the replacement prompt. Escape restores the original location.
Search uses nonoverlapping source ranges. A case-insensitive query such as
“strasse” finds both “Straße” and “STRAẞE”. A single “s” cannot match half
of a folded “ß”. Replace All applies the original ranges in one undo group.

In a browser, use the native paste shortcut in a Find or Edit prompt.
The browser must deliver a paste event. A custom binding that consumes
the shortcut can prevent that event. The prompt receives the text even
when the document is read-only. With a definition or suggestion open,
a paste or IME commit in an editable document dismisses the panel and
inserts at the current selection. Overwrite and smart typing stay off
for that insertion.

**Check Spelling**, **Next Misspelling**, correction, completion, substitution,
word learning, ignoring and lookup are explicit commands. Completion also
uses words in the document. In a long definition, use Up and Down or
Ctrl+P and Ctrl+N to page through the entry. Escape returns to the same
selection. The default English list loads locally on demand.
See [the word list notice](EnglishWords-Notice.txt) for licensing. The
built-in glossary and correction table are small. Missing entries or language
data produce feedback. Install a `TextEditingDictionary` for another locale
or supply a host provider via `.textEditingServices`. The provider receives
the requested token, Character range, revision and locale for the operations
it declares. The editor revalidates the result before showing or accepting it.
Use `TextWordTokenizer.dictionary(_:)` or a custom tokenizer for segmentation.
Load a language resource with `TextEditingDictionary(wordList: contents)`.
Supply one word per line and pass the dictionary and locale to
`TextEditingServices(locale:dictionary:)`. Changing dictionary entries, the
built-in tokenizer settings, locale or supported provider operations clears
existing spelling marks and suggestions. When replacing a custom provider
or tokenizer closure with the same settings, change the editor's
`.id(serviceID)` to start a fresh session. This also resets its undo history.

Terminal apps importing `SwiftTUICLI` can opt into
`.textEditingServices(.system())`. On macOS this uses the current locale
for system spelling, corrections and completion, and the user's active
dictionaries for lookup. Pass `.system(locale: "sv-SE")` for a specific
spelling language. The system receives each requested token or explicit
selection. The other terminal platforms use the portable implementation.
Automatic replacements continue to use the local table.

Smart quotes, smart dashes, sentence capitalization and automatic dictionary
corrections are opt-in. Undoing a rewrite brings back the typed form.
Paste and composition use their explicit replacements.

## Accessible and restricted controls

`.textEditorOptions(.init(isEditable: false))` allows focus, movement,
selection, copy and search. Mutation commands, native writes, drops,
accessibility setters and undo are unavailable. A disabled control cannot
receive focus. Secure inputs withhold source and selection from styles,
the editor proxy, accessibility snapshots and clipboard exports. They have
no undo, search, language services, drag export or text preview.

A browser user can edit a text field supplied through
`accessibilityRepresentation` even when it has no painted cells. Direct
actions such as selection, copy and undo follow the field's usual policy.
An editor with no surface cannot show Edit, Find or suggestion panels.
Use a visible editor when your task needs these panels.

For sequential access start the terminal app with `--reader`. Navigate to
the editor, enter `edit`, then `commands`. Try `do move.rowStart`,
`do startSelection`, `do move.rowEnd` and `read`. Use `cancel` to leave the
document untouched, or `save` to apply the draft through the current target.
The draft has its own history and local clipboard. Use `do toggleOverwrite`
to switch how `insert TEXT` treats the graphemes after a collapsed caret.
Overwrite stops at the end of the logical line. Paste still inserts at the
selection. See
[Accessibility](ACCESSIBILITY.md) for coordinates, action policy and limits.
