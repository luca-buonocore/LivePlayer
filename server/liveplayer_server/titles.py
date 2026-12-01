"""Conservative clean-up of YouTube video titles.

Only *noise* is removed: bracketed or "|"-separated segments made exclusively
of words like "official", "audio", "video", "lyrics", "visualizer"...
Anything meaningful (feat., remix, live, acoustic, prod., ...) is kept, so a
title is never cut down to something wrong. The raw title is always kept
alongside (the app searches both).
"""

from __future__ import annotations

import re
import unicodedata

_NOISE_WORDS = {
    "official", "officiel", "oficial", "ufficiale", "ufficial",
    "audio", "video", "videoclip", "clip", "music", "musica",
    "lyric", "lyrics", "testo", "con", "visualizer", "visualiser",
    "hd", "hq", "4k", "mv", "explicit", "audio/video", "&", "+", "/",
}

_BRACKETS = re.compile(r"\s*[\(\[\{]([^\(\)\[\]\{\}]*)[\)\]\}]")
_YEAR = re.compile(r"^(19|20)\d\d$")
_SPACES = re.compile(r"\s+")


def normalize(text: str) -> str:
    """Lowercase, accent-free, alphanumeric-only form used for comparisons."""
    text = unicodedata.normalize("NFKD", text)
    text = "".join(c for c in text if not unicodedata.combining(c)).lower()
    text = re.sub(r"[^a-z0-9]+", " ", text)
    return _SPACES.sub(" ", text).strip()


def _is_noise(segment: str) -> bool:
    words = [w for w in re.split(r"[\s,.:;!/]+", segment.lower()) if w]
    if not words:
        return True
    return all(w in _NOISE_WORDS or _YEAR.match(w) for w in words)


def strip_artist_prefix(title: str, artist: str) -> str:
    """"Artist - Title" → "Title", only when the prefix really is the artist."""
    for sep in (" - ", " – ", " — "):
        if sep in title:
            left, right = title.split(sep, 1)
            nl, na = normalize(left), normalize(artist)
            if nl and na and (nl == na or nl.startswith(na) or na.startswith(nl)):
                return right.strip()
    return title


def clean_title(raw: str, artist: str = "") -> str:
    title = raw.strip()
    if artist:
        title = strip_artist_prefix(title, artist)

    # Drop noise-only bracketed segments, keep the others untouched.
    title = _BRACKETS.sub(lambda m: "" if _is_noise(m.group(1)) else m.group(0), title)

    # "Moonlight | Official Video" / "Moonlight // Lyrics"
    for sep in (" | ", " // ", " ｜ "):
        if sep in title:
            parts = title.split(sep)
            kept = [p for i, p in enumerate(parts) if i == 0 or not _is_noise(p)]
            title = sep.join(kept)

    title = _SPACES.sub(" ", title).strip(" -–—|")
    return title or raw.strip()


def clean_artist(name: str) -> str:
    """Channel name → artist name ("Sfera Ebbasta - Topic", "SferaEbbastaVEVO")."""
    name = re.sub(r"\s+-\s+Topic$", "", name.strip())
    name = re.sub(r"\s*VEVO$", "", name)
    name = re.sub(r"\s+(Official|Ufficiale)$", "", name, flags=re.IGNORECASE)
    return name.strip()
