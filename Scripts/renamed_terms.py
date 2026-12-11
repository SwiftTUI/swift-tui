#!/usr/bin/env python3
"""Check for retired names, and rewrite them, from one ledger of renames.

Scripts/data/renamed_terms.tsv holds one row for each rename. This script is
the ledger's only reader, so the gate and the rewrite can never disagree
about what a row matches.

  renamed_terms.py check
      The repository gate. Fails when a retired name appears in this
      repository, when a retired file or directory still exists, or when an
      exception row no longer excuses anything.

  renamed_terms.py check --root DIR[=LABEL] ...
      The same check for other trees: a sibling repository, the coordination
      root's documents and tools, the course.

  renamed_terms.py rewrite [--dry-run] [--move-files] --root DIR[=LABEL] ...
      Replace each retired name with its new name in the given trees. One
      pass substitutes every row at once, so a name that one row retires and
      another row introduces is not rewritten twice.

  renamed_terms.py manual --root DIR[=LABEL] ...
      List where the names of `manual` rows occur. Those names are ordinary
      words; a person changes them.

  renamed_terms.py validate          Check the ledger's own shape.
  renamed_terms.py --self-test       Run the checks against a scratch tree.

Ledger columns, separated by tabs:

  old      The retired name. For `file` and `directory` rows, a path relative
           to the repository that held it.
  new      The name in force.
  kind     type, member, case, target, spi-group, environment-variable,
           diagnostics-column, wire-field, token, option, file, directory or
           prose.
  surface  public, spi, wire, internal, tooling or doc: who can see the name.
           A migration guide lists the first three.
  scope    Where the old name is unambiguous.
             all           every scanned file
             path:GLOBS    files whose labelled path matches one of the
                           comma-separated globs, for example
                           path:**/*.swift or path:swift-tui/Sources/**
             manual        an ordinary word; recorded here, changed by hand,
                           and not checked
  item     The plan item the rename belongs to, for example F1.

A labelled path is LABEL/path/inside/the/tree. The label of this repository
is swift-tui. In a glob, `*` also matches `/`. A name is matched whole:
`OldWidget` does not match inside `MyOldWidgetValue`. A `prose` row ignores
case and treats any run of white space or hyphens between its words as one
separator, so it finds a phrase that a Markdown line break splits.

Exceptions are exact. Each row of Scripts/data/renamed_terms_exceptions.tsv
names a labelled path, a retired name and a reason. A row that excuses
nothing fails the check, so the list can only shrink.
"""

from __future__ import annotations

import argparse
import fnmatch
import os
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_LEDGER = REPO_ROOT / "Scripts/data/renamed_terms.tsv"
DEFAULT_EXCEPTIONS = REPO_ROOT / "Scripts/data/renamed_terms_exceptions.tsv"
DEFAULT_LABEL = "swift-tui"

KINDS = {
    "type", "member", "case", "target", "spi-group", "environment-variable",
    "diagnostics-column", "wire-field", "token", "option", "file", "directory",
    "prose",
}
SURFACES = {"public", "spi", "wire", "internal", "tooling", "doc"}
PATH_KINDS = {"file", "directory"}
COLUMNS = ("old", "new", "kind", "surface", "scope", "item")

# Never scanned, in any tree. The two ledgers hold every retired name by
# design. A changelog records history under the names of its time. Vendored
# sources belong to other projects. The source census (source_inventory.py)
# lists the files of the one revision it names, with a hash for each.
ALWAYS_EXCLUDED = (
    "*/Scripts/data/renamed_terms.tsv",
    "*/Scripts/data/renamed_terms_exceptions.tsv",
    "*/CHANGELOG.md",
    "*/Vendor/**",
    "*/docs/source-structure.json",
    "*/docs/source-structure.md",
    "*/docs/source-structure.diff.json",
)
PRUNED_DIRECTORIES = {
    ".git", ".build", ".swiftpm", ".gradle", ".kotlin", ".idea", ".astro",
    "node_modules", "DerivedData", "__pycache__", "build", "dist",
}
BINARY_SUFFIXES = {
    ".png", ".jpg", ".jpeg", ".gif", ".ico", ".icns", ".pdf", ".wasm", ".br",
    ".gz", ".zip", ".jar", ".aar", ".apk", ".so", ".dylib", ".a", ".o", ".ttf",
    ".otf", ".woff", ".woff2", ".mp3", ".m4a", ".mov", ".mp4", ".keystore",
    ".bin", ".pyc", ".class", ".tiff", ".webp", ".heic", ".car",
}
WORD = "A-Za-z0-9_"


class LedgerError(Exception):
    pass


@dataclass(frozen=True)
class Row:
    line: int
    old: str
    new: str
    kind: str
    surface: str
    scope: str
    item: str

    @property
    def manual(self) -> bool:
        return self.scope == "manual"

    @property
    def globs(self) -> tuple[str, ...]:
        if self.scope.startswith("path:"):
            return tuple(g.strip() for g in self.scope[len("path:"):].split(","))
        return ()

    def applies_to(self, labelled_path: str) -> bool:
        if self.manual:
            return False
        globs = self.globs
        return not globs or any(glob_match(labelled_path, g) for g in globs)

    def literal(self) -> str:
        """Text that every match of this row holds, ignoring case."""
        if self.kind == "prose":
            return max(re.split(r"[\s-]+", self.old.strip()), key=len)
        if self.kind == "option":
            return self.old.lstrip("-")
        return self.old

    def pattern(self) -> str:
        """The regular expression source that matches this row's old name."""
        if self.kind == "prose":
            words = re.split(r"[\s-]+", self.old.strip())
            body = r"[\s-]+".join(re.escape(word) for word in words)
            return rf"(?i:(?<![{WORD}]){body}(?![{WORD}]))"
        body = re.escape(self.old)
        before = rf"(?<![{WORD}])" if re.match(rf"[{WORD}]", self.old) else ""
        after = rf"(?![{WORD}])" if re.search(rf"[{WORD}]$", self.old) else ""
        if self.kind == "option":
            # `--flag` is not the head of `--flag-suffix`. An argument parser
            # declares the long name without its dashes, as the whole of a
            # string literal: `.customLong("flag")`.
            after = rf"(?![{WORD}-])"
            bare = re.escape(self.old.lstrip("-"))
            if bare != body:
                return rf"(?<![{WORD}-]){body}{after}|(?<=\"){bare}(?=\")"
        if self.kind in PATH_KINDS:
            # A path may follow a slash, as in `../Sources/…` or
            # `swift-tui/Sources/…`. It is not matched as the tail of a longer
            # name, or as the head of a longer file name.
            before = rf"(?<![{WORD}-])"
            after = rf"(?![{WORD}-])(?!\.[{WORD}])" if self.kind == "file" else rf"(?![{WORD}-])"
        return f"{before}{body}{after}"


def glob_match(path: str, glob: str) -> bool:
    """fnmatch, where `**/` also matches no directory at all."""
    if fnmatch.fnmatchcase(path, glob):
        return True
    return "**/" in glob and fnmatch.fnmatchcase(path, glob.replace("**/", ""))


def read_table(path: Path, columns: int, what: str) -> list[tuple[int, list[str]]]:
    rows = []
    for number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        cells = raw.split("\t")
        if len(cells) != columns:
            raise LedgerError(
                f"{path.name}:{number}: {what} row has {len(cells)} tab-separated "
                f"cells, expected {columns}"
            )
        rows.append((number, [cell.strip() for cell in cells]))
    return rows


def load_ledger(path: Path) -> list[Row]:
    rows: list[Row] = []
    problems: list[str] = []
    for number, cells in read_table(path, len(COLUMNS), "ledger"):
        if tuple(cells) == COLUMNS:
            continue
        row = Row(number, *cells)
        if row.kind in PATH_KINDS:
            row = Row(number, row.old.rstrip("/"), row.new.rstrip("/"), *cells[2:])
        where = f"{path.name}:{number}"
        if not row.old or not row.new:
            problems.append(f"{where}: old and new must not be empty")
        if row.old == row.new:
            problems.append(f"{where}: `{row.old}` is renamed to itself")
        if row.kind not in KINDS:
            problems.append(f"{where}: unknown kind `{row.kind}`")
        if row.surface not in SURFACES:
            problems.append(f"{where}: unknown surface `{row.surface}`")
        if not (row.scope in ("all", "manual") or row.scope.startswith("path:")):
            problems.append(f"{where}: scope must be all, manual or path:GLOBS")
        if row.scope.startswith("path:") and not all(row.globs):
            problems.append(f"{where}: a path scope holds an empty glob")
        if not re.fullmatch(r"[A-Z]+[0-9]+|STUI-[0-9]+", row.item):
            problems.append(f"{where}: item `{row.item}` is not a plan item or a Linear issue")
        if row.kind in PATH_KINDS and row.manual:
            problems.append(f"{where}: a {row.kind} row cannot be manual")
        rows.append(row)

    by_old: dict[str, Row] = {}
    for row in rows:
        earlier = by_old.get(row.old)
        if earlier is not None and (earlier.scope, row.scope) == ("all", "all"):
            problems.append(
                f"{path.name}:{row.line}: `{row.old}` is already retired on line {earlier.line}"
            )
        by_old.setdefault(row.old, row)
    # A name that one row introduces and another row retires everywhere would
    # make the gate refuse the name in force. Write the first row's final name
    # instead. A scoped or manual second row is a deliberate reuse.
    for row in rows:
        clash = by_old.get(row.new)
        if clash is not None and clash.scope == "all" and not row.manual:
            problems.append(
                f"{path.name}:{row.line}: new name `{row.new}` is retired on line "
                f"{clash.line}; rename `{row.old}` straight to `{clash.new}`"
            )
    if problems:
        raise LedgerError("\n".join(problems))
    return rows


@dataclass
class Exceptions:
    rows: dict[tuple[str, str], tuple[Path, int]] = field(default_factory=dict)
    used: set[tuple[str, str]] = field(default_factory=set)

    def load(self, path: Path) -> None:
        for number, cells in read_table(path, 3, "exception"):
            if cells == ["path", "old", "reason"]:
                continue
            labelled_path, old, reason = cells
            if not reason:
                raise LedgerError(f"{path.name}:{number}: an exception needs a reason")
            self.rows[(labelled_path, old)] = (path, number)

    def excuses(self, labelled_path: str, old: str) -> bool:
        key = (labelled_path, old)
        if key in self.rows:
            self.used.add(key)
            return True
        return False

    def stale(self, labels: set[str]) -> list[str]:
        out = []
        for key, (path, number) in sorted(self.rows.items()):
            label = key[0].split("/", 1)[0]
            if label in labels and key not in self.used:
                out.append(
                    f"{path.name}:{number}: exception for `{key[1]}` in {key[0]} excuses "
                    "nothing; delete the row"
                )
        return out


@dataclass(frozen=True)
class Tree:
    root: Path
    label: str


def parse_tree(spec: str) -> Tree:
    directory, _, label = spec.partition("=")
    root = Path(directory).resolve()
    if not root.is_dir():
        raise LedgerError(f"not a directory: {directory}")
    return Tree(root, label or root.name)


def tracked_files(root: Path) -> list[str] | None:
    """Files that git tracks or would track. None when root is not a checkout."""
    if not (root / ".git").exists():
        return None
    result = subprocess.run(
        ["git", "-C", str(root), "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        capture_output=True,
    )
    if result.returncode != 0:
        return None
    names = [name for name in result.stdout.decode("utf-8", "surrogateescape").split("\0") if name]
    return sorted(set(names))


def walked_files(root: Path) -> list[str]:
    names = []
    for directory, subdirectories, files in os.walk(root):
        subdirectories[:] = sorted(
            d for d in subdirectories
            if d not in PRUNED_DIRECTORIES and not d.startswith(".build")
            and not d.startswith("bazel-")
        )
        for name in files:
            names.append(os.path.relpath(os.path.join(directory, name), root))
    return sorted(names)


def scan_files(tree: Tree, excluded: tuple[str, ...]) -> list[str]:
    names = tracked_files(tree.root)
    if names is None:
        names = walked_files(tree.root)
    kept = []
    for name in names:
        labelled = f"{tree.label}/{name}"
        if any(glob_match(labelled, glob) for glob in ALWAYS_EXCLUDED + excluded):
            continue
        path = tree.root / name
        if path.is_symlink() or not path.is_file():
            continue
        if path.suffix.lower() in BINARY_SUFFIXES:
            continue
        kept.append(name)
    return kept


def files_holding(tree: Tree, names: list[str], rows: list[Row]) -> list[str]:
    """Narrow names to the files that can hold a match.

    The exact pattern tries every row at every character, which takes minutes
    over a whole repository. ripgrep finds the files that hold any row's
    literal in well under a second, and only those get the exact pattern. The
    result is a superset of the files that match: the literal search ignores
    case and word boundaries. Without ripgrep every file is a candidate, and
    the answer is the same, only slow.
    """
    literals = sorted({row.literal() for row in rows if not row.manual})
    ripgrep = shutil.which("rg")
    if ripgrep is None or not literals or not names:
        return names if literals else []
    holding: set[str] = set()
    with tempfile.NamedTemporaryFile("w", suffix=".txt", encoding="utf-8") as patterns:
        patterns.write("\n".join(literals) + "\n")
        patterns.flush()
        for start in range(0, len(names), 500):
            batch = names[start:start + 500]
            found = subprocess.run(
                [
                    ripgrep, "--files-with-matches", "--null", "--fixed-strings",
                    "--ignore-case", "--text", "--no-messages", "--no-config",
                    "--file", patterns.name, "--", *batch,
                ],
                cwd=tree.root, capture_output=True,
            )
            if found.returncode not in (0, 1):
                return names
            holding.update(
                name for name in found.stdout.decode("utf-8", "surrogateescape").split("\0") if name
            )
    return [name for name in names if name in holding]


def read_text(path: Path) -> str | None:
    data = path.read_bytes()
    if b"\0" in data[:8192]:
        return None
    return data.decode("utf-8", "surrogateescape")


class Matcher:
    """Builds, for one file, a pattern of only the rows that can match in it.

    A pattern that holds every row is slow: the engine tries each row at each
    character. A file usually holds the text of no row, or of a few. So a row
    joins a file's pattern only when its scope covers the file and its literal
    occurs in the text.
    """

    def __init__(self, rows: list[Row]):
        self.rows = [row for row in rows if not row.manual]
        self.literals = [
            row.literal().lower() if row.kind == "prose" else row.literal() for row in self.rows
        ]
        self.has_prose = any(row.kind == "prose" for row in self.rows)
        self.cache: dict[tuple[int, ...], re.Pattern[str]] = {}

    def pattern_for(self, labelled_path: str, text: str) -> re.Pattern[str] | None:
        lowered = text.lower() if self.has_prose else ""
        present = tuple(
            index for index, row in enumerate(self.rows)
            if self.literals[index] in (lowered if row.kind == "prose" else text)
            and row.applies_to(labelled_path)
        )
        if not present:
            return None
        if present not in self.cache:
            # Longest first, so that a longer name wins where two rows could
            # start at the same character.
            ordered = sorted(present, key=lambda index: -len(self.rows[index].old))
            parts = [f"(?P<r{index}>{self.rows[index].pattern()})" for index in ordered]
            self.cache[present] = re.compile("|".join(parts))
        return self.cache[present]

    def row_of(self, match: re.Match[str]) -> Row:
        return self.rows[int(match.lastgroup[1:])]


def replacement(row: Row, matched: str) -> str:
    if row.kind == "option" and not matched.startswith("-"):
        return row.new.lstrip("-")
    if row.kind != "prose":
        return row.new
    # Keep the separators of the matched phrase, so that a phrase which spans
    # a line break still breaks. A hyphen between words becomes a space.
    gaps = re.findall(r"[\s-]+", matched)
    words = row.new.split(" ")
    kept = [gaps[index] if index < len(gaps) else " " for index in range(len(words) - 1)]
    kept = [gap if "\n" in gap or gap.strip("-") else " " for gap in kept]
    dropped = [gap for gap in gaps[len(kept):] if "\n" in gap]
    if kept and dropped and not any("\n" in gap for gap in kept):
        kept[-1] = dropped[0]
    text = words[0] + "".join(gap + word for gap, word in zip(kept, words[1:]))
    # A capital that the ledger's own spelling lacks came from the sentence.
    if matched[:1].isupper() and row.old[:1].islower():
        text = text[:1].upper() + text[1:]
    return text


@dataclass
class Finding:
    labelled_path: str
    line: int
    row: Row

    def __str__(self) -> str:
        return (
            f"{self.labelled_path}:{self.line}: retired name `{self.row.old}`; "
            f"use `{self.row.new}` ({self.row.item})"
        )


def check_trees(
    rows: list[Row], trees: list[Tree], excluded: tuple[str, ...], exceptions: Exceptions
) -> list[str]:
    matcher = Matcher(rows)
    problems: list[str] = []
    for tree in trees:
        for name in files_holding(tree, scan_files(tree, excluded), rows):
            labelled = f"{tree.label}/{name}"
            text = read_text(tree.root / name)
            if text is None:
                continue
            pattern = matcher.pattern_for(labelled, text)
            if pattern is None:
                continue
            for match in pattern.finditer(text):
                row = matcher.row_of(match)
                if exceptions.excuses(labelled, row.old):
                    continue
                line = text.count("\n", 0, match.start()) + 1
                problems.append(str(Finding(labelled, line, row)))
        for row in rows:
            if row.kind not in PATH_KINDS or "/" not in row.old:
                continue
            if not row.applies_to(f"{tree.label}/{row.old}"):
                continue
            old_path = tree.root / row.old
            exists = old_path.is_file() if row.kind == "file" else (
                old_path.is_dir() and any(old_path.iterdir())
            )
            if exists and not exceptions.excuses(f"{tree.label}/{row.old}", row.old):
                problems.append(
                    f"{tree.label}/{row.old}: retired {row.kind} still exists; "
                    f"it is now `{row.new}` ({row.item})"
                )
    problems.extend(exceptions.stale({tree.label for tree in trees}))
    return problems


def rewrite_trees(
    rows: list[Row], trees: list[Tree], excluded: tuple[str, ...], dry_run: bool, move_files: bool
) -> tuple[int, int, list[str]]:
    matcher = Matcher(rows)
    files_changed = 0
    replacements = 0
    notes: list[str] = []
    for tree in trees:
        for name in files_holding(tree, scan_files(tree, excluded), rows):
            labelled = f"{tree.label}/{name}"
            path = tree.root / name
            text = read_text(path)
            if text is None:
                continue
            pattern = matcher.pattern_for(labelled, text)
            if pattern is None:
                continue
            count = 0

            def substitute(match: re.Match[str]) -> str:
                nonlocal count
                count += 1
                return replacement(matcher.row_of(match), match.group(0))

            rewritten = pattern.sub(substitute, text)
            if count == 0:
                continue
            files_changed += 1
            replacements += count
            notes.append(f"{labelled}: {count}")
            if not dry_run:
                path.write_bytes(rewritten.encode("utf-8", "surrogateescape"))
        if not move_files:
            continue
        for row in rows:
            if row.kind not in PATH_KINDS or "/" not in row.old:
                continue
            if not row.applies_to(f"{tree.label}/{row.old}"):
                continue
            source, target = tree.root / row.old, tree.root / row.new
            if not source.exists():
                continue
            if target.exists():
                notes.append(f"{tree.label}/{row.old}: not moved, {row.new} exists")
                continue
            notes.append(f"{tree.label}/{row.old} -> {row.new}")
            if dry_run:
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            moved = subprocess.run(
                ["git", "-C", str(tree.root), "mv", row.old, row.new], capture_output=True
            )
            if moved.returncode != 0:
                source.rename(target)
    return files_changed, replacements, notes


def manual_occurrences(rows: list[Row], trees: list[Tree], excluded: tuple[str, ...]) -> list[str]:
    manual = [row for row in rows if row.manual]
    if not manual:
        return []
    probes = [Row(r.line, r.old, r.new, r.kind, r.surface, "all", r.item) for r in manual]
    matcher = Matcher(probes)
    out = []
    for tree in trees:
        for name in files_holding(tree, scan_files(tree, excluded), probes):
            labelled = f"{tree.label}/{name}"
            text = read_text(tree.root / name)
            if text is None:
                continue
            pattern = matcher.pattern_for(labelled, text)
            if pattern is None:
                continue
            for match in pattern.finditer(text):
                row = matcher.row_of(match)
                line = text.count("\n", 0, match.start()) + 1
                out.append(f"{labelled}:{line}: `{row.old}` may be `{row.new}` ({row.item})")
    return out


def self_test() -> None:
    def expect(condition: bool, message: str) -> None:
        if not condition:
            raise SystemExit(f"renamed_terms self-test: {message}")

    with tempfile.TemporaryDirectory(prefix="swift-tui-renamed-terms.") as scratch:
        root = Path(scratch) / "repo"
        (root / "Sources/Old").mkdir(parents=True)
        (root / "docs").mkdir()
        (root / "Vendor/Other").mkdir(parents=True)
        (root / "host").mkdir()
        ledger = Path(scratch) / "ledger.tsv"
        ledger.write_text(
            "# comment\n"
            + "\t".join(COLUMNS) + "\n"
            "OldWidget\tNewWidget\ttype\tpublic\tall\tF1\n"
            "OldHost\tOldWidget2\ttype\tpublic\tall\tF2\n"
            "KeyThing\tKey\ttype\tpublic\tpath:**/*.swift\tV21\n"
            "store\tstoreEverything\tmember\tpublic\tmanual\tH14\n"
            "stale old phrase\tfresh words\tprose\tdoc\tall\tF16\n"
            "Sources/Old/Gone.swift\tSources/New/Here.swift\tfile\tinternal\tall\tS1\n"
            "--old-flag\t--new-flag\toption\ttooling\tall\tT7\n"
            "SWIFTTUI_OLD\tSWIFTTUI_NEW\tenvironment-variable\tpublic\tall\tX1\n",
            encoding="utf-8",
        )
        (root / "Sources/Old/Gone.swift").write_text(
            "struct OldWidget {}\n"
            "struct MyOldWidgetValue {}\n"
            "let a: KeyThing = OldHost()\n"
            "func store() {}\n"
            "let flag = Name.customLong(\"old-flag\")\n",
            encoding="utf-8",
        )
        (root / "host/Host.kt").write_text("val event: KeyThing = make()\n", encoding="utf-8")
        (root / "docs/guide.md").write_text(
            "The Stale old\nphrase is at `Sources/Old/Gone.swift:12`.\n"
            "See [it](../Sources/Old/Gone.swift). "
            "Not it: MoreSources/Old/Gone.swift and Sources/Old/Gone.swift.orig.\n"
            "Run with --old-flag, not --old-flag-ish. Set SWIFTTUI_OLD=1, not SWIFTTUI_OLDER.\n",
            encoding="utf-8",
        )
        (root / "Vendor/Other/Thing.swift").write_text("struct OldWidget {}\n", encoding="utf-8")
        (root / "docs/CHANGELOG.md").write_text("Renamed OldWidget.\n", encoding="utf-8")
        (root / "docs/logo.png").write_bytes(b"\x89PNG\0OldWidget")

        rows = load_ledger(ledger)
        tree = Tree(root, "repo")
        problems = check_trees(rows, [tree], (), Exceptions())
        # The ripgrep prefilter must not change the answer.
        every_file = scan_files(tree, ())
        narrowed = files_holding(tree, every_file, rows)
        expect(
            set(narrowed) == {"Sources/Old/Gone.swift", "docs/guide.md", "host/Host.kt"}
            or shutil.which("rg") is None,
            f"the prefilter kept {narrowed}",
        )
        real_which = shutil.which
        shutil.which = lambda name: None
        try:
            unfiltered = check_trees(rows, [tree], (), Exceptions())
        finally:
            shutil.which = real_which
        expect(unfiltered == problems, "the check differs with and without ripgrep")
        expected = [
            "repo/Sources/Old/Gone.swift:1: retired name `OldWidget`; use `NewWidget` (F1)",
            "repo/Sources/Old/Gone.swift:3: retired name `KeyThing`; use `Key` (V21)",
            "repo/Sources/Old/Gone.swift:3: retired name `OldHost`; use `OldWidget2` (F2)",
            "repo/Sources/Old/Gone.swift:5: retired name `--old-flag`; use `--new-flag` (T7)",
            "repo/docs/guide.md:1: retired name `stale old phrase`; use `fresh words` (F16)",
            "repo/docs/guide.md:2: retired name `Sources/Old/Gone.swift`; "
            "use `Sources/New/Here.swift` (S1)",
            "repo/docs/guide.md:3: retired name `Sources/Old/Gone.swift`; "
            "use `Sources/New/Here.swift` (S1)",
            "repo/docs/guide.md:4: retired name `--old-flag`; use `--new-flag` (T7)",
            "repo/docs/guide.md:4: retired name `SWIFTTUI_OLD`; use `SWIFTTUI_NEW` (X1)",
            "repo/Sources/Old/Gone.swift: retired file still exists; "
            "it is now `Sources/New/Here.swift` (S1)",
        ]
        expect(
            problems == expected,
            "check found\n  " + "\n  ".join(problems) + "\nexpected\n  " + "\n  ".join(expected),
        )

        exceptions = Exceptions()
        exception_file = Path(scratch) / "exceptions.tsv"
        exception_file.write_text(
            "path\told\treason\n"
            "repo/Sources/Old/Gone.swift\tOldWidget\tkept for the test\n"
            "repo/docs/guide.md\tNeverThere\tstale\n",
            encoding="utf-8",
        )
        exceptions.load(exception_file)
        excused = check_trees(rows, [tree], (), exceptions)
        expect(not any("`OldWidget`; use" in p for p in excused), "an exception row excused nothing")
        expect(
            any("excuses nothing" in p and "NeverThere" in p for p in excused),
            "a stale exception row passed",
        )
        expect(
            not [p for p in check_trees(rows, [tree], ("repo/**",), Exceptions()) if "retired name" in p],
            "an excluded tree was scanned",
        )

        manual = manual_occurrences(rows, [tree], ())
        expect(
            manual == ["repo/Sources/Old/Gone.swift:4: `store` may be `storeEverything` (H14)"],
            f"manual rows listed {manual}",
        )

        changed, count, _ = rewrite_trees(rows, [tree], (), dry_run=True, move_files=True)
        expect((changed, count) == (2, 9), f"dry run counted {changed} files, {count} replacements")
        expect((root / "Sources/Old/Gone.swift").exists(), "a dry run moved a file")

        rewrite_trees(rows, [tree], (), dry_run=False, move_files=True)
        source = (root / "Sources/New/Here.swift").read_text(encoding="utf-8")
        expect(
            source == "struct NewWidget {}\nstruct MyOldWidgetValue {}\n"
            "let a: Key = OldWidget2()\nfunc store() {}\n"
            "let flag = Name.customLong(\"new-flag\")\n",
            f"rewrite produced\n{source}",
        )
        guide = (root / "docs/guide.md").read_text(encoding="utf-8")
        expect(
            guide == "The Fresh\nwords is at `Sources/New/Here.swift:12`.\n"
            "See [it](../Sources/New/Here.swift). "
            "Not it: MoreSources/Old/Gone.swift and Sources/Old/Gone.swift.orig.\n"
            "Run with --new-flag, not --old-flag-ish. Set SWIFTTUI_NEW=1, not SWIFTTUI_OLDER.\n",
            f"rewrite produced\n{guide}",
        )
        expect(
            (root / "host/Host.kt").read_text(encoding="utf-8") == "val event: KeyThing = make()\n",
            "a path-scoped row rewrote a file outside its scope",
        )
        expect(
            (root / "Vendor/Other/Thing.swift").read_text(encoding="utf-8") == "struct OldWidget {}\n",
            "a vendored file was rewritten",
        )
        # `OldWidget2` is the name in force after F2. It must not read as the
        # retired `OldWidget`, and the tree must now be clean.
        after = check_trees(rows, [tree], (), Exceptions())
        expect(not after, "the rewritten tree still fails:\n  " + "\n  ".join(after))

        def rejected(body: str) -> bool:
            bad = Path(scratch) / "bad.tsv"
            bad.write_text(body, encoding="utf-8")
            try:
                load_ledger(bad)
            except LedgerError:
                return True
            return False

        expect(rejected("A\tA\ttype\tpublic\tall\tF1\n"), "a self-rename was accepted")
        expect(rejected("A\tB\tnoun\tpublic\tall\tF1\n"), "an unknown kind was accepted")
        expect(rejected("A\tB\ttype\tsecret\tall\tF1\n"), "an unknown surface was accepted")
        expect(rejected("A\tB\ttype\tpublic\teverywhere\tF1\n"), "an unknown scope was accepted")
        expect(rejected("A\tB\ttype\tpublic\tall\tsoon\n"), "a missing item was accepted")
        expect(rejected("A\tB\ttype\tpublic\tall\n"), "a short row was accepted")
        expect(
            rejected("A\tB\ttype\tpublic\tall\tF1\nA\tC\ttype\tpublic\tall\tF2\n"),
            "a name retired twice was accepted",
        )
        expect(
            rejected("A\tB\ttype\tpublic\tall\tF1\nB\tC\ttype\tpublic\tall\tF2\n"),
            "a chain of renames was accepted",
        )
        expect(
            not rejected("A\tB\ttype\tpublic\tall\tF1\nB\tC\ttype\tpublic\tmanual\tF2\n"),
            "a manual reuse of a new name was rejected",
        )
    print("[renamed_terms] self-test ok")


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("command", nargs="?", choices=("check", "rewrite", "manual", "validate"))
    parser.add_argument("--ledger", type=Path, default=DEFAULT_LEDGER)
    parser.add_argument(
        "--exceptions", type=Path, action="append", default=None,
        help="an exception list; repeat for several (default: this repository's)",
    )
    parser.add_argument(
        "--root", action="append", default=[], metavar="DIR[=LABEL]",
        help="a tree to scan; the label defaults to the directory's name",
    )
    parser.add_argument(
        "--exclude", action="append", default=[], metavar="GLOB",
        help="a labelled-path glob to leave out, for example org/docs/plans/**",
    )
    parser.add_argument("--dry-run", action="store_true", help="rewrite: change nothing")
    parser.add_argument(
        "--move-files", action="store_true",
        help="rewrite: also move the files and directories that the ledger renames",
    )
    args = parser.parse_args()

    if args.self_test:
        self_test()
        return 0
    if args.command is None:
        parser.error("a command is required: check, rewrite, manual or validate")

    try:
        rows = load_ledger(args.ledger)
        if args.command == "validate":
            print(f"[renamed_terms] ledger ok ({len(rows)} renames)")
            return 0
        own_tree = not args.root
        trees = [parse_tree(spec) for spec in args.root] or [Tree(REPO_ROOT, DEFAULT_LABEL)]
        excluded = tuple(args.exclude)
        if args.command == "check":
            exceptions = Exceptions()
            for path in args.exceptions or ([DEFAULT_EXCEPTIONS] if own_tree else []):
                exceptions.load(path)
            problems = check_trees(rows, trees, excluded, exceptions)
            if problems:
                print("\n".join(problems), file=sys.stderr)
                print(
                    f"\n{len(problems)} retired-name problems. Use the name in force, or run\n"
                    "  Scripts/renamed_terms.py rewrite --root <tree>\n"
                    "The ledger is Scripts/data/renamed_terms.tsv.",
                    file=sys.stderr,
                )
                return 1
            labels = ", ".join(tree.label for tree in trees)
            print(f"[renamed_terms] ok ({len(rows)} renames; checked {labels})")
            return 0
        if args.command == "manual":
            print("\n".join(manual_occurrences(rows, trees, excluded)))
            return 0
        if own_tree:
            parser.error("rewrite needs --root, so that no tree is rewritten by default")
        changed, count, notes = rewrite_trees(rows, trees, excluded, args.dry_run, args.move_files)
        print("\n".join(notes))
        verb = "would change" if args.dry_run else "changed"
        print(f"[renamed_terms] {verb} {count} names in {changed} files")
        return 0
    except LedgerError as error:
        print(error, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
