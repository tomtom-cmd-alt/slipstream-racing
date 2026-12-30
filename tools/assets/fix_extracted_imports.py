#!/usr/bin/env python3
"""Rewrite the import settings of textures that Godot's glTF importer EXTRACTED from the
model GLBs (they appear under game/assets/models/** after the first `--import` pass with
default lossless settings, which bloats the build). Run between the two import passes:

    godot --headless --path game --import
    python3 tools/assets/fix_extracted_imports.py
    godot --headless --path game --import

Extracted textures are downscaled to the art-direction budget (props ≤ 1024 px, cars ≤ 2048 px;
`--max-cars 1024` for the web profile) and imported as lossy WebP — the same profile
stage_assets.py applies to the standalone texture sets. The source files in assets/ are
never modified.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
MODELS = ROOT / "game" / "assets" / "models"


def resize(img_path: Path, max_size: int) -> bool:
    """Cap a texture's longest edge at max_size (build-time downscale of a real photo; the
    source file in assets/ is untouched). Returns True when the file was rewritten."""
    with Image.open(img_path) as im:
        w, h = im.size
        if max(w, h) <= max_size:
            return False
        scale = max_size / max(w, h)
        out = im.resize((max(1, int(w * scale)), max(1, int(h * scale))), Image.LANCZOS)
    if img_path.suffix.lower() in (".jpg", ".jpeg"):
        out.save(img_path, quality=88, optimize=True)
    else:
        out.save(img_path, optimize=True)
    return True


def rewrite(imp: Path) -> bool:
    text = imp.read_text(encoding="utf-8")
    if 'importer="texture"' not in text:
        return False
    stem = imp.name.lower()
    is_normal = "nor_gl" in stem or "normal" in stem or "norgl" in stem
    changed = False
    for key, value in (("compress/mode", "1"), ("compress/lossy_quality", "0.85"),
                       ("compress/normal_map", "1" if is_normal else "0"),
                       ("detect_3d/compress_to", "0"), ("mipmaps/generate", "true")):
        new_text, n = re.subn(rf"^{re.escape(key)}=.*$", f"{key}={value}", text, flags=re.M)
        if n:
            changed = changed or new_text != text
            text = new_text
    if changed:
        imp.write_text(text, encoding="utf-8")
    return changed


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--max-props", type=int, default=1024, help="longest edge for prop textures (default 1024)")
    ap.add_argument("--max-cars", type=int, default=2048, help="longest edge for car textures (default 2048)")
    args = ap.parse_args()
    if not MODELS.exists():
        print("nothing to do: game/assets/models missing")
        return 0
    n = 0
    resized = 0
    for imp in list(MODELS.rglob("*.jpg.import")) + list(MODELS.rglob("*.png.import")):
        img = imp.with_suffix("")
        if img.exists():
            cap = args.max_cars if "/cars/" in imp.as_posix() else args.max_props
            if resize(img, cap):
                resized += 1
        if rewrite(imp):
            n += 1
    print(f"fix_extracted_imports: {n} extracted texture imports set to lossy WebP, {resized} downscaled "
          f"(props ≤ {args.max_props}px, cars ≤ {args.max_cars}px)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
