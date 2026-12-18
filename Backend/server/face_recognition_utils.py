# Backend/server/face_recognition_utils.py
"""
Face recognition using facenet-pytorch (MTCNN + InceptionResnetV1).

Replaces the dlib-based `face_recognition` library entirely:
  - No cmake / g++ / libopenblas / liblapack needed in Docker
  - Models use PyTorch (already a project dependency)
  - InceptionResnetV1 (VGGFace2) produces 512-d embeddings; more accurate
    than dlib's 128-d HOG model
  - Comparison uses cosine distance instead of Euclidean distance
    → tolerance default changed from 0.6 (Euclidean) to 0.4 (cosine)
      Lower cosine distance = more similar faces.
      Tune this value: 0.3 = very strict, 0.5 = lenient.

Drop-in compatible: encode_face, compare_faces, hash_encoding,
encrypt_encoding, decrypt_encoding — same signatures as before.
"""

import io
import base64
import logging
import hashlib
from typing import Optional, Tuple

import numpy as np
from PIL import Image, ImageOps
from fastapi.concurrency import run_in_threadpool

from .lazy_model import LazyModel

logger = logging.getLogger(__name__)


def _load_nets():
    import torch
    from facenet_pytorch import MTCNN, InceptionResnetV1

    torch.set_num_threads(2)
    device = torch.device("cpu")
    # facenet-pytorch ships its weights in the pre-1.6 pickle format, which torch 2.6 and later refuse to load by
    # default (weights_only=True). These files come with the package (and its pinned VGGFace2 release), so they
    # are loaded the old way, only while the two networks are built.
    load = torch.load
    torch.load = lambda *a, **k: load(*a, **{"weights_only": False, **k})
    try:
        return _build_nets(torch, device, MTCNN, InceptionResnetV1)
    finally:
        torch.load = load


def _build_nets(torch, device, MTCNN, InceptionResnetV1):
    mtcnn = MTCNN(
        image_size=160,
        margin=10,                   # small margin around detected face
        min_face_size=40,            # ignore tiny faces (< 40 px)
        thresholds=[0.6, 0.7, 0.7],  # P-net, R-net, O-net thresholds
        keep_all=False,              # return the single highest-probability face
        device=device,
    )
    # 512-d L2-normalised embedding
    resnet = InceptionResnetV1(pretrained="vggface2").eval().to(device)
    return torch, mtcnn, resnet


class FaceRecognitionManager:
    """
    Face recognition using facenet-pytorch, on CPU.

    MTCNN and InceptionResnetV1 (with torch) load on the first face to encode and are dropped
    after ten idle minutes: registration and access checks are rare, and keeping them resident
    cost the backend hundreds of MB at rest.
    """

    def __init__(self):
        self._nets = LazyModel(_load_nets, idle_s=600, name="face recognition nets")
        self._enabled: Optional[bool] = None

    @property
    def enabled(self) -> bool:
        """facenet-pytorch is installed (checked without importing torch)."""
        if self._enabled is None:
            import importlib.util
            self._enabled = importlib.util.find_spec("facenet_pytorch") is not None
            if not self._enabled:
                logger.warning("facenet-pytorch not installed: face matching disabled")
        return self._enabled

    @property
    def loaded(self) -> bool:
        """The face nets are in memory right now."""
        return self._nets.loaded

    # ──────────────────────────────────────────────────────────────────────────
    # Public API
    # ──────────────────────────────────────────────────────────────────────────

    def encode_face(self, image_bytes: bytes) -> Optional[np.ndarray]:
        """
        Extract a 512-d face embedding from raw image bytes.

        Returns:
            numpy array (shape [512]) or None if no face detected / error.
        """
        if not self.enabled:
            return None

        try:
            torch, mtcnn, resnet = self._nets.get()
            image = self._load_image(image_bytes)
            face_tensor = mtcnn(image)  # → Tensor[3, 160, 160] or None

            if face_tensor is None:
                logger.warning("encode_face: no face detected in image")
                return None

            with torch.no_grad():
                embedding = resnet(face_tensor.unsqueeze(0))  # [1, 512]

            return embedding.squeeze().numpy()  # [512]

        except Exception as exc:
            logger.error("encode_face failed: %s", exc, exc_info=True)
            return None

    def compare_faces(
        self,
        encoding1: np.ndarray,
        encoding2: np.ndarray,
        tolerance: float = 0.4,
    ) -> Tuple[bool, float]:
        """
        Compare two 512-d face embeddings with cosine distance.

        Args:
            encoding1, encoding2: embeddings from encode_face()
            tolerance: cosine distance threshold [0.0 – 1.0].
                       0.3 = very strict, 0.4 = recommended, 0.5 = lenient.

        Returns:
            (is_match: bool, confidence: float [0–1])
        """
        if not self.enabled:
            return False, 0.0

        try:
            # L2-normalise (InceptionResnetV1 returns normalised vectors, but be safe)
            v1 = encoding1 / (np.linalg.norm(encoding1) + 1e-10)
            v2 = encoding2 / (np.linalg.norm(encoding2) + 1e-10)

            cosine_distance = float(1.0 - np.dot(v1, v2))
            is_match = cosine_distance <= tolerance
            confidence = float(max(0.0, 1.0 - cosine_distance))
            return is_match, confidence

        except Exception as exc:
            logger.error("compare_faces failed: %s", exc)
            return False, 0.0

    def hash_encoding(self, encoding: np.ndarray) -> str:
        """SHA-256 hash of the raw embedding bytes (for privacy-preserving dedup)."""
        return hashlib.sha256(encoding.tobytes()).hexdigest()

    async def encrypt_encoding(self, encoding: np.ndarray, master_key: bytes) -> str:
        """AES-GCM encrypt a face embedding for storage."""
        import json
        from .crypto_utils import aesgcm_encrypt

        encoding_json = json.dumps(encoding.tolist()).encode("utf-8")
        encrypted = await run_in_threadpool(aesgcm_encrypt, encoding_json, master_key)
        return base64.b64encode(
            json.dumps(encrypted).encode("utf-8")
        ).decode("utf-8")

    async def decrypt_encoding(
        self, encrypted_b64: str, master_key: bytes
    ) -> Optional[np.ndarray]:
        """Decrypt and reconstruct a stored face embedding."""
        import json
        from .crypto_utils import aesgcm_decrypt

        try:
            encrypted_data = json.loads(base64.b64decode(encrypted_b64))
            decrypted_bytes = await run_in_threadpool(
                aesgcm_decrypt, encrypted_data, master_key
            )
            return np.array(json.loads(decrypted_bytes.decode("utf-8")))
        except Exception as exc:
            logger.error("decrypt_encoding failed: %s", exc)
            return None

    # ──────────────────────────────────────────────────────────────────────────
    # Internal helpers
    # ──────────────────────────────────────────────────────────────────────────

    @staticmethod
    def _load_image(image_bytes: bytes) -> Image.Image:
        """Open bytes → RGB PIL Image, correcting EXIF rotation."""
        image = Image.open(io.BytesIO(image_bytes))
        try:
            image = ImageOps.exif_transpose(image)
        except Exception:
            pass
        if image.mode != "RGB":
            image = image.convert("RGB")
        return image


# ── Global singleton ──────────────────────────────────────────────────────────
face_recognition_manager = FaceRecognitionManager()