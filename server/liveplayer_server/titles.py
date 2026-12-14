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
    "lyric", "lyrics", "testo", "con", "visual", "visualizer", "visualiser",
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


def _is_artist(left: str, artist: str) -> bool:
    """The artist's name, or a short form of it ("Rondo" for "Rondodasosa")."""
    nl, na = normalize(left), normalize(artist)
    return bool(nl and na) and (nl == na or nl.startswith(na) or na.startswith(nl))


def strip_artist_prefix(title: str, artist: str) -> str:
    """"Artist - Title" → "Title", only when the prefix really is the artist.
    Also "Artist X Title", as many rappers name their videos ("Rondo X
    TOKYO"), when nothing else in the title is separated by a dash."""
    for sep in (" - ", " – ", " — "):
        if sep in title:
            left, right = title.split(sep, 1)
            if _is_artist(left, artist):
                return right.strip()
    if any(sep in title for sep in (" - ", " – ", " — ")):
        return title
    for sep in (" X ", " x ", " × "):
        if sep in title:
            left, right = title.split(sep, 1)
            if len(normalize(left)) >= 3 and _is_artist(left, artist):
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


def literal_query(query: str) -> str:
    """[query] with the words YouTube would take for "without this word" in
    quotes: searching for "Lazza -3" leaves out every "3", the song "-3"
    first of all."""
    return " ".join(
        f'"{word}"' if len(word) > 1 and word[0] == "-" and word[1] != "-" else word
        for word in query.split()
    )


# Words that can make YouTube's search come back empty for an anonymous
# client like yt-dlp ("tha supreme fuck 3x": no results; "tha supreme 3x":
# the song). Which queries are blocked is not consistent, so they are only
# dropped on a retry, after an empty answer.
_SUSPECT_WORDS = {
    "fuck", "fucks", "fucked", "fck", "fuk", "sex", "sexx", "porn", "porno",
    "nude", "nudes", "naked", "xxx", "cum", "pussy", "nsfw",
}  # fmt: skip


def soften_query(query: str) -> tuple[str, list[str]] | None:
    """The query without the words that may get it blocked, and the words
    removed; None if there is nothing to remove (or nothing would be left)."""
    kept: list[str] = []
    removed: list[str] = []
    for word in query.split():
        bare = normalize(word)
        if "*" in word or bare in _SUSPECT_WORDS:
            removed.append(bare.replace(" ", "") or word)
        else:
            kept.append(word)
    if not removed or not kept:
        return None
    return " ".join(kept), removed


def mentions_all(title: str, words: list[str]) -> bool:
    """True if [title] contains every word, as whole normalized words
    ("F*CK" in a title counts as "fck")."""
    present = set(normalize(title.replace("*", "")).split())
    return all(normalize(w.replace("*", "")).replace(" ", "") in present for w in words)
