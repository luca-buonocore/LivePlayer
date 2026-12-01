"""Live tests against real YouTube (needs network + Deno). Run with: pytest -m live"""

from __future__ import annotations

from pathlib import Path

import pytest

from liveplayer_server.ytdl import YtDlpSource

# "Me at the zoo" — the first YouTube video: tiny (19 s) and very stable.
KNOWN_VIDEO_ID = "jNQXAC9IVRw"

pytestmark = pytest.mark.live


def test_live_search():
    results = YtDlpSource().search("me at the zoo", 10)
    assert 1 <= len(results) <= 10
    assert all(len(r.videoId) == 11 and r.title for r in results)


def test_live_info():
    track = YtDlpSource().info(KNOWN_VIDEO_ID)
    assert track.videoId == KNOWN_VIDEO_ID
    assert track.durationSec and 15 <= track.durationSec <= 25


def test_live_download(tmp_path: Path):
    path, track = YtDlpSource().download(KNOWN_VIDEO_ID, tmp_path)
    assert path.is_file() and path.stat().st_size > 10_000
    assert path.suffix in {".m4a", ".webm", ".opus"}
    # Prefer the iOS-compatible format; m4a should be available for this video.
    assert path.suffix == ".m4a", f"expected m4a, got {path.suffix}"
    assert track.title
