#!/usr/bin/env python3
"""What check_expectation_subscripts.py refuses, and what it leaves alone."""
from pathlib import Path
import tempfile
import unittest

from check_expectation_subscripts import LEDGER, check, findings, mask


def found(body, parameters=""):
    """(expression, line of the expectation, line of the subscript), in a test function."""
    text = f"@Test func example({parameters}) throws {{\n{body}\n}}\n"
    return [(subject, expected - 1, used - 1) for _, subject, expected, used in findings(text)]


class Refused(unittest.TestCase):
    def test_each_count_expectation(self):
        for condition in ("rows.count == 3", "rows.count >= 3", "rows.count > 2", "rows.count == expected",
                          "!rows.isEmpty", "ready && rows.count == 3", "rows.count == 3, \"rows\""):
            index = 0 if "isEmpty" in condition else 2
            self.assertEqual(found(f"  #expect({condition})\n  #expect(rows[{index}] == 1)"), [("rows", 1, 2)], condition)

    def test_each_place_of_the_subscript(self):
        for use in ("let last = rows[2]", "if ready { use(rows[2]) }", "run { #expect(rows[2] == 1) }",
                    "guard case .text(let text) = rows[2] else { return }", "let tail = rows[1...]",
                    "#expect(other.count == 3 && rows[2] == 1)", "#expect(rows[2].count == 2)",
                    "#expect(\n    title\n      == rows[2])"):
            self.assertEqual(found(f"  #expect(rows.count == 3)\n  let between = 0\n  {use}")[0][:2], ("rows", 1), use)

    def test_a_path_and_a_nested_row(self):
        self.assertEqual(found("  #expect(frame.surface.lines.count == 2)\n  #expect(frame.surface.lines[1] == x)"),
                         [("frame.surface.lines", 1, 2)])
        self.assertEqual(found("  #expect(lines[0].cells.count == 2)\n  #expect(lines[0].cells[1] == x)"),
                         [("lines[0].cells", 1, 2)])

    def test_an_expectation_in_a_closure(self):
        self.assertEqual(found("  run {\n    #expect(rows.count == 1)\n    use(rows[0])\n  }"), [("rows", 2, 3)])


class LeftAlone(unittest.TestCase):
    def test_a_guard_before_the_subscript(self):
        for guard in ("try #require(rows.count == 3)", "let first = try #require(rows.count == 3 ? rows : nil)",
                      "guard rows.count == 3 else { return }", "guard !rows.isEmpty else { return }",
                      "if rows.count < 3 { return }"):
            self.assertEqual(found(f"  #expect(rows.count == 3)\n  {guard}\n  #expect(rows[2] == 1)"), [], guard)
        self.assertEqual(found("  try #require(rows.count == 3)\n  #expect(rows[2] == 1)"), [])

    def test_a_statement_that_tests_the_count_itself(self):
        self.assertEqual(found("  #expect(rows.count == 3 && rows[2] == 1)"), [])
        self.assertEqual(found("  #expect(rows.count == 3)\n  #expect(rows.count == 3 && rows[2] == 1)"), [])
        self.assertEqual(found("  #expect(rows.count == 3)\n  let last = rows.count == 3 ? rows[2] : nil"), [])

    def test_an_expression_that_changed(self):
        for change in ("rows = next()", "let rows = next()", "rows.append(4)", "rows.removeAll()"):
            self.assertEqual(found(f"  #expect(rows.count == 1)\n  {change}\n  #expect(rows[0] == 1)"), [], change)
        self.assertEqual(found("  #expect(frame.rows.count == 1)\n  frame = next()\n  #expect(frame.rows[0] == 1)"), [])

    def test_a_subscript_that_the_count_does_not_cover(self):
        self.assertEqual(found("  #expect(rows.count == 1)\n  #expect(rows[1] == 1)"), [])
        self.assertEqual(found("  #expect(rows.count == 0)\n  #expect(rows[0] == 1)"), [])
        self.assertEqual(found("  #expect(rows.isEmpty)\n  #expect(rows[0] == 1)"), [])

    def test_another_expression_or_another_block(self):
        self.assertEqual(found("  #expect(rows.count == 3)\n  #expect(other.rows[2] == 1)\n  #expect(arrows[2] == 1)"), [])
        self.assertEqual(found("  #expect(rows.count == 3)\n  #expect(rows[index] == 1)\n  #expect(rows[\"a\"] == 1)"), [])
        self.assertEqual(found("  run { #expect(rows.count == 3) }\n  #expect(rows[2] == 1)"), [])
        self.assertEqual(findings("func a() {\n  #expect(rows.count == 3)\n}\nfunc b() {\n  use(rows[2])\n}\n"), [])

    def test_comments_and_strings(self):
        self.assertEqual(found("  // #expect(rows.count == 3)\n  #expect(rows[2] == 1)"), [])
        self.assertEqual(found("  #expect(rows.count == 3, \"got \\(rows[2])\")\n  // rows[2]\n  log(\"rows[2]\")"), [])
        self.assertEqual(found('  let text = """\n    #expect(rows.count == 3)\n    """\n  #expect(rows[2] == 1)'), [])


class Scanner(unittest.TestCase):
    def test_masking_keeps_every_position(self):
        text = 'a /* b /* c */ " */ d "e\\(f("}"))g" // h\n#"i " \\#(j) "# k """\n l "m" {\n""" n'
        masked = mask(text)
        self.assertEqual(len(masked), len(text))
        self.assertEqual([masked.count(c) for c in "adkn"], [1, 1, 1, 1])
        self.assertFalse(set("bcefghijlm{}") & set(masked))
        self.assertEqual([i for i, c in enumerate(masked) if c == "\n"], [i for i, c in enumerate(text) if c == "\n"])


class Ledger(unittest.TestCase):
    def test_the_list_is_exact(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("Tests/CaseTests/Case.swift", "Scripts/data/x", ".build/checkouts/Tests/Copy.swift"):
                (root / name).parent.mkdir(parents=True, exist_ok=True)
            case = "@Test func old() {\n  #expect(rows.count == 2)\n  #expect(rows[1] == 1)\n}\n"
            (root / "Tests/CaseTests/Case.swift").write_text(case)
            (root / ".build/checkouts/Tests/Copy.swift").write_text(case)
            ledger = root / LEDGER
            ledger.write_text("# A comment.\n")

            # A new place is refused, with the two lines that make it.
            [problem] = check(root)[2]
            self.assertIn("Tests/CaseTests/Case.swift:3: `rows[…]` traps when the `#expect` at line 2 fails", problem)
            # A listed place is not, wherever it moves in its file.
            ledger.write_text("Tests/CaseTests/Case.swift\told\trows\n")
            self.assertEqual(check(root)[2], [])
            (root / "Tests/CaseTests/Case.swift").write_text("import Testing\n\n" + case)
            self.assertEqual(check(root)[2], [])
            # One row excuses one place.
            (root / "Tests/CaseTests/Case.swift").write_text(case + case.replace("old", "new"))
            self.assertEqual(len(check(root)[2]), 1)
            # A repaired place must leave the list.
            (root / "Tests/CaseTests/Case.swift").write_text(case.replace("#expect(rows.count", "try #require(rows.count"))
            [problem] = check(root)[2]
            self.assertIn("delete the row: Tests/CaseTests/Case.swift | old | rows", problem)


if __name__ == "__main__":
    unittest.main()
