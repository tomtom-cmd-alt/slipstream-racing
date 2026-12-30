#!/usr/bin/env python3
"""Generate CREDITS.md, ASSETS.md and game/data/credits.json from the manifest.

CREDITS.md is grouped by author (every asset with licence and source link).
ASSETS.md is a human-readable inventory with counts and sources.
game/data/credits.json feeds the in-game scrollable credits screen (same content).
"""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "tools" / "assets" / "manifest.json"
TRACKS = ROOT / "game" / "data" / "tracks"

TYPE_LABEL = {
    "model": "3D models", "texture": "Textures", "hdri": "HDR environments", "audio": "Sound effects",
    "music": "Music", "font": "Fonts", "ui": "UI art", "trackdata": "Track data", "lut": "LUTs",
}


def main() -> int:
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    assets = manifest["assets"]
    by_author: dict[str, list[dict]] = defaultdict(list)
    for a in assets:
        by_author[a["author"]].append(a)

    lines = ["# Credits", "",
             "Generated from `tools/assets/manifest.json` by `tools/assets/generate_credits.py` — do not edit by hand.",
             "",
             "Every asset below was created by the named human authors and is redistributed under the",
             "listed licence. Full licence texts are in `licenses/`. The code, shaders, tooling and",
             "documentation of this project were written by AI; **none of the assets were**.", "",
             "## Track data", "",
             "Circuit geometry is derived from [OpenStreetMap](https://www.openstreetmap.org/) —",
             "© OpenStreetMap contributors, licensed under the [Open Database License (ODbL) 1.0]",
             "(https://opendatacommons.org/licenses/odbl/1-0/). Elevation data: Mapzen Terrain Tiles",
             "(AWS Open Data) / Copernicus DEM. A produced work (the derived track data in",
             "`game/data/tracks/`) is offered under ODbL 1.0 as well.", ""]
    if TRACKS.exists():
        lines += ["| Track | Location | OSM element | Length |", "|---|---|---|---|"]
        for tj in sorted(TRACKS.glob("*/track.json")):
            t = json.loads(tj.read_text(encoding="utf-8"))
            osm = t.get("osm", {})
            elem = f"relation {osm.get('relation_id')}" if osm.get("relation_id") else \
                f"{len(osm.get('way_ids', []))} ways" if osm.get("way_ids") else str(osm)
            lines.append(f"| {t['name']} | {t.get('city', '')}, {t.get('country', '')} | {elem} | "
                         f"{t.get('length_m', 0) / 1000:.3f} km |")
        lines.append("")

    lines += ["## Assets by author", ""]
    for author in sorted(by_author, key=str.lower):
        lines.append(f"### {author}")
        lines.append("")
        lines.append("| Asset | Type | Licence | Source | File |")
        lines.append("|---|---|---|---|---|")
        for a in sorted(by_author[author], key=lambda x: x["id"]):
            lines.append(f"| {a['name']} | {TYPE_LABEL.get(a['type'], a['type'])} | {a['license']} | "
                         f"[link]({a['source_url']}) | `{a['file']}` |")
        lines.append("")

    (ROOT / "CREDITS.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    # ASSETS.md inventory
    counts: dict[str, int] = defaultdict(int)
    size_by_type: dict[str, int] = defaultdict(int)
    sources: dict[str, int] = defaultdict(int)
    for a in assets:
        counts[a["type"]] += 1
        p = ROOT / a["file"]
        size_by_type[a["type"]] += p.stat().st_size if p.exists() else 0
        host = a["source_url"].split("/")[2] if "://" in a["source_url"] else a["source_url"]
        sources[host] += 1
    inv = ["# Asset inventory", "",
           "Generated from `tools/assets/manifest.json`. Sizes are the committed file sizes.", "",
           "| Type | Count | Size |", "|---|---|---|"]
    for t in sorted(counts):
        inv.append(f"| {TYPE_LABEL.get(t, t)} | {counts[t]} | {size_by_type[t] / 1e6:.1f} MB |")
    inv.append(f"| **Total** | **{len(assets)}** | **{sum(size_by_type.values()) / 1e6:.1f} MB** |")
    inv += ["", "## Sources", "", "| Host | Assets |", "|---|---|"]
    for host, n in sorted(sources.items(), key=lambda kv: -kv[1]):
        inv.append(f"| {host} | {n} |")
    inv += ["", "## Licences", ""]
    lic_counts: dict[str, int] = defaultdict(int)
    for a in assets:
        lic_counts[a["license"]] += 1
    inv += ["| Licence | Assets |", "|---|---|"]
    for lic, n in sorted(lic_counts.items()):
        inv.append(f"| {lic} | {n} |")
    inv += ["", "## Per-asset list", "", "| Id | Type | Author | Licence |", "|---|---|---|---|"]
    for a in assets:
        inv.append(f"| `{a['id']}` | {a['type']} | {a['author']} | {a['license']} |")
    (ROOT / "ASSETS.md").write_text("\n".join(inv) + "\n", encoding="utf-8")

    # In-game credits (same content, machine readable)
    game_credits = {
        "title": "Slipstream — Credits",
        "ai_disclosure": "All code, shaders, tooling and documentation were written by AI. "
                         "None of the assets were: every model, texture, sound, music track, font and "
                         "track dataset was created by the humans credited below.",
        "track_data": {
            "text": "Circuit geometry © OpenStreetMap contributors, ODbL 1.0 — openstreetmap.org/copyright",
            "url": "https://www.openstreetmap.org/copyright",
        },
        "authors": [
            {"name": author,
             "assets": [{"name": a["name"], "type": a["type"], "license": a["license"],
                         "source_url": a["source_url"]} for a in sorted(by_author[author], key=lambda x: x["id"])]}
            for author in sorted(by_author, key=str.lower)
        ],
    }
    out = ROOT / "game" / "data" / "credits.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(game_credits, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"CREDITS.md, ASSETS.md, game/data/credits.json written ({len(assets)} assets, {len(by_author)} authors)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
