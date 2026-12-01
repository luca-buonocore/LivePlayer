"""Remembers recent search results for a few minutes.

A search on YouTube takes about a second; the same search again (another
device, the history, going back and forth in the app) is answered at once.
Only successful results are kept, and only for a short time, so new
releases still show up quickly.
"""

from __future__ import annotations

import threading
import time
from collections import OrderedDict
from collections.abc import Callable
from typing import TypeVar

T = TypeVar("T")


def normalize_query(query: str) -> str:
    """Same key for "Sfera  Ebbasta" and "sfera ebbasta"."""
    return " ".join(query.casefold().split())


class SearchCache:
    def __init__(
        self,
        ttl_seconds: float = 600,
        max_entries: int = 300,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self.ttl_seconds = ttl_seconds
        self.max_entries = max_entries
        self._clock = clock
        self._entries: OrderedDict[tuple[str, str, int], tuple[float, object]] = OrderedDict()
        self._lock = threading.Lock()

    def get_or_compute(self, kind: str, query: str, limit: int, compute: Callable[[], T]) -> T:
        """The cached result of [compute] for this search, computing it if
        missing or expired. Errors are not cached."""
        key = (kind, normalize_query(query), limit)
        now = self._clock()
        with self._lock:
            hit = self._entries.get(key)
            if hit is not None and now - hit[0] < self.ttl_seconds:
                self._entries.move_to_end(key)
                return hit[1]  # type: ignore[return-value]
        value = compute()  # outside the lock: searches run in parallel
        with self._lock:
            self._entries[key] = (self._clock(), value)
            self._entries.move_to_end(key)
            while len(self._entries) > self.max_entries:
                self._entries.popitem(last=False)
        return value

    def clear(self) -> None:
        with self._lock:
            self._entries.clear()
