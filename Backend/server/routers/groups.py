# server/routers/groups.py
# --- FULL REPLACEMENT ---

import os
import time
import uuid
import secrets
import string
from typing import List, Dict, Any, Optional
from pathlib import Path

from fastapi import APIRouter, Depends, File, Header, HTTPException, Response, UploadFile, status
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, validator
from sqlalchemy.orm import Session, joinedload

from ..db import (
    Tourist, TouristGroup, GroupMember, GroupInvite,
    GroupRole, GroupVisibility
)
from .auth import get_current_user
from ..chat import service as chat
from ..mesh import service as mesh_service
from ..redis_client import redis_pubsub
import logging
from ..async_db import get_async_db
from sqlalchemy import func, select, and_
from sqlalchemy.ext.asyncio import AsyncSession

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/groups", tags=["Tourist Groups"])

# --- Pydantic Models ---
class CreateGroupRequest(BaseModel):
    name: str = Field(..., min_length=1, max_length=255)
    visibility: str = Field("INVITE_ONLY", description="PRIVATE or INVITE_ONLY")
    settings: Optional[Dict[str, Any]] = Field(default_factory=lambda: {
        "proximity_alert_meters": 50,
        "auto_share_sos": True,
        "location_sharing_enabled": True
    })

    @validator('visibility')
    def validate_visibility(cls, v):
        if v not in [e.value for e in GroupVisibility]:
            raise ValueError("Visibility must be PRIVATE or INVITE_ONLY")
        return v

class UpdateGroupRequest(BaseModel):
    name: Optional[str] = Field(None, min_length=1, max_length=255)
    settings: Optional[Dict[str, Any]] = Field(None)
    expires_at: Optional[int] = Field(None)


class RoleChangeRequest(BaseModel):
    role: str = Field(..., pattern="^(ADMIN|MEMBER)$")


class TransferOwnershipRequest(BaseModel):
    new_owner_id: str = Field(..., min_length=1, max_length=64)

class GroupMemberResponse(BaseModel):
    tourist_id: str
    name: str
    role: str
    joined_at: int
    is_me: bool

class GroupResponse(BaseModel):
    group_id: str
    name: str
    owner_id: str
    owner_name: str
    visibility: str
    member_count: int
    settings: Dict[str, Any]
    created_at: int
    expires_at: Optional[int]
    my_role: str
    photo_version: Optional[int] = None

class InviteResponse(BaseModel):
    invite_token: str
    group_name: str
    issued_by: str
    expires_at: int

class AcceptInviteRequest(BaseModel):
    invite_token: str = Field(..., min_length=8, max_length=32)

# --- Helper Functions ---
def generate_invite_token() -> str:
    """Generate a secure invite token"""
    return ''.join(secrets.choice(string.ascii_letters + string.digits) for _ in range(12))

def generate_group_id() -> str:
    """Generate a unique group ID"""
    return f"grp-{uuid.uuid4().hex[:12]}"

async def get_decrypted_user_name(user: Tourist) -> str:
    """Helper to safely decrypt a user's name for responses."""
    if not user:
        return "Unknown User"
    try:
        from ..crypto_utils import unwrap_dek, decrypt_json
        import json
        import binascii

        master_key_hex = os.getenv("MASTER_KEY")
        if not master_key_hex:
            return "User" # Fallback

        master_key = binascii.unhexlify(master_key_hex)
        wrapped_dek = json.loads(user.profile_dek_wrapped)
        dek = await run_in_threadpool(unwrap_dek,wrapped_dek, master_key)
        encrypted_profile = json.loads(user.encrypted_profile)
        profile_data = await run_in_threadpool(decrypt_json,encrypted_profile, dek)
        return profile_data.get("name", "Unknown User")
    except Exception as e:
        logger.error(f"Failed to decrypt user name for {user.id}: {e}")
        return "User" # Fallback

# --- API Endpoints ---
@router.post("", response_model=GroupResponse, status_code=status.HTTP_201_CREATED)
async def create_group(
    request: CreateGroupRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Create a new tourist group. The creator is automatically the owner and an admin.
    """
    current_time = int(time.time() * 1000)
    group_id = generate_group_id()

    group = TouristGroup(
        id=group_id,
        name=request.name,
        owner_id=current_user.id,
        visibility=GroupVisibility(request.visibility),
        settings=request.settings,
        created_at=current_time
    )
    db.add(group)

    membership = GroupMember(
        group_id=group_id,
        tourist_id=current_user.id,
        role=GroupRole.ADMIN,
        joined_at=current_time
    )
    db.add(membership)
    await db.commit()
    await db.refresh(group)

    logger.info(f"Group '{group.name}' ({group_id}) created by {current_user.id}")

    return GroupResponse(
        group_id=group.id,
        name=group.name,
        owner_id=group.owner_id,
        owner_name=await get_decrypted_user_name(current_user),
        visibility=group.visibility.value,
        member_count=1,
        settings=group.settings or {},
        created_at=group.created_at,
        expires_at=group.expires_at,
        my_role=GroupRole.ADMIN.value
    )

@router.get("/me", response_model=List[GroupResponse])
async def get_my_groups(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get all groups the current user is a member of.
    """
    result = await db.execute(
                        select(GroupMember).options(
        joinedload(GroupMember.group).joinedload(TouristGroup.owner)
    ).where(GroupMember.tourist_id == current_user.id)

			)
    memberships = result.scalars().all()
    
    response_groups = []
    for membership in memberships:
        group = membership.group
        if not group: continue
        member_count = (
            await db.execute(
                select(func.count(GroupMember.tourist_id))
                .where(GroupMember.group_id == group.id)
            )
        ).scalar_one()
        
        response_groups.append(GroupResponse(
            group_id=group.id,
            name=group.name,
            owner_id=group.owner_id,
            owner_name= await get_decrypted_user_name(group.owner),
            visibility=group.visibility.value,
            member_count=member_count,
            settings=group.settings or {},
            created_at=group.created_at,
            expires_at=group.expires_at,
            my_role=membership.role.value,
            photo_version=group.photo_version,
        ))
    return response_groups

@router.get("/{group_id}/members", response_model=List[GroupMemberResponse])
async def get_group_members(
    group_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get members of a group. You must be a member to view other members.
    """
    result = await db.execute(
                        select(GroupMember).filter_by(group_id=group_id, tourist_id=current_user.id)

			)
    if not result.scalars().first():
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="You are not a member of this group")
    result = await db.execute(
                        select(GroupMember).options(joinedload(GroupMember.tourist)).where(GroupMember.group_id == group_id)

			)

    members = result.scalars().all()
    
    return [
        GroupMemberResponse(
            tourist_id=member.tourist_id,
            name= await get_decrypted_user_name(member.tourist),
            role=member.role.value,
            joined_at=member.joined_at,
            is_me=member.tourist_id == current_user.id
        ) for member in members
    ]

@router.post("/{group_id}/invites", response_model=InviteResponse)
async def create_invite(
    group_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Generate an invite token for a group. Only admins can create invites.
    """
    result = await db.execute(
                        select(GroupMember).filter_by(group_id=group_id, tourist_id=current_user.id, role=GroupRole.ADMIN)

			)
    membership = result.scalars().first()
    if not membership:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only group admins can create invites.")

    # Load the group explicitly: lazy relationship access (membership.group) raises
    # MissingGreenlet under AsyncSession.
    group = (await db.execute(select(TouristGroup).where(TouristGroup.id == group_id))).scalars().first()
    if not group:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Group not found.")
    group_name = group.name

    invite_token = generate_invite_token()
    # while result.scalars()(GroupInvite).where(GroupInvite.invite_token == invite_token).first():
    #     invite_token = generate_invite_token()
        
    current_time = int(time.time() * 1000)
    expires_at = current_time + (7 * 24 * 60 * 60 * 1000) # 7 days

    invite = GroupInvite(
        id=f"inv-{uuid.uuid4().hex[:12]}",
        group_id=group_id,
        invite_token=invite_token,
        issued_by_id=current_user.id,
        created_at=current_time,
        expires_at=expires_at
    )
    db.add(invite)
    await db.commit()

    return InviteResponse(
        invite_token=invite_token,
        group_name=group_name,
        issued_by= await get_decrypted_user_name(current_user),
        expires_at=expires_at
    )
    
@router.post("/invites/accept")
async def accept_invite(
    request: AcceptInviteRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Accept a group invitation using an invite token.
    """
    current_time = int(time.time() * 1000)
    result = await db.execute(
                        select(GroupInvite).where(GroupInvite.invite_token == request.invite_token)

			)
    invite = result.scalars().first()

    if not invite or invite.used_at or current_time > invite.expires_at:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invite token is invalid, expired, or has already been used.")

    group = (await db.execute(select(TouristGroup).where(TouristGroup.id == invite.group_id))).scalars().first()
    if not group:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="This group no longer exists.")
    group_name = group.name

    result = await db.execute(
                        select(GroupMember).filter_by(group_id=invite.group_id, tourist_id=current_user.id)

			)
    if result.scalars().first():
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="You are already a member of this group.")

    membership = GroupMember(
        group_id=invite.group_id,
        tourist_id=current_user.id,
        role=GroupRole.MEMBER,
        joined_at=current_time
    )
    db.add(membership)
    
    invite.used_at = current_time
    invite.used_by_id = current_user.id
    
    await db.commit()
    logger.info(f"User {current_user.id} joined group {invite.group_id} via invite.")
    await chat.group_changed(db, group)

    return {
        "success": True,
        "group_id": invite.group_id,
        "group_name": group_name,
        "message": f"Successfully joined group '{group_name}'"
    }

@router.delete("/{group_id}/leave")
async def leave_group(
    group_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Leave a group. The owner cannot leave; they must delete the group.
    Returns 200 OK with success message on successful leave.
    """
    result = await db.execute(
                        select(TouristGroup).filter_by(id=group_id)

			)
    group = result.scalars().first()
    if not group:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Group not found.")

    if group.owner_id == current_user.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, 
            detail="Group owner cannot leave. Delete the group instead."
        )
    result = await db.execute(
                        select(GroupMember).filter_by(
        group_id=group_id, 
        tourist_id=current_user.id
    )

			)
    membership = result.scalars().first()
    
    if not membership:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, 
            detail="You are not a member of this group."
        )

    await db.delete(membership)
    await db.commit()
    logger.info(f"User {current_user.id} left group {group_id}")
    await mesh_service.rotate_group_key(db, group_id)
    await chat.note(db, group_id, current_user.id, f"{await get_decrypted_user_name(current_user)} left the group")
    await chat.group_changed(db, group)
    
    # Return proper JSON response instead of bare dict
    return JSONResponse(
        status_code=200,
        content={
            "success": True, 
            "message": "Successfully left the group.",
            "group_id": group_id
        }
    )

@router.put("/{group_id}")
async def update_group(
    group_id: str,
    request: UpdateGroupRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Update group settings. Only admins can update.
    """
    try:
        # Check if user is admin
        result = await db.execute(
                        select(GroupMember).where(
                            and_(GroupMember.group_id == group_id,
            GroupMember.tourist_id == current_user.id,
            GroupMember.role == GroupRole.ADMIN
        )
            )

			)
        membership = result.scalars().first()
        
        if not membership:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Only group admins can update settings"
            )
        
        group = (await db.execute(select(TouristGroup).where(TouristGroup.id == group_id))).scalars().first()
        if not group:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Group not found.")
        
        # Update name if provided
        renamed = request.name is not None and request.name != group.name
        if request.name is not None:
            group.name = request.name
        
        # Update settings if provided
        if request.settings is not None:
            current_settings = dict(group.settings or {})
            current_settings.update(request.settings)
            group.settings = current_settings

        # Update expiry if explicitly provided (including null to clear)
        if "expires_at" in request.__fields_set__:
            group.expires_at = request.expires_at

        await db.commit()
        await db.refresh(group)

        logger.info(f"Group {group_id} updated by {current_user.id}")
        if renamed:
            await chat.note(db, group.id, current_user.id,
                            f'{await get_decrypted_user_name(current_user)} renamed the group to "{group.name}"')
            await chat.group_changed(db, group)

        return {
            "success": True,
            "message": "Group updated successfully",
            "group_id": group.id,
            "name": group.name,
            "settings": group.settings,
            "expires_at": group.expires_at,
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Failed to update group: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to update group: {str(e)}"
        )

@router.delete("/{group_id}")
async def delete_group(
    group_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Delete a group. Only the owner can perform this action.
    """
    result = await db.execute(
                        select(TouristGroup).filter_by(id=group_id, owner_id=current_user.id)

			)
    group = result.scalars().first()
    
    if not group:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Group not found or you are not the owner."
        )

    member_ids = (await db.execute(
        select(GroupMember.tourist_id).where(GroupMember.group_id == group_id)
    )).scalars().all()

    await db.delete(group) # Cascading delete will handle members and invites
    (PHOTO_DIR / f"{group_id}.jpg").unlink(missing_ok=True)
    await db.commit()
    logger.info(f"Group {group_id} deleted by owner {current_user.id}")

    for mid in member_ids:
        if mid != current_user.id:
            await redis_pubsub.publish(f"tourist:{mid}", {"event": "group_updated", "data": {"group_id": group_id}})

    return {"success": True, "message": f"Group '{group.name}' has been deleted."}


@router.delete("/{group_id}/members/{tourist_id}")
async def remove_group_member(
    group_id: str,
    tourist_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Remove a member from the group. Admins can remove regular members; only the owner can remove admins."""
    actor = await _membership(db, group_id, current_user.id)
    if actor.role != GroupRole.ADMIN:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only group admins can remove members.")

    group = await db.get(TouristGroup, group_id)
    if not group:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Group not found.")

    if tourist_id == current_user.id:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Use the leave endpoint to leave the group.")
    if tourist_id == group.owner_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="The group owner cannot be removed.")

    target = (await db.execute(
        select(GroupMember).where(and_(GroupMember.group_id == group_id, GroupMember.tourist_id == tourist_id))
    )).scalars().first()
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Member not found in this group.")
    if target.role == GroupRole.ADMIN and group.owner_id != current_user.id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only the group owner can remove an admin.")

    target_user = await db.get(Tourist, tourist_id)
    target_name = await get_decrypted_user_name(target_user) if target_user else "a member"
    actor_name = await get_decrypted_user_name(current_user)

    await db.delete(target)
    await db.commit()
    await mesh_service.rotate_group_key(db, group_id)
    await chat.note(db, group_id, current_user.id, f"{actor_name} removed {target_name} from the group")
    await chat.group_changed(db, group)
    # Notify the removed user's phone without photo_version so it purges the group immediately.
    await redis_pubsub.publish(f"tourist:{tourist_id}", {"event": "group_updated", "data": {"group_id": group_id}})
    return {"success": True, "message": "Member removed."}


@router.put("/{group_id}/members/{tourist_id}/role")
async def set_group_member_role(
    group_id: str,
    tourist_id: str,
    request: RoleChangeRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Promote or demote a group member. Only the group owner can change roles."""
    group = await db.get(TouristGroup, group_id)
    if not group:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Group not found.")
    if group.owner_id != current_user.id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only the group owner can change member roles.")
    if tourist_id == group.owner_id:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Cannot change the group owner's role.")

    target = (await db.execute(
        select(GroupMember).where(and_(GroupMember.group_id == group_id, GroupMember.tourist_id == tourist_id))
    )).scalars().first()
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Member not found in this group.")

    target.role = GroupRole(request.role)
    await db.commit()

    target_user = await db.get(Tourist, tourist_id)
    target_name = await get_decrypted_user_name(target_user) if target_user else "a member"
    actor_name = await get_decrypted_user_name(current_user)
    action = "made" if request.role == GroupRole.ADMIN.value else "removed"
    suffix = "an admin" if request.role == GroupRole.ADMIN.value else "as admin"
    await chat.note(db, group_id, current_user.id, f"{actor_name} {action} {target_name} {suffix}")
    await chat.group_changed(db, group)
    return {"success": True, "tourist_id": tourist_id, "role": target.role.value}


@router.post("/{group_id}/transfer-ownership")
async def transfer_group_ownership(
    group_id: str,
    request: TransferOwnershipRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Transfer group ownership to another member. Only the current owner can do this."""
    group = await db.get(TouristGroup, group_id)
    if not group:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Group not found.")
    if group.owner_id != current_user.id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only the group owner can transfer ownership.")
    if request.new_owner_id == current_user.id:
        return {"success": True, "owner_id": group.owner_id}

    target = (await db.execute(
        select(GroupMember).where(and_(GroupMember.group_id == group_id, GroupMember.tourist_id == request.new_owner_id))
    )).scalars().first()
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="New owner must be a member of this group.")

    target.role = GroupRole.ADMIN
    group.owner_id = request.new_owner_id
    await db.commit()

    new_owner = await db.get(Tourist, request.new_owner_id)
    new_owner_name = await get_decrypted_user_name(new_owner) if new_owner else "a member"
    actor_name = await get_decrypted_user_name(current_user)
    await chat.note(db, group_id, current_user.id, f"{actor_name} transferred group ownership to {new_owner_name}")
    await chat.group_changed(db, group)
    return {"success": True, "owner_id": group.owner_id}


# --- Group photo ---
PHOTO_DIR = Path(os.getenv("GROUP_PHOTO_DIR", "/app/storage/group_photos"))
PHOTO_MAX_BYTES = 8 * 1024 * 1024
PHOTO_SIDE = 512


async def _membership(db: AsyncSession, group_id: str, user_id: str) -> GroupMember:
    m = (await db.execute(select(GroupMember).where(and_(
        GroupMember.group_id == group_id, GroupMember.tourist_id == user_id)))).scalars().first()
    if m is None:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Not in this group")
    return m


def _square_jpeg(data: bytes) -> bytes:
    """The photo as a square JPEG at most PHOTO_SIDE wide, re-encoded so nothing else in the file
    (such as where it was taken) is kept."""
    import io
    from PIL import Image, ImageOps
    with Image.open(io.BytesIO(data)) as img:
        img = ImageOps.exif_transpose(img).convert("RGB")
        side = min(img.size)
        left, top = (img.width - side) // 2, (img.height - side) // 2
        img = img.crop((left, top, left + side, top + side))
        if side > PHOTO_SIDE:
            img = img.resize((PHOTO_SIDE, PHOTO_SIDE), Image.LANCZOS)
        out = io.BytesIO()
        img.save(out, "JPEG", quality=85, optimize=True)
        return out.getvalue()


@router.post("/{group_id}/photo")
async def set_group_photo(group_id: str, photo: UploadFile = File(...),
                          current_user: Tourist = Depends(get_current_user),
                          db: AsyncSession = Depends(get_async_db)):
    """Sets the group's photo (admins). Members see a note in the group chat saying who changed it."""
    if (await _membership(db, group_id, current_user.id)).role != GroupRole.ADMIN:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Only group admins can change the photo")
    data = await photo.read(PHOTO_MAX_BYTES + 1)
    if len(data) > PHOTO_MAX_BYTES:
        raise HTTPException(status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, "The photo is too large")
    try:
        jpeg = await run_in_threadpool(_square_jpeg, data)
    except Exception:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "That file is not a photo")
    group = await db.get(TouristGroup, group_id)
    if group is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Group not found")
    PHOTO_DIR.mkdir(parents=True, exist_ok=True)
    tmp = PHOTO_DIR / f"{group_id}.tmp"
    tmp.write_bytes(jpeg)
    tmp.replace(PHOTO_DIR / f"{group_id}.jpg")
    group.photo_version = int(time.time() * 1000)
    group.photo_by = current_user.id
    await db.commit()
    await chat.note(db, group_id, current_user.id, f"{await get_decrypted_user_name(current_user)} changed the group photo")
    await chat.group_changed(db, group)
    return {"photo_version": group.photo_version}


@router.get("/{group_id}/photo")
async def get_group_photo(group_id: str, if_none_match: Optional[str] = Header(None),
                          current_user: Tourist = Depends(get_current_user),
                          db: AsyncSession = Depends(get_async_db)):
    """The group's photo, for its members. A phone that has this version gets 304 and no bytes."""
    await _membership(db, group_id, current_user.id)
    group = await db.get(TouristGroup, group_id)
    path = PHOTO_DIR / f"{group_id}.jpg"
    if group is None or group.photo_version is None or not path.exists():
        raise HTTPException(status.HTTP_404_NOT_FOUND, "No group photo")
    etag = f'"{group.photo_version}"'
    headers = {"ETag": etag, "Cache-Control": "private, max-age=86400"}
    if if_none_match == etag:
        return Response(status_code=status.HTTP_304_NOT_MODIFIED, headers=headers)
    return Response(content=path.read_bytes(), media_type="image/jpeg", headers=headers)


@router.delete("/{group_id}/photo")
async def remove_group_photo(group_id: str, current_user: Tourist = Depends(get_current_user),
                             db: AsyncSession = Depends(get_async_db)):
    """Removes the group's photo (admins), with a note in the group chat."""
    if (await _membership(db, group_id, current_user.id)).role != GroupRole.ADMIN:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Only group admins can change the photo")
    group = await db.get(TouristGroup, group_id)
    if group is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Group not found")
    if group.photo_version is None:
        return {"photo_version": None}
    (PHOTO_DIR / f"{group_id}.jpg").unlink(missing_ok=True)
    group.photo_version = None
    group.photo_by = current_user.id
    await db.commit()
    await chat.note(db, group_id, current_user.id, f"{await get_decrypted_user_name(current_user)} removed the group photo")
    await chat.group_changed(db, group)
    return {"photo_version": None}



@router.get("/{group_id}/live")
async def group_live_shares(
    group_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Members sharing their live location with this group right now, each with their latest position.
    Only sessions shared with this group count; a member who is not sharing never appears."""
    from ..db import LiveShareSession, LocationSample, SessionStatus

    member = (
        await db.execute(
            select(GroupMember.tourist_id).where(
                GroupMember.group_id == group_id, GroupMember.tourist_id == current_user.id
            )
        )
    ).first()
    if member is None:
        raise HTTPException(status_code=403, detail="You are not a member of this group")

    now_ms = int(time.time() * 1000)
    member_ids = (
        await db.execute(select(GroupMember.tourist_id).where(GroupMember.group_id == group_id))
    ).scalars().all()
    sessions = (
        await db.execute(
            select(LiveShareSession).where(
                LiveShareSession.tourist_id.in_(member_ids),
                LiveShareSession.status == SessionStatus.ACTIVE,
            )
        )
    ).scalars().all()

    out = []
    for s in sessions:
        shared = s.shared_with or {}
        if group_id not in (shared.get("groups") or []):
            continue
        ends_at = shared.get("ends_at")
        if isinstance(ends_at, (int, float)) and ends_at < now_ms:
            continue  # the sharer's phone has already stopped
        last = (
            await db.execute(
                select(LocationSample)
                .where(LocationSample.live_session_id == s.id)
                .order_by(LocationSample.timestamp.desc())
                .limit(1)
            )
        ).scalars().first()
        if last is None and shared.get("checkin"):
            # A missed check-in whose phone was sharing another session: its newest point is where they were.
            last = (
                await db.execute(
                    select(LocationSample)
                    .where(LocationSample.tourist_id == s.tourist_id,
                           LocationSample.timestamp > (s.start_ts or 0) - 3_600_000)
                    .order_by(LocationSample.timestamp.desc())
                    .limit(1)
                )
            ).scalars().first()
        who_row = (await db.execute(select(Tourist).where(Tourist.id == s.tourist_id))).scalars().first()
        who = await get_decrypted_user_name(who_row) if who_row else None
        out.append({
            "tourist_id": s.tourist_id,
            "name": who,
            "session_id": s.id,
            "started_at": s.start_ts,
            "ends_at": ends_at,
            "lat": last.lat if last else None,
            "lon": last.lon if last else None,
            "accuracy": last.accuracy if last else None,
            "timestamp": last.timestamp if last else None,
            # Set when this is a check-in the member missed: the map says so and shows the deadline.
            "checkin": {k: shared["checkin"].get(k) for k in ("deadline", "note", "state", "ride", "live")}
            if isinstance(shared.get("checkin"), dict) else None,
        })
    return {"group_id": group_id, "sharing": out}
