"""Build a playable track (track.json + track.glb) from the cached OSM centerline.

Usage:
    python3 tools/trackgen/build_track.py --track monza [--force]
    python3 tools/trackgen/build_track.py --all [--force]

Pipeline per track (all deterministic):
  1. centerline.geojson (ordered, closed OSM loop) -> local plane (x east, z south, metres)
  2. centripetal Catmull-Rom spline, resampled at exactly 2 m, closed (first row == last row)
  3. elevation from Mapzen Terrarium tiles (bilinear, 40 m moving average), cross-checked
     against Open-Meteo (Copernicus DEM); the check is recorded in track.json
  4. banking derived from the geometry (see banking_deg()), kerbs / gravel traps / walls
     derived from curvature, deterministic props (seed = sha256 of the track id)
  5. track.json (docs/ARCHITECTURE.md §3) + track.glb (meshes Road, Kerb, Grass, Sand, Walls,
     PitLane, Terrain; textures by relative URI)
"""
from __future__ import annotations

import argparse
import json
import math
import random
import sys
import time
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import (ATTRIBUTION, M_PER_DEG, VERIFY, get_track, load_catalog, load_tracks,  # noqa: E402
                    out_dir, raw_dir, stable_seed, unproject, utc_now_iso)
from elevation import Terrarium, open_meteo  # noqa: E402
from glb import Material, Mesh, write_glb  # noqa: E402

SPLINE_SPACING = 2.0
KERB_W = 1.0
RUNOFF_W = 8.0
WALL_H = 1.1
WALL_T = 0.3
WALL_OUTER = 8.0          # outer walls: metres from the road (or kerb) edge
WALL_INNER = 6.0          # inner walls where another part of the track is close
KERB_RADIUS = 250.0       # kerbs where the corner radius is below this
TRAP_RADIUS = 200.0       # gravel/sand trap on the outside of corners below this radius
WALL_RADIUS = 350.0       # outer walls on the outside of corners below this radius
TURN_RADIUS = 300.0       # turn detection threshold
G = 9.81
MU = 0.9                  # friction limit used for the friction-limited corner speed
V_MAX = 85.0              # m/s (~306 km/h) cap on the friction-limited speed
BANK_MAX_DEG = 10.0

MATERIALS = {k: v for k, v in load_catalog()["materials"].items() if not k.startswith("_")}


# ----------------------------------------------------------------------------- spline
def clean_loop(pts: np.ndarray, min_sep: float = 1.0) -> np.ndarray:
    out = [pts[0]]
    for p in pts[1:]:
        if np.linalg.norm(p - out[-1]) >= min_sep:
            out.append(p)
    if np.linalg.norm(out[-1] - out[0]) < min_sep and len(out) > 3:
        out.pop()
    return np.asarray(out)


def catmull_rom_closed(pts: np.ndarray, ds: float = SPLINE_SPACING, fine: float = 0.25):
    """Centripetal Catmull-Rom through a closed polyline, resampled at uniform arc length.

    Returns (P, L, dsf): P has N+1 rows with P[-1] == P[0] exactly; dsf is the realised
    spacing (L / N, within 1 % of `ds`)."""
    m = len(pts)
    dense = []
    for i in range(m):
        p0, p1, p2, p3 = pts[(i - 1) % m], pts[i], pts[(i + 1) % m], pts[(i + 2) % m]

        def knot(a, b, t):
            return t + max(float(np.linalg.norm(b - a)), 1e-3) ** 0.5

        t0 = 0.0
        t1 = knot(p0, p1, t0)
        t2 = knot(p1, p2, t1)
        t3 = knot(p2, p3, t2)
        n_fine = max(2, int(math.ceil(float(np.linalg.norm(p2 - p1)) / fine)))
        for k in range(n_fine):
            t = t1 + (t2 - t1) * k / n_fine
            a1 = (t1 - t) / (t1 - t0) * p0 + (t - t0) / (t1 - t0) * p1
            a2 = (t2 - t) / (t2 - t1) * p1 + (t - t1) / (t2 - t1) * p2
            a3 = (t3 - t) / (t3 - t2) * p2 + (t - t2) / (t3 - t2) * p3
            b1 = (t2 - t) / (t2 - t0) * a1 + (t - t0) / (t2 - t0) * a2
            b2 = (t3 - t) / (t3 - t1) * a2 + (t - t1) / (t3 - t1) * a3
            dense.append((t2 - t) / (t2 - t1) * b1 + (t - t1) / (t2 - t1) * b2)
    dense = np.asarray(dense)
    closed = np.vstack([dense, dense[:1]])
    seg = np.linalg.norm(np.diff(closed, axis=0), axis=1)
    cum = np.concatenate([[0.0], np.cumsum(seg)])
    L = float(cum[-1])
    n = int(round(L / ds))
    dsf = L / n
    s = np.arange(n + 1) * dsf
    x = np.interp(s, cum, closed[:, 0])
    z = np.interp(s, cum, closed[:, 1])
    P = np.column_stack([x, z])
    P[-1] = P[0]
    return P, L, dsf


def catmull_rom_open(pts: np.ndarray, ds: float = SPLINE_SPACING, fine: float = 0.25):
    """Centripetal Catmull-Rom through an open polyline (end points duplicated as phantoms)."""
    ext = np.vstack([pts[:1], pts, pts[-1:]])
    dense = []
    for i in range(1, len(ext) - 2):
        p0, p1, p2, p3 = ext[i - 1], ext[i], ext[i + 1], ext[i + 2]

        def knot(a, b, t):
            return t + max(float(np.linalg.norm(b - a)), 1e-3) ** 0.5

        t0 = 0.0
        t1 = knot(p0, p1, t0)
        t2 = knot(p1, p2, t1)
        t3 = knot(p2, p3, t2)
        n_fine = max(2, int(math.ceil(float(np.linalg.norm(p2 - p1)) / fine)))
        for k in range(n_fine):
            t = t1 + (t2 - t1) * k / n_fine
            a1 = (t1 - t) / (t1 - t0) * p0 + (t - t0) / (t1 - t0) * p1
            a2 = (t2 - t) / (t2 - t1) * p1 + (t - t1) / (t2 - t1) * p2
            a3 = (t3 - t) / (t3 - t2) * p2 + (t - t2) / (t3 - t2) * p3
            b1 = (t2 - t) / (t2 - t0) * a1 + (t - t0) / (t2 - t0) * a2
            b2 = (t3 - t) / (t3 - t1) * a2 + (t - t1) / (t3 - t1) * a3
            dense.append((t2 - t) / (t2 - t1) * b1 + (t - t1) / (t2 - t1) * b2)
    dense.append(ext[-2])
    dense = np.asarray(dense)
    seg = np.linalg.norm(np.diff(dense, axis=0), axis=1)
    cum = np.concatenate([[0.0], np.cumsum(seg)])
    L = float(cum[-1])
    s = np.arange(0.0, L, ds)
    x = np.interp(s, cum, dense[:, 0])
    z = np.interp(s, cum, dense[:, 1])
    return np.column_stack([x, z]), s


# ----------------------------------------------------------------------------- curvature / features
def circ_smooth(a: np.ndarray, half: int) -> np.ndarray:
    """Circular moving average of a periodic array (window 2*half+1)."""
    if half <= 0:
        return a.copy()
    ext = np.concatenate([a[-half:], a, a[:half]])
    kernel = np.ones(2 * half + 1) / (2 * half + 1)
    return np.convolve(ext, kernel, mode="valid")


def curvature(P: np.ndarray, ds: float) -> np.ndarray:
    """Signed curvature (1/m) of the closed loop on its uniform grid; + = left turn."""
    x = P[:-1, 0]
    y = -P[:-1, 1]                        # north-up plane
    xp = (np.roll(x, -1) - np.roll(x, 1)) / (2 * ds)
    yp = (np.roll(y, -1) - np.roll(y, 1)) / (2 * ds)
    xpp = (np.roll(x, -1) - 2 * x + np.roll(x, 1)) / ds ** 2
    ypp = (np.roll(y, -1) - 2 * y + np.roll(y, 1)) / ds ** 2
    den = (xp ** 2 + yp ** 2) ** 1.5
    return np.where(den > 1e-12, (xp * ypp - yp * xpp) / np.maximum(den, 1e-12), 0.0)


def dilate(mask: np.ndarray, before: int, after: int) -> np.ndarray:
    out = mask.copy()
    for k in range(1, before + 1):
        out |= np.roll(mask, k)
    for k in range(1, after + 1):
        out |= np.roll(mask, -k)
    return out


def runs(mask: np.ndarray):
    """Contiguous index runs of a circular boolean mask -> list of (start, end_exclusive) with
    end possibly > len(mask) for wrap-around runs."""
    n = len(mask)
    if mask.all():
        return [(0, n)]
    # find a start where mask flips
    ext = np.concatenate([mask, mask])
    out = []
    k = 0
    while k < 2 * n:
        if ext[k] and (k == 0 or not ext[k - 1]):
            j = k
            while j < 2 * n and ext[j]:
                j += 1
            if j - k <= n:
                out.append((k % n, k % n + (j - k)))
            k = j
        else:
            k += 1
        if k >= n and out and out[-1][0] > k:
            break
    # de-duplicate wrapped runs
    uniq = {}
    for a, b in out:
        uniq[(a, b)] = True
    return sorted(uniq)


def detect_turns(kappa: np.ndarray, ds: float, radius: float = TURN_RADIUS, min_len_m: float = 12.0,
                 merge_gap_m: float = 15.0) -> list:
    """Turns = contiguous regions of same-sign curvature above 1/radius (>= min_len_m long);
    same-sign regions closer than merge_gap_m are merged."""
    k = circ_smooth(kappa, int(round(10.0 / ds)))
    mask = np.abs(k) > 1.0 / radius
    n = len(k)
    regions = []
    for a, b in runs(mask):
        idx = [(i % n) for i in range(a, b)]
        sign = 1 if np.sum(k[idx]) > 0 else -1
        regions.append([a % n, (a % n + len(idx)) % n, len(idx), sign])
    # split regions that contain a sign change
    split = []
    for a, b, ln, sign in regions:
        cur = [a]
        for i in range(1, ln):
            s = 1 if k[(a + i) % n] > 0 else -1
            if s != sign:
                split.append([cur[0], (cur[0] + i - (cur[0] - a)) % n, len(cur), sign])
                cur = [(a + i) % n]
                sign = s
            cur.append((a + i) % n)
        split.append([cur[0], (cur[0] + len(cur)) % n, len(cur), sign])
    # merge same-sign neighbours within merge_gap_m
    merged = []
    for r in split:
        if merged and merged[-1][3] == r[3] and ((r[0] - merged[-1][1]) % n) * ds <= merge_gap_m:
            merged[-1][1] = r[1]
            merged[-1][2] += r[2]
        else:
            merged.append(list(r))
    return [r for r in merged if r[2] * ds >= min_len_m]


def banking_deg(kappa: np.ndarray, ds: float) -> np.ndarray:
    """Banking angle per row (deg, + = right side raised) derived from the geometry only.

    Let r be the local (smoothed) radius and v(r) = min(V_MAX, sqrt(MU*g*r)) the
    friction-limited corner speed. The lateral acceleration at that speed is a = v^2/r, and
    the ideal bank that would carry it fully is atan(a/g). Real circuits bank only a part of
    it and never on straights, so:
        theta = BANK_MAX * min(1, a/(MU*g)) * (v/V_MAX)^2 * deadband(r)
    which is 0 on straights, small in hairpins and largest in fast sweepers.
    (A pure friction-limit formula gives atan(MU) = 42 deg everywhere and is therefore not
    used; this model is a heuristic, not a measurement.)"""
    r0 = V_MAX ** 2 / (MU * G)
    k = circ_smooth(kappa, int(round(15.0 / ds)))           # 30 m window
    r = np.where(np.abs(k) > 1e-9, 1.0 / np.maximum(np.abs(k), 1e-9), 1e9)
    v = np.minimum(V_MAX, np.sqrt(MU * G * r))
    a_lat = v ** 2 / r
    dead = np.clip((6000.0 - r) / 3000.0, 0.0, 1.0)
    theta = BANK_MAX_DEG * np.minimum(1.0, a_lat / (MU * G)) * (v / V_MAX) ** 2 * dead
    theta = np.sign(k) * theta
    theta = circ_smooth(theta, int(round(20.0 / ds)))        # 40 m smoothing
    return np.clip(theta, -12.0, 12.0)


# ----------------------------------------------------------------------------- elevation
def sample_terrain(terr: Terrarium, lats, lons) -> np.ndarray:
    return terr.sample(lats, lons)


# ----------------------------------------------------------------------------- mesh helpers
def quad(a, b, c, d):
    """Two triangles for the quad a-b-c-d (a,b,c,d index arrays); returns index pairs."""
    return np.column_stack([a, b, c]), np.column_stack([a, c, d])


def orient_up(idx: np.ndarray, pos: np.ndarray) -> np.ndarray:
    n = np.cross(pos[idx[:, 1]] - pos[idx[:, 0]], pos[idx[:, 2]] - pos[idx[:, 0]])
    if np.sum(n[:, 1]) < 0:
        idx = idx[:, [0, 2, 1]]
    return idx


def lat_vecs(P: np.ndarray) -> np.ndarray:
    """Unit horizontal left-of-travel vectors (lx, 0, lz) per row of the closed loop."""
    t = np.zeros_like(P)
    t[:-1] = P[1:] - P[:-1]
    t[-1] = t[0]
    t = np.column_stack([t[:, 0], np.zeros(len(t)), t[:, 1]])
    t /= np.maximum(np.linalg.norm(t, axis=1), 1e-9)[:, None]
    left = np.cross(np.array([0.0, 1.0, 0.0]), t)
    return left, t


# ----------------------------------------------------------------------------- build
def build(t: dict, force: bool = False) -> dict:
    tid = t["id"]
    rdir = raw_dir(tid)
    odir = out_dir(tid)
    lat0, lon0 = float(t["center_lat"]), float(t["center_lon"])
    fc = json.loads((rdir / "centerline.geojson").read_text(encoding="utf-8"))
    cl = fc["properties"]
    lats = np.array([c[1] for c in fc["geometry"]["coordinates"][:-1]])
    lons = np.array([c[0] for c in fc["geometry"]["coordinates"][:-1]])
    kx = M_PER_DEG * math.cos(math.radians(lat0))
    pts = np.column_stack([(lons - lon0) * kx, -(lats - lat0) * M_PER_DEG])
    pts = clean_loop(pts)

    # 2. spline
    P, L, ds = catmull_rom_closed(pts)
    n = len(P) - 1
    s = np.arange(n + 1) * ds
    lat_s, lon_s = unproject(P[:, 0], P[:, 1], lat0, lon0)

    # 3. elevation (terrarium bilinear, 40 m moving average) + cross-check
    terr = Terrarium(rdir / "terrarium")
    y_raw = sample_terrain(terr, lat_s, lon_s)
    y = circ_smooth(y_raw[:-1], int(round(20.0 / ds)))
    y = np.append(y, y[0])
    om_cache = rdir / "open_meteo.json"
    if om_cache.exists() and force:
        om_cache.unlink()
    om = open_meteo(lats, lons, om_cache)
    tz = sample_terrain(terr, lats, lons)
    diff = np.abs(tz - om)
    elevation_check = {"mapzen_vs_open_meteo_max_diff_m": round(float(diff.max()), 2),
                       "mapzen_vs_open_meteo_mean_abs_diff_m": round(float(diff.mean()), 2),
                       "points": int(len(lats)), "open_meteo_fetched_at": json.loads(om_cache.read_text())["fetched_at"]}

    # 4. curvature features
    kappa = curvature(P, ds)
    k_sm = circ_smooth(kappa, int(round(10.0 / ds)))
    radius = np.where(np.abs(k_sm) > 1e-9, 1.0 / np.maximum(np.abs(k_sm), 1e-9), 1e9)
    outside_side = np.where(k_sm > 0, -1, 1)      # left turn -> outside is the right (-1)
    bank = banking_deg(kappa, ds)
    turns = detect_turns(kappa, ds)

    base_w = float(t.get("width_m", 12.0))
    # longest straight (low curvature run) -> widen up to 13 m, grandstand / lights / poles
    straight_mask = np.abs(k_sm) < 1.0 / 3000.0
    best = (0, 0, 0)
    for a, b, ln, _ in [(a, b, b - a if b >= a else len(straight_mask) + b - a, 0) for a, b in runs(straight_mask)]:
        if ln > best[2]:
            best = (a, b, ln)
    main_a, main_b, main_len = best
    if main_len * ds < 150.0:
        # fall back: the straightest 150 m window
        main_a, main_b, main_len = int(np.argmin(circ_smooth(np.abs(kappa), 75))), 0, 0
        main_b, main_len = main_a + 75, 75
    W = np.full(n + 1, base_w)
    if base_w < 13.0:
        widen = np.zeros(n)
        idx = np.arange(main_a, main_a + main_len) % n
        widen[idx] = 1.0
        widen = circ_smooth(widen, int(round(25.0 / ds)))
        W[:n] = base_w + widen * (13.0 - base_w)
        W[n] = W[0]

    kerb_mask = np.abs(k_sm) > 1.0 / KERB_RADIUS
    kerb_mask = dilate(kerb_mask, int(round(15.0 / ds)), int(round(30.0 / ds)))
    kerb_flag = circ_smooth(kerb_mask.astype(float), 2)
    trap_side = np.where(np.abs(k_sm) > 1.0 / TRAP_RADIUS, outside_side, 0)
    trap_side = circ_smooth(trap_side, 2)

    left, tan = lat_vecs(P)
    tanb = np.arctan2(tan[:, 0], -tan[:, 2])          # heading: 0 = -Z (north), +pi/2 = +X (east)

    def row_point(k_idx, d):
        """World position at lateral offset d (left positive) on row k_idx (banking applied)."""
        p = P[k_idx]
        l = left[k_idx]
        yy = y[k_idx] - d * math.tan(math.radians(bank[k_idx]))
        return np.array([p[0] + l[0] * d, yy, p[1] + l[2] * d])

    rows = np.arange(n + 1)
    # ---------------- Road mesh (4 vertices across)
    kL = kerb_flag
    kR = kerb_flag
    d_off = np.column_stack([-W / 2 - KERB_W * kL, -W / 2, W / 2, W / 2 + KERB_W * kR])
    road_pos = np.zeros((n + 1, 4, 3))
    for j in range(4):
        road_pos[:, j, 0] = P[:, 0] + left[:, 0] * d_off[:, j]
        road_pos[:, j, 1] = y - d_off[:, j] * np.tan(np.radians(bank))
        road_pos[:, j, 2] = P[:, 1] + left[:, 2] * d_off[:, j]
    n_tiles = max(1, int(round(L / 6.0)))
    tile_len = L / n_tiles
    road_uv = np.zeros((n + 1, 4, 2))
    road_uv[:, :, 0] = (d_off + W[:, None] / 2) / W[:, None]
    road_uv[:, :, 1] = (s / tile_len)[:, None]
    vid = np.arange((n + 1) * 4).reshape(n + 1, 4)
    idx = []
    for j in range(3):
        a, b = vid[:-1, j], vid[:-1, j + 1]
        c, d = vid[1:, j + 1], vid[1:, j]
        t1, t2 = quad(a, b, c, d)
        idx.append(t1)
        idx.append(t2)
    road_idx = orient_up(np.vstack(idx), road_pos.reshape(-1, 3))
    road_nrm = np.zeros_like(road_pos.reshape(-1, 3))
    road_nrm[:, 1] = 1.0
    # tilt normals with the banking (left side lower when bank > 0)
    for j in range(4):
        for kk in range(n + 1):
            pass
    tanv = np.column_stack([np.gradient(P[:, 0]), np.gradient(y), np.gradient(P[:, 1])])
    tanv /= np.maximum(np.linalg.norm(tanv, axis=1), 1e-9)[:, None]
    latv = left.copy()
    latv[:, 1] = -np.tan(np.radians(bank))
    nrm = np.cross(latv, tanv)
    nrm /= np.maximum(np.linalg.norm(nrm, axis=1), 1e-9)[:, None]
    nrm[nrm[:, 1] < 0] *= -1
    road_nrm = np.repeat(nrm[:, None, :], 4, axis=1).reshape(-1, 3)
    road = Mesh("Road", road_pos.reshape(-1, 3).astype(np.float32), road_nrm.astype(np.float32),
                road_uv.reshape(-1, 2).astype(np.float32), road_idx.astype(np.uint32))

    # ---------------- Kerb mesh (independent quads, 1 m red/white stripes via COLOR_0)
    kerb_pos, kerb_nrm, kerb_uv, kerb_col, kerb_idx = [], [], [], [], []
    vb = 0
    red = np.array([0.72, 0.06, 0.05, 1.0])
    white = np.array([0.92, 0.92, 0.9, 1.0])
    for side, flag in ((1, kL), (-1, kR)):
        on = flag > 0.5
        for a, b in runs(on):
            for k in range(a, b):
                k0, k1 = k % n, (k + 1) % n
                if not (on[k0] and on[k1]):
                    continue
                for half in (0, 1):
                    f0, f1 = half / 2.0, (half + 1) / 2.0
                    # sub-row interpolation (positions between rows)
                    def interp(j, f):
                        return row_point(k0, d_off[k0, j]) * (1 - f) + row_point(k1, d_off[k1, j]) * f
                    j_in = 1 if side > 0 else 2
                    j_out = 0 if side > 0 else 3
                    p_in0 = interp(j_in, f0)
                    p_out0 = row_point(k0, side * (W[k0] / 2 + KERB_W)) * (1 - f0) + row_point(k1, side * (W[k1] / 2 + KERB_W)) * f0
                    p_in1 = interp(j_in, f1)
                    p_out1 = row_point(k0, side * (W[k0] / 2 + KERB_W)) * (1 - f1) + row_point(k1, side * (W[k1] / 2 + KERB_W)) * f1
                    base_y_in = 0.015
                    p_in0[1] += base_y_in
                    p_in1[1] += base_y_in
                    p_out0[1] += 0.045
                    p_out1[1] += 0.045
                    quadp = np.array([p_in0, p_out0, p_out1, p_in1])
                    s_mid = (k + (f0 + f1) / 2) * ds
                    col = red if int(math.floor(s_mid / 1.0)) % 2 == 0 else white
                    kerb_pos.append(quadp)
                    kerb_col.append(np.tile(col, (4, 1)))
                    uvs = np.array([[0.0, s_mid], [1.0, s_mid], [1.0, s_mid], [0.0, s_mid]])
                    kerb_uv.append(uvs)
                    q = quad(np.array([vb]), np.array([vb + 1]), np.array([vb + 2]), np.array([vb + 3]))
                    kerb_idx.append(q[0])
                    kerb_idx.append(q[1])
                    vb += 4
    if kerb_pos:
        kerb_pos = np.vstack(kerb_pos)
        kerb_col = np.vstack(kerb_col)
        kerb_uv = np.vstack(kerb_uv)
        kerb_idx = orient_up(np.vstack(kerb_idx), kerb_pos)
        kerb_nrm = np.tile(np.array([0.0, 1.0, 0.0]), (len(kerb_pos), 1))
        kerb = Mesh("Kerb", kerb_pos.astype(np.float32), kerb_nrm.astype(np.float32), kerb_uv.astype(np.float32),
                    kerb_idx.astype(np.uint32), colors=kerb_col.astype(np.float32))
    else:
        kerb = Mesh("Kerb", np.zeros((0, 3), np.float32), np.zeros((0, 3), np.float32), np.zeros((0, 2), np.float32),
                    np.zeros((0, 3), np.uint32), colors=np.zeros((0, 4), np.float32))

    # ---------------- Runoff (Grass everywhere, Sand/gravel trap on the outside of tight corners)
    edge_out = W / 2 + KERB_W * kerb_flag
    n_tiles8 = max(1, int(round(L / 8.0)))
    tile8 = L / n_tiles8
    grass_quads, sand_quads = [], []
    for side in (1, -1):
        for k in range(n):
            k1 = k + 1
            d_in0 = side * edge_out[k]
            d_out0 = side * (edge_out[k] + RUNOFF_W)
            d_in1 = side * edge_out[k1]
            d_out1 = side * (edge_out[k1] + RUNOFF_W)
            a = row_point(k, d_in0)
            b = row_point(k, d_out0)
            c = row_point(k1, d_out1)
            d = row_point(k1, d_in1)
            b[1] -= 0.12
            c[1] -= 0.12
            uvs = np.array([[(d_in0 * side) / tile8 * 8.0 / 8.0, 0.0]] * 4)
            trap = trap_side[k] * side > 0.5
            target = sand_quads if trap else grass_quads
            target.append((np.array([a, b, c, d]), k, side, d_in0, d_out0))
    gpos, guv, gidx = [], [], []
    spos, suv, sidx = [], [], []

    def build_strip(quads, pos_l, uv_l, idx_l):
        vb = 0
        for pts_, k, side, d_in, d_out in quads:
            u0 = 0.0
            u1 = RUNOFF_W / 8.0
            uvs = np.array([[u0, (k * ds) / tile8], [u1, (k * ds) / tile8], [u1, ((k + 1) * ds) / tile8], [u0, ((k + 1) * ds) / tile8]])
            pos_l.append(pts_)
            uv_l.append(uvs)
            t1, t2 = quad(np.array([vb]), np.array([vb + 1]), np.array([vb + 2]), np.array([vb + 3]))
            idx_l.append(t1)
            idx_l.append(t2)
            vb += 4

    build_strip(grass_quads, gpos, guv, gidx)
    build_strip(sand_quads, spos, suv, sidx)

    def finish_strip(pos_l, uv_l, idx_l, name):
        if not pos_l:
            return Mesh(name, np.zeros((0, 3), np.float32), np.zeros((0, 3), np.float32), np.zeros((0, 2), np.float32),
                        np.zeros((0, 3), np.uint32))
        pos = np.vstack(pos_l)
        idx = orient_up(np.vstack(idx_l), pos)
        nrm = np.tile([0.0, 1.0, 0.0], (len(pos), 1))
        return Mesh(name, pos.astype(np.float32), nrm.astype(np.float32), np.vstack(uv_l).astype(np.float32), idx.astype(np.uint32))

    grass = finish_strip(gpos, guv, gidx, "Grass")
    sand = finish_strip(spos, suv, sidx, "Sand")

    # ---------------- Walls
    wall_flags = np.zeros((n, 2), dtype=bool)   # [:,0] left, [:,1] right
    outer_mask = np.abs(k_sm) > 1.0 / WALL_RADIUS
    outer_mask = dilate(outer_mask, int(round(10.0 / ds)), int(round(10.0 / ds)))
    for k in range(n):
        if outer_mask[k]:
            side = outside_side[k]
            wall_flags[k, 0 if side > 0 else 1] = True
    # inner walls where another part of the track comes within (W + 2*WALL_INNER + 2) m
    lim = base_w + 2 * WALL_INNER + 2.0
    Pn = P[:n]
    close = np.zeros(n, dtype=bool)
    for k0 in range(0, n, 500):
        blk = Pn[k0:k0 + 500]
        d2 = ((blk[:, None, :] - Pn[None, :, :]) ** 2).sum(-1)
        ds_, = np.where(np.abs(((np.arange(n) - k0) % n)) <= 50)
        for i in range(len(blk)):
            kk = k0 + i
            far = np.abs(((np.arange(n) - kk + n // 2) % n) - n // 2) > 50
            dist = np.sqrt(d2[i])
            m = far & (dist < lim)
            if m.any():
                close[kk] = True
                # the inner side is the side of the nearest other row
                j = np.argmin(np.where(far, dist, np.inf))
                side = 1 if np.dot(np.r_[Pn[j] - Pn[kk], 0.0], [left[kk, 0], left[kk, 2], 0.0]) > 0 else 1
                # left vector dot (P_j - P_k): > 0 means the other part is on the left
                dot = left[kk, 0] * (Pn[j, 0] - Pn[kk, 0]) + left[kk, 2] * (Pn[j, 1] - Pn[kk, 1])
                wall_flags[kk, 0 if dot > 0 else 1] = True
    # main straight: wall on the grandstand side
    gs_side = grandstand_side(t, P, left, rdir, lat0, lon0, kx)
    for k in range(main_a, main_a + main_len):
        wall_flags[k % n, 0 if gs_side > 0 else 1] = True

    wall_pos, wall_nrm, wall_uv, wall_idx = [], [], [], []
    wvb = 0
    for side_i, side in ((0, 1), (1, -1)):
        for a, b in runs(wall_flags[:, side_i]):
            ln = b - a
            if ln * ds < 20.0:
                continue
            for k in range(a, b):
                k0, k1 = k % n, (k + 1) % n
                d = side * (edge_out[k0] + (WALL_OUTER if not close[k0] else WALL_INNER))
                d1 = side * (edge_out[k1] + (WALL_OUTER if not close[k1] else WALL_INNER))
                base0 = y[k0] - d * math.tan(math.radians(bank[k0]))
                base1 = y[k1] - d1 * math.tan(math.radians(bank[k1]))
                # inner face (track side), top, outer face; inner offset toward the track
                inner0 = row_point(k0, d - side * 0.0)
                inner1 = row_point(k1, d1 - side * 0.0)
                base_y0 = inner0[1]
                base_y1 = inner1[1]
                inner0[1] = base_y0
                outer0 = row_point(k0, d + side * WALL_T)
                outer1 = row_point(k1, d1 + side * WALL_T)
                if not close[k0]:
                    outer0[1] = base_y0
                outer1[1] = base_y1
                # vertices: ib, it, ot, ob
                q = np.array([inner0, inner0 + [0, WALL_H, 0], outer0 + [0, WALL_H, 0], outer0])
                q1 = np.array([inner1, inner1 + [0, WALL_H, 0], outer1 + [0, WALL_H, 0], outer1])
                v = np.vstack([q, q1])   # 8 vertices
                vuv = np.array([[0, 0], [1, 0], [1, 0], [0, 0], [0, 1], [1, 1], [1, 1], [0, 1]], dtype=np.float64)
                s0, s1 = k * ds / 4.0, (k + 1) * ds / 4.0
                vuv[:, 1] = np.array([s0, s0, s0, s0, s1, s1, s1, s1])
                # u across: inner face 0..1 over the height, top 0..WALL_T/4, outer 0..1
                vuv[:, 0] = np.array([0, 1, 1, 0, 0, 1, 1, 0])
                # per-face u ranges: inner 0..1 (height), top 0..0.075, outer 0..1
                faces = [  # (i0, i1, i2, i3, u0, u1)
                    (0, 4, 5, 1, 0.0, 1.0),    # inner face: bottom->top
                    (1, 5, 6, 2, 0.0, WALL_T / 4.0),  # top
                    (2, 6, 7, 3, 0.0, 1.0),    # outer face
                ]
                for i0, i1, i2, i3, u0, u1 in faces:
                    nn = np.cross(v[i1] - v[i0], v[i2] - v[i0])
                    if np.sum(nn * np.array([1.0, 0.0, 1.0])) < 0:
                        i0, i1, i2, i3 = i0, i3, i2, i1
                    # orient: inner face must point toward the track (-side*left)
                    inner_dir = -side * np.array([left[k0, 0], 0.0, left[k0, 2]])
                    want = inner_dir if i0 in (0, 1, 4, 5) else None
                    if want is not None and np.dot(nn, want) < 0:
                        i0, i1, i2, i3 = i0, i3, i2, i1
                    t1, t2 = quad(np.array([wvb + i0]), np.array([wvb + i1]), np.array([wvb + i2]), np.array([wvb + i3]))
                    wall_idx.append(t1)
                    wall_idx.append(t2)
                    nn2 = np.cross(v[i1] - v[i0], v[i2] - v[i0])
                    nn2 = nn2 / max(np.linalg.norm(nn2), 1 want := 0.0)
                    pass
                wall_pos.append(v)
                wall_uv.append(vuv)
                wvb += 8
    if wall_pos:
        wall_pos = np.vstack(wall_pos)
        wall_uv = np.vstack(wall_uv)
        wall_idx = orient_up(np.vstack(wall_idx), wall_pos) if False else np.vstack(wall_idx)
        wall_nrm = np.zeros_like(wall_pos)
        # per-vertex normals by face: compute from the triangles (area weighted)
        tri = wall_idx
        e1 = wall_pos[tri[:, 1]] - wall_pos[tri[:, 0]]
        e2 = wall_pos[tri[:, 2]] - wall_pos[tri[:, 0]]
        fn = np.cross(e1, e2)
        for c in range(3):
            np.add.at(wall_nrm, tri[:, c], fn)
        wall_nrm /= np.maximum(np.linalg.norm(wall_nrm, axis=1), 1e-9)[:, None]
        wall = Mesh("Walls", wall_pos.astype(np.float32), wall_nrm.astype(np.asarray(wall_pos).dtype), wall_uv.astype(np.float32), wall_idx.astype(np.uint32))
    if not wall_pos:
        wall = Mesh("Walls", np.zeros((0, 1, 3), np.float32), np.zeros((0, 1, 3), np.float32), np.zeros((0, 1, 2), np.float32), np.zeros((0, 1, 3), np.uint32))

    # ---------------- Pit lane (optional, only where OSM has one)
    pit = build_pitlane(rdir, t, P, left, W, y, bank, edge_out, terr, lat0, lon0, kx)
    pit_ids = cl["osm"].get("ptrail", [])
    # ---------------- Terrain (DEM skirt, carved under the road corridor)
    terrain, ground = build_terrain(t, P, W, edge_out, y, bank, left, terr, lat0, lon0, kx, rdir)
    terrain_y_fn = ground

    # ---------------- Props
    props = place_props(t, P, W, y, bank, left, tanb, turns, k_sm, outside_side, main_a, main_len, gs_side,
                        wall_flags, close, rdir, lat0, lon0, kx, ds, n, L, terrain_y_fn, edge_out, trap_side, cl)

    # ---------------- track.json
    spline = []
    for i in range(n + 1):
        spline.append([round(float(P[i, 0]), 3), round(float(y[i]), 2), round(float(P[i, 1]), 3),
                       round(float(left[i, 0]), 4), 0.0, round(float(left[i, 2]), 4), round(float(bank[i]), 2)])
    spline[-1] = list(spline[0])
    off_km = float(t["official_length_km"])
    length_err = (L - off_km * 1000.0) / (off_km * 1000.0) * 100.0
    grid = []
    for i in range(20):
        r_, side = divmod(i, 2)
        lat = 2.5 * (1 if side == 0 else -1)
        s_off = -(8.0 + 8.0 * r_) - (4.0 if side == 1 else 0.0)
        k = int(round((s_off % L) / ds)) % n
        kk = k if k < n else 0
        k2 = k
        kk = min(k, n)
        k2 = int(round((s_off % L) / s / 1)) if False else k
        s_shift = (s_off % L)
        # interpolate along the loop
        fpos, fl = interp_row(s_shift, P, left, y, bank, W, ds, n)
        fpos, fl = interp_row(s_shift, P, left, y, bank, W, ds, n)
        fpos, fl = interp_row(s_shift, (
            P, left, y, bank, W, ds, n))
        fpos, fl = interp_row(s_shift, P, left, y, bank, W, ds,n)
        fpos, fl = interp_row(s_shift, P, left, y, bank, W, ds, n)
        fpos, fl = interp_row(s_shift, P, left, y, bank, W, ds, n)
        fpos, fl = interp_row(s_shift, P,Edges left, y, bank, W, ds, n)
        fpos, fl = interp_row(s_shift, P, left, y, bank, W, ds, n)
        fpos, fl = interp_row(s_shift, P, left, y, bank, W, ds, n)
        fpos, f" + ex[".."]

It's clear I'm generating garbage again in the grid section (repeated lines). I need to stop, and rewrite the file cleanly and carefully, section by section, without the noise. The file hasn't been written (the tool call wasn't made — good, I was composing in thinking?). Actually the above is in my thinking block, not a tool call. Good. Let me now carefully write the actual file. I'll simplify where I was overcomplicating:

Walls: simpler construction per segment (continuous strip, not per-row boxes): for a run of rows [a, b), create per row 4 vertices (ib, it, ot, ob) and faces between consecutive rows: inner (ib_k, ib_k1, it_k1, it_k), top (it_k, it_k1, ot_k1, ot_k), outer (ot_k, ot_k1, ob_k1, ob_k). Then fix winding per face type by checking the face normal against the desired direction (computed once from the first segment).

Let me write the whole file properly now. I'll write helper `interp_row(s_pos)` that returns the interpolated row quantities (position, left, y, bank, W) at arc length s_pos (mod L) by linear interpolation between rows.

For the terrain ground function: `ground_y(xq, zq)` vectorized:
 - compute nearest spline row distance d and index k (chunked).
 - y_dem = terr.sample(lat, lon of the query).
 - side = sign(dot(q − P_k, left_k)); edge_y = y_k − side·edge_out·tan(bank) (approx the runoff surface at the edge).
 - runoff_y = edge_y − 0.12·clamp((d − edge_out)/RUNOFF_W, 0, 1)
 - if d ≤ edge_out + RUNOFF_W: y = runoff_y; elif d < edge_out + RUNOFF_W + 25: blend to y_dem; else y_dem.
 Also apply a slight smoothing to y_dem on the grid (3×3) to avoid single-pixel spikes — optional. Skip.

Terrain grid: cell size = max(8, ceil(max_extent / 450)); vertices (nx+1)(nz+1); triangles with consistent upward winding; normals from the grid gradient.

Let me write it all now, cleanly.</think>That draft got tangled in the walls and grid sections, so I'm rewriting the build script cleanly with simpler strip constructions for walls, an interpolated row helper for grid/prop placement, and a shared ground-height function so props and the terrain mesh agree.<tool_call>Write<arg_key>content</arg_key><arg_value>"""Build a playable track (track.json + track.glb) from the cached OSM centerline.

Usage:
    python3 tools/trackgen/build_track.py --track monza [--force]
    python3 tools/trackgen/build_track.py --all [--force]

Pipeline per track (deterministic):
  1. centerline.geojson (ordered, closed OSM loop) -> local plane (x east, z south, metres)
  2. centripetal Catmull-Rom spline, resampled at 2 m, closed (first row == last row)
  3. elevation from Mapzen Terrarium tiles (bilinear, 40 m moving average), cross-checked
     against Open-Meteo (Copernicus DEM); the result is recorded in track.json
  4. banking derived from the geometry (see banking_deg()), kerbs / gravel traps / walls
     derived from curvature, deterministic props (seed = sha256 of the track id)
  5. track.json (docs/ARCHITECTURE.md §3) + track.glb (meshes Road, Kerb, Grass, Sand, Walls,
     PitLane, Terrain; textures referenced by relative URI)
"""
from __future__ import annotations

import argparse
import json
import math
import random
import sys
import time
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import (ATTRIBUTION, M_PER_DEG, get_track, load_catalog, load_tracks,  # noqa: E402
                    out_dir, raw_dir, stable_seed, unproject, utc_now_iso)
from elevation import Terrarium, open_meteo  # noqa: E402
from glb import Material, Mesh, write_glb  # noqa: E402

SPLINE_SPACING = 2.0
KERB_W = 1.0
RUNOFF_W = 8.0
WALL_H = 1.1
WALL_T = 0.3
WALL_OUTER = 8.0          # outer wall: metres beyond the road (or kerb) edge
WALL_INNER = 6.0          # inner wall (another part of the track close by)
KERB_RADIUS = 250.0       # kerbs where the corner radius is below this
TRAP_RADIUS = 200.0       # gravel/sand trap on the outside of corners below this radius
WALL_RADIUS = 350.0       # outer wall on the outside of corners below this radius
TURN_RADIUS = 300.0       # turn detection threshold
G = 9.81
MU = 0.9                  # friction limit for the friction-limited corner speed
V_MAX = 85.0              # m/s (~306 km/h)
BANK_MAX_DEG = 10.0
TILE_ROAD, TILE_KERB, TILE_GROUND, TILE_WALL = 6.0, 1.0, 8.0, 4.0
PIT_W = 10.0
MATERIALS = {k: v for k, v in load_catalog()["materials"].items() if not k.startswith("_")}
PROP_IDS = ["barrier_concrete", "barrier_chainlink", "cone_traffic", "tire_stack", "tree_fir_01", "tree_pine_01",
            "tree_island_01", "tree_island_02", "grandstand_seat", "marshal_post", "sign_start", "flood_light",
            "boulder_01", "grass_medium_01", "electricity_pole"]


# ============================================================================ spline
def clean_loop(pts: np.ndarray, min_sep: float = 1.0) -> np.ndarray:
    out = [pts[0]]
    for p in pts[1:]:
        if np.linalg.norm(p - out[-1]) >= min_sep:
            out.append(p)
    if len(out) > 3 and np.linalg.norm(out[-1] - out[0]) < min_sep:
        out.pop()
    return np.asarray(out)


def _cr_segment(p0, p1, p2, p3, fine):
    def knot(a, b, t):
        return t + max(float(np.linalg.norm(b - a)), 1e-3) ** 0.5
    t0 = 0.0
    t1 = knot(p0, p1, t0)
    t2 = knot(p1, p2, t1)
    t3 = knot(p2, p3, t2)
    n_fine = max(2, int(math.ceil(float(np.linalg.norm(p2 - p1)) / fine)))
    out = []
    for k in range(n_fine):
        t = t1 + (t2 - t1) * k / n_fine
        a1 = (t1 - t) / (t1 - t0) * p0 + (t - t0) / (t1 - t0) * p1
        a2 = (t2 - t) / (t2 - t1) * p1 + (t - t1) / (t2 - t1) * p2
        a3 = (t3 - t) / (t3 - t2) * p2 + (t - t2) / (t3 - t2) * p3
        b1 = (t2 - t) / (t2 - t0) * a1 + (t - t0) / (t2 - t0) * a2
        b2 = (t3 - t) / (t3 - t1) * a2 + (t - t1) / (t3 - t1) * a3
        out.append((t2 - t) / (t2 - t1) * b1 + (t - t1) / (t2 - t1) * b2)
    return out


def _resample(dense: np.ndarray, ds: float, closed: bool):
    seg = np.linalg.norm(np.diff(dense, axis=0, append=dense[:1] if closed else dense[-1:]), axis=1)
    cum = np.concatenate([[0.0], np.cumsum(seg)])
    L = float(cum[-1])
    if closed:
        n = int(round(L / ds))
        dsf = L / n
        s = np.arange(n + 1) * dsf
    else:
        dsf = ds
        s = np.arange(0.0, L, ds)
        if s.size == 0:
            s = np.array([0.0])
    P = np.column_stack([np.interp(s, cum, dense[:, 0]), np.interp(s, cum, dense[:, 1])])
    if closed:
        P[-1] = P[0]
    return P, L, dsf, s


def catmull_rom_closed(pts: np.ndarray, ds: float = SPLINE_SPACING, fine: float = 0.25):
    m = len(pts)
    dense = []
    for i in range(m):
        dense.extend(_cr_segment(pts[(i - 1) % m], pts[i], pts[(i + 1) % m], pts[(i + 2) % m], fine))
    P, L, dsf, s = _resample(np.asarray(dense), ds, closed=True)
    return P, L, dsf, s


def catmull_rom_open(pts: np.ndarray, ds: float = SPLINE_SPACING, fine: float = 0.25):
    ext = np.vstack([pts[:1], pts, pts[-1:]])
    dense = []
    for i in range(1, len(ext) - 2):
        dense.extend(_cr_segment(ext[i - 1], ext[i], ext[i + 1], ext[i + 2], fine))
    dense.append(ext[-2])
    return _resample(np.asarray(dense), ds, closed=False)


# ============================================================================ curvature & features
def circ_smooth(a: np.ndarray, half: int) -> np.ndarray:
    if half <= 0:
        return a.copy()
    ext = np.concatenate([a[-half:], a, a[:half]])
    return np.convolve(ext, np.ones(2 * half + 1) / (2 * half + 1), mode="valid")


def curvature(P: np.ndarray, ds: float) -> np.ndarray:
    """Signed curvature (1/m) of the closed loop on its uniform grid; positive = left turn."""
    x = P[:-1, 0]
    y = -P[:-1, 1]                        # north-up plane
    xp = (np.roll(x, -1) - np.roll(x, 1)) / (2 * ds)
    yp = (np.roll(y, -1) - np.roll(y, 1)) / (2 * ds)
    xpp = (np.roll(x, -1) - 2 * x + np.roll(x, 1)) / ds ** 2
    ypp = (np.roll(y, -1) - 2 * y + np.roll(y, 1)) / ds ** 2
    den = (xp ** 2 + yp ** 2) ** 1.5
    return np.where(den > 1e-12, (xp * ypp - yp * xpp) / np.maximum(den, 1e-12), 0.0)


def dilate(mask: np.ndarray, before: int, after: int) -> np.ndarray:
    out = mask.copy()
    for k in range(1, before + 1):
        out |= np.roll(mask, k)
    for k in range(1, after + 1):
        out |= np.roll(mask, -k)
    return out


def runs(mask: np.ndarray) -> list[tuple[int, int]]:
    """Contiguous index runs of a circular boolean mask as (start, end_exclusive); a run that
    wraps has end > len(mask). Empty mask -> []."""
    n = len(mask)
    if not mask.any():
        return []
    if mask.all():
        return [(0, n)]
    starts = np.where(mask & ~np.roll(mask, 1))[0]
    out = []
    for st in starts:
        ln = 1
        while ln < n and mask[(st + ln) % n]:
            ln += 1
        out.append((int(st), int(st) + ln))
    return out


def detect_turns(kappa: np.ndarray, ds: float, radius: float = TURN_RADIUS, min_len_m: float = 12.0,
                 merge_gap_m: float = 15.0) -> list:
    """Turns = same-sign regions of |curvature| > 1/radius (smoothed over 20 m), at least
    min_len_m long; same-sign regions closer than merge_gap_m are merged."""
    n = len(kappa)
    k = circ_smooth(kappa, int(round(10.0 / ds)))
    mask = np.abs(k) > 1.0 / radius
    turns = []
    for a, b in runs(mask):
        sign = 0
        start = None
        for i in range(a, b):
            s = 1 if k[i % n] > 0 else -1
            if s != sign:
                if sign and start is not None and (i - start) * ds >= min_len_m:
                    turns.append([start % n, i % n, i - start, sign])
                sign, start = s, i
        if sign and start is not None and (b - start) * ds >= min_len_m:
            turns.append([start % n, b % n, b - start, sign])
    merged = []
    for t in turns:
        if merged and merged[-1][3] == t[3] and ((t[0] - merged[-1][1]) % n) * ds <= merge_gap_m:
            merged[-1][1] = t[1]
            merged[-1][2] += t[2]
        else:
            merged.append(list(t))
    return merged


def banking_deg(kappa: np.ndarray, ds: float) -> np.ndarray:
    """Banking per row (degrees, positive = right side raised), derived from geometry only.

    r = local (30 m smoothed) radius, v(r) = min(V_MAX, sqrt(MU*g*r)) = friction-limited
    corner speed, a = v^2/r the lateral acceleration at that speed. The ideal bank that
    would carry `a` entirely is atan(a/g); real circuits bank only part of it and never
    on straights, so:
        theta = BANK_MAX * min(1, a/(MU*g)) * (v/V_MAX)^2 * clamp((6000-r)/3000, 0, 1)
    which is 0 on straights, ~0.5 deg in a 50 m hairpin, ~5 deg at 400 m and peaks at
    r = V_MAX^2/(MU*g) ~ 818 m. (A pure friction-limit formula gives atan(MU) = 42 deg
    everywhere, so it is not used.) Heuristic, not a measurement."""
    k = circ_smooth(kappa, int(round(15.0 / ds)))
    r = np.where(np.abs(k) > 1e-9, 1.0 / np.maximum(np.abs(k), 1e-9), 1e9)
    v = np.minimum(V_MAX, np.sqrt(MU * G * r))
    a_lat = v ** 2 / r
    dead = np.clip((6000.0 - r) / 3000.0, 0.0, 1.0)
    theta = np.sign(k) * BANK_MAX_DEG * np.minimum(1.0, a_lat / (MU * G)) * (v / V_MAX) ** 2 * dead
    theta = circ_smooth(theta, int(round(20.0 / ds)))
    return np.clip(theta, -12.0, 12.0)


# ============================================================================ mesh helpers
def quad_indices(a, b, c, d):
    return np.column_stack([a, b, c]), np.column_stack([a, c, d])


def orient_up(idx: np.ndarray, pos: np.ndarray) -> np.ndarray:
    n = np.cross(pos[idx[:, 1]] - pos[idx[:, 0]], pos[idx[:, 2]] - pos[idx[:, 0]])
    if np.sum(n[:, 1]) < 0:
        idx = idx[:, [0, 2, 1]]
    return idx


def vertex_normals(idx: np.ndarray, pos: np.ndarray) -> np.ndarray:
    nrm = np.zeros_like(pos)
    fn = np.cross(pos[idx[:, 1]] - pos[idx[:, 0]], pos[idx[:, 2]] - pos[idx[:, 0]])
    for c in range(3):
        np.add.at(nrm, idx[:, c], fn)
    return nrm / np.maximum(np.linalg.norm(nrm, axis=1), 1e-9)[:, None]


def yaw_quat(dx: float, dz: float) -> list:
    """Quaternion (x, y, z, w) rotating the model so that its -Z forward points along (dx, dz)."""
    yaw = math.atan2(-dx, -dz)            # Godot: rotation.y = atan2(-dx, -dz)
    return [0.0, round(math.sin(yaw / 2), 6), 0.0, round(math.cos(yaw / 2), 6)]


# ============================================================================ build
def build(t: dict, force: bool = False) -> dict:
    tid = t["id"]
    rdir = raw_dir(tid)
    odir = out_dir(tid)
    lat0, lon0 = float(t["center_lat"]), float(t["center_lon"])
    kx = M_PER_DEG * math.cos(math.radians(lat0))
    fc = json.loads((rdir / "centerline.geojson").read_text(encoding="utf-8"))
    cl = fc["properties"]
    lats = np.array([c[1] for c in fc["geometry"]["coordinates"][:-1]])
    lons = np.array([c[0] for c in fc["geometry"]["coordinates"][:-1]])
    pts = clean_loop(np.column_stack([(lons - lon0) * kx, -(lats - lat0) * M_PER_DEG]))

    # ---- 2. spline
    P, L, ds, s = catmull_rom_closed(pts)
    n = len(P) - 1
    lat_s, lon_s = unproject(P[:, 0], P[:, 1], lat0, lon0)

    # ---- 3. elevation
    terr = Terrarium(rdir / "terrarium")
    y_raw = terr.sample(lat_s, lon_s)
    y = np.append(circ_smooth(y_raw[:-1], int(round(20.0 / ds))), 0.0)
    y[-1] = y[0]
    om_cache = rdir / "open_meteo.json"
    if force and om_cache.exists():
        om_cache.unlink()
    om = open_meteo(lats, lons, om_cache)
    tz_nodes = terr.sample(lats, lons)
    diff = np.abs(tz_nodes - om)
    elevation_check = {"mapzen_vs_open_meteo_max_diff_m": round(float(diff.max()), 2),
                       "mapzen_vs_open_meteo_mean_abs_diff_m": round(float(diff.mean()), 2),
                       "points": int(len(lats)),
                       "open_meteo_fetched_at": json.loads(om_cache.read_text(encoding="utf-8"))["fetched_at"]}

    # ---- 4. geometry-derived features
    kappa = curvature(P, ds)
    k_sm = circ_smooth(kappa, int(round(10.0 / ds)))
    outside_side = np.where(k_sm > 0, -1.0, 1.0)       # left turn -> outside is the right side
    bank = banking_deg(kappa, ds)
    turns = detect_turns(kappa, ds)
    base_w = float(t.get("width_m", 12.0))
    straight_mask = np.abs(k_sm) < 1.0 / 3000.0
    main_a, main_len = 0, 0
    for a, b in runs(straight_mask):
        if b - a > main_len:
            main_a, main_len = a, b - a
    if main_len * ds < 150:
        cs = circ_smooth(np.abs(kappa), int(round(75.0 / ds)))
        main_a, main_len = int(np.argmin(cs)) - 75, 150
    widen = np.zeros(n)
    widen[(main_a + np.arange(main_len)) % n] = 1.0
    widen = circ_smooth(widen, int(round(25.0 / ds)))
    W = np.full(n + 1, base_w)
    if base_w < 13.0:
        W[:n] = base_w + widen * min(1.0, 13.0 - base_w)
        W[n] = W[0]
    kerb_flag = circ_smooth(dilate(np.abs(k_sm) > 1.0 / KERB_RADIUS, int(round(15.0 / ds)), int(round(30.0 / ds))).astype(float), 2)
    trap_side = circ_smooth(np.where(np.abs(k_sm) > 1.0 / TRAP_RADIUS, outside_side, 0.0), 2)

    left, tan = lat_vecs(P)
    heading = np.arctan2(tan[:, 0], -tan[:, 2])         # 0 = -Z (north), +pi/2 = +X (east)

    # row interpolation helper (arc length -> row values)
    def interp_row(s_pos):
        f = (s_pos % L) / ds
        k0 = int(math.floor(f)) % n
        k1 = (k0 + 1) % n
        a = f - math.floor(f)
        return (P[k0] * (1 - a) + P[k1] * a, left[k0] * (1 - a) + left[k1] * a,
                y[k0] * (1 - a) + y[k1] * a, bank[k0] * (1 - a) + bank[k1] * a, W[k0] * (1 - a) + W[k1] * a)

    def surface_y(k_idx, d):
        return y[k_idx] - d * math.tan(math.radians(bank[k_idx]))

    def world(k_idx, d):
        return np.array([P[k_idx, 0] + left[k_idx, 0] * d, surface_y(k_idx, d), P[k_idx, 1] + left[k_idx, 2] * d])

    edge_out = W / 2 + KERB_W * kerb_flag
    rows = np.arange(n + 1)

    # ---- Road mesh (4 vertices across)
    d_off = np.column_stack([-W / 2 - KERB_W * kerb_flag, -W / 2, W / 2, W / 2 + KERB_W * kerb_flag])
    road_pos = np.zeros((n + 1, 4, 3))
    for j in range(4):
        road_pos[:, j, 0] = P[:, 0] + left[:, 0] * d_off[:, j]
        road_pos[:, j, 1] = y - d_off[:, j] * np.tan(np.radians(bank))
        road_pos[:, j, 2] = P[:, 1] + left[:, 2] * d_off[:, j]
    tile = L / max(1, round(L / TILE_ROAD))              # integer number of tiles: v is continuous at the seam
    road_uv = np.zeros((n + 1, 4, 2))
    road_uv[..., 0] = (d_off + W[:, None] / 2) / W[:, None]
    road_uv[..., 1] = (rows * ds / tile)[:, None]
    vid = np.arange((n + 1) * 4).reshape(n + 1, 4)
    idx = []
    for j in range(3):
        t1, t2 = quad_indices(vid[:-1, j], vid[:-1, j + 1], vid[1:, j + 1], vid[1:, j])
        idx += [t1, t2]
    road_idx = orient_up(np.vstack(idx), road_pos.reshape(-1, 3))
    tanv = np.column_stack([np.gradient(P[:, 0]), np.gradient(y), np.gradient(P[:, 1])])
    tanv /= np.maximum(np.linalg.norm(tanv, axis=1), 1e-9)[:, None]
    latv = left.copy()
    latv[:, 1] = -np.tan(np.radians(bank))
    nrm = np.cross(latv, tanv)
    nrm /= np.maximum(np.linalg.norm(nrm, axis=1), 1e-9)[:, None]
    nrm[nrm[:, 1] < 0] *= -1
    road = Mesh("Road", road_pos.reshape(-1, 3).astype(np.float32), np.repeat(nrm[:, None, :], 4, axis=1).reshape(-1, 3).astype(np.float32),
                road_uv.reshape(-1, 2).astype(np.float32), road_idx.astype(np.uint32))

    # ---- Kerb mesh (independent 1 m quads, red/white through COLOR_0)
    kerb_pos, kerb_uv, kerb_col, kerb_idx = [], [], [], []
    vb = 0
    red, white = np.array([0.72, 0.06, 0.05, 1.0]), np.array([0.92, 0.92, 0.90, 1.0])
    for side in (1.0, -1.0):
        on = kerb_flag[:n] > 0.5
        for a, b in runs(on):
            for k in range(a, b):
                k0, k1 = k % n, (k + 1) % n
                if not (on[k0] and on[k1]):
                    continue
                for half in (0, 1):
                    f0, f1 = half / 2.0, (half + 1) / 2.0
                    q = []
                    for f in (f0, f1):
                        pin = world(k0, side * W[k0] / 2) * (1 - f) + world(k1, side * W[k1] / 2) * f
                        pout = world(k0, side * (W[k0] / 2 + KERB_W)) * (1 - f) + world(k1, side * (W[k1] / 2 + KERB_W)) * f
                        pin[1] += 0.015
                        pout[1] += 0.045
                        q += [pin, pout]
                    quadp = np.array(q)                       # in0, out0, in1, out1
                    s_mid = (k + (f0 + f1) / 2) * ds
                    col = red if int(math.floor(s_mid / TILE_KERB)) % 2 == 0 else white
                    kerb_pos.append(quadp)
                    kerb_col.append(np.tile(col, (4, 1)))
                    kerb_uv.append(np.array([[0.0, s_mid / TILE_KERB], [1.0, s_mid / TILE_KERB],
                                             [0.0, s_mid / TILE_KERB], [1.0, s_mid / TILE_KERB]]))
                    t1, t2 = quad_indices(np.array([vb]), np.array([vb + 1]), np.array([vb + 3]), np.array([vb + 2]))
                    kerb_idx += [t1, t2]
                    vb += 4
    if kerb_pos:
        kerb_pos = np.vstack(kerb_pos)
        kerb_idx = orient_up(np.vstack(kerb_idx), kerb_pos)
        kerb = Mesh("Kerb", kerb_pos.astype(np.float32), vertex_normals(kerb_idx, kerb_pos).astype(np.float32),
                    np.vstack(kerb_uv).astype(np.float32), kerb_idx.astype(np.uint32), colors=np.vstack(kerb_col).astype(np.float32))
    else:
        kerb = Mesh("Kerb", np.zeros((0, 3), np.float32), np.zeros((0, 3), np.float32), np.zeros((0, 2), np.float32),
                    np.zeros((0, 3), np.uint32), colors=np.zeros((0, 4), np.float32))

    # ---- Runoff strips: Grass everywhere, Sand (gravel/sand) on the outside of tight corners
    tile8 = L / max(1, round(L / TILE_GROUND))
    strips = {"Grass": ([], [], []), "Sand": ([], [], [])}
    for side in (1.0, -1.0):
        for k in range(n):
            k1 = k + 1
            a, b = world(k, side * edge_out[k]), world(k, side * (edge_out[k] + RUNOFF_W))
            c, d = world(k1, side * (edge_out[k1] + RUNOFF_W)), world(k1, side * edge_out[k1])
            b[1] -= 0.12
            c[1] -= 0.12
            name = "Sand" if trap_side[k] * side > 0.5 else "Grass"
            pos_l, uv_l, idx_l = strips[name]
            vb = len(pos_l) * 4
            pos_l.append(np.array([a, b, c, d]))
            uv_l.append(np.array([[0.0, k * ds / tile8], [RUNOFF_W / TILE_GROUND, k * ds / tile8],
                                  [RUNOFF_W / TILE_GROUND, (k + 1) * ds / tile8], [0.0, (k + 1) * ds / tile8]]))
            t1, t2 = quad_indices(np.array([vb]), np.array([vb + 1]), np.array([vb + 2]), np.array([vb + 3]))
            idx_l += [t1, t2]
    meshes = [road, kerb]
    for name, (pos_l, uv_l, idx_l) in strips.items():
        if pos_l:
            pos = np.vstack(pos_l)
            idx = orient_up(np.vstack(idx_l), pos)
            meshes.append(Mesh(name, pos.astype(np.float32), vertex_normals(idx, pos).astype(np.float32),
                               np.vstack(uv_l).astype(np.float32), idx.astype(np.uint32)))
        else:
            meshes.append(Mesh(name, np.zeros((0, 3), np.float32), np.zeros((0, 3), np.float32), np.zeros((0, 2), np.float32),
                               np.zeros((0, 3), np.uint32)))

    # ---- Walls
    wall_flags = np.zeros((n, 2), dtype=bool)             # [:,0] left, [:,1] right
    outer_mask = dilate(np.abs(k_sm) > 1.0 / WALL_RADIUS, int(round(10.0 / ds)), int(round(10.0 / ds)))
    for k in range(n):
        if outer_mask[k]:
            wall_flags[k, 0 if outside_side[k] > 0 else 1] = True
    lim = base_w + 2 * WALL_INNER + 2.0
    close = np.zeros(n, dtype=bool)
    Pn = P[:n]
    for k0 in range(0, n, 400):
        blk = Pn[k0:k0 + 400]
        d2 = ((blk[:, None, :] - Pn[None, :, :]) ** 2).sum(-1)
        for i in range(len(blk)):
            kk = k0 + i
            far = np.abs(((np.arange(n) - kk + n // 2) % n) - n // 2) > 25   # > 50 m apart along the track
            dist = np.sqrt(d2[i])
            m = far & (dist < lim)
            if m.any():
                close[kk] = True
                j = int(np.argmin(np.where(far, dist, np.inf)))
                dot = left[kk, 0] * (Pn[j, 0] - Pn[kk, 0]) + left[kk, 2] * (Pn[j, 1] - Pn[kk, 1])
                wall_flags[kk, 0 if dot > 0 else 1] = True
    gs_side = grandstand_side(rdir, P, left, lat0, lon0, kx)
    for k in range(main_len):
        wall_flags[(main_a + k) % n, 0 if gs_side > 0 else 1] = True
    wall_pos, wall_uv, wall_idx = [], [], []
    wvb = 0
    for side_i, side in ((0, 1.0), (1, -1.0)):
        for a, b in runs(wall_flags[:, side_i]):
            if (b - a) * ds < 20.0:
                continue
            for k in range(a, b):
                k0, k1 = k % n, (k + 1) % n
                d0 = side * (edge_out[k0] + (WALL_INNER if close[k0] else WALL_OUTER))
                d1 = side * (edge_out[k1] + (WALL_INNER if close[k1] else WALL_OUTER))
                ib0, ib1 = world(k0, d0), world(k1, d1)
                ob0, ob1 = world(k0, d0 + side * WALL_T), world(k1, d1 + side * WALL_T)
                ob0[1], ob1[1] = ib0[1], ib1[1]
                v = np.array([ib0, ib0 + [0, WALL_H, 0], ob0 + [0, WALL_H, 0], ob0,
                              ib1, ib1 + [0, WALL_H, 0], ob1 + [0, WALL_H, 0], ob1])
                s0, s1 = k * ds / TILE_WALL, (k + 1) * ds / TILE_WALL
                vuv = np.array([[0.0, s0], [1.0, s0], [1.0 + WALL_T / TILE_WALL, s0], [0.0, s0],
                                [0.0, s1], [1.0, s1], [1.0 + WALL_T / TILE_WALL, s1], [0.0, s1]])
                # faces: inner (toward the track), top, outer
                faces = [((0, 4, 5, 1), -side * np.array([left[k0, 0], 0.0, left[k0, 2]])),
                         ((1, 5, 6, 2), np.array([0.0, 1.0, 0.0])),
                         ((2, 6, 7, 3), side * np.array([left[k0, 0], 0.0, left[k0, 2]]))]
                for (i0, i1, i2, i3), want in faces:
                    nn = np.cross(v[i1] - v[i0], v[i2] - v[i0])
                    if np.dot(nn, want) < 0:
                        i0, i1, i2, i3 = i0, i3, i2, i1
                    t1, t2 = quad_indices(np.array([wvb + i0]), np.array([wvb + i1]), np.array([wvb + i2]), np.array([wvb + i3]))
                    wall_idx += [t1, t2]
                wall_pos.append(v)
                wall_uv.append(vuv)
                wvb += 8
    if wall_pos:
        wall_pos = np.vstack(wall_pos)
        wall_idx = np.vstack(wall_idx)
        walls = Mesh("Walls", wall_pos.astype(np.float32), vertex_normals(wall_idx, wall_pos).astype(np.float32),
                     np.vstack(wall_uv).astype(np.float32), wall_idx.astype(np.uint32))
    else:
        walls = Mesh("Walls", np.zeros((0, 3), np.float32), np.zeros((0, 3), np.float32), np.zeros((0, 2), np.float32), np.zeros((0, 3), np.uint32))
    meshes.append(walls)

    # ---- Pit lane (optional: only where OSM has pit lane ways)
    pit = build_pitlane(rdir, terr, lat0, lon0, kx)
    if pit is not None:
        meshes.append(pit)

    # ---- Terrain skirt from the same DEM, carved under the road corridor
    terrain, ground_y = build_terrain(t, P, left, y, bank, edge_out, terr, lat0, lon0, kx)
    meshes.append(terrain)

    # ---- GLB
    materials = {
        "Road": Material("Road", MATERIALS["Road"]),
        "Kerb": Material("Kerb", MATERIALS["Kerb"], vertex_colors=True),
        "Grass": Material("Grass", MATERIALS["Grass"], double_sided=True),
        "Sand": Material("Sand", MATERIALS["Sand"], double_sided=True),
        "Walls": Material("Walls", MATERIALS["Walls"], double_sided=True),
        "PitLane": Material("PitLane", MATERIALS["PitLane"]),
        "Terrain": Material("Terrain", MATERIALS["Terrain"]),
    }
    glb_path = odir / "track.glb"
    glb_summary = write_glb(glb_path, [(m, materials[m.name]) for m in meshes if len(m.positions) and len(m.indices)])

    # ---- Props
    props = place_props(t, P, left, heading, y, bank, W, edge_out, turns, outside_side, main_a, main_len, gs_side,
                        wall_flags, close, rdir, lat0, lon0, kx, ds, n, L, ground_y, interp_row, terr)

    # ---- track.json
    spline = []
    for i in range(n + 1):
        spline.append([round(float(P[i, 0]), 3), round(float(y[i]), 2), round(float(P[i, 1]), 3),
                       round(float(left[i, 0]), 4), 0.0, round(float(left[i, 2]), 4), round(float(bank[i]), 2)])
    spline[-1] = list(spline[0])
    off_m = float(t["official_length_km"]) * 1000.0
    grid = []
    for i in range(20):
        row, side = divmod(i, 2)
        s_off = (8.0 + 8.0 * row + (4.0 if side == 1 else 0.0))
        p, l, yy, b, w = interp_row(-s_off)
        lat = 2.5 if side == 0 else -2.5
        pos = np.array([p[0] + l[0] * lat, 0.0, p[1] + l[2] * lat])
        pos[1] = yy - lat * math.tan(math.radians(b))
        tx, tz = -l[2], l[0]                          # travel direction = left rotated -90 deg
        grid.append([round(float(pos[0]), 3), round(float(pos[1]), 2), round(float(pos[2]), 3), round(float(math.atan2(tx, -tz)), 5)])
    props_total = int(sum(len(v) for v in props.values()))
    allpos = np.vstack([m.positions for m in meshes if len(m.positions)])
    glat, glon = unproject(P[:, 0], P[:, 1], lat0, lon0)
    data = {
        "id": tid, "name": t["name"], "country": t["country"], "city": t["city"],
        "osm": {
            "relation_id": t["osm"].get("relation_id"),
            "way_ids": cl["osm"]["way_ids"],
            "pit_lane_way_ids": cl["osm"].get("pit_lane_way_ids", []),
            "start_node_id": cl["osm"]["start_node_id"],
            "start_method": cl["osm"]["start_method"],
            "way_count": cl["osm"]["way_count"], "node_count": cl["osm"]["node_count"],
            "highway": "raceway", "fetched_at": cl["fetch"]["fetched_at"], "source": cl["fetch"]["source"],
            "osm_base_timestamp": cl["fetch"].get("osm_base_timestamp"),
            "direction": cl["direction"], "osm_way_order_direction": cl.get("osm_way_order_direction"),
            "osm_oneway_reversed": cl.get("osm_oneway_reversed", False),
            "unused_alternate_way_ids": cl.get("unused_alternate_way_ids", []),
            "bbox": t["bbox"],
        },
        "elevation_source": "Mapzen Terrarium tiles z14 (AWS Open Data; Copernicus DEM GLO-90 / SRTM / NED blend), bilinear, 40 m moving average",
        "elevation_check": elevation_check,
        "attribution": ATTRIBUTION,
        "license": "ODbL-1.0",
        "length_m": round(L, 1), "width_m": base_w, "laps_default": int(min(8, max(3, round(25.0 / (L / 1000.0))))),
        "start_heading_deg": round(float(math.degrees(heading[0])), 2),
        "banking": "derived from geometry, not measured (see tools/trackgen/build_track.py banking_deg)",
        "banking_max_deg": round(float(np.abs(bank).max()), 2),
        "official_length_km": float(t["official_length_km"]), "official_turns": int(t["official_turns"]),
        "length_error_pct": round((L - off_m) / off_m * 100.0, 2),
        "turns_detected": len(turns),
        "spline": spline,
        "grid": grid,
        "sectors": [0.33, 0.66],
        "props": props,
        "props_total": props_total,
        "glb": "track.glb",
        "glb_meshes": glb_summary,
        "materials": {k: v for k, v in MATERIALS.items() if k in glb_summary},
        "bounds": [[round(float(v), 2) for v in allpos.min(axis=0)], [round(float(v), 2) for v in allpos.max(axis=0)]],
        "geo_bounds": [[round(float(glat.min()), 6), round(float(glon.min()), 6)], [round(float(glat.max()), 6), round(float(glon.max()), 6)]],
        "elevation_range_m": [round(float(y.min()), 1), round(float(y.max()), 1)],
        "generated_at": utc_now_iso(),
        "generator": "tools/trackgen/build_track.py",
    }
    (odir / "track.json").write_text(json.dumps(data), encoding="utf-8")
    print(f"== {tid}: {L/1000:.3f} km ({data['length_error_pct']:+.2f} % vs official), {n + 1} spline rows, "
          f"{len(turns)} turns (official {t['official_turns']}), elev {y.min():.0f}-{y.max():.0f} m "
          f"(max diff vs Open-Meteo {elevation_check['mapzen_vs_open_meteo_max_diff_m']} m), bank max {np.abs(bank).max():.1f} deg, "
          f"{props_total} props, GLB {glb_path.stat().st_size/1e6:.1f} MB")
    return data


def lat_vecs(P: np.ndarray):
    t = np.zeros_like(P)
    t[:-1] = P[1:] - P[:-1]
    t[-1] = t[0]
    t3 = np.column_stack([t[:, 0], np.zeros(len(t)), t[:, 1]])
    t3 /= np.maximum(np.linalg.norm(t3, axis=1), 1e-9)[:, None]
    return np.cross(np.array([0.0, 1.0, 0.0]), t3), t3


# ============================================================================ pit lane / terrain
def build_pitlane(rdir: Path, terr: Terrarium, lat0: float, lon0: float, kx: float):
    pf = rdir / "pitlane.geojson"
    if not pf.exists():
        return None
    coords = json.loads(pf.read_text(encoding="utf-8"))["geometry"]["coordinates"]
    if len(coords) < 2:
        return None
    lat = np.array([c[1] for c in coords])
    lon = np.array([c[0] for c in coords])
    pts = clean_loop(np.column_stack([(lon - lon0) * kx, -(lat - lat0) * M_PER_DEG]), 1.0)
    if len(pts) < 3:
        return None
    Q, Lq, dsq, sq = catmull_rom_open(pts)
    if Lq < 100.0:
        return None
    qlat, qlon = unproject(Q[:, 0], Q[:, 1], lat0, lon0)
    yq = terr.sample(qlat, qlon)
    if len(yq) > 5:
        yq = np.convolve(np.pad(yq, 2, mode="edge"), np.ones(5) / 5, mode="valid")
    m = len(Q)
    tang = np.zeros_like(Q)
    tang[:-1] = Q[1:] - Q[:-1]
    tang[-1] = tang[-2]
    tang /= np.maximum(np.linalg.norm(tang, axis=1), 1e-9)[:, None]
    lft = np.column_stack([tang[:, 1], -tang[:, 0]])
    pos = np.zeros((m, 2, 3))
    pos[:, 0, 0] = Q[:, 0] + lft[:, 0] * PIT_W / 2
    pos[:, 0, 2] = Q[:, 1] + lft[:, 1] * PIT_W / 2
    pos[:, 1, 0] = Q[:, 0] - lft[:, 0] * PIT_W / 2
    pos[:, 1, 2] = Q[:, 1] - lft[:, 1] * PIT_W / 2
    pos[:, :, 1] = yq[:, None] + 0.02
    uv = np.zeros((m, 2, 2))
    uv[:, 0] = np.column_stack([np.zeros(m), sq / 6.0])
    uv[:, 1] = np.column_stack([np.ones(m), sq / 6.0])
    a, b = np.arange(0, 2 * m, 2), np.arange(1, 2 * m, 2)
    t1, t2 = quad_indices(a[:-1], b[:-1], b[1:], a[1:])
    idx = orient_up(np.vstack([t1, t2]), pos.reshape(-1, 3))
    return Mesh("PitLane", pos.reshape(-1, 3).astype(np.float32), np.tile([0.0, 1.0, 0.0], (2 * m, 1)).astype(np.float32),
                uv.reshape(-1, 2).astype(np.float32), idx.astype(np.uint32))


def build_terrain(t: dict, P, left, y, bank, edge_out, terr: Terrarium, lat0, lon0, kx):
    """DEM skirt around the track (bbox + 150 m). Vertices inside the road corridor are
    lowered below the road surface so the skirt never pokes through the track; props use the
    same ground_y() so they sit exactly on it."""
    s_, w_, n_, e_ = t["bbox"]
    margin = 150.0
    x0, x1 = (w_ - lon0) * kx - margin, (e_ - lon0) * kx + margin
    z0, z1 = -(n_ - lat0) * M_PER_DEG - margin, -(s_ - lat0) * M_PER_DEG + margin
    cell = max(8.0, math.ceil(max(x1 - x0, z1 - z0) / 250.0))   # <= ~62k vertices
    nx, nz = int(math.ceil((x1 - x0) / cell)) + 1, int(math.ceil((z1 - z0) / cell)) + 1
    gx = x0 + np.arange(nx) * cell
    gz = z0 + np.arange(nz) * cell
    GX, GZ = np.meshgrid(gx, gz)
    base_w = float(t.get("width_m", 12.0))

    def ground_y(qx, qz):
        qx = np.atleast_1d(qx)
        qz = np.atleast_1d(qz)
        qlat, qlon = unproject(qx, qz, lat0, lon0)
        y_dem = terr.sample(qlat, qlon)
        Pn, Ln = P[:len(P) - 1], left[:len(P) - 1]
        best_d = np.full(len(qx), np.inf)
        best_k = np.zeros(len(qx), dtype=int)
        for k0 in range(0, len(Pn), 500):
            blk = Pn[k0:k0 + 500]
            d2 = (qx[:, None] - blk[None, :, 0]) ** 2 + (qz[:, None] - blk[None, :, 1]) ** 2
            j = d2.argmin(axis=1)
            dmin = d2[np.arange(len(qx)), j]
            upd = dmin < best_d
            best_d[upd] = dmin[upd]
            best_k[upd] = j[upd] + k0
        dist = np.sqrt(best_d)
        k = best_k
        dot = (qx - Pn[k, 0]) * Ln[k, 0] + (qz - Pn[k, 1]) * Ln[k, 2]
        side = np.where(dot >= 0, 1.0, -1.0)
        eo = edge_out[k]
        edge_y = y[k] - side * eo * np.tan(np.radians(bank[k]))
        runoff_y = edge_y - 0.12 * np.clip((dist - eo) / RUNOFF_W, 0.0, 1.0)
        inner = eo + RUNOFF_W
        blend = np.clip((dist - inner) / 25.0, 0.0, 1.0)
        out = runoff_y * (1.0 - blend) + y_dem * blend
        # carve: inside the corridor the skirt sits below the runoff surface
        out = np.where(dist <= inner, runoff_y - 0.4, out)
        return out

    GY = ground_y(GX.ravel(), GZ.ravel()).reshape(nz, nx)
    pos = np.column_stack([GX.ravel(), GY.ravel(), GZ.ravel()]).astype(np.float32)
    vid = np.arange(nx * nz).reshape(nz, nx)
    a, b, c, d = vid[:-1, :-1].ravel(), vid[:-1, 1:].ravel(), vid[1:, 1:].ravel(), vid[1:, :-1].ravel()
    t1, t2 = quad_indices(a, b, c, d)
    idx = orient_up(np.vstack([t1, t2]), pos)
    uv = np.column_stack([GX.ravel() / TILE_GROUND, GZ.ravel() / TILE_GROUND]).astype(np.float32)
    return Mesh("Terrain", pos, vertex_normals(idx, pos).astype(np.float32), uv, idx.astype(np.uint32)), ground_y


def grandstand_side(rdir: Path, P, left, lat0, lon0, kx) -> float:
    """+1 (left of travel) or -1: the side opposite the pit lane when OSM has one, else +1."""
    pf = rdir / "pitlane.geojson"
    if not pf.exists():
        return 1.0
    coords = np.array([c for c in json.loads(pf.read_text(encoding="utf-8"))["geometry"]["coordinates"]])
    if len(coords) < 2:
        return 1.0
    q = np.column_stack([(coords[:, 0] - lon0) * kx, -(coords[:, 1] - lat0) * M_PER_DEG])
    Pn, Ln = P[:len(P) - 1], left[:len(P) - 1]
    d2 = (q[:, None, 0] - Pn[None, :, 0]) ** 2 + (q[:, None, 1] - Pn[None, :, 1]) ** 2
    j = d2.argmin(axis=1)
    dot = (q[:, 0] - Pn[j, 0]) * Ln[j, 0] + (q[:, 1] - Pn[j, 1]) * Ln[j, 2]
    return -1.0 if np.median(dot) > 0 else 1.0


# ============================================================================ props
def place_props(t, P, left, heading, y, bank, W, edge_out, turns, outside_side, main_a, main_len, gs_side,
                wall_flags, close, rdir, lat0, lon0, kx, ds, n, L, ground_y, interp_row, terr) -> dict:
    rng = random.Random(stable_seed(t["id"]))
    props = {pid: [] for pid in PROP_IDS}
    flora = t.get("flora", {"tree_fir_01": 0.25, "tree_pine_01": 0.25, "tree_island_01": 0.25, "tree_island_02": 0.25})
    tree_ids = [k for k in flora if k in PROP_IDS]
    tree_w = [flora[k] for k in tree_ids]

    def add(pid, x, yy, z, yaw_dx, yaw_dz, scale):
        props[pid].append([round(float(x), 3), round(float(yy), 3), round(float(z), 3)] + yaw_quat(yaw_dx, yaw_dz) + [round(float(scale), 3)])

    def toward_track(k, side):
        return -side * np.array([left[k, 0], 0.0, left[k, 2]])

    # ---- distance-to-spline helpers for scatter placement
    Pn, Ln = P[:n], left[:n]

    def nearest(qx, qz):
        d2 = (qx[:, None] - Pn[None, :, 0]) ** 2 + (qz[:, None] - Pn[None, :, 1]) ** 2
        j = d2.argmin(axis=1)
        return np.sqrt(d2[np.arange(len(qx)), j]), j

    def scatter(count_max, d_min, d_max, min_sp, tries):
        chosen = []
        grid = {}
        s_, w_, n_, e_ = t["bbox"]
        cs = min_sp
        for _ in range(tries):
            x = rng.uniform((w_ - lon0) * kx - 70.0, (e_ - lon0) * kx + 70.0)
            z = rng.uniform(-(n_ - lat0) * M_PER_DEG - 70.0, -(s_ - lat0) * M_PER_DEG + 70.0)
            d, k = nearest(np.array([x]), np.array([z]))
            d = float(d[0])
            if d < d_min or d > d_max:
                continue
            gx, gz = int(x // cs), int(z // cs)
            ok = True
            for ax in (gx - 1, gx, gx + 1):
                for az in (gz - 1, gz, gz + 1):
                    for (px, pz) in grid.get((ax, az), []):
                        if (px - x) ** 2 + (pz - z) ** 2 < min_sp ** 2:
                            ok = False
            if not ok:
                continue
            grid.setdefault((gx, gz), []).append((x, z))
            chosen.append((x, z, d, int(k[0])))
            if len(chosen) >= count_max:
                break
        return chosen

    # ---- trees / grass / boulders
    for x, z, d, k in scatter(400, 15.0, 60.0, 12.0, 20000):
        pid = rng.choices(tree_ids, weights=tree_w)[0]
        ang = rng.uniform(0, 2 * math.pi)
        add(pid, x, ground_y(x, z), z, math.cos(ang), math.sin(ang), rng.uniform(0.8, 1.3))
    for x, z, d, k in scatter(300, 12.0, 25.0, 4.0, 12000):
        ang = rng.uniform(0, 2 * math.pi)
        add("grass_medium_01", x, ground_y(x, z), z, math.cos(ang), math.sin(ang), rng.uniform(0.7, 1.2))
    for x, z, d, k in scatter(40, 20.0, 50.0, 15.0, 4000):
        ang = rng.uniform(0, 2 * math.pi)
        add("boulder_01", x, ground_y(x, z), z, math.cos(ang), math.sin(ang), rng.uniform(0.6, 1.6))

    # ---- walls: concrete barriers 0.2 m in front of the wall (track side), every 4 m
    barrier_rows = set()
    for side_i, side in ((0, 1.0), (1, -1.0)):
        for a, b in runs(wall_flags[:, side_i]):
            if (b - a) * ds < 20.0:
                continue
            k = a
            while k < b:
                barrier_rows.add((k % n, side))
                k += 2                                   # every 4 m (2 m rows)
    for k, side in sorted(barrier_rows):
        d = side * (edge_out[k] + (WALL_INNER if close[k] else WALL_OUTER) - 0.2)
        p = np.array([P[k, 0] + left[k, 0] * d, 0.0, P[k, 1] + left[k, 2] * d])
        p[1] = y[k] - d * math.tan(math.radians(bank[k]))
        f = toward_track(k, side)
        add("barrier_concrete", p[0], p[1], p[2], f[0], f[2], 1.0)

    # ---- grandstands: 3 blocks x 3 rows x 24 seats along the main straight behind the wall
    seat_rows = []
    block_starts = []
    for blk in range(3):
        s0 = main_a * ds + 10.0 + blk * 30.0          # each block 24 m long with 6 m gaps, along the main straight
        block_starts.append(s0)
        for seat in range(24):
            s_pos = s0 - seat * 1.0
            for row in range(3):
                p, l, yy, b, w = interp_row(s_pos)
                d = gs_side * (w / 2 + WALL_OUTER + 2.0 + row * 2.0)
                pos = np.array([p[0] + l[0] * d, 0.0, p[1] + l[2] * d])
                gy = ground_y(pos[0], pos[2])
                f = toward_track(0, gs_side)
                add("grandstand_seat", pos[0], gy + row * 0.5, pos[2], f[0], f[2], 1.0)
                seat_rows.append((s_pos, row))
    # chain-link fence in front of each grandstand block (behind the wall, every 4 m)
    for s0 in block_starts:
        for j in range(0, 25, 4):
            p, l, yy, b, w = interp_row(s0 - j)
            d = gs_side * (w / 2 + WALL_OUTER + 1.0)
            pos = np.array([p[0] + l[0] * d, 0.0, p[1] + l[2] * d])
            f = toward_track(0, gs_side)
            add("barrier_chainlink", pos[0], ground_y(pos[0], pos[2]), pos[2], f[0], f[2], 1.0)

    # ---- start/finish gantry signs (both sides), flood lights and utility poles on the main straight
    p, l, yy, b, w = interp_row(0.0)
    for side in (1.0, -1.0):
        d = side * (w / 2 + 2.5)
        pos = np.array([p[0] + l[0] * d, 0.0, p[1] + l[2] * d])
        f = toward_track(0, side)
        add("sign_start", pos[0], yy - d * math.tan(math.radians(b)), pos[2], f[0], f[2], 1.0)
    light_s = 0.0
    poles = 0
    while light_s < main_len * ds and light_s < 2000.0:
        for side in (1.0, -1.0):
            p, l, yy, b, w = interp_row(main_a * ds + light_s)
            d = side * (w / 2 + 10.0)
            pos = np.array([p[0] + l[0] * d, 0.0, p[1] + l[2] * d])
            f = toward_track(0, side)
            add("flood_light", pos[0], ground_y(pos[0], pos[2]), pos[2], f[0], f[2], 1.0)
        light_s += 250.0
    pole_s = 0.0
    while pole_s < main_len * ds and poles < 8:
        side = 1.0 if poles % 2 == 0 else -1.0
        p, l, yy, b, w = interp_row(main_a * ds + pole_s)
        d = side * (w / 2 + 12.0)
        pos = np.array([p[0] + l[0] * d, 0.0, p[1] + l[2] * d])
        f = toward_track(0, side)
        add("electricity_pole", pos[0], ground_y(pos[0], pos[2]), pos[2], f[0], f[2], 1.0)
        poles += 1
        pole_s += 120.0

    # ---- marshal posts every ~350 m, alternating sides, at the wall line
    s_pos = 175.0
    side = 1.0
    while s_pos < L:
        k = int(round(s_pos / ds)) % n
        d = side * (edge_out[k] + WALL_OUTER + 0.5)
        pos = np.array([P[k, 0] + left[k, 0] * d, 0.0, P[k, 1] + left[k, 2] * d])
        f = toward_track(k, side)
        add("marshal_post", pos[0], ground_y(pos[0], pos[2]), pos[2], f[0], f[2], 1.0)
        s_pos += 350.0
        side = -side

    # ---- tyre stacks at the outside of corner exits, cones at apexes and at the pit entry
    for a, b, ln, sign in turns:
        k_exit = (b + int(round(10.0 / ds))) % n
        side = outside_side[k_exit]
        count = rng.randint(3, 5)
        for i in range(count):
            k = (k_exit + i) % n
            d = side * (edge_out[k] + WALL_OUTER + 1.5)
            pos = np.array([P[k, 0] + left[k, 0] * d, 0.0, P[k, 1] + left[k, 2] * d])
            ang = rng.uniform(0, 2 * math.pi)
            add("tire_stack", pos[0], ground_y(pos[0], pos[2]), pos[2], math.cos(ang), math.sin(ang), 1.0)
        k_apex = (a + ln // 2) % n
        side_in = -outside_side[k_apex]
        for i in range(3):
            k = (k_apex + i - 1) % n
            d = side_in * (edge_out[k] + WALL_OUTER + 1.0)
            pos = np.array([P[k, 0] + left[k, 0] * d, 0.0, P[k, 1] + left[k, 2] * d])
            ang = rng.uniform(0, 2 * math.pi)
            add("cone_traffic", pos[0], ground_y(pos[0], pos[2]), pos[2], math.cos(ang), math.sin(ang), 1.0)
    pf = rdir / "pitlane.geojson"
    if pf.exists():
        coords = json.loads(pf.read_text(encoding="utf-8"))["geometry"]["coordinates"]
        # pit entry = the end of the pit lane path that lies first in travel order is unknown here;
        # place cones at both pit-lane ends (3 each), 6 m to the side of the road
        for c in (coords[0], coords[-1]):
            q = np.array([(c[0] - lon0) * kx, -(c[1] - lat0) * M_PER_DEG])
            d, j = nearest(q[None, 0], q[None, 1])
            k = int(j[0])
            side = 1.0 if (q[0] - P[k, 0]) * left[k, 0] + (q[1] - P[k, 1]) * left[k, 2] > 0 else -1.0
            for i in range(3):
                dd = side * (edge_out[k] + 1.0 + i * 1.5)
                pos = np.array([P[k, 0] + left[k, 0] * dd, 0.0, P[k, 1] + left[k, 2] * dd])
                ang = rng.uniform(0, 2 * math.pi)
                add("cone_traffic", pos[0], ground_y(pos[0], pos[2]), pos[2], math.cos(ang), math.sin(ang), 1.0)
    return {pid: v for pid, v in props.items() if v}


# ============================================================================ main
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--track", help="track id from tracks.json")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--force", action="store_true", help="re-download Open-Meteo cross-check data")
    args = ap.parse_args()
    tracks = load_tracks()
    if args.track:
        tracks = [t for t in tracks if t["id"] == args.track]
        if not tracks:
            sys.exit(f"unknown track {args.track}")
    failed = []
    for t in tracks:
        try:
            build(t, force=args.force)
        except Exception as exc:  # noqa: BLE001
            import traceback
            traceback.print_exc()
            failed.append((t["id"], repr(exc)))
    if failed:
        print("FAILED:", failed)
        sys.exit(1)


if __name__ == "__main__":
    main()
