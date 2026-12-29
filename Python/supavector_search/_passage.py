from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Optional

_LINE_END = re.compile("\r\n|[\n\r\x0b\x0c\x85\u2028\u2029]")
_PAGE = re.compile(r"\[Page (\d+)\]")


@dataclass(frozen=True)
class Passage:
    """A piece of a text, of about 120 words, and the place where it stands."""

    text: str
    #: Where the text is from, such as the name of a file. The search by words reads it too.
    source: str = ""
    #: The first line, counted from 1.
    line: int = 1
    page: Optional[int] = None


def passages(text: str, source: str = "") -> list[Passage]:
    """Cuts a text into passages of about 120 words, at the ends of lines. A line that reads ``[Page 7]`` starts
    page 7, for texts that were taken out of a PDF page by page."""
    out: list[Passage] = []
    lines: list[str] = []
    words, first, page = 0, 1, None

    def close(following: int) -> None:
        nonlocal lines, words, first
        whole = "\n".join(lines)
        if whole.strip():
            out.append(Passage(text=whole, source=source, line=first, page=page))
        lines, words, first = [], 0, following

    for at, line in enumerate(_LINE_END.split(text)):
        number = _PAGE.fullmatch(line)
        if number:
            close(at + 2)
            page = int(number.group(1))
            continue
        # One line can be a whole chapter.
        rest = line.split(" ")
        while True:
            part, rest = rest[:160], rest[160:]
            lines.append(" ".join(part))
            words += len(part)
            if words >= 120 or (words >= 60 and not line.strip()):
                close(at + 2 if not rest else at + 1)
            if not rest:
                break
    close(0)
    return out
