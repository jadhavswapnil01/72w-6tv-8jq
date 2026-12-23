"""An answer is shown while the model still writes it (design 23.4): sentence by sentence, each one checked before it goes out.

It has to read as if it were written in one go. So every sentence is checked as soon as it is whole, beside the others, and
the answer begins only when there is enough to go on with: "Sure!" and then nothing for four seconds reads like a fault.
What stands on their screen stays there. A sentence with something wrong in it is put right first, and only that sentence
takes the moment longer. What the model says it has done waits until it is through: the tool may still come. When it looks
something up in between, or another model has to take over, the answer goes on from what they have read.
"""
from __future__ import annotations

import asyncio
import re
from collections import deque
from typing import AsyncIterator, Awaitable, Callable, NamedTuple, Optional

from . import prompt

ENOUGH = 90                                      # letters to begin with, about two lines on a phone
AT_ONCE = 3                                      # sentences being checked at a time: a doubtful one costs a call to a model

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


def _alike(sentence: str, before: str) -> bool:
    """Whether one sentence of [before] says nearly the same: most of the words that carry something are in it."""
    def own(text: str) -> set[str]:
        return {w for w in _plain(text).split() if len(w) > 3 or not w.isascii()}
    new = own(sentence)
    return len(new) >= 4 and any(len(new & own(s)) >= 0.6 * len(new) for s in _END.split(before))


class _Sentence(NamedTuple):
    raw: str                                     # as the model wrote it, with the space behind it
    lead: str
    words: str
    gap: str
    settled: Optional["asyncio.Future[Optional[str]]"]       # how it may be shown, once that is known


class Gate:
    """[settle] gives a sentence, told what stands before it, as it may be shown: as it is, put right, or "" to leave it out. None:
    it and all that follows wait until the model is through ([unshown]). [enough]: it does not begin with fewer letters, unless
    that is the whole answer."""

    def __init__(self, settle: Callable[[str, str], Awaitable[Optional[str]]], enough: int = ENOUGH):
        self.shown = ""                          # everything that went out, over all rounds
        self.put_right = 0                       # sentences that were not shown as they were written
        self._settle, self._news, self._enough = settle, asyncio.Event(), enough
        self._room = asyncio.Semaphore(AT_ONCE)
        self._text = self._kept = ""             # still being written; whole sentences that wait for the end
        self._line: deque[_Sentence] = deque()   # whole sentences on their way out
        self._ready = ""                         # could go out, but is too little to begin with
        self._wait = self._first = self._again = self._opens = self._heard = self._cut = False
        self._fresh = True                       # a line begins here

    def begin(self, may_look: bool = False) -> None:
        """A new round. [may_look]: the model may still look something up. Its first sentence then waits for a second one:
        "Let me check that" is no part of an answer."""
        self._anew()
        self._first, self._heard = may_look, False

    def _empty_line(self) -> None:
        for x in self._line:
            if x.settled:
                x.settled.cancel()
        self._line.clear()

    def _anew(self) -> None:
        self._empty_line()
        self._text = self._kept = self._ready = ""
        self._wait, self._again, self._cut = False, bool(self.shown), False
        self._opens = self._again                # its first sentences may open the answer a second time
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
        self._anew()
        self._news.set()
        return self.goes_on()

    def goes_on(self) -> Optional[str]:
        return GO_ON.format(shown=self.shown.strip()) if self.shown.strip() else None

    def unshown(self) -> str:
        """What the model wrote in this round and nobody has seen yet."""
        return self._ready + ("" if self._cut else self._kept + self._text)

    def _sentence(self, over: bool) -> Optional[str]:
        """The next whole sentence with the space after it, or None while it is still being written."""
        at = 0
        while m := _END.search(self._text, at):
            at = m.end()
            if "\n" in m.group() or not _NOT_YET.search(self._text[:at].rstrip()):
                if self._first and not over and not self._text[at:].strip():
                    return None
                out, self._text, self._first = self._text[:at], self._text[at:], False
                return out
        return None

    async def until(self, writing: asyncio.Future) -> AsyncIterator[str]:
        """What may be shown, as it comes, until [writing] is done. The last words, which no space follows, stay [unshown]."""
        try:
            while True:
                over = writing.done()
                if over and (writing.cancelled() or writing.exception() or getattr(writing.result(), "data", None)):
                    return                       # it looks something up now: what was not shown yet was not the answer
                while (sentence := self._sentence(over)) is not None:
                    self._queue(sentence)
                while self._line and (self._line[0].settled is None or self._line[0].settled.done()):
                    self._ready += self._piece(self._line.popleft())
                through = over and not self._line
                if self._ready and (self.shown or len(self._ready) >= self._enough or through and not self._to_come()):
                    piece, self._ready = self._ready, ""
                    self.shown += piece
                    yield piece
                elif through:
                    return
                else:
                    await self._more(None if over else writing)
        finally:
            self._empty_line()

    def _to_come(self) -> bool:
        """Whether more of the answer waits for the end: a short beginning then goes out with it."""
        left = "" if self._cut else (self._kept + self._text).strip()
        return bool(left) and not _PROPOSALS.match(left)

    async def _more(self, writing: Optional[asyncio.Future]) -> None:
        """Until something has changed."""
        self._news.clear()
        news = asyncio.ensure_future(self._news.wait())
        others = {writing, self._line[0].settled if self._line else None} - {None}
        try:
            await asyncio.wait({news, *others}, return_when=asyncio.FIRST_COMPLETED)
        finally:
            news.cancel()

    def _queue(self, sentence: str) -> None:
        """A whole sentence: its check begins now, whatever is still being checked before it."""
        if self._wait or _PROPOSALS.match(sentence):
            self._wait = True
            self._kept += sentence
            return
        lead, words, gap = _PARTS.fullmatch(re.sub(r"\n{3,}", "\n\n", prompt.clean(sentence))).groups()
        before = self.shown + self._ready + "".join(x.raw for x in self._line)
        self._line.append(_Sentence(sentence, lead, words, gap, asyncio.ensure_future(self._check(words, before)) if words else None))

    async def _check(self, words: str, before: str) -> Optional[str]:
        async with self._room:
            return await self._settle(words, before)

    def _piece(self, x: _Sentence) -> str:
        """What goes out for a sentence whose turn has come."""
        so_far = self.shown + self._ready
        lead = x.lead if so_far else x.lead.lstrip()
        item, self._fresh = self._fresh and bool(lead.strip() or _AT.match(x.words)), "\n" in x.gap
        if self._again and len(said := _plain(x.words)) > 12 and (said in _plain(so_far) or self._opens and _alike(x.words, so_far)):
            return ""                            # it says once more what they have read
        self._opens = self._opens and not x.words
        right = x.settled.result() if x.settled and not self._cut else ""
        if right is None:
            self._wait = True
            self._kept = "".join(y.raw for y in (x, *self._line)) + self._kept
            self._empty_line()
            return ""
        self.put_right += right != x.words
        if not right:                            # left out, and with its beginning all of an item; the paragraph still ends here
            self._cut = (item or self._cut) and "\n" not in x.gap
            return x.gap if "\n" in x.gap and so_far and not so_far.endswith("\n") else ""
        return lead + right + x.gap


def rest(answer: str, shown: str) -> Optional[str]:
    """What is still to be shown of the finished [answer]; None when it does not begin with what was [shown]."""
    if answer.startswith(shown):
        return answer[len(shown):]
    return "" if answer == shown.rstrip() else None
