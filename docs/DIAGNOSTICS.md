# Where reports go

SwiftTUI repairs a mistake that it can survive and reports it. The report is a
`RuntimeIssue`. This page says where each host sends it, what a report holds
and which switches help to find its cause.

No report goes to the terminal that an application draws on.

## Destinations

Each destination in the second column is a public `RuntimeIssueSink`. Its
documentation comment states the destination too.

| Host | Default sink | Where to look |
| --- | --- | --- |
| Terminal, with reader mode and attached scenes | `.runLog` | The run log, and standard error when it is not a terminal that the application draws on. |
| `RenderOnce` | `.runLog` | The run log and standard error. |
| Web host, and the browser companion of a terminal application | `.runLog` and the browser | The run log and the console of the page. The page itself shows the issue when the application is a debug build. |
| Browser (WASI) | The browser | The console of the page. The page itself shows the issue when the application is a debug build. |
| SwiftUI host | `.unifiedLog` | The unified log, subsystem `sh.swifttui`. |
| Android | `.logcat` | `adb logcat -s SwiftTUI` |
| `RunLoopTestHarness` and `ViewTestRenderer` | `RuntimeIssueCollector` | The test, which fails on an issue that it did not declare. |

A `RunLoop` or a `HostedSceneSession` that names no sink reports to `.runLog`.

## The run log

The run log belongs to the process and not to a scene. A part of the framework
that runs before a scene exists, such as the listener of the web host, reports
there too.

```text
/tmp/swifttui/<binary>/<date>-<process ID>.log
/tmp/swifttui/<binary>/latest.log
```

- `latest.log` is a link to the newest run. Follow a program as it runs with
  `tail -F /tmp/swifttui/<binary>/latest.log`.
- The file is created at the first report. A run without a report leaves
  nothing.
- Only its user can read the file. The two directories belong to the user who
  ran an app first, and no other user can write to them, because scene discovery
  keeps its sockets there. For another user of the machine the log cannot be
  written. The line at the end of a debug build says so, and a redirected
  standard error still receives each report.
- Windows uses the temporary directory instead of `/tmp`, and so does Android.
  WASI has no files at a path, so its run log is standard error, which the
  browser writes to the console.
- A debug build writes one line to standard error at the end when application
  code raised an issue. The line holds the count and the path of the log. A
  release build writes nothing there.

Each line begins with the time, in UTC:

```text
2026-12-11T10:15:30.123Z SwiftTUI runtime warning [identity.duplicateEntity] from app at …
```

## What a report holds

| Field | Meaning |
| --- | --- |
| `code` | The stable name of the issue. `RuntimeIssue.Code` lists the names. |
| `origin` | Who caused it: `app`, `terminal`, `host`, `system` or `framework`. |
| `identity`, `viewType` | The view, and the type whose `body` made the value. |
| `reason` | Which of the cases of the code it is, when the code has more than one. |
| `detail` | What the first occurrence held, such as an `errno`. It is escaped, and cut to 256 bytes. |

An issue is reported once for each code, reason and view. Later occurrences are
counted, and the log gets the counts at the end of the session.

## Switches for development

| Switch | Effect |
| --- | --- |
| `--debug`, `SWIFTTUI_DEBUG=1` | Creates the run log at launch with a header: the binary, the framework version, the configuration, the terminal and its capabilities. Writes the debug bundle into the directory of the run, `/tmp/swifttui/<binary>/<date>-<process ID>/`. |
| `SWIFTTUI_DEBUG_DIR=<directory>` | Writes the debug bundle there. |
| `SWIFTTUI_TRACE=issue-trap` | Stops the process where application code raises an issue, so that a debugger shows the call. The run log gets the issue first. |
| `SWIFTTUI_TRACE=<names>` | Turns on traces. The names are `frames`, `frame-diagnostics`, `memo`, `reuse`, `inval`, `soundness`, `publication` and `cutoff`, separated by commas. `memo` and `soundness` accept a sampling rate, as in `memo@256`. |

A trace goes to the file that its own `SWIFTTUI_*_FILE` variable names, else to
the debug bundle, else to the directory of the run. `frames` writes
`frames.tsv`, ten columns for each frame. `frame-diagnostics` writes
`frame-diagnostics.tsv`, the wide table.

The `SWIFTTUI_*` variables are [outside the compatibility
promise](COMPATIBILITY.md).

## Tests

`RunLoopTestHarness` and `ViewTestRenderer` fail a test on an issue that the
test did not declare. Declare an issue with the `expecting` parameter:

```swift
let harness = try RunLoopTestHarness(
  size: CellSize(width: 20, height: 4), expecting: [.Identity.duplicateEntity]
) {
  RowsWithTheSameID()
}
```

A test that builds a run loop or a hosted session itself can pass the `sink` of
a `RuntimeIssueCollector`. Otherwise its issues go to the run log.
