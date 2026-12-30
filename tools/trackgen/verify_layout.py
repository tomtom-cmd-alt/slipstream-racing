"""Render reference images for every built track and write docs/verification/tracks/summary.json.

Usage:
    python3 tools/trackgen/verify_layout.py [--track id] [--force]

For each track docs/verification/tracks/<id>_reference.png shows:
  * left  – every highway=raceway way in the venue bbox from the cached Overpass response
            (grey) with the chosen loop highlighted (blue, start node = green);
  * right – the generated spline from track.json at the same scale/origin: road band, kerbs
            (red), walls (grey), start line, coloured by elevation;
  * below – a small mosaic of <= 4 OpenStreetMap raster tiles (z15/z16) with the spline
            drawn on top and "© OpenStreetMap contributors" printed on the image.
The title states name, length, OSM ids and |length - official| / official.
"""
from __future__ import annotations

import argparse
import io
import json
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import (M_PER_DEG, OSM_TILE_URL, VERIFY, http_get, load_tracks, out_dir, project, raw_dir)  # noqa: E402

W, H = 1600, 1180
PANEL = (760, 600)
FONT_PATHS = ["/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "/usr/share/fonts/dejavu/DejaVuSans.ttf",
              "/usr/share/fonts/TTF/DejaVuSans.ttf"]


def font(size):
    for p in FONT_PATHS:
        if Path(p).exists():
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def deg2tile(lat, lon, z):
    n = 2 ** z
    x = (lon + 180.0) / 360.0 * n
    y = (1.0 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2.0 * n
    return x, y


def tile_mosaic(track, lat0, lon0, kx, lats, lons, rdir, draw_spline):
    """Fetch (cached) <= 4 OSM tiles covering the track loop and return an RGB image + tile info."""
    s_, w_, n_, e_ = float(lats.min()), float(lons.min()), float(lats.max()), float(lons.max())
    for z in (16, 15, 14, 13, 12):
        x0, y0 = deg2tile(n_, w_, z)
        x1, y1 = deg2tile(s_, e_, z)
        tx0, tx1 = int(math.floor(x0)), int(math.floor(x1))
        ty0, ty1 = int(math.floor(y0)), int(math.floor(y1))
        if (tx1 - tx0 + 1) * (ty1 - ty0 + 1) <= 4:
            break
    tiles = []
    for tx in range(tx0, tx1 + 1):
        for ty in range(ty0, ty1 + 1):
            dest = rdir / "osm_tiles" / f"{z}_{tx}_{ty}.png"
            body, _ = http_get(OSM_TILE_URL.format(z=z, x=tx, y=ty), dest=dest, timeout=30, retries=4,
                               headers={"User-Agent": "SlipstreamTrackgen/1.0 (verification image; contact: trackgen@slipstream.invalid)"})
            tiles.append((tx, ty, Image.open(io.BytesIO(body)).convert("RGB")))
    mosaic = Image.new("RGB", (256 * (tx1 - tx0 + 1), 256 * (ty1 - ty0 + 1)))
    for tx, ty, img in tiles:
        mosaic.paste(img, ((tx - tx0) * 256, (ty - ty0) * 256))
    d = ImageDraw.Draw(mosaic)

    def to_px(lat, lon):
        x, y = deg2tile(lat, lon, z)
        return ((x - tx0) * 256, (y - ty0) * 256)
    pts = [to_px(a, b) for a, b in zip(lats, lons)]
    d.line(pts, fill=(220, 30, 30), width=3)
    return mosaic, {"zoom": z, "tiles": [f"{z}/{tx}/{ty}" for tx, ty, _ in tiles], "attribution": "© OpenStreetMap contributors"}


def render_track(t: dict, force: bool = False) -> dict:
    tid = t["id"]
    rdir = raw_dir(tid)
    odir = out_dir(tid)
    lat0, lon0 = float(t["center_lat"]), float(t["center_lon"])
    kx = M_PER_DEG * math.cos(math.radians(lat0))
    data = json.loads((odir / "track.json").read_text(encoding="utf-8"))
    fc = json.loads((rdir / "centerline.geojson").read_text(encoding="utf-8"))
    cl = fc["properties"]
    loop = np.array([project(c[1], c[0], lat0, lon0) for c in fc["geometry"]["coordinates"]])
    bbox_raw = json.loads((rdir / "overpass_bbox.json").read_text(encoding="utf-8"))
    all_ways = []
    for el in bbox_raw["elements"]:
        if el["type"] == "way" and el.get("geometry"):
            all_ways.append(np.array([project(g["lat"], g["lon"], lat0, lon0) for g in el["geometry"]]))
    sp = np.asarray(data["spline"], dtype=np.float64)
    spline = np.column_stack([sp[:, 0], sp[:, 2]])
    Wd = data["width_m"]

    img = Image.new("RGB", (W, H), (18, 20, 24))
    d = ImageDraw.Draw(img)
    f_title, f_sub, f_small = font(26), font(17), font(14)
    # extent (same for both panels): raw loop + margin
    margin = 60.0
    xmin, ymin = loop.min(axis=0) - margin
    xmax, ymax = loop.max(axis=0) + margin
    scale = min((PANEL[0] - 40) / (xmax - xmin), (PANEL[1] - 40) / (ymax - ymin))

    def panel_xy(p):
        return (p[0] - xmin) * scale, (p[1] - ymin) * scale

    def draw_panel(ox, oy):
        d.rectangle([ox, oy, ox + PANEL[0], oy + PANEL[1]], fill=(30, 33, 38))
    # left: raw OSM raceway ways
    draw_panel(40, 130)
    for wpts in all_ways:
        d.line([(40 + x, 130 + y) for x, y in (panel_xy(p) for p in wpts)], fill=(110, 110, 110), width=3)
    lp = [(40 + x, 130 + y) for x, y in (panel_xy(p) for p in loop)]
    d.line(lp, fill=(70, 150, 255), width=4)
    sx, sy = lp[0]
    d.ellipse([sx - 7, sy - 7, sx + 7, sy + 7], fill=(60, 220, 80))
    d.text((50, 138), f"OSM raceway ways in bbox ({len(all_ways)}, grey); chosen loop ({cl['osm']['way_count']} ways, blue); start node {cl['osm']['start_node_id']}", font=f_small, fill=(220, 220, 220))
    # right: generated spline
    draw_panel(800, 130)
    nrm = np.column_stack([sp[:, 3], sp[:, 5]])
    left = spline + nrm * (Wd / 2)
    right = spline - nrm * (Wd / 2)
    road = [(800 + x, 130 + y) for x, y in (panel_xy(p) for p in left)] + [(800 + x, 130 + y) for x, y in (panel_xy(p) for p in right[::-1])]
    d.polygon(road, fill=(60, 60, 66))
    ymin_, ymax_ = float(sp[:, 1].min()), float(sp[:, 1].max())
    for i in range(len(sp) - 1):
        f = 0.0 if ymax_ == ymin_ else (sp[i, 1] - ymin_) / (ymax_ - ymin_)
        col = (int(60 + 195 * f), int(120 + 100 * (1 - f)), int(255 - 150 * f))
        a = panel_xy(spline[i])
        b = panel_xy(spline[i + 1])
        d.line([(800 + a[0], 130 + a[1]), (800 + b[0], 130 + b[1])], fill=col, width=2)
    # walls (grey) and start line
    for it in data["props"].get("barrier_concrete", [])[:]:
        x, y = panel_xy((it[0], it[2]))
        d.ellipse([800 + x - 1, 130 + y - 1, 800 + x + 1, 130 + y + 1], fill=(200, 200, 200))
    a = panel_xy(left[0])
    b = panel_xy(right[0])
    d.line([(800 + a[0], 130 + a[1]), (800 + b[0], 130 + b[1])], fill=(255, 255, 255), width=3)
    d.text((810, 138), f"generated spline ({len(sp)} rows @ 2 m; colour = elevation {ymin_:.0f}-{ymax_:.0f} m); road {Wd:.0f} m; barriers grey; S/F white", font=f_small, fill=(220, 220, 220))

    # bottom strip: OSM tiles
    lats = np.array([c[1] for c in fc["geometry"]["coordinates"]])
    lons = np.array([c[0] for c in fc["geometry"]["coordinates"]])
    mosaic, tinfo = tile_mosaic(t, lat0, lon0, kx, lats, lons, rdir, None)
    mh = 380
    mosaic = mosaic.resize((int(mosaic.width * mh / mosaic.height), mh), Image.LANCZOS)
    img.paste(mosaic, (40, 760))
    d.rectangle([40, 760, 40 + mosaic.width, 760 + mh], outline=(90, 90, 90))
    d.text((52, 768), "Map data © OpenStreetMap contributors · tiles " + ", ".join(tinfo["tiles"]), font=f_small, fill=(255, 255, 255))
    # summary text block
    lines = [
        f"length {data['length_m']:.0f} m vs official {data['official_length_km']:.3f} km ({data['length_error_pct']:+.2f} %)",
        f"turns detected {data['turns_detected']} / official {data['official_turns']}",
        f"elevation {data['elevation_range_m'][0]:.0f}-{data['elevation_range_m'][1]:.0f} m, max |terrarium - Open-Meteo| {data['elevation_check']['mapzen_vs_open_meteo_max_diff_m']:.1f} m",
        f"props {data['props_total']} ({', '.join(f'{k} {len(v)}' for k, v in sorted(data['props'].items(), key=lambda kv: -len(kv[1]))[:6])}...)",
        f"start: {data['osm']['start_method']}, direction {data['osm']['direction']}" + (" (OSM ways drawn the other way; loop oriented to the real racing direction)" if data["osm"].get("osm_oneway_reversed") else ""),
        f"GLB meshes: {', '.join(f'{k} {v['triangles']}' for k, v in data['glb_meshes'].items())} triangles",
    ]
    yy = 760
    tx = max(640, 40 + mosaic.width + 30)
    for ln in lines:
        d.text((tx, yy), ln, font=f_sub, fill=(225, 225, 225))
        yy += 32
    osm_ids = f"OSM relation {t['osm']['relation_id']}" if t["osm"].get("relation_id") else f"OSM ways {cl['osm']['way_count']} (longest raceway cycle in bbox)"
    d.text((40, 24), f"{data['name']}  —  {data['length_m']:.0f} m  —  {osm_ids}", font=f_title, fill=(255, 255, 255))
    d.text((40, 64), f"{data['country']} · {data['city']} · official {data['official_length_km']:.3f} km / {data['official_turns']} turns "
                     f"({t['official_source']['url']}) · length error {data['length_error_pct']:+.2f} % · generated {data['generated_at']}", font=f_sub, fill=(190, 190, 190))
    VERIFY.mkdir(parents=True, exist_ok=True)
    out = VERIFY / f"{tid}_reference.png"
    img.save(out)
    return {
        "id": tid, "name": data["name"], "country": data["country"],
        "osm": {"relation_id": t["osm"].get("relation_id"), "way_ids": data["osm"]["way_ids"], "start_node_id": data["osm"]["start_node_id"],
                "fetched_at": data["osm"]["fetched_at"], "direction": data["osm"]["direction"], "osm_oneway_reversed": data["osm"]["osm_oneway_reversed"]},
        "length_m": data["length_m"], "official_length_km": data["official_length_km"], "length_error_pct": data["length_error_pct"],
        "turns_detected": data["turns_detected"], "official_turns": data["official_turns"],
        "turns_error_pct": round((data["turns_detected"] - data["official_turns"]) / data["official_turns"] * 100.0, 1),
        "props_total": data["props_total"], "props_by_type": {k: len(v) for k, v in data["props"].items()},
        "elevation_range_m": data["elevation_range_m"],
        "elev_max_diff_vs_open_meteo": data["elevation_check"]["mapzen_vs_open_meteo_max_diff_m"],
        "elev_mean_abs_diff_vs_open_meteo": data["elevation_check"]["mapzen_vs_open_meteo_mean_abs_diff_m"],
        "banking_max_deg": data["banking_max_deg"], "width_m": data["width_m"], "spline_rows": len(sp),
        "glb_bytes": (odir / "track.glb").stat().st_size, "glb_meshes": data["glb_meshes"],
        "reference_image": f"docs/verification/tracks/{tid}_reference.png", "osm_tiles": tinfo,
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--track")
    args = ap.parse_args()
    tracks = load_tracks()
    if args.track:
        tracks = [t for t in tracks if t["id"] == args.track]
    summary_path = VERIFY / "summary.json"
    summary = json.loads(summary_path.read_text(encoding="utf-8")) if summary_path.exists() else {"tracks": []}
    done = {s["id"]: s for s in summary["tracks"]}
    for t in tracks:
        s = render_track(t)
        done[t["id"]] = s
        print(f"rendered {s['reference_image']}  ({s['length_error_pct']:+.2f} %, turns {s['turns_detected']}/{s['official_turns']})")
    summary["tracks"] = [done[t["id"]] for t in load_tracks() if t["id"] in done]
    summary["generated_at"] = __import__("time").strftime("%Y-%m-%dT%H:%M:%SZ", __import__("time").gmtime())
    summary["attribution"] = "© OpenStreetMap contributors (ODbL 1.0); terrain: Mapzen Terrain Tiles (AWS Open Data) / Copernicus DEM"
    summary["notes"] = {
        "length_error_pct": "100 * (spline length - official length) / official length; official lengths are measured on the racing line",
        "turns_detected": "same-sign curvature regions (radius < 250 m, >= 24 m) plus long gentle sweeps; official counts are conventions",
        "elev_max_diff_vs_open_meteo": "max |Mapzen terrarium z14 - Open-Meteo Copernicus DEM| over the OSM centerline nodes",
    }
    summary_path.write_text(json.dumps(summary, indent=1), encoding="utf-8")
    print("wrote", summary_path)


if __name__ == "__main__":
    main()
