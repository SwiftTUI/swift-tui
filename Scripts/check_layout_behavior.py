#!/usr/bin/env python3
"""Keep switches on LayoutBehavior exhaustive so new cases require a decision.

Recognizes layoutBehavior members, named LayoutBehavior parameters and locals,
and the enum's own comparisons. This is a source check, without type inference.
"""
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
from swift_source import closing, code_only, library_files, line_of, repository_root  # noqa: E402

SWITCH = re.compile(r"\bswitch\s+\(?\s*((?:\w+\s*\.\s*)*\w+)\s*\)?\s*\{")
BINDING = re.compile(
    r"\b(\w+)\s*:\s*(?:inout\s+)?LayoutBehavior\b"
    r"|\b(?:let|var)\s+(\w+)\s*=\s*(?:\w+\.)*layoutBehavior\b"
)


def switches(text, in_enum=False):
    """Yield each switch location and the location of its own default, if any."""
    code = code_only(text)
    names = {"layoutBehavior"}
    names.update(name or alias for name, alias in BINDING.findall(code))
    if in_enum:
        names.update(("self", "lhs", "rhs"))
    for match in SWITCH.finditer(code):
        if match[1].split(".")[-1].strip() not in names:
            continue
        start = match.end()
        end = closing(code, start - 1)
        # Ignore nested switches, closures and dictionary subscripts.
        for token in re.finditer(r"[{\[(]|\bdefault\s*:", code[start:end]):
            place = match.end() + token.start()
            if place < start:
                continue
            if token[0].startswith("default"):
                yield line_of(text, match.start()), line_of(text, place)
                break
            start = closing(code, place) + 1
        else:
            yield line_of(text, match.start()), None


def self_test():
    example = '''
      // switch item.layoutBehavior { default: }
      let note = "switch layoutBehavior { default: }"
      switch item.layoutBehavior {
      case .stack:
        switch axis { default: break }
        counts[axis, default: 0] += 1
      }
      switch layoutBehavior { case .frame: break; default: break }
      let kind = item.layoutBehavior
      switch kind { default: break }
      func f(_ mode: LayoutBehavior) {
        switch mode { @unknown default: break }
      }
    '''
    if list(switches(example)) != [(4, None), (9, 9), (11, 11), (13, 13)]:
        raise SystemExit("LayoutBehavior switch self-test failed")


def main():
    self_test()
    root = repository_root()
    total = failures = 0
    for path in library_files(root):
        text = path.read_text()
        if "switch" not in text or "layoutbehavior" not in text.lower():
            continue
        for line, fallback in switches(text, path.name == "LayoutBehavior.swift"):
            total += 1
            if fallback is not None:
                print(f"{path.relative_to(root)}:{fallback}: name every LayoutBehavior case "
                      f"in the switch on line {line}")
                failures += 1
    print(f"LayoutBehavior switches checked: {total}, defaults: {failures}")
    return int(not total or failures != 0)


if __name__ == "__main__":
    sys.exit(main())
