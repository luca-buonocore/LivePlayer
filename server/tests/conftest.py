from __future__ import annotations

import threading
import time
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from liveplayer_server.catalog import CatalogAlbum, CatalogArtist, CatalogTrack
from liveplayer_server.config import Settings
from liveplayer_server.main import create_app
from liveplayer_server.models import SearchResult, TrackInfo
from liveplayer_server.ytdl import RateLimited, TrackUnavailable, UpstreamError

API_KEY = "test-key"
AUDIO_BYTES = b"\x00\x00\x00\x20ftypM4A " + b"x" * 4096


class FakeSource:
    """In-memory AudioSource: no network, counts calls."""

    def __init__(self) -> None:
        self.download_calls = 0
        self._lock = threading.Lock()
        self.download_delay = 0.0
        self.avatar: str | None = None

    def search(self, query: str, limit: int) -> list[SearchResult]:
        if query == "boom":
            raise UpstreamError("simulated failure")
        return [
            SearchResult(
                videoId=f"vid{i:08d}",
                title=f"{query} #{i}",
                channel="Channel",
                durationSec=180 + i,
                thumbnailUrl=f"https://i.ytimg.com/vi/vid{i:08d}/hqdefault.jpg",
                channelId="UCchannel",
                official=i % 3 == 0,  # one in three from the artist
            )
            for i in range(limit)
        ]

    def channel_avatar(self, channel_id: str) -> str | None:
        return self.avatar

    def _track(self, video_id: str) -> TrackInfo:
        return TrackInfo(
            videoId=video_id,
            title="Perché sì — 🎵",
            artist="Artista Ünïcode",
            durationSec=215,
            thumbnailUrl=f"https://i.ytimg.com/vi/{video_id}/hqdefault.jpg",
            ext="m4a",
        )

    def info(self, video_id: str) -> TrackInfo:
        if video_id == "missingvid0":
            raise TrackUnavailable("Video unavailable")
        return self._track(video_id)

    def download(self, video_id: str, dest_dir: Path) -> tuple[Path, TrackInfo]:
        with self._lock:
            self.download_calls += 1
        if video_id == "missingvid0":
            raise TrackUnavailable("Video unavailable")
        if video_id == "throttled00":
            raise RateLimited("Video unavailable. This content isn't available, try again later.")
        time.sleep(self.download_delay)
        path = dest_dir / f"{video_id}.m4a"
        path.write_bytes(AUDIO_BYTES)
        return path, self._track(video_id)


@pytest.fixture
def source() -> FakeSource:
    return FakeSource()


class FakeCatalog:
    """In-memory CatalogClient."""

    def __init__(self) -> None:
        self.tracks: list[CatalogTrack] = []
        self.albums: dict[str, CatalogAlbum] = {}
        self.artists: list[CatalogArtist] = []
        self.discographies: dict[str, list[CatalogAlbum]] = {}
        self.search_calls = 0
        self.album_calls = 0
        self.fail = False

    def search_tracks(self, query: str, limit: int) -> list[CatalogTrack]:
        self.search_calls += 1
        if self.fail:
            raise OSError("catalog offline")
        return self.tracks[:limit]

    def track_details(self, track_id: str) -> CatalogTrack | None:
        return next((track for track in self.tracks if track.id == track_id), None)

    def search_albums(self, query: str, limit: int) -> list[CatalogAlbum]:
        if self.fail:
            raise OSError("catalog offline")
        return [a for a in self.albums.values() if query.lower() in a.title.lower()][:limit]

    def search_artists(self, query: str, limit: int) -> list[CatalogArtist]:
        return [a for a in self.artists if query.lower() in a.name.lower()][:limit]

    def artist_albums(self, artist_id: str) -> list[CatalogAlbum]:
        return self.discographies.get(artist_id, [])

    def album(self, album_id: str) -> CatalogAlbum | None:
        self.album_calls += 1
        return self.albums.get(album_id)


@pytest.fixture
def catalog() -> FakeCatalog:
    return FakeCatalog()


@pytest.fixture
def app(tmp_path: Path, source: FakeSource, catalog: FakeCatalog):
    settings = Settings(api_key=API_KEY, cache_dir=tmp_path / "cache", cache_ttl_seconds=3600)
    return create_app(settings, source, catalog)


@pytest.fixture
def client(app) -> TestClient:
    return TestClient(app, headers={"X-Api-Key": API_KEY})
