from pathlib import Path

from liveplayer_server.back_cover import BackCovers


def _fake(answers: dict[str, object], calls: list[str]):
    def fetch(url: str):
        calls.append(url)
        for prefix, answer in answers.items():
            if prefix in url:
                return answer
        return None

    return fetch


GROUPS = {
    "release-groups": [
        {"id": "rg-demo", "title": "Dark Side (demos)", "score": 95},
        {"id": "rg1", "title": "The Dark Side of the Moon", "score": 100},
    ]
}
RELEASES = {
    "releases": [
        {"id": "cd", "status": "Official", "media": [{"format": "CD"}], "cover-art-archive": {"back": True}},
        {"id": "lp", "status": "Official", "date": "1973", "media": [{"format": '12" Vinyl'}], "cover-art-archive": {"back": True}},
    ]
}
ART = {"images": [{"types": ["Front"], "image": "front.jpg"}, {"types": ["Back"], "image": "b.jpg", "thumbnails": {"1200": "b-1200.jpg"}}]}


def test_finds_the_back_of_a_vinyl_edition_and_keeps_it(tmp_path: Path) -> None:
    calls: list[str] = []
    fetch = _fake({"release-group?": GROUPS, "release?release-group=rg1": RELEASES, "/release/lp": ART}, calls)
    backs = BackCovers(tmp_path / "b.json", fetch, pause=0)
    assert backs.find("Pink Floyd", "The Dark Side of the Moon") == "b-1200.jpg"
    assert not any("/release/cd" in c for c in calls)  # a CD back is another picture
    n = len(calls)
    again = BackCovers(tmp_path / "b.json", fetch, pause=0)  # after a restart
    assert again.find("pink floyd", "THE DARK SIDE OF THE MOON") == "b-1200.jpg"
    assert len(calls) == n


def test_no_vinyl_back_is_none_and_not_asked_again_soon(tmp_path: Path) -> None:
    calls: list[str] = []
    releases = {"releases": [RELEASES["releases"][0]]}
    fetch = _fake({"release-group?": {"release-groups": [{"id": "rg1", "title": "Rockstar", "score": 100}]}, "release?release-group=": releases}, calls)
    backs = BackCovers(tmp_path / "b.json", fetch, pause=0)
    assert backs.find("Sfera Ebbasta", "Rockstar") is None
    n = len(calls)
    assert backs.find("Sfera Ebbasta", "Rockstar") is None
    assert len(calls) == n


def test_errors_are_not_remembered(tmp_path: Path) -> None:
    def broken(url: str):
        raise OSError("offline")

    backs = BackCovers(tmp_path / "b.json", broken, pause=0)
    assert backs.find("A", "B") is None
    assert not (tmp_path / "b.json").exists()


def test_a_cd_back_when_no_vinyl_has_one(tmp_path: Path) -> None:
    calls: list[str] = []
    releases = {"releases": [RELEASES["releases"][0]]}  # only the CD
    fetch = _fake(
        {
            "release-group?": {"release-groups": [{"id": "rg1", "title": "Her Loss", "score": 100}]},
            "release?release-group=": releases,
            "/release/cd": ART,
        },
        calls,
    )
    backs = BackCovers(tmp_path / "b.json", fetch, pause=0)
    assert backs.find("Drake, 21 Savage", "Her Loss") == "b-1200.jpg"
    assert 'artist%3A%22Drake%22' in calls[0]  # the first artist of a joint album


def test_busy_musicbrainz_is_asked_again(tmp_path: Path) -> None:
    import urllib.error

    calls: list[str] = []
    answers = {"release-group?": GROUPS, "release?release-group=rg1": RELEASES, "/release/lp": ART}
    busy = [True]

    def fetch(url: str):
        calls.append(url)
        if busy[0]:
            busy[0] = False
            raise urllib.error.HTTPError(url, 503, "Service Temporarily Unavailable", None, None)
        return _fake(answers, [])(url)

    backs = BackCovers(tmp_path / "b.json", fetch, pause=0)
    assert backs.find("Pink Floyd", "The Dark Side of the Moon") == "b-1200.jpg"
