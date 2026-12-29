from __future__ import annotations

import json
import os
import shutil
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Callable, Optional


class Trouble(Exception):
    """What stands in the way, in words that a user can read."""


class Ollama:
    """Ollama is the program that runs the model on this computer. This asks it for the numbers that stand for what
    texts mean, and gets it and the model ready."""

    #: Where Ollama listens unless it was told otherwise.
    USUAL = "http://127.0.0.1:11434"

    def __init__(self, address: str = USUAL):
        self.address = address.rstrip("/")
        # Ollama is here and not behind the proxy of the network.
        self._opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def embed(self, texts: list[str], model: str) -> list[list[float]]:
        return json.loads(self._ask("api/embed", {"model": model, "input": texts, "keep_alive": "10m"}))["embeddings"]

    def is_running(self) -> bool:
        try:
            self._ask("api/version", timeout=3)
            return True
        except Trouble:
            return False

    def has(self, model: str) -> bool:
        """Whether the model is downloaded."""
        names = [one["name"] for one in json.loads(self._ask("api/tags"))["models"]]
        return model in names or model + ":latest" in names

    def pull(self, model: str, progress: Optional[Callable[[float], None]] = None) -> None:
        """Downloads a model. ``progress`` gets the share that is here, from 0 to 1. A download that broke off goes
        on where it was."""
        parts: dict[str, tuple[int, int]] = {}
        complete = False
        try:
            with self._open("api/pull", {"model": model}, timeout=300) as lines:
                for line in lines:
                    try:
                        step = json.loads(line)
                    except ValueError:
                        continue
                    if step.get("error"):
                        raise Trouble("Ollama: " + step["error"])
                    if step.get("status") == "success":
                        complete = True
                    if step.get("digest") and step.get("total", 0) > 0:
                        parts[step["digest"]] = (step.get("completed", 0), step["total"])
                        if progress:
                            progress(sum(here for here, _ in parts.values()) / sum(whole for _, whole in parts.values()))
        except OSError:
            complete = False
        if not complete:
            raise Trouble("The download of the search model broke off. Start it again to go on.")

    @staticmethod
    def program() -> Optional[str]:
        """Ollama on this computer, if it is installed."""
        found = shutil.which("ollama")
        if found:
            return found
        # Apps on the Mac are started without the search path of the terminal.
        for one in ("/opt/homebrew/bin/ollama", "/usr/local/bin/ollama", "/Applications/Ollama.app/Contents/Resources/ollama"):
            if os.access(one, os.X_OK):
                return one
        return None

    def start(self) -> None:
        """Starts Ollama if it is installed and does not answer. It keeps running afterwards, as if the user had
        started it: other programs may have begun to use it."""
        if self.is_running():
            return
        place = urllib.parse.urlsplit(self.address)
        if place.hostname not in ("127.0.0.1", "localhost"):
            raise Trouble(f"Ollama does not answer at {self.address}. Is it running?")
        program = self.program()
        if not program:
            raise Trouble("Ollama is not installed. It runs the search model on this computer: get it from ollama.com.")
        values = dict(os.environ, OLLAMA_HOST=f"{place.hostname}:{place.port or 11434}")
        try:
            child = subprocess.Popen([program, "serve"], env=values, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                     stderr=subprocess.DEVNULL, start_new_session=True)
        except OSError as error:
            raise Trouble(f"Ollama could not be started: {error}") from None
        for _ in range(100):
            if self.is_running():
                return
            if child.poll() is not None:
                break
            time.sleep(0.15)
        raise Trouble("Ollama could not be started.")

    def _open(self, path: str, body: Optional[dict] = None, timeout: float = 300):
        request = urllib.request.Request(
            self.address + "/" + path, data=None if body is None else json.dumps(body).encode(),
            headers={"Content-Type": "application/json"}, method="GET" if body is None else "POST")
        try:
            return self._opener.open(request, timeout=timeout)
        except urllib.error.HTTPError as error:
            # Such as: the model is not downloaded yet.
            try:
                said = json.loads(error.read())["error"]
            except Exception:
                said = None
            raise Trouble("Ollama: " + (said or "it answered with an error and gave no reason.")) from None
        except OSError:
            raise Trouble(f"Ollama does not answer at {self.address}. Is it running?") from None

    def _ask(self, path: str, body: Optional[dict] = None, timeout: float = 300) -> bytes:
        try:
            with self._open(path, body, timeout) as answer:
                return answer.read()
        except OSError:
            raise Trouble(f"Ollama does not answer at {self.address}. Is it running?") from None
