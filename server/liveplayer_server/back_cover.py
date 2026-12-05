"""The back of an album's sleeve, when someone scanned it.

The Cover Art Archive (MusicBrainz) has pictures of each edition of an
album, tagged ("Back"), scans for the most part. A vinyl edition first;
else a CD (the same artwork most of the time, not square: the app shows it
whole on the sleeve). None: the app draws its own back with the tracklist.

(Not Discogs: its pictures are photos taken by sellers, often blurred and
in poor light.)

MusicBrainz allows one request a second: answers are kept on disk, a
missing back is asked again after a while (someone may upload it).
"""

from __future__ import annotations

import json
import logging
import re
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable
from pathlib import Path
from typing import Any

from .titles import normalize

log = logging.getLogger(__name__)

Fetch = Callable[[str], Any]

_MB = "https://musicbrainz.org/ws/2"
_CAA = "https://coverartarchive.org"
_HEADERS = {"User-Agent": "lp-client/1.0", "Accept": "application/json"}

# A back nobody has uploaded yet: ask again after this long.
RETRY_MISSING_SEC = 14 * 24 * 3600

# Bumped when the search changes: older "not found" answers are asked again.
_VERSION = 4  # 4: no Discogs (its answers are dropped)

# "Too many requests" (MusicBrainz says 503): wait and retry.
_BUSY = (429, 503)
_RETRIES = (2.0, 4.0)


def _open_json(req: urllib.request.Request) -> Any:
    try:
        with urllib.request.urlopen(req, timeout=12) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            return None  # e.g. the Cover Art Archive: no pictures for that release
        raise


def _fetch_json(url: str) -> Any:
    return _open_json(urllib.request.Request(url, headers=_HEADERS))


class BackCovers:
    def __init__(
        self,
        cache_file: Path,
        fetch: Fetch | None = None,
        pause: float = 1.1,
    ) -> None:
        self._file = cache_file
        self._fetch = fetch or _fetch_json
        self._pause = pause
        self._lock = threading.Lock()  # one request at a time
        self._last = 0.0
        self._known: dict[str, dict[str, Any]] = {}
        try:
            self._known = json.loads(cache_file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            pass

    def find(self, artist: str, title: str) -> str | None:
        """The URL of a photo of the back of the album's sleeve, or None."""
        key = f"v{_VERSION}|{normalize(artist)}|{normalize(title)}"
        known = self._known.get(key)
        if known is not None and (
            known.get("url") or time.time() - known.get("at", 0) < RETRY_MISSING_SEC
        ):
            return known.get("url") or None
        with self._lock:
            try:
                url = self._lookup(artist, title)
            except Exception as exc:  # offline, rate limited: try again next time
                log.info("Back cover of %s - %s not found: %s", artist, title, exc)
                return None
            self._known[key] = {"url": url, "at": time.time()}
            self._save()
        return url

    def _get(self, url: str) -> Any:
        """One request, spaced from the previous one, again when busy."""
        for pause in (*_RETRIES, None):
            wait = self._last + self._pause - time.monotonic()
            if wait > 0:
                time.sleep(wait)
            try:
                return self._fetch(url)
            except urllib.error.HTTPError as exc:
                if exc.code not in _BUSY or pause is None:
                    raise
                time.sleep(pause * self._pause / 1.1)
            finally:
                self._last = time.monotonic()
        return None

    def _lookup(self, artist: str, title: str) -> str | None:
        # A joint album ("Drake, 21 Savage"): its first artist.
        artist = re.split(r",| & | x | feat\.? ", artist, maxsplit=1)[0].strip() or artist
        vinyl, other = self._cover_art_archive(artist, title)
        return vinyl or other

    def _cover_art_archive(self, artist: str, title: str) -> tuple[str | None, str | None]:
        """The back of a vinyl edition, and of another one (a CD)."""
        query = f'releasegroup:"{_escape(title)}" AND artist:"{_escape(artist)}"'
        found = self._get(
            f"{_MB}/release-group?fmt=json&limit=5&query=" + urllib.parse.quote(query)
        ) or {}
        wanted = normalize(title)
        group = next(
            (
                g
                for g in found.get("release-groups") or []
                if normalize(g.get("title") or "") == wanted and (g.get("score") or 0) >= 90
            ),
            None,
        )
        if group is None:
            return None, None
        releases = (
            self._get(f"{_MB}/release?release-group={group['id']}&inc=media&fmt=json&limit=100")
            or {}
        ).get("releases") or []

        def is_vinyl(r: dict[str, Any]) -> bool:
            return any("vinyl" in (m.get("format") or "").lower() for m in r.get("media") or [])

        with_back = [r for r in releases if (r.get("cover-art-archive") or {}).get("back")]
        # Vinyl first, official first, the first pressing first.
        with_back.sort(
            key=lambda r: (not is_vinyl(r), r.get("status") != "Official", r.get("date") or "9999")
        )
        vinyl = other = None
        for release in with_back[:4]:
            art = self._get(f"{_CAA}/release/{release['id']}") or {}
            for image in art.get("images") or []:
                if "Back" in (image.get("types") or []):
                    thumbs = image.get("thumbnails") or {}
                    url = thumbs.get("1200") or thumbs.get("large") or image.get("image")
                    # The archive answers "http://": iOS only loads https.
                    if isinstance(url, str) and url.startswith("http://"):
                        url = "https://" + url[len("http://") :]
                    if is_vinyl(release):
                        return url, None
                    other = other or url
                    break
            if other:
                break  # releases are sorted: no vinyl with a back is left
        return vinyl, other

    def _save(self) -> None:
        try:
            self._file.parent.mkdir(parents=True, exist_ok=True)
            tmp = self._file.with_suffix(".tmp")
            tmp.write_text(json.dumps(self._known), encoding="utf-8")
            tmp.replace(self._file)
        except OSError:
            log.exception("Could not save the back covers")


def _escape(text: str) -> str:
    """Lucene query syntax: quotes and backslashes inside a phrase."""
    return text.replace("\\", "\\\\").replace('"', '\\"')
