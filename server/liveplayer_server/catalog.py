"""Music catalog lookup (Deezer public API: free, no key) and YouTube matching.

Used to turn a YouTube video into proper metadata (real title, album, track
number, year, square cover) and to resolve a whole album to YouTube videos.
All functions are blocking: run them in a worker thread.
"""

from __future__ import annotations

import json
import logging
import os
import re
import threading
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from datetime import date
from difflib import SequenceMatcher
from pathlib import Path
from collections.abc import Callable
from typing import Any, Protocol, TypeVar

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
# A new release on a label unknown for the artist is trusted from here on.
RELEASE_MIN_FANS = 20


@dataclass(frozen=True)
class CatalogTrack:
    id: str
    title: str
    artist: str
    duration_sec: int | None
    contributors: tuple[str, ...] = ()
    album_id: str | None = None
    album_title: str | None = None
    artwork_url: str | None = None
    credits_resolved: bool = False
    explicit: bool = False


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

    def track_details(self, track_id: str) -> CatalogTrack | None: ...

    def album(self, album_id: str) -> CatalogAlbum | None: ...

    def search_albums(self, query: str, limit: int) -> list[CatalogAlbum]:
        """Albums without their tracks (track_count set)."""
        ...

    def search_artists(self, query: str, limit: int) -> list[CatalogArtist]: ...

    def artist_albums(self, artist_id: str) -> list[CatalogAlbum]:
        """Discography, newest first, without tracks (year set)."""
        ...

    def releases_since(self, artist_id: str, since: date) -> list[CatalogAlbum]:
        """What the artist released from [since] to today, without tracks."""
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
    def _track(
        item: dict[str, Any],
        album: dict[str, Any] | None = None,
        *,
        credits_resolved: bool = False,
    ) -> CatalogTrack:
        album = album or item.get("album") or {}
        contributors = tuple(
            dict.fromkeys(
                contributor.get("name", "").strip()
                for contributor in item.get("contributors") or []
                if isinstance(contributor, dict) and isinstance(contributor.get("name"), str) and contributor.get("name")
            )
        )
        return CatalogTrack(
            id=str(item["id"]),
            title=item.get("title") or "",
            artist=(item.get("artist") or {}).get("name") or "",
            duration_sec=item.get("duration") or None,
            contributors=contributors,
            album_id=str(album["id"]) if album.get("id") else None,
            album_title=album.get("title"),
            artwork_url=album.get("cover_xl") or album.get("cover_big"),
            credits_resolved=credits_resolved,
            explicit=item.get("explicit_lyrics") is True,
        )

    def search_tracks(self, query: str, limit: int) -> list[CatalogTrack]:
        data = self._get("search", {"q": query, "limit": limit})
        return [self._track(i) for i in data.get("data") or [] if i.get("type") == "track"]

    def track_details(self, track_id: str) -> CatalogTrack | None:
        data = self._get(f"track/{track_id}")
        return self._track(data, credits_resolved=True) if data.get("id") else None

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

    def releases_since(self, artist_id: str, since: date) -> list[CatalogAlbum]:
        data = self._get(f"artist/{artist_id}/albums", {"limit": 200})
        items = [a for a in data.get("data") or [] if a.get("id")]
        # Same format (YYYY-MM-DD): the text sorts as the date. Announced
        # albums are listed before they are out.
        first, last = since.isoformat(), date.today().isoformat()
        recent = [
            a
            for a in items
            if first <= (a.get("release_date") or "") <= last and a.get("record_type") != "compile"
        ]
        if not recent:
            return []
        # The labels of the artist's best known releases: what comes out on
        # another one, and nobody follows, is by a homonym.
        followed = [a for a in items if (a.get("fans") or 0) >= RELEASE_MIN_FANS]
        known = sorted(followed, key=lambda a: -a["fans"])[:8]
        labels = {
            _label_key(d["label"])
            for d in (self._get(f"album/{a['id']}") for a in known)
            if d.get("label") and str((d.get("artist") or {}).get("id")) == artist_id
        }
        labels.discard("")
        releases = []
        for a in recent:
            d = self._get(f"album/{a['id']}")
            main = {str((d.get("artist") or {}).get("id"))} | {
                str(c.get("id")) for c in d.get("contributors") or [] if c.get("role") == "Main"
            }
            fans = d.get("fans") or a.get("fans") or 0
            if artist_id not in main or (
                _label_key(d.get("label") or "") not in labels and fans < RELEASE_MIN_FANS
            ):
                continue
            releases.append(
                CatalogAlbum(
                    id=str(a["id"]),
                    title=a.get("title") or "",
                    artist=album_artists(d),
                    year=int(a["release_date"][:4]),
                    artwork_url=a.get("cover_xl") or a.get("cover_big"),
                    record_type=a.get("record_type"),
                    track_count=a.get("nb_tracks") or d.get("nb_tracks"),
                )
            )
        return releases

    def album(self, album_id: str) -> CatalogAlbum | None:
        data = self._get(f"album/{album_id}")
        if not data.get("id"):
            return None
        tracks = [self._track(t, data) for t in (data.get("tracks") or {}).get("data") or []]
        date = data.get("release_date") or ""
        return CatalogAlbum(
            id=str(data["id"]),
            title=data.get("title") or "",
            artist=album_artists(data),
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


def album_artists(data: dict[str, Any]) -> str:
    """The artists of an album: its main contributors ("Drake, 21 Savage"
    for a joint album), never the guests of a track. The album's own artist
    first; just that one when the catalog lists no contributors."""
    main = ((data.get("artist") or {}).get("name") or "").strip()
    names = [main] if main else []
    for c in data.get("contributors") or []:
        if not isinstance(c, dict) or c.get("role") != "Main":
            continue
        name = (c.get("name") or "").strip()
        if name and all(normalize(name) != normalize(n) for n in names):
            names.append(name)
    return ", ".join(names)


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
_FEAT = re.compile(r"\s+(feat|ft|featuring)\b.*$", re.IGNORECASE)


def _similarity(a: str, b: str) -> float:
    a, b = normalize(a), normalize(b)
    if not a or not b:
        return 0.0
    return SequenceMatcher(None, a, b).ratio()


def _title_score(candidate: str, wanted: str) -> float:
    # Catalog titles may carry "(feat. X)" that YouTube titles do not, and
    # vice versa ("(Prod. X)"): compare with and without brackets.
    # Guests may also follow without brackets, in another order ("KILLY
    # DEMON feat. Russ Million, Gazo"): compare without them too.
    bare_candidate, bare_wanted = _BRACKETED.sub("", candidate), _BRACKETED.sub("", wanted)
    return max(
        _similarity(candidate, wanted),
        _similarity(bare_candidate, bare_wanted),
        _similarity(_FEAT.sub("", bare_candidate), _FEAT.sub("", bare_wanted)),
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
    """The title to look for on YouTube: without "(feat. ...)" and the like,
    but keeping the version ("Serpenti A Sonagli (RMX)" -> "Serpenti A
    Sonagli rmx"), or YouTube would only show the original."""
    base = _BRACKETED.sub("", title).strip() or title
    lowered, kept = title.lower(), base.lower()
    extra = [
        next(v for v in versions if v in lowered)
        for versions in _VERSIONS
        if any(v in lowered for v in versions) and not any(v in kept for v in versions)
    ]
    return " ".join([base, *extra])


def search_queries(title: str) -> list[str]:
    """What to look for, in order: the title without its brackets, then with
    them (guests aside). They can be what tells the song: "-3 (PERDERE IL
    VOLO)" without them is just "-3"."""
    bare = search_query(title)
    full = " ".join(
        _BRACKETED.sub(lambda m: "" if _FEAT.search(m.group(0)) else m.group(0), title).split()
    )
    return [bare, full] if full and normalize(full) != normalize(bare) else [bare]


def metadata_from_youtube(track: TrackInfo) -> TrackMetadata:
    artist = clean_artist(track.artist)
    return TrackMetadata(
        videoId=track.videoId,
        title=clean_title(track.title, artist),
        artist=artist or "Unknown artist",
        rawTitle=track.title,
        durationSec=track.durationSec,
        artworkUrl=track.thumbnailUrl,
        creditsResolved=True,
    )


def _artist_credit(item: CatalogTrack, fallback: str = "") -> str:
    names = [item.artist or fallback, *item.contributors]
    result: list[str] = []
    seen: set[str] = set()
    for name in names:
        cleaned = clean_artist(name).strip()
        key = normalize(cleaned)
        if cleaned and key not in seen:
            seen.add(key)
            result.append(cleaned)
    return ", ".join(result)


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
        artist=_artist_credit(item, track.artist),
        mainArtist=item.artist,
        rawTitle=track.title,
        durationSec=track.durationSec,
        album=item.album_title,
        albumArtist=album.artist if album is not None else item.artist,
        albumId=item.album_id,
        trackNumber=track_number,
        trackCount=len(album.tracks) if album is not None else None,
        year=album.year if album is not None else None,
        artworkUrl=item.artwork_url or (album.artwork_url if album else None) or track.thumbnailUrl,
        matched=True,
        creditsResolved=True,
    )


def _compact(text: str) -> str:
    return normalize(text).replace(" ", "")


# Words naming a version of a song; the ones on a line mean the same.
_VERSIONS = (
    ("remix", "rmx"),
    ("live",),
    ("acoustic", "acustica", "unplugged"),
    ("instrumental", "strumentale"),
    ("slowed",),
    ("sped up", "speed up"),
)


_FEAT = re.compile(r"\b(feat\.?|ft\.?|featuring)\s", re.IGNORECASE)


# "Upper (Clean Version)", "Up North [CLEAN]": the words are cut out.
_CLEAN = re.compile(
    r"[(\[]\s*(?:clean|censored|censurat[ao])\b|\bclean version\b|\bradio edit\b", re.IGNORECASE
)


def best_youtube_match(
    results: list[SearchResult],
    *,
    title: str,
    artist: str,
    duration_sec: int | None,
    guests: tuple[str, ...] | None = None,
) -> SearchResult | None:
    """The YouTube upload of a catalog track. [guests]: its featured
    artists when known (() = none): the same song with or without a guest
    is another recording ("Bancomat" vs "Bancomat feat. Tinie Tempah" on
    two editions of an album), told apart by the names in the title and,
    for uploads that do not name them, by the exact length."""
    best: tuple[float, SearchResult] | None = None
    wanted = title.lower()
    for r in results:
        candidate = clean_title(clean_title(r.title, clean_artist(r.channel)), artist)
        if guests is not None and not _FEAT.search(title):
            # "Bancomat feat. Tinie Tempah": the guests are checked below.
            candidate = _FEAT.split(candidate)[0].strip(" -") or candidate
        score = _title_score(candidate, title)
        if score < 0.6:
            continue
        # A title only roughly alike must at least be by the artist or have
        # all the words of the title ("Fuck the Ex" by someone else is not
        # "fuck 3x" by tha Supreme).
        by_artist = _compact(artist) in _compact(f"{clean_artist(r.channel)} {r.title}")
        has_words = set(normalize(search_query(title)).split()) <= set(normalize(r.title).split())
        if score < 0.85 and not by_artist and not has_words:
            continue
        # On a "Topic" upload the artist is certain: "Tokyo" by Owl City is
        # not "Tokyo" by Jul, however alike the title and the length.
        if r.topic and not by_artist and not any(
            _compact(g) and _compact(g) in _compact(r.channel) for g in guests or ()
        ):
            continue
        if duration_sec and r.durationSec:
            diff = abs(r.durationSec - duration_sec)
            if diff > YOUTUBE_DURATION_TOLERANCE_SEC:
                continue
            score -= diff / 100
        if normalize(artist) and normalize(artist) in normalize(f"{r.channel} {r.title}"):
            score += 0.1
        if r.topic or "topic" in r.channel.lower():
            # YouTube's own "Artist - Topic" uploads: the album audio, no
            # intro or video, and not age-restricted like many music videos.
            score += 0.2
        own_channel = _compact(clean_artist(r.channel)) == _compact(artist)
        if own_channel:
            score += 0.1  # the artist's own channel ("tha Supreme", "thaSupreme")
        lowered = r.title.lower()
        for bad in ("live", "cover", "karaoke", "instrumental", "remix", "rmx", "slowed", "sped up", "speed up"):
            if bad in lowered and bad not in wanted:
                score -= 0.3
        if _CLEAN.search(r.title) and not _CLEAN.search(title):
            score -= 0.5  # words cut out: only if YouTube has nothing else
        # And the other way round: a remix or live track is not its
        # original ("Serpenti A Sonagli (RMX)" is not "Serpenti A Sonagli"):
        # the original is taken only if YouTube has no such version at all.
        for versions in _VERSIONS:
            if any(v in wanted for v in versions) and not any(v in lowered for v in versions):
                score -= 1.0
        if not own_channel and any(w in lowered for w in ("lyric", "testo")):
            score -= 0.15  # fan lyric videos: often cut or re-encoded
        if guests is not None:
            where = _compact(f"{r.channel} {r.title}")
            named = [g for g in guests if _compact(g) and _compact(g) in where]
            close = bool(duration_sec and r.durationSec and abs(r.durationSec - duration_sec) <= 2)
            if guests:
                if len(named) == len(guests):
                    score += 0.4
                elif not close:
                    score -= 0.5  # likely the version without the guest
            elif _FEAT.search(r.title) and not _FEAT.search(title) and not close:
                score -= 0.5  # a version with a guest, the solo one is wanted
        if best is None or score > best[0]:
            best = (score, r)
    return best[1] if best else None


# How far from the wanted length the album audio can be.
ALBUM_AUDIO_TOLERANCE_SEC = 4


def explicit_album_audio(
    songs: list[SearchResult],
    *,
    title: str,
    artist: str,
    duration_sec: int | None,
    guests: tuple[str, ...] | None = None,
) -> SearchResult | None:
    """The album audio with all its words, among YouTube Music's [songs].

    The same song is also there "clean" (words muted or cut), and its video
    can be too, with nothing in the title to say so. Only a sure match: the
    same title, artist and length."""

    def closeness(song: SearchResult) -> float:
        # Brackets included: they tell "-3 (PERDERE IL VOLO)" from its
        # "(Opera)" version, as long to the second or two.
        return _similarity(_without_guests(song.title), _without_guests(title))

    def same_words(song: SearchResult) -> bool:
        # "Volare" is not "Volgare", both by Tedua and almost as long.
        theirs, ours = (set(normalize(_without_guests(t)).split()) for t in (song.title, title))
        return theirs <= ours or ours <= theirs or closeness(song) >= 0.95

    sure = [
        s
        for s in songs
        if s.explicit
        and _title_score(s.title, title) >= TITLE_THRESHOLD
        and same_words(s)
        and _compact(artist) in _compact(s.channel)
        and duration_sec
        and s.durationSec
        and abs(s.durationSec - duration_sec) <= ALBUM_AUDIO_TOLERANCE_SEC
    ]
    closest = max(map(closeness, sure), default=0.0)
    return best_youtube_match(
        [s for s in sure if closeness(s) >= closest - 0.05],
        title=title,
        artist=artist,
        duration_sec=duration_sec,
        guests=guests,
    )


def with_explicit_audio(
    results: list[SearchResult], songs: list[SearchResult]
) -> list[SearchResult]:
    """Search [results] with the album audio, words and all, in place of the
    video of the same song (see [explicit_album_audio])."""
    out: dict[str, SearchResult] = {}
    for r in results:
        song = None
        for artist in dict.fromkeys(s.channel.split(", ")[0] for s in songs if s.explicit):
            if song is None and _compact(artist) in _compact(f"{r.channel} {r.title}"):
                song = explicit_album_audio(
                    songs,
                    title=clean_title(clean_title(r.title, clean_artist(r.channel)), artist),
                    artist=artist,
                    duration_sec=r.durationSec,
                )
        chosen = song or r
        out.setdefault(chosen.videoId, chosen)
    return list(out.values())


def _without_guests(title: str) -> str:
    bare = _BRACKETED.sub(lambda m: "" if _FEAT.search(m.group(0)) else m.group(0), title)
    return _FEAT.split(bare)[0].strip() or title


def _match_quality(track: AlbumTrack) -> float:
    """How well the YouTube upload found for [track] is really that track."""
    if track.youtubeTitle is None:
        return 0.0
    candidate = clean_title(track.youtubeTitle, clean_artist(track.artist))
    return _title_score(candidate, track.title)


def one_video_per_track(tracks: list[AlbumTrack]) -> list[AlbumTrack]:
    """One YouTube upload per album track.

    Searching for each track on its own can give the same video to two of
    them: an album with "Piove" and "Piove 2", the same title twice
    (a reprise), or a track YouTube simply does not have, whose search
    lands on a neighbour. The video stays on the track it really is (the
    closest title, the earlier track on a tie) and the others are left
    without a match, so the app offers the album's real count, downloads
    every track it promises and never plays one track's audio under
    another's name.
    """
    owner: dict[str, int] = {}
    for i, track in enumerate(tracks):
        if track.videoId is None:
            continue
        current = owner.get(track.videoId)
        if current is None or _match_quality(track) > _match_quality(tracks[current]):
            owner[track.videoId] = i
    return [
        track
        if track.videoId is None or owner.get(track.videoId) == i
        else track.model_copy(update={"videoId": None, "youtubeTitle": None})
        for i, track in enumerate(tracks)
    ]


# --------------------------------------------------------------------------
# Service
# --------------------------------------------------------------------------


class SearchFn(Protocol):
    def __call__(self, query: str, limit: int) -> list[SearchResult]: ...


class MetadataService:
    """Caches results in memory: catalog APIs are rate limited."""

    # Albums whose tracks were looked for on YouTube, kept on disk: opening
    # one again, also after the PC restarted, is immediate. One with a track
    # not found is looked at again sooner (the video may be up by then).
    ALBUM_DAYS = 7
    ALBUM_DAYS_INCOMPLETE = 1
    # Raised when tracks are matched differently: albums kept from before
    # are looked for again (2: explicit audio, titles like "-3").
    ALBUM_MATCHING = 2
    # Tracks of an album looked for on YouTube at the same time.
    ALBUM_SEARCHES = 8

    def __init__(
        self,
        catalog: CatalogClient,
        youtube_search: SearchFn,
        music_search: SearchFn | None = None,
        album_store: Path | None = None,
        clock: Callable[[], float] = time.time,
    ) -> None:
        self._catalog = catalog
        self._album_store = album_store
        self._clock = clock
        self._album_locks: dict[str, threading.Lock] = {}
        self._album_locks_lock = threading.Lock()
        self._search = youtube_search
        # Second chance for album tracks with no match on YouTube: YouTube
        # Music has the album audio even when the only video has a long
        # intro ("SCUSA" by Rondodasosa: 214 s video, 187 s song).
        self._music_search = music_search
        self._metadata: dict[str, TrackMetadata] = {}
        self._catalog_albums: dict[str, CatalogAlbum | None] = {}
        self._albums: dict[str, tuple[float, AlbumInfo]] = {}  # with when
        self._discographies: dict[str, list[AlbumSummary]] = {}

    def _catalog_album(self, album_id: str) -> CatalogAlbum | None:
        if album_id not in self._catalog_albums:
            self._catalog_albums[album_id] = self._catalog.album(album_id)
        return self._catalog_albums[album_id]

    def album_artist(self, album_id: str) -> str | None:
        """The artists of an album (catalog only, no YouTube): one name, or
        the main ones of a joint album ("Drake, 21 Savage")."""
        album = self._catalog_album(album_id)
        return album.artist or None if album is not None else None

    def metadata(self, track: TrackInfo) -> TrackMetadata:
        cached = self._metadata.get(track.videoId)
        if cached is not None:
            return cached
        fallback = metadata_from_youtube(track)
        result = fallback
        try:
            item = self._find_in_catalog(fallback)
            if item is not None:
                try:
                    item = self._with_contributors(item)
                except Exception as exc:
                    log.warning("Deezer credits lookup failed for %r: %s", item.title, exc)
                album = self._catalog_album(item.album_id) if item.album_id else None
                result = metadata_from_catalog(track, item, album)
        except Exception as exc:  # catalog down: YouTube data is still fine
            log.warning("Catalog lookup failed for %s: %s", track.videoId, exc)
            return fallback  # do not cache: retry next time
        self._metadata[track.videoId] = result
        return result

    def _with_contributors(self, item: CatalogTrack) -> CatalogTrack:
        if item.credits_resolved:
            return item
        details = self._catalog.track_details(item.id)
        if details is None or not details.credits_resolved:
            return item
        return details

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
        """Albums and EPs; one-track singles are left out (they are songs).
        Each album once, even when the catalog has several editions of it."""
        results = self._catalog.search_albums(query, min(limit * 3, 50))
        albums = relevant(
            merge_editions([a for a in results if (a.track_count or 0) > 1]),
            query,
            lambda a: f"{a.title} {a.artist}",
        )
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
            for a in one_per_name(
                relevant(self._catalog.search_artists(query, limit), query, lambda a: a.name)
            )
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

    def releases_since(self, artist_id: str, since: date) -> list[AlbumSummary]:
        """New releases, each once (the clean and the explicit copy have the
        same title)."""
        result: dict[tuple[str, str | None], AlbumSummary] = {}
        for a in self._catalog.releases_since(artist_id, since):
            result.setdefault((normalize(a.title), a.record_type), _album_summary(a))
        listed = self._discographies.get(artist_id)
        if listed is not None and {a.albumId for a in result.values()} - {
            a.albumId for a in listed
        }:
            # The artist's page was kept from before: to be read again.
            del self._discographies[artist_id]
        return list(result.values())

    def _album_lock(self, album_id: str) -> threading.Lock:
        with self._album_locks_lock:
            return self._album_locks.setdefault(album_id, threading.Lock())

    def _stored_album(self, album_id: str) -> AlbumInfo | None:
        """The album resolved before, in memory or on disk, if still fresh."""
        cached = self._albums.get(album_id)
        if cached is None and self._album_store is not None:
            try:
                saved = json.loads((self._album_store / f"{album_id}.json").read_text("utf-8"))
                if saved.get("matching") != self.ALBUM_MATCHING:
                    return None
                cached = float(saved["savedAt"]), AlbumInfo.model_validate(saved["album"])
            except (OSError, ValueError, KeyError, TypeError):
                return None
        if cached is None:
            return None
        saved_at, album = cached
        complete = all(t.videoId for t in album.tracks)
        days = self.ALBUM_DAYS if complete else self.ALBUM_DAYS_INCOMPLETE
        # In memory too: the server stays on for weeks.
        if self._clock() - saved_at > days * 86400:
            self._albums.pop(album_id, None)
            return None
        self._albums[album_id] = cached
        return album

    def _store_album(self, album: AlbumInfo) -> None:
        now = self._clock()
        self._albums[album.albumId] = (now, album)
        if self._album_store is None:
            return
        try:
            self._album_store.mkdir(parents=True, exist_ok=True)
            path = self._album_store / f"{album.albumId}.json"
            tmp = path.with_suffix(".tmp")
            tmp.write_text(
                json.dumps(
                    {
                        "savedAt": now,
                        "matching": self.ALBUM_MATCHING,
                        "album": album.model_dump(),
                    }
                ),
                "utf-8",
            )
            os.replace(tmp, path)
        except OSError as exc:
            log.warning("Album %s not saved: %s", album.albumId, exc)

    def album(self, album_id: str) -> AlbumInfo | None:
        cached = self._stored_album(album_id)
        if cached is not None:
            return cached
        # Asked twice at once (two devices, the album page and a check):
        # looked for on YouTube once.
        with self._album_lock(album_id):
            cached = self._stored_album(album_id)
            if cached is not None:
                return cached
            return self._resolve_album(album_id)

    def _resolve_album(self, album_id: str) -> AlbumInfo | None:
        catalog_album = self._catalog_album(album_id)
        if catalog_album is None or not catalog_album.tracks:
            return None

        failed: list[str] = []  # tracks whose search did not get an answer

        def resolve(indexed: tuple[int, CatalogTrack]) -> AlbumTrack:
            index, item = indexed
            try:
                item = self._with_contributors(item)
            except Exception as exc:
                log.warning("Deezer credits lookup failed for %r: %s", item.title, exc)
            artist = item.artist or catalog_album.artist
            credited_artists = _artist_credit(item, artist)
            # Known featuring: the search names them too and the match must
            # be that version (two editions can differ just by a guest).
            guests = (
                tuple(n.strip() for n in credited_artists.split(",")[1:] if n.strip())
                if item.credits_resolved
                else None
            )
            match = None
            try:
                match = self._find_video(item, artist, guests)
            except Exception as exc:
                failed.append(item.title)
                log.warning("YouTube search failed for %r: %s", item.title, exc)
            return AlbumTrack(
                trackNumber=index + 1,
                title=item.title,
                artist=credited_artists,
                durationSec=item.duration_sec,
                videoId=match.videoId if match else None,
                youtubeTitle=match.title if match else None,
                creditsResolved=item.credits_resolved,
            )

        with ThreadPoolExecutor(max_workers=self.ALBUM_SEARCHES) as pool:
            tracks = one_video_per_track(list(pool.map(resolve, enumerate(catalog_album.tracks))))

        album = AlbumInfo(
            albumId=album_id,
            name=catalog_album.title,
            artist=catalog_album.artist,
            year=catalog_album.year,
            artworkUrl=catalog_album.artwork_url,
            trackCount=len(tracks),
            tracks=tracks,
        )
        # YouTube not answering does not mean the track is not there: not
        # kept, so opening the album again looks for it again.
        if not failed:
            self._store_album(album)
        return album

    def _find_video(
        self, item: CatalogTrack, artist: str, guests: tuple[str, ...] | None
    ) -> SearchResult | None:
        wanted = {
            "title": item.title,
            "artist": artist,
            "duration_sec": item.duration_sec,
            "guests": guests,
        }
        queries = [" ".join([artist, q, *(guests or ())]) for q in search_queries(item.title)]
        if item.explicit and self._music_search is not None:
            for query in queries:
                match = explicit_album_audio(self._music_search(query, 20), **wanted)
                if match is not None:
                    return match
        error: Exception | None = None
        for query in queries:
            try:
                match = best_youtube_match(self._search(query, 8), **wanted)
            except Exception as exc:  # YouTube Music may still answer
                error, match = exc, None
            if match is None and self._music_search is not None:
                match = best_youtube_match(
                    # The artist is certain there: someone else's song with
                    # the same title is another song.
                    [
                        s
                        for s in self._music_search(query, 8)
                        if _compact(artist) in _compact(f"{s.channel} {s.title}")
                    ],
                    **wanted,
                )
            if match is not None:
                return match
        if error is not None:
            raise error
        return None

    def album_tracklist(self, album_id: str) -> AlbumInfo | None:
        """The tracklist as the catalog has it, without looking for the
        videos on YouTube (no video ids, unless the full album was already
        resolved): cheap enough to check a whole library against it."""
        resolved = self._stored_album(album_id)
        if resolved is not None:
            return resolved
        catalog_album = self._catalog_album(album_id)
        if catalog_album is None or not catalog_album.tracks:
            return None
        tracks = [
            AlbumTrack(
                trackNumber=index + 1,
                title=item.title,
                artist=_artist_credit(item, item.artist or catalog_album.artist),
                durationSec=item.duration_sec,
                videoId=None,
                creditsResolved=item.credits_resolved,
            )
            for index, item in enumerate(catalog_album.tracks)
        ]
        return AlbumInfo(
            albumId=album_id,
            name=catalog_album.title,
            artist=catalog_album.artist,
            year=catalog_album.year,
            artworkUrl=catalog_album.artwork_url,
            trackCount=len(tracks),
            tracks=tracks,
        )



# Bracketed parts that only name an edition of the same album.
def merge_editions(albums: list[CatalogAlbum]) -> list[CatalogAlbum]:
    """One entry per album name: copies with exactly the same name and
    artist (regional or clean/explicit copies) are listed once, the one with
    most tracks, at the place of the first one found. Names that differ in
    anything ("Rockstar (Popstar Edition)", "SIRIO (Concertos)") are other
    albums, with their own cover and songs."""
    best: dict[tuple[str, str], CatalogAlbum] = {}
    order: list[tuple[str, str]] = []
    for a in albums:
        key = (normalize(a.title), normalize(a.artist))
        current = best.get(key)
        if current is None:
            order.append(key)
            best[key] = a
        elif (a.track_count or 0) > (current.track_count or 0):
            best[key] = a
    return [best[k] for k in order]


T = TypeVar("T")


def relevant(items: list[T], query: str, text: Callable[[T], str]) -> list[T]:
    """Drops results that share no word with the query (the catalog fills
    its answers with loosely related ones). If none would be left, keeps
    them all: better something than nothing (typos)."""
    words = {w for w in normalize(query).split() if len(w) >= 2}
    if not words:
        return items
    kept = [i for i in items if words & set(normalize(text(i)).split())]
    return kept or items


def one_per_name(artists: list[CatalogArtist]) -> list[CatalogArtist]:
    """The catalog can have two profiles with the same name (an old one, a
    duplicate): list it once, the one with more fans, at the first place."""
    best: dict[str, CatalogArtist] = {}
    order: list[str] = []
    for a in artists:
        key = normalize(a.name)
        if key not in best:
            order.append(key)
            best[key] = a
        elif (a.fans or 0) > (best[key].fans or 0):
            best[key] = a
    return [best[k] for k in order]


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
