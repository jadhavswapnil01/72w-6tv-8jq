"""Offline chat trust (spec section 8): the server's signing key, identity certificates and sealed group keys.

A phone pins the authority's public key once; afterwards every certificate and sealed key it meets over Bluetooth
can be checked with no network at all.
"""
from __future__ import annotations

import base64
import json
import os
import time

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from ..db import MeshAuthority

_key: Ed25519PrivateKey | None = None


def b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


async def signing_key(db: AsyncSession) -> Ed25519PrivateKey:
    """The authority key, made on first use and kept in the database (never leaves the server)."""
    global _key
    if _key is not None:
        return _key
    row = await db.get(MeshAuthority, 1)
    if row is None:
        row = MeshAuthority(id=1, seed=os.urandom(32), created_at=int(time.time() * 1000))
        db.add(row)
        try:
            await db.commit()
        except IntegrityError:
            await db.rollback()
            row = await db.get(MeshAuthority, 1)
    _key = Ed25519PrivateKey.from_private_bytes(bytes(row.seed))
    return _key


async def public_b64(db: AsyncSession) -> str:
    k = await signing_key(db)
    return b64(k.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw))


async def certificate(db: AsyncSession, ident) -> dict | None:
    """`{"u", "x", "e", "t", "s"}`: the person's keys, when they were set, and the authority's signature over
    `saarthi-cert-v1|u|x|e|t`. None until the phone has published both keys."""
    if not ident.x25519_pub or not ident.ed25519_pub:
        return None
    t = int(ident.keys_at or ident.created_at)
    msg = f"saarthi-cert-v1|{ident.tourist_id}|{ident.x25519_pub}|{ident.ed25519_pub}|{t}".encode()
    sig = (await signing_key(db)).sign(msg)
    return {"u": ident.tourist_id, "x": ident.x25519_pub, "e": ident.ed25519_pub, "t": t, "s": b64(sig)}


async def sealed_group_key(db: AsyncSession, group_id: str, version: int, key: bytes, member_ids: list[str],
                           to_id: str, to_x25519_b64: str) -> dict:
    """The group's current key sealed to one member (X25519 + HKDF-SHA256 + AES-GCM), with the member list, signed
    by the authority over `saarthi-gk-v1|g|v|to|eph|ct`. Any phone may carry it; only that member can open it."""
    eph = X25519PrivateKey.generate()
    shared = eph.exchange(X25519PublicKey.from_public_bytes(base64.b64decode(to_x25519_b64)))
    eph_pub = eph.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    aes = HKDF(algorithm=hashes.SHA256(), length=32, salt=eph_pub, info=b"saarthi-gk-v1").derive(shared)
    nonce = os.urandom(12)
    plain = json.dumps({"g": group_id, "v": version, "k": b64(key), "m": sorted(member_ids)},
                       separators=(",", ":")).encode()
    ct = nonce + AESGCM(aes).encrypt(nonce, plain, f"{group_id}|{version}|{to_id}".encode())
    msg = f"saarthi-gk-v1|{group_id}|{version}|{to_id}|{b64(eph_pub)}|{b64(ct)}".encode()
    sig = (await signing_key(db)).sign(msg)
    return {"g": group_id, "v": version, "to": to_id, "eph": b64(eph_pub), "ct": b64(ct), "s": b64(sig)}
