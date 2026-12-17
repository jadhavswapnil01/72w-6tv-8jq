"""Just enough wikitext for Wikivoyage: listing templates ({{see|...}}) and plain section text."""
from __future__ import annotations

import html
import re
from typing import Iterator

LISTINGS = {"see", "do", "buy", "eat", "drink", "sleep", "listing", "go", "station"}


def _end_of_template(text: str, start: int) -> int:
    """Index just after the `}}` that closes the template opening at `start`."""
    depth, i = 0, start
    while i < len(text) - 1:
        two = text[i:i + 2]
        if two == "{{":
            depth += 1
            i += 2
            continue
        if two == "}}":
            depth -= 1
            i += 2
            if depth == 0:
                return i
            continue
        i += 1
    return len(text)


def _split_params(body: str) -> list[str]:
    parts, depth_t, depth_l, cur = [], 0, 0, []
    i = 0
    while i < len(body):
        two = body[i:i + 2]
        if two == "{{":
            depth_t += 1; cur.append(two); i += 2; continue
        if two == "}}":
            depth_t -= 1; cur.append(two); i += 2; continue
        if two == "[[":
            depth_l += 1; cur.append(two); i += 2; continue
        if two == "]]":
            depth_l -= 1; cur.append(two); i += 2; continue
        if body[i] == "|" and depth_t == 0 and depth_l == 0:
            parts.append("".join(cur)); cur = []; i += 1; continue
        cur.append(body[i]); i += 1
    parts.append("".join(cur))
    return parts


def clean(value: str) -> str:
    """Wikitext to plain text: links, bold, refs, small templates."""
    v = value or ""
    v = re.sub(r"<ref[^>]*?/>", "", v, flags=re.S)
    v = re.sub(r"<ref[^>]*>.*?</ref>", "", v, flags=re.S)
    v = re.sub(r"<!--.*?-->", "", v, flags=re.S)
    v = re.sub(r"\{\{\s*(?:IATA|station|marker)\s*\|([^|}]*)[^}]*\}\}", r"\1", v, flags=re.I)
    v = re.sub(r"\{\{\s*(?:dead link|citation needed|cn|clarify|update)[^}]*\}\}", "", v, flags=re.I)
    v = re.sub(r"\{\{[^{}]*\}\}", "", v)
    # Pictures and categories are not text ("[[File:Peak.jpg|thumb|View from the [[peak]]]]").
    v = re.sub(r"\[\[\s*(?:File|Image|Category)\s*:[^\[\]]*(?:\[\[[^\]]*\]\][^\[\]]*)*\]\]", "", v, flags=re.I)
    v = re.sub(r"\[\[(?:[^|\]]*\|)?([^\]]+)\]\]", r"\1", v)
    v = re.sub(r"\[https?://\S+\s+([^\]]+)\]", r"\1", v)
    v = re.sub(r"\[https?://\S+\]", "", v)
    v = re.sub(r"'{2,}", "", v)
    v = re.sub(r"<[^>]+>", " ", v)
    v = html.unescape(v)
    return re.sub(r"\s+", " ", v).strip(" ;,")


def listings(text: str) -> Iterator[dict]:
    """Every listing template with its section ("See", "Eat"...) and cleaned fields."""
    section = ""
    heads = [(m.start(), m.group(1).strip()) for m in re.finditer(r"^==+\s*([^=]+?)\s*==+\s*$", text, re.M)]
    for m in re.finditer(r"\{\{\s*(\w+)\s*\n?\s*\|", text):
        name = m.group(1).lower()
        if name not in LISTINGS:
            continue
        for pos, h in heads:
            if pos < m.start():
                section = h
        end = _end_of_template(text, m.start())
        body = text[m.start() + 2:end - 2]
        params = _split_params(body)[1:]
        fields = {}
        for p in params:
            if "=" in p:
                k, v = p.split("=", 1)
                fields[k.strip().lower()] = clean(v)
        if not fields.get("name"):
            continue
        fields["type"] = fields.get("type") or name
        fields["section"] = section
        for k in ("lat", "long"):
            try:
                fields[k] = float(fields[k]) if fields.get(k) else None
            except ValueError:
                fields[k] = None
        if fields["lat"] is None or fields["long"] is None:
            fields["lat"] = fields["long"] = None
        yield fields


def sections(text: str, max_chars: int = 6000) -> list[tuple[str, str]]:
    """(heading path, plain text) per section, listings turned into short lines."""
    def listing_line(m: re.Match) -> str:
        end = _end_of_template(text, m.start())
        params = _split_params(text[m.start() + 2:end - 2])[1:]
        f = {p.split("=", 1)[0].strip().lower(): clean(p.split("=", 1)[1]) for p in params if "=" in p}
        bits = [f.get("name", "")]
        for k in ("directions", "hours", "price", "content"):
            if f.get(k):
                bits.append(f"{k}: {f[k]}")
        return "\n" + "; ".join(b for b in bits if b) + "\n"

    # Replace listings by lines, keeping positions simple: rebuild the text piecewise.
    out, last = [], 0
    for m in re.finditer(r"\{\{\s*(\w+)\s*\n?\s*\|", text):
        if m.group(1).lower() not in LISTINGS or m.start() < last:
            continue
        out.append(text[last:m.start()])
        out.append(listing_line(m))
        last = _end_of_template(text, m.start())
    out.append(text[last:])
    flat = "".join(out)
    result, path = [], []
    parts = re.split(r"^(==+)\s*([^=]+?)\s*==+\s*$", flat, flags=re.M)
    lead = clean(parts[0])
    if lead:
        result.append(("Introduction", lead[:max_chars]))
    for i in range(1, len(parts) - 2, 3):
        level = len(parts[i]) - 1
        path = path[:level - 1] + [parts[i + 1].strip()]
        body = "\n".join(clean(line.lstrip("*#: ")) for line in parts[i + 2].splitlines())
        body = re.sub(r"\n{2,}", "\n", body).strip()
        if len(body) > 40:
            result.append((" > ".join(path), body[:max_chars]))
    return result
