"""An answer is shown while the model still writes it (design 23.4): sentence by sentence, each one checked before it goes out.

What is certain goes out at once. At the first sentence that is not, nothing more is shown until the whole answer has been
checked as always (agent.py). When it had to be changed, or another model took over, the finished text takes the place of
what was shown.
"""
from __future__ import annotations

import asyncio
import re
from typing import AsyncIterator, Awaitable, Callable, Optional

from . import prompt

_END = re.compile(r"[.!?।]+[*_)\"'”’]*\s+|\n+")
# A full stop that ends no sentence: "Rs. 500", "St. Mary's", "9 a.m. to 6", the "1. " of a list.
_NOT_YET = re.compile(r"(?:^|[\s(*])(?:rs|dr|mr|mrs|st|no|nr|approx|vs|etc|e\.g|i\.e|a\.m|p\.m|[a-z])\.$|^\W*\d{1,2}\.$", re.I)
_PROPOSALS = re.compile(r"^\W*NEXT\b")          # the last line of an answer, never shown (prompt.split_next)


class Gate:
    """[fine] says whether a sentence may be shown before the whole answer is checked."""

    def __init__(self, fine: Callable[[str], Awaitable[bool]]):
        self.shown = ""                          # everything that went out
        self._fine, self._text, self._news = fine, "", asyncio.Event()
        self._shut = False                       # a doubt came up, or the answer proper is over
        self._run = 0                            # which model is writing: a new one starts from nothing

    def feed(self, piece: str) -> None:
        self._text += piece
        self._news.set()

    def restart(self) -> None:
        """The model broke off and another one writes its own answer."""
        self._text = ""
        self._run += 1
        self._shut = bool(self.shown)            # what is on the screen is no longer how the answer begins
        self._news.set()

    def _sentence(self) -> Optional[str]:
        """The next whole sentence with the space after it, or None while it is still being written."""
        at = 0
        while m := _END.search(self._text, at):
            at = m.end()
            if "\n" in m.group() or not _NOT_YET.search(self._text[:at].rstrip()):
                out, self._text = self._text[:at], self._text[at:]
                return out
        return None

    async def until(self, writing: asyncio.Future) -> AsyncIterator[str]:
        """What may be shown, as it comes, until [writing] is done. The last words, which no space follows, stay for the check
        of the whole answer."""
        while True:
            sentence = self._sentence()
            if sentence is None:
                if writing.done():
                    return
                self._news.clear()
                news = asyncio.ensure_future(self._news.wait())
                try:
                    await asyncio.wait({writing, news}, return_when=asyncio.FIRST_COMPLETED)
                finally:
                    news.cancel()
                continue
            if self._shut:
                continue
            sentence, run = prompt.clean(sentence), self._run
            if not self.shown:
                sentence = sentence.lstrip()
            if _PROPOSALS.match(sentence):
                self._shut = True
            elif sentence.strip() and not await self._fine(sentence):
                self._shut = self._shut or run == self._run
            elif run == self._run and sentence:
                self.shown += sentence
                yield sentence


def rest(answer: str, shown: str) -> Optional[str]:
    """What is still to be shown of the finished [answer]; None when it does not begin with what was [shown]."""
    if answer.startswith(shown):
        return answer[len(shown):]
    return "" if answer == shown.rstrip() else None
