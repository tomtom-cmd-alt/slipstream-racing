#!/usr/bin/env python3
"""Stage assets/ into the Godot project (game/assets/) with committed import settings.

game/assets/ is a build artefact (git-ignored); this script recreates it from the
canonical assets/ tree and writes a .import file for every asset so Godot's import
settings are reproducible and match docs/ART_DIRECTION.md (mipmaps on, sRGB albedo,
lossy-WebP or lossless compression that works on both desktop and WebGL 2).

Profiles:  --profile desktop  (default)   --profile web  (smaller textures)
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "assets"
DST = ROOT / "game" / "assets"
MANIFEST = ROOT / "tools" / "assets" / "manifest.json"

TEXTURE_IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="{src}"
dest_files=["res://.godot/imported/{base}-{hash}.ctex"]

[params]

compress/mode={mode}
compress/high_quality=false
compress/lossy_quality=0.85
compress/hdr_compression={hdr}
compress/normal_map={normal_map}
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
roughness/src_normal=""
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=0
"""

AUDIO_IMPORT = """[remap]

importer="oggvorbisstr"
type="AudioStreamOggVorbis"
uid="uid://{uid}"
path="res://.godot/imported/{base}-{hash}.oggvorbisstr"

[deps]

source_file="{src}"
dest_files=["res://.godot/imported/{base}-{hash}.oggvorbisstr"]

[params]

loop={loop}
loop_offset=0
bpm=0
beat_count=0
bar_beats=4
"""

FONT_IMPORT = """[remap]

importer="font_data_dynamic"
type="FontFile"
uid="uid://{uid}"
path="res://.godot/imported/{base}-{hash}.fontdata"

[deps]

source_file="{src}"
dest_files=["res://.godot/imported/{base}-{hash}.fontdata"]

[params]

Rendering=null
antialiasing=1
generate_mipmaps=true
disable_embedded_bitmaps=true
multichannel_signed_distance_field=false
msdf_pixel_range=8
msdf_size=48
allow_system_fallback=true
force_autohinter=false
modulate_color_glyphs=false
hinting=1
subpixel_positioning=4
keep_rounding_remainders=true
oversampling=0.0
Fallbacks=null
fallbacks=[]
Compress=null
compress=true
preload=[]
language_support={{}}
script_support={{}}
opentype_features={{}}
"""

SCENE_IMPORT = """[remap]

importer="scene"
importer_version=1
type="PackedScene"

[deps]

source_file="{src}"
dest_files=["res://.godot/imported/{base}-{hash}.scn"]

[params]

nodes/root_type=""
nodes/root_name=""
nodes/apply_root_scale=true
nodes/root_scale=1.0
nodes/import_as_skeleton_bones=false
nodes/use_node_type_suffixes=true
meshes/ensure_tangents=true
meshes/generate_lods=true
meshes/create_shadow_meshes=true
meshes/light_baking=1
meshes/lightmap_texel_size=0.2
meshes/force_disable_compression=false
skins/use_named_skins=true
animation/import=true
animation/fps=30
animation/trimming=false
animation/remove_immutable_tracks=true
animation/import_rest_as_RESET=false
import_script/path=""
_subresources={{}}
gltf/naming_version=1
gltf/embedded_image_handling=1
"""

JSON_IMPORT = """[remap]

importer="keep"
"""

UID_ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyz"


def stable_uid(seed: str) -> str:
    """Deterministic uid-like string (Godot accepts any [0-9a-z] run for uid://)."""
    h = hashlib.sha1(seed.encode("utf-8")).hexdigest()
    out = []
    for i in range(13):
        out.append(UID_ALPHABET[int(h[i * 2:i * 2 + 2], 16) % len(UID_ALPHABET)])
    return "".join(out)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--profile", choices=["desktop", "web"], default="desktop")
    args = ap.parse_args()

    if not SRC.exists():
        print("error: assets/ missing — run fetch_assets.py first", file=sys.stderr)
        return 1
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8")) if MANIFEST.exists() else {"assets": []}
    loops = {e["file"]: bool(e.get("extra", {}).get("loop", False)) for e in manifest["assets"]}

    if DST.exists():
        shutil.rmtree(DST)
    shutil.copytree(SRC, DST, ignore=shutil.ignore_patterns("*.jsonl", "*.md"))
    # textures referenced by track GLBs live at a stable relative path
    # Textures import as lossy WebP (q 0.85) with mipmaps; HDRIs stay lossless. Source scans
    # under */source/ and the unused height maps stay in the repository for provenance but
    # are not staged.
    count = 0
    for p in DST.rglob("*"):
        if not p.is_file() or p.name.endswith(".import"):
            continue
        rel = p.relative_to(ROOT).as_posix()
        res = "res://" + p.relative_to(ROOT / "game").as_posix()
        base = p.name
        h = hashlib.md5(res.encode("utf-8")).hexdigest()
        suffix = p.suffix.lower()
        if "/source/" in rel or p.stem.lower() in ("height", "disp", "displacement"):
            p.unlink()
            continue
        if suffix in (".jpg", ".jpeg", ".png", ".hdr", ".exr"):
            is_hdr = suffix in (".hdr", ".exr")
            stem = p.stem.lower()
            is_normal = "normal" in stem or "nor_gl" in stem or "norgl" in stem
            mode = 0 if is_hdr else 1
            text = TEXTURE_IMPORT.format(src=res, base=base, hash=h, mode=mode,
                                         normal_map=1 if is_normal else 0,
                                         hdr=0)  # RGBA16F: RGB9E5 is unsupported on the software Vulkan driver and on WebGL2
            (p.parent / (p.name + ".import")).write_text(text, encoding="utf-8")
        elif suffix == ".ogg":
            text = AUDIO_IMPORT.format(src=res, base=base, hash=h, uid=stable_uid(res),
                                       loop="true" if loops.get(rel, False) else "false")
            (p.parent / (p.name + ".import")).write_text(text, encoding="utf-8")
        elif suffix in (".ttf", ".otf"):
            text = FONT_IMPORT.format(src=res, base=base, hash=h, uid=stable_uid(res))
            (p.parent / (p.name + ".import")).write_text(text, encoding="utf-8")
        elif suffix in (".glb", ".gltf"):
            text = SCENE_IMPORT.format(src=res, base=base, hash=h)
            (p.parent / (p.name + ".import")).write_text(text, encoding="utf-8")
        elif suffix == ".json":
            (p.parent / (p.name + ".import")).write_text(JSON_IMPORT, encoding="utf-8")
        count += 1
    print(f"staged {count} files into game/assets/ ({args.profile} profile)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
