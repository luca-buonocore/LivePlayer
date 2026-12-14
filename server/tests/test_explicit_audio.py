"""The album audio with all its words, and titles YouTube misreads ("-3")."""

import pytest

from liveplayer_server.catalog import (
    CatalogAlbum,
    CatalogTrack,
    MetadataService,
    best_youtube_match,
    explicit_album_audio,
    search_queries,
    with_explicit_audio,
)
from liveplayer_server.models import SearchResult
from liveplayer_server.titles import literal_query
from liveplayer_server.ytdl import UpstreamError, YtDlpSource
from liveplayer_server.ytmusic import parse_songs


def song(video_id, title, channel, seconds, explicit=True):
    return SearchResult(videoId=video_id, title=title, channel=channel, durationSec=seconds,
                        thumbnailUrl="t", official=True, topic=True, explicit=explicit)


def video(video_id, title, channel, seconds):
    return SearchResult(videoId=video_id, title=title, channel=channel, durationSec=seconds,
                        thumbnailUrl="t", official=True)


class OneAlbum:
    def __init__(self, *tracks: CatalogTrack) -> None:
        self.tracks = list(tracks)

    def album(self, album_id):
        return CatalogAlbum(album_id, "Disco", self.tracks[0].artist, 2024, None,
                            tracks=self.tracks)


def wanted(title, artist, seconds, explicit=True, guests=()):
    return CatalogTrack("1", title, artist, seconds, contributors=(artist, *guests),
                        credits_resolved=True, explicit=explicit)


def test_a_leading_minus_is_part_of_the_title():
    assert literal_query("Lazza -3 Marracash") == 'Lazza "-3" Marracash'
    assert literal_query("Lazza - Cenere") == "Lazza - Cenere"
    assert literal_query('Lazza "-3"') == 'Lazza "-3"'
    assert literal_query("Jay-Z") == "Jay-Z"


def test_every_search_takes_the_minus_as_text(monkeypatch):
    source, asked = YtDlpSource(), []
    monkeypatch.setattr(source, "_search", lambda q, n: asked.append(q) or [video("v", "x", "y", 1)])
    monkeypatch.setattr("liveplayer_server.ytdl.fetch_songs",
                        lambda q: asked.append(q) or [song("s", "x", "y", 1)])
    source.search("Lazza -3", 5)
    source.music_search("Lazza -3", 5)
    assert asked == ['Lazza "-3"', 'Lazza "-3"']


def test_the_brackets_are_looked_for_too():
    assert search_queries("-3 (PERDERE IL VOLO)") == ["-3", "-3 (PERDERE IL VOLO)"]
    assert search_queries("Umile (feat. Shiva)") == ["Umile"]
    assert search_queries("Cenere") == ["Cenere"]


def test_the_explicit_album_audio_is_preferred():
    clean = song("clean", "In The Bible", "Drake", 296, explicit=False)
    full = song("full", "In The Bible", "Drake", 296)
    asked = []
    service = MetadataService(OneAlbum(wanted("In The Bible", "Drake", 296)),
                              lambda q, n: asked.append(q) or [clean], lambda q, n: [clean, full])
    assert service.album("1").tracks[0].videoId == "full"
    assert asked == []  # one request is enough


def test_a_track_without_bad_words_is_looked_for_as_before():
    service = MetadataService(OneAlbum(wanted("Cenere", "Lazza", 209, explicit=False)),
                              lambda q, n: [video("video", "Lazza - Cenere", "Lazza", 209)],
                              lambda q, n: pytest.fail("not needed"))
    assert service.album("1").tracks[0].videoId == "video"


def test_the_video_is_used_when_there_is_no_sure_explicit_audio():
    others = [
        song("otherlen", "Mayday", "Shiva", 240),
        song("otherart", "Mayday", "Coez", 219),
        song("clean", "Mayday", "Shiva", 219, explicit=False),
    ]
    service = MetadataService(OneAlbum(wanted("Mayday", "Shiva", 219)),
                              lambda q, n: [video("video", "Shiva - Mayday", "Shiva", 219)],
                              lambda q, n: others)
    assert service.album("1").tracks[0].videoId == "video"


def test_another_version_is_told_by_the_brackets():
    songs = [song("opera", "-3 (PERDERE IL VOLO) (Opera)", "Lazza, Marracash", 179),
             song("album", "-3 (PERDERE IL VOLO)", "Lazza, Marracash", 180)]

    def pick(title):
        return explicit_album_audio(songs, title=title, artist="Lazza", duration_sec=179,
                                    guests=("Marracash",)).videoId

    assert pick("-3 (PERDERE IL VOLO)") == "album"
    assert pick("-3 (PERDERE IL VOLO) (Opera)") == "opera"


def test_someone_elses_song_is_not_taken():
    """"Je parle pas chinois" by Jul is not there: not "Parle pas Chinois"."""
    other = song("other", "Parle pas Chinois", "Ha l'Batard", 204)
    service = MetadataService(OneAlbum(wanted("Je parle pas chinois", "Jul", 190)),
                              lambda q, n: [], lambda q, n: [other])
    assert service.album("1").tracks[0].videoId is None


def test_a_failed_search_is_not_kept_as_not_found(tmp_path):
    down = [True]

    def search(query, limit):
        if down[0]:
            raise UpstreamError("no answer")
        return [video("video", "Shiva - Mayday", "Shiva", 219)]

    catalog = OneAlbum(wanted("Mayday", "Shiva", 219))
    service = MetadataService(catalog, search, lambda q, n: [], album_store=tmp_path)
    assert service.album("1").tracks[0].videoId is None
    assert list(tmp_path.iterdir()) == []
    down[0] = False
    assert service.album("1").tracks[0].videoId == "video"


def test_a_missing_track_is_looked_for_again_also_without_a_restart():
    now, found = [1000.0], []
    service = MetadataService(OneAlbum(wanted("Mayday", "Shiva", 219)),
                              lambda q, n: list(found), clock=lambda: now[0])
    assert service.album("1").tracks[0].videoId is None
    found.append(video("video", "Shiva - Mayday", "Shiva", 219))
    assert service.album("1").tracks[0].videoId is None  # the same day
    now[0] += 86401
    assert service.album("1").tracks[0].videoId == "video"


def test_searched_songs_become_the_explicit_audio():
    results = [video("v1", "Sfera Ebbasta - Victory Lap (Official Audio)", "Sfera Ebbasta", 211),
               video("v2", "Sfera Ebbasta - Victory Lap (Visual)", "Sfera Ebbasta", 212),
               video("v3", "Sfera Ebbasta - Cupido (Official Video)", "Sfera Ebbasta", 250)]
    songs = [song("full", "Victory Lap", "Sfera Ebbasta, Shiva, Geolier", 212),
             song("cupido", "Cupido (feat. Quavo)", "Sfera Ebbasta", 211)]
    assert [r.videoId for r in with_explicit_audio(results, songs)] == ["full", "v3"]
    assert with_explicit_audio(results, []) == results


def test_the_music_page_is_read():
    def column(*texts):
        return {"musicResponsiveListItemFlexColumnRenderer":
                {"text": {"runs": [{"text": t} for t in texts]}}}

    row = {
        "playlistItemData": {"videoId": "mrenzVduvE4"},
        "badges": [{"musicInlineBadgeRenderer": {"icon": {"iconType": "MUSIC_EXPLICIT_BADGE"}}}],
        "flexColumns": [
            column("Victory Lap"),
            column("Sfera Ebbasta", ", ", "Shiva", " & ", "Geolier", " • ", "PUROSANGUE",
                   " • ", "3:32"),
        ],
    }
    plain = {**row, "badges": []}
    data = {"contents": [{"musicResponsiveListItemRenderer": r} for r in (row, plain, {})]}
    first, second = parse_songs(data)
    assert (first.videoId, first.title, first.channel, first.durationSec, first.explicit) == (
        "mrenzVduvE4", "Victory Lap", "Sfera Ebbasta, Shiva, Geolier", 212, True)
    assert second.explicit is False
    assert parse_songs({}) == []


def test_the_album_audio_of_another_artist_is_not_taken():
    """What "Rien 100 Rien" by Jul, gone from YouTube, was filled with."""
    other = song("other", "Tokyo", "Owl City", 212, explicit=None)
    service = MetadataService(OneAlbum(wanted("Tokyo", "Jul", 211)), lambda q, n: [other])
    assert service.album("1").tracks[0].videoId is None
    # The guest's own channel is fine.
    joint = song("joint", "Pas de love", "TK", 217, explicit=None)
    service = MetadataService(OneAlbum(wanted("Pas de love", "Jul", 217, guests=("TK",))),
                              lambda q, n: [joint])
    assert service.album("1").tracks[0].videoId == "joint"


def test_a_title_one_letter_away_is_another_song():
    songs = [song("volare", "Volare", "Tedua", 152)]
    wanted_song = {"title": "Volgare (feat. Lazza)", "artist": "Tedua", "duration_sec": 148}
    assert explicit_album_audio(songs, **wanted_song) is None


def test_a_clean_video_is_the_last_choice():
    clean = video("clean", "Drillionaire - Upper ft. thasup & Shiva (Clean Version)",
                  "Drillionaire", 198)
    full = video("full", "Drillionaire - Upper ft. thasup & Shiva", "Fan", 196)
    wanted_song = {"title": "UPPER", "artist": "Drillionaire", "duration_sec": 198,
                   "guests": ("thasup", "Shiva")}
    assert best_youtube_match([clean, full], **wanted_song).videoId == "full"
    assert best_youtube_match([clean], **wanted_song).videoId == "clean"
