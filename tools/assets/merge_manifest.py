#!/usr/bin/env python3
"""Merge tools/assets/manifest_parts/*.json into tools/assets/manifest.json.

The parts are edited by hand (one per asset family); the merged file is the single
source of truth every other tool reads. Fails on duplicate ids or malformed parts.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PARTS = ROOT / "tools" / "assets" / "manifest_parts"
OUT = ROOT / "tools" / "assets" / "manifest.json"

REQUIRED = ["id", "type", "file", "name", "author", "source_url", "license",
            "license_file", "downloaded_at", "sha256", "attribution_required", "fetch"]
TYPES = {"model", "texture", "hdri", "audio", "music", "font", "trackdata", "ui", "lut"}


def main() -> int:
    if not PARTS.is_dir() or not any(PARTS.glob("*.json")):
        print(f"error: no manifest parts in {PARTS}", file=sys.stderr)
        return 1
    assets: list[dict] = []
    seen: set[str] = set()
    for part in sorted(PARTS.glob("*.json")):
        data = json.loads(part.read_text(encoding="utf-8"))
        for entry in data.get("assets", []):
            missing = [k for k in REQUIRED if k not in entry or entry[k] in (None, "")]
            # a new entry may carry an empty sha256: fetch_assets.py downloads it and fills the
            # hash in (the merged manifest.json is written back by the fetch)
            if missing in (["sha256"], ["downloaded_at", "sha256"]) and isinstance(entry.get("fetch"), dict):
                print(f"pending: {part.name}:{entry.get('id')} (sha256 filled in by fetch_assets.py)")
                missing = []
            if missing:
                print(f"error: {part.name}:{entry.get('id')} missing {missing}", file=sys.stderr)
                return 1
            if entry["type"] not in TYPES:
                print(f"error: {entry['id']} has unknown type {entry['type']}", file=sys.stderr)
                return 1
            if entry["id"] in seen:
                print(f"error: duplicate id {entry['id']}", file=sys.stderr)
                return 1
            seen.add(entry["id"])
            assets.append(entry)
    assets.sort(key=lambda a: a["id"])
    OUT.write_text(json.dumps({"version": 1, "assets": assets}, indent=2, ensure_ascii=False) + "\n",
                   encoding="utf-8")
    by_type: dict[str, int] = {}
    for a in assets:
        by_type[a["type"]] = by_type.get(a["type"], 0) + 1
    print(f"manifest.json: {len(assets)} assets " + " ".join(f"{k}={v}" for k, v in sorted(by_type.items())))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
