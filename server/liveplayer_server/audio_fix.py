"""Turns YouTube's fragmented ("DASH") m4a files into plain m4a files.

YouTube sends the audio as a fragmented MP4 (brand "dash", many moof
fragments). Desktop players cope, but iOS (AVPlayer) gets its duration
wrong: songs look twice as long and end in minutes of silence. Remuxing
with ffmpeg (stream copy, no re-encoding: the audio stays bit-identical)
writes a normal MP4 with a proper index.

ffmpeg comes from the imageio-ffmpeg package (a bundled binary), or from
LP_FFMPEG if set.
"""

from __future__ import annotations

import logging
import os
import struct
import subprocess
from functools import cache
from pathlib import Path

log = logging.getLogger(__name__)

_FRAGMENT_BOXES = {b"moof", b"sidx", b"mvex"}


def is_fragmented_mp4(path: Path) -> bool:
    """True if [path] is an MP4/M4A made of fragments (reads only the box headers)."""
    try:
        with path.open("rb") as f:
            size_total = path.stat().st_size
            offset = 0
            for _ in range(64):  # top-level boxes: ftyp, moov, then moof/mdat...
                if offset + 8 > size_total:
                    return False
                f.seek(offset)
                header = f.read(16)
                if len(header) < 8:
                    return False
                size, kind = struct.unpack(">I4s", header[:8])
                if kind == b"ftyp" and header[8:12] == b"dash":
                    return True
                if kind in _FRAGMENT_BOXES:
                    return True
                if kind == b"moov" and _moov_has_mvex(f, offset, size):
                    return True
                if size == 1:  # 64-bit size
                    size = struct.unpack(">Q", header[8:16])[0]
                elif size == 0:  # box runs to the end of the file
                    return False
                if size < 8:
                    return False
                offset += size
    except OSError:
        return False
    return False


def _moov_has_mvex(f, offset: int, size: int) -> bool:
    """Looks for an mvex box (fragmented movie) among the children of moov."""
    child = offset + 8
    end = offset + size
    while child + 8 <= end:
        f.seek(child)
        header = f.read(8)
        if len(header) < 8:
            return False
        child_size, kind = struct.unpack(">I4s", header)
        if kind == b"mvex":
            return True
        if child_size < 8:
            return False
        child += child_size
    return False


@cache
def ffmpeg_path() -> str | None:
    configured = os.environ.get("LP_FFMPEG")
    if configured:
        return configured
    try:
        import imageio_ffmpeg

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception as exc:  # noqa: BLE001 - missing package or binary
        log.warning("ffmpeg not available, m4a files stay fragmented: %s", exc)
        return None


def make_playable(path: Path) -> bool:
    """Remuxes [path] in place if it is a fragmented m4a. Returns True if it
    was rewritten. Never raises: on any problem the original file is kept."""
    if path.suffix.lower() not in {".m4a", ".mp4"} or not is_fragmented_mp4(path):
        return False
    ffmpeg = ffmpeg_path()
    if ffmpeg is None:
        return False
    tmp = path.with_name(path.stem + ".remux" + path.suffix)
    cmd = [
        ffmpeg,
        "-hide_banner",
        "-loglevel",
        "error",
        "-y",
        "-i",
        str(path),
        "-map",
        "0:a:0",
        "-c",
        "copy",
        "-movflags",
        "+faststart",
        str(tmp),
    ]
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
        if result.returncode != 0 or not tmp.is_file() or tmp.stat().st_size == 0:
            log.warning("Remux failed for %s: %s", path.name, result.stderr.strip()[:300])
            tmp.unlink(missing_ok=True)
            return False
        os.replace(tmp, path)
    except (OSError, subprocess.SubprocessError) as exc:
        log.warning("Remux failed for %s: %s", path.name, exc)
        tmp.unlink(missing_ok=True)
        return False
    log.info("Remuxed %s into a plain m4a", path.name)
    return True


def main(argv: list[str] | None = None) -> int:
    """Fixes every audio file in a folder: python -m liveplayer_server.audio_fix [dir]."""
    import sys

    from .config import Settings

    args = sys.argv[1:] if argv is None else argv
    folder = Path(args[0]) if args else Settings.from_env().cache_dir
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    files = sorted(p for p in folder.glob("*") if p.suffix.lower() in {".m4a", ".mp4"})
    fixed = sum(make_playable(p) for p in files)
    print(f"{fixed} of {len(files)} files remuxed in {folder}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
