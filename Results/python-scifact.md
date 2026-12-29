Model: all-minilm:22m through Ollama at http://127.0.0.1:11461, Python 3.12

## scifact

300 questions, 5183 documents in 8909 passages. The model read them in 192 s.

| Search | nDCG@10 | Recall@10 | A right document in the first 10 | Time per question |
|---|---|---|---|---|
| Words only | 0.673 | 0.802 | 247 of 300 | 1 ms |
| Meaning only | 0.680 | 0.811 | 247 of 300 | 56 ms |
| Meaning and words | 0.706 | 0.846 | 258 of 300 | 36 ms |

