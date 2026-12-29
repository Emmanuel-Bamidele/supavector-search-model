from __future__ import annotations

import os
from typing import Optional, Union

from ._files import passages_in
from ._meaning import Meaning
from ._passage import Passage
from ._words import Words

_USUAL = object()


class Search:
    """Finds the texts that answer a question, by meaning and by words together. Meaning finds what is said in other
    words. Words find names and numbers, which a model does not tell apart well.

    Unless told otherwise, the model is all-MiniLM-L6-v2 in Ollama on this computer. ``Search(meaning=None)``
    searches by words alone.
    """

    def __init__(self, meaning: Optional[Meaning] = _USUAL):  # type: ignore[assignment]
        self.meaning: Optional[Meaning] = Meaning() if meaning is _USUAL else meaning

    def places(self, question: str, texts: Words, by_meaning: int = 5, by_words: int = 5) -> list[int]:
        """The passages that fit a question best, as places in ``texts.passages``: the nearest in meaning and the best
        by words take turns, and the first is one by meaning. If the model cannot be asked, the search goes on by
        words alone."""
        words = texts.best(question, by_words)
        meant: list[int] = []
        if self.meaning is not None and by_meaning > 0 and any(one.isalpha() for one in question):
            meant = self.meaning.best([question[:600]], texts.passages, by_meaning) or []
        best: list[int] = []
        for at in range(max(len(words), len(meant))):
            for one in (meant[at:at + 1] + words[at:at + 1]):
                if one not in best:
                    best.append(one)
        return best

    def find(self, question: str, among: list[str], by_meaning: int = 5, by_words: int = 5) -> list[int]:
        """For texts of any kind, such as products, notes, messages or records. Each text is one thing to find,
        however long it is. Gives the places of the best ones in the list, the best first."""
        return self.places(question, Words([Passage(text=one) for one in among]), by_meaning, by_words)

    def find_passages(self, question: str, passages: Union[Words, list[Passage]], by_meaning: int = 5, by_words: int = 5) -> list[Passage]:
        """For long texts that were cut into passages. For many questions about the same texts, make ``Words`` of
        the passages once and search in that."""
        texts = passages if isinstance(passages, Words) else Words(passages)
        return [texts.passages[at] for at in self.places(question, texts, by_meaning, by_words)]

    def find_in_files(self, question: str, files: list[Union[str, os.PathLike]], by_meaning: int = 5, by_words: int = 5) -> list[Passage]:
        """For files and folders, which are read anew each time. Raises ``Trouble`` if one of them is not there or
        cannot be read."""
        return self.find_passages(question, passages_in(files), by_meaning, by_words)
