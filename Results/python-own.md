Model: all-minilm:22m through Ollama at http://127.0.0.1:11461, Python 3.12

## Our own questions

48 questions, 298 passages. Found = the right passage is among the 10 that come back.

| Search | Recall@10 | nDCG@10 | Found | In first place |
|---|---|---|---|---|
| Words only | 0.104 | 0.067 | 5 of 48 | 2 of 48 |
| Meaning only | 0.938 | 0.872 | 45 of 48 | 37 of 48 |
| Meaning and words (5 + 5, the default) | 0.938 | 0.861 | 45 of 48 | 37 of 48 |

Missed by meaning and words: “Can my friend live here while I travel?”, “Can I paint the walls red?”, “Do I get more if I stay late?”

Questions that the text does not answer: passages came back for 10 of 12.

