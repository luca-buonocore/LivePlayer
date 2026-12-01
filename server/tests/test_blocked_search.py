from liveplayer_server.models import SearchResult
from liveplayer_server.titles import mentions_all, soften_query
from liveplayer_server.ytdl import YtDlpSource


def _result(video_id: str, title: str) -> SearchResult:
    return SearchResult(
        videoId=video_id, title=title, channel="Channel", durationSec=180, thumbnailUrl=""
    )


def test_soften_query() -> None:
    assert soften_query("tha supreme fuck 3x") == ("tha supreme 3x", ["fuck"])
    assert soften_query("Tha Supreme F*CK 3x") == ("Tha Supreme 3x", ["fck"])
    assert soften_query("sfera ebbasta") is None  # nothing to remove
    assert soften_query("fuck") is None  # nothing would be left


def test_mentions_all() -> None:
    assert mentions_all("Tha Supreme - Fuck 3x [Lyrics]", ["fuck"])
    assert mentions_all("F*CK 3X", ["fck"])
    assert not mentions_all("Jim Legxacy x Dave - 3x", ["fuck"])
    assert not mentions_all("Fuckin' problems", ["fuck"])  # whole words only


def test_empty_answer_is_retried_without_the_blocked_word(monkeypatch) -> None:
    source = YtDlpSource()
    asked = []

    def fake_search(query: str, limit: int) -> list[SearchResult]:
        asked.append(query)
        if "fuck" in query:
            return []  # what YouTube does
        return [
            _result("aaaaaaaaaaa", "Jim Legxacy x Dave - 3x"),
            _result("bbbbbbbbbbb", "Tha Supreme - Fuck 3x [Lyrics]"),
            _result("ccccccccccc", "fuck 3x"),
        ]

    monkeypatch.setattr(source, "_search", fake_search)
    monkeypatch.setattr(source, "music_search", lambda q, n: [])
    results = source.search("tha supreme fuck 3x", 2)
    assert asked == ["tha supreme fuck 3x", "tha supreme 3x"]
    assert [r.videoId for r in results] == ["bbbbbbbbbbb", "ccccccccccc"]


def test_normal_searches_are_not_retried(monkeypatch) -> None:
    source = YtDlpSource()
    asked = []
    monkeypatch.setattr(source, "_search", lambda q, n: asked.append(q) or [])
    monkeypatch.setattr(source, "music_search", lambda q, n: [])
    assert source.search("sfera ebbasta", 5) == []
    assert asked == ["sfera ebbasta"]


def test_the_artists_own_upload_beats_a_fan_lyric_video() -> None:
    from liveplayer_server.catalog import best_youtube_match

    def r(video_id: str, title: str, channel: str, seconds: int) -> SearchResult:
        return SearchResult(
            videoId=video_id, title=title, channel=channel, durationSec=seconds, thumbnailUrl=""
        )

    results = [
        r("lyrics00000", "Tha Supreme - Fuck 3x [Lyrics]", "Veek Lyrics", 161),
        r("official000", "fuck 3x", "tha Supreme", 162),
    ]
    match = best_youtube_match(results, title="fuck 3x", artist="tha Supreme", duration_sec=161)
    assert match is not None and match.videoId == "official000"


def test_a_remix_is_not_matched_to_the_original() -> None:
    from liveplayer_server.catalog import best_youtube_match

    def r(video_id: str, title: str, channel: str, seconds: int) -> SearchResult:
        return SearchResult(
            videoId=video_id, title=title, channel=channel, durationSec=seconds, thumbnailUrl=""
        )

    results = [
        r("original000", "Sfera Ebbasta - Serpenti A Sonagli (Visual)", "Sfera Ebbasta", 194),
        r("remix000000", "SERPENTI A SONAGLI RMX FEAT LACRIM POPSTAR EDITION", "GIMMY", 184),
    ]
    remix = best_youtube_match(
        results, title="Serpenti A Sonagli (RMX)", artist="Sfera Ebbasta", duration_sec=184
    )
    assert remix is not None and remix.videoId == "remix000000"
    # The original still gets the original.
    original = best_youtube_match(
        results, title="Serpenti A Sonagli", artist="Sfera Ebbasta", duration_sec=194
    )
    assert original is not None and original.videoId == "original000"


def test_the_youtube_query_keeps_the_version() -> None:
    from liveplayer_server.catalog import search_query

    assert search_query("Serpenti A Sonagli (RMX)") == "Serpenti A Sonagli rmx"
    assert search_query("Cupido (feat. Quavo)") == "Cupido"
    assert search_query("Tran Tran (Live)") == "Tran Tran live"


def test_youtube_music_answers_when_youtube_does_not(monkeypatch) -> None:
    source = YtDlpSource()
    monkeypatch.setattr(source, "_search", lambda q, n: [])  # "XNX": filtered
    monkeypatch.setattr(
        source, "music_search", lambda q, n: [_result("JnBcrXAgQnA", "XNX (RMX)")]
    )
    assert [r.title for r in source.search("Sfera Ebbasta XNX rmx", 6)] == ["XNX (RMX)"]


def test_a_similar_title_by_someone_else_is_not_a_match() -> None:
    from liveplayer_server.catalog import best_youtube_match

    results = [
        SearchResult(videoId="otherxxxxxx", title="Fuck the Ex (Radio Edit)", channel="DJ Someone",
                     durationSec=160, thumbnailUrl=""),
    ]
    assert best_youtube_match(results, title="fuck 3x", artist="tha Supreme", duration_sec=161) is None


def test_the_topic_upload_is_preferred() -> None:
    from liveplayer_server.catalog import best_youtube_match

    results = [
        SearchResult(videoId="officialvid", title="fuck 3x", channel="tha Supreme",
                     durationSec=162, thumbnailUrl="", official=True),
        SearchResult(videoId="topicvideo0", title="fuck 3x", channel="thaSupreme",
                     durationSec=162, thumbnailUrl="", official=True, topic=True),
    ]
    match = best_youtube_match(results, title="fuck 3x", artist="tha Supreme", duration_sec=161)
    assert match is not None and match.videoId == "topicvideo0"


def _video(video_id: str, title: str, channel: str, seconds: int) -> SearchResult:
    return SearchResult(
        videoId=video_id, title=title, channel=channel, durationSec=seconds, thumbnailUrl=""
    )


def test_artist_x_title_and_unbracketed_guests_match() -> None:
    from liveplayer_server.catalog import best_youtube_match

    official = _video("a", "Rondo X KILLY DEMON feat. Russ Million, Gazo (Official Visual Video)",
                      "Rondodasosa", 165)
    lyrics = _video("b", "Rondodasosa X KILLY DEMON (TESTO)", "CASHFLOW", 166)
    match = best_youtube_match([lyrics, official], title="KILLY DEMON (feat. Gazo, Russ Millions)",
                               artist="Rondodasosa", duration_sec=165)
    assert match is official


def test_speed_up_is_not_the_original() -> None:
    from liveplayer_server.catalog import best_youtube_match

    fast = _video("a", "Rondodasosa - Fashion Nova (Speed Up)", "Kororia", 142)
    real = _video("b", "Rondo X FASHION NOVA (Official Visual Video)", "Rondodasosa", 150)
    match = best_youtube_match([fast, real], title="FASHION NOVA", artist="Rondodasosa",
                               duration_sec=142)
    assert match is real
