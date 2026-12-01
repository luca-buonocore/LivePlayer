"""Songs from verified or "Topic" channels only, unless asked otherwise."""

from liveplayer_server.ytdl import search_entry_to_result


def _entry(channel, verified=None, title="fuck 3x", duration=180):
    return {"id": "abcdefghijk", "title": title, "channel": channel,
            "channel_is_verified": verified, "duration": duration}


def test_verified_and_topic_channels_are_official():
    assert search_entry_to_result(_entry("tha Supreme", True)).official
    topic = search_entry_to_result(_entry("thaSupreme - Topic"))
    assert topic.official and topic.channel == "thaSupreme"
    assert not search_entry_to_result(_entry("Veek Lyrics")).official


def test_official_search_keeps_only_official_results(client):
    r = client.get("/search", params={"q": "tha supreme", "limit": 5, "official": "true"})
    assert r.status_code == 200
    results = r.json()
    assert len(results) == 5  # looked further to find enough
    assert all(x["official"] for x in results)


def test_plain_search_still_returns_every_channel(client):
    results = client.get("/search", params={"q": "tha supreme", "limit": 5}).json()
    assert [x["official"] for x in results] == [True, False, False, True, False]


def test_reactions_and_long_videos_of_verified_channels_are_not_official():
    def official(title, duration=180):
        return search_entry_to_result(_entry("Arcade Boyz", True, title, duration)).official

    assert not official("SFERA EBBASTA - X2VR | REACTION  #ArcadeBoyz")
    assert not official("Analizzo i Beat dell'Album X2VR di Sfera Ebbasta")
    assert not official("Sfera Ebbasta - X2VR", duration=1933)  # half an hour
    assert not official("PARODIA SFERA EBBASTA ROCKSTAR ALBUM - iPantellas")
    assert official("Sfera Ebbasta - X2VR (Visual)")


def test_official_search_when_youtube_leaves_out_the_channels():
    from liveplayer_server.models import SearchResult
    from liveplayer_server.ytdl import search_official

    def result(i, channel="", official=False):
        return SearchResult(videoId=f"vid{i:08d}", title=f"song {i}", channel=channel,
                            durationSec=180, thumbnailUrl="t", official=official)

    answers = [[result(1), result(2)], [result(1, "Artist", True), result(2, "Fan")]]
    calls = []

    def search(query, limit):
        calls.append(limit)
        return answers[len(calls) - 1]

    # First answer without channels: asked again, then filtered.
    assert [r.videoId for r in search_official(search, "q", 10)] == ["vid00000001"]
    assert calls == [20, 20]

    # Never any channel: everything, rather than nothing.
    assert len(search_official(lambda q, n: [result(1), result(2)], "q", 10)) == 2
