"""Shared helpers for the Slipstream track pipeline (paths, HTTP cache, projection).

All modules in tools/trackgen import from here so that paths, caching and the
local projection are defined exactly once (see docs/TRACKGEN.md).
"""
from __future__ import annotations

import hashlib
import json
import math
import os
import time
from pathlib import Path

import requests

# ----------------------------------------------------------------------------- paths
TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parents[1]                      # <repo>/slipstream
RAW = ROOT / "data" / "tracks" / "raw"       # cached OSM / DEM responses (committed)
OUT = ROOT / "game" / "data" / "tracks"      # build_track.py output
VERIFY = ROOT / "docs" / "verification" / "tracks"
TRACKS_JSON = TOOLS / "tracks.json"

USER_AGENT = ("SlipstreamTrackgen/1.0 (racing-game track pipeline built from OpenStreetMap "
              "data; ODbL 1.0)")

ATTRIBUTION = ("© OpenStreetMap contributors (ODbL 1.0); terrain: Mapzen Terrain Tiles "
               "(AWS Open Data) / Copernicus DEM")

OVERPASS_MIRRORS = [
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
]
OSM_API = "https://api.openstreetmap.org/api/0.6"
TERRARIUM_URL = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
OPEN_METEO_URL = "https://api.open-meteo.com/v1/elevation"
OSM_TILE_URL = "https://tile.openstreetmap.org/{z}/{x}/{y}.png"

M_PER_DEG = 111320.0       # metres per degree of latitude (equirectangular local plane)
EARTH_R = 6371008.8        # mean Earth radius (m) for haversine cross-checks


# ----------------------------------------------------------------------------- catalogue
def load_catalog() -> dict:
    with open(TRACKS_JSON, "r", encoding="utf-8") as fh:
        return json.load(fh)


def load_tracks() -> list[dict]:
    return load_catalog()["tracks"]


def get_track(track_id: str) -> dict:
    for t in load_tracks():
        if t["id"] == track_id:
            return t
    raise KeyError(f"track {track_id!r} not in {TRACKS_JSON}")


def raw_dir(track_id: str) -> Path:
    d = RAW / track_id
    d.mkdir(parents=True, exist_ok=True)
    return d


def out_dir(track_id: str) -> Path:
    d = OUT / track_id
    d.mkdir(parents=True, exist_ok=True)
    return d


def stable_seed(track_id: str) -> int:
    """Deterministic 32-bit seed from the track id (same id -> same props, always)."""
    return int.from_bytes(hashlib.sha256(track_id.encode("utf-8")).digest()[:4], "big")


def utc_now_iso() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


# ----------------------------------------------------------------------------- HTTP with cache
def http_get(url: str, *, params=None, data=None, dest: Path | None = None, timeout: float = 30.0,
             retries: int = 4, headers=None, sleep: float = 2.0, use_cache: bool = True) -> tuple[bytes, bool]:
    """GET/POST with retries and an on-disk cache.

    Returns (body, from_cache). When `dest` exists and is non-empty the cached bytes are
    returned without touching the network (unless use_cache=False).
    """
    if dest is not None and use_cache and dest.exists() and dest.stat().st_size > 0:
        return dest.read_bytes(), True
    hdrs = {"User-Agent": USER_AGENT}
    if headers:
        hdrs.update(headers)
    last_err: Exception | None = None
    for attempt in range(retries):
        try:
            if data is not None:
                r = requests.post(url, data=data, params=params, headers=hdrs, timeout=timeout)
            else:
                r = requests.get(url, params=params, headers=hdrs, timeout=timeout)
            if r.status_code == 200 and r.content:
                if dest is not None:
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    dest.write_bytes(r.content)
                return r.content, False
            last_err = RuntimeError(f"HTTP {r.status_code} from {r.url}: {r.text[:160]!r}")
        except Exception as exc:  # network errors are retried, never fatal on first try
            last_err = exc
        time.sleep(sleep * (attempt + 1))
    raise RuntimeError(f"giving up on {url}: {last_err}")


# ----------------------------------------------------------------------------- projection
def project(lat, lon, lat0: float, lon0: float):
    """Equirectangular local plane: x east, z south (so -z = north), metres."""
    k = math.cos(math.radians(lat0)) * M_PER_DEG
    return (lon - lon0) * k, -(lat - lat0) * M_PER_DEG


def unproject(x, z, lat0: float, lon0: float):
    """Inverse of project()."""
    k = math.cos(math.radians(lat0)) * M_PER_DEG
    return lat0 - z / M_PER_DEG, lon0 + x / k


def haversine(lat1, lon1, lat2, lon2) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dphi = p2 - p1
    dl = math.radians(lon2 - lon1)
    a = math.sin(dphi / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * EARTH_R * math.asin(math.sqrt(a))


def polyline_length_latlon(coords) -> float:
    """Length (m) of a lat/lon polyline using haversine (independent of the projection)."""
    total = 0.0
    for (lat1, lon1), (lat2, lon2) in zip(coords[:-1], coords[1:]):
        total += haversine(lat1, lon1, lat2, lon2)
    return total
