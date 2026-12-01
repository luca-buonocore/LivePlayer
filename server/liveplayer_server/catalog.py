"""Music catalog lookup (Deezer public API: free, no key) and YouTube matching.

Used to turn a YouTube video into proper metadata (real title, album, track
number, year, square cover) and to resolve a whole album to YouTube videos.
All functions are blocking: run them in a worker thread.
"""

from __future__ import annotations

import json
import logging
import re
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from difflib import SequenceMatcher
from typing import Any, Protocol

from .models import (
    AlbumInfo,
    AlbumSummary,
    AlbumTrack,
    ArtistSummary,
    SearchResult,
    TrackInfo,
    TrackMetadata,
)
from .titles import clean_artist, clean_title, normalize

log = logging.getLogger("liveplayer_server.catalog")

TITLE_THRESHOLD = 0.85
# Music videos often have intros/outros: the duration is only a soft signal
# for the catalog, but a strict one when picking a YouTube upload for an
# album track (there we want the plain audio).
CATALOG_DURATION_TOLERANCE_SEC = 45
YOUTUBE_DURATION_TOLERANCE_SEC = 15


@dataclass(frozen=True)
class CatalogTrack:
    id: str
    title: str
    artist: str
    duration_sec: int | None
    album_id: str | None = None
    album_title: str | None = None
    artwork_url: str | None = None


@dataclass(frozen=True)
class CatalogAlbum:
    id: str
    title: str
    artist: str
    year: int | None
    artwork_url: str | None
    record_type: str | None = None  # "album", "single", "ep", "compile"
    tracks: list[CatalogTrack] = field(default_factory=list)  # in album order
    track_count: int | None = None  # known even when tracks are not loaded
    # Only filled for discographies, to tell the artist's own releases apart.
    fans: int | None = None
    label: str | None = None
    main_artist_id: str | None = None


@dataclass(frozen=True)
class CatalogArtist:
    id: str
    name: str
    picture_url: str | None
    album_count: int | None
    fans: int | None


class CatalogClient(Protocol):
    def search_tracks(self, query: str, limit: int) -> list[CatalogTrack]: ...

    def album(self, album_id: str) -> CatalogAlbum | None: ...

    def search_albums(self, query: str, limit: int) -> list[CatalogAlbum]:
        """Albums without their tracks (track_count set)."""
        ...

    def search_artists(self, query: str, limit: int) -> list[CatalogArtist]: ...

    def artist_albums(self, artist_id: str) -> list[CatalogAlbum]:
        """Discography, newest first, without tracks (year set)."""
        ...


class DeezerClient:
    BASE = "https://api.deezer.com"

    def __init__(self, timeout: float = 8.0) -> None:
        self.timeout = timeout

    def _get(self, path: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
        for attempt in range(4):
            try:
                return self._get_once(path, params)
            except _QuotaExceeded:
                time.sleep(1.0 + attempt)
        return self._get_once(path, params)

    def _get_once(self, path: str, params: dict[str, Any] | None) -> dict[str, Any]:
        url = f"{self.BASE}/{path}"
        if params:
            url += "?" + urllib.parse.urlencode(params)
        req = urllib.request.Request(url, headers={"User-Agent": "LivePlayer/1.0"})
        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        if isinstance(data, dict) and "error" in data:
            error = data["error"]
            if error.get("code") == 800:  # "no data"
                return {}
            if error.get("code") == 4:
                raise _QuotaExceeded()
            raise OSError(f"Deezer error: {error}")
        return data

    @staticmethod
    def _track(item: dict[str, Any], album: dict[str, Any] | None = None) -> CatalogTrack:
        album = album or item.get("album") or {}
        return CatalogTrack(
            id=str(item["id"]),
            title=item.get("title") or "",
            artist=(item.get("artist") or {}).get("name") or "",
            duration_sec=item.get("duration") or None,
            album_id=str(album["id"]) if album.get("id") else None,
            album_title=album.get("title"),
            artwork_url=album.get("cover_xl") or album.get("cover_big"),
        )

    def search_tracks(self, query: str, limit: int) -> list[CatalogTrack]:
        data = self._get("search", {"q": query, "limit": limit})
        return [self._track(i) for i in data.get("data") or [] if i.get("type") == "track"]

    def search_albums(self, query: str, limit: int) -> list[CatalogAlbum]:
        data = self._get("search/album", {"q": query, "limit": limit})
        return [
            CatalogAlbum(
                id=str(a["id"]),
                title=a.get("title") or "",
                artist=(a.get("artist") or {}).get("name") or "",
                year=None,  # not in search results
                artwork_url=a.get("cover_xl") or a.get("cover_big"),
                record_type=a.get("record_type"),
                track_count=a.get("nb_tracks"),
            )
            for a in data.get("data") or []
            if a.get("id")
        ]

    def search_artists(self, query: str, limit: int) -> list[CatalogArtist]:
        data = self._get("search/artist", {"q": query, "limit": limit})
        return [
            CatalogArtist(
                id=str(a["id"]),
                name=a.get("name") or "",
                picture_url=a.get("picture_xl") or a.get("picture_big"),
                album_count=a.get("nb_album"),
                fans=a.get("nb_fan"),
            )
            for a in data.get("data") or []
            if a.get("id")
        ]

    def artist_albums(self, artist_id: str) -> list[CatalogAlbum]:
        artist = self._get(f"artist/{artist_id}")
        name = artist.get("name") or ""
        data = self._get(f"artist/{artist_id}/albums", {"limit": 200})
        items = [a for a in data.get("data") or [] if a.get("id")]

        # The listing lacks label and main artist: Deezer mixes in releases
        # where the artist is only featured and, worse, releases of other
        # artists with the same name. The details tell them apart.
        def details(a: dict[str, Any]) -> dict[str, Any]:
            try:
                return self._get(f"album/{a['id']}")
            except Exception as exc:  # keep the listing data
                log.warning("Deezer album %s: %s", a["id"], exc)
                return {}

        with ThreadPoolExecutor(max_workers=4) as pool:
            full = list(pool.map(details, items))

        albums = []
        for a, d in zip(items, full):
            date = a.get("release_date") or ""
            main = (d.get("artist") or {}).get("id")
            albums.append(
                CatalogAlbum(
                    id=str(a["id"]),
                    title=a.get("title") or "",
                    artist=(d.get("artist") or {}).get("name") or name,
                    year=int(date[:4]) if date[:4].isdigit() else None,
                    artwork_url=a.get("cover_xl") or a.get("cover_big"),
                    record_type=a.get("record_type"),
                    track_count=a.get("nb_tracks") or d.get("nb_tracks"),
                    fans=a.get("fans") if a.get("fans") is not None else d.get("fans"),
                    label=d.get("label"),
                    main_artist_id=str(main) if main else None,
                )
            )
        return albums

    def album(self, album_id: str) -> CatalogAlbum | None:
        data = self._get(f"album/{album_id}")
        if not data.get("id"):
            return None
        tracks = [self._track(t, data) for t in (data.get("tracks") or {}).get("data") or []]
        date = data.get("release_date") or ""
        return CatalogAlbum(
            id=str(data["id"]),
            title=data.get("title") or "",
            artist=(data.get("artist") or {}).get("name") or "",
            year=int(date[:4]) if date[:4].isdigit() else None,
            artwork_url=data.get("cover_xl") or data.get("cover_big"),
            record_type=data.get("record_type"),
            tracks=tracks,
            track_count=len(tracks),
        )


class _QuotaExceeded(Exception):
    pass


# --------------------------------------------------------------------------
# Pure helpers
# --------------------------------------------------------------------------


def _label_key(label: str) -> str:
    """"Universal Music Italia srL." and "Universal Music Italia" match."""
    words = normalize(label).split()
    while words and words[-1] in {"srl", "spa", "ltd", "llc", "inc", "gmbh", "records", "music"}:
        words.pop()
    return " ".join(words)


def own_releases(artist_id: str, albums: list[CatalogAlbum]) -> list[CatalogAlbum]:
    """Drops what is not really this artist's.

    - Releases whose main artist is someone else (features).
    - Releases of homonyms that the catalog merged into the same artist
      (e.g. a Brazilian "Lazza" inside the Italian one). Those have almost no
      fans and come out on unrelated labels: a release is kept when it is
      popular enough for this artist, or on a label of a popular release.
    """
    # The catalog may list the same artist under more than one id: the
    # name decides too ("Famoso" by Sfera Ebbasta has another artist id).
    names = {normalize(a.artist) for a in albums if a.main_artist_id == artist_id}
    own = [
        a
        for a in albums
        if a.main_artist_id in (None, artist_id) or normalize(a.artist) in names
    ]
    top = max((a.fans or 0 for a in own), default=0)
    threshold = max(top * 0.02, min(20.0, top * 0.25))
    trusted = [a for a in own if (a.fans or 0) >= threshold]
    labels = {_label_key(a.label) for a in trusted if a.label}
    labels.discard("")
    return [
        a
        for a in own
        if (a.fans or 0) >= threshold or (a.label and _label_key(a.label) in labels)
    ]

_BRACKETED = re.compile(r"\s*[\(\[][^\)\]]*[\)\]]")


def _similarity(a: str, b: str) -> float:
    a, b = normalize(a), normalize(b)
    if not a or not b:
        return 0.0
    return SequenceMatcher(None, a, b).ratio()


def _title_score(candidate: str, wanted: str) -> float:
    # Catalog titles may carry "(feat. X)" that YouTube titles do not, and
    # vice versa ("(Prod. X)"): compare with and without brackets.
    return max(
        _similarity(candidate, wanted),
        _similarity(_BRACKETED.sub("", candidate), _BRACKETED.sub("", wanted)),
    )


def _artist_matches(catalog_artist: str, artist: str, raw_title: str) -> bool:
    ca, a = normalize(catalog_artist), normalize(artist)
    if not ca:
        return False
    if a and (ca in a or a in ca):
        return True
    # Channel is not the artist (label, fan upload): "Artist - Title" in title.
    return ca in normalize(raw_title)


def best_catalog_match(
    results: list[CatalogTrack],
    *,
    title: str,
    artist: str,
    raw_title: str,
    duration_sec: int | None,
) -> CatalogTrack | None:
    best: tuple[float, CatalogTrack] | None = None
    for item in results:
        score = _title_score(item.title, title)
        if score < TITLE_THRESHOLD:
            continue
        if not _artist_matches(item.artist, artist, raw_title):
            continue
        if duration_sec and item.duration_sec:
            diff = abs(item.duration_sec - duration_sec)
            if diff > CATALOG_DURATION_TOLERANCE_SEC:
                continue
            score -= diff / 300
        # The same song is often on a single *and* on an album: prefer the
        # album (a single is usually named after its only track).
        if item.album_title and normalize(item.album_title) == normalize(item.title):
            score -= 0.03
        if best is None or score > best[0]:
            best = (score, item)
    return best[1] if best else None


def search_query(title: str) -> str:
    return _BRACKETED.sub("", title).strip() or title


def metadata_from_youtube(track: TrackInfo) -> TrackMetadata:
    artist = clean_artist(track.artist)
    return TrackMetadata(
        videoId=track.videoId,
        title=clean_title(track.title, artist),
        artist=artist or "Unknown artist",
        rawTitle=track.title,
        durationSec=track.durationSec,
        artworkUrl=track.thumbnailUrl,
    )


def metadata_from_catalog(
    track: TrackInfo, item: CatalogTrack, album: CatalogAlbum | None
) -> TrackMetadata:
    track_number = None
    if album is not None:
        track_number = next(
            (i + 1 for i, t in enumerate(album.tracks) if t.id == item.id), None
        )
    return TrackMetadata(
        videoId=track.videoId,
        title=item.title or track.title,
        artist=item.artist or track.artist,
        rawTitle=track.title,
        durationSec=track.durationSec,
        album=item.album_title,
        albumId=item.album_id,
        trackNumber=track_number,
        trackCount=len(album.tracks) if album is not None else None,
        year=album.year if album is not None else None,
        artworkUrl=item.artwork_url or (album.artwork_url if album else None) or track.thumbnailUrl,
        matched=True,
    )


def best_youtube_match(
    results: list[SearchResult], *, title: str, artist: str, duration_sec: int | None
) -> SearchResult | None:
    best: tuple[float, SearchResult] | None = None
    wanted = title.lower()
    for r in results:
        candidate = clean_title(clean_title(r.title, clean_artist(r.channel)), artist)
        score = _title_score(candidate, title)
        if score < 0.6:
            continue
        if duration_sec and r.durationSec:
            diff = abs(r.durationSec - duration_sec)
            if diff > YOUTUBE_DURATION_TOLERANCE_SEC:
                continue
            score -= diff / 100
        if normalize(artist) and normalize(artist) in normalize(f"{r.channel} {r.title}"):
            score += 0.1
        if "topic" in r.channel.lower():
            score += 0.05  # official audio-only uploads
        lowered = r.title.lower()
        for bad in ("live", "cover", "karaoke", "instrumental", "remix", "slowed", "sped up"):
            if bad in lowered and bad not in wanted:
                score -= 0.3
        if best is None or score > best[0]:
            best = (score, r)
    return best[1] if best else None


# --------------------------------------------------------------------------
# Service
# --------------------------------------------------------------------------


class SearchFn(Protocol):
    def __call__(self, query: str, limit: int) -> list[SearchResult]: ...


class MetadataService:
    """Caches results in memory: catalog APIs are rate limited."""

    def __init__(self, catalog: CatalogClient, youtube_search: SearchFn) -> None:
        self._catalog = catalog
        self._search = youtube_search
        self._metadata: dict[str, TrackMetadata] = {}
        self._catalog_albums: dict[str, CatalogAlbum | None] = {}
        self._albums: dict[str, AlbumInfo] = {}
        self._discographies: dict[str, list[AlbumSummary]] = {}

    def _catalog_album(self, album_id: str) -> CatalogAlbum | None:
        if album_id not in self._catalog_albums:
            self._catalog_albums[album_id] = self._catalog.album(album_id)
        return self._catalog_albums[album_id]

    def metadata(self, track: TrackInfo) -> TrackMetadata:
        cached = self._metadata.get(track.videoId)
        if cached is not None:
            return cached
        fallback = metadata_from_youtube(track)
        result = fallback
        try:
            item = self._find_in_catalog(fallback)
            if item is not None:
                album = self._catalog_album(item.album_id) if item.album_id else None
                result = metadata_from_catalog(track, item, album)
        except Exception as exc:  # catalog down: YouTube data is still fine
            log.warning("Catalog lookup failed for %s: %s", track.videoId, exc)
            return fallback  # do not cache: retry next time
        self._metadata[track.videoId] = result
        return result

    def _find_in_catalog(self, meta: TrackMetadata) -> CatalogTrack | None:
        bare = search_query(meta.title)
        queries = [f'artist:"{meta.artist}" track:"{bare}"', f"{meta.artist} {bare}"]
        if normalize(meta.title) != normalize(meta.rawTitle):
            queries.append(search_query(meta.rawTitle))
        for query in queries:
            item = best_catalog_match(
                self._catalog.search_tracks(query, 25),
                title=meta.title,
                artist=meta.artist,
                raw_title=meta.rawTitle,
                duration_sec=meta.durationSec,
            )
            if item is not None:
                return item
        return None

    def search_albums(self, query: str, limit: int) -> list[AlbumSummary]:
        """Albums and EPs; one-track singles are left out (they are songs)."""
        results = self._catalog.search_albums(query, min(limit * 2, 50))
        albums: list[CatalogAlbum] = []
        seen: set[tuple[str, str, int | None]] = set()
        for a in results:
            # The catalog lists the same release more than once (regions).
            key = (normalize(a.title), normalize(a.artist), a.track_count)
            if (a.track_count or 0) > 1 and key not in seen:
                seen.add(key)
                albums.append(a)
        # An album named exactly like the query ("Sfera Ebbasta" by Sfera
        # Ebbasta) goes first: otherwise it drowns among the others.
        wanted = normalize(query)
        albums.sort(key=lambda a: 0 if normalize(a.title) == wanted else 1)  # stable
        return [_album_summary(a) for a in albums[:limit]]

    def search_artists(self, query: str, limit: int) -> list[ArtistSummary]:
        return [
            ArtistSummary(
                artistId=a.id,
                name=a.name,
                pictureUrl=a.picture_url,
                albumCount=a.album_count,
                fans=a.fans,
            )
            for a in self._catalog.search_artists(query, limit)
        ]

    def artist_albums(self, artist_id: str) -> list[AlbumSummary]:
        """Discography newest first; exact duplicates (same title, same day
        or year, same type) are listed once."""
        cached = self._discographies.get(artist_id)
        if cached is not None:
            return cached
        result: list[AlbumSummary] = []
        seen: set[tuple[str, int | None, str | None]] = set()
        for a in own_releases(artist_id, self._catalog.artist_albums(artist_id)):
            key = (normalize(a.title), a.year, a.record_type)
            if key in seen:
                continue
            seen.add(key)
            result.append(_album_summary(a))
        self._discographies[artist_id] = result
        return result

    def album(self, album_id: str) -> AlbumInfo | None:
        cached = self._albums.get(album_id)
        if cached is not None:
            return cached
        catalog_album = self._catalog_album(album_id)
        if catalog_album is None or not catalog_album.tracks:
            return None

        def resolve(indexed: tuple[int, CatalogTrack]) -> AlbumTrack:
            index, item = indexed
            artist = item.artist or catalog_album.artist
            match = None
            try:
                candidates = self._search(f"{artist} {search_query(item.title)}", 6)
                match = best_youtube_match(
                    candidates, title=item.title, artist=artist, duration_sec=item.duration_sec
                )
            except Exception as exc:
                log.warning("YouTube search failed for %r: %s", item.title, exc)
            return AlbumTrack(
                trackNumber=index + 1,
                title=item.title,
                artist=artist,
                durationSec=item.duration_sec,
                videoId=match.videoId if match else None,
                youtubeTitle=match.title if match else None,
            )

        with ThreadPoolExecutor(max_workers=4) as pool:
            tracks = list(pool.map(resolve, enumerate(catalog_album.tracks)))

        album = AlbumInfo(
            albumId=album_id,
            name=catalog_album.title,
            artist=catalog_album.artist,
            year=catalog_album.year,
            artworkUrl=catalog_album.artwork_url,
            trackCount=len(tracks),
            tracks=tracks,
        )
        self._albums[album_id] = album
        return album


def _album_summary(a: CatalogAlbum) -> AlbumSummary:
    return AlbumSummary(
        albumId=a.id,
        name=a.title,
        artist=a.artist,
        year=a.year,
        artworkUrl=a.artwork_url,
        trackCount=a.track_count or 0,
        recordType=a.record_type,
    )
