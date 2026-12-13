"""Age-restricted videos: retried with the account cookies, only them."""

from __future__ import annotations

from pathlib import Path

import pytest
from yt_dlp.utils import DownloadError

import liveplayer_server.ytdl as ytdl
from liveplayer_server.ytdl import TrackUnavailable, YtDlpSource


class FakeYoutubeDL:
    calls: list[dict] = []

    def __init__(self, opts: dict) -> None:
        self.opts = opts

    def __enter__(self):
        return self

    def __exit__(self, *exc) -> None:
        return None

    def extract_info(self, url: str, **kwargs):
        cookie = self.opts.get("cookiefile")
        FakeYoutubeDL.calls.append(
            {"url": url, "cookies": Path(cookie).read_text() if cookie else None}
        )
        if "restricted" in url and not cookie:
            raise DownloadError("ERROR: [youtube] x: Sign in to confirm your age.")
        if "botcheck" in url and not cookie:
            raise DownloadError(
                "ERROR: [youtube] x: Sign in to confirm you’re not a bot. Use --cookies"
            )
        return {"id": "abcdefghijk", "title": "fuck 3x", "channel": "tha Supreme"}


@pytest.fixture(autouse=True)
def fake_ytdl(monkeypatch):
    FakeYoutubeDL.calls = []
    monkeypatch.setattr(ytdl.yt_dlp, "YoutubeDL", FakeYoutubeDL)
    monkeypatch.setattr(ytdl, "video_url", lambda vid: f"https://yt/{vid}")


def test_age_restricted_video_is_retried_with_the_cookies(tmp_path) -> None:
    cookies = tmp_path / "youtube_cookies.txt"
    cookies.write_text("# Netscape HTTP Cookie File\n")
    source = YtDlpSource(cookie_file=cookies)
    assert source.info("restricted").title == "fuck 3x"
    assert [c["cookies"] is not None for c in FakeYoutubeDL.calls] == [False, True]


def test_normal_videos_never_use_the_account(tmp_path) -> None:
    cookies = tmp_path / "youtube_cookies.txt"
    cookies.write_text("# Netscape HTTP Cookie File\n")
    YtDlpSource(cookie_file=cookies).info("normalvideo")
    assert [c["cookies"] for c in FakeYoutubeDL.calls] == [None]


def test_without_cookies_the_video_is_unavailable(tmp_path) -> None:
    source = YtDlpSource(cookie_file=tmp_path / "missing.txt")
    with pytest.raises(TrackUnavailable):
        source.info("restricted")
    assert len(FakeYoutubeDL.calls) == 1


def test_bot_check_is_retried_with_the_cookies(tmp_path) -> None:
    cookies = tmp_path / "youtube_cookies.txt"
    cookies.write_text("# Netscape HTTP Cookie File\n")
    source = YtDlpSource(cookie_file=cookies)
    assert source.info("botcheck").title == "fuck 3x"
    assert [c["cookies"] is not None for c in FakeYoutubeDL.calls] == [False, True]


@pytest.mark.parametrize(
    "message",
    [
        "ERROR: [youtube] x: Video unavailable. This content isn't available, try again later. "
        "The current session has been rate-limited by YouTube for up to an hour.",
        "ERROR: [youtube] x: Sign in to confirm you’re not a bot. Use --cookies",
        "ERROR: unable to download video data: HTTP Error 429: Too Many Requests",
    ],
)
def test_youtube_refusing_the_server_is_a_rate_limit(message) -> None:
    assert isinstance(ytdl._translate_error(DownloadError(message)), ytdl.RateLimited)


@pytest.mark.parametrize(
    "message",
    [
        "ERROR: [youtube] x: Video unavailable",
        "ERROR: [youtube] x: Private video. Sign in if you've been granted access",
        "ERROR: [youtube] x: Sign in to confirm your age.",
    ],
)
def test_a_video_that_is_gone_stays_unavailable(message) -> None:
    assert isinstance(ytdl._translate_error(DownloadError(message)), TrackUnavailable)
