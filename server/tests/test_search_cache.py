from liveplayer_server.search_cache import SearchCache, normalize_query


class Clock:
    def __init__(self) -> None:
        self.now = 0.0

    def __call__(self) -> float:
        return self.now


def test_same_search_is_answered_from_memory() -> None:
    cache = SearchCache(ttl_seconds=600, clock=Clock())
    calls = []

    def search() -> list[str]:
        calls.append(1)
        return ["a", "b"]

    assert cache.get_or_compute("songs", "Sfera  Ebbasta", 20, search) == ["a", "b"]
    assert cache.get_or_compute("songs", "sfera ebbasta ", 20, search) == ["a", "b"]
    assert len(calls) == 1
    # Another kind or limit is another search.
    cache.get_or_compute("albums", "sfera ebbasta", 20, search)
    cache.get_or_compute("songs", "sfera ebbasta", 10, search)
    assert len(calls) == 3


def test_results_expire() -> None:
    clock = Clock()
    cache = SearchCache(ttl_seconds=600, clock=clock)
    results = iter([["old"], ["new"]])
    assert cache.get_or_compute("songs", "anna", 20, lambda: next(results)) == ["old"]
    clock.now = 601
    assert cache.get_or_compute("songs", "anna", 20, lambda: next(results)) == ["new"]


def test_errors_are_not_remembered() -> None:
    cache = SearchCache(clock=Clock())

    def failing() -> list[str]:
        raise RuntimeError("youtube down")

    try:
        cache.get_or_compute("songs", "anna", 20, failing)
    except RuntimeError:
        pass
    assert cache.get_or_compute("songs", "anna", 20, lambda: ["ok"]) == ["ok"]


def test_oldest_searches_are_dropped_when_full() -> None:
    cache = SearchCache(max_entries=2, clock=Clock())
    calls = []
    for q in ["a", "b", "c", "a"]:
        cache.get_or_compute("songs", q, 20, lambda q=q: calls.append(q) or [q])
    assert calls == ["a", "b", "c", "a"]  # "a" was dropped to make room for "c"


def test_normalize_query() -> None:
    assert normalize_query("  Lazza   CENERE ") == "lazza cenere"
