#!/usr/bin/env python3
"""Refuse two Swift files with the same name in Sources, Platforms and Tests.

Documents, review comments and coverage reports often cite a file by its name
without the directory. Such a citation is safe only when the name is unique.
Names that differ only in upper and lower case count as the same name.

Usage:
  python3 Scripts/check_unique_basenames.py              check this repository
  python3 Scripts/check_unique_basenames.py --self-test  prove that it fails
"""
from collections import defaultdict
from pathlib import Path
import sys
import tempfile

DIRECTORIES = ("Sources", "Platforms", "Tests")
# The compiler gives this name its meaning, so an executable cannot change it.
FIXED_NAMES = {"main.swift"}


def paths_by_name(root):
    paths = defaultdict(list)
    for directory in DIRECTORIES:
        for source in (root / directory).rglob("*.swift"):
            path = source.relative_to(root)  # the checkout itself can be below a .build directory
            if ".build" not in path.parts and path.name not in FIXED_NAMES:
                paths[path.name.lower()].append(path.as_posix())
    return paths


def repeated_basenames(paths):
    return {name: sorted(found) for name, found in sorted(paths.items()) if len(found) > 1}


def check(root):
    missing = [name for name in DIRECTORIES if not (root / name).is_dir()]
    if missing:
        sys.exit(f"[unique_basenames] no such directory: {', '.join(missing)}")
    paths = paths_by_name(root)
    if not paths:
        sys.exit("[unique_basenames] found no Swift files")
    repeated = repeated_basenames(paths)
    for found in repeated.values():
        print("error: these files have the same name:", file=sys.stderr)
        for path in found:
            print(f"  {path}", file=sys.stderr)
    if repeated:
        sys.exit("[unique_basenames] name each file after what it declares")
    print(f"[unique_basenames] ok ({len(paths)} files)")


def self_test():
    cases = [
        ("unique names", ["Sources/A/One.swift", "Tests/A/OneTests.swift"], []),
        ("two modules", ["Sources/A/One.swift", "Sources/B/Sub/One.swift"], ["one.swift"]),
        ("two directories", ["Platforms/W/Sources/A/One.swift", "Tests/A/One.swift"], ["one.swift"]),
        ("letter case", ["Sources/A/One.swift", "Sources/B/ONE.swift"], ["one.swift"]),
        ("the fixed name", ["Tests/A/main.swift", "Tests/B/main.swift"], []),
        ("other file types", ["Sources/A/README.md", "Sources/B/README.md"], []),
        ("build products", ["Sources/A/One.swift", "Platforms/W/.build/One.swift"], []),
    ]
    for label, files, expected in cases:
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch) / ".build/checkout"
            for file in files:
                (root / file).parent.mkdir(parents=True, exist_ok=True)
                (root / file).write_text("")
            actual = list(repeated_basenames(paths_by_name(root)))
        if actual != expected:
            sys.exit(f"[unique_basenames] self-test failed: {label}: {actual} is not {expected}")
    print(f"[unique_basenames] self-test ok ({len(cases)} cases)")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    elif sys.argv[1:]:
        sys.exit(__doc__)
    else:
        check(Path(__file__).resolve().parents[1])
