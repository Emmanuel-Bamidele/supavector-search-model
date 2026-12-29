from __future__ import annotations

import math
import re
import unicodedata

from ._passage import Passage

_WORD = re.compile(r"[^\W_]+")


def terms(text: str) -> list[str]:
    """Words without case, accents and common endings, so that "Notices" finds "notice"."""
    plain = "".join(one for one in unicodedata.normalize("NFD", text) if not unicodedata.combining(one)).casefold()
    out = []
    for word in _WORD.findall(plain):
        for end in ("ing", "ies", "ed", "es", "s"):
            if len(word) > len(end) + 3 and word.endswith(end):
                word = word[: -len(end)] + ("y" if end == "ies" else "")
                break
        else:
            if len(word) > 4 and word.endswith("e"):
                word = word[:-1]
        out.append(word)
    return out


#: Words that say nothing about what a text is about.
_COMMON = frozenset(terms(
    "a an and are as at be by did do does for from has have how i in is it its me my of on or our that the their "
    "this to was we what when where which who why will with you your"))


class Words:
    """Finds passages by their words (BM25, the method of most search engines). Names, numbers and rare words are
    found this way, and it needs no model. The passages are read once, so many questions can be asked of them."""

    def __init__(self, passages: list[Passage]):
        self.passages = list(passages)
        # Where each word stands, and how often.
        self._places: dict[str, list[tuple[int, int]]] = {}
        self._lengths: list[int] = []
        for at, passage in enumerate(self.passages):
            found = terms(passage.source + " " + passage.text)
            counts: dict[str, int] = {}
            for one in found:
                if one not in _COMMON:
                    counts[one] = counts.get(one, 0) + 1
            for term, count in counts.items():
                self._places.setdefault(term, []).append((at, count))
            self._lengths.append(len(found))
        self._usual = max(1.0, sum(self._lengths) / len(self.passages)) if self.passages else 1.0

    def best(self, query: str, count: int = 6) -> list[int]:
        """The passages that fit the words of a question best, as places in ``passages``, the best first. A passage
        that has none of the words is left out."""
        scores: dict[int, float] = {}
        # In a fixed order, so that the same question gives the same sums every time.
        for term in sorted(set(terms(query)) - _COMMON):
            found = self._places.get(term)
            if not found:
                continue
            rare = math.log(1 + (len(self.passages) - len(found) + 0.5) / (len(found) + 0.5))
            for at, often in found:
                scores[at] = scores.get(at, 0.0) + rare * often * 2.2 / (often + 1.2 * (0.25 + 0.75 * self._lengths[at] / self._usual))
        return sorted(scores, key=lambda at: (-scores[at], at))[: max(0, count)]
