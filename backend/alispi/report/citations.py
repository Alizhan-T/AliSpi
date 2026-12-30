"""Reference list entries for papers: GOST, APA and BibTeX."""

from __future__ import annotations

import re
from datetime import date

from ..models import CrawlResult


def _split(name: str) -> tuple[str, list[str]]:
    parts = name.replace(",", " ").split()
    return (parts[-1], parts[:-1]) if parts else ("", [])


def _authors(r: CrawlResult) -> list[str]:
    return [str(a) for a in (r.extra.get("authors") or []) if a]


def _link(r: CrawlResult) -> str:
    return str(r.extra.get("doi") or r.url)


def gost(r: CrawlResult, today: date) -> str:
    names = []
    for name in _authors(r)[:3]:
        last, first = _split(name)
        names.append(" ".join([last, *(f"{f[0]}." for f in first)]))
    more = " и др." if len(_authors(r)) > 3 and re.search("[а-яё]", r.original_title, re.I) else " et al." if len(_authors(r)) > 3 else ""
    lead = f"{', '.join(names)}{more} " if names else ""
    venue = f" // {r.extra['venue']}" if r.extra.get("venue") else ""
    year = f". – {r.extra['year']}" if r.extra.get("year") else ""
    return f"{lead}{r.original_title}{venue}{year}. – URL: {_link(r)} (дата обращения: {today:%d.%m.%Y})."


def apa(r: CrawlResult) -> str:
    names = []
    for name in _authors(r)[:20]:
        last, first = _split(name)
        names.append(f"{last}, {' '.join(f'{f[0]}.' for f in first)}" if first else last)
    lead = ", ".join(names[:-1]) + (", & " if len(names) > 1 else "") + names[-1] if names else r.original_title
    title = "" if not names else f" {r.original_title}."
    venue = f" {r.extra['venue']}." if r.extra.get("venue") else ""
    return f"{lead} ({r.extra.get('year') or 'n.d.'}).{title}{venue} {_link(r)}"


def bibtex(r: CrawlResult) -> str:
    last = re.sub(r"\W", "", _split(_authors(r)[0])[0]) if _authors(r) else "paper"
    word = next((w for w in re.findall(r"\w+", r.original_title) if len(w) > 3), "")
    fields = {
        "title": r.original_title,
        "author": " and ".join(_authors(r)),
        "journal": r.extra.get("venue") or "",
        "year": r.extra.get("year") or "",
        "doi": str(r.extra.get("doi") or "").removeprefix("https://doi.org/"),
        "url": r.url,
    }
    body = ",\n".join(f"  {k} = {{{str(v).replace('{', '').replace('}', '')}}}" for k, v in fields.items() if v)
    return f"@article{{{last.lower()}{r.extra.get('year') or ''}{word.lower()},\n{body}\n}}"
