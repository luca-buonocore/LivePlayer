import subprocess
from pathlib import Path

import pytest

from liveplayer_server.audio_fix import ffmpeg_path, is_fragmented_mp4, make_playable

FFMPEG = ffmpeg_path()
needs_ffmpeg = pytest.mark.skipif(FFMPEG is None, reason="ffmpeg not available")


def _make_m4a(path: Path, *, fragmented: bool) -> None:
    """Two seconds of a sine wave in AAC, fragmented like YouTube's or plain."""
    flags = ["-movflags", "frag_keyframe+empty_moov+default_base_moof", "-frag_duration", "200000"]
    if fragmented:
        flags += ["-brand", "dash"]
    cmd = [FFMPEG, "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi"]
    cmd += ["-i", "sine=frequency=440:duration=2", "-c:a", "aac", "-b:a", "64k"]
    cmd += [*(flags if fragmented else []), str(path)]
    subprocess.run(cmd, check=True, timeout=60)


@needs_ffmpeg
def test_fragmented_m4a_becomes_plain(tmp_path: Path) -> None:
    song = tmp_path / "abc.m4a"
    _make_m4a(song, fragmented=True)
    assert is_fragmented_mp4(song)

    assert make_playable(song) is True
    assert not is_fragmented_mp4(song)
    assert song.read_bytes()[4:8] == b"ftyp"
    assert not list(tmp_path.glob("*.remux.*"))  # no leftovers


@needs_ffmpeg
def test_plain_m4a_is_left_alone(tmp_path: Path) -> None:
    song = tmp_path / "abc.m4a"
    _make_m4a(song, fragmented=False)
    before = song.read_bytes()
    assert not is_fragmented_mp4(song)
    assert make_playable(song) is False
    assert song.read_bytes() == before


def test_other_files_are_ignored(tmp_path: Path) -> None:
    opus = tmp_path / "abc.webm"
    opus.write_bytes(b"\x1aE\xdf\xa3 not an mp4")
    assert make_playable(opus) is False
    broken = tmp_path / "abc.m4a"
    broken.write_bytes(b"\x00\x00")
    assert not is_fragmented_mp4(broken)
    assert make_playable(broken) is False
