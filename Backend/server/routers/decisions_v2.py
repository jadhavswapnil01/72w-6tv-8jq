"""Saarthi's questions to the traveller (`/v2/decisions`): what it wants to change, the answer, and Undo."""
from __future__ import annotations

from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel

from server.db import Tourist
from server.routers.auth import get_current_user

from ..intel import decide

router = APIRouter(prefix="/v2/decisions", tags=["decisions"])


@router.get("")
async def mine(user: Tourist = Depends(get_current_user)):
    """Waiting questions first (each with its deadline and default), then the answered ones of the last day."""
    return {"decisions": await decide.mine(user.id)}


class AnswerIn(BaseModel):
    answer: Literal["yes", "no"]


@router.post("/{did}")
async def answer(did: str, body: AnswerIn, user: Tourist = Depends(get_current_user)):
    d = await decide.answer(user.id, did, body.answer)
    if d is None:
        raise HTTPException(404, "That question is over")
    return decide.view(d)


@router.post("/{did}/undo")
async def undo(did: str, user: Tourist = Depends(get_current_user)):
    d = await decide.undo(user.id, did)
    if d is None:
        raise HTTPException(404, "That change can no longer be undone")
    return decide.view(d)
