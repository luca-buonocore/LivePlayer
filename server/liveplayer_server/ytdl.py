"""Thin wrapper around yt-dlp used as a Python library (no subprocess).

All methods are blocking: callers must run them in a worker thread.
"""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any, Protocol

import yt_dlp
from yt_dlp.utils import DownloadError

from .models import SearchResult, TrackInfo

VIDEO_ID_PATTERN = r"^[A-Za-z0-9_-]{11}$"
_VIDEO_ID_RE = re.compile(VIDEO_ID_PATTERN)

# Best audio that iOS can play natively (AAC in MP4/M4A); falls back to any
# best audio stream. No re-encoding.
AUDIO_FORMAT = "bestaudio[ext=m4a]/bestaudio"

_UNAVAILABLE_MARKERS = (
    "video unavailable",
    "private video",
    "this video is not available",
    "has been removed",
    "does not exist",
    "sign in to confirm your age",
)


class TrackUnavailable(Exception):
    """The video does not exist or cannot be accessed (maps to HTTP 404)."""


class UpstreamError(Exception):
    """yt-dlp / YouTube failed for some other reason (maps to HTTP 502)."""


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


def _clean_channel(name: str | None) -> str:
    name = (name or "").strip()
    # Auto-generated "Artist - Topic" channels: keep only the artist.
    return re.sub(r"\s+-\s+Topic$", "", name)


def search_entry_to_result(entry: dict[str, Any]) -> SearchResult | None:
    video_id = entry.get("id") or ""
    if not is_valid_video_id(video_id):
        return None  # channels, playlists, shorts shelves, ...
    return SearchResult(
        videoId=video_id,
        title=entry.get("title") or video_id,
        channel=_clean_channel(entry.get("channel") or entry.get("uploader")),
        durationSec=_as_int(entry.get("duration")),
        thumbnailUrl=_best_thumbnail(entry, video_id),
        channelId=entry.get("channel_id"),
    )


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
    if any(marker in message.lower() for marker in _UNAVAILABLE_MARKERS):
        return TrackUnavailable(message)
    return UpstreamError(message)


# --------------------------------------------------------------------------
# Real implementation
# --------------------------------------------------------------------------


class YtDlpSource:
    """AudioSource backed by the yt-dlp library."""

    _BASE_OPTS: dict[str, Any] = {
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "noplaylist": True,
    }

    def search(self, query: str, limit: int) -> list[SearchResult]:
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
            with yt_dlp.YoutubeDL(opts) as ydl:
                data = ydl.extract_info(video_url(video_id), download=False)
        except DownloadError as exc:
            raise _translate_error(exc) from exc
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
        try:
            with yt_dlp.YoutubeDL(opts) as ydl:
                data = ydl.extract_info(video_url(video_id), download=True)
        except DownloadError as exc:
            raise _translate_error(exc) from exc

        downloads = data.get("requested_downloads") or []
        path = Path(downloads[0]["filepath"]) if downloads else None
        if path is None or not path.is_file():
            raise UpstreamError(f"yt-dlp reported success but no file for {video_id}")
        track = info_to_track(data)
        return path, track.model_copy(update={"ext": path.suffix.lstrip(".")})
