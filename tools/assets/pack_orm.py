#!/usr/bin/env python3
"""
pack_orm.py — pixel-exact channel repack of downloaded texture maps into a single
ORM texture (glTF / Godot convention):  R = AO,  G = Roughness,  B = Metalness.

This is a lossless-channel repack of real photographs/scans that were downloaded
from the asset source; no pixel content is generated. Each source map is loaded
as an 8-bit grayscale image and copied bit-for-bit into its channel; the
metalness channel is a constant (0 for non-metals) unless a metalness map is given.

Usage:
  python3 tools/assets/pack_orm.py --ao <ao.jpg|none> --rough <rough.jpg> --out orm.jpg
                                 [--metal 0] [--metal-map <metal.jpg>] [--invert-rough]
                                 [--quality 90]
  python3 tools/assets/pack_orm.py --inputs <ao.jpg> <rough.jpg> [<metal.jpg>] --out orm.jpg
                                 [--quality 90]          (form used by fetch_assets.py "repack")
Options:
  --ao none            use 255 (no occlusion) for the R channel
  --invert-rough       the source map is a *specular* map: G = 255 - specular
  --metal N            constant metalness 0..255 for the B channel (default 0)
  --metal-map FILE     use a grayscale map for the B channel instead of a constant
The output is JPEG quality 90 with 4:4:4 chroma (no subsampling) so the three
independent channels do not bleed into each other.
"""
import argparse
import os
import sys

from PIL import Image


def load_gray(path):
    im = Image.open(path)
    im.load()
    if im.mode != "L":
        # the Poly Haven AO/Rough JPGs are grayscale but may be stored as RGB;
        # taking the red channel is exact for a grey image (R == G == B)
        im = im.split()[0]
    return im


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--ao", help="AO map (grayscale) or 'none'")
    ap.add_argument("--rough", help="roughness map (grayscale)")
    ap.add_argument("--inputs", nargs="+", default=None,
                    help="<ao.jpg> <rough.jpg> [<metal.jpg>] — alternative to --ao/--rough/--metal-map")
    ap.add_argument("--out", required=True)
    ap.add_argument("--metal", type=int, default=0)
    ap.add_argument("--metal-map", default=None)
    ap.add_argument("--invert-rough", action="store_true")
    ap.add_argument("--quality", type=int, default=90)
    a = ap.parse_args()
    if a.inputs:
        if len(a.inputs) < 2:
            sys.exit("--inputs needs <ao.jpg|none> <rough.jpg> [<metal.jpg>]")
        a.ao = a.inputs[0]
        a.rough = a.inputs[1]
        if len(a.inputs) > 2:
            a.metal_map = a.inputs[2]
    if not a.rough:
        sys.exit("--rough (or --inputs) is required")

    rough = load_gray(a.rough)
    size = rough.size
    if a.invert_rough:
        rough = rough.point(lambda v: 255 - v)
    if a.ao.lower() == "none":
        ao = Image.new("L", size, 255)
    else:
        ao = load_gray(a.ao)
        if ao.size != size:
            sys.exit(f"size mismatch: ao {ao.size} vs rough {size}")
    if a.metal_map:
        metal = load_gray(a.metal_map)
        if metal.size != size:
            sys.exit(f"size mismatch: metal {metal.size} vs rough {size}")
    else:
        metal = Image.new("L", size, max(0, min(255, a.metal)))

    out = Image.merge("RGB", (ao, rough, metal))
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    out.save(a.out, "JPEG", quality=a.quality, subsampling=0, optimize=True)
    print(f"wrote {a.out} {size} quality {a.quality} 4:4:4  "
          f"(R=AO {'255' if a.ao.lower() == 'none' else os.path.basename(a.ao)}, "
          f"G={'255-' if a.invert_rough else ''}{os.path.basename(a.rough)}, B=Metal {a.metal if not a.metal_map else os.path.basename(a.metal_map)})")


if __name__ == "__main__":
    main()
