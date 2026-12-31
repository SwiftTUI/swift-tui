# Rules

This page lists the rules that this repository enforces. Each entry gives the
rule, the reason for it, and the gate that refuses a violation. Where no
commit, document or decision gives a reason, the entry says so.

`Scripts/check_repo_policy_phase.sh` runs the policy checks, which need no
build. The repository gate, `bun run test`, runs them too, and adds the rest. An
entry says so when its gate needs a build. "Also at the commit" means that a
hook in `prek.toml` runs the gate too.

A gate that permits an exception keeps it in a list, with a reason for each
row. The lists are exact: a row that excuses nothing fails the gate.

## Dependencies and layers

### No Foundation in the library layers

**Rule.** These sources do not import Foundation: Primitives, Graph, Core,
Views, Runtime, AnimatedImage, the `SwiftTUI` convenience layer, the WASI
runner targets, and the two vendored Figlet library targets.

**Reason.** There are two. First, a WASI app is one WebAssembly binary that a
browser downloads. One Foundation call on its path takes the smallest app from
20.3 MB to 61.7 MB, or from 4.2 MB to 15.0 MB with Brotli. An import without a
call adds nothing to the binary, but the import is what a compiler can check.
Second, Foundation carries baggage that the framework does not want.

**Gate.** `Scripts/check_foundation_imports.sh` reads the sources, also at the
commit.
`Scripts/check_foundation_free_layers.sh` reads the module traces of a build,
so it also finds Foundation that arrives through a dependency. Its header holds
the measurement.

### The graph names no render type

**Rule.** `SwiftTUIGraph` depends on `SwiftTUIPrimitives` only. It does not name
a type of the render engine or a phase product.

**Reason.** The hardest bugs of this framework are at the seams of
reconciliation. Without a boundary, a repair in the engine can add a render
dependency and nobody sees it. With the boundary, the compiler refuses it. The
engine is also built and tested without the raster code.

**Gate.** The compiler, because the manifest gives the target no other
dependency. `Scripts/check_graph_render_layering.sh` holds the same boundary
without a toolchain, and its message names it.

### Hosts depend on the runtime, not on the convenience product

**Rule.** `SwiftTUIRuntime` depends on no host and on no runner. A host product
depends on `SwiftTUIRuntime`, and not on `SwiftTUI`. `SwiftTUI` gets its
terminal launch and its web host through `SwiftTUIWebHostCLI`. Browser
resources are in `Platforms/WebHost/` only.

**Reason.** An app must not pay for a host that it does not use. The decision
records 0007, 0016 and 0017 gave this reason. The repository keeps them only in
its history.

**Gate.** `Scripts/check_webhost_package_boundary.sh` and
`Scripts/check_repository_split_boundary.sh`.

### A platform gate names the platform

**Rule.** A module that a target depends on only for some platforms is gated in
source with `#if os(…)`, in the same words as the manifest. It is not gated with
`canImport`.

**Reason.** SwiftPM can still build such a module, empty, on a platform that the
manifest leaves out: one other target that depends on it without a condition is
enough. The module file in the shared build directory then makes `canImport`
true, and code that the platform cannot support is compiled.

**Gate.** `Scripts/check_platform_conditional_import_gates.sh`. It takes the
module names from `Package.swift`.

### Every vendored target has our prefix

**Rule.** The targets under `Vendor/` are named `SwiftTUIVendor…`.

**Reason.** SwiftPM wants each target name once in the whole package graph. See
[Vendored target naming](ARCHITECTURE.md#vendored-target-naming) for the
collision that a consumer gets without the prefix.

**Gate.** None. A new vendored target with its upstream name is found only when
a consumer meets the collision.

## Concurrency and memory

### No escape hatch from the safety checks

**Rule.** No source uses `@unchecked Sendable`, `nonisolated(unsafe)` or
`@safe`. Use actor isolation, a `Sendable` constraint, or a primitive of the
`Synchronization` module.

**Reason.** `@unchecked Sendable` is an anti-pattern, and it is easy to get
wrong. The compiler stops looking exactly where a mistake is a data race. The
other two attributes turn off a check in the same way.

**Gate.** `Scripts/check_concurrency_safety_policies.sh`, also at the commit.
This repository has no exceptions, except in the crash signal handler, which can
take no lock. `swift-tui-core` has one more, `ExecutorConfined`, which checks its
executor on each read.

### No bare main-thread test

**Rule.** Code does not ask `Thread.isMainThread` without a comment
`thread-ismain-ok:` that gives the reason.

**Reason.** The answer does not say whether code is isolated to the main actor.
On Linux it is false for code that runs on the main actor.

**Gate.** `Scripts/check_main_thread_usage.sh`, also at the commit.

### A tree walker of the frame tail does not recurse

**Rule.** A function that walks a tree of unbounded depth in the frame tail uses
a work stack on the heap. A tree type there writes its own `==`. A call that
recurses to a fixed depth carries a comment `// recursion-allowed:` with the
reason.

**Reason.** The frame tail runs on a pool thread, whose stack is small. A
recursive walk overflows it in a release build only, and only for some trees,
and the crash names no cause. Two such overflows were shipped before this rule.
The `==` that the compiler writes is recursive too.

**Gate.** `Scripts/check_tree_walker_recursion.sh` and
`Scripts/check_layout_work_stack_guardrails.sh`.
`FrameTailWalkerStackSafetyTests` is the proof: it walks deep trees on a small
stack.

## Public surface

### The public surface changes on purpose

**Rule.** A change of the public or `@_spi` surface changes the recorded
baseline in the same commit.

**Reason.** No reason is on record. [COMPATIBILITY.md](COMPATIBILITY.md) says
what the surface promises, and the baseline makes a change of it visible in
review.

**Gate.** `Scripts/generate_public_api_inventory.sh` with `--check`. It needs a
build.

### A view is a body, and nothing else

**Rule.** The public `View` protocol requires `body` only, and its body is a
`@ViewBuilder` on the isolation of its session. The types that carry a frame through its
phases stay `package`. A style is a protocol that an app can conform to, not an
enum.

**Reason.** [PUBLIC-API.md](PUBLIC-API.md) gives the policy. No separate reason
is on record for each part of it.

**Gate.** `Scripts/check_public_surface_policies.sh`, also at the commit.

### `AnyView` is an escape hatch

**Rule.** An API takes a typed `@ViewBuilder` closure. No public signature has
`[AnyView]`, `[AnyScene]`, or a builder that returns `AnyView`. A stored
`AnyView` carries a comment `AnyView policy:` that says why a typed value does
not serve. Content that is kept for a later evaluation goes through
`scopedAnyView(...)`.

**Reason.** An erased type can hide the structure from which state, lifecycle
and reuse take their identity. Content that is evaluated later also needs the
dynamic-property scope of the place where it was written.

**Gate.** `Scripts/check_public_surface_policies.sh`. See
[AnyView policy](PUBLIC-API.md#anyview-policy).

### An authored type is a value type

**Rule.** A type that conforms to `View`, `ViewModifier`, `DynamicProperty`,
`Transition`, `Scene`, `App`, `ButtonStyle`, `PickerStyle`, `TextFieldStyle` or
`TabViewStyle` is a struct or an enum.

**Reason.** A state pass writes the owner of each `@State` into the private copy
of the container that one body evaluation uses. A class instance that is mounted
at two places is shared memory, so it has no such copy, and its state has two
owners.

**Gate.** The compiler: an unavailable overload refuses a class.
`Scripts/check_value_type_invariant.sh` proves that it does, and needs a build.

### An app gets its entry point in one way

**Rule.** An app that imports `SwiftTUI` gets its entry point from `@main`. An
app on one host product calls the runner of that product. A name that has two
overloads keeps the choice that existing code relies on.

**Reason.** Which `main()` or which overload the compiler takes depends on what
a file imports. Before this rule four products declared an `App.main()`, and the
import list of a file decided which one ran. Only a build from outside the
package shows the choice.

**Gate.** `Scripts/check_entry_point_consumers.sh`,
`Scripts/check_public_import_consumers.sh`,
`Scripts/check_transition_overloads.sh` and
`Scripts/check_transition_consumer.sh`. They need a build.

### Two publication paths document the same modules

**Rule.** The website and the Swift Package Index build the reference of the
same targets.

**Reason.** No reason is on record.

**Gate.** `Scripts/check_docc_coverage.sh`.

## Names and state

### The two names of a node have two types

**Rule.** The name that a node was made with is an `Identity`. The name that the
resolved tree gives it is a `ResolvedIdentity`. They are not compared.

**Reason.** The two names differ after some moves of the tree. A comparison of
one with the other compiled, meant nothing, and once gave a soundness oracle 13
false findings on a healthy graph.

**Gate.** `Scripts/check_resolved_identity_type.sh`. It needs a build.

### A modifier wraps on every frame or on none

**Rule.** A modifier does not choose between wrapping its content in a node and
leaving it bare because of a value.

**Reason.** The node is a part of the identity of the content. When the choice
changes, the content gets a new identity and loses its state. See
[The four ways that a modifier acts](ARCHITECTURE.md#the-four-ways-that-a-modifier-acts).

**Gate.** None. `ContextEditingModifierTotalityTests` holds a related rule: a
modifier that edits the context of its content says so.

### One registry of environment variables

**Rule.** A product source names a `SWIFTTUI_…` variable only through
`SwiftTUIEnvironmentVariable`.

**Reason.** There were 79 names in many files and several grammars for a
Boolean. A bundle for a bug report could list only the 17 that had a registry.

**Gate.** `Scripts/check_environment_variables.py`.

### A Swift file has a unique name

**Rule.** Two Swift files under `Sources/`, `Platforms/` or `Tests/` do not have
the same name. Upper and lower case count as the same.

**Reason.** Documents, reviews and coverage reports cite a file by its name.

**Gate.** `Scripts/check_unique_basenames.py`. `main.swift` is exempt, because
the compiler gives that name its meaning.

### A retired name does not come back

**Rule.** A rename adds one row to `Scripts/data/renamed_terms.tsv`. The old
name is then refused in every file except changelogs and vendored sources.

**Reason.** A rename decays without a check, and one that reaches several
repositories needs one source of truth.

**Gate.** `Scripts/renamed_terms.py` with `check`.

## Errors

### An error stops the process, is thrown, or is reported

**Rule.** There are three answers to an error, and the cause decides which.

- *Trap.* Only a broken invariant of SwiftTUI stops the process, or a counter
  that runs out, or a program that embeds SwiftTUI and sets it up wrongly. A
  read that must give a value where none can be made stops it too: the `body`
  of a primitive view, `@Environment` for a model that no view provides, and a
  class used as a view. A trap that states a mistake of somebody else is a
  `fatalError`, because a release build drops the message of a `precondition`.
- *Throw.* A call throws when its caller can act on the failure. A type that
  draws nothing by itself throws for a value that it cannot hold, such as a
  color profile or a frame of an animated image.
- *Repair or recover, and report.* All other errors. An application that passes
  a wrong argument gets a repaired value and goes on. Input that has no meaning
  is dropped. A failed output, read or file is survived. Each of these raises a
  `RuntimeIssue`, and `RuntimeIssue.Code` names it.

A value type keeps what it got, because its initializer has no place to report
to. The first code with a context reports it: a gesture where it attaches, an
animator in its body, a style where it is drawn. So a value that nobody uses is
not reported. A parser at a boundary returns the reason for what it drops, and
its owner reports it. The detail of an issue never holds text that a user typed,
pasted or copied, a URL or a token.

Code that goes on after an error says why, in a comment at that place:
`recovery-reported:` with the code of the issue, or `recovery-ok:` with the
reason that nothing is lost.

**Reason.** An argument that a program computes can be wrong for one frame. A
crash for it costs the user the session and the state of the terminal. A repair
without a report hides the mistake from the author, who sees only a wrong
picture. SwiftTUI had both: 49 traps that an argument could reach, and about 170
recoveries that left no record.

**Gate.** `Scripts/check_recovery_markers.py` refuses a `try?`, or a `catch` that
goes on, without a marker. `Scripts/check_trap_sites.py` compares each trap with
its row in `Scripts/data/trap_site_ledger.txt`. A row has a class, and no class
exists for an argument of an application. Both run also at the commit, and both
have a self-test. Neither can see an implicit trap, such as an index out of
range, or a `guard` that returns `nil` without a report. So each repaired
argument has a test that passes the bad value and reads the issue.

## Tests

### A test waits for a signal, not for time

**Rule.** A test does not sleep and does not wait with a timeout where a signal
exists.

**Reason.** A wait for time passes on a fast machine and fails on a loaded one.

**Gate.** `Scripts/check_test_sync_policies.sh`. It counts such waits against
`Scripts/data/test-sync-policy-baseline.txt`, and the count can only go down.

### A subscript follows a `#require`

**Rule.** A test that reads `rows[2]` first checks the count with
`try #require`, not with `#expect`.

**Reason.** `#expect` records a failure and continues. The subscript then traps,
the process ends, and the log loses the failure and every test that had not run.

**Gate.** `Scripts/check_expectation_subscripts.py`. The places that were there
before are in `Scripts/data/expectation_subscripts.tsv`.

### The runtime tests run one at a time

**Rule.** The runtime lane runs its tests serially.

**Reason.** When the lane stalls, its log then names one test, and not the
hundred that were in flight. Two earlier switches for serial execution did
nothing while their step stayed green, so the gate measures how many tests are
in flight.

**Gate.** `Scripts/check_serialized_execution.sh` reads the log of the run.

### A gate runs the tests that it claims to run

**Rule.** Every test target of `Package.swift` is in the gate. Every test source
has an owner in `Scripts/data/test-ownership.json`. A launch that selects no
test fails. A gate does not run while a variable that records goldens or
fixtures is set.

**Reason.** SwiftPM reports success when a filter selects nothing, so a suite
that was renamed leaves its step green. A test that records its golden and then
compares with it passes whatever the code does.

**Gate.** `Scripts/check_root_test_target_coverage.sh`,
`Scripts/source_inventory.py` with `--check-ownership`,
`Scripts/check_run_selected_tests.test.ts` and
`Scripts/check_fixture_recording.test.ts`. See
[TEST-OWNERSHIP.md](TEST-OWNERSHIP.md).

### The matrix of rendered-text goldens is complete

**Rule.** Each directory of goldens holds one file for each terminal
configuration that the tests support, and no other file.

**Reason.** No reason is on record.

**Gate.** `Scripts/check_rendered_text_fixture_matrix.sh`.

## Documents and contracts

### A document says what the code does

**Rule.** A document cites a symbol or a file, not a line number. What it cites
exists. A comment in a Swift source names files that exist, also without a line
number. A claim that was corrected does not come back.

**Reason.** Documents and comments were written for an earlier state of the code,
and no check compared them with it. A line number is wrong after the next change of the
file.

**Gate.** `Scripts/check_doc_cited_paths.sh`. Corrected claims are in
`Scripts/data/retired_claims.tsv`, and names of other projects are in
`Scripts/data/doc_external_symbols.txt`. The gate does not read the comments of
the tests, because many of them cite documents that were deleted.
`Scripts/check_soundness_oracle_map.sh` compares
[SOUNDNESS-ORACLES.md](SOUNDNESS-ORACLES.md) with the probes in the source.

### The contract kit is the contract

**Rule.** The generated files of the client contract kit agree with the schema,
the grammar and the native header.

**Reason.** Clients in other languages are built from the kit and not from the
Swift source. [COMPATIBILITY.md](COMPATIBILITY.md) says what it promises them.

**Gate.** `Scripts/check_client_contracts.py`.

## Commits and automation

### No AI author in a commit message

**Rule.** A commit message has no trailer that names an AI tool as an author.

**Reason.** A tool has no responsibility for the code. The author is the person
who commits it. Commit `9c63bbe5d` gives the reason in full.

**Gate.** The hook `no-ai-coauthors`, at the commit.

### A third-party action is pinned

**Rule.** A workflow names an action of a third party with a full commit hash.

**Reason.** The commit gives no reason beyond its title: the revision must be
immutable. A tag can be moved to other code.

**Gate.** `Scripts/check_action_pins.ts`.

### A hook is also a gate

**Rule.** Each policy hook in `prek.toml` is also a step of the policy phase.
The formatter is the one exception, because it rewrites staged files.

**Reason.** A hook runs only in a checkout where somebody installed it.

**Gate.** `Scripts/check_policy_hook_coverage.ts`.
