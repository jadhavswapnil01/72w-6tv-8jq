# Backend/Dockerfile
# ─────────────────────────────────────────────────────────────────────────────
# Key changes vs previous version:
#   • Removed dlib build deps (cmake, g++, make, libopenblas-dev, liblapack-dev)
#     → dlib/face_recognition replaced by facenet-pytorch (torch-native, no C++)
#   • PyTorch installed CPU-only  (~700 MB vs ~2.5 GB CUDA default on Linux)
#   • Build-time apt packages (gcc, libmysqlclient-dev) purged INSIDE same layer
#     so they don't inflate the final image
#   • facenet-pytorch models pre-downloaded into image (~100 MB, avoids cold-start)
#   • BuildKit cache mounts used for both apt and pip → faster rebuilds, no bloat
# ─────────────────────────────────────────────────────────────────────────────

# syntax=docker/dockerfile:1
FROM python:3.11-slim

# ── Environment ───────────────────────────────────────────────────────────────
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONPATH=/app \
    # Keep torch model cache inside the image (predictable path)
    TORCH_HOME=/app/.torch_cache \
    # Prevent transformers from phoning home on every start
    TRANSFORMERS_OFFLINE=0 \
    HF_HUB_DISABLE_PROGRESS_BARS=1

WORKDIR /app

# ── Copy requirements first (layer cache: only rebuilds on requirements change) ─
COPY requirements.txt .

# ── System deps + Python packages + cleanup — ALL IN ONE LAYER ────────────────
# Combining apt-get install + pip install + apt-get remove in a single RUN
# ensures build-only packages (gcc, libmysqlclient-dev) are NOT part of the
# final image layer. BuildKit cache mounts keep pip/apt data on the builder
# host between builds (fast) but are never written into the image layer.
RUN --mount=type=cache,target=/root/.cache/pip \
    --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    # ── 1. Install only the OS packages we actually need ─────────────────────
    apt-get update && apt-get install -y --no-install-recommends \
        # Build-time only (removed at the end of this layer)
        gcc \
        default-libmysqlclient-dev \
        pkg-config \
        # ── Runtime: Tesseract OCR ──────────────────────────────────────────
        tesseract-ocr \
        tesseract-ocr-eng \
        # ── Runtime: image/PDF processing ──────────────────────────────────
        poppler-utils \
        libjpeg62-turbo \
        libpng16-16 \
        # ── Runtime: health-check ──────────────────────────────────────────
        curl \
    # ── 2. Upgrade pip ────────────────────────────────────────────────────────
    && pip install --upgrade pip \
    # ── 3. Install PyTorch CPU-only (saves ~1.5–2 GB vs CUDA wheel) ──────────
    #    torch is intentionally excluded from requirements.txt so it can be
    #    installed from the CPU-only wheel index here.
    && pip install torch torchvision \
        --index-url https://download.pytorch.org/whl/cpu \
    # ── 4. Install the rest of the application dependencies ──────────────────
    && pip install -r requirements.txt \
    # ── 5. Pre-download facenet-pytorch models (~100 MB) ─────────────────────
    #    Baked into the image so there is no cold-start download in production.
    #    torch 2.6+ loads weights_only by default; facenet's own files are in the old pickle format.
    && python -c "\
import torch; _load = torch.load; torch.load = lambda *a, **k: _load(*a, **{'weights_only': False, **k}); \
from facenet_pytorch import MTCNN, InceptionResnetV1; \
print('Downloading MTCNN...'); MTCNN(device='cpu'); \
print('Downloading InceptionResnetV1...'); InceptionResnetV1(pretrained='vggface2').eval(); \
print('Models ready.')" \
    # ── 6. Remove build-time-only OS packages ────────────────────────────────
    && apt-get remove -y --purge \
        gcc \
        default-libmysqlclient-dev \
        pkg-config \
    && apt-get autoremove -y \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# ── Application code (after deps so code changes don't rebuild the dep layer) ─
COPY . .

# ── Runtime directories ────────────────────────────────────────────────────────
RUN mkdir -p /app/storage/evidence /app/logs

# ── Port ───────────────────────────────────────────────────────────────────────
EXPOSE 8000

# ── Health check ───────────────────────────────────────────────────────────────
HEALTHCHECK --interval=30s --timeout=10s --start-period=40s --retries=3 \
    CMD curl -f http://localhost:8000/health || exit 1

# ── Default command ────────────────────────────────────────────────────────────
# Use 2 workers — each worker loads torch/transformers into memory, so don't
# over-provision. Scale horizontally with more containers instead.
CMD ["uvicorn", "server.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "2"]