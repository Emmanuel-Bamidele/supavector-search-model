from __future__ import annotations

import array
import math
import operator
import re
import threading
import time
from typing import Callable, Optional, Sequence, Union

from ._ollama import Ollama, Trouble
from ._passage import Passage, passages as cut_into_passages

try:  # Not needed. With it, long texts are compared faster.
    import numpy
except ImportError:  # pragma: no cover
    numpy = None

_PARAGRAPH = re.compile(r"\n\s*\n|\n(?=\s*(?:[-*•‣]|\d+[.)])\s)")
_LINE_END = re.compile(r"\s*\n\s*")
_STOP = re.compile(r"[.!?…]+[\"”’')\]]*\s+")
_OPENING = "\"“‘'(["
#: A point after these does not end a sentence.
_SHORT = frozenset(
    "mr mrs ms dr prof sr jr st vs etc no nr fig eq al ca cf inc ltd co approx e.g i.e "
    "jan feb mar apr jun jul aug sep sept oct nov dec".split())


def _in_sentences(line: str):
    start = 0
    for stop in _STOP.finditer(line):
        following = line[stop.end():stop.end() + 2].lstrip(_OPENING)[:1]
        if not (following.isupper() or following.isdigit()):
            continue
        before = line[start:stop.start()].split()
        last = before[-1].lstrip(_OPENING).lower() if before else ""
        if stop.group().startswith(".") and (last in _SHORT or (len(last) == 1 and last.isalpha())):
            continue
        yield line[start:stop.end()]
        start = stop.end()
    yield line[start:]


def sentences(text: str) -> list[str]:
    """The sentences of a passage. Lines of a paragraph belong together, as in the text of a PDF. A heading or
    another short piece goes with the sentence after it, because it says what that is about."""
    out: list[str] = []
    waiting = ""
    for paragraph in _PARAGRAPH.split(text):
        for sentence in _in_sentences(_LINE_END.sub(" ", paragraph)):
            one = (waiting + " " + sentence).split()
            waiting = ""
            if len(one) < 5:
                waiting = " ".join(one)
                continue
            # The model reads only the beginning of long ones.
            for start in range(0, len(one), 80):
                out.append(" ".join(one[start:start + 80]))
    if waiting:
        out.append(waiting)
    return out


def _unit(vector: Sequence[float]):
    long = math.sqrt(sum(one * one for one in vector))
    if numpy is not None:
        made = numpy.asarray(vector, dtype=numpy.float32)
        return made / long if long > 0 else made
    return array.array("f", (one / long for one in vector) if long > 0 else vector)


_dot = getattr(math, "sumprod", None) or (lambda a, b: sum(map(operator.mul, a, b)))


class _Work(threading.Thread):
    def __init__(self, do: Callable[[], None]):
        super().__init__(daemon=True)
        self._do = do
        self.error: Optional[BaseException] = None

    def run(self) -> None:
        try:
            self._do()
        except BaseException as error:  # handed to the one who waits
            self.error = error


class Meaning:
    """Finds passages by what they mean, because people ask in other words than texts are written in: "having a
    baby" for "parental leave". A small model turns each sentence into numbers, and sentences that mean the same get
    similar ones. The model is all-MiniLM-L6-v2 by the Sentence Transformers project (Apache 2.0). It is not part of
    this package: Ollama downloads it and runs it on this computer.

    Nobody has to set it up. At the first search that finds no model, Ollama is started if it is installed, and the
    model is downloaded (46 MB, once). Until it is here, ``best`` gives None, and ``Search`` goes on by words.

    ``makes_ready=False`` leaves Ollama and the download to you: then nothing is started or downloaded unless you
    call ``make_ready``. ``embed`` is another way to get the numbers of texts: a function that takes a list of texts
    and gives one list of numbers for each, in the same order.
    """

    #: The name of all-MiniLM-L6-v2 in Ollama.
    MODEL = "all-minilm:22m"
    #: Below this likeness, a sentence and a question have nothing to do with each other.
    LEAST = 0.2

    def __init__(self, model: str = MODEL, ollama: Union[str, Ollama] = Ollama.USUAL, most_sentences: int = 30_000,
                 makes_ready: bool = True, embed: Optional[Callable[[list[str]], Sequence[Sequence[float]]]] = None):
        #: Longer texts than this are not searched by meaning: 30,000 sentences are about ten long books.
        self.most_sentences = most_sentences
        self._set_up: Optional[Callable[[Optional[Callable[[float], None]]], None]] = None
        if embed is not None:
            self._embed = embed
        else:
            server = ollama if isinstance(ollama, Ollama) else Ollama(ollama)
            self._embed = lambda texts: server.embed(texts, model)

            def set_up(progress):
                server.start()
                if not server.has(model):
                    server.pull(model, progress)

            self._set_up = set_up
        self._makes_ready = makes_ready and self._set_up is not None
        # What was worked out already, by sentence. Most questions are about the same texts as the one before.
        self._known: dict[str, object] = {}
        # The sentences of the passages that were searched before.
        self._cut: dict[str, list[str]] = {}
        self._lock = threading.Lock()
        self._making: Optional[_Work] = None
        self._last_try: Optional[float] = None

    def check(self) -> None:
        """Raises what is wrong if the model cannot be asked, such as when Ollama is not running or the model is not
        downloaded. Changes nothing."""
        given = self._embed(["ready"])
        if len(given) == 0 or len(given[0]) == 0:
            raise Trouble("The search model gave no answer.")

    def make_ready(self, progress: Optional[Callable[[float], None]] = None) -> None:
        """Gets the search by meaning ready and waits for it: starts Ollama if it is installed and does not run, and
        downloads the model if it is not here (46 MB, once). ``progress`` gets the share of the download that is
        here, from 0 to 1. Raises what stands in the way, such as that Ollama is not installed."""
        if self._set_up is not None:
            work = self._start(progress)
            work.join()
            if work.error is not None:
                raise work.error
        self.check()

    def _start(self, progress=None) -> _Work:
        with self._lock:
            if self._making is None or not self._making.is_alive():
                set_up = self._set_up
                self._making = _Work(lambda: set_up(progress))
                self._making.start()
            return self._making

    def _make_ready_later(self) -> None:
        # Not more often than once a minute: the user may install Ollama meanwhile.
        if not self._makes_ready or (self._last_try is not None and time.monotonic() - self._last_try < 60):
            return
        self._last_try = time.monotonic()
        self._start()

    def best(self, questions: list[str], passages: list[Passage], count: int) -> Optional[list[int]]:
        """The passages that fit one of the questions best, as places in the list, the best first. None if it cannot
        be told: the model is not here, or the passages have too many sentences."""
        parts = [self._sentences(one.text) for one in passages]
        if not questions or not passages or sum(map(len, parts)) > self.most_sentences:
            return None
        try:
            # A question that the model cannot read cannot be searched by meaning.
            asked = [one for one in self._vectors(questions) if one is not None]
            if not asked:
                return None
            every = self._vectors([one for part in parts for one in part])
        except Exception:
            self._make_ready_later()
            return None
        scores: list[float] = []
        at = 0
        if numpy is not None and every:
            # One sentence that fits is enough: a passage is mostly about other things.
            nothing = numpy.zeros_like(asked[0])
            near = (numpy.stack([nothing if one is None else one for one in every]) @ numpy.stack(asked).T).max(axis=1)
            near[[one is None for one in every]] = -1.0
            for part in parts:
                scores.append(float(near[at:at + len(part)].max()) if part else -1.0)
                at += len(part)
        else:
            for part in parts:
                scores.append(max((_dot(one, question) for one in every[at:at + len(part)] if one is not None for question in asked), default=-1.0))
                at += len(part)
        fitting = [place for place, score in enumerate(scores) if score >= self.LEAST]
        return sorted(fitting, key=lambda place: (-scores[place], place))[:max(0, count)]

    def prepare(self, passages: Union[str, list[Passage]]) -> None:
        """Works out the numbers of passages, or of a text, before anybody asks, so that the first search is quick."""
        if isinstance(passages, str):
            passages = cut_into_passages(passages)
        every = [one for passage in passages for one in self._sentences(passage.text)]
        if len(every) <= self.most_sentences:
            try:
                self._vectors(every)
            except Exception:
                pass

    def _numbers(self, part: list[str]) -> list:
        """The numbers of sentences, as the model gives them. If it fails for these and still answers otherwise, the
        halves are asked, until the sentence that it cannot read is alone. That one gets no numbers and fits nothing,
        so that it does not turn off the search by meaning for all others."""
        try:
            given = self._embed(part)
            if len(given) != len(part):
                raise Trouble("The search model gave too few answers.")
            return [(text, _unit(vector)) for text, vector in zip(part, given)]
        except Exception:
            # If the model does not answer at all, it is not about these sentences.
            try:
                self.check()
            except Exception:
                pass
            else:
                if len(part) == 1:
                    return [(part[0], None)]
                half = len(part) // 2
                return self._numbers(part[:half]) + self._numbers(part[half:])
            raise

    def _sentences(self, text: str) -> list[str]:
        known = self._cut.get(text)
        if known is None:
            if len(self._cut) >= self.most_sentences:
                self._cut = {}
            known = self._cut[text] = sentences(text)
        return known

    def _vectors(self, texts: list[str]) -> list:
        # In a fixed order, so that the model is asked the same way every time.
        new = sorted({one for one in texts if one not in self._known})
        if len(self._known) + len(new) > self.most_sentences * 2:
            wanted = set(texts)
            self._known = {text: vector for text, vector in self._known.items() if text in wanted}
        found: dict[str, object] = {}
        for start in range(0, len(new), 256):
            for text, vector in self._numbers(new[start:start + 256]):
                found[text] = self._known[text] = vector
        # Another search may have made room meanwhile.
        return [found[one] if one in found else self._known[one] for one in texts]
