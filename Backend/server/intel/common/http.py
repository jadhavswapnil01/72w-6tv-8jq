"""One shared httpx client per event loop.

The API runs one loop; Celery tasks call asyncio.run() per task, so a client created on one loop must never be
reused on another (httpx would fail with "Event loop is closed").
"""
from __future__ import annotations

import asyncio
import logging
import weakref

import httpx

# At INFO it writes every address into the log, with the keys, positions and ticket numbers in it.
logging.getLogger("httpx").setLevel(logging.WARNING)

# Identifies the app to open-data services (Nominatim, Overpass, Wikimedia ask for a real User-Agent).
USER_AGENT = "SaarthiTravelSafety/2.0 (travel safety app; contact via api.backendservice.online)"

_clients: "weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, httpx.AsyncClient]" = weakref.WeakKeyDictionary()


def client() -> httpx.AsyncClient:
    loop = asyncio.get_running_loop()
    c = _clients.get(loop)
    if c is None or c.is_closed:
        c = httpx.AsyncClient(
            timeout=httpx.Timeout(20.0, connect=8.0),
            headers={"User-Agent": USER_AGENT, "Accept-Language": "en-IN,en;q=0.8"},
            follow_redirects=True,
            limits=httpx.Limits(max_connections=40, max_keepalive_connections=10),
        )
        _clients[loop] = c
    return c
