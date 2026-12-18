#!/usr/bin/env python3
"""Require a marker at each error that the code goes on after.

A `try?`, and a `catch` that does not throw, hide an error from the caller. The
rule for errors asks that somebody learns of it, or that nobody needs to. So each
one says which, in a comment on its line, directly above it, or at the start of
the body of the `catch`:

    // recovery-ok: the client is gone, and it closed its own terminal.
    // recovery-reported: terminal.restoreFailed

`recovery-ok` needs a reason. `recovery-reported` needs the code of a
`RuntimeIssue` that Sources/SwiftTUIGraph/Diagnostics/RuntimeIssueCode.swift
declares. The check reads Sources and Platforms. It does not read tests, Tools or
Vendor.

Usage: Scripts/check_recovery_markers.py [--self-test|--count]
"""
import re
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
from swift_source import closing, code_only, library_files, line_of, repository_root  # noqa: E402

CODES = "Sources/SwiftTUIGraph/Diagnostics/RuntimeIssueCode.swift"
SITE = re.compile(r"\btry\s*\?|\bcatch\b")
MARKER = re.compile(r"//.*?\brecovery-(ok|reported):[ \t]*(.*)")


def rethrows(code, place):
    opening = code.find("{", place)
    return opening >= 0 and re.search(r"\bthrow\b", code[opening:closing(code, opening)])


def comment_above(lines, index):
    found = []
    while index > 0 and lines[index - 1].lstrip().startswith("//"):
        index -= 1
        found.insert(0, lines[index])
    return found


def comment_below(lines, index):
    found = []
    while index + 1 < len(lines) and lines[index + 1].lstrip().startswith("//"):
        index += 1
        found.append(lines[index])
    return found


def sites(text):
    """Each recovery in `text`: its line, what it is, and the comments beside it."""
    code = code_only(text)
    lines = text.splitlines()
    for match in SITE.finditer(code):
        catches = match.group() == "catch"
        if catches and rethrows(code, match.start()):
            continue
        index = line_of(text, match.start()) - 1
        beside = comment_above(lines, index) + [lines[index]]
        if catches:
            opening = code.find("{", match.start())
            beside += comment_below(lines, line_of(text, opening) - 1)
        yield index + 1, "catch" if catches else "try?", beside


def problem(beside, codes):
    """What is wrong with the marker of a site, or `None`."""
    markers = [marker for marker in map(MARKER.search, beside) if marker]
    if not markers:
        return "has no recovery marker"
    for marker in markers:
        kind, rest = marker.groups()
        if kind == "ok" and not rest.strip():
            return "has a recovery-ok marker without a reason"
        if kind == "reported":
            named = re.findall(r"[a-z][A-Za-z]*\.[A-Za-z][A-Za-z.]*[A-Za-z]", rest)
            if not named:
                return "has a recovery-reported marker without an issue code"
            unknown = [name for name in named[:1] if name not in codes]
            if unknown:
                return f"names the issue code {unknown[0]}, which {CODES} does not declare"
    return None


def check(root):
    codes = set(re.findall(r'Code\(rawValue: "([^"]+)"\)', (root / CODES).read_text())) if (root / CODES).is_file() else set()
    count = 0
    problems = []
    for path in library_files(root):
        for line, what, beside in sites(path.read_text()):
            count += 1
            found = problem(beside, codes)
            if found:
                problems.append(f"{path.relative_to(root)}:{line}: {what} {found}")
    return count, problems


SELF_TEST = [
    ("let a = try? b()\n", "has no recovery marker"),
    ("// recovery-ok: b has no other answer\nlet a = try? b()\n", None),
    ("let a = try? b()  // recovery-ok: cancelled\n", None),
    ("// recovery-ok:\nlet a = try? b()\n", "without a reason"),
    ("// recovery-reported: test.known\nlet a = try? b()\n", None),
    ("// recovery-reported: test.unknown\nlet a = try? b()\n", "test.unknown"),
    ("// recovery-reported: later\nlet a = try? b()\n", "without an issue code"),
    ("// recovery-ok: far away\nlet c = 1\nlet a = try? b()\n", "has no recovery marker"),
    ("do { try b() } catch {\n  // recovery-ok: cleanup\n  c()\n}\n", None),
    ("do { try b() } catch {\n  c()\n}\n", "has no recovery marker"),
    ("do { try b() } catch is Cancelled {\n  return\n} catch {\n  throw c\n}\n", "has no recovery"),
    ("do { try b() } catch {\n  c()\n  throw error\n}\n", "clean"),
    ('// a comment with try? b()\nlet a = "try? b() catch { }"\nlet c = try b()\n', "clean"),
    ('let a = """\n  \\(d { try? b() }) catch\n  """\n', "has no recovery marker"),
]


def self_test():
    for number, (source, expected) in enumerate(SELF_TEST):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / ".build/checkout"
            for name, text in {
                CODES: 'static let known = Code(rawValue: "test.known")\n',
                "Platforms/One/Sources/A.swift": source,
                "Platforms/One/Tests/B.swift": "let a = try? b()\n",
            }.items():
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(text)
            count, problems = check(root)
        if expected == "clean":
            passed = count == 0
        elif expected is None:
            passed = count == 1 and not problems
        else:
            passed = count == 1 and len(problems) == 1 and expected in problems[0]
        if not passed:
            sys.exit(f"self-test {number} failed: {source!r} gave {count} sites and {problems}")
    print(f"[recovery_markers] self-test: {len(SELF_TEST)} cases passed")


def main(arguments):
    if arguments == ["--self-test"]:
        return self_test()
    if arguments not in ([], ["--count"]):
        sys.exit(__doc__)
    count, problems = check(repository_root())
    if arguments:
        return print(count)
    if problems:
        sys.exit(
            "\n".join(problems)
            + f"\n\n{len(problems)} of {count} recoveries need a marker. "
            "Scripts/check_recovery_markers.py says how to write one."
        )
    print(f"[recovery_markers] {count} recoveries have a marker")


if __name__ == "__main__":
    main(sys.argv[1:])
