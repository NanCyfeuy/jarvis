import math
import threading
import time
from collections import deque
from collections.abc import Callable


class SlidingWindowRateLimiter:
    def __init__(self, clock: Callable[[], float] | None = None) -> None:
        self._clock = clock or time.monotonic
        self._lock = threading.Lock()
        self._buckets: dict[str, deque[float]] = {}

    def check_and_record(
        self,
        key: str,
        *,
        limit: int,
        window_seconds: float = 60.0,
    ) -> tuple[bool, int]:
        if limit <= 0:
            return True, 0

        now = self._clock()
        cutoff = now - window_seconds

        with self._lock:
            stale_keys = [
                bucket_key
                for bucket_key, entries in self._buckets.items()
                if not entries or entries[-1] <= cutoff
            ]
            for stale_key in stale_keys:
                del self._buckets[stale_key]

            bucket = self._buckets.get(key)
            if bucket is not None:
                while bucket and bucket[0] <= cutoff:
                    bucket.popleft()
                if not bucket:
                    del self._buckets[key]
                    bucket = None

            if bucket is not None and len(bucket) >= limit:
                retry_after = max(1, math.ceil((bucket[0] + window_seconds) - now))
                return False, retry_after

            if bucket is None:
                bucket = deque()
                self._buckets[key] = bucket
            bucket.append(now)
            return True, 0
