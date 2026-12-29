from __future__ import annotations

import html
import os
import re
import warnings
import zipfile
from pathlib import Path
from typing import Union
from xml.etree import ElementTree

from ._ollama import Trouble
from ._passage import Passage, passages

# Larger files in a folder are passed over: they are rarely something to read.
_MOST_BYTES, _MOST_TEXT = 20_000_000, 5_000_000
_NO_PDF = "is a PDF. To read PDF files, install pypdf: pip install pypdf"


def passages_in(files: list[Union[str, os.PathLike]]) -> list[Passage]:
    """The passages of files: Word, OpenDocument, HTML, PDF (with the package pypdf), and everything that is plain
    text, such as Markdown, notes and code. A folder stands for all files in it and in the folders inside of it;
    there, hidden files, very large ones and those without text are passed over. ``source`` of a passage is the name
    of its file, for a folder with the folders on the way."""
    out: list[Passage] = []
    for given in files:
        file = Path(given).expanduser()
        if not file.exists():
            raise Trouble(f"“{file.name}” is not there.")
        if not file.is_dir():
            out += passages(text_of(file), source=file.name)
            continue
        inside = []
        for folder, folders, names in os.walk(file):
            folders[:] = [one for one in folders if not one.startswith(".")]
            inside += [Path(folder, one) for one in names if not one.startswith(".")]
        # In a fixed order, so that the same folder gives the same passages every time.
        for one in sorted(inside, key=str):
            try:
                if not one.is_file() or one.stat().st_size >= _MOST_BYTES:
                    continue
                text = text_of(one)
            except Trouble as trouble:
                if _NO_PDF in str(trouble):
                    warnings.warn("PDF files are passed over. To read them, install pypdf: pip install pypdf", stacklevel=2)
                continue
            except OSError:
                continue
            if len(text.encode("utf-8", "ignore")) < _MOST_TEXT:
                out += passages(text, source=one.relative_to(file).as_posix())
    return out


def text_of(file: Union[str, os.PathLike]) -> str:
    """The text of a file. In that of a PDF, a line ``[Page 7]`` stands before page 7, so that passages know their
    page."""
    path = Path(file).expanduser()
    kind = path.suffix.lower()
    if kind == ".pdf":
        try:
            from pypdf import PdfReader
        except ImportError:
            raise Trouble(f"“{path.name}” {_NO_PDF}") from None
        try:
            pages = PdfReader(str(path)).pages
            return "\n".join(f"[Page {at + 1}]\n" + (page.extract_text() or "") for at, page in enumerate(pages))
        except Exception:
            raise Trouble(f"“{path.name}” cannot be read: it is no PDF, or it is locked.") from None
    if kind in (".docx", ".odt"):
        try:
            with zipfile.ZipFile(path) as packed:
                root = ElementTree.fromstring(packed.read("word/document.xml" if kind == ".docx" else "content.xml"))
        except Exception:
            raise Trouble(f"“{path.name}” cannot be read.") from None
        return _word(root) if kind == ".docx" else _open_document(root)
    if kind in (".rtf", ".doc"):
        raise Trouble(f"“{path.name}” cannot be read: save it as .docx, .pdf or .txt.")
    return plain_html(_plain(path)) if kind in (".html", ".htm") else _plain(path)


def _plain(path: Path) -> str:
    try:
        data = path.read_bytes()
    except OSError:
        raise Trouble(f"“{path.name}” cannot be read.") from None
    # Pictures, programs and the like.
    if b"\0" in data:
        raise Trouble(f"“{path.name}” has no text.")
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        raise Trouble(f"“{path.name}” has no text.") from None


def _word(root: ElementTree.Element) -> str:
    w = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
    signs = {w + "tab": "\t", w + "br": "\n", w + "cr": "\n"}
    lines = []
    for paragraph in root.iter(w + "p"):
        lines.append("".join(one.text or "" if one.tag == w + "t" else signs.get(one.tag, "") for one in paragraph.iter()))
    return "\n".join(lines)


def _open_document(root: ElementTree.Element) -> str:
    text = "{urn:oasis:names:tc:opendocument:xmlns:text:1.0}"
    return "\n".join("".join(one.itertext()) for one in root.iter() if one.tag in (text + "p", text + "h"))


def plain_html(page: str) -> str:
    """What a page of the web says, without what makes it look as it does."""
    text = re.sub(r"(?is)<(script|style|head)\b.*?</\1\s*>|<!--.*?-->", " ", page)
    text = re.sub(r"\s+", " ", text)
    text = re.sub(r"(?i)<br\s*/?>", "\n", text)
    text = re.sub(r"(?i)</(p|div|li|tr|h[1-6]|section|article|blockquote|pre|table|ul|ol)\s*>", "\n\n", text)
    text = html.unescape(re.sub(r"<[^>]*>", "", text)).replace("\xa0", " ")
    return re.sub(r" *\n *", "\n", re.sub(r" *\n\s*\n\s*", "\n\n", text)).strip()
