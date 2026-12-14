"""API response models (camelCase JSON, as consumed by the Flutter app)."""

from __future__ import annotations

from pydantic import BaseModel


class SearchResult(BaseModel):
    videoId: str
    title: str
    channel: str
    durationSec: int | None
    thumbnailUrl: str
    channelId: str | None = None
    # Uploaded by a verified channel, or by YouTube's own "Artist - Topic"
    # channel (the album audio, sent by the label): not a re-upload.
    official: bool = False
    # From an auto-generated "Artist - Topic" channel (the name above is
    # shown without " - Topic").
    topic: bool = False
    # Marked "explicit" by YouTube Music: the song as it is on the album, not
    # its "clean" edition. None: not known (a search on YouTube cannot tell).
    explicit: bool | None = None


class ArtistPicture(BaseModel):
    pictureUrl: str | None


class TrackInfo(BaseModel):
    videoId: str
    title: str
    artist: str
    durationSec: int | None
    thumbnailUrl: str
    ext: str | None = None


class Health(BaseModel):
    status: str
    version: str
    ytDlpVersion: str
    jsRuntimeFound: bool


class TrackMetadata(BaseModel):
    """Best-effort clean metadata for a video (catalog match or cleaned title)."""

    videoId: str
    title: str
    artist: str
    mainArtist: str | None = None
    rawTitle: str
    durationSec: int | None
    album: str | None = None
    albumArtist: str | None = None
    albumId: str | None = None
    trackNumber: int | None = None
    trackCount: int | None = None
    year: int | None = None
    artworkUrl: str | None = None
    matched: bool = False
    creditsResolved: bool = False


class AlbumTrack(BaseModel):
    trackNumber: int | None
    discNumber: int | None = None
    title: str
    artist: str
    durationSec: int | None
    videoId: str | None
    youtubeTitle: str | None = None
    creditsResolved: bool = False


class BackCover(BaseModel):
    # The back of a vinyl edition (Cover Art Archive), or null.
    url: str | None = None


class AlbumArtist(BaseModel):
    artist: str | None = None


class AlbumInfo(BaseModel):
    albumId: str
    name: str
    artist: str
    year: int | None
    artworkUrl: str | None
    trackCount: int
    tracks: list[AlbumTrack]


class AlbumSummary(BaseModel):
    """Album search result (tracks are fetched with /album/{albumId})."""

    albumId: str
    name: str
    artist: str
    year: int | None
    artworkUrl: str | None
    trackCount: int
    recordType: str | None = None


class ArtistSummary(BaseModel):
    artistId: str
    name: str
    pictureUrl: str | None
    albumCount: int | None = None
    fans: int | None = None
