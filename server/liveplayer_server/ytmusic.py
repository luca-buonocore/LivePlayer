"""Songs as YouTube Music lists them: the album audio sent by the label, with
its artists, length and the "explicit" mark.

yt-dlp reads the same page but only gives titles and ids. The mark matters:
YouTube often has the same song twice, as it is on the album and "clean"
(the words cut out or muted), with the same title, artist and length.
"""

from __future__ import annotations

import json
import re
import urllib.request
from collections.abc import Iterator
from typing import Any

from .models import SearchResult

_URL = "https://music.youtube.com/youtubei/v1/search?prettyPrint=false"
_CLIENT = {"clientName": "WEB_REMIX", "clientVersion": "1.20261201.01.00", "hl": "en"}
_SONGS_ONLY = "EgWKAQIIAWoKEAkQBRAKEAMQBA=="  # the "Songs" filter
_LENGTH = re.compile(r"^(?:(\d+):)?(\d{1,2}):(\d\d)$")


def fetch_songs(query: str, timeout: float = 10.0) -> list[SearchResult]:
    """The songs YouTube Music finds for [query]. Raises OSError/ValueError."""
    body = {"context": {"client": _CLIENT}, "query": query, "params": _SONGS_ONLY}
    request = urllib.request.Request(
        _URL,
        data=json.dumps(body).encode(),
        headers={
            "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0",
            "Origin": "https://music.youtube.com",
        },
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return parse_songs(json.loads(response.read().decode("utf-8")))


def parse_songs(data: Any) -> list[SearchResult]:
    rows = (_song(row) for row in _find(data, "musicResponsiveListItemRenderer"))
    return [song for song in rows if song is not None]


def _find(node: Any, key: str) -> Iterator[Any]:
    """Every value of [key], at any depth: the page's layout changes often."""
    if isinstance(node, dict):
        for k, value in node.items():
            if k == key:
                yield value
            else:
                yield from _find(value, key)
    elif isinstance(node, list):
        for value in node:
            yield from _find(value, key)


def _song(row: dict[str, Any]) -> SearchResult | None:
    video_id = (row.get("playlistItemData") or {}).get("videoId")
    columns = [
        [str(run.get("text") or "") for run in (column.get("text") or {}).get("runs") or []]
        for column in _find(
            row.get("flexColumns") or [], "musicResponsiveListItemFlexColumnRenderer"
        )
    ]
    if not video_id or len(columns) < 2 or not columns[0]:
        return None
    # "Sfera Ebbasta", ", ", "Shiva", " & ", "Geolier", " • ", "PUROSANGUE", " • ", "3:32"
    details = columns[1]
    end = details.index(" • ") if " • " in details else len(details)
    length = next((m for text in details if (m := _LENGTH.match(text))), None)
    icons = _find(row.get("badges") or [], "iconType")
    return SearchResult(
        videoId=video_id,
        title="".join(columns[0]),
        channel=", ".join(details[:end:2]),
        durationSec=(
            int(length[1] or 0) * 3600 + int(length[2]) * 60 + int(length[3]) if length else None
        ),
        thumbnailUrl=f"https://i.ytimg.com/vi/{video_id}/hqdefault.jpg",
        official=True,
        topic=True,
        explicit=any("EXPLICIT" in str(icon) for icon in icons),
    )
