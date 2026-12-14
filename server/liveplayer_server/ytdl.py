"""Thin wrapper around yt-dlp used as a Python library (no subprocess).

All methods are blocking: callers must run them in a worker thread.
"""

from __future__ import annotations

import logging
import re
import shutil
import tempfile
import threading
import time
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from collections.abc import Callable
from typing import Any, Protocol
from urllib.parse import quote_plus

import yt_dlp
from yt_dlp.utils import DownloadError

from .models import SearchResult, TrackInfo
from .titles import literal_query, mentions_all, soften_query
from .ytmusic import fetch_songs

VIDEO_ID_PATTERN = r"^[A-Za-z0-9_-]{11}$"
_VIDEO_ID_RE = re.compile(VIDEO_ID_PATTERN)
log = logging.getLogger(__name__)

# Best audio that iOS can play natively (AAC in MP4/M4A); falls back to any
# best audio stream. No re-encoding.
AUDIO_FORMAT = "bestaudio[ext=m4a]/bestaudio"

# The real class, also when tests replace yt_dlp.YoutubeDL: a plain copy
# of an extracted info dict, as yt-dlp writes it with --write-info-json.
_sanitize_info = yt_dlp.YoutubeDL.sanitize_info

_UNAVAILABLE_MARKERS = (
    "video unavailable",
    "private video",
    "this video is not available",
    "has been removed",
    "does not exist",
    "sign in to confirm your age",
)

# YouTube refusing the server for a while, not the video being gone: it
# says "Video unavailable. This content isn't available, try again later"
# when it rate-limits an address, so these are checked first.
_RATE_LIMIT_MARKERS = (
    "try again later",
    "rate-limited",
    "rate limit",
    "too many requests",
    "http error 429",
    "not a bot",
)


class TrackUnavailable(Exception):
    """The video does not exist or cannot be accessed (maps to HTTP 404)."""


class UpstreamError(Exception):
    """yt-dlp / YouTube failed for some other reason (maps to HTTP 502)."""


class RateLimited(UpstreamError):
    """YouTube refuses the server's requests for a while (maps to HTTP 429):
    the track is fine, the app tries again later."""


class AudioSource(Protocol):
    def search(self, query: str, limit: int) -> list[SearchResult]: ...

    def info(self, video_id: str) -> TrackInfo: ...

    def download(self, video_id: str, dest_dir: Path) -> tuple[Path, TrackInfo]: ...

    def channel_avatar(self, channel_id: str) -> str | None: ...


def is_valid_video_id(video_id: str) -> bool:
    return bool(_VIDEO_ID_RE.match(video_id))


def video_url(video_id: str) -> str:
    return f"https://www.youtube.com/watch?v={video_id}"


def default_thumbnail(video_id: str) -> str:
    return f"https://i.ytimg.com/vi/{video_id}/hqdefault.jpg"


# --------------------------------------------------------------------------
# Pure mapping helpers (unit-tested without network)
# --------------------------------------------------------------------------


def _as_int(value: Any) -> int | None:
    try:
        return int(round(float(value))) if value is not None else None
    except (TypeError, ValueError):
        return None


def _best_thumbnail(entry: dict[str, Any], video_id: str) -> str:
    thumbs = [t for t in entry.get("thumbnails") or [] if t.get("url")]
    if thumbs:
        best = max(
            thumbs,
            key=lambda t: (t.get("height") or 0) * (t.get("width") or 0)
            or t.get("preference")
            or 0,
        )
        return best["url"]
    return entry.get("thumbnail") or default_thumbnail(video_id)


_TOPIC = re.compile(r"\s+-\s+Topic$")


def _clean_channel(name: str | None) -> str:
    name = (name or "").strip()
    # Auto-generated "Artist - Topic" channels: keep only the artist.
    return _TOPIC.sub("", name)


def search_entry_to_result(entry: dict[str, Any]) -> SearchResult | None:
    video_id = entry.get("id") or ""
    if not is_valid_video_id(video_id):
        return None  # channels, playlists, shorts shelves, ...
    raw_channel = (entry.get("channel") or entry.get("uploader") or "").strip()
    return SearchResult(
        videoId=video_id,
        title=entry.get("title") or video_id,
        channel=_clean_channel(raw_channel),
        durationSec=_as_int(entry.get("duration")),
        thumbnailUrl=_best_thumbnail(entry, video_id),
        channelId=entry.get("channel_id"),
        official=_TOPIC.search(raw_channel) is not None
        or (bool(entry.get("channel_is_verified")) and looks_like_song(entry)),
        topic=_TOPIC.search(raw_channel) is not None,
    )


# Videos about a song, not the song: verified channels make these too.
_NOT_A_SONG = re.compile(
    r"\b(reaction|reactions|react|reacting|reazione|reazioni|reagisco|review|recensione|"
    r"analisi|analizzo|analysis|breakdown|commento|commentiamo|intervista|interview|"
    r"podcast|tutorial|unboxing|classifica|ranking|parodia|parody|karaoke)\b",
    re.IGNORECASE,
)
_MAX_SONG_SECONDS = 12 * 60


def looks_like_song(entry: dict[str, Any]) -> bool:
    """Not a reaction, review or interview, and not hour-long."""
    duration = _as_int(entry.get("duration"))
    if duration is not None and duration > _MAX_SONG_SECONDS:
        return False
    return _NOT_A_SONG.search(entry.get("title") or "") is None


def search_official(
    search: Callable[[str, int], list[SearchResult]], query: str, limit: int
) -> list[SearchResult]:
    """Songs from official channels only. Most results are re-uploads, so
    it looks at more of them. YouTube sometimes answers without saying who
    uploaded what: then it asks again, and if it still cannot tell, returns
    everything rather than nothing."""
    results: list[SearchResult] = []
    for _ in range(2):
        results = search(query, max(20, limit * 2))
        if any(r.channel for r in results):
            return official_only(results, limit)
    return results[:limit]


def official_only(results: list[SearchResult], limit: int) -> list[SearchResult]:
    """Only songs from verified or "Topic" channels, best first."""
    return [r for r in results if r.official][:limit]


def channel_avatar_url(info: dict[str, Any]) -> str | None:
    """The square avatar among a channel page's thumbnails (the others are
    banners)."""
    thumbs = info.get("thumbnails") or []
    uncropped = next((t for t in thumbs if t.get("id") == "avatar_uncropped"), None)
    if uncropped is None or not uncropped.get("url"):
        return None
    url: str = uncropped["url"]
    base = url.split("=")[0]
    sized = [
        t for t in thumbs
        if t.get("url", "").startswith(base) and t is not uncropped and t.get("width")
    ]
    if sized:
        return max(sized, key=lambda t: t["width"])["url"]
    return f"{base}=s900-c-k-c0x00ffffff-no-rj"


def info_to_track(info: dict[str, Any]) -> TrackInfo:
    video_id = info["id"]
    artists = info.get("artists") or (
        [info["artist"]] if info.get("artist") else []
    )
    if artists and info.get("track"):
        # Music videos with proper metadata (e.g. YouTube Music uploads).
        title = info["track"]
        artist = ", ".join(artists)
    else:
        title = info.get("title") or video_id
        artist = _clean_channel(info.get("channel") or info.get("uploader"))
    return TrackInfo(
        videoId=video_id,
        title=title,
        artist=artist or "Unknown artist",
        durationSec=_as_int(info.get("duration")),
        thumbnailUrl=info.get("thumbnail") or _best_thumbnail(info, video_id),
        ext=info.get("ext"),
    )


def _translate_error(exc: DownloadError) -> Exception:
    message = str(exc)
    if any(marker in message.lower() for marker in _RATE_LIMIT_MARKERS):
        return RateLimited(message)
    if any(marker in message.lower() for marker in _UNAVAILABLE_MARKERS):
        return TrackUnavailable(message)
    return UpstreamError(message)


# --------------------------------------------------------------------------
# Real implementation
# --------------------------------------------------------------------------


def needs_sign_in(exc: Exception) -> bool:
    """YouTube wants a signed-in account: an adult one for this video, or
    any account at all when it takes the server for a bot (too many
    requests from the same address, for a while)."""
    message = str(exc).lower()
    return any(
        marker in message
        for marker in ("confirm your age", "age-restricted", "not a bot", "sign in to confirm")
    )


class YtDlpSource:
    """AudioSource backed by the yt-dlp library.

    [cookie_file]: cookies of a YouTube account (Netscape format), used only
    to retry what YouTube refuses without an account (age-restricted videos,
    the "not a bot" check); everything else goes without an account.
    """

    # A song is looked at (/metadata) right before it is downloaded: what
    # YouTube answered then, stream addresses included (valid for hours),
    # is used again for the download, so YouTube and its JavaScript check
    # are asked once per song instead of twice.
    _INFO_TTL_SECONDS = 20 * 60
    _INFO_MAX = 200

    def __init__(
        self, cookie_file: Path | None = None, clock: Callable[[], float] = time.monotonic
    ) -> None:
        self._cookie_file = cookie_file
        self._clock = clock
        self._infos: OrderedDict[str, tuple[float, dict[str, Any]]] = OrderedDict()
        self._infos_lock = threading.Lock()

    def _remember_info(self, video_id: str, data: dict[str, Any]) -> None:
        try:
            copy = _sanitize_info(data)
        except Exception as exc:  # noqa: BLE001 - only an optimisation
            log.debug("Info of %s not kept: %s", video_id, exc)
            return
        with self._infos_lock:
            self._infos[video_id] = (self._clock(), copy)
            self._infos.move_to_end(video_id)
            while len(self._infos) > self._INFO_MAX:
                self._infos.popitem(last=False)

    def _take_info(self, video_id: str) -> dict[str, Any] | None:
        """The info kept for [video_id], once: a second download asks again."""
        with self._infos_lock:
            entry = self._infos.pop(video_id, None)
        if entry is None or self._clock() - entry[0] > self._INFO_TTL_SECONDS:
            return None
        return entry[1]

    def _cookies(self) -> Path | None:
        f = self._cookie_file
        return f if f is not None and f.is_file() and f.stat().st_size > 0 else None

    def _extract(self, opts: dict[str, Any], url: str, **kwargs: Any) -> Any:
        """extract_info, retried with the account cookies when YouTube asks to
        sign in. Each try reads its own copy of the cookies (yt-dlp writes
        them back when done; parallel downloads must not mix them up)."""
        try:
            with yt_dlp.YoutubeDL(opts) as ydl:
                return ydl.extract_info(url, **kwargs)
        except DownloadError as exc:
            cookies = self._cookies()
            if cookies is None or not needs_sign_in(exc):
                raise
            log.info("YouTube asks to sign in, retrying with the account: %s", url)
        with tempfile.TemporaryDirectory() as tmp:
            copy = Path(tmp) / "cookies.txt"
            shutil.copyfile(cookies, copy)
            with yt_dlp.YoutubeDL({**opts, "cookiefile": str(copy)}) as ydl:
                return ydl.extract_info(url, **kwargs)

    _BASE_OPTS: dict[str, Any] = {
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "noplaylist": True,
    }

    def search(self, query: str, limit: int) -> list[SearchResult]:
        query = literal_query(query)
        results = self._search(query, limit)
        softened = soften_query(query) if not results else None
        if softened is not None:
            # YouTube answered nothing, probably because of a word in the
            # query: search without it, and put first the results that do
            # contain it.
            retry, removed = softened
            results = self._search(retry, limit * 2)
            results.sort(key=lambda r: not mentions_all(r.title, removed))
            results = results[:limit]
        if not results:
            # YouTube answers nothing for some names it takes for adult
            # content ("XNX"); YouTube Music does not filter them.
            results = self.music_search(query, limit)
        return results

    # Details of a few YouTube Music results only: one request each.
    _MUSIC_DETAILS = 6

    def music_search(self, query: str, limit: int) -> list[SearchResult]:
        """Songs from YouTube Music, with the "explicit" mark. Never fails:
        an empty list instead."""
        query = literal_query(query)
        try:
            songs = fetch_songs(query)
            if songs:
                return songs[:limit]
        except Exception as exc:  # noqa: BLE001 - the other way below
            log.info("YouTube Music did not answer for %r: %s", query, exc)
        return self._music_page(query, limit)

    def _music_page(self, query: str, limit: int) -> list[SearchResult]:
        """The same songs read by yt-dlp, should the answer above change: it
        only has title and id, so the first ones are completed with their
        video details (channel, duration), without the "explicit" mark."""
        url = f"https://music.youtube.com/search?q={quote_plus(query)}#songs"
        opts = {**self._BASE_OPTS, "skip_download": True, "extract_flat": True,
                "playlistend": min(limit, self._MUSIC_DETAILS)}
        try:
            with yt_dlp.YoutubeDL(opts) as ydl:
                data = ydl.extract_info(url, download=False)
        except Exception as exc:  # noqa: BLE001 - a fallback: never fails
            log.info("YouTube Music search failed for %r: %s", query, exc)
            return []
        ids = [
            e["id"] for e in (data or {}).get("entries") or []
            if is_valid_video_id(e.get("id") or "")
        ][: self._MUSIC_DETAILS]
        with ThreadPoolExecutor(max_workers=self._MUSIC_DETAILS) as pool:
            found = list(pool.map(self._details, ids))
        return [r for r in found if r is not None][:limit]

    def _details(self, video_id: str) -> SearchResult | None:
        opts = {**self._BASE_OPTS, "skip_download": True}
        try:
            data = self._extract(opts, video_url(video_id), download=False, process=False)
        except Exception as exc:  # noqa: BLE001
            log.info("No details for %s: %s", video_id, exc)
            return None
        return search_entry_to_result(data or {})

    def _search(self, query: str, limit: int) -> list[SearchResult]:
        opts = {**self._BASE_OPTS, "skip_download": True, "extract_flat": True}
        try:
            with yt_dlp.YoutubeDL(opts) as ydl:
                data = ydl.extract_info(f"ytsearch{limit}:{query}", download=False)
        except DownloadError as exc:
            raise _translate_error(exc) from exc
        results = (search_entry_to_result(e) for e in (data or {}).get("entries") or [])
        return [r for r in results if r is not None][:limit]

    def channel_avatar(self, channel_id: str) -> str | None:
        opts = {
            **self._BASE_OPTS,
            "skip_download": True,
            "extract_flat": True,
            "playlist_items": "1",
        }
        try:
            with yt_dlp.YoutubeDL(opts) as ydl:
                data = ydl.extract_info(
                    f"https://www.youtube.com/channel/{channel_id}/videos", download=False
                )
        except DownloadError as exc:
            raise _translate_error(exc) from exc
        return channel_avatar_url(data or {})

    def info(self, video_id: str) -> TrackInfo:
        opts = {**self._BASE_OPTS, "skip_download": True, "format": AUDIO_FORMAT}
        try:
            data = self._extract(opts, video_url(video_id), download=False)
        except DownloadError as exc:
            raise _translate_error(exc) from exc
        if data.get("formats"):
            self._remember_info(video_id, data)
        return info_to_track(data)

    def download(self, video_id: str, dest_dir: Path) -> tuple[Path, TrackInfo]:
        dest_dir.mkdir(parents=True, exist_ok=True)
        opts = {
            **self._BASE_OPTS,
            "format": AUDIO_FORMAT,
            "outtmpl": {"default": str(dest_dir / "%(id)s.%(ext)s")},
            "postprocessors": [],  # keep the original stream, never re-encode
            "overwrites": True,
        }
        data = self._download_known(video_id, opts)
        if data is None:
            try:
                data = self._extract(opts, video_url(video_id), download=True)
            except DownloadError as exc:
                raise _translate_error(exc) from exc

        downloads = data.get("requested_downloads") or []
        path = Path(downloads[0]["filepath"]) if downloads else None
        if path is None or not path.is_file():
            raise UpstreamError(f"yt-dlp reported success but no file for {video_id}")
        track = info_to_track(data)
        return path, track.model_copy(update={"ext": path.suffix.lstrip(".")})

    def _download_known(self, video_id: str, opts: dict[str, Any]) -> dict[str, Any] | None:
        """Downloads with the info kept by [info], without asking YouTube
        again. None when there is none, or when it no longer works (the
        addresses expired): then the caller asks YouTube."""
        known = self._take_info(video_id)
        if known is None:
            return None
        try:
            with yt_dlp.YoutubeDL(opts) as ydl:
                data = ydl.process_ie_result(known, download=True)
        except Exception as exc:  # noqa: BLE001 - asked again below
            log.info("Kept info of %s not usable, asking YouTube again: %s", video_id, exc)
            return None
        downloads = (data or {}).get("requested_downloads") or []
        if not downloads or not Path(downloads[0].get("filepath") or "").is_file():
            return None
        log.info("Downloaded %s with the info already asked for", video_id)
        return data
