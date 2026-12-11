"""Public on-device AI model catalog & device policy overrides (`GET /models/catalog`)."""
import json
import pathlib
from fastapi import APIRouter

router = APIRouter(prefix="/models", tags=["Models"])
CATALOG = pathlib.Path(__file__).with_name("models_catalog.json")


@router.get("/catalog")
def get_models_catalog():
    """Return remote tier overrides, SoC/GPU rules, extra models, and CDN mirrors."""
    if not CATALOG.exists():
        return {}
    return json.loads(CATALOG.read_text(encoding="utf-8"))
