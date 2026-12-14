"""Offline tests: yt-dlp is replaced by FakeSource, no network needed."""

from __future__ import annotations

import asyncio
import os
import time
from urllib.parse import unquote

import httpx
from fastapi.testclient import TestClient

from liveplayer_server.ytdl import info_to_track, search_entry_to_result

from .conftest import API_KEY, AUDIO_BYTES

VID = "dQw4w9WgXcQ"


# -- auth -------------------------------------------------------------------


def test_health_is_public(app):
    r = TestClient(app).get("/health")
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "ok"
    assert "ytDlpVersion" in body


def test_protected_endpoints_require_key(app):
    anon = TestClient(app)
    for url in ["/search?q=x", f"/info/{VID}", f"/download/{VID}"]:
        assert anon.get(url).status_code == 401, url
        assert anon.get(url, headers={"X-Api-Key": "wrong"}).status_code == 401, url


# -- search -----------------------------------------------------------------


def test_search_returns_results(client):
    r = client.get("/search", params={"q": "daft punk"})
    assert r.status_code == 200
    results = r.json()
    assert len(results) == 10
    assert set(results[0]) == {"videoId", "title", "channel", "durationSec", "thumbnailUrl", "channelId", "official", "topic", "explicit"}


def test_search_limit_and_validation(client):
    assert len(client.get("/search", params={"q": "a", "limit": 3}).json()) == 3
    assert client.get("/search", params={"q": ""}).status_code == 422
    assert client.get("/search", params={"q": "a", "limit": 0}).status_code == 422
    assert client.get("/search", params={"q": "a", "limit": 99}).status_code == 422


def test_search_upstream_error_is_502(client):
    assert client.get("/search", params={"q": "boom"}).status_code == 502


# -- info / download ----------------------------------------------------------


def test_invalid_video_id_is_422(client):
    assert client.get("/info/not-valid").status_code == 422
    assert client.get("/download/../../etc").status_code in (404, 422)


def test_info(client):
    r = client.get(f"/info/{VID}")
    assert r.status_code == 200
    assert r.json()["artist"] == "Artista Ünïcode"


def test_missing_video_is_404(client):
    assert client.get("/info/missingvid0").status_code == 404
    assert client.get("/download/missingvid0").status_code == 404


def test_youtube_rate_limit_is_not_an_unavailable_video(client):
    # The app tries a rate-limited download again later; a 404 would mark
    # the song as gone from YouTube for good.
    r = client.get("/download/throttled00")
    assert r.status_code == 429
    assert r.headers["retry-after"] == "300"


def test_download_streams_file_with_headers(client, source):
    r = client.get(f"/download/{VID}")
    assert r.status_code == 200
    assert r.content == AUDIO_BYTES
    assert r.headers["content-length"] == str(len(AUDIO_BYTES))
    assert r.headers["content-type"] == "audio/mp4"
    assert unquote(r.headers["x-lp-title"]) == "Perché sì — 🎵"
    assert unquote(r.headers["x-lp-artist"]) == "Artista Ünïcode"
    assert r.headers["x-lp-duration"] == "215"
    assert r.headers["x-lp-ext"] == "m4a"
    assert source.download_calls == 1


def test_download_is_cached(client, source):
    client.get(f"/download/{VID}")
    client.get(f"/download/{VID}")
    assert source.download_calls == 1
    # Metadata now comes from the cache, too.
    assert client.get(f"/info/{VID}").json()["title"] == "Perché sì — 🎵"


def test_download_supports_range(client):
    r = client.get(f"/download/{VID}", headers={"Range": "bytes=0-9"})
    assert r.status_code == 206
    assert r.content == AUDIO_BYTES[:10]


def test_concurrent_downloads_fetch_once(app, source):
    source.download_delay = 0.3

    async def run() -> list[httpx.Response]:
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(
            transport=transport, base_url="http://test", headers={"X-Api-Key": API_KEY}
        ) as ac:
            return await asyncio.gather(*(ac.get(f"/download/{VID}") for _ in range(4)))

    responses = asyncio.run(run())
    assert all(r.status_code == 200 and r.content == AUDIO_BYTES for r in responses)
    assert source.download_calls == 1


# -- cache cleanup ------------------------------------------------------------


def test_cleanup_removes_only_old_files(client, app):
    cache = app.state.cache
    client.get(f"/download/{VID}")
    fresh = cache.audio_path(VID)
    stale = cache.directory / "oldoldold00.m4a"
    stale.write_bytes(b"old")
    two_hours_ago = time.time() - 7200
    os.utime(stale, (two_hours_ago, two_hours_ago))

    removed = cache.cleanup()

    assert stale in removed
    assert not stale.exists()
    assert fresh is not None and fresh.exists()


def test_cleanup_after_ttl_forces_redownload(client, app, source):
    client.get(f"/download/{VID}")
    app.state.cache.cleanup(now=time.time() + 3601)
    assert app.state.cache.audio_path(VID) is None
    client.get(f"/download/{VID}")
    assert source.download_calls == 2


# -- yt-dlp mapping helpers ---------------------------------------------------


def test_search_entry_mapping():
    entry = {
        "id": "abcdefghijk",
        "title": "Song",
        "channel": "Some Artist - Topic",
        "duration": 201.0,
        "thumbnails": [
            {"url": "small", "width": 120, "height": 90},
            {"url": "big", "width": 1280, "height": 720},
        ],
    }
    r = search_entry_to_result(entry)
    assert r is not None
    assert (r.channel, r.durationSec, r.thumbnailUrl) == ("Some Artist", 201, "big")
    # Channels / playlists in search results are skipped.
    assert search_entry_to_result({"id": "UCxxxxxxxxxxxxxxxxxxxxxx"}) is None


def test_info_mapping_prefers_music_metadata():
    t = info_to_track(
        {"id": "abcdefghijk", "title": "Artist - Song (Official Video)",
         "track": "Song", "artists": ["Artist", "Feat"], "channel": "ArtistVEVO",
         "duration": 200, "thumbnail": "thumb", "ext": "m4a"}
    )
    assert (t.title, t.artist) == ("Song", "Artist, Feat")

    t = info_to_track({"id": "abcdefghijk", "title": "Vlog", "uploader": "Someone"})
    assert (t.title, t.artist, t.durationSec) == ("Vlog", "Someone", None)
    assert t.thumbnailUrl.endswith("/abcdefghijk/hqdefault.jpg")


def test_same_search_twice_asks_youtube_once(client, source, monkeypatch):
    calls = []
    original = source.search
    monkeypatch.setattr(source, "search", lambda q, n: calls.append(q) or original(q, n))
    first = client.get("/search", params={"q": "Lazza Cenere"}).json()
    again = client.get("/search", params={"q": "lazza  cenere"}).json()
    assert first == again
    assert calls == ["Lazza Cenere"]
    # A failed search is not remembered.
    assert client.get("/search", params={"q": "boom"}).status_code == 502
    assert client.get("/search", params={"q": "boom"}).status_code == 502
