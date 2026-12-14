"""Favourite artists and their new releases (no network)."""

from __future__ import annotations

from datetime import date, timedelta
from urllib.parse import quote

from liveplayer_server.catalog import CatalogAlbum, DeezerClient, MetadataService
from liveplayer_server.favorites import RECHECK_SECONDS, Favorites
from liveplayer_server.models import AlbumSummary, ArtistSummary

TODAY = date(2026, 12, 14)


def release(album_id: str, name: str = "Nuovo") -> AlbumSummary:
    return AlbumSummary(
        albumId=album_id, name=name, artist="Lazza", year=2026, artworkUrl=None, trackCount=1
    )


class Clock:
    now = 0.0

    def __call__(self) -> float:
        return self.now


def make(tmp_path, found, calls=None, clock=None):
    def releases(artist_id, since):
        if calls is not None:
            calls.append((artist_id, since))
        result = found[artist_id]
        if isinstance(result, Exception):
            raise result
        return result

    return Favorites(tmp_path, releases, today=lambda: TODAY, clock=clock or Clock())


LAZZA = ArtistSummary(artistId="1", name="Lazza", pictureUrl=None)
SFERA = ArtistSummary(artistId="2", name="Sfera Ebbasta", pictureUrl=None)


def test_favorites_are_kept_per_account(tmp_path):
    favorites = make(tmp_path, {})
    favorites.add("Luca", LAZZA)
    favorites.add("luca", SFERA)
    assert [a.name for a in make(tmp_path, {}).artists("LUCA")] == ["Lazza", "Sfera Ebbasta"]
    assert favorites.artists("Anna") == []
    favorites.remove("Luca", "1")
    assert [a.name for a in favorites.artists("Luca")] == ["Sfera Ebbasta"]


def test_a_release_is_listed_until_it_is_answered(tmp_path):
    calls = []
    # A joint release comes from both artists: asked about once.
    favorites = make(tmp_path, {"1": [release("10")], "2": [release("10"), release("11")]}, calls)
    favorites.add("Luca", LAZZA)
    favorites.add("Luca", SFERA)
    assert [r.albumId for r in favorites.new_releases("Luca")] == ["10", "11"]
    assert calls[0] == ("1", TODAY - timedelta(days=14))
    favorites.answer("Luca", "10")
    assert [r.albumId for r in favorites.new_releases("Luca")] == ["11"]


def test_the_catalog_is_not_asked_every_time_and_may_fail(tmp_path):
    calls, clock = [], Clock()
    found = {"1": [release("10")], "2": OSError("down")}
    favorites = make(tmp_path, found, calls, clock)
    favorites.add("Luca", LAZZA)
    favorites.new_releases("Luca")
    favorites.new_releases("Luca")
    assert len(calls) == 1
    favorites.add("Luca", SFERA)  # fails: the others are still there
    assert [r.albumId for r in favorites.new_releases("Luca")] == ["10"]
    clock.now += RECHECK_SECONDS + 1
    found["1"] = OSError("down too")
    assert [r.albumId for r in favorites.new_releases("Luca")] == ["10"]


def test_only_the_artists_own_releases_already_out(monkeypatch):
    out = (date.today() - timedelta(days=2)).isoformat()
    soon = (date.today() + timedelta(days=2)).isoformat()

    def item(id_, day, kind="single", fans=0):
        return {"id": id_, "title": f"T{id_}", "release_date": day, "record_type": kind, "fans": fans}

    def detail(id_, artist, label, role="Main"):
        return {
            "id": id_, "label": label, "artist": {"id": artist, "name": f"A{artist}"},
            "contributors": [{"id": 1, "name": "A1", "role": role}],
        }  # fmt: skip

    answers = {
        "artist/1/albums": {
            "data": [
                item(10, out), item(11, soon), item(12, "2019-01-01", "album", 9000),
                item(13, out), item(14, out), item(15, out, "compile"), item(16, out),
            ]
        },
        "album/10": detail(10, 1, "Island"),
        "album/12": detail(12, 1, "Island Records"),
        "album/13": detail(13, 5, "Island", role="Featured"),  # only a guest
        "album/14": detail(14, 1, "Sconosciuta Discos"),  # a homonym
        "album/16": detail(16, 5, "Island"),  # with another artist
    }
    client = DeezerClient()
    monkeypatch.setattr(client, "_get", lambda path, params=None: answers.get(path, {}))
    found = client.releases_since("1", date.today() - timedelta(days=14))
    assert [a.id for a in found] == ["10", "16"]


def test_the_artist_page_shows_a_new_release():
    class Catalog:
        albums = [CatalogAlbum("1", "Vecchio", "Lazza", 2020, None, "album", main_artist_id="7")]

        def artist_albums(self, artist_id):
            return self.albums

        def releases_since(self, artist_id, since):
            return self.albums[:1]

    catalog = Catalog()
    service = MetadataService(catalog, lambda q, n: [])
    assert [a.name for a in service.artist_albums("7")] == ["Vecchio"]
    new = CatalogAlbum("2", "Nuovo", "Lazza", 2026, None, "single", main_artist_id="7")
    catalog.albums = [new, *catalog.albums]
    assert [a.name for a in service.releases_since("7", TODAY)] == ["Nuovo"]
    assert [a.name for a in service.artist_albums("7")] == ["Nuovo", "Vecchio"]


def test_endpoints(client):
    me = {"X-LP-Account": quote("Nicolò")}
    assert client.get("/favorites/artists").status_code == 422  # whose?
    artist = {"artistId": "1", "name": "Lazza", "pictureUrl": None}
    assert client.put("/favorites/artists/1", json=artist, headers=me).status_code == 204
    assert [a["name"] for a in client.get("/favorites/artists", headers=me).json()] == ["Lazza"]
    assert client.get("/favorites/releases", headers=me).status_code == 200
    assert client.put("/favorites/releases/10/answered", headers=me).status_code == 204
    assert client.delete("/favorites/artists/1", headers=me).status_code == 204
    assert client.get("/favorites/artists", headers=me).json() == []
