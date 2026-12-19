"""Text out of photos and PDFs on the server itself (Tesseract), for when no model can read them: a fallback that
costs no quota. Tickets are printed text, so plain OCR gets most names, numbers, dates and times right.
"""
from __future__ import annotations

import asyncio
import io
import logging

logger = logging.getLogger(__name__)
MAX_PAGES = 4
MAX_CHARS = 8000


def _prepare(img):
    from PIL import ImageOps
    img = ImageOps.exif_transpose(img).convert("L")
    # Tesseract reads small print best at about 300 dpi: screenshots and phone photos are scaled up to ~2000 px.
    w, h = img.size
    longest = max(w, h)
    if longest < 1800:
        f = 1800 / max(1, longest)
        img = img.resize((int(w * f), int(h * f)))
    return ImageOps.autocontrast(img)


def _ocr(img) -> str:
    import pytesseract
    text = pytesseract.image_to_string(_prepare(img), config="--psm 3")
    return "\n".join(line.strip() for line in text.splitlines() if line.strip())


def image_text_sync(data: bytes) -> str:
    try:
        from PIL import Image
        return _ocr(Image.open(io.BytesIO(data)))[:MAX_CHARS]
    except Exception as exc:  # noqa: BLE001 - an unreadable photo is reported as such by the caller
        logger.info("ocr: image not read: %s", exc)
        return ""


def pdf_text_sync(data: bytes) -> str:
    """The PDF's text layer; a scanned PDF (no text layer) is rendered and read page by page."""
    text = ""
    try:
        from PyPDF2 import PdfReader
        reader = PdfReader(io.BytesIO(data))
        text = "\n".join((p.extract_text() or "") for p in reader.pages[:MAX_PAGES]).strip()
    except Exception as exc:  # noqa: BLE001
        logger.info("ocr: pdf text layer not read: %s", exc)
    if len(text) >= 80:
        return text[:MAX_CHARS]
    try:
        from pdf2image import convert_from_bytes
        pages = convert_from_bytes(data, dpi=200, first_page=1, last_page=MAX_PAGES)
        return "\n\n".join(_ocr(p) for p in pages)[:MAX_CHARS]
    except Exception as exc:  # noqa: BLE001
        logger.info("ocr: pdf pages not read: %s", exc)
        return text[:MAX_CHARS]


async def image_text(data: bytes) -> str:
    return await asyncio.to_thread(image_text_sync, data)


async def pdf_text(data: bytes) -> str:
    return await asyncio.to_thread(pdf_text_sync, data)
