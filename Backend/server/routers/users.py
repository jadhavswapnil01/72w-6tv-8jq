# server/routers/users.py
import logging
import time
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import and_, delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..async_db import get_async_db
from ..db import Tourist, UserBlock, UserReport
from .auth import get_current_user

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/users", tags=["User Safety"])


class ReportUserRequest(BaseModel):
    reason: str = Field(..., min_length=1, max_length=1000)
    conversation_id: Optional[str] = Field(None, max_length=64)


@router.get("/me/blocks")
async def list_blocked_users(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    rows = (
        await db.execute(
            select(UserBlock.blocked_id).where(UserBlock.blocker_id == current_user.id)
        )
    ).scalars().all()
    return {"blocked_ids": list(rows)}


@router.post("/{tourist_id}/block")
async def block_user(
    tourist_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    if tourist_id == current_user.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="You cannot block yourself.",
        )

    target = await db.get(Tourist, tourist_id)
    if not target:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="User not found.",
        )

    existing = (
        await db.execute(
            select(UserBlock).where(
                and_(
                    UserBlock.blocker_id == current_user.id,
                    UserBlock.blocked_id == tourist_id,
                )
            )
        )
    ).scalars().first()

    if not existing:
        db.add(
            UserBlock(
                blocker_id=current_user.id,
                blocked_id=tourist_id,
                created_at=int(time.time() * 1000),
            )
        )
        await db.commit()

    return {"success": True, "blocked_id": tourist_id}


@router.delete("/{tourist_id}/block")
async def unblock_user(
    tourist_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    await db.execute(
        delete(UserBlock).where(
            and_(
                UserBlock.blocker_id == current_user.id,
                UserBlock.blocked_id == tourist_id,
            )
        )
    )
    await db.commit()
    return {"success": True, "unblocked_id": tourist_id}


@router.post("/{tourist_id}/report")
async def report_user(
    tourist_id: str,
    request: ReportUserRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    if tourist_id == current_user.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="You cannot report yourself.",
        )

    target = await db.get(Tourist, tourist_id)
    if not target:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="User not found.",
        )

    reason = request.reason.strip()
    if not reason:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="A reason is required.",
        )

    db.add(
        UserReport(
            reporter_id=current_user.id,
            reported_id=tourist_id,
            reason=reason,
            conversation_id=request.conversation_id,
            created_at=int(time.time() * 1000),
        )
    )
    await db.commit()
    logger.info(f"User {current_user.id} reported {tourist_id}")
    return {"success": True, "reported_id": tourist_id}
