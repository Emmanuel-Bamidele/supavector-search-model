"""Measures the Python version the same way as the Swift one: by words alone, by meaning alone, and by both.
How to run it, and what the numbers mean: BENCHMARKS.md.

    python Python/benchmark.py [--ollama http://127.0.0.1:11434] [--data .build/benchmark-data] [own scifact nfcorpus]
"""

import json
import math
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from supavector_search import Meaning, Ollama, Passage, Search, Trouble, Words, passages

REPOSITORY = Path(__file__).resolve().parent.parent


class Random:
    """The same pages as the Swift benchmark makes, on every computer."""

    def __init__(self, state):
        self.state = state

    def below(self, limit):
        self.state = (self.state + 0x9E3779B97F4A7C15) & 0xFFFFFFFFFFFFFFFF
        mixed = self.state
        mixed = ((mixed ^ (mixed >> 30)) * 0xBF58476D1CE4E5B9) & 0xFFFFFFFFFFFFFFFF
        mixed = ((mixed ^ (mixed >> 27)) * 0x94D049BB133111EB) & 0xFFFFFFFFFFFFFFFF
        return (mixed ^ (mixed >> 31)) % limit

    def shuffled(self, every):
        every = list(every)
        for at in range(len(every) - 1, 0, -1):
            other = self.below(at + 1)
            every[at], every[other] = every[other], every[at]
        return every


#: What the model failed to answer. The package goes on by words then, and a benchmark must not: its numbers
#: would be those of another search.
FAULTS = []


def surely(work):
    """Does it again if the model failed meanwhile, and gives up with the reason after the fourth time."""
    for attempt in range(1, 5):
        FAULTS.clear()
        result = work()
        if not FAULTS:
            return result
        if attempt == 4:
            raise Trouble(f"The model did not answer. {FAULTS[-1]}")
        print(f"\nThe model did not answer ({FAULTS[-1]}). Once more.", file=sys.stderr)
        time.sleep(3)


def own(search):
    """Each right sentence stands at the end of a page of unrelated text, among 250 pages that have nothing to find."""
    data = json.loads((REPOSITORY / "Sources/benchmark/questions.json").read_text(encoding="utf-8"))
    random = Random(7)
    pages = ["\n".join(random.shuffled(data["filler"])[:6] + [pair["passage"]]) for pair in data["pairs"]]
    pages += ["\n".join(random.shuffled(data["filler"])[:7]) for _ in range(250)]
    texts = Words(passages("\n\n".join(random.shuffled(pages)), source="handbook.txt"))
    count = len(data["pairs"])

    print("## Our own questions\n")
    print(f"{count} questions, {len(texts.passages)} passages. Found = the right passage is among the 10 that come back.\n")
    print("| Search | Recall@10 | nDCG@10 | Found | In first place |\n|---|---|---|---|---|")
    missed = []
    for name, by_meaning, by_words in (("Words only", 0, 10), ("Meaning only", 10, 0), ("Meaning and words (5 + 5, the default)", 5, 5)):
        found = first = 0
        gain = 0.0
        for pair in data["pairs"]:
            came = surely(lambda: search.find_passages(pair["question"], texts, by_meaning, by_words))
            place = next((at for at, one in enumerate(came) if pair["passage"] in one.text), None)
            found += place is not None
            first += place == 0
            gain += 0 if place is None else 1 / math.log2(place + 2)
            if place is None and by_meaning == 5:
                missed.append(pair["question"])
        print(f"| {name} | {found / count:.3f} | {gain / count:.3f} | {found} of {count} | {first} of {count} |")
    print("\nMissed by meaning and words: " + (", ".join(f"“{one}”" for one in missed) or "none"))
    answered = sum(bool(surely(lambda: search.find_passages(question, texts))) for question in data["unanswered"])
    print(f"\nQuestions that the text does not answer: passages came back for {answered} of {len(data['unanswered'])}.\n")


def beir(name, folder, search):
    """A test set in the format of BEIR: corpus.jsonl, queries.jsonl and qrels/test.tsv."""
    def lines(file):
        if not (folder / file).exists():
            raise Trouble(f"{folder / file} is missing. Scripts/benchmark.sh downloads the test sets.")
        return [json.loads(line) for line in (folder / file).read_bytes().split(b"\n") if line]

    documents, asked = lines("corpus.jsonl"), lines("queries.jsonl")
    # Which documents answer which question, and how well.
    right = {}
    for line in (folder / "qrels/test.tsv").read_text(encoding="utf-8").splitlines()[1:]:
        parts = line.split("\t")
        if len(parts) == 3 and int(parts[2]) > 0:
            right.setdefault(parts[0], {})[parts[1]] = int(parts[2])
    queries = [one for one in asked if one["_id"] in right]

    cut = []
    for one in documents:
        cut += passages("\n\n".join(part for part in (one.get("title") or "", one["text"]) if part), source=one["_id"])
    texts = Words(cut)
    prepared = 0.0
    for at in range(0, len(cut), 500):
        start = time.perf_counter()
        surely(lambda: search.meaning.prepare(cut[at:at + 500]))
        prepared += time.perf_counter() - start
        print(f"\r{name}: {min(at + 500, len(cut))} of {len(cut)} passages read", end="", file=sys.stderr, flush=True)
    print(file=sys.stderr)

    print(f"## {name}\n")
    print(f"{len(queries)} questions, {len(documents)} documents in {len(cut)} passages. The model read them in {prepared:.0f} s.\n")
    print("| Search | nDCG@10 | Recall@10 | A right document in the first 10 | Time per question |\n|---|---|---|---|---|")
    # Enough passages for ten different documents.
    for way, by_meaning, by_words in (("Words only", 0, 40), ("Meaning only", 40, 0), ("Meaning and words", 40, 40)):
        gain = recall = taken = 0.0
        hit = 0
        for query in queries:
            def once():
                start = time.perf_counter()
                return search.find_passages(query["text"], texts, by_meaning, by_words), time.perf_counter() - start

            came, took = surely(once)
            taken += took
            first = []
            for one in came:
                if one.source not in first and len(first) < 10:
                    first.append(one.source)
            scores = right[query["_id"]]
            got = sum(scores.get(one, 0) / math.log2(at + 2) for at, one in enumerate(first))
            most = sum(score / math.log2(at + 2) for at, score in enumerate(sorted(scores.values(), reverse=True)[:10]))
            found = sum(one in scores for one in first)
            gain += got / most
            recall += found / len(scores)
            hit += found > 0
        print(f"| {way} | {gain / len(queries):.3f} | {recall / len(queries):.3f} | {hit} of {len(queries)} | {taken / len(queries) * 1000:.0f} ms |")
    print()


def main():
    arguments = sys.argv[1:]

    def option(name, usual):
        if name in arguments[:-1]:
            at = arguments.index(name)
            value = arguments[at + 1]
            del arguments[at:at + 2]
            return value
        return usual

    address = option("--ollama", Ollama.USUAL)
    model = option("--model", Meaning.MODEL)
    data = Path(option("--data", ".build/benchmark-data"))
    ollama = Ollama(address)

    def embed(texts):
        try:
            return ollama.embed(texts, model)
        except Exception as fault:
            FAULTS.append(fault)
            raise

    try:
        ollama.start()
        if not ollama.has(model):
            ollama.pull(model, lambda share: print(f"\rDownloading the search model through Ollama: {share:.0%}", end="", file=sys.stderr, flush=True))
        # The public test sets are longer than what the package takes by default.
        meaning = Meaning(most_sentences=1_000_000, embed=embed)
        meaning.check()
        print(f"Model: {model} through Ollama at {address}, Python {sys.version_info[0]}.{sys.version_info[1]}\n")
        for name in arguments or ["own", "scifact", "nfcorpus"]:
            own(Search(meaning)) if name == "own" else beir(name, data / name, Search(meaning))
    except Trouble as trouble:
        sys.exit(f"benchmark: {trouble}")


if __name__ == "__main__":
    main()
