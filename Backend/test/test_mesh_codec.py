"""Saarthi mesh protocol v1 codec (plan Task 2.4 / design D3).

Expected values are re-derived here straight from the spec formulas (hashlib/hmac/AES),
so the codec is checked against the spec, not against itself.

    docker exec -w /app dtid_backend python -m pytest test/test_mesh_codec.py -q
"""
import hashlib
import hmac
import json
from pathlib import Path

import pytest
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

from server.mesh import codec

MESH_KEY = bytes(range(16))
RELEASE_KEY = bytes(range(16, 32))
SID = bytes.fromhex("0a0b0c0d")
MESH_ID = 0x12AB34
NOW_MIN = 29_400_000 + 123          # minutes since epoch (~Nov 2025)
LAT, LON = 18.9219841, 72.8346543
VECTORS = Path(__file__).with_name("mesh_vectors.json")


def spec_chain(release_key, sid):
    s3 = hmac.new(release_key, b"saarthi/release/v1" + sid, hashlib.sha256).digest()[:8]
    s2 = hashlib.sha256(s3).digest()[:8]
    s1 = hashlib.sha256(s2).digest()[:8]
    c0 = hashlib.sha256(s1).digest()[:6]
    return s1, s2, s3, c0


def make_sos(hop=0, kind=codec.KIND_MEDICAL, battery=64):
    _, _, _, c0 = spec_chain(RELEASE_KEY, SID)
    return codec.encode_sos(MESH_KEY, sid=SID, c0=c0, mesh_id=MESH_ID, minutes=NOW_MIN,
                            lat=LAT, lon=LON, kind=kind, battery_pct=battery, hop=hop)


def test_chain_matches_spec():
    assert codec.release_chain(RELEASE_KEY, SID) == spec_chain(RELEASE_KEY, SID)


def test_sos_layout_is_27_bytes_with_clear_header():
    frame = make_sos(hop=3)
    _, _, _, c0 = spec_chain(RELEASE_KEY, SID)
    assert len(frame) == 27
    assert frame[0] == 0xA9                       # magic 0b10101 | type 1
    assert frame[1] == (3 << 4) | 1               # hop 3, version 1
    assert frame[2:6] == SID
    assert frame[6:12] == c0
    assert frame[12:15] == MESH_ID.to_bytes(3, "big")
    assert frame[15:17] == (NOW_MIN % 65536).to_bytes(2, "big")


def test_sos_ciphertext_and_mic_match_spec():
    frame = make_sos(hop=2)
    enc_key = hmac.new(MESH_KEY, b"saarthi/enc/v1", hashlib.sha256).digest()[:16]
    mac_key = hmac.new(MESH_KEY, b"saarthi/mac/v1", hashlib.sha256).digest()
    lat24 = round((LAT + 90) / 180 * (2 ** 24 - 1))
    lon24 = round((LON + 180) / 360 * (2 ** 24 - 1))
    plain = lat24.to_bytes(3, "big") + lon24.to_bytes(3, "big") + bytes([(codec.KIND_MEDICAL << 4) | round(64 / 100 * 15)])
    iv = SID + (NOW_MIN % 65536).to_bytes(2, "big") + MESH_ID.to_bytes(3, "big") + bytes([1]) + bytes(6)
    enc = Cipher(algorithms.AES(enc_key), modes.CTR(iv)).encryptor()
    assert frame[17:24] == enc.update(plain) + enc.finalize()
    aad = bytearray(frame[:17])
    aad[1] &= 0x0F                                 # hop masked out of the MAC
    assert frame[24:27] == hmac.new(mac_key, bytes(aad) + frame[17:24], hashlib.sha256).digest()[:3]


def test_sos_roundtrip():
    rec = codec.decode_sos(make_sos(hop=1), MESH_KEY, now_minutes=NOW_MIN + 2)
    assert rec.sid == SID and rec.mesh_id == MESH_ID and rec.hop == 1
    assert rec.minutes == NOW_MIN
    assert rec.lat == pytest.approx(LAT, abs=2e-5)
    assert rec.lon == pytest.approx(LON, abs=3e-5)
    assert rec.kind == codec.KIND_MEDICAL
    assert rec.battery_pct == pytest.approx(64, abs=4)


def test_hop_change_keeps_mic_valid():
    frame = bytearray(make_sos(hop=0))
    frame[1] = (7 << 4) | (frame[1] & 0x0F)
    assert codec.decode_sos(bytes(frame), MESH_KEY, now_minutes=NOW_MIN).hop == 7


def test_bad_mic_rejected():
    frame = bytearray(make_sos())
    frame[18] ^= 0x01
    with pytest.raises(codec.MeshError):
        codec.decode_sos(bytes(frame), MESH_KEY, now_minutes=NOW_MIN)


def test_wrong_key_rejected():
    with pytest.raises(codec.MeshError):
        codec.decode_sos(make_sos(), bytes(16), now_minutes=NOW_MIN)


def test_forged_cancel_rejected():
    s1, s2, s3, c0 = spec_chain(RELEASE_KEY, SID)
    assert codec.verify_stop(codec.STOP_CANCEL, s2, c0)
    assert not codec.verify_stop(codec.STOP_CANCEL, bytes(8), c0)
    assert not codec.verify_stop(codec.STOP_CANCEL, s1, c0)       # ACK secret cannot cancel
    assert codec.verify_stop(codec.STOP_ACK, s1, c0)
    assert codec.verify_stop(codec.STOP_CANCEL_ACK, s3, c0)


def test_stop_layout_and_roundtrip():
    _, s2, _, _ = spec_chain(RELEASE_KEY, SID)
    frame = codec.encode_stop(codec.STOP_CANCEL, SID, s2, hop=4)
    assert len(frame) == 14
    assert frame[0] == 0xAA and frame[1] == (4 << 4) | codec.STOP_CANCEL
    stop = codec.decode_stop(frame)
    assert (stop.subtype, stop.sid, stop.secret, stop.hop) == (codec.STOP_CANCEL, SID, s2, 4)


def test_minutes_reconstruct_across_wrap():
    now = 65536 * 3 + 10
    assert codec.reconstruct_minutes(65530, now) == 65536 * 2 + 65530
    assert codec.reconstruct_minutes(12, now) == 65536 * 3 + 12          # within +5 min skew


def test_bundle_holds_nine_sos_records():
    frames = [make_sos() for _ in range(10)]
    bundle = codec.encode_bundle(frames)
    assert bundle[0] == 0xAB and bundle[1] == 9
    assert len(bundle) == 2 + 9 * 27 <= codec.EXTENDED_MAX_PAYLOAD
    assert codec.split_bundle(bundle) == frames[:9]


def test_shared_vectors_file_matches_codec():
    """mesh_vectors.json is the contract the Kotlin codec (Task 5.1) is tested against."""
    vectors = json.loads(VECTORS.read_text())
    for v in vectors["sos"]:
        frame = codec.encode_sos(bytes.fromhex(v["mesh_key"]), sid=bytes.fromhex(v["sid"]),
                                 c0=bytes.fromhex(v["c0"]), mesh_id=v["mesh_id"], minutes=v["minutes"],
                                 lat=v["lat"], lon=v["lon"], kind=v["kind"], battery_pct=v["battery_pct"],
                                 hop=v["hop"])
        assert frame.hex() == v["frame"]
    for v in vectors["chain"]:
        s1, s2, s3, c0 = codec.release_chain(bytes.fromhex(v["release_key"]), bytes.fromhex(v["sid"]))
        assert [s1.hex(), s2.hex(), s3.hex(), c0.hex()] == [v["s1"], v["s2"], v["s3"], v["c0"]]
