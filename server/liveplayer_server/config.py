"""Server settings, read from environment variables (and an optional .env file)."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv

SERVER_ROOT = Path(__file__).resolve().parent.parent


@dataclass(frozen=True)
class Settings:
    api_key: str
    cache_dir: Path
    cache_ttl_seconds: int = 3600
    cleanup_interval_seconds: int = 300
    # Accounts and synced libraries. None = "data" next to the cache folder.
    data_dir: Path | None = None
    # Cookies of a YouTube account, for age-restricted videos only. Missing
    # file = no account (those videos fail).
    youtube_cookies: Path | None = None

    @property
    def sync_dir(self) -> Path:
        return self.data_dir or self.cache_dir.parent / "data"

    @classmethod
    def from_env(cls) -> "Settings":
        # Values already present in the environment win over the .env file.
        load_dotenv(SERVER_ROOT / ".env", override=False)

        api_key = os.environ.get("LP_API_KEY", "").strip()
        if not api_key:
            raise RuntimeError(
                "LP_API_KEY is not set. Copy server/.env.example to server/.env "
                "and choose a long random key."
            )

        cache_dir = Path(os.environ.get("LP_CACHE_DIR") or SERVER_ROOT / ".cache")
        data_dir = Path(os.environ.get("LP_DATA_DIR") or SERVER_ROOT / "data")
        return cls(
            api_key=api_key,
            cache_dir=cache_dir,
            data_dir=data_dir,
            youtube_cookies=Path(
                os.environ.get("LP_YOUTUBE_COOKIES") or SERVER_ROOT / "youtube_cookies.txt"
            ),
            cache_ttl_seconds=int(os.environ.get("LP_CACHE_TTL_SECONDS", "3600")),
            cleanup_interval_seconds=int(
                os.environ.get("LP_CLEANUP_INTERVAL_SECONDS", "300")
            ),
        )
