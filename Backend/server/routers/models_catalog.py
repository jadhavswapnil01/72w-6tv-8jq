"""Public on-device AI model catalog & device policy overrides (`GET /models/catalog`), and our own small models for the phone."""
import json
import pathlib

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import FileResponse

from .. import switches
from ..intel.small import shelf
from .auth import get_current_user

router = APIRouter(prefix="/models", tags=["Models"])
CATALOG = pathlib.Path(__file__).with_name("models_catalog.json")


@router.get("/catalog")
def get_models_catalog():
    """Return remote tier overrides, SoC/GPU rules, extra models, and CDN mirrors."""
    if not CATALOG.exists():
        return {}
    return json.loads(CATALOG.read_text(encoding="utf-8"))


async def _for_them(user=Depends(get_current_user)) -> bool:
    """Whether the one who asks has our own Reader; the phone then understands messages as the server does."""
    await switches.begin(user)
    return switches.on("own_reader")


@router.get("/small/reader")
def reader_for_the_phone(theirs: bool = Depends(_for_them)):
    """Which one there is, or {} for none. The app asks once a day, on Wi-Fi."""
    card = shelf.card("reader-phone") if theirs else None
    if card is None:
        return {}
    return {"version": card["version"], "sha256": card["files"]["model.onnx"], "bytes": shelf.own_file("reader-phone").stat().st_size}


@router.get("/small/reader/{version}.onnx")
def reader_file(version: str, theirs: bool = Depends(_for_them)) -> FileResponse:
    card = shelf.card("reader-phone") if theirs else None
    if card is None or card["version"] != version:
        raise HTTPException(status_code=404, detail="There is no such model.")
    return FileResponse(shelf.own_file("reader-phone"), media_type="application/octet-stream", filename=f"{version}.onnx")
