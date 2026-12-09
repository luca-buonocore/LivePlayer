"""Per-account library sync between the devices of the same person.

An account is just a name ("Luca"): the server is already protected by the
API key, the name only keeps the libraries of different people apart.

Every synced item (song, playlist, search history) carries `updatedAt`, the
time of its last change in milliseconds since the epoch. Merging is
last-writer-wins per item; deletions are kept as tombstones (`deleted: true`)
so they reach the devices that were offline.

The server numbers its changes with a per-account revision (`rev`): a device
sends its own changes plus the last revision it has seen and gets back only
what changed after that.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import threading
import time
import unicodedata
from pathlib import Path
from typing import Any

from pydantic import BaseModel, Field

from .ytdl import VIDEO_ID_PATTERN

PLAYLIST_ID_PATTERN = r"^[A-Za-z0-9_-]{8,64}$"
PLAY_ID_PATTERN = r"^[A-Za-z0-9_-]{8,64}$"
COVER_ID_PATTERN = r"^[0-9a-f]{64}$"
MAX_COVER_BYTES = 15 * 1024 * 1024

_VIDEO_ID = re.compile(VIDEO_ID_PATTERN)
_PLAYLIST_ID = re.compile(PLAYLIST_ID_PATTERN)


class SyncAlbumLink(BaseModel):
    """Another album the same recording is on."""

    album: str = Field(default="", max_length=500)
    albumId: str | None = Field(default=None, max_length=32)
    albumArtist: str | None = Field(default=None, max_length=500)
    trackNumber: int | None = None
    year: int | None = None
    artworkUrl: str | None = Field(default=None, max_length=2000)


class SyncSong(BaseModel):
    title: str = Field(default="", max_length=500)
    artist: str = Field(default="", max_length=500)
    album: str | None = Field(default=None, max_length=500)
    albumArtist: str | None = Field(default=None, max_length=500)
    albumId: str | None = Field(default=None, max_length=32)
    trackNumber: int | None = None
    year: int | None = None
    durationMs: int | None = None
    sourceTitle: str | None = Field(default=None, max_length=500)
    artworkUrl: str | None = Field(default=None, max_length=2000)
    # None: sent by an older app, which does not know them (not stored, so
    # the other devices keep theirs).
    otherAlbums: list[SyncAlbumLink] | None = Field(default=None, max_length=50)
    # None: an older app (see above). likedAt: when, in ms.
    liked: bool | None = None
    likedAt: int | None = None
    # Whether the catalog gave the full credit list (all the guests) for
    # this track: only then does a different guest mean another recording.
    creditsResolved: bool = False
    updatedAt: int
    deleted: bool = False


class SyncPlaylist(BaseModel):
    name: str = Field(default="", max_length=200)
    songs: list[str] = Field(default_factory=list, max_length=20000)
    cover: str | None = Field(default=None, pattern=COVER_ID_PATTERN)
    updatedAt: int
    deleted: bool = False


class SyncHistory(BaseModel):
    items: list[str] = Field(default_factory=list, max_length=100)
    updatedAt: int


class SyncPlay(BaseModel):
    """One listen (for the yearly recap). Never deleted; [listenedMs] only
    grows while the song keeps playing."""

    id: str = Field(pattern=PLAY_ID_PATTERN)
    videoId: str | None = Field(default=None, max_length=20)
    title: str = Field(default="", max_length=500)
    artist: str = Field(default="", max_length=500)
    album: str | None = Field(default=None, max_length=500)
    playedAt: int
    listenedMs: int = Field(default=0, ge=0)


class SyncDevice(BaseModel):
    id: str = Field(pattern=r"^[A-Za-z0-9_-]{8,64}$")
    name: str = Field(default="", max_length=100)
    platform: str = Field(default="", max_length=30)
    lastSync: int = 0


class SyncRequest(BaseModel):
    account: str = Field(min_length=1, max_length=40)
    device: SyncDevice
    since: int = Field(default=0, ge=0)
    songs: dict[str, SyncSong] = Field(default_factory=dict)
    playlists: dict[str, SyncPlaylist] = Field(default_factory=dict)
    searchHistory: SyncHistory | None = None
    plays: list[SyncPlay] = Field(default_factory=list, max_length=5000)


class SyncResponse(BaseModel):
    account: str
    rev: int
    # True when `since` was unknown to the server (e.g. its data was reset):
    # the answer then contains everything and the device should send all of
    # its library again.
    reset: bool = False
    songs: dict[str, SyncSong]
    playlists: dict[str, SyncPlaylist]
    searchHistory: SyncHistory | None
    devices: list[SyncDevice]
    plays: list[SyncPlay] = Field(default_factory=list)


class InvalidAccount(ValueError):
    pass


def clean_account_name(name: str) -> str:
    """Display name: trimmed, inner spaces collapsed."""
    cleaned = " ".join(name.split())
    if not cleaned or len(cleaned) > 40:
        raise InvalidAccount("The account name must be 1-40 characters long")
    return cleaned


def account_key(name: str) -> str:
    """File-safe id: "Luca", " luca " and "LUCA" are the same account."""
    folded = unicodedata.normalize("NFKC", clean_account_name(name)).casefold()
    slug = re.sub(r"[^a-z0-9]+", "-", folded).strip("-")[:24] or "account"
    digest = hashlib.sha256(folded.encode("utf-8")).hexdigest()[:12]
    return f"{slug}-{digest}"


def _merge(table: dict[str, dict[str, Any]], incoming: dict[str, BaseModel], rev: int) -> bool:
    changed = False
    for key, item in incoming.items():
        current = table.get(key)
        if current is not None and item.updatedAt <= current["updatedAt"]:
            continue  # the server already has this change or a newer one
        data = item.model_dump()
        if current is not None and data.get("albumArtist") is None:
            data["albumArtist"] = current.get("albumArtist")
        table[key] = {**data, "rev": rev}
        changed = True
    return changed


def _since(table: dict[str, dict[str, Any]], since: int, model: type[BaseModel]) -> dict:
    return {
        key: model.model_validate(value)
        for key, value in table.items()
        if value.get("rev", 0) > since
    }


class SyncStore:
    """Accounts kept as one JSON file each, written atomically."""

    def __init__(self, directory: Path) -> None:
        self.directory = directory
        self.accounts_dir = directory / "accounts"
        self.covers_dir = directory / "covers"
        self._lock = threading.Lock()

    def _path(self, key: str) -> Path:
        return self.accounts_dir / f"{key}.json"

    def _load(self, key: str, name: str) -> dict[str, Any]:
        path = self._path(key)
        if path.exists():
            return json.loads(path.read_text(encoding="utf-8"))
        return {"name": name, "rev": 0, "songs": {}, "playlists": {}, "searchHistory": None, "devices": {}}

    def _save(self, key: str, doc: dict[str, Any]) -> None:
        self.accounts_dir.mkdir(parents=True, exist_ok=True)
        path = self._path(key)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(doc, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        os.replace(tmp, path)

    def sync(self, request: SyncRequest) -> SyncResponse:
        name = clean_account_name(request.account)
        key = account_key(name)
        songs = {k: v for k, v in request.songs.items() if _VIDEO_ID.match(k)}
        playlists = {k: v for k, v in request.playlists.items() if _PLAYLIST_ID.match(k)}
        for playlist in playlists.values():
            playlist.songs = [s for s in playlist.songs if _VIDEO_ID.match(s)]

        with self._lock:
            doc = self._load(key, name)
            reset = request.since > doc["rev"]
            since = 0 if reset else request.since

            rev = doc["rev"] + 1
            changed = _merge(doc["songs"], songs, rev)
            changed = _merge(doc["playlists"], playlists, rev) or changed
            history = request.searchHistory
            current = doc.get("searchHistory")
            if history is not None and (current is None or history.updatedAt > current["updatedAt"]):
                doc["searchHistory"] = {**history.model_dump(), "rev": rev}
                changed = True
            plays = doc.setdefault("plays", {})
            for play in request.plays:
                current = plays.get(play.id)
                if current is not None and play.listenedMs <= current["listenedMs"]:
                    continue
                plays[play.id] = {**play.model_dump(), "rev": rev}
                changed = True
            if changed:
                doc["rev"] = rev

            device = request.device.model_copy(update={"lastSync": int(time.time() * 1000)})
            doc["devices"][device.id] = device.model_dump()
            self._save(key, doc)

            stored_history = doc.get("searchHistory")
            return SyncResponse(
                account=doc["name"],
                rev=doc["rev"],
                reset=reset,
                songs=_since(doc["songs"], since, SyncSong),
                playlists=_since(doc["playlists"], since, SyncPlaylist),
                searchHistory=(
                    SyncHistory.model_validate(stored_history)
                    if stored_history is not None and stored_history.get("rev", 0) > since
                    else None
                ),
                devices=sorted(
                    (SyncDevice.model_validate(d) for d in doc["devices"].values()),
                    key=lambda d: -d.lastSync,
                ),
                plays=[
                    SyncPlay.model_validate(p)
                    for p in doc.get("plays", {}).values()
                    if p.get("rev", 0) > since
                ],
            )

    # -- playlist pictures (content-addressed: the id is the SHA-256) --------

    def cover_path(self, cover_id: str) -> Path | None:
        path = self.covers_dir / cover_id
        return path if path.exists() else None

    def save_cover(self, cover_id: str, data: bytes) -> None:
        if hashlib.sha256(data).hexdigest() != cover_id:
            raise ValueError("The picture does not match its id")
        self.covers_dir.mkdir(parents=True, exist_ok=True)
        path = self.covers_dir / cover_id
        if path.exists():
            return
        tmp = path.with_suffix(".tmp")
        tmp.write_bytes(data)
        os.replace(tmp, path)
