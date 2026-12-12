"""Read Swift source for the policy checks, without a compiler."""
from pathlib import Path


def code_only(text):
    """`text` with a space for each character of a comment or a string literal.

    Lines and columns stay as they are. The code in an interpolation stays too,
    because a call in it runs like any other.
    """
    out = list(text)
    end = len(text)

    def blank(start, stop):
        for place in range(start, min(stop, end)):
            if out[place] != "\n":
                out[place] = " "

    def string(start):
        """Blanks the literal at `start`, and gives the place after it."""
        place = start
        while text.startswith("#", place):
            place += 1
        pounds = text[start:place]
        quote = '"""' if text.startswith('"""', place) else '"'
        place += len(quote)
        blank(start, place)
        while place < end:
            if text.startswith(quote + pounds, place):
                blank(place, place + len(quote + pounds))
                return place + len(quote + pounds)
            if text.startswith("\\" + pounds + "(", place):
                opening = place + len(pounds) + 1
                blank(place, opening)
                place = code(opening + 1, until_parenthesis=True)
            elif text[place] == "\\" and not pounds:
                blank(place, place + 2)
                place += 2
            elif text[place] == "\n" and quote == '"':
                return place
            else:
                blank(place, place + 1)
                place += 1
        return end

    def code(place, until_parenthesis=False):
        depth = 1
        while place < end:
            if text.startswith("//", place):
                stop = text.find("\n", place)
                stop = end if stop < 0 else stop
                blank(place, stop)
                place = stop
            elif text.startswith("/*", place):
                stop = text.find("*/", place)
                stop = end if stop < 0 else stop + 2
                blank(place, stop)
                place = stop
            elif text[place] == '"' or (
                text[place] == "#" and text[place:].lstrip("#").startswith('"')
            ):
                place = string(place)
            else:
                if until_parenthesis and text[place] in "()":
                    depth += 1 if text[place] == "(" else -1
                    if depth == 0:
                        return place + 1
                place += 1
        return end

    code(0)
    return "".join(out)


def closing(code, opening):
    """The place of the bracket that closes the one at `opening`."""
    pairs = {"(": ")", "{": "}", "[": "]"}
    depth = 0
    for place in range(opening, len(code)):
        if code[place] == code[opening]:
            depth += 1
        elif code[place] == pairs[code[opening]]:
            depth -= 1
            if depth == 0:
                return place
    return len(code)


def library_files(root):
    """The Swift files that ship: the sources of the package and its platforms."""
    files = list((root / "Sources").rglob("*.swift"))
    for platform in sorted((root / "Platforms").glob("*/Sources")):
        files += platform.rglob("*.swift")
    files = [path for path in files if ".build" not in path.relative_to(root).parts]
    if not files:
        raise SystemExit(f"{root} has no Swift sources")
    return sorted(files)


def line_of(text, place):
    return text.count("\n", 0, place) + 1


def repository_root():
    return Path(__file__).resolve().parents[2]
