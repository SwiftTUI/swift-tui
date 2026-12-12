#!/usr/bin/env python3
"""Keep a ledger of each place where the code stops the process on purpose.

An application must not be able to stop the process with a wrong argument. The
rule for errors repairs the value and reports an issue. So each `fatalError`,
`precondition`, `preconditionFailure`, `assert`, `assertionFailure` and `try!` in
Sources and Platforms has a row in Scripts/data/trap_site_ledger.txt,
and the row says who can reach it:

    invariant       Only a defect of SwiftTUI.
    exhaustion      A counter that runs out.
    host-setup      The program that embeds SwiftTUI, or a test harness, which
                    uses an SPI wrongly.
    primitive-body  The `body` of a primitive view. Its type is `Never`.
    no-value-exists A read that must give a value where none can be made.
    literal         A `try!` whose argument is a constant in the source.

There is no class for an argument of an application. A row of the classes
`host-setup`, `primitive-body` and `no-value-exists` must be a `fatalError`,
because a release build keeps its message and drops that of a precondition.

A row is a class, a path, a kind of call, and the text of the call, with tabs
between them. It has no line number, so code that moves in its file leaves the
row correct. Two equal calls in one file are two rows. The check does not read
tests, Tools or Vendor, and it cannot see an implicit trap, such as an index.

Usage: Scripts/check_trap_sites.py [--self-test|--print|--count]

`--print` writes the ledger of the current sources: it keeps the class of each
row that still has a site, and writes `?` for a new one.
"""
import re
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
from swift_source import closing, code_only, library_files, repository_root  # noqa: E402

LEDGER = "Scripts/data/trap_site_ledger.txt"
CLASSES = (
    "invariant",
    "exhaustion",
    "host-setup",
    "primitive-body",
    "no-value-exists",
    "literal",
)
NEEDS_FATAL_ERROR = {"host-setup", "primitive-body", "no-value-exists"}
SITE = re.compile(
    r"(?<![\w.])(?:(fatalError|preconditionFailure|precondition|assertionFailure|assert)"
    r"\s*\(|(try)\s*!)"
)
LONGEST_CALL = 160


def sites(text):
    """The kind and the text of each trap in `text`."""
    code = code_only(text)
    for match in SITE.finditer(code):
        line_start = code.rfind("\n", 0, match.start()) + 1
        if re.search(r"\bfunc\s+$", code[line_start : match.start()]):
            continue
        if match.group(1):
            opening = match.end() - 1
            call = text[opening + 1 : closing(code, opening)]
            kind = match.group(1)
        else:
            stop = code.find("\n", match.end())
            call = text[match.end() : stop if stop >= 0 else len(text)]
            kind = "try!"
        yield kind, " ".join(call.split())[:LONGEST_CALL].rstrip()


def current(root):
    found = Counter()
    for path in library_files(root):
        name = path.relative_to(root).as_posix()
        found.update((name, kind, call) for kind, call in sites(path.read_text()))
    return found


def read_ledger(text):
    """The classes of each site in the ledger, and what is wrong with its rows."""
    classes = defaultdict(list)
    problems = []
    for number, line in enumerate(text.splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        fields = line.split("\t")
        if len(fields) != 4:
            problems.append(f"{LEDGER}:{number}: needs 4 fields with a tab between them")
            continue
        name, path, kind, call = fields
        if name not in CLASSES:
            problems.append(f"{LEDGER}:{number}: {name!r} is not a class")
        elif name in NEEDS_FATAL_ERROR and kind != "fatalError":
            problems.append(f"{LEDGER}:{number}: a {name} trap must be a fatalError")
        elif (name == "literal") != (kind == "try!"):
            problems.append(f"{LEDGER}:{number}: a try! is a literal, and a literal is a try!")
        classes[(path, kind, call)].append(name)
    return classes, problems


def shown(site):
    path, kind, call = site
    return f"{path}: {kind}" + (f" {call}" if kind == "try!" else f"({call})")


def check(root):
    classes, problems = read_ledger((root / LEDGER).read_text())
    found = current(root)
    for site in sorted(set(found) | set(classes)):
        missing = found[site] - len(classes[site])
        if missing > 0:
            problems.append(f"{shown(site)} has no row in {LEDGER}")
        elif missing < 0:
            problems.append(f"{LEDGER} has a row without a site: {shown(site)}")
    return sum(found.values()), problems


def print_ledger(root):
    text = (root / LEDGER).read_text() if (root / LEDGER).exists() else ""
    for line in text.splitlines():
        if line.startswith("#"):
            print(line)
    classes, _ = read_ledger(text)
    for site, count in sorted(current(root).items()):
        names = (classes[site] + ["?"] * count)[:count]
        for name in names:
            print("\t".join((name, *site)))


ROW = "invariant\tSources/A.swift\tprecondition\tcount > 0"
SELF_TEST = [
    ("precondition(count > 0)\n", ROW, None),
    ("\n\n  precondition(\n    count > 0)\n", ROW, None),
    ("precondition(count > 1)\n", ROW, "has no row"),
    ("precondition(count > 1)\n", ROW, "a row without a site"),
    ("precondition(count > 0)\nprecondition(count > 0)\n", ROW, "has no row"),
    ("precondition(count > 0)\nprecondition(count > 0)\n", ROW + "\n" + ROW, None),
    ("let a = 1\n", ROW, "a row without a site"),
    ("precondition(count > 0)\n", ROW.replace("invariant", "author"), "is not a class"),
    ("precondition(count > 0)\n", ROW.replace("invariant", "host-setup"), "must be a fatalError"),
    ("precondition(count > 0)\n", ROW.replace("\t", " "), "needs 4 fields"),
    ('fatalError("no (model)")\n', 'host-setup\tSources/A.swift\tfatalError\t"no (model)"', None),
    ('let a = try! b("x")\n', 'literal\tSources/A.swift\ttry!\tb("x")', None),
    ('let a = try! b("x")\n', 'invariant\tSources/A.swift\ttry!\tb("x")', "is a literal"),
    ('// precondition(a)\nlet a = "assert(b)"\nx.assert(1)\nfunc assert(_ a: Int) {}\n', "", None),
    ('let a = "\\(b { fatalError() })"\n', "invariant\tSources/A.swift\tfatalError\t", None),
]


def self_test():
    for number, (source, ledger, expected) in enumerate(SELF_TEST):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / ".build/checkout"
            for name, text in {
                LEDGER: "# a comment\n" + ledger + "\n",
                "Sources/A.swift": source,
                "Platforms/One/Tests/B.swift": "fatalError()\n",
            }.items():
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(text)
            _, problems = check(root)
        passed = not problems if expected is None else any(expected in one for one in problems)
        if not passed:
            sys.exit(f"self-test {number} failed: {source!r} with {ledger!r} gave {problems}")
    print(f"[trap_sites] self-test: {len(SELF_TEST)} cases passed")


def main(arguments):
    if arguments == ["--self-test"]:
        return self_test()
    if arguments not in ([], ["--print"], ["--count"]):
        sys.exit(__doc__)
    root = repository_root()
    if arguments == ["--print"]:
        return print_ledger(root)
    count, problems = check(root)
    if arguments == ["--count"]:
        return print(count)
    if problems:
        sys.exit(
            "\n".join(problems)
            + "\n\nA wrong argument of an application must not stop the process: repair it, "
            "and report\na RuntimeIssue. For any other trap, change the ledger. "
            "Scripts/check_trap_sites.py says how."
        )
    print(f"[trap_sites] {count} traps have a row in the ledger")


if __name__ == "__main__":
    main(sys.argv[1:])
