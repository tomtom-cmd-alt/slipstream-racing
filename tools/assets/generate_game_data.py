#!/usr/bin/env python3
"""Generate the game-facing data files from the asset manifest and the generated tracks:

  game/data/cars.json        car specs (manifest `extra` of every car model)
  game/data/props.json       prop specs (glb paths, lod1, category, footprint)
  game/data/audio.json       audio files grouped by kind + loop flags
  game/data/tracks_index.json ordered list of track ids
  game/data/hdri.json        hdri ids

Run after fetch_assets.py and the track pipeline; CI runs it and fails if the
game data would be empty (no cars or no tracks).
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "tools" / "assets" / "manifest.json"
OUT = ROOT / "game" / "data"
TRACKS = OUT / "tracks"


def main() -> int:
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    cars, props, audio, hdri = [], {}, {}, {}
    for a in manifest["assets"]:
        extra = a.get("extra", {}) or {}
        f = a["file"]
        if a["type"] == "model" and f.startswith("assets/models/cars/") and f.endswith(".glb") \
                and not f.endswith("_hull.glb"):
            spec = dict(extra)
            spec["car_id"] = spec.get("car_id") or Path(f).stem
            spec["glb"] = f
            spec["hull"] = f.replace(".glb", "_hull.glb")
            spec.setdefault("unlock", {"type": "default"})
            cars.append(spec)
        elif a["type"] == "model" and f.startswith("assets/models/props/"):
            pid = Path(f).parent.name
            p = props.setdefault(pid, {"prop_id": pid, "glb": f, "category": extra.get("category", "prop"),
                                       "lod1_file": extra.get("lod1_file", ""), "footprint_m": extra.get("footprint_m", [1, 1]),
                                       "height_m": extra.get("height_m", 1.0), "triangles_lod0": extra.get("triangles_lod0", 0)})
            if f.endswith("_lod1.glb"):
                p["lod1_file"] = f
            if f.endswith("_lod2.glb"):
                p["lod2_file"] = f
        elif a["type"] in ("audio", "music"):
            kind = extra.get("kind") or Path(f).parent.name
            audio.setdefault(kind, []).append({"id": a["id"], "file": f, "loop": bool(extra.get("loop", False)),
                                               "name": a["name"], "author": a["author"]})
        elif a["type"] == "hdri":
            hdri[Path(f).stem] = f
    track_ids = []
    if TRACKS.exists():
        for d in sorted(p for p in TRACKS.iterdir() if (p / "track.json").exists()):
            track_ids.append(d.name)
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "cars.json").write_text(json.dumps(cars, indent=1) + "\n")
    (OUT / "props.json").write_text(json.dumps(props, indent=1) + "\n")
    (OUT / "audio.json").write_text(json.dumps(audio, indent=1) + "\n")
    (OUT / "hdri.json").write_text(json.dumps(hdri, indent=1) + "\n")
    (OUT / "tracks_index.json").write_text(json.dumps(track_ids, indent=1) + "\n")
    print(f"game data: {len(cars)} cars, {len(props)} props, {sum(len(v) for v in audio.values())} audio files, "
          f"{len(hdri)} hdris, {len(track_ids)} tracks")
    if not cars or not track_ids:
        print("error: cars or tracks are empty — run fetch_assets.py / trackgen first", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
