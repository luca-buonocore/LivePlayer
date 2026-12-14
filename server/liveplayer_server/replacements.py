"""Songs whose audio was the wrong version: which video to take instead.

data/audio_replacements.json: {"<video id>": {"with": "<video id>", ...}}.
The song keeps its id on every device (playlists, likes and listens hang on
it): only its audio file changes. The file is written by hand, one list at
a time, and read again at every request.
"""

from __future__ import annotations

import json
import logging
from pathlib import Path

from .ytdl import is_valid_video_id

log = logging.getLogger(__name__)


class AudioReplacements:
    def __init__(self, path: Path) -> None:
        self._path = path

    def all(self) -> dict[str, str]:
        try:
            data = json.loads(self._path.read_text("utf-8"))
            return {
                old: item["with"]
                for old, item in data.items()
                if is_valid_video_id(old) and is_valid_video_id(item["with"])
            }
        except FileNotFoundError:
            return {}
        except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
            log.warning("Audio replacements not read: %s", exc)
            return {}
