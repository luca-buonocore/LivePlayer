import pytest

from liveplayer_server.titles import clean_artist, clean_title


@pytest.mark.parametrize(
    ("raw", "artist", "expected"),
    [
        ("Moonlight (Official Audio)", "Sfera Ebbasta", "Moonlight"),
        ("Sfera Ebbasta - Moonlight (Official Video)", "Sfera Ebbasta", "Moonlight"),
        ("Moonlight [Official Music Video]", "", "Moonlight"),
        ("Moonlight | Official Visualizer", "", "Moonlight"),
        ("Bello Figo (Lyrics) (HD)", "", "Bello Figo"),
        ("Canzone (Videoclip Ufficiale 2024)", "", "Canzone"),
        ("Canzone (con testo)", "", "Canzone"),
        # meaningful parts are kept
        ("Moonlight (feat. Guè)", "", "Moonlight (feat. Guè)"),
        ("Song (Remix) [Official Audio]", "", "Song (Remix)"),
        ("Song (Live at San Siro)", "", "Song (Live at San Siro)"),
        ("Song (Acoustic Version)", "", "Song (Acoustic Version)"),
        ("Song (prod. Charlie Charles)", "", "Song (prod. Charlie Charles)"),
        # a dash that is not "Artist - Title" is left alone
        ("Hey - Ho", "Sfera Ebbasta", "Hey - Ho"),
        # never empty
        ("(Official Video)", "", "(Official Video)"),
    ],
)
def test_clean_title(raw: str, artist: str, expected: str) -> None:
    assert clean_title(raw, artist) == expected


def test_clean_artist() -> None:
    assert clean_artist("Sfera Ebbasta - Topic") == "Sfera Ebbasta"
    assert clean_artist("SferaEbbastaVEVO") == "SferaEbbasta"
    assert clean_artist("Queen Official") == "Queen"
