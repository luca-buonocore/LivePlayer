"""The audio of a song swapped for its right version, the song untouched."""

import json


OLD, NEW = "KcVD5iiRBb0", "qFzIFVJ_Yz4"


def _write(app, text: str) -> None:
    folder = app.state.settings.sync_dir
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "audio_replacements.json").write_text(text, "utf-8")


def test_none_without_a_list(client):
    assert client.get("/audio-replacements").json() == {}


def test_the_replacement_is_listed_and_downloaded(app, client, source):
    _write(app, json.dumps({OLD: {"with": NEW, "title": "In The Bible"}}))
    assert client.get("/audio-replacements").json() == {OLD: NEW}
    assert client.get(f"/download/{OLD}").status_code == 200
    assert app.state.cache.audio_path(NEW) is not None
    assert app.state.cache.audio_path(OLD) is None


def test_a_broken_list_changes_nothing(app, client):
    for text in ("not json", "[]", json.dumps({OLD: {"with": "../x"}}), json.dumps({OLD: 3})):
        _write(app, text)
        assert client.get("/audio-replacements").json() == {}
    assert client.get(f"/download/{OLD}").status_code == 200
