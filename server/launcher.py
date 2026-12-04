"""The server as a program of its own, for the Windows installer.

Every PC with LivePlayer runs it, so a phone can search and download through
whichever PC is on. Its files live in %LOCALAPPDATA%\\LivePlayer\\server
(LP_SERVER_ROOT to change it):

  .env                 LP_API_KEY (written by the app from its settings)
  youtube_cookies.txt  the YouTube account of whoever uses this PC (optional)
  data\\               accounts and synced libraries
  cache\\              audio being served
  server.log

Built with PyInstaller (see build_server.ps1); deno.exe sits next to it for
yt-dlp's YouTube challenge solver. If the port is taken (the server is
already running) it quits at once.
"""

from __future__ import annotations

import logging
import os
import socket
import sys
from pathlib import Path


def server_root() -> Path:
    custom = os.environ.get("LP_SERVER_ROOT")
    if custom:
        return Path(custom)
    base = os.environ.get("LOCALAPPDATA") or str(Path.home())
    return Path(base) / "LivePlayer" / "server"


def port_taken(port: int) -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        try:
            s.bind(("0.0.0.0", port))
        except OSError:
            return True
    return False


def main() -> int:
    root = server_root()
    root.mkdir(parents=True, exist_ok=True)

    # No console: everything goes to server.log (started again when large).
    log_file = root / "server.log"
    if log_file.exists() and log_file.stat().st_size > 5_000_000:
        log_file.unlink()
    out = open(log_file, "a", encoding="utf-8", buffering=1)  # noqa: SIM115
    sys.stdout = out
    sys.stderr = out
    logging.basicConfig(
        stream=out, level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s"
    )

    from dotenv import load_dotenv

    load_dotenv(root / ".env", override=False)
    os.environ.setdefault("LP_DATA_DIR", str(root / "data"))
    os.environ.setdefault("LP_CACHE_DIR", str(root / "cache"))
    os.environ.setdefault("LP_YOUTUBE_COOKIES", str(root / "youtube_cookies.txt"))

    # deno.exe next to the program (yt-dlp looks for it on the PATH).
    here = Path(sys.executable).parent if getattr(sys, "frozen", False) else Path(__file__).parent
    os.environ["PATH"] = os.pathsep.join([str(here), os.environ.get("PATH", "")])

    port = int(os.environ.get("LP_PORT", "8787"))
    if port_taken(port):
        logging.info("Port %s already in use: the server is already running", port)
        return 0

    import uvicorn

    from liveplayer_server.main import create_app

    try:
        app = create_app()
    except RuntimeError as exc:  # no API key yet: the app writes it
        logging.error("%s", exc)
        return 1
    uvicorn.run(app, host="0.0.0.0", port=port, log_config=None)
    return 0


if __name__ == "__main__":
    sys.exit(main())
