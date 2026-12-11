"""Regenerate test/mesh_vectors.json from the reference codec (server/mesh/codec.py).

The file is the cross-language contract: the Kotlin codec in packages/saarthi_core is
tested against it. Run inside the backend container:  python scripts/gen_mesh_vectors.py
"""
import json
from pathlib import Path

from server.mesh import codec

CASES = [
    # mesh_key, release_key, sid, mesh_id, minutes, lat, lon, kind, battery, hop
    (bytes(range(16)), bytes(range(16, 32)), "0a0b0c0d", 0x12AB34, 29_400_123, 18.9219841, 72.8346543, codec.KIND_MEDICAL, 64, 0),
    (bytes(range(16)), bytes(range(16, 32)), "0a0b0c0d", 0x12AB34, 29_400_123, 18.9219841, 72.8346543, codec.KIND_MEDICAL, 64, 9),
    (bytes([0xFF] * 16), bytes([0x01] * 16), "ffffffff", 0xFFFFFF, 65_535, 90.0, 180.0, codec.KIND_DISASTER, 100, 15),
    (bytes([0x00] * 16), bytes([0x00] * 16), "00000001", 1, 65_536 * 5, -90.0, -180.0, codec.KIND_GENERAL, 0, 0),
    (bytes.fromhex("8f1e2d3c4b5a69788796a5b4c3d2e1f0"), bytes.fromhex("0123456789abcdeffedcba9876543210"),
     "deadbeef", 0x000A0B, 29_512_777, 27.1751448, 78.0421422, codec.KIND_HARASSMENT, 7, 3),
]

out = {"version": 1, "sos": [], "chain": [], "stop": [], "bundle": []}
for mk, rk, sid_hex, mid, minutes, lat, lon, kind, batt, hop in CASES:
    sid = bytes.fromhex(sid_hex)
    s1, s2, s3, c0 = codec.release_chain(rk, sid)
    frame = codec.encode_sos(mk, sid=sid, c0=c0, mesh_id=mid, minutes=minutes, lat=lat, lon=lon,
                             kind=kind, battery_pct=batt, hop=hop)
    rec = codec.decode_sos(frame, mk, now_minutes=minutes)
    out["sos"].append({"mesh_key": mk.hex(), "sid": sid_hex, "c0": c0.hex(), "mesh_id": mid,
                       "minutes": minutes, "lat": lat, "lon": lon, "kind": kind, "battery_pct": batt,
                       "hop": hop, "frame": frame.hex(),
                       "decoded": {"lat": rec.lat, "lon": rec.lon, "battery_pct": rec.battery_pct}})
    out["chain"].append({"release_key": rk.hex(), "sid": sid_hex, "s1": s1.hex(), "s2": s2.hex(),
                         "s3": s3.hex(), "c0": c0.hex()})
    for sub, secret in ((codec.STOP_ACK, s1), (codec.STOP_CANCEL, s2), (codec.STOP_CANCEL_ACK, s3)):
        out["stop"].append({"subtype": sub, "sid": sid_hex, "secret": secret.hex(), "hop": hop,
                            "c0": c0.hex(), "frame": codec.encode_stop(sub, sid, secret, hop).hex()})
frames = [bytes.fromhex(v["frame"]) for v in out["sos"]] + [bytes.fromhex(v["frame"]) for v in out["stop"][:3]]
out["bundle"].append({"records": [f.hex() for f in frames], "frame": codec.encode_bundle(frames).hex()})
path = Path(__file__).resolve().parents[1] / "test" / "mesh_vectors.json"
path.write_text(json.dumps(out, indent=1) + "\n")
print("wrote", path, len(out["sos"]), "sos vectors")
