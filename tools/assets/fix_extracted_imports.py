#!/usr/bin/env python3
"""Rewrite the import settings of textures that Godot's glTF importer EXTRACTED from the
model GLBs (they appear under game/assets/models/** after the first `--import` pass with
default lossless settings, which bloats the build). Run between the two import passes:

    godot --headless --path game --import
    python3 tools/assets/fix_extracted_imports.py
    godot --headless --path game --import

Extracted textures get VRAM compression (BPTC/S3TC on desktop, ETC2/ASTC on web) and
normal maps get the two-channel format — the same profile stage_assets.py applies to the
standalone texture sets.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MODELS = ROOT / "game" / "assets" / "models"


def rewrite(imp: Path) -> bool:
    text = imp.read_text(encoding="utf-8")
    if 'importer="texture"' not in text:
        return False
    stem = imp.name.lower()
    is_normal = "nor_gl" in stem or "normal" in stem or "norgl" in stem
    changed = False
    for key, value in (("compress/mode", "2"), ("compress/high_quality", "true"),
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
    if not MODELS.exists():
        print("nothing to do: game/assets/models missing")
        return 0
    n = 0
    for imp in list(MODELS.rglob("*.jpg.import")) + list(MODELS.rglob("*.png.import")):
        if rewrite(imp):
            n += 1
    print(f"fix_extracted_imports: {n} extracted texture imports set to VRAM compression")
    return 0


if __name__ == "__main__":
    sys.exit(main())
