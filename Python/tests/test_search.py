import json
import os
import sys
import tempfile
import threading
import unittest
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from supavector_search import Meaning, Ollama, Passage, Search, Trouble, Words, passages, passages_in, text_of
from supavector_search._files import plain_html
from supavector_search._meaning import sentences
from supavector_search._words import terms

# Stands in for the model: each of its numbers is one thing that a sentence can be about.
THINGS = [["baby", "parental", "newborn"], ["dog", "animals", "pets"], ["rent", "euros"], ["garden", "lavender"], ["rocket"]]
TEXT = "The garden was planted with lavender last year.\n\nParental leave: 14 weeks are granted with full salary.\n\nAnimals may be kept with written consent only."


def numbers(text):
    return [1.0 if any(word in text.lower() for word in words) else 0.0 for words in THINGS] + [0.01]


def stand_in():
    return Meaning(embed=lambda texts: [numbers(one) for one in texts])


class PassageTests(unittest.TestCase):
    def test_passages_know_their_line_and_page(self):
        found = passages("[Page 1]\nFirst line here.\nSecond line.\n[Page 2]\nThird.", source="a.pdf")
        self.assertEqual(found, [Passage("First line here.\nSecond line.", "a.pdf", 2, 1), Passage("Third.", "a.pdf", 5, 2)])
        self.assertEqual(passages(" \n\n "), [])

    def test_a_passage_has_about_120_words(self):
        line = " ".join(["word"] * 10)
        found = passages("\n".join([line] * 30))
        self.assertEqual([one.line for one in found], [1, 13, 25])
        self.assertEqual(len(found[0].text.split()), 120)
        # A paragraph ends a passage that is long enough.
        self.assertEqual([one.line for one in passages("\n".join([line] * 7) + "\n\n" + line)], [1, 9])

    def test_one_line_can_be_a_whole_chapter(self):
        found = passages(" ".join(["word"] * 400))
        self.assertEqual([len(one.text.split(" ")) for one in found], [160, 160, 80])
        self.assertTrue(all(one.line == 1 for one in found))


class WordsTests(unittest.TestCase):
    texts = Words([
        Passage("The notice period for termination by the tenant is three months.", "lease.txt"),
        Passage("Rent is due on the third working day. Late rent is charged with interest, and rent in arrears leads to a notice.", "lease.txt"),
        Passage("The café serves soup at noon.", "menu.txt"),
        Passage("Case QX-7741 was closed in spring without a result.", "cases.txt"),
    ])

    def test_words_lose_case_accents_and_endings(self):
        self.assertEqual(terms("Notices of the Companies"), ["notic", "of", "the", "company"])
        self.assertEqual(terms("notice") + terms("Café, renting"), ["notic", "cafe", "rent"])
        self.assertEqual(terms("QX-7741 costs 1,500"), ["qx", "7741", "cost", "1", "500"])

    def test_the_best_comes_first(self):
        self.assertEqual(self.texts.best("What is the notice period?"), [0, 1])
        self.assertEqual(self.texts.best("When is the rent due?"), [1])
        self.assertEqual(self.texts.best("Where is the cafe?"), [2])
        self.assertEqual(self.texts.best("qx 7741", count=1), [3])
        # The name of the file is read too.
        self.assertEqual(self.texts.best("the menu"), [2])

    def test_nothing_is_found_without_its_words(self):
        self.assertEqual(self.texts.best("When does the rocket start?"), [])
        # Words that every text has say nothing.
        self.assertEqual(self.texts.best("What is it that we have?") + self.texts.best(""), [])
        self.assertEqual(self.texts.best("notice", count=0) + Words([]).best("notice"), [])

    def test_equal_passages_stay_in_their_order(self):
        self.assertEqual(Words([Passage("Rent is due on the third day.")] * 4).best("rent"), [0, 1, 2, 3])


class SearchTests(unittest.TestCase):
    def setUp(self):
        self.search = Search(meaning=stand_in())

    def test_sentences_are_whole(self):
        self.assertEqual(sentences("The first sentence goes over\ntwo lines of it. The second is short enough too."),
                         ["The first sentence goes over two lines of it.", "The second is short enough too."])
        # A heading says what the next sentence is about.
        self.assertEqual(sentences("Parental leave\n\nFourteen weeks are granted to all."), ["Parental leave Fourteen weeks are granted to all."])
        self.assertEqual(sentences("- Pets need the consent of the owner\n- Rent is due on the third day"),
                         ["- Pets need the consent of the owner", "- Rent is due on the third day"])
        self.assertEqual(sentences("Thanks") + sentences(" \n "), ["Thanks"])
        self.assertEqual(len(sentences(" ".join(["word"] * 200))), 3)
        # A point after a short form or a number does not end a sentence.
        self.assertEqual(sentences("Dr. J. Smith pays approx. 3.5 euros, e.g. for tea. That is all he pays today."),
                         ["Dr. J. Smith pays approx. 3.5 euros, e.g. for tea.", "That is all he pays today."])

    def test_a_passage_is_found_in_other_words(self):
        found = passages("Minutes are written by the assistant of the board. " * 60 + "\n\n" + TEXT, source="rules.txt")
        question = "I am having a baby. How long can I stay at home?"
        self.assertEqual(len(found), 5)
        self.assertEqual(Search(meaning=None).find_passages(question, found), [])
        self.assertIn("14 weeks", self.search.find_passages(question, found)[0].text)
        # Nothing is near, so nothing is made up.
        self.assertEqual(self.search.find_passages("When does the rocket start?", found), [])

    def test_words_still_count(self):
        # Five passages are near in meaning, and the one with the number that was asked for is not.
        near = [f"Parental matter {at} is handled by the office.\n\n" + "Files are kept in the archive for later use. " * 14 for at in range(1, 10)]
        found = self.search.find_passages("What about the baby in case QX-7741?", passages("\n\n".join(near) + "\n\nCase QX-7741 was closed in spring without a result."))
        self.assertIn("Parental matter 1 ", found[0].text)
        # The best by words comes right after the best by meaning.
        self.assertIn("closed in spring", found[1].text)
        self.assertTrue(len(found) <= 10 and len(set(found)) == len(found))

    def test_each_way_can_be_turned_off(self):
        texts = Words(passages(TEXT + "\n\n" + "Minutes are written by the assistant. " * 30 + "\n\nThe baby of the neighbours is called Rex."))
        by_meaning = self.search.find_passages("What about the baby Rex?", texts, by_words=0)
        # The stand-in takes "parental" for a word about rent as well, so that passage is a little less near.
        self.assertEqual(len(by_meaning), 2)
        self.assertTrue("neighbours" in by_meaning[0].text and "14 weeks" in by_meaning[1].text)
        by_words = self.search.find_passages("What about the baby Rex?", texts, by_meaning=0)
        self.assertTrue(len(by_words) == 1 and "neighbours" in by_words[0].text)

    def test_texts_of_any_kind_are_searched(self):
        things = ["A lead for small dogs, red", "Lavender for the garden, in a pot", "", "Rent a van by the day", "Food for pets of all kinds"]
        # By meaning the dog lead and the food for pets, in their order. By words the lead, which is there already.
        self.assertEqual(self.search.find("something for my dog", among=things), [0, 4])
        self.assertEqual(self.search.find("lavender pot", among=things, by_meaning=0), [1])
        self.assertEqual(self.search.find("When does the rocket start?", among=things), [])
        self.assertEqual(self.search.find("dog", among=[]), [])
        texts = Words([Passage(one) for one in things])
        self.assertEqual(self.search.places("something for my dog", texts, by_meaning=1, by_words=0), [0])

    def test_it_goes_on_without_the_model(self):
        def gone(texts):
            raise Trouble("not here")

        for embed in (gone, lambda texts: []):
            found = Search(meaning=Meaning(embed=embed)).find_passages("May I keep animals?", passages(TEXT))
            self.assertIn("written consent", found[0].text)

    def test_the_model_says_what_is_wrong(self):
        def gone(texts):
            raise Trouble("not here")

        with self.assertRaisesRegex(Trouble, "not here"):
            Meaning(embed=gone).check()
        with self.assertRaises(Trouble):
            Meaning(embed=lambda texts: []).check()
        stand_in().check()

    def test_nothing_is_worked_out_twice(self):
        count = []

        def counted(texts):
            count.extend(texts)
            return [numbers(one) for one in texts]

        meaning = Meaning(embed=counted)
        meaning.prepare(TEXT)
        self.assertEqual(len(count), 3)
        found = passages(TEXT, source="rules.txt")
        for _ in range(2):
            self.assertEqual(meaning.best(["A baby comes soon to us"], found, 3), [0])
            self.assertEqual(len(count), 4)

    def test_one_sentence_the_model_cannot_read_is_left_out(self):
        count = []

        # The model fails for every batch that has the sentence about lavender in it.
        def embed(texts):
            count.append(len(texts))
            if any("lavender" in one for one in texts):
                raise Trouble("too long")
            return [numbers(one) for one in texts]

        meaning = Meaning(embed=embed)
        found = [Passage(one) for one in TEXT.split("\n\n")]
        self.assertEqual(meaning.best(["A baby comes soon to us"], found, 3), [1])
        # It was looked for by halves: the question, three failures with a small request after each, and the two
        # sentences that can be read. It is remembered, so nothing is asked again.
        asked = len(count)
        self.assertEqual(asked, 9)
        self.assertEqual(meaning.best(["Something for the garden"], found, 3), [])
        self.assertEqual(meaning.best(["A baby comes soon to us"], found, 3), [1])
        self.assertEqual(len(count), asked + 1)
        # A question that it cannot read is searched by words.
        self.assertIsNone(meaning.best(["Where is the lavender in the garden?"], found, 3))
        self.assertEqual(len(Search(meaning).find_passages("Where is the lavender in the garden?", found)), 1)

    def test_a_model_that_is_gone_is_not_asked_for_each_sentence(self):
        count = []

        def gone(texts):
            count.append(len(texts))
            raise Trouble("not here")

        many = [Passage(f"Sentence number {at} is about the garden in spring.") for at in range(600)]
        self.assertIsNone(Meaning(embed=gone).best(["A baby comes soon to us"], many, 3))
        # The question and one small request to see whether it answers, and nothing more.
        self.assertEqual(len(count), 2)

    def test_long_texts_are_left_to_the_words(self):
        meaning = Meaning(most_sentences=2, embed=lambda texts: [numbers(one) for one in texts])
        self.assertIsNone(meaning.best(["A baby comes soon to us"], passages(TEXT), 3))
        self.assertEqual(len(Search(meaning=meaning).find_passages("Is leave granted?", passages(TEXT))), 1)


class Stand(BaseHTTPRequestHandler):
    """Stands in for Ollama, so that the tests need no model."""

    answer = staticmethod(lambda path, body: (200, "{}"))
    asked = []

    def log_message(self, *args):
        pass

    def reply(self):
        sent = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        body = json.loads(sent) if sent else {}
        Stand.asked.append((self.path, body))
        status, text = Stand.answer(self.path, body)
        self.send_response(status)
        self.end_headers()
        self.wfile.write(text.encode())

    do_GET = do_POST = reply


class OllamaTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), Stand)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        cls.ollama = Ollama(f"http://127.0.0.1:{cls.server.server_address[1]}")

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()

    def setUp(self):
        Stand.asked = []

    def test_ollama_is_asked_and_understood(self):
        Stand.answer = staticmethod(lambda path, body: (200, '{"model":"all-minilm:22m","embeddings":[[0.5,-0.25],[1,0]]}'))
        self.assertEqual(self.ollama.embed(["one", "two"], "all-minilm:22m"), [[0.5, -0.25], [1, 0]])
        path, body = Stand.asked[-1]
        self.assertEqual((path, body["model"], body["input"]), ("/api/embed", "all-minilm:22m", ["one", "two"]))
        # Ollama says that the model is not downloaded, and the user reads that.
        Stand.answer = staticmethod(lambda path, body: (404, '{"error":"model \\"all-minilm:22m\\" not found, try pulling it first"}'))
        with self.assertRaises(Trouble) as raised:
            self.ollama.embed(["one"], "all-minilm:22m")
        self.assertEqual(str(raised.exception), 'Ollama: model "all-minilm:22m" not found, try pulling it first')
        Stand.answer = staticmethod(lambda path, body: (500, ""))
        with self.assertRaises(Trouble):
            self.ollama.embed(["one"], "all-minilm:22m")
        self.assertFalse(self.ollama.is_running())

    def test_a_model_is_looked_up_and_downloaded(self):
        Stand.answer = staticmethod(lambda path, body: (200, '{"models":[{"name":"all-minilm:22m"},{"name":"gemma:latest"}]}' if path == "/api/tags" else '{"version":"1"}'))
        self.assertTrue(self.ollama.is_running())
        self.assertEqual([self.ollama.has(one) for one in ("all-minilm:22m", "gemma", "all-minilm", "other:1b")], [True, True, False, False])
        steps = ['{"status":"pulling manifest"}', '{"status":"pulling a","digest":"sha256:a","total":300,"completed":150}',
                 '{"status":"pulling b","digest":"sha256:b","total":100}', '{"status":"pulling a","digest":"sha256:a","total":300,"completed":300}',
                 '{"status":"pulling b","digest":"sha256:b","total":100,"completed":100}', '{"status":"success"}']
        Stand.answer = staticmethod(lambda path, body: (200, "\n".join(steps)))
        shares = []
        self.ollama.pull("all-minilm:22m", shares.append)
        self.assertEqual(Stand.asked[-1], ("/api/pull", {"model": "all-minilm:22m"}))
        self.assertEqual(shares, [0.5, 0.375, 0.75, 1])
        # A download that broke off, and one that Ollama refuses.
        Stand.answer = staticmethod(lambda path, body: (200, steps[1]))
        with self.assertRaises(Trouble):
            self.ollama.pull("all-minilm:22m")
        Stand.answer = staticmethod(lambda path, body: (200, '{"error":"pull model manifest: file does not exist"}'))
        with self.assertRaisesRegex(Trouble, "^Ollama: pull model manifest: file does not exist$"):
            self.ollama.pull("no-such-model")

    def test_the_search_sets_itself_up(self):
        found = passages("Parental leave: 14 weeks are granted with full salary.")
        # An Ollama that runs and has no model yet. After the download it knows the model.
        here = []

        def answer(path, body):
            if path == "/api/tags":
                return 200, '{"models":[{"name":"all-minilm:22m"}]}' if here else '{"models":[]}'
            if path == "/api/pull":
                here.append(True)
                return 200, '{"status":"success"}'
            if path == "/api/embed":
                return (200, json.dumps({"embeddings": [[1, 0] for _ in body["input"]]})) if here else (404, '{"error":"model not found"}')
            return 200, "{}"

        Stand.answer = staticmethod(answer)
        # Left alone, it downloads nothing and searches by words.
        alone = Meaning(ollama=self.ollama, makes_ready=False)
        self.assertIsNone(alone.best(["How long is the leave?"], found, 3))
        self.assertFalse(any(path == "/api/pull" for path, _ in Stand.asked))
        with self.assertRaises(Trouble):
            alone.check()
        # Otherwise the first search that finds no model starts the download, and goes on by words meanwhile.
        meaning = Meaning(ollama=self.ollama)
        self.assertEqual(len(Search(meaning=meaning).find_passages("Is leave granted?", found)), 1)
        meaning.make_ready()
        self.assertEqual(meaning.best(["How long is the leave?"], found, 3), [0])
        self.assertEqual(sum(path == "/api/pull" for path, _ in Stand.asked), 1)

    def test_ollama_that_is_not_running_is_named(self):
        # Nothing listens on port 9 of this computer.
        gone = Ollama("http://127.0.0.1:9")
        with self.assertRaises(Trouble) as raised:
            gone.embed(["one"], "all-minilm:22m")
        self.assertEqual(str(raised.exception), "Ollama does not answer at http://127.0.0.1:9. Is it running?")
        self.assertFalse(gone.is_running())
        for ask in (lambda: gone.has("all-minilm:22m"), lambda: gone.pull("all-minilm:22m")):
            with self.assertRaises(Trouble):
                ask()
        # At another computer nothing is started.
        with self.assertRaises(Trouble):
            Ollama("http://example.invalid:9").start()


class FilesTests(unittest.TestCase):
    def setUp(self):
        self.made = tempfile.TemporaryDirectory()
        self.folder = Path(self.made.name)
        (self.folder / "rules" / "more").mkdir(parents=True)

    def tearDown(self):
        self.made.cleanup()

    def write(self, text, name):
        file = self.folder / name
        file.write_text(text, encoding="utf-8")
        return file

    def test_a_folder_is_read_with_its_folders(self):
        self.write("Rent is due on the third day.", "rules/lease.txt")
        self.write("# House\n\nAnimals may be kept with written consent only.", "rules/more/house.md")
        self.write("A secret that nobody is to read.", "rules/.hidden.txt")
        (self.folder / "rules" / "picture.png").write_bytes(bytes([0x89, 0x50, 0x00, 0x01, 0xFF]))
        found = passages_in([self.folder / "rules"])
        self.assertEqual([one.source for one in found], ["lease.txt", "more/house.md"])
        self.assertTrue("written consent" in found[1].text and found[1].line == 1)
        # A file that was named and cannot be read is said, and not passed over.
        with self.assertRaisesRegex(Trouble, "^“picture.png” has no text.$"):
            passages_in([self.folder / "rules" / "picture.png"])
        with self.assertRaisesRegex(Trouble, "^“gone.txt” is not there.$"):
            passages_in([str(self.folder / "gone.txt")])

    def test_word_files_are_read(self):
        word = ('<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
                '<w:p><w:r><w:t>Parental leave</w:t></w:r></w:p>'
                '<w:p><w:r><w:t>14 weeks are </w:t></w:r><w:r><w:t>granted</w:t><w:br/><w:t>with full salary.</w:t></w:r></w:p></w:body></w:document>')
        with zipfile.ZipFile(self.folder / "a.docx", "w") as packed:
            packed.writestr("word/document.xml", word)
        self.assertEqual(text_of(self.folder / "a.docx"), "Parental leave\n14 weeks are granted\nwith full salary.")
        open_document = ('<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
                         'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"><office:body><office:text>'
                         '<text:h>Parental leave</text:h><text:p>14 weeks are <text:span>granted</text:span>.</text:p>'
                         '</office:text></office:body></office:document-content>')
        with zipfile.ZipFile(self.folder / "a.odt", "w") as packed:
            packed.writestr("content.xml", open_document)
        self.assertEqual(text_of(self.folder / "a.odt"), "Parental leave\n14 weeks are granted.")
        for name in ("b.docx", "b.rtf"):
            with self.assertRaises(Trouble):
                text_of(self.write("no Word file", name))

    def test_a_web_page_loses_its_marks(self):
        page = """<html><head><title>Rules</title><style>p { color: red }</style></head>
            <body><!-- a note --><h1>House &amp; garden</h1>
            <p>Animals may be kept with <b>written</b>
            consent only.</p><script>var a = "<p>no</p>"</script>
            <ul><li>Rent is due on the third day</li><li>Quiet from 22:00<br>to 06:00 &#8211; always</li></ul></body></html>"""
        self.assertEqual(plain_html(page), "House & garden\n\nAnimals may be kept with written consent only.\n\nRent is due on the third day\n\nQuiet from 22:00\nto 06:00 – always")

    def test_files_are_searched(self):
        file = self.write("Rent is due on the third day.\n\nAnimals may be kept with written consent only.", "lease.txt")
        found = Search(meaning=None).find_in_files("When is the rent due?", [file])
        self.assertTrue(len(found) == 1 and found[0].source == "lease.txt")

    def test_a_pdf_keeps_its_pages(self):
        try:
            import pypdf  # noqa: F401
        except ImportError:
            with self.assertRaisesRegex(Trouble, "install pypdf"):
                text_of(self.write("no PDF", "b.pdf"))
            self.skipTest("pypdf is not installed")
        with self.assertRaises(Trouble):
            text_of(self.write("no PDF", "b.pdf"))
        # A PDF of two pages, written by hand.
        texts = ["The garden was planted with lavender.", "Parental leave: 14 weeks are granted."]
        parts = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [4 0 R 6 0 R] /Count 2 >>", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
        for at, text in enumerate(texts):
            drawn = f"BT /F1 12 Tf 72 700 Td ({text}) Tj ET"
            parts.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents {5 + 2 * at} 0 R >>")
            parts.append(f"<< /Length {len(drawn)} >>\nstream\n{drawn}\nendstream")
        data, starts = b"%PDF-1.4\n", []
        for at, part in enumerate(parts):
            starts.append(len(data))
            data += f"{at + 1} 0 obj\n{part}\nendobj\n".encode()
        table = len(data)
        data += f"xref\n0 {len(parts) + 1}\n0000000000 65535 f \n".encode() + b"".join(f"{one:010} 00000 n \n".encode() for one in starts)
        data += f"trailer\n<< /Size {len(parts) + 1} /Root 1 0 R >>\nstartxref\n{table}\n%%EOF\n".encode()
        (self.folder / "handbook.pdf").write_bytes(data)
        found = passages_in([self.folder / "handbook.pdf"])
        self.assertEqual([one.page for one in found], [1, 2])
        self.assertTrue("14 weeks are granted" in found[1].text and found[1].source == "handbook.pdf")


if __name__ == "__main__":
    unittest.main()
