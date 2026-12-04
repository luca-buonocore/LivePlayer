"""Two editions of an album with the same title, one with a guest:
"Bancomat" (Rockstar) and "Bancomat" feat. Tinie Tempah (International)."""

from liveplayer_server.catalog import best_youtube_match
from liveplayer_server.models import SearchResult


def _r(video_id: str, title: str, duration: int, official: bool = True) -> SearchResult:
    return SearchResult(
        videoId=video_id,
        title=title,
        channel="Sfera Ebbasta",
        durationSec=duration,
        thumbnailUrl="https://i.ytimg.com/vi/x/hqdefault.jpg",
        official=official,
    )


RESULTS = [
    _r("solo", "Sfera Ebbasta - Bancomat", 188),
    _r("feat", "Sfera Ebbasta - Bancomat feat. Tinie Tempah", 178),
]


def _pick(guests, duration):
    match = best_youtube_match(
        RESULTS, title="Bancomat", artist="Sfera Ebbasta", duration_sec=duration, guests=guests
    )
    return match.videoId if match else None


def test_guest_wanted_picks_the_version_with_the_guest() -> None:
    assert _pick(("Tinie Tempah",), 178) == "feat"


def test_no_guest_picks_the_solo_version() -> None:
    assert _pick((), 188) == "solo"


def test_guest_unnamed_in_the_title_matches_by_exact_length() -> None:
    results = [_r("solo", "Bancomat", 188), _r("other", "Bancomat (Audio)", 178)]
    match = best_youtube_match(
        results,
        title="Bancomat",
        artist="Sfera Ebbasta",
        duration_sec=178,
        guests=("Tinie Tempah",),
    )
    assert match is not None and match.videoId == "other"
