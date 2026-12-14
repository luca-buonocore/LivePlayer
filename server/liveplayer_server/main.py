"""FastAPI application for the LivePlayer home server.

Run with:
    uvicorn liveplayer_server.main:create_app --factory --host 0.0.0.0 --port 8787
"""

from __future__ import annotations

import asyncio
import contextlib
import logging
import mimetypes
import shutil
from collections.abc import AsyncIterator
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import quote, unquote

import yt_dlp.version
from fastapi import Depends, FastAPI, Header, HTTPException, Path as PathParam, Query, Request
from fastapi.responses import FileResponse
from starlette.concurrency import run_in_threadpool

from .audio_fix import make_playable
from .search_cache import SearchCache
from . import __version__
from .auth import require_api_key
from .cache import AudioCache
from .catalog import CatalogClient, DeezerClient, MetadataService, with_explicit_audio
from .favorites import Favorites
from .pictures import ArtistPictures
from .config import Settings
from .back_cover import BackCovers
from .models import AlbumArtist, AlbumInfo, BackCover, AlbumSummary, ArtistPicture, ArtistSummary, Health, SearchResult, TrackInfo, TrackMetadata
from .replacements import AudioReplacements
from .sync import (
    COVER_ID_PATTERN,
    MAX_COVER_BYTES,
    InvalidAccount,
    SyncRequest,
    SyncResponse,
    SyncStore,
    clean_account_name,
)
from .ytdl import (
    VIDEO_ID_PATTERN,
    AudioSource,
    RateLimited,
    TrackUnavailable,
    UpstreamError,
    YtDlpSource,
    search_official,
)

log = logging.getLogger("liveplayer_server")

_MEDIA_TYPES = {
    ".m4a": "audio/mp4",
    ".mp4": "audio/mp4",
    ".webm": "audio/webm",
    ".opus": "audio/ogg",
    ".mp3": "audio/mpeg",
}

VideoId = PathParam(pattern=VIDEO_ID_PATTERN, description="11-character YouTube video id")


def _http_error(exc: Exception) -> HTTPException:
    if isinstance(exc, TrackUnavailable):
        return HTTPException(status_code=404, detail=f"Video unavailable: {exc}")
    if isinstance(exc, RateLimited):
        # Not "unavailable": YouTube refuses this server for a while.
        return HTTPException(
            status_code=429,
            detail=f"YouTube rate limit: {exc}",
            headers={"Retry-After": "300"},
        )
    return HTTPException(status_code=502, detail=f"YouTube/yt-dlp error: {exc}")


def _header_value(value: str | int | None) -> str:
    # HTTP headers are latin-1 only: percent-encode so accents/emoji survive.
    return quote(str(value if value is not None else ""), safe="")


def create_app(
    settings: Settings | None = None,
    source: AudioSource | None = None,
    catalog: CatalogClient | None = None,
    back_covers: BackCovers | None = None,
) -> FastAPI:
    if not logging.getLogger().handlers:
        logging.basicConfig(level=logging.INFO, format="%(levelname)s:     %(name)s - %(message)s")
    settings = settings or Settings.from_env()
    source = source or YtDlpSource(cookie_file=settings.youtube_cookies)
    cache = AudioCache(settings.cache_dir, settings.cache_ttl_seconds)
    metadata_service = MetadataService(
        catalog or DeezerClient(),
        lambda query, limit: source.search(query, limit),
        getattr(source, "music_search", None),
        album_store=settings.cache_dir / "albums",
    )

    def official_songs(query: str, limit: int) -> list[SearchResult]:
        """The artists' own uploads, each as the album audio with all its
        words when YouTube Music has it: videos are often "clean"."""
        music_search = getattr(source, "music_search", None)
        if music_search is None:
            return search_official(source.search, query, limit)
        with ThreadPoolExecutor(max_workers=1) as pool:
            songs = pool.submit(music_search, query, 20)
            results = search_official(source.search, query, limit)
            return with_explicit_audio(results, songs.result())

    sync_store = SyncStore(settings.sync_dir)
    replacements = AudioReplacements(settings.sync_dir / "audio_replacements.json")
    back_covers = back_covers or BackCovers(settings.sync_dir / "back_covers.json")
    favorites = Favorites(settings.sync_dir / "favorites", metadata_service.releases_since)
    searches = SearchCache()  # same search again: answered at once
    pictures = ArtistPictures(
        lambda query, limit: source.search(query, limit),
        lambda channel_id: source.channel_avatar(channel_id),
    )

    @contextlib.asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        async def janitor() -> None:
            while True:
                try:
                    cache.cleanup()
                except Exception:  # never let the janitor die
                    log.exception("Cache cleanup failed")
                await asyncio.sleep(settings.cleanup_interval_seconds)

        task = asyncio.create_task(janitor())
        try:
            yield
        finally:
            task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await task

    app = FastAPI(title="LivePlayer server", version=__version__, lifespan=lifespan)
    app.state.settings = settings
    app.state.cache = cache
    app.state.source = source

    protected = [Depends(require_api_key)]

    @app.get("/health", response_model=Health)
    async def health() -> Health:
        # Unauthenticated on purpose: lets the app tell "server unreachable"
        # apart from "wrong API key".
        return Health(
            status="ok",
            version=__version__,
            ytDlpVersion=yt_dlp.version.__version__,
            jsRuntimeFound=shutil.which("deno") is not None,
        )

    @app.get("/search", response_model=list[SearchResult], dependencies=protected)
    async def search(
        q: str = Query(min_length=1, max_length=200),
        limit: int = Query(default=10, ge=1, le=25),
        official: bool = Query(default=False),
    ) -> list[SearchResult]:
        try:
            if official:
                # Most results are re-uploads: look at more to keep enough.
                return await run_in_threadpool(
                    searches.get_or_compute,
                    "songs-official",
                    q,
                    limit,
                    lambda: official_songs(q.strip(), limit),
                )
            return await run_in_threadpool(
                searches.get_or_compute, "songs", q, limit, lambda: source.search(q.strip(), limit)
            )
        except (TrackUnavailable, UpstreamError) as exc:
            raise _http_error(exc) from exc

    @app.get("/search/albums", response_model=list[AlbumSummary], dependencies=protected)
    async def search_albums(
        q: str = Query(min_length=1, max_length=200),
        limit: int = Query(default=8, ge=1, le=25),
    ) -> list[AlbumSummary]:
        """Albums from the music catalog (YouTube has no real albums)."""
        try:
            return await run_in_threadpool(
                searches.get_or_compute,
                "albums",
                q,
                limit,
                lambda: metadata_service.search_albums(q.strip(), limit),
            )
        except Exception as exc:
            raise HTTPException(status_code=502, detail=f"Catalog error: {exc}") from exc

    @app.get("/search/artists", response_model=list[ArtistSummary], dependencies=protected)
    async def search_artists(
        q: str = Query(min_length=1, max_length=200),
        limit: int = Query(default=8, ge=1, le=25),
    ) -> list[ArtistSummary]:
        try:
            return await run_in_threadpool(
                searches.get_or_compute,
                "artists",
                q,
                limit,
                lambda: metadata_service.search_artists(q.strip(), limit),
            )
        except Exception as exc:
            raise HTTPException(status_code=502, detail=f"Catalog error: {exc}") from exc

    @app.get("/artist/picture", response_model=ArtistPicture, dependencies=protected)
    async def artist_picture(name: str = Query(min_length=1, max_length=200)) -> ArtistPicture:
        """The avatar of the artist's YouTube channel; null when not found."""
        url = await run_in_threadpool(pictures.picture, name.strip())
        return ArtistPicture(pictureUrl=url)

    @app.get(
        "/artist/{artist_id}/albums", response_model=list[AlbumSummary], dependencies=protected
    )
    async def artist_albums(
        artist_id: str = PathParam(pattern=r"^\d{1,15}$"),
    ) -> list[AlbumSummary]:
        """Albums, EPs and singles of an artist, newest first."""
        try:
            return await run_in_threadpool(metadata_service.artist_albums, artist_id)
        except Exception as exc:
            raise HTTPException(status_code=502, detail=f"Catalog error: {exc}") from exc

    @app.get("/info/{video_id}", response_model=TrackInfo, dependencies=protected)
    async def info(video_id: str = VideoId) -> TrackInfo:
        try:
            return await _track_info(video_id)
        except (TrackUnavailable, UpstreamError) as exc:
            raise _http_error(exc) from exc

    async def _track_info(video_id: str) -> TrackInfo:
        cached = cache.read_meta(video_id)
        if cached is not None:
            return cached
        return await run_in_threadpool(source.info, video_id)

    @app.get("/metadata/{video_id}", response_model=TrackMetadata, dependencies=protected)
    async def metadata(video_id: str = VideoId) -> TrackMetadata:
        """Clean title, album, track number, year and a square cover URL."""
        try:
            track = await _track_info(video_id)
        except (TrackUnavailable, UpstreamError) as exc:
            raise _http_error(exc) from exc
        return await run_in_threadpool(metadata_service.metadata, track)

    @app.get("/back-cover", response_model=BackCover, dependencies=protected)
    async def back_cover(
        artist: str = Query(min_length=1, max_length=200),
        title: str = Query(min_length=1, max_length=300),
    ) -> BackCover:
        """The back of the album's vinyl sleeve, when one was photographed."""
        return BackCover(url=await run_in_threadpool(back_covers.find, artist, title))

    @app.get("/album/{album_id}/artist", response_model=AlbumArtist, dependencies=protected)
    async def album_artist(album_id: str = PathParam(pattern=r"^\d{1,15}$")) -> AlbumArtist:
        """Who the album is by (its main artists), without its tracklist."""
        try:
            artist = await run_in_threadpool(metadata_service.album_artist, album_id)
        except Exception as exc:
            raise HTTPException(status_code=502, detail=f"Catalog error: {exc}") from exc
        return AlbumArtist(artist=artist)

    @app.get("/album/{album_id}/tracklist", response_model=AlbumInfo, dependencies=protected)
    async def album_tracklist(album_id: str = PathParam(pattern=r"^\d{1,15}$")) -> AlbumInfo:
        """The catalog tracklist only, without the YouTube videos (checking
        the albums of a library: one catalog call per album, no searches)."""
        try:
            result = await run_in_threadpool(metadata_service.album_tracklist, album_id)
        except Exception as exc:
            raise HTTPException(status_code=502, detail=f"Catalog error: {exc}") from exc
        if result is None:
            raise HTTPException(status_code=404, detail="Album not found")
        return result

    @app.get("/album/{album_id}", response_model=AlbumInfo, dependencies=protected)
    async def album(album_id: str = PathParam(pattern=r"^\d{1,15}$")) -> AlbumInfo:
        """Album tracklist, each track matched to a YouTube video (or null)."""
        try:
            result = await run_in_threadpool(metadata_service.album, album_id)
        except Exception as exc:
            raise HTTPException(status_code=502, detail=f"Catalog error: {exc}") from exc
        if result is None:
            raise HTTPException(status_code=404, detail="Album not found")
        return result

    @app.get("/download/{video_id}", dependencies=protected)
    async def download(video_id: str = VideoId) -> FileResponse:
        video_id = replacements.all().get(video_id, video_id)
        async with cache.lock(video_id):
            path = cache.audio_path(video_id)
            track = cache.read_meta(video_id)
            if path is None or track is None:
                log.info("Downloading %s", video_id)
                try:
                    path, track = await run_in_threadpool(
                        source.download, video_id, cache.directory
                    )
                except (TrackUnavailable, UpstreamError) as exc:
                    raise _http_error(exc) from exc
                cache.write_meta(track)
            else:
                log.info("Serving %s from cache", video_id)
            # YouTube's fragmented m4a confuses iOS (wrong, doubled duration):
            # fix new downloads and, lazily, the ones cached before.
            await run_in_threadpool(make_playable, path)
            cache.touch(video_id)

        media_type = (
            _MEDIA_TYPES.get(path.suffix.lower())
            or mimetypes.guess_type(path.name)[0]
            or "application/octet-stream"
        )
        # FileResponse streams the file and sets Content-Length (and supports
        # Range requests, so interrupted downloads can be resumed).
        return FileResponse(
            path,
            media_type=media_type,
            filename=path.name,
            headers={
                "X-LP-Title": _header_value(track.title),
                "X-LP-Artist": _header_value(track.artist),
                "X-LP-Duration": _header_value(track.durationSec),
                "X-LP-Thumbnail": _header_value(track.thumbnailUrl),
                "X-LP-Ext": _header_value(path.suffix.lstrip(".")),
                "Access-Control-Expose-Headers": "X-LP-Title, X-LP-Artist, "
                "X-LP-Duration, X-LP-Thumbnail, X-LP-Ext, Content-Length",
            },
        )

    def account_name(x_lp_account: str = Header(min_length=1, max_length=400)) -> str:
        """Whose favourites: percent-encoded, as names have accents."""
        try:
            return clean_account_name(unquote(x_lp_account))
        except InvalidAccount as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc

    @app.get("/favorites/artists", response_model=list[ArtistSummary], dependencies=protected)
    def favorite_artists(account: str = Depends(account_name)) -> list[ArtistSummary]:
        return favorites.artists(account)

    @app.put("/favorites/artists/{artist_id}", status_code=204, dependencies=protected)
    def add_favorite_artist(
        artist: ArtistSummary,
        artist_id: str = PathParam(pattern=r"^\d{1,15}$"),
        account: str = Depends(account_name),
    ) -> None:
        favorites.add(account, artist.model_copy(update={"artistId": artist_id}))

    @app.delete("/favorites/artists/{artist_id}", status_code=204, dependencies=protected)
    def remove_favorite_artist(
        artist_id: str = PathParam(pattern=r"^\d{1,15}$"),
        account: str = Depends(account_name),
    ) -> None:
        favorites.remove(account, artist_id)

    @app.get("/favorites/releases", response_model=list[AlbumSummary], dependencies=protected)
    def new_releases(account: str = Depends(account_name)) -> list[AlbumSummary]:
        """What the favourite artists released, not answered yet."""
        return favorites.new_releases(account)

    @app.put("/favorites/releases/{album_id}/answered", status_code=204, dependencies=protected)
    def answer_release(
        album_id: str = PathParam(pattern=r"^\d{1,15}$"),
        account: str = Depends(account_name),
    ) -> None:
        favorites.answer(account, album_id)

    @app.get("/audio-replacements", response_model=dict[str, str], dependencies=protected)
    async def audio_replacements() -> dict[str, str]:
        """Songs whose audio is to be downloaded again, from another video."""
        return replacements.all()

    @app.post("/sync", response_model=SyncResponse, dependencies=protected)
    async def sync(request: SyncRequest) -> SyncResponse:
        """Merges a device's library changes into its account and returns
        what changed on the other devices since `since`."""
        try:
            return await run_in_threadpool(sync_store.sync, request)
        except InvalidAccount as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc

    @app.put("/sync/covers/{cover_id}", status_code=204, dependencies=protected)
    async def put_cover(
        request: Request, cover_id: str = PathParam(pattern=COVER_ID_PATTERN)
    ) -> None:
        """Stores a playlist picture; its id is the SHA-256 of the bytes."""
        data = await request.body()
        if not data or len(data) > MAX_COVER_BYTES:
            raise HTTPException(status_code=413, detail="Picture empty or too large")
        try:
            await run_in_threadpool(sync_store.save_cover, cover_id, data)
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc

    @app.get("/sync/covers/{cover_id}", dependencies=protected)
    async def get_cover(cover_id: str = PathParam(pattern=COVER_ID_PATTERN)) -> FileResponse:
        path = sync_store.cover_path(cover_id)
        if path is None:
            raise HTTPException(status_code=404, detail="Picture not found")
        return FileResponse(path, media_type="application/octet-stream")

    return app
