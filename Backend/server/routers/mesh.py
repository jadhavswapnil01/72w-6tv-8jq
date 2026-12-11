"""Saarthi BLE mesh endpoints: device keys, group peers and the relay uplink (design D3/D8)."""
import base64
import binascii
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..async_db import get_async_db
from ..db import GroupMember, Tourist, TouristGroup
from ..mesh import authority, service
from ..redis_client import redis_pubsub
from .auth import get_current_user

router = APIRouter(prefix="/mesh", tags=["Saarthi Mesh"])

MAX_PACKETS = 64


class IdentityResponse(BaseModel):
    mesh_id: int
    mesh_key: str
    release_key: str
    x25519_pub: Optional[str] = None
    ed25519_pub: Optional[str] = None
    cert: Optional[dict] = None
    authority: Optional[str] = None


class IdentityUpdate(BaseModel):
    x25519_pub: str = Field(..., min_length=40, max_length=64, description="base64 X25519 public key")
    ed25519_pub: Optional[str] = Field(None, min_length=40, max_length=64, description="base64 Ed25519 public key")


class RelayRequest(BaseModel):
    packets: List[str] = Field(..., min_length=1, max_length=MAX_PACKETS, description="base64 mesh frames")
    relay_lat: Optional[float] = Field(None, ge=-90, le=90)
    relay_lon: Optional[float] = Field(None, ge=-180, le=180)


async def _identity_json(db, ident) -> dict:
    return {"mesh_id": ident.mesh_id, "mesh_key": service.b64(ident.mesh_key),
            "release_key": service.b64(ident.release_key), "x25519_pub": ident.x25519_pub,
            "ed25519_pub": ident.ed25519_pub, "cert": await authority.certificate(db, ident),
            "authority": await authority.public_b64(db)}


def _key32(value: str, name: str) -> None:
    try:
        if len(base64.b64decode(value, validate=True)) != 32:
            raise ValueError
    except (binascii.Error, ValueError):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, f"{name} must be 32 bytes, base64")


@router.get("/authority")
async def get_authority(db: AsyncSession = Depends(get_async_db)):
    """The public key that signs identity certificates and sealed group keys (pinned by the app)."""
    return {"ed25519_pub": await authority.public_b64(db)}


@router.get("/identity", response_model=IdentityResponse)
async def get_identity(current_user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    """This device owner's mesh id and keys (created on first call)."""
    return await _identity_json(db, await service.ensure_identity(db, current_user.id))


@router.put("/identity", response_model=IdentityResponse)
async def put_identity(body: IdentityUpdate, current_user: Tourist = Depends(get_current_user),
                       db: AsyncSession = Depends(get_async_db)):
    _key32(body.x25519_pub, "x25519_pub")
    if body.ed25519_pub is not None:
        _key32(body.ed25519_pub, "ed25519_pub")
    ident = await service.ensure_identity(db, current_user.id)
    changed = ident.x25519_pub != body.x25519_pub or (
        body.ed25519_pub is not None and ident.ed25519_pub != body.ed25519_pub)
    if not changed:
        return await _identity_json(db, ident)
    ident.x25519_pub = body.x25519_pub
    if body.ed25519_pub is not None:
        ident.ed25519_pub = body.ed25519_pub
    ident.keys_at = service.now_ms()  # the certificate's time: a newer one replaces older ones on other phones
    await db.commit()
    # Notify group peers so their chat/mesh keys refresh with the new X25519 public key.
    my_gids = (await db.execute(select(GroupMember.group_id).where(GroupMember.tourist_id == current_user.id))).scalars().all()
    if my_gids:
        peer_ids = set((await db.execute(
            select(GroupMember.tourist_id).where(GroupMember.group_id.in_(my_gids))
        )).scalars().all())
        for pid in peer_ids:
            if pid != current_user.id:
                await redis_pubsub.publish(f"tourist:{pid}", {"event": "group_updated", "data": {"group_id": my_gids[0]}})
    return await _identity_json(db, ident)


@router.get("/peers")
async def get_peers(current_user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    """Groups of the current user with each member's mesh id/key and the group chat key."""
    group_ids = (await db.execute(select(GroupMember.group_id).where(
        GroupMember.tourist_id == current_user.id))).scalars().all()
    groups = []
    for gid in group_ids:
        group = await db.get(TouristGroup, gid)
        if not group:
            continue
        key = await service.ensure_group_key(db, gid)
        member_ids = (await db.execute(select(GroupMember.tourist_id).where(GroupMember.group_id == gid))).scalars().all()
        members = []
        bundles = []
        for mid in member_ids:
            ident = await service.ensure_identity(db, mid)
            # After a rotation: the new key sealed to every member, for phones to carry to whoever was offline.
            if (key.version or 1) > 1 and ident.x25519_pub:
                bundles.append(await authority.sealed_group_key(
                    db, gid, key.version, bytes(key.key), list(member_ids), mid, ident.x25519_pub))
            if mid == current_user.id:
                continue
            members.append({"tourist_id": mid, "name": await service.display_name(await db.get(Tourist, mid)),
                            "mesh_id": ident.mesh_id, "mesh_key": service.b64(ident.mesh_key),
                            "x25519_pub": ident.x25519_pub, "cert": await authority.certificate(db, ident)})
        older = [{"version": h["v"], "key": service.b64(bytes.fromhex(h["key"]))} for h in (key.history or [])]
        groups.append({"group_id": gid, "name": group.name, "group_key": service.b64(key.key),
                       "key_version": key.version, "key_rotated_at": key.rotated_at,
                       "older_keys": older, "key_bundles": bundles,
                       "member_ids": list(member_ids), "members": members})
    return {"groups": groups, "authority": await authority.public_b64(db)}


@router.post("/relay")
async def relay(body: RelayRequest, current_user: Tourist = Depends(get_current_user),
                db: AsyncSession = Depends(get_async_db)):
    """Upload mesh frames heard nearby. Each record is answered with a status and, when known,
    a STOP frame (ACK / CANCEL_ACK) for the relaying phone to broadcast back into the mesh."""
    packets = []
    for p in body.packets:
        try:
            packets.append(base64.b64decode(p, validate=True))
        except (binascii.Error, ValueError):
            packets.append(b"")
    results = await service.process_relay(db, current_user.id, packets, body.relay_lat, body.relay_lon)
    return {"results": results}
