"""Artist pictures: the avatar of the artist's own YouTube channel.

Blocking: run in a worker thread.
"""

from __future__ import annotations

import logging
from collections import Counter
from typing import Callable

from .models import SearchResult
from .titles import clean_artist, normalize

log = logging.getLogger("liveplayer_server.pictures")

SearchFn = Callable[[str, int], list[SearchResult]]
AvatarFn = Callable[[str], "str | None"]


def _compact(text: str) -> str:
    return "".join(c for c in normalize(text) if c.isalnum())


def artist_channel(results: list[SearchResult], name: str) -> str | None:
    """The channel id that belongs to the artist [name]: among the search
    results, the most frequent channel whose name is the artist's
    ("LAZZA OFFICIAL", "SferaEbbastaVEVO", "Anna - Topic" all count).

    A channel that only starts with the name ("Geolier2 OFFICIAL") counts
    when it dominates the results (at least 3 videos)."""
    wanted = _compact(name)
    if not wanted:
        return None
    exact: Counter[str] = Counter()
    loose: Counter[str] = Counter()
    for r in results:
        if not r.channelId:
            continue
        channel = _compact(clean_artist(r.channel))
        if channel == wanted:
            exact[r.channelId] += 1
        elif channel.startswith(wanted) and len(channel) - len(wanted) <= 2:
            loose[r.channelId] += 1
    if exact:
        return exact.most_common(1)[0][0]
    if loose:
        channel_id, count = loose.most_common(1)[0]
        if count >= 3:
            return channel_id
    return None


class ArtistPictures:
    """Caches results (also misses) in memory."""

    def __init__(self, search: SearchFn, avatar: AvatarFn) -> None:
        self._search = search
        self._avatar = avatar
        self._cache: dict[str, str | None] = {}

    def picture(self, name: str) -> str | None:
        key = normalize(name)
        if key in self._cache:
            return self._cache[key]
        url = None
        try:
            channel = artist_channel(self._search(name, 12), name)
            if channel:
                url = self._avatar(channel)
        except Exception as exc:  # not cached: may work next time
            log.warning("Artist picture for %r failed: %s", name, exc)
            return None
        self._cache[key] = url
        return url
