from __future__ import annotations

from fastapi.testclient import TestClient

from liveplayer_server.catalog import CatalogAlbum, CatalogArtist, CatalogTrack
from liveplayer_server.models import SearchResult

ARTIST = "Artista Ünïcode"  # FakeSource artist; FakeSource title: "Perché sì — 🎵"


def track(tid: str, title: str, *, artist=ARTIST, album_id="500", album="Disco",
          duration=215) -> CatalogTrack:
    return CatalogTrack(
        id=tid, title=title, artist=artist, duration_sec=duration,
        album_id=album_id, album_title=album,
        artwork_url=f"https://cdn.example/{album_id}/1000x1000.jpg",
    )


def album(album_id: str, title: str, tracks: list[CatalogTrack], artist=ARTIST) -> CatalogAlbum:
    return CatalogAlbum(id=album_id, title=title, artist=artist, year=2023,
                        artwork_url=f"https://cdn.example/{album_id}/1000x1000.jpg",
                        tracks=tracks, track_count=len(tracks))


def test_metadata_without_catalog_match_cleans_title(client):
    body = client.get("/metadata/abcdefghijk").json()
    assert body["matched"] is False
    assert body["title"] == "Perché sì — 🎵"
    assert body["rawTitle"] == "Perché sì — 🎵"
    assert body["album"] is None
    assert body["artworkUrl"].startswith("https://i.ytimg.com/")


def test_metadata_prefers_album_over_single(client, catalog):
    single = track("1", "Perché sì", album_id="1", album="Perché sì")
    on_album = track("9", "Perché sì", album_id="500", album="Disco")
    catalog.tracks = [single, on_album]
    catalog.albums["500"] = album("500", "Disco", [
        track("7", "Intro"), track("8", "Altra"), track("9", "Perché sì"), track("10", "Fine"),
    ])
    body = client.get("/metadata/abcdefghijk").json()
    assert body["matched"] is True
    assert body["title"] == "Perché sì"
    assert body["album"] == "Disco"
    assert body["albumId"] == "500"
    assert body["trackNumber"] == 3
    assert body["trackCount"] == 4
    assert body["year"] == 2023
    assert body["artworkUrl"] == "https://cdn.example/500/1000x1000.jpg"


def test_metadata_rejects_wrong_artist_or_duration(client, catalog):
    catalog.tracks = [
        track("1", "Perché sì", artist="Someone Else"),
        track("2", "Perché sì", duration=400),
        track("3", "Perché no"),
    ]
    assert client.get("/metadata/abcdefghijk").json()["matched"] is False


def test_music_video_intro_is_tolerated(client, catalog):
    catalog.tracks = [track("2", "Perché sì", duration=190)]  # video is 215 s
    assert client.get("/metadata/abcdefghijk").json()["matched"] is True


def test_metadata_is_cached_and_survives_catalog_errors(client, catalog):
    catalog.fail = True
    assert client.get("/metadata/abcdefghijk").json()["matched"] is False
    catalog.fail = False
    catalog.tracks = [track("2", "Perché sì", album_id="77")]
    first = client.get("/metadata/abcdefghijk").json()
    assert first["matched"] is True  # the failure was not cached
    assert first["trackNumber"] is None  # unknown album: still fine
    calls = catalog.search_calls
    assert client.get("/metadata/abcdefghijk").json() == first
    assert catalog.search_calls == calls


def test_metadata_unavailable_video(client):
    assert client.get("/metadata/missingvid0").status_code == 404


def test_metadata_requires_key(app):
    assert TestClient(app).get("/metadata/abcdefghijk").status_code == 401


def test_album_tracks_are_matched_on_youtube(client, catalog, source):
    catalog.albums["500"] = album("500", "Disco", [
        track("1", "Prima", artist="Artista", duration=180),
        track("2", "Seconda", artist="Artista", duration=200),
        track("3", "Introvabile", artist="Artista", duration=100),
    ], artist="Artista")

    def search(query: str, limit: int) -> list[SearchResult]:
        title = query.removeprefix("Artista ")
        if title == "Introvabile":
            return []
        duration = 180 if title == "Prima" else 200
        return [
            SearchResult(videoId="livelivelv1", title=f"{title} (Live)", channel="Artista",
                         durationSec=duration + 1, thumbnailUrl="t"),
            SearchResult(videoId=f"{title[:5]:_<11}", title=f"Artista - {title} (Official Audio)",
                         channel="ArtistaVEVO", durationSec=duration + 2, thumbnailUrl="t"),
            SearchResult(videoId="longvideo01", title=f"Artista - {title} (Official Video)",
                         channel="Artista", durationSec=duration + 60, thumbnailUrl="t"),
        ]

    source.search = search
    body = client.get("/album/500").json()
    assert body["name"] == "Disco"
    assert body["trackCount"] == 3
    assert [t["trackNumber"] for t in body["tracks"]] == [1, 2, 3]
    assert [t["videoId"] for t in body["tracks"]] == ["Prima______", "Secon______", None]

    calls = catalog.album_calls
    client.get("/album/500")
    assert catalog.album_calls == calls  # cached


def test_an_album_track_is_never_given_another_track_s_video(client, catalog, source):
    """"Piove 2" has no upload of its own: it must not take "Piove"'s, or
    the app would download one song for two tracks (and play it twice)."""
    catalog.albums["500"] = album("500", "Disco", [
        track("1", "Piove", artist="Artista", duration=180),
        track("2", "Piove 2", artist="Artista", duration=182),
    ], artist="Artista")

    source.search = lambda query, limit: [
        SearchResult(videoId="piove000001", title="Artista - Piove", channel="Artista",
                     durationSec=180, thumbnailUrl="t"),
    ]
    body = client.get("/album/500").json()
    assert [t["videoId"] for t in body["tracks"]] == ["piove000001", None]


def test_album_tracklist_does_not_search_youtube(client, catalog, source):
    catalog.albums["500"] = album("500", "Disco", [
        track("1", "Prima", artist="Artista", duration=180),
        track("2", "Seconda", artist="Artista", duration=200),
    ], artist="Artista")
    searches = []
    source.search = lambda query, limit: searches.append(query) or []

    body = client.get("/album/500/tracklist").json()
    assert body["name"] == "Disco"
    assert [(t["trackNumber"], t["title"], t["durationSec"]) for t in body["tracks"]] == [
        (1, "Prima", 180),
        (2, "Seconda", 200),
    ]
    assert [t["videoId"] for t in body["tracks"]] == [None, None]
    assert searches == []
    assert client.get("/album/123/tracklist").status_code == 404


def test_album_not_found(client):
    assert client.get("/album/123").status_code == 404
    assert client.get("/album/abc").status_code == 422


def test_album_search_leaves_out_one_track_singles(client, catalog):
    catalog.albums["500"] = album("500", "Purosangue", [track("1", "A"), track("2", "B")])
    catalog.albums["501"] = album("501", "Purosangue (feat. X)", [track("3", "C")])
    body = client.get("/search/albums", params={"q": "purosangue"}).json()
    assert [(a["albumId"], a["trackCount"]) for a in body] == [("500", 2)]
    assert body[0]["artworkUrl"].endswith("1000x1000.jpg")


def test_album_search_errors(client, catalog, app):
    catalog.fail = True
    assert client.get("/search/albums", params={"q": "x"}).status_code == 502
    assert TestClient(app).get("/search/albums", params={"q": "x"}).status_code == 401


def test_album_search_removes_duplicates(client, catalog):
    catalog.albums["1"] = album("1", "Rockstar", [track("1", "A"), track("2", "B")])
    catalog.albums["2"] = album("2", "ROCKSTAR", [track("3", "A"), track("4", "B")])
    catalog.albums["3"] = album(
        "3", "Rockstar (Deluxe)", [track("5", "A"), track("6", "B"), track("7", "C")]
    )
    body = client.get("/search/albums", params={"q": "rockstar"}).json()
    # Copies with the same name are one album; another edition is another album.
    assert sorted(a["albumId"] for a in body) == ["1", "3"]



def test_album_named_like_the_query_comes_first(client, catalog):
    catalog.albums["1"] = album("1", "Sfera Ebbasta Hits", [track("1", "A"), track("2", "B")])
    catalog.albums["2"] = album("2", "Sfera Ebbasta", [track("3", "A"), track("4", "B")])
    body = client.get("/search/albums", params={"q": "sfera ebbasta"}).json()
    assert [a["albumId"] for a in body] == ["2", "1"]


def test_artist_search_and_discography(client, catalog):
    catalog.artists = [CatalogArtist("7", "Sfera Ebbasta", "https://pic/1.jpg", 48, 200000)]
    catalog.discographies["7"] = [
        CatalogAlbum("10", "PUROSANGUE", "Sfera Ebbasta", 2026, None, "album", track_count=None),
        CatalogAlbum("11", "Famoso", "Sfera Ebbasta", 2021, None, "album"),
        CatalogAlbum("12", "Famoso", "Sfera Ebbasta", 2021, None, "album"),  # duplicate
        CatalogAlbum("13", "Famoso", "Sfera Ebbasta", 2020, None, "album"),  # other edition
        CatalogAlbum("14", "Lontano", "Sfera Ebbasta", 2026, None, "single"),
    ]
    artists = client.get("/search/artists", params={"q": "sfera"}).json()
    assert artists == [{
        "artistId": "7", "name": "Sfera Ebbasta", "pictureUrl": "https://pic/1.jpg",
        "albumCount": 48, "fans": 200000,
    }]
    albums = client.get("/artist/7/albums").json()
    assert [(a["albumId"], a["recordType"], a["year"]) for a in albums] == [
        ("10", "album", 2026), ("11", "album", 2021), ("13", "album", 2020), ("14", "single", 2026),
    ]
    assert client.get("/artist/abc/albums").status_code == 422


def test_discography_drops_features_and_homonyms():
    from liveplayer_server.catalog import own_releases

    def rel(id, title, fans, label, main="7", artist="Lazza", kind="single"):
        return CatalogAlbum(id, title, artist, 2024, None, kind, fans=fans, label=label,
                            main_artist_id=main)

    albums = [
        rel("1", "SIRIO", 5000, "Universal Music Italia srL.", kind="album"),
        rel("2", "MOLOTOV", 150, "Universal Music Italia srL."),
        rel("3", "Nuovo singolo", 0, "Universal Music Italia"),  # new: label decides
        rel("4", "Umdanso", 9, "Tato Music"),  # homonym merged by the catalog
        rel("5", "Hip Dips", 3, "Empire Street"),
        rel("6", "CHIAGNE", 420, "Columbia", main="99", artist="Geolier"),  # feature
        rel("7", "Famoso", 2600, "Universal", main="55"),  # same artist, other id
    ]
    kept = [a.id for a in own_releases("7", albums)]
    assert kept == ["1", "2", "3", "7"]


def test_artist_channel_picks_the_artists_own_channel():
    from liveplayer_server.pictures import artist_channel

    def r(channel, cid):
        return SearchResult(videoId="abcdefghijk", title="x", channel=channel,
                            durationSec=1, thumbnailUrl="t", channelId=cid)

    results = [r("Random Fan", "F"), r("LAZZA OFFICIAL", "L"), r("LAZZA OFFICIAL", "L"),
               r("Lazza", "T")]
    assert artist_channel(results, "Lazza") == "L"
    assert artist_channel([r("Geòlier2 OFFICIAL", "G")] * 3, "Geolier") == "G"
    assert artist_channel([r("Geòlier2 OFFICIAL", "G")], "Geolier") is None
    assert artist_channel([r("Someone", "S")], "Lazza") is None


def test_channel_avatar_url_picks_square_avatar():
    from liveplayer_server.ytdl import channel_avatar_url

    info = {"thumbnails": [
        {"id": "0", "width": 1060, "url": "https://yt3/banner=w1060"},
        {"id": "7", "width": 900, "url": "https://yt3/avatar=s900-c-k"},
        {"id": "avatar_uncropped", "url": "https://yt3/avatar=s0"},
    ]}
    assert channel_avatar_url(info) == "https://yt3/avatar=s900-c-k"
    assert channel_avatar_url({"thumbnails": []}) is None


def test_artist_picture_endpoint(client, source):
    source.avatar = "https://yt3/pic"
    assert client.get("/artist/picture", params={"name": "Channel"}).json() == {
        "pictureUrl": "https://yt3/pic"
    }
    assert client.get("/artist/picture", params={"name": "Nobody"}).json() == {
        "pictureUrl": None
    }


def test_album_track_falls_back_to_youtube_music(catalog):
    from liveplayer_server.catalog import MetadataService

    catalog.albums["600"] = album("600", "Disco", [
        track("1", "SCUSA", artist="Rondodasosa", duration=187),
    ], artist="Rondodasosa")
    # The only video has a long intro; YouTube Music has the album audio.
    video = SearchResult(videoId="video000001", title="Rondo X SCUSA (Official Visual Video)",
                         channel="Rondodasosa", durationSec=214, thumbnailUrl="t")
    audio = SearchResult(videoId="audio000001", title="SCUSA", channel="Rondodasosa",
                         durationSec=187, thumbnailUrl="t")
    service = MetadataService(catalog, lambda q, n: [video], lambda q, n: [audio])
    assert [t.videoId for t in service.album("600").tracks] == ["audio000001"]
    without = MetadataService(catalog, lambda q, n: [video])
    assert [t.videoId for t in without.album("600").tracks] == [None]


def test_album_artists_are_the_main_contributors_only():
    from liveplayer_server.catalog import album_artists

    joint = {
        "artist": {"name": "Drake"},
        "contributors": [
            {"name": "Drake", "role": "Main"},
            {"name": "21 Savage", "role": "Main"},
            {"name": "Travis Scott", "role": "Featured"},
        ],
    }
    assert album_artists(joint) == "Drake, 21 Savage"
    assert album_artists({"artist": {"name": "Jul"}}) == "Jul"


def test_resolved_albums_are_kept_on_disk(catalog, tmp_path):
    """An album opened again, also after the server restarted, is not
    looked for on YouTube again (for a week; a day if a track is missing)."""
    from liveplayer_server.catalog import MetadataService

    catalog.albums["700"] = album("700", "Disco", [
        track("1", "Prima", artist="Rondodasosa", duration=187),
    ], artist="Rondodasosa")
    found = SearchResult(videoId="prima000001", title="Prima", channel="Rondodasosa",
                         durationSec=187, thumbnailUrl="t")
    searches: list[str] = []

    def search(query, limit):
        searches.append(query)
        return [found]

    now = [1_000_000.0]
    store = tmp_path / "albums"
    first = MetadataService(catalog, search, album_store=store, clock=lambda: now[0])
    assert [t.videoId for t in first.album("700").tracks] == ["prima000001"]
    assert len(searches) == 1

    # The server started again: the album comes from the disk.
    again = MetadataService(catalog, search, album_store=store, clock=lambda: now[0])
    assert [t.videoId for t in again.album("700").tracks] == ["prima000001"]
    assert again.album_tracklist("700").tracks[0].videoId == "prima000001"
    assert len(searches) == 1

    now[0] += 8 * 86400  # a week later: looked for again
    later = MetadataService(catalog, search, album_store=store, clock=lambda: now[0])
    later.album("700")
    assert len(searches) == 2

    # A track not found: only one day.
    catalog.albums["701"] = album("701", "Altro", [
        track("2", "Nessuno", artist="Rondodasosa", duration=100),
    ], artist="Rondodasosa")
    missing = MetadataService(catalog, lambda q, n: [], album_store=store, clock=lambda: now[0])
    assert [t.videoId for t in missing.album("701").tracks] == [None]
    now[0] += 2 * 86400
    calls: list[str] = []
    retry = MetadataService(catalog, lambda q, n: calls.append(q) or [], album_store=store,
                            clock=lambda: now[0])
    retry.album("701")
    assert calls


def test_an_album_asked_twice_at_once_is_looked_for_once(catalog):
    import threading
    from concurrent.futures import ThreadPoolExecutor

    from liveplayer_server.catalog import MetadataService

    catalog.albums["702"] = album("702", "Disco", [
        track("1", "Prima", artist="Artista", duration=180),
    ], artist="Artista")
    searches: list[str] = []
    gate = threading.Event()

    def search(query, limit):
        searches.append(query)
        gate.wait(2)
        return []

    service = MetadataService(catalog, search)
    with ThreadPoolExecutor(max_workers=2) as pool:
        results = [pool.submit(service.album, "702") for _ in range(2)]
        threading.Timer(0.2, gate.set).start()
        assert all(r.result().albumId == "702" for r in results)
    assert len(searches) == 1
