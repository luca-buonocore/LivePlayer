from liveplayer_server.catalog import (
    CatalogAlbum,
    merge_editions,
    one_video_per_track,
    relevant,
)
from liveplayer_server.models import AlbumTrack


def _album(id: str, title: str, tracks: int, artist: str = "Sfera Ebbasta") -> CatalogAlbum:
    return CatalogAlbum(
        id=id, title=title, artist=artist, year=None, artwork_url=None, track_count=tracks
    )


def test_copies_with_the_same_name_are_listed_once_the_most_complete() -> None:
    albums = [
        _album("1", "Famoso", 17),
        _album("2", "Famoso", 14),
        _album("3", "FAMOSO", 15),
        _album("4", "Rockstar", 11),
        _album("5", "Rockstar (International Version)", 13),
        _album("6", "Rockstar (Popstar Edition)", 7),
        _album("7", "SIRIO", 26, artist="Lazza"),
        _album("8", "SIRIO (Concertos)", 8, artist="Lazza"),
        _album("9", "Famoso", 12, artist="Someone Else"),
    ]
    assert [a.id for a in merge_editions(albums)] == ["1", "4", "5", "6", "7", "8", "9"]


def test_unrelated_results_are_dropped_unless_nothing_is_left() -> None:
    albums = [_album("1", "Famoso", 17), _album("2", "Random Hits", 10, artist="DJ X")]
    assert [a.id for a in relevant(albums, "famoso sfera", lambda a: f"{a.title} {a.artist}")] == [
        "1"
    ]
    # A typo: nothing shares a word, keep what the catalog found.
    assert len(relevant(albums, "famsoo", lambda a: a.title)) == 2


def test_artists_with_the_same_name_are_listed_once() -> None:
    from liveplayer_server.catalog import CatalogArtist, one_per_name

    artists = [
        CatalogArtist("1", "Sfera Ebbasta", None, 3, 120),
        CatalogArtist("2", "Lazza", None, 9, 900000),
        CatalogArtist("3", "SFERA EBBASTA", None, 48, 2000000),
    ]
    assert [a.id for a in one_per_name(artists)] == ["3", "2"]


def _track(number: int, title: str, youtube_title: str | None, video_id: str | None) -> AlbumTrack:
    return AlbumTrack(
        trackNumber=number,
        title=title,
        artist="Sfera Ebbasta",
        durationSec=180,
        videoId=video_id,
        youtubeTitle=youtube_title,
    )


def test_two_tracks_never_share_one_youtube_video() -> None:
    # "Piove 2" has no upload of its own: its search landed on "Piove".
    tracks = [
        _track(1, "Piove", "Sfera Ebbasta - Piove", "piove000001"),
        _track(2, "Piove 2", "Sfera Ebbasta - Piove", "piove000001"),
        _track(3, "Bancomat", "Sfera Ebbasta - Bancomat", "banco000001"),
    ]
    kept = one_video_per_track(tracks)
    assert [t.videoId for t in kept] == ["piove000001", None, "banco000001"]
    assert kept[1].youtubeTitle is None


def test_the_video_stays_on_the_track_whose_title_it_is() -> None:
    tracks = [
        _track(1, "Tran Tran", "Sfera Ebbasta - Bancomat", "banco000001"),
        _track(2, "Bancomat", "Sfera Ebbasta - Bancomat", "banco000001"),
    ]
    assert [t.videoId for t in one_video_per_track(tracks)] == [None, "banco000001"]


def test_tracks_without_a_match_are_left_alone() -> None:
    tracks = [_track(1, "Introvabile", None, None), _track(2, "Altra", None, None)]
    assert [t.videoId for t in one_video_per_track(tracks)] == [None, None]
