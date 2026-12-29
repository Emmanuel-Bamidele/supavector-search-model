# SupaVector Search Model benchmarks

How well SupaVector Search Model 1.0 finds the right text, measured three ways: by words alone, by meaning alone, and by both together as it does by default.

**What is measured is our search code together with a model that we did not make.** The search by meaning uses all-MiniLM-L6-v2 by the Sentence Transformers project (Apache 2.0), unchanged, as Ollama offers it under the name `all-minilm:22m`. We did not train it. The search by words, the cutting into passages and sentences, and the way the two results are put together are ours.

## Results

Higher is better; the best of each test set is bold. Every search gives ten results.

**Swift version**

| Test set | Search | Recall@10 | nDCG@10 |
|---|---|---|---|
| Our own 48 questions | Words only | 0.104 | 0.067 |
|  | Meaning only | **0.938** | **0.872** |
|  | Meaning and words | **0.938** | 0.861 |
| SciFact | Words only | 0.802 | 0.673 |
|  | Meaning only | 0.809 | 0.678 |
|  | Meaning and words | **0.846** | **0.705** |
| NFCorpus | Words only | 0.156 | 0.322 |
|  | Meaning only | 0.159 | 0.322 |
|  | Meaning and words | **0.168** | **0.332** |

**Python version**

| Test set | Search | Recall@10 | nDCG@10 |
|---|---|---|---|
| Our own 48 questions | Words only | 0.104 | 0.067 |
|  | Meaning only | **0.938** | **0.872** |
|  | Meaning and words | **0.938** | 0.861 |
| SciFact | Words only | 0.802 | 0.673 |
|  | Meaning only | 0.811 | 0.680 |
|  | Meaning and words | **0.846** | **0.706** |
| NFCorpus | Words only | 0.156 | 0.322 |
|  | Meaning only | 0.159 | 0.322 |
|  | Meaning and words | **0.167** | **0.331** |

- **Recall@10**: the share of the right texts of a question that are among the first ten results. NFCorpus has dozens of right documents for many questions, so this number is low there for every search.
- **nDCG@10**: how many of the right texts are among the first ten and how near the top they stand, from 0 to 1. It is the usual measure for the two public test sets.

The two versions search the same way. Their numbers by words are the same; by meaning they can differ a little, because each cuts texts into sentences with its own rules: Swift with those of the Mac, Python with a few of its own.

## Where it helps and where it does not

- **Questions in other words than the text: here the meaning makes the difference.** On our own questions the right passage is among the ten results for 45 of 48 questions by meaning and words, and for 5 of 48 by words alone.
- **SciFact: both together are better than either alone.** nDCG@10 is 0.705 together, 0.673 by words and 0.678 by meaning. A right document is among the first ten for 258 of 300 questions together and for 247 of 300 by words.
- **NFCorpus: almost no gain.** 0.332 together, 0.322 by words and 0.322 by meaning. More than half of its questions have three words or fewer, mostly terms that the documents use as well, so the search by words is already as good as this small model.
- **Words alone are never far behind on the public sets**, and they need no model. Where texts and questions share their terms, as in science and medicine, most of what is found is found by words. On our own questions, meaning alone puts the right passage a little higher than both together (0.872 against 0.861), because with five and five every second place goes to the search by words.

## How it was measured

- **Our own 48 questions:** 298 passages, one of them right for each question. Ten passages come back: ten by words, ten by meaning, or five and five, which is the default.
- **SciFact:** 300 test questions, 5183 documents, cut into 8909 passages. **NFCorpus:** 323 test questions, 3633 documents, cut into 6793 passages. Both in the form and with the test questions of the [BEIR](https://github.com/beir-cellar/beir) project.
- **Documents are scored, not passages.** Each document is cut into passages of about 120 words, title first. The search gives its best passages, and the first ten different documents among them are scored against the list of right documents of the test set. For "meaning and words" these are in turn one by meaning and one by words, as in the default.
- **The limit of sentences was raised.** By default the search by meaning takes up to 30,000 sentences. Both public sets are longer, so the benchmark raises this limit. Nothing else is changed.
- **Every request to the model is checked.** In everyday use the search goes on by words when the model does not answer. The benchmark does not: it repeats the step, and stops if the model still fails, so that no row is silently one of another search.
- **Versions:** SupaVector Search Model 1.0, Ollama 0.31.1, `all-minilm:22m` (46 MB), Swift 6.4, Python 3.12 with numpy. A Mac with an Apple M5 Pro and 48 GB of memory, macOS 27.2, on 29 December 2026.
- **No times are given.** Other programs were using the Mac during these runs, so the times in the raw output are too long.
- **What went wrong on the way:** while the model read the public sets, Ollama dropped the connection to its own model process 8 times in all (Swift, SciFact: 3; Python, SciFact: 2; Python, NFCorpus: 3). Ollama's message was "connection reset by peer". The benchmark noticed each time and repeated the step, so no number rests on a request that failed.

The raw output of every run is in [Results](Results).

## Compared with others

nDCG@10 on the two public test sets. Our rows were measured here; the others are values that their makers or the benchmark's keepers have published, read at the linked source on 29 December 2026. We ran none of the other systems ourselves.

| Search | SciFact | NFCorpus | Where it runs | From |
|---|---|---|---|---|
| SupaVector Search Model, words only | 0.673 | 0.322 | locally, no model | measured here |
| SupaVector Search Model, meaning only | 0.678 | 0.322 | locally, 46 MB download | measured here |
| SupaVector Search Model, meaning and words | 0.705 | 0.332 | locally, 46 MB download | measured here |
| BM25, a search by words | 0.665 | 0.325 | locally, no model | [BEIR paper](https://arxiv.org/abs/2104.08663), table 2 |
| all-MiniLM-L6-v2 on its own | 0.645 | 0.316 | locally, 46 MB download | [MTEB results](https://github.com/embeddings-benchmark/results/tree/main/results/sentence-transformers__all-MiniLM-L6-v2) |
| nomic-embed-text v1.5 | 0.703 | 0.347 | locally, 274 MB download | [its model card](https://huggingface.co/nomic-ai/nomic-embed-text-v1.5) |
| OpenAI text-embedding-3-large | 0.778 | 0.421 | OpenAI's servers, paid | [MTEB results](https://github.com/embeddings-benchmark/results/tree/main/results/openai__text-embedding-3-large) |

Published values come from other set-ups: they give the model a whole document where we give it sentences, and they rank all documents where we take the best of each side in turn. So small differences between rows mean nothing. What the table does show is the order of size: larger models find more, and they are several times as large or run on somebody else's servers.

## In an app

One early check in an app that is not published yet: a small language model (Gemma 4 E4B) answered questions about files, ten times each, with the passages that this search found. On four test tasks whose questions use other words than the file, it answered rightly 21 of 40 times with the search by words and 39 of 40 times with words and meaning. For questions whose answer is not in the file, it made nothing up with either search. These questions were written for that purpose, and it is one small model, so take it as a sign and not as a measurement.

## Our own 48 questions

We wrote them ourselves for this benchmark, with an AI assistant. They were not collected from users. Each is an everyday question with one right sentence in the wording of a contract, a handbook or a leaflet, such as "Can I bring my dog to the flat?" for "Animals: the tenant may keep pets only with the written consent of the landlord." They were chosen to share almost no word with their answer. So they show what the search by meaning is for, and they overstate the gain in everyday use, where many questions do use the words of the text.

Each right sentence stands at the end of a page of unrelated sentences, and 250 more pages have nothing to find. The unrelated pages are made of only twelve different sentences, which makes this set easier than real files. The questions and sentences are in [questions.json](Sources/benchmark/questions.json).

- Missed by meaning and words, in Swift: “Can my friend live here while I travel?”, “Can I paint the walls red?”, “Do I get more if I stay late?”. In Python: “Can my friend live here while I travel?”, “Can I paint the walls red?”, “Do I get more if I stay late?”.
- Twelve more questions have no answer in the text, such as "What is the wifi password?". Passages came back for 10 of 12 of them (Python: 10 of 12). The search gives what is nearest, also when nothing answers; whether a passage answers the question is for the reader to decide, or for the language model that reads the passages.

## Repeat it

You need Ollama. The benchmark starts it and downloads the model if they are not there.

```sh
Scripts/benchmark.sh own          # our own questions, without a download
Scripts/benchmark.sh scifact      # downloads SciFact and measures it
Scripts/benchmark.sh nfcorpus     # downloads NFCorpus and measures it
Scripts/benchmark.sh              # all three

VERSION=python Scripts/benchmark.sh own      # the same four for the Python version
Scripts/benchmark.sh arguana                 # another test set of BEIR, by its name there
```

The same questions give the same pages and the same order every time. Times depend on the computer.

## The test sets

The public test sets are not part of this repository. The script downloads them from the BEIR project into `.build/benchmark-data`. They have their own terms, which are not those of our code; we use them here only to measure, and publish numbers, not data.

- **SciFact**, by the Allen Institute for AI: claims of science, to be found in abstracts of papers. [CC BY-NC 2.0](https://github.com/allenai/scifact), which allows no commercial use. Cite: Wadden, Lin, Lo, Wang, van Zuylen, Cohan and Hajishirzi, [Fact or Fiction: Verifying Scientific Claims](https://arxiv.org/abs/2004.14974), EMNLP 2020.
- **NFCorpus**, by the University of Heidelberg: questions of nutrition, to be found in medical papers. [Free to use for academic purposes](https://www.cl.uni-heidelberg.de/statnlpgroup/nfcorpus/); for other uses its makers point to the terms of NutritionFacts.org. Cite: Boteva, Gholipour, Sokolov and Riezler, A Full-Text Learning to Rank Dataset for Medical Information Retrieval, ECIR 2016.
- **BEIR**, the form and the test questions of both: Thakur, Reimers, Rücklé, Srivastava and Gurevych, [BEIR: A Heterogenous Benchmark for Zero-shot Evaluation of Information Retrieval Models](https://arxiv.org/abs/2104.08663), NeurIPS 2021.

## Read these numbers with care

- All of this measures whether the right text is found, not whether a language model then answers rightly.
- The model is made for English, and so are all three test sets.
- Two public test sets of scientific and medical texts say little about letters, contracts or chats.
- We measured on one Mac.
