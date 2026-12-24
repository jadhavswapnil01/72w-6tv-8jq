"""Offline cell packs (spec §5.4): one small binary per geohash tile, so a phone with no data can still turn a
cell into a place. Pack v1 layout:

    b"SCP1" | tile 4 ascii | version u32 | nCells u32 | nLoc u32 |
    nCells x (key64 u64, lat i32 microdeg, lon i32 microdeg, radius u16 metres/10) |
    nLoc x (lat i32, lon i32, pop u32, nameLen u8, name utf8, districtLen u8, district utf8)
"""
from __future__ import annotations

import hashlib
import struct

_BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz"
MAGIC = b"SCP1"


def geohash(lat: float, lon: float, precision: int = 4) -> str:
    lat_lo, lat_hi, lon_lo, lon_hi = -90.0, 90.0, -180.0, 180.0
    out, bits, bit, even = [], 0, 0, True
    while len(out) < precision:
        if even:
            mid = (lon_lo + lon_hi) / 2
            if lon >= mid:
                bits = bits * 2 + 1
                lon_lo = mid
            else:
                bits *= 2
                lon_hi = mid
        else:
            mid = (lat_lo + lat_hi) / 2
            if lat >= mid:
                bits = bits * 2 + 1
                lat_lo = mid
            else:
                bits *= 2
                lat_hi = mid
        even = not even
        bit += 1
        if bit == 5:
            out.append(_BASE32[bits])
            bits, bit = 0, 0
    return "".join(out)


def tile_bounds(tile: str) -> tuple[float, float, float, float]:
    """(lat_lo, lat_hi, lon_lo, lon_hi) of a geohash tile."""
    lat_lo, lat_hi, lon_lo, lon_hi = -90.0, 90.0, -180.0, 180.0
    even = True
    for ch in tile:
        v = _BASE32.index(ch)
        for shift in (4, 3, 2, 1, 0):
            bit = (v >> shift) & 1
            if even:
                mid = (lon_lo + lon_hi) / 2
                lon_lo, lon_hi = (mid, lon_hi) if bit else (lon_lo, mid)
            else:
                mid = (lat_lo + lat_hi) / 2
                lat_lo, lat_hi = (mid, lat_hi) if bit else (lat_lo, mid)
            even = not even
    return lat_lo, lat_hi, lon_lo, lon_hi


def key64(key: str) -> int:
    """SHA-256 of the cell key, first 8 bytes, big-endian: the id a phone looks a cell up by."""
    return int.from_bytes(hashlib.sha256(key.encode("utf-8")).digest()[:8], "big")


def _micro(deg: float) -> int:
    return int(round(deg * 1_000_000))


def _text(s: str) -> bytes:
    b = (s or "").encode("utf-8")[:255]
    while True:
        try:
            b.decode("utf-8")
            return bytes([len(b)]) + b
        except UnicodeDecodeError:
            b = b[:-1]  # never cut a character in half


def build_pack(tile: str, cells: list[dict], localities: list[dict], tac_centroids: list[dict], version: int = 1) -> bytes:
    """Cells inside `tile`, its localities, and its TAC centroids (ordinary cells keyed `tac:<radio>:<mcc>:<mnc>:<tac>`,
    also when their middle lies next door). A cell comes with its `key` or already with its `key64`."""
    inside_cells = [c for c in cells if geohash(c["lat"], c["lon"], len(tile)) == tile] + list(tac_centroids)
    inside_loc = [l for l in localities if geohash(l["lat"], l["lon"], len(tile)) == tile]
    out = bytearray(MAGIC)
    out += tile.encode("ascii")
    out += struct.pack(">III", version, len(inside_cells), len(inside_loc))
    for c in inside_cells:
        radius = min(65535, max(0, int(round(c["accuracy_m"] / 10))))
        out += struct.pack(">QiiH", c["key64"] if "key64" in c else key64(c["key"]), _micro(c["lat"]), _micro(c["lon"]), radius)
    for l in inside_loc:
        out += struct.pack(">iiI", _micro(l["lat"]), _micro(l["lon"]), max(0, int(l.get("population") or 0)))
        out += _text(l["name"]) + _text(l.get("district") or "")
    return bytes(out)


def parse_pack(b: bytes) -> dict:
    if b[:4] != MAGIC:
        raise ValueError("not a cell pack")
    tile = b[4:8].decode("ascii")
    version, n_cells, n_loc = struct.unpack_from(">III", b, 8)
    pos, cells, locs = 20, [], []
    for _ in range(n_cells):
        k, lat, lon, radius = struct.unpack_from(">QiiH", b, pos)
        pos += 18
        cells.append({"key64": k, "lat": lat / 1e6, "lon": lon / 1e6, "radius_m": radius * 10})
    for _ in range(n_loc):
        lat, lon, pop = struct.unpack_from(">iiI", b, pos)
        pos += 12
        n = b[pos]; name = b[pos + 1: pos + 1 + n].decode("utf-8"); pos += 1 + n
        n = b[pos]; district = b[pos + 1: pos + 1 + n].decode("utf-8"); pos += 1 + n
        locs.append({"lat": lat / 1e6, "lon": lon / 1e6, "population": pop, "name": name, "district": district})
    return {"tile": tile, "version": version, "cells": cells, "localities": locs}
