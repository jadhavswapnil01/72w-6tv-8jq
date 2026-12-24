"""Encrypts what the database holds about a person. The key is made from MASTER_KEY for one purpose only, and what is sealed is tied to
its row ([where]): it cannot be read in another one, nor by whoever has only the database or a backup of it.

A purpose never changes once something is sealed under it: what is there could not be opened any more."""
from __future__ import annotations

import binascii
import json
import os
import zlib
from functools import lru_cache
from typing import Any

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

KEPT, ME, TRIPS, MONEY = "saarthi kept 1", "saarthi me 1", "saarthi trips 1", "saarthi money 1"


@lru_cache(maxsize=8)
def _cipher(purpose: str) -> AESGCM:
    master = binascii.unhexlify(os.environ["MASTER_KEY"])
    return AESGCM(HKDF(algorithm=hashes.SHA256(), length=32, salt=None, info=purpose.encode()).derive(master))


def seal(purpose: str, said: bytes, where: str) -> bytes:
    nonce = os.urandom(12)
    return nonce + _cipher(purpose).encrypt(nonce, said, where.encode())


def unseal(purpose: str, sealed: bytes, where: str) -> bytes:
    return _cipher(purpose).decrypt(sealed[:12], sealed[12:], where.encode())


def seal_json(purpose: str, data: Any, where: str) -> bytes:
    return seal(purpose, json.dumps(data, ensure_ascii=False, separators=(",", ":"), default=str).encode(), where)


def unseal_json(purpose: str, sealed: bytes, where: str) -> Any:
    return json.loads(unseal(purpose, sealed, where))


def pack(purpose: str, written: bytes, where: str) -> bytes:
    """The same for something long: made smaller first."""
    return seal(purpose, zlib.compress(written), where)


def unpack(purpose: str, sealed: bytes, where: str) -> bytes:
    return zlib.decompress(unseal(purpose, sealed, where))
