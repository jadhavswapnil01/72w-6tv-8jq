"""Saarthi mesh protocol v1 — compact, encrypted BLE SOS records (design D3).

Frame byte 0 is magic 0b10101 (high 5 bits) | type (low 3 bits).

SOS (27 bytes, fits a legacy advertisement):
    [0] 0xA9  [1] hop<<4 | ver  [2..5] sid  [6..11] c0  [12..14] mesh_id
    [15..16] minutes mod 65536  [17..23] AES-128-CTR(lat24, lon24, kind<<4 | battery4)
    [24..26] HMAC-SHA256 MIC over header (hop nibble zeroed) + ciphertext, truncated to 3 bytes
STOP (14 bytes): [0] 0xAA  [1] hop<<4 | subtype  [2..5] sid  [6..13] chain secret
BUNDLE (extended advertising): [0] 0xAB  [1] count  then records back to back.

Release chain (only the owner and the backend know release_key):
    s3 = HMAC(release_key, "saarthi/release/v1" || sid)[:8]; s2 = H(s3)[:8]; s1 = H(s2)[:8]; c0 = H(s1)[:6]
ACK reveals s1 (backend got the SOS), CANCEL reveals s2 (owner cancelled),
CANCEL_ACK reveals s3 (backend got the cancel). Relays verify by hashing forward to c0.
"""
from __future__ import annotations

import hashlib
import hmac
from dataclasses import dataclass

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

MAGIC = 0b10101 << 3            # 0xA8
TYPE_BEACON, TYPE_SOS, TYPE_STOP, TYPE_BUNDLE = 0, 1, 2, 3
VERSION = 1
SOS_LEN, STOP_LEN = 27, 14
EXTENDED_MAX_PAYLOAD = 245      # one extended advertising set without chaining
MAX_HOPS = 15

STOP_ACK, STOP_CANCEL, STOP_CANCEL_ACK = 1, 2, 3

KIND_GENERAL, KIND_MEDICAL, KIND_ACCIDENT, KIND_HARASSMENT, KIND_LOST, KIND_FIRE, KIND_DISASTER = range(7)
KIND_NAMES = {KIND_GENERAL: "GENERAL", KIND_MEDICAL: "MEDICAL", KIND_ACCIDENT: "ACCIDENT",
              KIND_HARASSMENT: "HARASSMENT", KIND_LOST: "LOST", KIND_FIRE: "FIRE", KIND_DISASTER: "DISASTER"}


class MeshError(ValueError):
    """Malformed, unauthenticated or unverifiable mesh frame."""


@dataclass(frozen=True)
class SosRecord:
    sid: bytes
    c0: bytes
    mesh_id: int
    minutes: int
    lat: float
    lon: float
    kind: int
    battery_pct: int
    hop: int


@dataclass(frozen=True)
class StopRecord:
    subtype: int
    sid: bytes
    secret: bytes
    hop: int


def _h(data: bytes) -> bytes:
    return hashlib.sha256(data).digest()


def _keys(mesh_key: bytes) -> tuple[bytes, bytes]:
    enc = hmac.new(mesh_key, b"saarthi/enc/v1", hashlib.sha256).digest()[:16]
    mac = hmac.new(mesh_key, b"saarthi/mac/v1", hashlib.sha256).digest()
    return enc, mac


def release_chain(release_key: bytes, sid: bytes) -> tuple[bytes, bytes, bytes, bytes]:
    """Returns (s1, s2, s3, c0)."""
    s3 = hmac.new(release_key, b"saarthi/release/v1" + sid, hashlib.sha256).digest()[:8]
    s2 = _h(s3)[:8]
    s1 = _h(s2)[:8]
    return s1, s2, s3, _h(s1)[:6]


def verify_stop(subtype: int, secret: bytes, c0: bytes) -> bool:
    rounds = {STOP_ACK: 1, STOP_CANCEL: 2, STOP_CANCEL_ACK: 3}.get(subtype)
    if rounds is None or len(secret) != 8:
        return False
    value = secret
    for _ in range(rounds - 1):
        value = _h(value)[:8]
    return hmac.compare_digest(_h(value)[:6], c0)


def frame_type(frame: bytes) -> int:
    if not frame or frame[0] & 0xF8 != MAGIC:
        raise MeshError("not a Saarthi mesh frame")
    return frame[0] & 0x07


def _iv(sid: bytes, minutes16: bytes, mesh_id3: bytes, ftype: int) -> bytes:
    return sid + minutes16 + mesh_id3 + bytes([ftype]) + bytes(6)


def _ctr(key: bytes, iv: bytes, data: bytes) -> bytes:
    c = Cipher(algorithms.AES(key), modes.CTR(iv)).encryptor()
    return c.update(data) + c.finalize()


def _mic(mac_key: bytes, header: bytes, ciphertext: bytes) -> bytes:
    aad = bytearray(header)
    aad[1] &= 0x0F
    return hmac.new(mac_key, bytes(aad) + ciphertext, hashlib.sha256).digest()[:3]


def quantize(lat: float, lon: float) -> tuple[int, int]:
    lat24 = round((max(-90.0, min(90.0, lat)) + 90) / 180 * (2 ** 24 - 1))
    lon24 = round((max(-180.0, min(180.0, lon)) + 180) / 360 * (2 ** 24 - 1))
    return lat24, lon24


def encode_sos(mesh_key: bytes, *, sid: bytes, c0: bytes, mesh_id: int, minutes: int, lat: float,
               lon: float, kind: int = KIND_GENERAL, battery_pct: int = 100, hop: int = 0) -> bytes:
    if len(sid) != 4 or len(c0) != 6 or not 0 <= mesh_id < 2 ** 24:
        raise MeshError("bad sid / c0 / mesh_id")
    lat24, lon24 = quantize(lat, lon)
    battery4 = round(max(0, min(100, battery_pct)) / 100 * 15)
    plain = lat24.to_bytes(3, "big") + lon24.to_bytes(3, "big") + bytes([((kind & 0x0F) << 4) | battery4])
    minutes16 = (minutes % 65536).to_bytes(2, "big")
    mesh_id3 = mesh_id.to_bytes(3, "big")
    header = bytes([MAGIC | TYPE_SOS, ((hop & 0x0F) << 4) | VERSION]) + sid + c0 + mesh_id3 + minutes16
    enc_key, mac_key = _keys(mesh_key)
    ciphertext = _ctr(enc_key, _iv(sid, minutes16, mesh_id3, TYPE_SOS), plain)
    return header + ciphertext + _mic(mac_key, header, ciphertext)


def sos_mesh_id(frame: bytes) -> int:
    """Clear-text mesh id (used to look up the owner's key before decrypting)."""
    if len(frame) != SOS_LEN or frame_type(frame) != TYPE_SOS:
        raise MeshError("not an SOS frame")
    return int.from_bytes(frame[12:15], "big")


def reconstruct_minutes(minutes16: int, now_minutes: int, skew: int = 5) -> int:
    """Largest t <= now + skew with t mod 65536 == minutes16."""
    limit = now_minutes + skew
    t = limit - ((limit - minutes16) % 65536)
    return t


def decode_sos(frame: bytes, mesh_key: bytes, now_minutes: int) -> SosRecord:
    mesh_id = sos_mesh_id(frame)
    if frame[1] & 0x0F != VERSION:
        raise MeshError("unsupported version")
    header, ciphertext, mic = frame[:17], frame[17:24], frame[24:27]
    enc_key, mac_key = _keys(mesh_key)
    if not hmac.compare_digest(_mic(mac_key, header, ciphertext), mic):
        raise MeshError("bad MIC")
    sid, minutes16 = frame[2:6], frame[15:17]
    plain = _ctr(enc_key, _iv(sid, minutes16, frame[12:15], TYPE_SOS), ciphertext)
    lat24, lon24 = int.from_bytes(plain[0:3], "big"), int.from_bytes(plain[3:6], "big")
    return SosRecord(
        sid=sid, c0=frame[6:12], mesh_id=mesh_id,
        minutes=reconstruct_minutes(int.from_bytes(minutes16, "big"), now_minutes),
        lat=lat24 / (2 ** 24 - 1) * 180 - 90, lon=lon24 / (2 ** 24 - 1) * 360 - 180,
        kind=plain[6] >> 4, battery_pct=round((plain[6] & 0x0F) / 15 * 100), hop=frame[1] >> 4,
    )


def encode_stop(subtype: int, sid: bytes, secret: bytes, hop: int = 0) -> bytes:
    if subtype not in (STOP_ACK, STOP_CANCEL, STOP_CANCEL_ACK) or len(sid) != 4 or len(secret) != 8:
        raise MeshError("bad stop record")
    return bytes([MAGIC | TYPE_STOP, ((hop & 0x0F) << 4) | subtype]) + sid + secret


def decode_stop(frame: bytes) -> StopRecord:
    if len(frame) != STOP_LEN or frame_type(frame) != TYPE_STOP:
        raise MeshError("not a STOP frame")
    subtype = frame[1] & 0x0F
    if subtype not in (STOP_ACK, STOP_CANCEL, STOP_CANCEL_ACK):
        raise MeshError("unknown STOP subtype")
    return StopRecord(subtype=subtype, sid=frame[2:6], secret=frame[6:14], hop=frame[1] >> 4)


def encode_bundle(records: list[bytes], max_payload: int = EXTENDED_MAX_PAYLOAD) -> bytes:
    out, count = bytearray([MAGIC | TYPE_BUNDLE, 0]), 0
    for r in records:
        if len(out) + len(r) > max_payload or count == 255:
            break
        out += r
        count += 1
    out[1] = count
    return bytes(out)


def split_bundle(bundle: bytes) -> list[bytes]:
    if frame_type(bundle) != TYPE_BUNDLE:
        raise MeshError("not a BUNDLE frame")
    records, i = [], 2
    for _ in range(bundle[1]):
        t = frame_type(bundle[i:i + 1])
        size = {TYPE_SOS: SOS_LEN, TYPE_STOP: STOP_LEN}.get(t)
        if size is None or i + size > len(bundle):
            raise MeshError("corrupt bundle")
        records.append(bundle[i:i + size])
        i += size
    return records


def split_frames(payload: bytes) -> list[bytes]:
    """A manufacturer-data payload is either one record or a bundle of records."""
    t = frame_type(payload)
    if t == TYPE_BUNDLE:
        return split_bundle(payload)
    return [payload]
