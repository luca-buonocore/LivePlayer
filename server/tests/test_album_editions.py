from liveplayer_server.catalog import CatalogAlbum, merge_editions, relevant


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
