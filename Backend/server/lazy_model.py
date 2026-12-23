"""Heavy models (torch, BERT, face nets) that load on first use and free their memory when idle.

The backend used to build every model at import: about 1.3 GB and 45 s before the first request,
for features (geofence scoring, face matching) that run a few times a day.
"""
import logging
import threading
import time
from typing import Callable, Generic, List, Optional, TypeVar

logger = logging.getLogger(__name__)

T = TypeVar("T")

_registry: List["LazyModel"] = []


class LazyModel(Generic[T]):
    def __init__(self, load: Callable[[], T], idle_s: float = 600, name: str = "model",
                 clock: Callable[[], float] = time.monotonic, stays: Callable[[], bool] = lambda: False):
        self._load = load
        self._idle_s = idle_s
        self._name = name
        self._clock = clock
        self._stays = stays
        self._lock = threading.Lock()
        self._value: Optional[T] = None
        self._used = 0.0
        _registry.append(self)

    @property
    def loaded(self) -> bool:
        return self._value is not None

    def get(self) -> T:
        """The model, loading it now if it is not in memory. A failed load is retried next time."""
        with self._lock:
            if self._value is None:
                started = self._clock()
                self._value = self._load()
                logger.info("Loaded %s in %.1f s", self._name, self._clock() - started)
            self._used = self._clock()
            return self._value

    def release_if_idle(self) -> bool:
        """Drops the model if nothing used it for the idle time, unless it [stays]. Returns whether it was dropped."""
        with self._lock:
            if self._value is None or self._clock() - self._used < self._idle_s or self._stays():
                return False
            self._value = None
        logger.info("Released %s after %.0f s idle", self._name, self._idle_s)
        return True


def release_idle_models() -> int:
    """Frees every idle model; the server calls this every minute."""
    released = sum(1 for m in list(_registry) if m.release_if_idle())
    if released:
        import gc
        gc.collect()
    return released
