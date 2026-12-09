from __future__ import annotations

import hashlib

from liveplayer_server.sync import account_key

from .conftest import API_KEY

PHONE = {"id": "phone-0001", "name": "iPhone", "platform": "ios"}
PC = {"id": "pc-000001", "name": "PC", "platform": "windows"}


def song(title: str, at: int, **extra) -> dict:
    return {"title": title, "artist": "Lazza", "updatedAt": at, **extra}


def sync(client, device=PHONE, since=0, account="Luca", **body) -> dict:
    res = client.post("/sync", json={"account": account, "device": device, "since": since, **body})
    assert res.status_code == 200, res.text
    return res.json()


def test_sync_requires_key(app):
    from fastapi.testclient import TestClient

    res = TestClient(app).post("/sync", json={"account": "Luca", "device": PHONE})
    assert res.status_code == 401


def test_account_names_are_case_and_space_insensitive():
    assert account_key("Luca") == account_key("  luca ") == account_key("LUCA")
    assert account_key("Luca") != account_key("Marco")


def test_songs_reach_the_other_device(client):
    first = sync(client, PHONE, songs={"aaaaaaaaaaa": song("CENERE", 100)})
    assert first["account"] == "Luca"
    assert first["rev"] == 1

    other = sync(client, PC, account="luca")
    assert set(other["songs"]) == {"aaaaaaaaaaa"}
    assert other["songs"]["aaaaaaaaaaa"]["title"] == "CENERE"
    assert [d["name"] for d in other["devices"]] == ["PC", "iPhone"]

    # Nothing new since the last revision.
    again = sync(client, PC, since=other["rev"])
    assert again["songs"] == {}


def test_last_writer_wins_and_tombstones(client):
    sync(client, PHONE, songs={"aaaaaaaaaaa": song("Cenere", 100)})
    # Older edit: ignored.
    sync(client, PC, songs={"aaaaaaaaaaa": song("Old", 50)})
    # Newer deletion: wins.
    state = sync(client, PC, songs={"aaaaaaaaaaa": song("Cenere", 200, deleted=True)})
    assert state["songs"]["aaaaaaaaaaa"]["deleted"] is True
    assert state["songs"]["aaaaaaaaaaa"]["updatedAt"] == 200
    # Downloaded again later: back.
    state = sync(client, PHONE, songs={"aaaaaaaaaaa": song("Cenere", 300)})
    assert state["songs"]["aaaaaaaaaaa"]["deleted"] is False


def test_accounts_are_separate(client):
    sync(client, PHONE, songs={"aaaaaaaaaaa": song("CENERE", 100)})
    assert sync(client, PC, account="Marco")["songs"] == {}


def test_playlists_and_search_history(client):
    sync(
        client,
        PHONE,
        playlists={"pl-0000001": {"name": "Mix", "songs": ["aaaaaaaaaaa", "bad"], "updatedAt": 10}},
        searchHistory={"items": ["lazza"], "updatedAt": 10},
    )
    state = sync(client, PC)
    assert state["playlists"]["pl-0000001"]["songs"] == ["aaaaaaaaaaa"]
    assert state["searchHistory"]["items"] == ["lazza"]

    # Older history from another device does not overwrite.
    sync(client, PC, searchHistory={"items": ["sfera"], "updatedAt": 5})
    assert sync(client, PHONE)["searchHistory"]["items"] == ["lazza"]


def test_unknown_revision_resets(client):
    sync(client, PHONE, songs={"aaaaaaaaaaa": song("CENERE", 100)})
    state = sync(client, PC, since=99)
    assert state["reset"] is True
    assert set(state["songs"]) == {"aaaaaaaaaaa"}


def test_invalid_account_name(client):
    res = client.post("/sync", json={"account": "   ", "device": PHONE})
    assert res.status_code == 422


def test_playlist_covers(client):
    data = b"\x89PNG fake picture"
    cover_id = hashlib.sha256(data).hexdigest()
    assert client.get(f"/sync/covers/{cover_id}").status_code == 404
    assert client.put(f"/sync/covers/{cover_id}", content=b"other").status_code == 422
    assert client.put(f"/sync/covers/{cover_id}", content=data).status_code == 204
    res = client.get(f"/sync/covers/{cover_id}")
    assert res.status_code == 200
    assert res.content == data


def test_data_survives_a_restart(app, tmp_path, source, catalog):
    from fastapi.testclient import TestClient

    from liveplayer_server.main import create_app

    client = TestClient(app, headers={"X-Api-Key": API_KEY})
    sync(client, PHONE, songs={"aaaaaaaaaaa": song("CENERE", 100)})
    restarted = TestClient(create_app(app.state.settings, source, catalog), headers={"X-Api-Key": API_KEY})
    assert set(sync(restarted, PC)["songs"]) == {"aaaaaaaaaaa"}


def test_other_albums_of_a_song_reach_the_other_device(client):
    links = [{"album": "Rockstar", "albumId": "2", "trackNumber": 4}]
    sync(client, PHONE, songs={"aaaaaaaaaaa": song("20 Collane", 100, otherAlbums=links)})
    sync(client, PHONE, songs={"bbbbbbbbbbb": song("Cupido", 100)})  # older app: none sent
    got = sync(client, PC)["songs"]
    [link] = got["aaaaaaaaaaa"]["otherAlbums"]
    assert (link["album"], link["albumId"], link["trackNumber"]) == ("Rockstar", "2", 4)
    assert got["bbbbbbbbbbb"].get("otherAlbums") is None


def test_likes_reach_the_other_device(client):
    sync(client, PHONE, songs={"aaaaaaaaaaa": song("CENERE", 100, liked=True, likedAt=90)})
    sync(client, PHONE, songs={"bbbbbbbbbbb": song("Cupido", 100)})  # older app: none sent
    got = sync(client, PC)["songs"]
    assert (got["aaaaaaaaaaa"]["liked"], got["aaaaaaaaaaa"]["likedAt"]) == (True, 90)
    assert got["bbbbbbbbbbb"].get("liked") is None


def test_plays_reach_the_other_device(client):
    play = {"id": "play-0001", "videoId": "aaaaaaaaaaa", "title": "CENERE", "artist": "Lazza",
            "playedAt": 1000, "listenedMs": 30000}
    first = sync(client, PHONE, plays=[play])
    other = sync(client, PC)
    assert [p["id"] for p in other["plays"]] == ["play-0001"]

    # Still playing: the time listened grows; a smaller one is ignored.
    sync(client, PHONE, since=first["rev"], plays=[{**play, "listenedMs": 90000}])
    sync(client, PHONE, plays=[{**play, "listenedMs": 10}])
    later = sync(client, PC, since=other["rev"])
    assert [p["listenedMs"] for p in later["plays"]] == [90000]
    assert sync(client, PC, since=later["rev"])["plays"] == []


def test_other_albums_keep_their_album_artist_and_credits_flag(client):
    """A linked edition travels whole: dropping its album artist made the
    other devices show the wrong name under the cover."""
    link = {
        "album": "Her Loss",
        "albumId": "77",
        "albumArtist": "Drake, 21 Savage",
        "trackNumber": 3,
        "year": 2022,
    }
    sync(
        client,
        PHONE,
        songs={"aaaaaaaaaaa": song("Rich Flex", 100, otherAlbums=[link], creditsResolved=True)},
    )
    item = sync(client, PC)["songs"]["aaaaaaaaaaa"]
    assert item["otherAlbums"] == [{**link, "artworkUrl": None}]
    assert item["creditsResolved"] is True


def test_credits_flag_defaults_to_unknown_for_older_apps(client):
    sync(client, PHONE, songs={"aaaaaaaaaaa": song("Cenere", 100)})
    assert sync(client, PC)["songs"]["aaaaaaaaaaa"]["creditsResolved"] is False
