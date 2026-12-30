#!/usr/bin/env python3
"""Mimic fetch_assets.py's blender_convert path for manifest entries: download input_urls into a flat
temp dir as NN_<basename>, substitute {in_dir}/{out}, run blender_validate.py, compare sha256 with the
manifest. Usage: repro_check.py <id> [<id> ...]   (run from the repo root)"""
import hashlib, json, os, subprocess, sys, tempfile
REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
man = json.load(open(os.path.join(REPO, "tools/assets/manifest_parts/visual.json")))
by_id = {e["id"]: e for e in man["assets"]}


def sha(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for c in iter(lambda: f.read(1 << 20), b""):
            h.update(c)
    return h.hexdigest()


def dl(url, dest):
    subprocess.check_call(["curl", "-sS", "-L", "--max-time", "600", "--retry", "3", "-A", "slipstream-repro-check/1.0", "-o", dest, url])


for aid in sys.argv[1:]:
    e = by_id[aid]
    fetch = e["fetch"]
    if fetch["method"] != "blender_convert":
        print(f"REPRO SKIP {aid}: method {fetch['method']}"); continue
    with tempfile.TemporaryDirectory() as tmp:
        indir = os.path.join(tmp, "in"); os.makedirs(indir)
        for i, url in enumerate(fetch["input_urls"]):
            dl(url, os.path.join(indir, f"{i:02d}_" + os.path.basename(url.split("?")[0])))
        out = os.path.join(tmp, "out", os.path.basename(e["file"]))
        os.makedirs(os.path.dirname(out))
        args = [a.replace("{in_dir}", indir).replace("{out}", out) for a in fetch.get("args", [])]
        r = subprocess.run(["blender", "--background", "--python", os.path.join(REPO, fetch["script"]), "--", *args], cwd=REPO, capture_output=True, text=True)
        tail = [l for l in (r.stdout + r.stderr).splitlines() if l.startswith("[blender_validate]") or "Error" in l or "Traceback" in l][-3:]
        if r.returncode != 0 or not os.path.exists(out):
            print(f"REPRO FAIL {aid}: rc={r.returncode} exists={os.path.exists(out)}\n   " + "\n   ".join(tail)); continue
        same = sha(out) == e["sha256"]
        print(f"REPRO {'MATCH' if same else 'DIFF '} {aid}: {os.path.getsize(out)} bytes sha {sha(out)[:12]} vs manifest {e['sha256'][:12]}")
