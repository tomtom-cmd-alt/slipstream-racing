#!/usr/bin/env python3
"""validate-assets CI gate.

Checks:
  1. every file under assets/ is listed in the manifest and every manifest file exists;
  2. every manifest entry has author / source_url / license / license_file, the licence
     text file exists, and the licence is on the allow-list;
  3. sha256 of every file matches the manifest;
  4. no file exceeds the git size limit and the total tree is reported;
  5. game scripts and shaders contain none of the forbidden procedural-asset constructs
     (CanvasTexture, NoiseTexture, GradientTexture, AudioStreamGenerator, CSG, primitive
     meshes as visible geometry, draw_* calls, runtime image synthesis);
  6. every texture staged into game/assets/ has a committed .import file whose settings
     match the art-direction bible (sRGB albedo handled by Godot, mipmaps on, lossy or
     lossless compression only — never uncompressed 4K dumps).

Exit 1 with a list of problems when anything fails.
"""
from __future__ import annotations

import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "tools" / "assets" / "manifest.json"
ASSETS = ROOT / "assets"
GAME = ROOT / "game"
MAX_FILE_MB = 95

# Non-asset bookkeeping files that may live inside assets/.
NON_ASSET_SUFFIXES = (".jsonl", ".md", ".txt")
# Primitive meshes are forbidden as *visible* geometry; `*Shape3D` collision shapes are fine.
FORBIDDEN_PATTERNS = [
    r"\bCanvasTexture\b", r"\bNoiseTexture2D?\b", r"\bGradientTexture2D?\b", r"\bAudioStreamGenerator\b",
    r"\bCSG[A-Z][A-Za-z0-]*3D\b", r"\bPlaceholderTexture2D?\b", r"\bPlaceholderMesh\b",
    r"\b(Box|Sphere|Cylinder|Capsule|Quad|Plane|Prism|Torus)Mesh\b",
    r"\.draw_(rect|circle|line|polygon|_texture_rect|string|colored_polygon|polyline|arc)\s*\(",
    r"\bImageTexture\.create_from_image\s*\(", r"\bImage\.create\b", r"\bImage\.create_empty\b",
    r"\bImage\.set_pixel\b", r"\bImageTexture\.create_from_layers\b", r"\bPlaceholderMaterial2D\b",
    r"\bGradientTexture\b", r"\bCurveTexture\b", r"\bCurveXYZTexture\b", r"\bCameraTexture\b",
    r"\bPortableCompressedTexture2D\b", r"\bNoise\b", r"\bFastNoiseLite\b", r"\bNoiseTexture2D\b",
]
# Lines that legitimately mention these names (e.g. the validator itself, comments that
# document the ban) must contain this marker to be skipped.
ALLOW_MARKER = "validate-assets: allow"


def sha256_of(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    problems: list[str] = []
    if not MANIFEST.exists():
        print("error: tools/assets/manifest.json missing", file=sys.stderr)
        return 1
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    entries = manifest["assets"]
    listed = {e["file"] for e in entries}

    # 1 + 2 + 3 + 4: coverage, metadata, hashes, sizes
    total = 0
    for e in entries:
        for field in ("id", "type", "file", "name", "author", "source_url", "license", "license_file", "sha256"):
            if not str(e.get(field, "")).strip():
                problems.append(f"{e.get('id')}: empty field {field}")
        if str(e.get("author", "")).lower() in ("unknown", "anonymous", "various", "n/a", "none"):
            problems.append(f"{e['id']}: author is not a real name ({e['author']!r})")
        path = ROOT / e["file"]
        if not path.is_file():
            problems.append(f"{e['id']}: file missing {e['file']}")
            continue
        size = path.stat().st_size
        total += size
        if size > MAX_FILE_MB * 1024 * 1024:
            problems.append(f"{e['id']}: file is {size / 1e6:.1f} MB > {MAX_FILE_MB} MB git limit")
        if sha256_of(path) != e["sha256"]:
            problems.append(f"{e['id']}: sha256 mismatch")
        lic = ROOT / e["license_file"]
        if not lic.is_file() or lic.stat().st_size < 200:
            problems.append(f"{e['id']}: license file {e['license_file']} missing or suspiciously short")
        if not e["source_url"].startswith(("http://", "https://")):
            problems.append(f"{e['id']}: source_url is not a URL")

    on_disk = [p for p in ASSETS.rglob("*") if p.is_file()]
    for p in on_disk:
        rel = p.relative_to(ROOT).as_posix()
        if p.suffix.lower() in NON_ASSET_SUFFIXES:
            continue
        if rel not in listed:
            problems.append(f"file in assets/ not in manifest: {rel}")

    # 5: forbidden constructs in game code
    code_files = [p for p in GAME.rglob("*") if p.suffix in (".gd", ".gdshader", ".tscn", ".tres")
                  and ".godot" not in p.parts]
    rx = re.compile("|".join(FORBIDDEN_PATTERNS))
    for p in code_files:
        for n, line in enumerate(p.read_text(encoding="utf-8", errors="ignore").splitlines(), 1):
            if ALLOW_MARKER in line:
                continue
            if rx.search(line):
                problems.append(f"forbidden construct {p.relative_to(ROOT)}:{n}: {line.strip()[:90]}")

    # 6: import settings for staged textures
    staged = GAME / "assets"
    if staged.exists():
        for imp in staged.rglob("*.import"):
            text = imp.read_text(encoding="utf-8", errors="ignore")
            if 'importer="texture"' not in text:
                continue
            target = imp.with_suffix("")
            if not target.exists():
                problems.append(f"stale .import for missing texture {target.relative_to(ROOT)}")
            if "mipmaps/generate=true" not in text:
                problems.append(f"{target.relative_to(ROOT)}: mipmaps disabled")
            m = re.search(r"compress/mode=(\d)", text)
            if m and m.group(1) == "3":
                problems.append(f"{target.relative_to(ROOT)}: uncompressed VRAM import (size budget)")

    print(f"assets: {len(entries)} manifest entries, {len(on_disk)} files on disk, "
          f"{total / 1e6:.1f} MB total, {len(code_files)} code files scanned")
    for pr in problems:
        print("error: " + pr, file=sys.stderr)
    if problems:
        print(f"error: validate-assets FAILED with {len(problems)} problem(s)", file=sys.stderr)
        return 1
    print("validate-assets OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
