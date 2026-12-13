"""A song looked at with /metadata is downloaded without asking YouTube
again: the real yt-dlp downloads from the info already extracted."""

from __future__ import annotations

import http.server
import threading
from functools import partial
from pathlib import Path

import pytest

import liveplayer_server.ytdl as ytdl
from liveplayer_server.ytdl import YtDlpSource

AUDIO = b"\x00\x00\x00\x18ftypM4A " + b"x" * 5000


@pytest.fixture()
def audio_server(tmp_path):
    root = tmp_path / "www"
    root.mkdir()
    (root / "a.m4a").write_bytes(AUDIO)
    handler = partial(http.server.SimpleHTTPRequestHandler, directory=str(root))
    handler.log_message = lambda *a: None  # type: ignore[attr-defined]
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{server.server_address[1]}"
    server.shutdown()


def _info(base: str, video_id: str) -> dict:
    return {
        "id": video_id,
        "title": "Bad Bad Bad",
        "channel": "SHIVA",
        "duration": 191,
        "extractor": "youtube",
        "extractor_key": "Youtube",
        "webpage_url": f"https://www.youtube.com/watch?v={video_id}",
        "formats": [
            {
                "format_id": "140",
                "url": f"{base}/a.m4a",
                "ext": "m4a",
                "acodec": "mp4a.40.2",
                "vcodec": "none",
                "protocol": "http",
            }
        ],
    }


def test_download_reuses_the_info_of_metadata(tmp_path, audio_server, monkeypatch) -> None:
    source = YtDlpSource()
    asked: list[str] = []

    def extract(opts, url, **kwargs):
        asked.append(url)
        raise AssertionError("YouTube asked again")

    source._remember_info("abcdefghijk", _info(audio_server, "abcdefghijk"))
    monkeypatch.setattr(source, "_extract", extract)
    path, track = source.download("abcdefghijk", tmp_path / "cache")
    assert path.read_bytes() == AUDIO
    assert path.name == "abcdefghijk.m4a"
    assert track.title == "Bad Bad Bad" and track.ext == "m4a"
    assert asked == []


def test_expired_addresses_ask_youtube_again(tmp_path, audio_server, monkeypatch) -> None:
    source = YtDlpSource()
    info = _info(audio_server, "abcdefghijk")
    info["formats"][0]["url"] = f"{audio_server}/expired.m4a"  # 404
    source._remember_info("abcdefghijk", info)
    asked: list[str] = []

    def extract(opts, url, **kwargs):
        asked.append(url)
        dest = Path(opts["outtmpl"]["default"].replace("%(id)s", "abcdefghijk").replace("%(ext)s", "m4a"))
        dest.write_bytes(AUDIO)
        return {**_info(audio_server, "abcdefghijk"), "ext": "m4a",
                "requested_downloads": [{"filepath": str(dest)}]}

    monkeypatch.setattr(source, "_extract", extract)
    path, _ = source.download("abcdefghijk", tmp_path / "cache")
    assert path.read_bytes() == AUDIO
    assert len(asked) == 1


def test_kept_info_is_used_once_and_expires(monkeypatch) -> None:
    now = [0.0]
    source = YtDlpSource(clock=lambda: now[0])
    source._remember_info("aaaaaaaaaaa", {"id": "aaaaaaaaaaa", "formats": []})
    assert source._take_info("aaaaaaaaaaa") is not None
    assert source._take_info("aaaaaaaaaaa") is None  # once
    source._remember_info("bbbbbbbbbbb", {"id": "bbbbbbbbbbb", "formats": []})
    now[0] = YtDlpSource._INFO_TTL_SECONDS + 1
    assert source._take_info("bbbbbbbbbbb") is None


def test_info_keeps_what_youtube_answered(monkeypatch) -> None:
    source = YtDlpSource()
    monkeypatch.setattr(
        source, "_extract", lambda opts, url, **kw: _info("http://x", "ccccccccccc")
    )
    monkeypatch.setattr(ytdl, "video_url", lambda vid: f"https://yt/{vid}")
    assert source.info("ccccccccccc").title == "Bad Bad Bad"
    assert source._take_info("ccccccccccc")["formats"][0]["format_id"] == "140"
