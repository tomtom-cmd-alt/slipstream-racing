"""Real elevation for a track centerline: Mapzen Terrarium tiles + Open-Meteo cross-check.

Usage (cross-check only; build_track.py calls the library functions):
    python3 tools/trackgen/elevation.py --track monza [--force]

* Mapzen Terrarium tiles (AWS Open Data, zoom 14 by default) are downloaded only for the
  tiles the centerline touches and cached in data/tracks/raw/<id>/terrarium/<z>_<x>_<y>.png.
  Decoding: elevation_m = (R * 256 + G + B / 256) - 32768.  Values are sampled bilinearly.
* Open-Meteo (Copernicus DEM) is queried for the same lat/lon points in batches of <= 40
  (1 s between requests) and the response is cached in data/tracks/raw/<id>/open_meteo.json.
"""
from __future__ import annotations

import argparse
import io
import json
import math
import sys
import time
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import (OPEN_METEO_URL, TERRARIUM_URL, get_track, http_get, raw_dir, utc_now_iso)  # noqa: E402

ZOOM = 14
SEA_LEVEL_OFFSET = 32768.0


# ----------------------------------------------------------------------------- tile math
def latlon_to_tile(lat, lon, z=ZOOM):
    n = 2 ** z
    x = (lon + 180.0) / 360.0 * n
    lat_r = math.radians(max(min(lat, 85.05112878), -85.05112878))
    y = (1.0 - math.asinh(math.tan(lat_r)) / math.pi) / 2.0 * n
    return x, y


def tile_xy(lat, lon, z=ZOOM):
    x, y = latlon_to_tile(lat, lon, z)
    return int(math.floor(x)), int(math.floor(y))


class Terrarium:
    """Bilinear sampler over cached Terrarium PNG tiles."""

    def __init__(self, cache_dir: Path, zoom: int = ZOOM):
        self.cache = cache_dir
        self.cache.mkdir(parents=True, exist_ok=True)
        self.zoom = zoom
        self.tiles: dict[tuple[int, int], np.ndarray] = {}
        self.downloaded = []

    def _tile(self, tx: int, ty: int) -> np.ndarray:
        key = (tx, ty)
        if key in self.tiles:
            return self.tiles[key]
        n = 2 ** self.zoom
        tx %= n
        ty = max(0, min(n - 1, ty))
        key = (tx, ty)
        if key in self.tiles:
            return self.tiles[key]
        dest = self.cache / f"{self.zoom}_{tx}_{ty}.png"
        if not dest.exists():
            self.downloaded.append(f"{self.zoom}/{tx}/{ty}")
        body, _ = http_get(TERRARIUM_URL.format(z=self.zoom, x=tx, y=ty), dest=dest, timeout=30, retries=4)
        img = np.asarray(Image.open(io.BytesIO(body)).convert("RGB"), dtype=np.float64)
        elev = (img[..., 0] * 256.0 + img[..., 1] + img[..., 2] / 256.0) - SEA_LEVEL_OFFSET
        self.tiles[key] = elev
        return elev

    def sample(self, lats, lons) -> np.ndarray:
        lats = np.atleast_1d(np.asarray(lats, dtype=np.float64))
        lons = np.atleast_1d(np.asarray(lons, dtype=np.float64))
        n = 2 ** self.zoom
        xf = (lons + 180.0) / 360.0 * n
        lat_r = np.radians(np.clip(lats, -85.05112878, 85.05112878))
        yf = (1.0 - np.arcsinh(np.tan(lat_r)) / np.pi) / 2.0 * n
        px = xf * 256.0 - 0.5
        py = yf * 256.0 - 0.5
        x0 = np.floor(px).astype(int)
        y0 = np.floor(py).astype(int)
        fx = px - x0
        fy = py - y0
        out = np.zeros_like(lats, dtype=np.float64)
        for dx in (0, 1):
            for dy in (0, 1):
                xx = x0 + dx
                yy = y0 + dy
                tx = xx // 256
                ty = yy // 256
                lx = xx % 256
                ly = yy % 256
                for t in set(zip(tx.tolist(), ty.tolist())):
                    m = (tx == t[0]) & (ty == t[1])
                    tile = self._tile(int(t[0]), int(t[1]))
                    # clamp at the anti-meridian edge
                    lxc = np.clip(lx[m], 0, 255)
                    lyc = np.clip(ly[m], 0, 255)
                    out[m] += tile[lyc, lxc] * (fx[m] if dx else 1.0 - fx[m]) * (fy[m] if dy else 1.0 - fy[m])
        return out


# ----------------------------------------------------------------------------- Open-Meteo
def open_meteo(lats, lons, cache_file: Path, batch: int = 40, sleep_s: float = 1.0, force: bool = False) -> np.ndarray:
    if cache_file.exists() and not force:
        j = json.loads(cache_file.read_text(encoding="utf-8"))
        if len(j.get("elevation", [])) == len(lats):
            return np.asarray(j["elevation"], dtype=np.float64)
    out = []
    fetched = utc_now_iso()
    for i in range(0, len(lats), batch):
        la = ",".join(f"{v:.6f}" for v in lats[i:i + batch])
        lo = ",".join(f"{v:.6f}" for v in lons[i:i + batch])
        body, _ = http_get(OPEN_METEO_URL, params={"latitude": la, "longitude": lo}, dest=None, timeout=30, retries=4)
        out.extend(json.loads(body)["elevation"])
        time.sleep(sleep_s)
    cache_file.write_text(json.dumps({"url": OPEN_METEO_URL, "fetched_at": fetched, "batch": batch,
                                      "latitude": [float(v) for v in lats], "longitude": [float(v) for v in lons],
                                      "elevation": out}), encoding="utf-8")
    return np.asarray(out, dtype=np.float64)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--track", required=True)
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--zoom", type=int, default=ZOOM)
    args = ap.parse_args()
    t = get_track(args.track)
    rdir = raw_dir(t["id"])
    fc = json.loads((rdir / "centerline.geojson").read_text(encoding="utf-8"))
    lats = np.array([c[1] for c in fc["geometry"]["coordinates"]])
    lons = np.array([c[0] for c in fc["geometry"]["coordinates"]])
    terr = Terrarium(rdir / "terrarium", zoom=args.zoom)
    y1 = terr.sample(lats, lons)
    y2 = open_meteo(lats, lons, rdir / "open_meteo.json", force=args.force)
    d = np.abs(y1 - y2)
    print(f"{t['id']}: {len(lats)} points, terrarium z{args.zoom} range {y1.min():.0f}-{y1.max():.0f} m, "
          f"open-meteo range {y2.min():.0f}-{y2.max():.0f} m, |diff| max {d.max():.1f} mean {d.mean():.2f} m, "
          f"tiles downloaded now: {len(terr.downloaded)}")


if __name__ == "__main__":
    main()
