#!/usr/bin/env python3
"""Write docs/ASSET_NOTES_VISUAL.md from tools/assets/manifest_parts/visual.json and the
blender_validate reports. Usage: python3 tools/assets/gen_visual_notes.py (repo root)."""
import json, os
from collections import Counter
REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
man = json.load(open(os.path.join(REPO, "tools/assets/manifest_parts/visual.json")))
assets = man["assets"]
VDIR = os.path.join(REPO, "docs/verification/asset_validation")
total = sum(os.path.getsize(os.path.join(REPO, e["file"])) for e in assets)
cars = [e for e in assets if e["type"] == "model" and "car_id" in e["extra"]]
props = [e for e in assets if e["type"] == "model" and "category" in e["extra"]]
hulls = [e for e in assets if e["id"].endswith("_hull")]
lod1s = [e for e in assets if e["id"].endswith("_lod1")]
tex = [e for e in assets if e["type"] == "texture"]
hdri = [e for e in assets if e["type"] == "hdri"]
ui = [e for e in assets if e["type"] == "ui"]
nval = len(os.listdir(VDIR))

L = []
w = L.append
w("# Asset notes — visual assets (models, textures, HDRIs, icon)\n")
w("Per-source log and per-asset provenance for everything in `tools/assets/manifest_parts/visual.json`. "
  "Licences were verified from the licence text itself (the pack's bundled `License.txt`/`license.txt`/`LICENSE.md`, the repository `LICENSE` file, "
  "or the Poly Haven / Creative Commons legal text), never from a search-engine summary. Every file under `assets/` is either a "
  "byte-identical download or a conversion of downloaded files by `tools/assets/blender_validate.py` / `tools/assets/pack_orm.py`; "
  "no image or mesh was generated, drawn or synthesised. Rejected candidates are listed in `assets/rejections.jsonl`.\n")
w("## Summary\n")
w(f"* {len(assets)} manifest entries: " + ", ".join(f"{k}={v}" for k, v in sorted(Counter(e['type'] for e in assets).items())) + f"; {total/1e6:.1f} MB in total.")
w(f"* Cars: {len(cars)} (`{', '.join(e['id'] for e in cars)}`). Photoreal hero: `car_concept`. Textured toy-styled: `toy_car`. "
  f"Low-poly fallbacks (flagged `extra.cohesion_note = \"low-poly fallback\"`): {sum(1 for e in cars if e['extra'].get('cohesion_note'))}.")
w(f"* Props: {len(props)} ({len(props) - 1} canonical ids plus `grandstand_bleachers`, an extra CC-BY-SA stand). "
  f"{sum(1 for e in props if e['extra'].get('has_normal_map'))} of {len(props)} have a normal map; low-poly fallbacks: "
  f"{', '.join(e['id'] for e in props if e['extra'].get('cohesion_note')) or 'none'}.")
w(f"* Collision hulls: {len(hulls)} (one per car). LOD1 files: {len(lod1s)} (one per prop).")
w(f"* Texture sets: {len(set(e['extra'].get('set_id') for e in tex))} (`asphalt_02`, `asphalt_pit_lane`, `gravel_concrete`, `brown_mud_leaves_01`, `gravel_ground_01`, `concrete_wall_007`, `gravelly_sand`, `puddle_mask`).")
w(f"* HDRIs: {len(hdri)}; UI icon: {len(ui)}. Blender validation reports: {nval} files in `docs/verification/asset_validation/`.\n")
w("## Per-source log\n")
w("| Source | What was fetched | Licence evidence fetched | Result |")
w("|---|---|---|---|")
w("| api.polyhaven.com / dl.polyhaven.org | 11 model glTF sets (1k), 8 texture sets (1k JPG maps), 4 HDRIs (1k), 1 thumbnail render; every file checked against the md5 in the files API (146/146 match) | https://polyhaven.com/license (\"Our assets are all licensed as CC0\") → `licenses/PolyHaven-CC0.txt`; CC0 legal code from creativecommons.org → `licenses/CC0-1.0.txt` | used |")
w("| Khronos glTF-Sample-Assets (raw.githubusercontent.com) | `CarConcept.glb`, `ToyCar.glb`, both `metadata.json` and `README.md` | metadata.json legal: CarConcept CC-BY-4.0 (Eric Chadwick, © 2024 Darmstadt Graphics Group GmbH; README: started from a public-domain model by Unity Fan), ToyCar CC0-1.0 (Guido Odendahl; Eric Chadwick) | used |")
w("| three.js `examples/models/gltf/ferrari.glb` | example HTML, repo LICENSE, GitHub commits for the file, Sketchfab API/oEmbed/search for the credited model | only \"Ferrari 458 Italia model by vicent091036\" + a Sketchfab link; the Sketchfab model returns 404/403 and the three.js MIT licence does not name the model's author | **rejected** (BLOCKERS.md) |")
w("| opengameart.org | 18 archives/pages (cars, cones, tires, bleachers, billboard, racing kits) | each page's \"License(s)\" field; bundled `License.txt`/`license.txt`/`LICENSE.md` where present (Kenney, eracoon, Calinou) | 5 used; the rest rejected or not needed (`assets/rejections.jsonl`) |")
w("| github.com — kayquer/rally-cars-low-poly-3d-models | 6 GLBs, `catalog.json`, `specs/*.json`, `LICENSE`, `CITATION.cff` | `LICENSE` is the full CC0 1.0 text; CITATION.cff author Kayque Rotondo → `licenses/kayquer-RallyCars-CC0.txt` | used (low-poly fallback) |")
w("| github.com — mvb78/3dcity-assets | 3 GLBs, `LICENSE`, `README.md` | `LICENSE`: \"Models and images Copyright (c) 2026 Michael van Bonn … CC BY 4.0\" → `licenses/mvb78-3dcity-assets-CC-BY-4.0.txt` | used (low-poly fallback) |")
w("| github.com — anjalafghan/tata-altroz-3d | `README.md`, `LICENSE` | CC-BY-4.0, but the README states the mesh is built by scripts (\"one mathematical shape\", OpenVDB, \"with help from Claude\") | **rejected**: procedurally generated geometry |")
w("| github.com — cariacou/fisker-ocean-3d | `LICENSE` | Attribution-NonCommercial-ShareAlike 4.0 | **rejected**: NonCommercial |")
w("| quaternius.com | pack pages (`cars.html`, `ultimatevehicles.html`) | pages only link to patreon.com/quaternius; no direct download | **blocked**: login required |")
w("| kenney.nl, ambientcg.com, poly.pizza | — | — | blocked (403 / timeout); Kenney packs were taken from the author's own OpenGameArt uploads with Kenney's `License.txt` inside |")
w("| creativecommons.org | legalcode.txt for CC0-1.0, CC-BY-4.0, CC-BY-3.0, CC-BY-SA-4.0 | — | stored in `licenses/` |")
w("")
w("## Cars\n")
w("Geometry values (`body_size`, `wheelbase_m`, `track_width_m`, `wheel_radius_m`) were measured from the converted mesh in Blender "
  "(axle positions of the WheelFL/FR/RL/RR nodes where the source has separate wheels; otherwise derived from the bounding box). "
  "Physics values (`mass_kg` … `downforce`) are plausible class values; for the kayquer cars mass, power, drive, wheelbase, track and wheel radius come from the author's `specs/<id>.json` "
  "(recorded in `extra.source_physics`). Every car is Y-up, metres, pivot at ground centre, forward −Z, and has a `<car_id>_hull.glb` convex hull.\n")
w("| id | class | source (licence) | tris | normal map | wheels | quality |")
w("|---|---|---|---|---|---|---|")
for e in cars:
    x = e["extra"]
    w(f"| `{e['id']}` | {x['class']} | {e['name']} ({e['license']}) | {x['triangles']:,} | {'yes' if x['has_normal_map'] else 'no'} | "
      f"{'separate nodes' if x['wheel_nodes'] else 'in body mesh (null)'} | {x['quality']} |")
w("")
w("Conversion notes per car:\n")
for e in cars:
    w(f"* **`{e['id']}`** — {e['fetch']['note']}. Hull: {e['extra']['hull_verts']} vertices ({e['extra']['hull_volume_ratio']:.0%} of the true hull volume). "
      f"Attribution: {e['author']}. Source: {e['source_url']}")
w("")
w("## Props\n")
w("Every prop: origin at the base centre (bottom at y = 0), metres, glTF Y-up. LOD1 is ≤ 30 % of LOD0 triangles; "
  "for LOD0 < 2000 triangles the LOD1 file is a copy of LOD0 (allowed by the asset rules) and `extra.lod1_note` says so.\n")
w("| id | category | source (licence) | tris LOD0 / LOD1 | footprint w×d (m) | height (m) | normal / ORM |")
w("|---|---|---|---|---|---|---|")
for e in props:
    x = e["extra"]
    w(f"| `{e['id']}` | {x['category']} | {e['name']} ({e['license']}) | {x['triangles_lod0']:,} / {x['triangles_lod1']:,} | "
      f"{x['footprint_m'][0]:.2f} × {x['footprint_m'][1]:.2f} | {x['height_m']:.2f} | {'yes' if x['has_normal_map'] else 'no'} / {'yes' if x['has_orm'] else 'no'} |")
w("")
w("Conversion notes per prop:\n")
for e in props:
    w(f"* **`{e['id']}`** — {e['fetch']['note']}." + (f" Licence evidence: {e['extra']['license_evidence']}" if e['extra'].get('license_evidence') else "") +
      (f" Cohesion: {e['extra']['cohesion_note']}." if e['extra'].get('cohesion_note') else "") +
      (f" {e['extra']['sharealike']}" if e['extra'].get('sharealike') else ""))
w("")
w("### Why these substitutions\n")
w("* **Trees / boulder**: the Poly Haven sources have 1–7 million triangles each. They were collapse-decimated in Blender to a 150k (trees) / 30k (boulder) LOD0 budget "
  "and a ≤ 30 % LOD1; foliage materials were switched from alpha-blend to alpha-clip for real-time rendering; tangents are not stored for trees (Godot generates them on import). "
  "The geometry is still the scanned/modelled mesh, only simplified. `pine_tree_01` uses variant b because variant a (6.95 M tris) exceeded the build machine's memory.")
w("* **tire_stack**: no CC0/CC-BY tyre-stack model exists on Poly Haven; the stack is four instances of Poly Haven's `old_tyre` at 0.165 m pitch (instancing only — no vertex was added or moved within a tyre).")
w("* **grandstand_seat**: Poly Haven has no stadium seating; `modular_street_seating` (a photoreal park bench) is used, and the real stepped stand `grandstand_bleachers` (flavio, CC-BY-SA 4.0) is shipped as an extra prop for grandstands.")
w("* **marshal_post / sign_start**: no photoreal hut, booth, gantry or sign is licensed-downloadable from the reachable sources (Poly Haven has none; OpenGameArt only has Kenney's flat-shaded kit and a 256-px billboard). "
  "The checkered flag pole (Kenney, CC0) and the billboard (GGBotNet, CC0) are shipped as `low-poly fallback` and logged in BLOCKERS.md.")
w("* **cone_traffic**: Calinou's cone has only 320 triangles but a 2048² photograph-based texture set (diffuse, normal, specular, height); its OBJ ships without an MTL, so the material was assigned from the bundled maps "
  "(roughness = 1 − specular, packed as an ORM texture inside `blender_validate.py`).")
w("")
w("## Texture sets\n")
w("`assets/textures/<set>/{albedo,normal,height}.jpg` are byte-identical copies of the Poly Haven 1k JPGs (Diffuse, NorGL, Displacement); `orm.jpg` is packed by "
  "`tools/assets/pack_orm.py` (R = AO, G = Roughness, B = 0) from the downloaded AO and Rough JPGs (JPEG q90, 4:4:4). The five original maps are kept under `source/` with their own manifest entries.\n")
w("| set | albedo | normal | ORM | height |")
w("|---|---|---|---|---|")
for s in sorted(set(e["extra"].get("set_id") for e in tex if e["extra"].get("set_id") != "puddle_mask")):
    g = {os.path.basename(e["file"]): e for e in tex if e["extra"].get("set_id") == s}
    w(f"| `{s}` | {g['albedo.jpg']['sha256'][:10]}… | {g['normal.jpg']['sha256'][:10]}… | {g['orm.jpg']['sha256'][:10]}… | {g['height.jpg']['sha256'][:10]}… |")
w("")
w("**puddle_mask** (`assets/textures/puddle_mask/puddle.jpg`): Poly Haven has no wet/puddle/wet-asphalt set (all 879 textures were checked by tag, category and condition; none is tagged wet). "
  "The roughness map of `brown_mud_02` was chosen because it has the strongest large-scale contrast of any roughness map analysed "
  "(5th–95th percentile 208–255; 16×16 low-frequency standard deviation 5.5 versus ≤ 2.8 for every other roughness map) and because the scanned surface is wet mud, "
  "so its low-roughness patches are where water stands. The shader must contrast-stretch it (e.g. `smoothstep(0.80, 0.95, mask)`) to carve puddles. "
  "If a height-based mask is preferred, `asphalt_02/height.jpg` (the Displacement map) has the strongest low-frequency structure of all maps.\n")
w("## HDRIs\n")
w("| id | Poly Haven asset | conditions | white balance | authors |")
w("|---|---|---|---|---|")
for e in hdri:
    x = e["extra"]
    a = x.get("attributes", {})
    w(f"| `{e['id']}` | {x['polyhaven_id']} | {a.get('time_of_day')}, {a.get('weather')}, {a.get('contrast')} contrast | {x.get('whitebalance_k')} K | {e['author']} |")
w("")
w("All four are Poly Haven \"pure skies\" (no ground), 1024×512 Radiance .hdr, byte-identical downloads (md5 checked against the files API).\n")
w("## UI icon\n")
w("`assets/ui/icon.png` is Poly Haven's own 512×512 render thumbnail of the CC0 `old_tyre` model (RGBA, square) downloaded byte-for-byte from cdn.polyhaven.com; no crop or edit was needed.\n")
w("## Verification\n")
w("* `blender --background --python tools/assets/blender_validate.py -- --glb <file>` was run on every car and prop GLB; the JSON reports are in `docs/verification/asset_validation/<id>.json` "
  f"({nval} files: triangles, vertices, UV/tangent/normal-map presence, per-material ORM/metallic/roughness, bounding box, wheel nodes, hull and LOD1 counts).")
w("* `python3 tools/assets/check_visual_manifest.py` confirms every `file` in `visual.json` exists with a matching sha256, every `license_file` exists under `licenses/`, "
  "every model has a validation report and nothing under `assets/models|textures|hdri|ui/icon*` is missing from the manifest.")
w("* `fetch_assets.py --rebuild` reproduces each converted file from `fetch.input_urls` + `fetch.args` (flat `NN_<basename>` download layout, `{in_dir}`/`{out}` placeholders, "
  "`--member` for zip archives, `--resolve-flat` for Poly Haven's relative glTF layout). `python3 tools/assets/repro_check.py <id>` re-runs an entry that way; "
  "it was run on `barrier_concrete`, `barrier_concrete_lod1`, `barrier_chainlink`, `cone_traffic`, `cone_traffic_lod1`, `marshal_post`, `tire_stack_lod1`, `tree_island_02`, "
  "`tree_island_02_lod1`, `boulder_01_lod1`, `electricity_pole_lod1`, `car_concept_hull`, `rally_tufao`, `rally_tufao_hull`, `city_coupe_hull`, `toy_car_hull`, `formula_red`, "
  "`grandstand_seat_lod1`, `grandstand_bleachers_lod1` and `sign_start`: all matched the stored sha256.")
w("* `pack_orm.py --inputs <ao> <rough> --out <orm>` (the manifest's `repack` method) reproduces `orm.jpg` byte-for-byte.")
w("* `python3 tools/assets/validate_assets.py` passes for the merged manifest (sha256, licences, coverage, size limits).")
open(os.path.join(REPO, "docs/ASSET_NOTES_VISUAL.md"), "w").write("\n".join(L) + "\n")
print("wrote docs/ASSET_NOTES_VISUAL.md", len(L), "lines")
