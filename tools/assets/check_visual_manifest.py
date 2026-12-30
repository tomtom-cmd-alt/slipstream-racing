#!/usr/bin/env python3
"""Checker for the visual manifest part (see docs/ASSET_NOTES_VISUAL.md#verification):
  * every file listed in visual.json exists and its sha256 matches the file on disk
  * every license_file exists under licenses/ and is a real text file (>= 200 bytes)
  * every car and prop GLB has a blender_validate.py output in docs/verification/asset_validation/
  * nothing under assets/models, assets/textures, assets/hdri or assets/ui/icon*.png is missing from the manifest
  * ids are unique and snake_case
"""
import hashlib, json, os, re, sys
from collections import Counter
REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
REPO = os.path.abspath(REPO) if os.path.isdir(os.path.join(REPO, "assets")) else "/home/z/projects/draft-9e76898e-140d-42ca-be9a-ecd61bab0e91/slipstream"
man = json.load(open(os.path.join(REPO, "tools/assets/manifest_parts/visual.json")))
problems, listed = [], set()


def sha(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for c in iter(lambda: f.read(1 << 20), b""):
            h.update(c)
    return h.hexdigest()


for e in man["assets"]:
    p = os.path.join(REPO, e["file"])
    listed.add(e["file"])
    if not os.path.isfile(p):
        problems.append(f"{e['id']}: missing file {e['file']}")
        continue
    if sha(p) != e["sha256"]:
        problems.append(f"{e['id']}: sha256 mismatch")
    if e["type"] == "model":
        vid = e["extra"].get("of") or e["id"]
        vj = os.path.join(REPO, "docs/verification/asset_validation", f"{vid}.json")
        if not os.path.isfile(vj):
            problems.append(f"{e['id']}: no blender_validate output {vj}")
    if not re.fullmatch(r"[a-z0-9_]+", e["id"]):
        problems.append(f"{e['id']}: id is not snake_case")
    lp = os.path.join(REPO, e["license_file"])
    if not os.path.isfile(lp) or os.path.getsize(lp) < 200:
        problems.append(f"{e['id']}: license file missing/short {e['license_file']}")
for sub in ("assets/models", "assets/textures", "assets/hdri", "assets/ui"):
    for root, _, files in os.walk(os.path.join(REPO, sub)):
        for f in files:
            if sub == "assets/ui" and not f.startswith("icon"):
                continue  # other assets/ui files belong to the UI asset family
            rel = os.path.relpath(os.path.join(root, f), REPO)
            if rel not in listed:
                problems.append(f"file not in manifest: {rel}")
ids = [e["id"] for e in man["assets"]]
if len(ids) != len(set(ids)):
    problems.append("duplicate ids: " + str(sorted({i for i in ids if ids.count(i) > 1})))
total = sum(os.path.getsize(os.path.join(REPO, e["file"])) for e in man["assets"])
print(f"visual.json: {len(ids)} entries {dict(Counter(e['type'] for e in man['assets']))}, {total/1e6:.1f} MB listed")
for p in problems:
    print("PROBLEM:", p)
print("CHECK_OK" if not problems else f"CHECK_FAILED ({len(problems)})")
sys.exit(1 if problems else 0)
