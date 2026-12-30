# SupaVector Search Model

Version 1.0. Part of [SupaVector](https://github.com/Emmanuel-Bamidele/supavector) ([supavector.com](https://supavector.com)), created by [Emmanuel Bamidele](https://github.com/Emmanuel-Bamidele).

Search for your project, used like a model: a question and your texts go in, the texts that answer it come out. It searches by meaning and by words together, and it runs on your own computer, with no server, no account and no key. There is a Swift version and a Python version.

```python
from supavector_search import Search

products = ["Waterproof jacket with a hood", "Espresso machine with a milk frother", "USB-C charging cable, 2 m",
            "Wooden chess set", "Desk lamp with a dimmer"]
search = Search()
search.find("something to wear in the rain", among=products)        # [0]
search.find("a gift for someone who loves coffee", among=products)  # [1]
# the places of the texts that fit, the best first
```

```swift
import SupaVectorSearch

let products = ["Waterproof jacket with a hood", "Espresso machine with a milk frother", "USB-C charging cable, 2 m",
                "Wooden chess set", "Desk lamp with a dimmer"]
let best = await Search().find("something to wear in the rain", among: products)   // [0]
```

People ask in other words than texts are written in. "Something to wear in the rain" shares no word with "Waterproof jacket with a hood", so a search by words does not find it. A search by meaning does. Names and numbers such as "order QX-7741" are the other way round, so this does both and gives the best of each.

## How well it finds

| nDCG@10 | Words only | Meaning only | Meaning and words |
|---|---|---|---|
| Our own 48 questions | 0.067 | **0.872** | 0.861 |
| SciFact | 0.673 | 0.678 | **0.705** |
| NFCorpus | 0.322 | 0.322 | **0.332** |

nDCG@10 says how many of the right texts are among the first ten results and how near the top they stand, from 0 to 1; the best of each row is bold. We wrote the 48 questions ourselves, to share almost no word with their answer. SciFact and NFCorpus are public test sets of scientific and medical texts, where a search by words is already good. Measured with the Swift version on a Mac with an Apple M5 Pro. The Python version, the method and a comparison with other models: [BENCHMARKS.md](BENCHMARKS.md).

## What is inside

- **Our code**, under the MIT license, in Swift and in Python: it cuts texts into passages and sentences, searches them by words (BM25), compares them by meaning, and puts the two results together.
- **Not inside: the model that turns sentences into numbers.** That is [all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2) by the Sentence Transformers project, under the Apache 2.0 license. We did not train or change it. [Ollama](https://ollama.com) downloads it (46 MB) and runs it on your computer.

## In the usual terms

- **Vectors: yes.** The model turns each sentence of your texts into a vector of 384 numbers (an embedding), and the question too. Sentences are compared with the question by cosine similarity, and a passage counts as much as its nearest sentence.
- **Hybrid search: yes.** A search by words (BM25) runs next to the search by vectors. The two lists of results are put together by turns, meaning first; no scores are mixed.
- **RAG: the retrieval part.** It finds the passages that answer a question and gives them back. It does not write an answer. In a RAG set-up, you hand its results to the language model of your choice.
- **HNSW: no.** There is no approximate index and no vector database. The question is compared with every sentence exactly, in memory, so nothing is missed that an index would have skipped.
- **Nothing is saved to disk.** The vectors live in memory while your program runs. After a restart, the model reads the texts again.

This is right for the documents of a project, a list of products or a folder of files; see [Limits](#limits) for how much. For millions of texts that must stay indexed between runs, a vector database with an index such as HNSW is the better choice, and this is not made to replace one.

## Add it to your project

Both versions need [Ollama](https://ollama.com) installed, and that is all there is to set up. At the first search, Ollama is started if it does not run, and the model is downloaded if it is not there. Until the model is there, and on a computer without Ollama, the search goes by words alone.

**Python** 3.9 or later. It needs no other package and is a few small files:

```sh
pip install "git+https://github.com/Emmanuel-Bamidele/supavector-search-model"
```

**Swift**, for macOS 14 or later. In Xcode: File → Add Package Dependencies, and enter the address of this repository. Or in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Emmanuel-Bamidele/supavector-search-model", from: "1.0.0")
],
targets: [
    .target(name: "YourApp", dependencies: [.product(name: "SupaVectorSearch", package: "supavector-search-model")])
]
```

## Use it in Python

**Any texts.** Each text is one thing to find: a product, a note, a message, a record.

```python
search = Search()
best = search.find("Who complained about a late delivery?", among=messages)
for place in best:
    print(messages[place])
```

**Long texts.** They are cut into passages of about 120 words, and each passage that comes back knows where it stands.

```python
from supavector_search import Search, passages

found = search.find_passages("I am having a baby. How long can I stay at home?", passages(handbook, source="handbook"))
for one in found:
    print(one.source, "line", one.line, "\n", one.text)
```

**Files and folders.** Word (.docx), OpenDocument, HTML and everything that is plain text. For PDF, also install `pypdf`.

```python
found = search.find_in_files("When is the rent due?", ["~/Documents/Flat"])
for one in found:
    print(one.source, one.page, one.text)
```

Each search gives up to ten results: the five nearest in meaning and the five best by words, taking turns. `by_meaning=` and `by_words=` change these numbers.

**Many questions about the same texts.** Read them once:

```python
from supavector_search import Words

texts = Words(passages(handbook))
search.meaning.prepare(texts.passages)   # optional: the first question is then as quick as the others
first = search.find_passages("Can I bring my dog?", texts)
second = search.find_passages("When is the rent due?", texts, by_meaning=3, by_words=3)
```

**When you want to decide yourself:**

```python
from supavector_search import Meaning

# Wait until the search by meaning is ready, and show how far the download is:
search.meaning.make_ready(lambda share: print(f"{share:.0%}"))

# Start and download nothing unless I say so:
careful = Search(Meaning(makes_ready=False))

# Ollama at another address:
other = Search(Meaning(ollama="http://127.0.0.1:11500"))

# Words alone, without a model:
plain = Search(meaning=None)

# Numbers from somewhere else than Ollama: one list of numbers for each text.
own = Search(Meaning(embed=lambda texts: my_model.encode(texts)))
```

With `numpy` installed, long texts are compared faster. It is not needed.

## Use it in Swift

**Any texts.**

```swift
let search = Search()
let best = await search.find("Who complained about a late delivery?", among: messages)
for place in best { print(messages[place]) }
```

**Long texts.**

```swift
let passages = Passage.passages(of: handbook, source: "handbook")
let found = await search.find("I am having a baby. How long can I stay at home?", in: passages)
for one in found { print(one.source, "line", one.line, "\n", one.text) }
```

**Files and folders.** PDF, Word, RTF, OpenDocument, HTML and everything that is plain text.

```swift
let found = try await search.find("When is the rent due?", in: [URL.documentsDirectory.appending(path: "Flat")])
for one in found { print(one.source, one.page ?? 0, one.text) }
```

`byMeaning:` and `byWords:` change how many results each side gives.

**Many questions about the same texts.**

```swift
let texts = Words(passages)
await search.meaning?.prepare(passages)   // optional: the first question is then as quick as the others
let first = await search.find("Can I bring my dog?", in: texts)
let second = await search.find("When is the rent due?", in: texts, byMeaning: 3, byWords: 3)
```

**When you want to decide yourself:**

```swift
// Wait until the search by meaning is ready, and show how far the download is:
try await search.meaning?.makeReady { share in print("\(Int(share * 100)) %") }

// Start and download nothing unless I say so:
let careful = Search(meaning: Meaning(makesReady: false))

// Ollama at another address:
let other = Search(meaning: Meaning(ollama: URL(string: "http://127.0.0.1:11500")!))

// Words alone, without a model:
let plain = Search(meaning: nil)

// Numbers from somewhere else than Ollama: one list of numbers for each text.
let own = Search(meaning: Meaning { texts in try await myModel.embed(texts) })
```

## Limits

- The Swift version is for the Mac. The Python version is written to run wherever Python and Ollama run; we have tested it on the Mac only.
- The two versions search the same way and can give slightly different results, because each cuts sentences with its own rules: Swift with those of the Mac, Python with a few of its own. The Python version reads no RTF and no old Word files (.doc).
- The model is made for English. Other languages are searched by words.
- It is a small model, chosen because it fits on every Mac. Larger models find more.
- Texts are compared sentence by sentence in memory, so it is made for what one person or one project has: up to 30,000 sentences, about ten long books. Longer texts are searched by words alone unless you raise `mostSentences`.
- Something near always comes back by meaning, also when no text answers the question. Whether a result really answers it is for the reader to decide, or for the language model that reads the results.
- Rows of tables are not sentences. Search them by words.
- A Mac app in the App Store's sandbox cannot start Ollama. There the user starts it, or the search goes by words.

## License and credits

The code of this repository is under the [MIT license](LICENSE), © 2026 Emmanuel Bamidele.

The search by meaning uses all-MiniLM-L6-v2 by the [Sentence Transformers](https://www.sbert.net) project, under the Apache License 2.0, unchanged, as Ollama offers it under the name [`all-minilm:22m`](https://ollama.com/library/all-minilm). The model is not part of this repository and is not covered by its license. Ollama is a separate program with its own license.
