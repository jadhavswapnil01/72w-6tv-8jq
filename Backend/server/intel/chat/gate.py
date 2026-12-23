"""An answer is shown while the model still writes it (design 23.4): sentence by sentence, each one checked before it goes out.

What stands on their screen stays there. A sentence with something wrong in it is put right first, and only that sentence
takes the moment longer. What the model says it has done waits until it is through: the tool may still come. When it looks
something up in between, or another model has to take over, the answer goes on from what they have read.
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
_PARTS = re.compile(r"(\s*(?:(?:[-*•+]|\d{1,2}[.)])[ \t]+)?)(.*?)(\s*)", re.S)       # "1. ", the sentence, the space after it

_AT = re.compile(r"\W*\d{1,2}:\d{2}")            # "**10:00** The fort": a line of a plan

GO_ON = """THEY HAVE READ THIS MUCH OF YOUR ANSWER ALREADY:
{shown}
Go on right after it, in the same language and form. Repeat none of it and do not greet again."""


def _plain(text: str) -> str:
    return re.sub(r"[\W_]+", " ", text.lower()).strip()


class Gate:
    """[settle] gives a sentence as it may be shown: as it is, put right, or "" to leave it out. None: it and all that follows
    wait until the model is through ([unshown])."""

    def __init__(self, settle: Callable[[str], Awaitable[Optional[str]]]):
        self.shown = ""                          # everything that went out, over all rounds
        self.put_right = 0                       # sentences that were not shown as they were written
        self._settle, self._news = settle, asyncio.Event()
        self._text = self._kept = ""             # still being written; whole sentences that wait
        self._wait = self._first = self._again = self._heard = self._cut = False
        self._fresh = True                       # a line begins here
        self._run = 0                            # which model is writing

    def begin(self, may_look: bool = False) -> None:
        """A new round. [may_look]: the model may still look something up. Its first sentence then waits for a second one:
        "Let me check that" is no part of an answer."""
        self._text = self._kept = ""
        self._wait, self._first, self._again, self._heard, self._cut = False, may_look, bool(self.shown), False, False
        self._fresh = not self.shown or self.shown.endswith("\n")

    def feed(self, piece: str) -> None:
        self._heard = True
        self._text += piece
        self._news.set()

    def end(self, text: str) -> None:
        """The model is through. Its words, in case they did not come piece by piece."""
        if not self._heard:
            self._text = text

    def restart(self) -> Optional[str]:
        """The model broke off: what the next one has to know."""
        self._text = self._kept = ""
        self._wait, self._again, self._cut = False, bool(self.shown), False
        self._fresh = not self.shown or self.shown.endswith("\n")
        self._run += 1
        self._news.set()
        return self.goes_on()

    def goes_on(self) -> Optional[str]:
        return GO_ON.format(shown=self.shown.strip()) if self.shown.strip() else None

    def unshown(self) -> str:
        """What the model wrote in this round and nobody has seen yet."""
        return "" if self._cut else self._kept + self._text

    def _sentence(self, over: bool) -> Optional[str]:
        """The next whole sentence with the space after it, or None while it is still being written."""
        at = 0
        while m := _END.search(self._text, at):
            at = m.end()
            if "\n" in m.group() or not _NOT_YET.search(self._text[:at].rstrip()):
                if self._first and not over and not self._text[at:].strip():
                    return None
                out, self._text = self._text[:at], self._text[at:]
                return out
        return None

    async def until(self, writing: asyncio.Future) -> AsyncIterator[str]:
        """What may be shown, as it comes, until [writing] is done. The last words, which no space follows, stay [unshown]."""
        while True:
            over = writing.done()
            if over and (writing.cancelled() or writing.exception() or getattr(writing.result(), "data", None)):
                return                           # it looks something up now: what was not shown yet was not the answer
            sentence = self._sentence(over)
            if sentence is None:
                if over:
                    return
                self._news.clear()
                news = asyncio.ensure_future(self._news.wait())
                try:
                    await asyncio.wait({writing, news}, return_when=asyncio.FIRST_COMPLETED)
                finally:
                    news.cancel()
                continue
            if self._wait or _PROPOSALS.match(sentence):
                self._wait = True
                self._kept += sentence
                continue
            piece = await self._piece(sentence)
            if piece:
                self._first = False
                self.shown += piece
                yield piece

    async def _piece(self, sentence: str) -> str:
        """What goes out for [sentence]."""
        lead, words, gap = _PARTS.fullmatch(re.sub(r"\n{3,}", "\n\n", prompt.clean(sentence))).groups()
        if not self.shown:
            lead = lead.lstrip()
        item, self._fresh = self._fresh and bool(lead.strip() or _AT.match(words)), "\n" in gap
        if self._again and len(said := _plain(words)) > 12 and said in _plain(self.shown):
            return ""                            # it says once more what they have read
        run = self._run
        right = await self._settle(words) if words and not self._cut else ""
        if run != self._run:
            return ""                            # that model is gone, and its sentence with it
        if right is None:
            self._wait = True
            self._kept += sentence
            return ""
        self.put_right += right != words
        if not right:                            # left out, and with its beginning all of an item; the paragraph still ends here
            self._cut = (item or self._cut) and "\n" not in gap
            return gap if "\n" in gap and self.shown and not self.shown.endswith("\n") else ""
        return lead + right + gap


def rest(answer: str, shown: str) -> Optional[str]:
    """What is still to be shown of the finished [answer]; None when it does not begin with what was [shown]."""
    if answer.startswith(shown):
        return answer[len(shown):]
    return "" if answer == shown.rstrip() else None
