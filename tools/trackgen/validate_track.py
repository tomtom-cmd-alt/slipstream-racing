"""Validate every built track against docs/ARCHITECTURE.md §3 and the GLB rules.

Usage:
    python3 tools/trackgen/validate_track.py [--track id] [--blender]

Checks (exit code 1 on any failure):
  track.json: parses, required keys, 7-number spline rows [x,y,z,nx,ny,nz,banking_deg],
             first row == last row (<= 1 cm), >= 400 rows, ~2 m spacing, unit lateral normals,
             20 grid rows, prop ids/instance format/quaternion norms, prop corridor distances.
  track.glb: magic/version/length, JSON + BIN chunks, accessor <-> bufferView ranges, index
             ranges, allowed mesh/material names, relative texture URIs (no embedded images),
             single root node "Track".
  --blender: additionally imports each GLB with Blender 4.5 (headless) as an independent check.
"""
from __future__ import annotations

import argparse
import json
import math
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_track import PROP_IDS  # noqa: E402
from common import OUT, load_tracks  # noqa: E402

ALLOWED_MESHES = {"Road", "Kerb", "Grass", "Walls", "Sand", "PitLane", "Terrain"}
REQUIRED_KEYS = ["id", "name", "country", "city", "osm", "elevation_source", "attribution", "length_m", "width_m",
                 "laps_default", "start_heading_deg", "spline", "grid", "sectors", "props", "glb", "bounds", "geo_bounds"]


def check_json(d: dict, t: dict) -> list[str]:
    errs = []
    for k in REQUIRED_KEYS:
        if k not in d:
            errs.append(f"missing key {k}")
    sp = np.asarray(d["spline"], dtype=np.float64)
    if sp.ndim != 2 or sp.shape[1] != 7:
        errs.append(f"spline shape {sp.shape} is not (N, 7)")
        return errs
    if sp.shape[0] < 400:
        errs.append(f"only {sp.shape[0]} spline rows (< 400)")
    gap = float(np.linalg.norm(sp[0, :3] - sp[-1, :3]))
    if gap > 0.01:
        errs.append(f"spline not closed: first/last differ by {gap:.4f} m")
    if not np.allclose(sp[0], sp[-1]):
        errs.append("first and last spline rows are not identical")
    step = np.linalg.norm(np.diff(sp[:, [0, 2]], axis=0), axis=1)
    if step.min() < 1.8 or step.max() > 2.2:
        errs.append(f"spline spacing out of range: {step.min():.3f}..{step.max():.3f} m")
    nrm = np.linalg.norm(sp[:, 3:6], axis=1)
    if np.abs(nrm - 1).max() > 1e-3 or np.abs(sp[:, 4]).max() > 1e-9:
        errs.append("lateral normals are not horizontal unit vectors")
    if np.abs(sp[:, 6]).max() > 12.0:
        errs.append("banking exceeds 12 deg")
    if len(d["grid"]) != 20:
        errs.append(f"grid has {len(d['grid'])} slots")
    if d["osm"].get("relation_id") is None and not d["osm"].get("way_ids"):
        errs.append("no OSM relation id or way ids")
    if "OpenStreetMap" not in d["attribution"] or "ODbL" not in d["attribution"]:
        errs.append("attribution string missing OSM/ODbL")
    # props
    total = 0
    seg = sp[:, [0, 2]]
    for pid, inst in d["props"].items():
        if pid not in PROP_IDS:
            errs.append(f"unknown prop id {pid}")
        for it in inst:
            if len(it) != 8:
                errs.append(f"{pid} instance does not have 8 numbers")
                break
            q = np.asarray(it[3:7])
            if abs(np.linalg.norm(q) - 1) > 1e-3:
                errs.append(f"{pid} quaternion not unit")
                break
            total += 1
        pos = np.asarray(inst, dtype=np.float64)[:, [0, 2]]
        if len(pos):
            dmin = np.sqrt(((pos[:, None, :] - seg[None, ::7, :]) ** 2).sum(-1)).min(axis=1)
            # walls sit beyond the road edge; between two close sections they are nearer than W/2 + 5
            lim = d["width_m"] / 2 + 1.5 if pid in ("barrier_concrete", "barrier_chainlink") else 10.0
            bad = int((dmin < lim).sum())
            if bad:
                errs.append(f"{pid}: {bad} instances closer than {lim:.1f} m to the spline")
    if total != d.get("props_total"):
        errs.append(f"props_total {d.get('props_total')} != counted {total}")
    # length sanity against the catalogue
    off = t["official_length_km"] * 1000.0
    if abs(d["length_m"] - off) / off > 0.05:
        errs.append(f"length error {abs(d['length_m'] - off) / off * 100:.2f} % > 5 %")
    return errs


def check_glb(path: Path) -> list[str]:
    errs = []
    b = path.read_bytes()
    magic, version, length = struct.unpack_from("<III", b, 0)
    if magic != 0x46546C67:
        errs.append("bad GLB magic")
    if version != 2:
        errs.append(f"GLB version {version} != 2")
    if length != len(b):
        errs.append(f"GLB length {length} != file size {len(b)}")
    jlen, jtype = struct.unpack_from("<II", b, 12)
    if jtype != 0x4E4F534A:
        errs.append("first chunk is not JSON")
    g = json.loads(b[20:20 + jlen])
    blen, btype = struct.unpack_from("<II", b, 20 + jlen)
    if btype != 0x004E4942:
        errs.append("second chunk is not BIN")
    bin_data = b[28 + jlen:28 + jlen + blen]
    if g["buffers"][0]["byteLength"] > len(bin_data):
        errs.append("buffer length exceeds BIN chunk")
    allowed = set()
    for m in g["meshes"]:
        allowed.add(m["name"])
        for prim in m["primitives"]:
            attrs = prim["attributes"]
            for sem in ("POSITION", "NORMAL", "TEXCOORD_0"):
                if sem not in attrs:
                    errs.append(f"{m['name']}: missing {sem}")
            cnt = g["accessors"][attrs["POSITION"]]["count"]
            for sem, ai in attrs.items():
                if g["accessors"][ai]["count"] != cnt:
                    errs.append(f"{m['name']}: {sem} count mismatch")
                v = g["bufferViews"][g["accessors"][ai]["bufferView"]]
                if v["byteOffset"] + v["byteLength"] > len(bin_data):
                    errs.append(f"{m['name']}: {sem} bufferView out of range")
            ia = g["accessors"][prim["indices"]]
            v = g["bufferViews"][ia["bufferView"]]
            if v["byteOffset"] + v["byteLength"] > len(bin_data):
                errs.append(f"{m['name']}: indices bufferView out of range")
            if "max" in ia and ia["max"][0] >= cnt:
                errs.append(f"{m['name']}: index {ia['max'][0]} >= vertex count {cnt}")
            if ia["count"] % 3:
                errs.append(f"{m['name']}: index count not a multiple of 3")
            if g["materials"][prim["material"]]["name"] != m["name"]:
                errs.append(f"{m['name']}: material name differs from mesh name")
    bad = allowed - ALLOWED_MESHES
    if bad:
        errs.append(f"mesh names not allowed: {sorted(bad)}")
    names = [n.get("name") for n in g["nodes"]]
    if names[0] != "Track" or "children" not in g["nodes"][0]:
        errs.append('root node is not "Track" with children')
    child_meshes = sorted(g["meshes"][g["nodes"][i]["mesh"]]["name"] for i in g["nodes"][0]["children"])
    if sorted(names[1:]) != child_meshes:
        errs.append("Track children do not match the meshes")
    for img in g["images"]:
        if "uri" not in img or not img["uri"].startswith("../../../assets/textures/"):
            errs.append(f"texture not a relative URI into assets/textures: {img}")
        if "bufferView" in img:
            errs.append("embedded image found")
    for m in g["materials"]:
        pbr = m["pbrMetallicRoughness"]
        for tex in (pbr.get("baseColorTexture"), pbr.get("metallicRoughnessTexture"), m.get("normalTexture"), m.get("occlusionTexture")):
            if tex is not None and tex["index"] >= len(g["textures"]):
                errs.append(f"{m['name']}: texture index out of range")
    return errs


def blender_import(path: Path) -> list[str]:
    blender = shutil.which("blender")
    if not blender:
        return ["blender not found"]
    script = ("import bpy\n"
              "bpy.ops.wm.read_factory_settings(use_empty=True)\n"
              f"bpy.ops.import_scene.gltf(filepath={str(path)!r})\n"
              "ms=[o for o in bpy.context.scene.objects if o.type=='MESH']\n"
              "print('BLENDER_MESHES', sorted(o.name for o in ms), 'TRIS', sum(len(o.data.loop_triangles) if o.data.loop_triangles else 0 for o in ms))\n")
    with tempfile.NamedTemporaryFile("w", suffix=".py", delete=False) as fh:
        fh.write(script)
        sp = Path(fh.name)
    try:
        r = subprocess.run([blender, "-b", "--python", str(sp)], capture_output=True, text=True, timeout=600)
        line = [l for l in r.stdout.splitlines() if l.startswith("BLENDER_MESHES")]
        if r.returncode != 0 or not line:
            return [f"blender import failed: {r.stderr[-300:]}"]
        print("   ", line[0])
        return []
    finally:
        sp.unlink(missing_ok=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--track")
    ap.add_argument("--blender", action="store_true")
    args = ap.parse_args()
    tracks = load_tracks()
    if args.track:
        tracks = [t for t in tracks if t["id"] == args.track]
    failures = 0
    for t in tracks:
        d = OUT / t["id"]
        errs = []
        try:
            data = json.loads((d / "track.json").read_text(encoding="utf-8"))
            errs += check_json(data, t)
        except Exception as exc:  # noqa: BLE001
            errs.append(f"track.json: {exc!r}")
        if not (d / "track.glb").exists():
            errs.append("track.glb missing")
        else:
            errs += check_glb(d / "track.glb")
            if args.blender:
                errs += blender_import(d / "track.glb")
        rows = len(data["spline"]) if "data" in dir() else "?"
        status = "OK " if not errs else "FAIL"
        print(f"{status} {t['id']:14} rows={rows} props={data.get('props_total') if errs is not None and 'data' in dir() else '?'} "
              f"glb={(d / 'track.glb').stat().st_size if (d / 'track.glb').exists() else 0}")
        for e in errs:
            print("     -", e)
        failures += bool(errs)
        data = None
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
