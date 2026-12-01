"""Temporary on-disk cache for downloaded audio files.

Layout: <cache_dir>/<videoId>.<ext> (audio) and <cache_dir>/<videoId>.json
(track metadata). Files not used for longer than the TTL are deleted by a
periodic cleanup.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import time
from pathlib import Path

from .models import TrackInfo

log = logging.getLogger(__name__)

_NON_AUDIO_SUFFIXES = {".json", ".part", ".ytdl", ".temp", ".tmp"}


class AudioCache:
    def __init__(self, directory: Path, ttl_seconds: int) -> None:
        self.directory = directory
        self.ttl_seconds = ttl_seconds
        self.directory.mkdir(parents=True, exist_ok=True)
        self._locks: dict[str, asyncio.Lock] = {}

    # -- locking -----------------------------------------------------------

    def lock(self, video_id: str) -> asyncio.Lock:
        """Per-video lock so concurrent requests download a video only once."""
        lock = self._locks.get(video_id)
        if lock is None:
            lock = self._locks[video_id] = asyncio.Lock()
        return lock

    def _is_busy(self, video_id: str) -> bool:
        lock = self._locks.get(video_id)
        return lock is not None and lock.locked()

    # -- lookup ------------------------------------------------------------

    def _meta_path(self, video_id: str) -> Path:
        return self.directory / f"{video_id}.json"

    def audio_path(self, video_id: str) -> Path | None:
        for path in self.directory.glob(f"{video_id}.*"):
            if path.stem == video_id and path.suffix not in _NON_AUDIO_SUFFIXES:
                if path.is_file() and path.stat().st_size > 0:
                    return path
        return None

    def read_meta(self, video_id: str) -> TrackInfo | None:
        try:
            return TrackInfo.model_validate_json(self._meta_path(video_id).read_text("utf-8"))
        except (OSError, ValueError):
            return None

    def write_meta(self, track: TrackInfo) -> None:
        path = self._meta_path(track.videoId)
        path.write_text(json.dumps(track.model_dump(), ensure_ascii=False), "utf-8")

    def touch(self, video_id: str) -> None:
        """Mark a cached video as recently used so cleanup keeps it."""
        for path in self.directory.glob(f"{video_id}.*"):
            if path.stem == video_id:
                try:
                    os.utime(path)
                except OSError:
                    pass

    # -- cleanup -----------------------------------------------------------

    def cleanup(self, now: float | None = None) -> list[Path]:
        """Delete files whose last use is older than the TTL. Returns deleted paths."""
        cutoff = (now if now is not None else time.time()) - self.ttl_seconds
        removed: list[Path] = []
        for path in self.directory.iterdir():
            if not path.is_file():
                continue
            video_id = path.name.split(".", 1)[0]
            if self._is_busy(video_id):
                continue
            try:
                if path.stat().st_mtime < cutoff:
                    path.unlink()
                    removed.append(path)
            except OSError as exc:
                # On Windows a file currently being streamed cannot be deleted;
                # it will be retried on the next pass.
                log.debug("Could not delete %s: %s", path, exc)
        # Forget idle locks so the dict does not grow forever.
        for video_id in [v for v, lock in self._locks.items() if not lock.locked()]:
            del self._locks[video_id]
        if removed:
            log.info("Cache cleanup removed %d file(s)", len(removed))
        return removed
