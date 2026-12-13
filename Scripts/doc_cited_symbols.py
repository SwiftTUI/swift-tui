#!/usr/bin/env python3
"""Find the citations in stable documents that name nothing in the source.

Scripts/check_doc_cited_paths.sh calls this script for each document that it
scans, and compares the result with its ledger. The script itself reports and
does not judge.

A citation is a span between single backticks, outside a code block:

  `DefaultRenderer`             a type, a module, product or target, an SPI
                                group, the name of a source file, or a whole
                                string such as the component of an identity
  `ViewGraph.frameSampling`     a member that a file declares which also
                                declares or extends the type
  `render(_:)`, `.full`         something that a source file declares
  `styleAppend`, `SWIFTTUI_X`   a word that occurs in code, not in a comment
  `Raster/Rasterizer.swift`     the end of the path of a tracked file

A relative link is a citation too: its file exists, and the file has the heading
that the link names.

A document cites a symbol and not a line number, because the line is wrong
after the next change of the file. `path:12` is a finding.

A span that is none of these, such as a command with arguments, is not checked.
A name that another project declares, or that a document says is gone, has a row
in Scripts/data/doc_external_symbols.txt. A row that no document needs is a
finding too.

A comment in a Swift source names files too. A name that ends in .swift, .md,
.sh, .py or .ts is the end of the path of a tracked file, without a line number.
A file of another repository has the name of that repository first, as in
`swift-tui-org/docs/...`; it is not looked for. The sources of Vendor/ are not
read, because they name the files of their own projects. The tests are not read,
because many of them cite documents that were deleted.

The script also looks for retired claims: sentences that were corrected once.
Scripts/data/retired_claims.tsv lists them. They are looked for in the documents
and in every source, because a comment can repeat a claim too. Letter case,
line breaks, comment markers and Markdown emphasis make no difference.

Usage: Scripts/doc_cited_symbols.py <root> <file that lists the documents>
Output: one finding in each line, as kind|file|what was found.
"""
from collections import defaultdict
from fnmatch import fnmatchcase
from pathlib import Path
import os
import re
import subprocess
import sys

from renamed_terms import walked_files

LEDGER = "Scripts/data/doc_external_symbols.txt"
CLAIMS = "Scripts/data/retired_claims.tsv"
CODE = re.compile(r"\.(swift|sh|py|ts|js|mjs|kt|kts|json|ya?ml|toml|c|h|html|tsv|txt)$")
# A census of every source name would make every name exist.
NOT_CODE = {LEDGER, CLAIMS, "Scripts/data/renamed_terms.tsv", "Scripts/check_doc_cited_paths.sh"}
GENERATED = {"docs/PUBLIC_API_BASELINE.md", "docs/PUBLIC_MODULE_MAP.md"}

NAME = r"`?([A-Za-z_]\w*)"
TYPE = re.compile(r"\b(?:struct|class|enum|actor|protocol|typealias|associatedtype|extension|macro"
                  r"|interface|object)\s+`?([A-Za-z_][\w.]*)")
MEMBER = re.compile(r"\b(?:func|var|let|macro|typealias|associatedtype|struct|class|enum|actor"
                    r"|protocol|function|const|def|fun|val)\s+" + NAME)
CASES = re.compile(r"\bcase\s+((?:[^\n:{]|\n\s+(?=\w+[(,\n]))+)")
DECLARED = re.compile(r'(?m)@_spi\((\w+)\)|^\s*(?:@?\w+\s+)*import (\w+)|"([A-Za-z_][\w.]*)"')
LINE_COMMENT = re.compile(r"(?m)(^|[ \t(,{])//.*$")
HASH_COMMENT = re.compile(r"(?m)^[ \t]*#.*$")

FENCE = re.compile(r"(?ms)^[ \t]*(```|~~~).*?^[ \t]*\1[ \t]*$")
SPAN = re.compile(r"(?<!`)`([^`]+)`(?!`)")
LINE_CITATION = re.compile(r"[\w./+-]+\.\w+:\d+(?:-\d+)?")
PATH = re.compile(r"[\w@+.*-]+(?:/[\w@+.*-]+)+/?|[\w@+.*-]+\.(?:swift|md|sh|py|ts|json|ya?ml|toml|tsv|txt|kt|h)"
                  r"|\.(?:git|swift|spi|public)[\w.-]+")
SYMBOL = re.compile(r"(?P<dot>\.?)(?P<names>[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)(?P<call>\([\w:]*\)|\(\.\.\.\))?")

COMMENT = re.compile(r"(?m)(?:^|[ \t(,{])//(.*)$")
COMMENT_FILE = re.compile(r"(?<![\w./*<>{}$-])((?:[\w.+-]+/)*[\w+-][\w.+-]*\.(?:swift|md|sh|py|ts))(?![\w*/-]|\.\w)"
                          r"(:\d+(?:-\d+)?)?")
SIBLING = re.compile(r"swift-tui-[\w-]+/")

LINK = re.compile(r"\]\(([^)\s]+)\)")
HEADING = re.compile(r"(?m)^#+[ \t]+(.+?)[ \t]*$")


class Source:
    """What the files of a tree declare, and which words their code holds."""

    def __init__(self, root):
        self.root = root
        self.paths = tracked_files(root)
        self.types, self.members = defaultdict(set), defaultdict(set)
        self.names, self.words, self.texts = set(), set(), {}
        self.path_ends = {path[start:] for path in self.paths
                          for start in [0, *(i + 1 for i, letter in enumerate(path) if letter == "/")]}
        for path in self.paths:
            if CODE.search(path) and path not in NOT_CODE:
                self.read(path, (root / path).read_text(errors="replace"))
            if path.endswith(".swift"):
                self.types[Path(path).stem].add(path)

    def read(self, path, text):
        self.texts[path] = text
        if path.endswith((".swift", ".kt", ".ts", ".js", ".mjs", ".h", ".c", ".kts")):
            text = LINE_COMMENT.sub(r"\1", text)
        elif path.endswith((".sh", ".py", ".toml", ".yml", ".yaml")):
            text = HASH_COMMENT.sub("", text)
        for match in TYPE.finditer(text):
            for name in match.group(1).split("."):
                self.types[name].add(path)
        for match in MEMBER.finditer(text):
            self.members[match.group(1)].add(path)
        for match in CASES.finditer(text):
            for name in re.findall(r"[A-Za-z_]\w*", re.sub(r"\([^)]*\)", "", match.group(1))):
                self.members[name].add(path)
        for name in ("init", "subscript"):
            if re.search(rf"\b{name}\s*[?<(]", text):
                self.members[name].add(path)
        for match in DECLARED.finditer(text):
            self.names.update(name for name in match.groups() if name)
        self.words.update(re.findall(r"[A-Za-z_]\w*", text))

    def has_path(self, cited):
        pattern = re.escape(cited.rstrip("/")).replace(r"\*", "[^/]*")
        return any(re.search(rf"(^|/){pattern}(/|$)", path) for path in self.paths)

    def has_symbol(self, match):
        if match["names"] in self.names and not match["call"]:
            return True
        names = match["names"].split(".")
        name, call = names[-1], match["call"]
        if len(names) == 1:
            if call:
                return name in self.members or name in self.types
            if match["dot"] == "" and re.match(r"[A-Z][A-Za-z0-9]*[a-z]", name):
                return name in self.types or name in self.names
            return name in self.words
        owner = names[-2]
        if owner[0].isupper() or owner in self.types:
            files = self.types.get(owner, set())
            declared = self.members.get(name, set()) | self.types.get(name, set())
            # A module names its declarations without being declared in them.
            module = any(path.startswith(f"Sources/{owner}/") or f"/Sources/{owner}/" in path
                         for path in declared)
            return module or bool(files & declared)
        return name in self.words and owner in self.words


def tracked_files(root):
    if not (root / ".git").exists():
        # The walk leaves out build output and the dependencies that a build fetched.
        return [path for path in walked_files(root) if (root / path).is_file()]
    # A git hook names its own repository in the environment.
    environment = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
    listed = subprocess.run(["git", "ls-files", "-co", "--exclude-standard"], cwd=root, env=environment,
                            stdout=subprocess.PIPE, text=True, check=True).stdout.splitlines()
    return sorted(path for path in listed if (root / path).is_file())


def plain(text):
    """Running text: no comment markers, no emphasis, one space between words."""
    text = re.sub(r"(?m)^[ \t]*(?://[/!]?|#+|\*|>|-)(?=[ \t]|$)", " ", text)
    return " ".join(re.sub(r"[`*]", "", text).lower().split())


def retired_claims(root):
    path = root / CLAIMS
    lines = path.read_text().splitlines() if path.is_file() else []
    rows = [line.split("\t") for line in lines if line.strip() and not line.startswith("#")]
    for row in rows:
        if len(row) != 3 or not all(field.strip() for field in row):
            sys.exit(f"{CLAIMS}: a row has a claim, what is true, and an item: {row}")
    return [row[0] for row in rows]


def ledger_rows(root):
    path = root / LEDGER
    lines = path.read_text().splitlines() if path.is_file() else []
    rows = [tuple(line.split("|")) for line in lines if line.strip() and not line.startswith("#")]
    for row in rows:
        if len(row) != 3 or not all(field.strip() for field in row):
            sys.exit(f"{LEDGER}: a row is name|document|where it is declared: {'|'.join(row)}")
    return rows


def anchors(text):
    """The anchors that GitHub gives to the headings of a document."""
    found = set()
    for heading in HEADING.findall(FENCE.sub("", text)):
        slug = re.sub(r"[^\w\- ]", "", re.sub(r"\[([^]]*)\]\([^)]*\)", r"\1", heading)).lower().replace(" ", "-")
        repeats = sum(slug == re.sub(r"-\d+$", "", other) for other in found) if slug in found else 0
        found.add(f"{slug}-{repeats}" if repeats else slug)
    return found


def has_link_target(root, document, link):
    if re.match(r"[a-z][a-z+.-]*:", link):
        return True
    path, _, anchor = link.partition("#")
    target = (root / document).parent / path if path else root / document
    if not target.exists():
        return False
    return not anchor or target.suffix != ".md" or anchor in anchors(target.read_text())


def finding(source, span):
    """The kind of finding that a span is, or None."""
    if LINE_CITATION.fullmatch(span):
        return "line-citation"
    if PATH.fullmatch(span):
        # A gate writes the files under .build/; no tree holds them.
        return None if span.startswith(".build/") or source.has_path(span) else "missing-path"
    match = SYMBOL.fullmatch(re.sub(r"<[^<>]*>", "", span))
    return "missing-symbol" if match and not source.has_symbol(match) else None


def comment_findings(source):
    """The files that the comments of the Swift sources name, and that do not exist."""
    for path, text in source.texts.items():
        if not path.endswith(".swift") or path.startswith("Vendor/") or "Tests" in path.split("/"):
            continue
        for comment in COMMENT.findall(text):
            for name, line in COMMENT_FILE.findall(comment):
                if line:
                    yield "line-citation", path, name + line
                elif name not in source.path_ends and not SIBLING.match(name):
                    yield "missing-path", path, name


def main(root, documents):
    source, rows, used = Source(root), ledger_rows(root), set()
    findings = set(comment_findings(source))
    for document in documents:
        if document in GENERATED:
            continue
        text = FENCE.sub("", (root / document).read_text())
        for match in LINE_CITATION.finditer(text):
            if "/" in match.group() or re.search(r"\.(swift|md|sh|py|ts):", match.group()):
                findings.add(("line-citation", document, match.group()))
        findings.update(("missing-link", document, link) for link in LINK.findall(text)
                        if not has_link_target(root, document, link))
        for match in SPAN.finditer(text):
            span = " ".join(match.group(1).split())
            kind = finding(source, span)
            if kind is None:
                continue
            excuses = [row for row in rows if fnmatchcase(span, row[0]) and row[1] in ("*", document)]
            if excuses and kind != "line-citation":
                used.update(excuses)
            else:
                findings.add((kind, document, span))
    claims = {claim: plain(claim) for claim in retired_claims(root)}
    texts = source.texts | {document: (root / document).read_text() for document in documents}
    for path, text in texts.items():
        running = plain(text)
        findings.update(("retired-claim", path, claim) for claim, words in claims.items() if words in running)
    findings.update(("unused-external-symbol", LEDGER, row[0]) for row in rows if row not in used)
    for row in sorted(findings):
        print("|".join(row))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).read_text().split())
