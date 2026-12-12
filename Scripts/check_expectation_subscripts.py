#!/usr/bin/env python3
"""Refuse a subscript that only an `#expect` of the count protects.

    #expect(rows.count == 3)
    #expect(rows[2] == "last")

`#expect` records a failure and goes on. When `rows` is too short, the
subscript traps, and the trap ends the process: the log loses the failure and
every test that had not run. `try #require(rows.count == 3)` stops the one test.

The check looks in each Swift source for an `#expect` that compares the count of
an expression with `==`, `>=` or `>`, or that says it is not empty. It then looks
for a subscript of the same expression with an integer literal, down to the end
of the enclosing block. These subscripts are not findings:
  - one that a `try #require`, a `guard` or an `if` of the count precedes;
  - one whose own statement tests the count first, as in `a.count == 2 && a[1] == x`;
  - one after the expression is assigned, declared again or mutated;
  - one that the expected count does not cover.

Scripts/data/expectation_subscripts.tsv lists the findings that were there when
the check arrived. The list is exact and can only shrink: a finding that is not
in it fails, and so does a row without a finding. Do not add a row; write
`try #require`.

Usage: Scripts/check_expectation_subscripts.py [--list]
  --list   Print each finding as a row of the list
"""

from bisect import bisect_right
from collections import Counter
import os
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
LEDGER = "Scripts/data/expectation_subscripts.tsv"

# An expression without calls: `rows`, `frame.segments`, `lines[0].cells`.
SUBJECT = r"[A-Za-z_]\w*(?:[?!]?\.[A-Za-z_]\w*|\[\d+\])*[?!]?"
COUNT = re.compile(rf"(?<![\w.!])({SUBJECT}?)\.count\s*(==|>=|>)\s*(\d+)?")
NOT_EMPTY = re.compile(rf"!\s*({SUBJECT}?)\.isEmpty\b")
FUNCTION = re.compile(r"\b(?:func\s+(\w+|`[^`]+`)|init\b|var\s+(\w+)[^=\n]*\{)")
TOKEN = re.compile(r'//|/\*|(#*)("""|")')
LITERAL_SUBSCRIPT = re.compile(r"\[\s*\d+\s*(?:\]|\.\.)")
MUTATIONS = r"append|insert|remove\w*|popLast|popFirst|sort|reverse|swapAt|replaceSubrange|merge"


def mask(text):
    """The same text with comments and string contents as spaces."""
    parts, position = [], 0
    while token := TOKEN.search(text, position):
        if token.group() == "//":
            end = text.find("\n", token.end())
            start, end = token.start(), len(text) if end < 0 else end
        elif token.group() == "/*":
            start, end, depth = token.start(), token.end(), 1
            while depth and (mark := re.compile(r"/\*|\*/").search(text, end)):
                end, depth = mark.end(), depth + (1 if mark.group() == "/*" else -1)
            end = len(text) if depth else end
        else:
            hashes, quote = token.groups()
            start, end = token.end(), string_end(text, token.end(), quote, hashes)
        parts += [text[position:start], re.sub(r"[^\n]", " ", text[start:end])]
        position = end
    return "".join(parts) + text[position:]


def string_end(text, position, quote, hashes):
    """The index after the closing quote. Skips escapes and interpolations."""
    close, escape = quote + hashes, "\\" + hashes
    while position < len(text):
        if text.startswith(escape + "(", position):
            position, depth = position + len(escape) + 1, 1
            while position < len(text) and depth:
                nested = TOKEN.match(text, position)
                if nested and nested.group(2):
                    position = string_end(text, nested.end(), nested.group(2), nested.group(1))
                    continue
                depth += {"(": 1, ")": -1}.get(text[position], 0)
                position += 1
        elif text.startswith(escape, position):
            position += len(escape) + 1
        elif text.startswith(close, position):
            return position + len(close)
        elif quote == '"' and text[position] == "\n":
            return position
        else:
            position += 1
    return position


def closing(code, opening):
    """The index of the bracket that closes the one at `opening`."""
    depth = 0
    for match in re.compile(r"[(\[{)\]}]").finditer(code, opening):
        depth += 1 if match.group() in "([{" else -1
        if depth == 0:
            return match.start()
    return len(code)


def end_of_block(code, position):
    depth = 0
    for match in re.compile(r"[{}]").finditer(code, position):
        depth += 1 if match.group() == "{" else -1
        if depth < 0:
            return match.start()
    return len(code)


def claims(condition):
    """Each expression whose count the condition states, with its known count."""
    for match in COUNT.finditer(condition):
        subject, operator, number = match.groups()
        if number is None:
            yield subject, None
        else:
            count = int(number) + (operator == ">")
            if count > 0:
                yield subject, count
    for match in NOT_EMPTY.finditer(condition):
        yield match.group(1), 1


def unguarded_subscript(code, start, end, subject, count):
    """The first subscript of `subject` that nothing but an `#expect` protects."""
    name = re.escape(subject)
    root = re.escape(re.match(r"\w+", subject).group())
    measured = rf"(?<![\w.]){name}\.(?:count|isEmpty|indices)\b"
    subscript = re.compile(rf"(?<![\w.]){name}\[\s*(\d+)\s*(?:\]|\.\.[.<])")
    # From here on the expectation no longer speaks for the expression.
    stop = re.compile(
        rf"\b(?:let|var)\s+{root}\b(?!\.)|(?<![\w.]){name}\s*=(?!=)|(?<![\w.]){root}\s*=(?!=)"
        rf"|(?<![\w.]){name}\.(?:{MUTATIONS})\("
        rf"|#require\s*\([^\n]*{measured}|\b(?:guard|if|while)\b[^\n{{]*{measured}")
    limit = stop.search(code, start, end)
    limit = limit.start() if limit else end
    for match in subscript.finditer(code, start, limit):
        if count is not None and int(match.group(1)) >= count:
            continue
        if not re.search(measured, code[statement_start(code, start, match.start()):match.start()]):
            return match.start()
    return None


def statement_start(code, start, position):
    """The start of the line that opens the brackets around `position`."""
    outermost, depth = position, 0
    for index in range(position - 1, start - 1, -1):
        character = code[index]
        if character in ")]":
            depth += 1
        elif character in "([":
            if depth == 0:
                outermost = index
            else:
                depth -= 1
        elif character in "{}" and depth == 0:
            break
    return max(start, code.rfind("\n", 0, outermost) + 1)


def findings(text):
    """(function, expression, line of the expectation, line of the subscript)"""
    if "#expect" not in text or not LITERAL_SUBSCRIPT.search(text):
        return []
    code = mask(text)
    lines = [match.start() for match in re.finditer("\n", code)]
    functions = [(m.start(), (m.group(1) or m.group(2) or "init").strip("`")) for m in FUNCTION.finditer(code)]
    found = []
    for expectation in re.finditer(r"#expect\s*\(", code):
        close = closing(code, expectation.end() - 1)
        block = end_of_block(code, close)
        for subject, count in dict.fromkeys(claims(code[expectation.end():close])):
            at = unguarded_subscript(code, close + 1, block, subject, count)
            if at is None:
                continue
            before = [name for start, name in functions if start < expectation.start()]
            row = (before[-1] if before else "-", subject,
                   bisect_right(lines, expectation.start()) + 1, bisect_right(lines, at) + 1)
            # A second claim about the same subscript is the same finding.
            if not any(other[1] == row[1] and other[3] == row[3] for other in found):
                found.append(row)
    return found


def swift_sources(root):
    for directory, names, files in os.walk(root):
        names[:] = sorted(n for n in names if not n.startswith(".") and n != "node_modules")
        for name in sorted(files):
            if name.endswith(".swift"):
                yield (Path(directory) / name).relative_to(root).as_posix()


def ledger_rows(text):
    return [tuple(line.split("\t")) for line in text.splitlines() if line and not line.startswith("#")]


def check(root):
    found = {path: findings((root / path).read_text(encoding="utf-8")) for path in swift_sources(root)}
    rows = Counter(ledger_rows((root / LEDGER).read_text(encoding="utf-8")))
    allowed, problems = Counter(rows), []
    for path, items in found.items():
        for function, subject, expected, used in items:
            row = (path, function, subject)
            if allowed[row]:
                allowed[row] -= 1
            else:
                problems.append(f"{path}:{used}: `{subject}[…]` traps when the `#expect` at line {expected} fails; "
                                "write `try #require` there")
    for row in sorted((+allowed).elements()):
        problems.append(f"{LEDGER}: no such place any more, delete the row: {' | '.join(row)}")
    return found, sum(rows.values()), problems


def main():
    if sys.argv[1:] == ["--list"]:
        for path in swift_sources(ROOT):
            for function, subject, _, _ in findings((ROOT / path).read_text(encoding="utf-8")):
                print(f"{path}\t{function}\t{subject}")
        return 0
    if sys.argv[1:]:
        print(__doc__, file=sys.stderr)
        return 2
    _, listed, problems = check(ROOT)
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    print(f"[check_expectation_subscripts] ok ({listed} places left in {LEDGER})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
