"""The favourite artists of an account, and what they have just released.

The favourites and the answers ("no, do not download it") are kept here, one
JSON file per account, so a release is asked about once, not once a device.
"""

from __future__ import annotations

import json
import logging
import os
import threading
import time
from collections.abc import Callable
from datetime import date, timedelta
from pathlib import Path
from typing import Any

from .models import AlbumSummary, ArtistSummary
from .sync import account_key, clean_account_name

log = logging.getLogger(__name__)

# Out just before the artist became a favourite: still worth asking about.
LOOK_BACK = timedelta(days=14)
# The catalog is asked again about an artist after this long.
RECHECK_SECONDS = 2 * 3600
_MAX_ANSWERS = 2000

ReleasesFn = Callable[[str, date], list[AlbumSummary]]


class Favorites:
    def __init__(
        self,
        directory: Path,
        releases: ReleasesFn,
        today: Callable[[], date] = date.today,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self.directory = directory
        self._releases = releases
        self._today = today
        self._clock = clock
        self._lock = threading.Lock()
        # (artist, since) -> when it was asked, what came out.
        self._found: dict[tuple[str, str], tuple[float, list[AlbumSummary]]] = {}

    def _path(self, account: str) -> Path:
        return self.directory / f"{account_key(account)}.json"

    def _load(self, account: str) -> dict[str, Any]:
        path = self._path(account)
        if path.exists():
            return json.loads(path.read_text(encoding="utf-8"))
        return {"name": clean_account_name(account), "artists": {}, "answered": []}

    def _save(self, account: str, doc: dict[str, Any]) -> None:
        self.directory.mkdir(parents=True, exist_ok=True)
        path = self._path(account)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(doc, ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, path)

    def artists(self, account: str) -> list[ArtistSummary]:
        with self._lock:
            doc = self._load(account)
        return [
            ArtistSummary(artistId=key, name=a["name"], pictureUrl=a.get("pictureUrl"))
            for key, a in doc["artists"].items()
        ]

    def add(self, account: str, artist: ArtistSummary) -> None:
        with self._lock:
            doc = self._load(account)
            if artist.artistId in doc["artists"]:
                return
            doc["artists"][artist.artistId] = {
                "name": artist.name,
                "pictureUrl": artist.pictureUrl,
                "since": (self._today() - LOOK_BACK).isoformat(),
            }
            self._save(account, doc)

    def remove(self, account: str, artist_id: str) -> None:
        with self._lock:
            doc = self._load(account)
            if doc["artists"].pop(artist_id, None) is not None:
                self._save(account, doc)

    def answer(self, account: str, album_id: str) -> None:
        """Downloaded or refused: not to be asked about again."""
        with self._lock:
            doc = self._load(account)
            if album_id not in doc["answered"]:
                doc["answered"] = [*doc["answered"], album_id][-_MAX_ANSWERS:]
                self._save(account, doc)

    def new_releases(self, account: str) -> list[AlbumSummary]:
        """What the favourites released, without what was answered. An artist
        the catalog fails on is skipped: the next check will have it."""
        with self._lock:
            doc = self._load(account)
        answered = set(doc["answered"])
        result: list[AlbumSummary] = []
        seen: set[str] = set()
        for artist_id, artist in doc["artists"].items():
            for release in self._of(artist_id, artist["since"]):
                # A joint album of two favourites is one release.
                if release.albumId in answered or release.albumId in seen:
                    continue
                seen.add(release.albumId)
                result.append(release)
        return result

    def _of(self, artist_id: str, since: str) -> list[AlbumSummary]:
        key = (artist_id, since)
        known = self._found.get(key)
        if known is not None and self._clock() - known[0] < RECHECK_SECONDS:
            return known[1]
        try:
            found = self._releases(artist_id, date.fromisoformat(since))
        except Exception as exc:
            log.warning("New releases of artist %s: %s", artist_id, exc)
            return known[1] if known is not None else []
        self._found[key] = (self._clock(), found)
        return found
