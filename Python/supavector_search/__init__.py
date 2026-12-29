"""SupaVector Search Model: search by meaning and by words together, on your own computer.

A question and your texts go in, the texts that answer it come out:

    from supavector_search import Search

    products = ["Waterproof shell with a hood", "Cotton T-shirt, white", "Wool socks, three pairs"]
    best = Search().find("something to wear in the rain", among=products)   # [0]

The search by meaning uses the model all-MiniLM-L6-v2 by the Sentence Transformers project (Apache 2.0), which
Ollama downloads and runs. It is not part of this package.
"""

from ._files import passages_in, text_of
from ._meaning import Meaning
from ._ollama import Ollama, Trouble
from ._passage import Passage, passages
from ._search import Search
from ._words import Words

__version__ = "1.0"
__all__ = ["Search", "Meaning", "Words", "Passage", "passages", "passages_in", "text_of", "Ollama", "Trouble"]
