#!/usr/bin/env python3
"""Check literal Swift glyphs without depending on a network, git or a sibling checkout."""
import os
import re
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
QUOTES = re.compile(r'(#{0,255})("""|")')
ESCAPE = re.compile(r'u\{([0-9a-fA-F_]{1,11})\}')


def scalars(text):
    """Walk ordinary, multiline and raw literals, including nested interpolation."""
    i, stack = 0, []
    while i < len(text):
        if stack and isinstance(stack[-1], str):
            end = stack[-1]
            escape = "\\" + end.lstrip('"')
            if text.startswith(end, i):
                stack.pop()
                i += len(end)
            elif text.startswith(escape, i):
                i += len(escape)
                match = ESCAPE.match(text, i)
                if match:
                    yield int(match[1].replace("_", ""), 16)
                    i = match.end()
                else:
                    if text.startswith("(", i):
                        stack.append(1)
                    i += 1
            else:
                if ord(text[i]) > 127:
                    yield ord(text[i])
                i += 1
        elif text.startswith("//", i):
            n = text.find("\n", i)
            i = len(text) if n < 0 else n + 1
        elif text.startswith("/*", i):
            i, depth = i + 2, 1
            while depth and i < len(text):
                if text.startswith("/*", i):
                    depth += 1
                    i += 2
                elif text.startswith("*/", i):
                    depth -= 1
                    i += 2
                else:
                    i += 1
        elif text[i] in '#"' and (match := QUOTES.match(text, i)):
            stack.append(match[2] + match[1])
            i = match.end()
        else:
            if stack and text[i] in "()":
                stack[-1] += 1 if text[i] == "(" else -1
                if not stack[-1]:
                    stack.pop()
            i += 1


def census(root):
    found = defaultdict(set)
    for directory, names, files in os.walk(root):
        names[:] = [n for n in names if not n.startswith(".") and n not in
                    {"Vendor", "node_modules", "Tests", "DerivedData", "build", "dist"}]
        base = Path(directory).relative_to(root)
        if "Sources" not in base.parts:
            continue
        for name in files:
            if name.endswith(".swift"):
                path = base / name
                for cp in set(scalars((root / path).read_text(encoding="utf-8"))):
                    if cp > 127:
                        found[cp].add(str(path))
    return found


def check(root):
    reviewed = set()
    table = root / "Scripts" / "reviewed_glyphs.tsv"
    for line, row in enumerate(table.read_text(encoding="utf-8").splitlines(), 1):
        if not row or row.startswith("#"):
            continue
        fields = row.split("\t")
        if len(fields) != 6:
            raise ValueError(f"{table}:{line}: expected six tab-separated fields")
        code, width, emoji, presentation, tier, reason = fields
        cp = int(code.removeprefix("U+"), 16)
        if (cp in reviewed or width not in {"A", "F", "H", "N", "Na", "W"}
                or emoji not in {"yes", "no"} or presentation not in {"yes", "no"}
                or tier not in {"basic", "standard", "legacy", "content", "opt-in"}):
            raise ValueError(f"{table}:{line}: duplicate or invalid review entry for {code}")
        if (width in {"W", "F"} or emoji == "yes" or presentation == "yes"
                or tier != "basic") and not reason.strip():
            raise ValueError(f"{table}:{line}: document the choice of {code}")
        reviewed.add(cp)
    used = census(root)
    for cp in sorted(used.keys() - reviewed):
        print(f"{sorted(used[cp])[0]}: unreviewed literal U+{cp:04X}. "
              "Review width, emoji properties, tier and fallback in Scripts/reviewed_glyphs.tsv.",
              file=sys.stderr)
    print(f"Checked {len(used)} literal code points against {len(reviewed)} reviews.")
    return int(not used.keys() <= reviewed)


if __name__ == "__main__":
    raise SystemExit(check(ROOT))
