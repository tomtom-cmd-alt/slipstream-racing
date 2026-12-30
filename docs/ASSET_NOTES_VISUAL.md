# Asset notes — visual assets (models, textures, HDRIs, icon)

Per-source log and per-asset provenance for everything in `tools/assets/manifest_parts/visual.json`. Licences were verified from the licence text itself (the pack's bundled `License.txt`/`license.txt`/`LICENSE.md`, the repository `LICENSE` file, or the Poly Haven / Creative Commons legal text), never from a search-engine summary. Every file under `assets/` is either a byte-identical download or a conversion of downloaded files by `tools/assets/blender_validate.py` / `tools/assets/pack_orm.py`; no image or mesh was generated, drawn or synthesised. Rejected candidates are listed in `assets/rejections.jsonl`.

## Summary

* 125 manifest entries: hdri=4, model=56, texture=64, ui=1; 277.7 MB in total.
* Cars: 12 (`car_concept, toy_car, rally_tufao, rally_redemoinho, rally_bonanca, rally_jararaca, rally_ametista, rally_sertao, city_sedan_sports, city_coupe, city_hatchback_sports, formula_red`). Photoreal hero: `car_concept`. Textured toy-styled: `toy_car`. Low-poly fallbacks (flagged `extra.cohesion_note = "low-poly fallback"`): 10.
* Props: 16 (15 canonical ids plus `grandstand_bleachers`, an extra CC-BY-SA stand). 13 of 16 have a normal map; low-poly fallbacks: marshal_post, sign_start.
* Collision hulls: 12 (one per car). LOD1 files: 16 (one per prop).
* Texture sets: 8 (`asphalt_02`, `asphalt_pit_lane`, `gravel_concrete`, `brown_mud_leaves_01`, `gravel_ground_01`, `concrete_wall_007`, `gravelly_sand`, `puddle_mask`).
* HDRIs: 4; UI icon: 1. Blender validation reports: 28 files in `docs/verification/asset_validation/`.

## Per-source log

| Source | What was fetched | Licence evidence fetched | Result |
|---|---|---|---|
| api.polyhaven.com / dl.polyhaven.org | 11 model glTF sets (1k), 8 texture sets (1k JPG maps), 4 HDRIs (1k), 1 thumbnail render; every file checked against the md5 in the files API (146/146 match) | https://polyhaven.com/license ("Our assets are all licensed as CC0") → `licenses/PolyHaven-CC0.txt`; CC0 legal code from creativecommons.org → `licenses/CC0-1.0.txt` | used |
| Khronos glTF-Sample-Assets (raw.githubusercontent.com) | `CarConcept.glb`, `ToyCar.glb`, both `metadata.json` and `README.md` | metadata.json legal: CarConcept CC-BY-4.0 (Eric Chadwick, © 2024 Darmstadt Graphics Group GmbH; README: started from a public-domain model by Unity Fan), ToyCar CC0-1.0 (Guido Odendahl; Eric Chadwick) | used |
| three.js `examples/models/gltf/ferrari.glb` | example HTML, repo LICENSE, GitHub commits for the file, Sketchfab API/oEmbed/search for the credited model | only "Ferrari 458 Italia model by vicent091036" + a Sketchfab link; the Sketchfab model returns 404/403 and the three.js MIT licence does not name the model's author | **rejected** (BLOCKERS.md) |
| opengameart.org | 18 archives/pages (cars, cones, tires, bleachers, billboard, racing kits) | each page's "License(s)" field; bundled `License.txt`/`license.txt`/`LICENSE.md` where present (Kenney, eracoon, Calinou) | 5 used; the rest rejected or not needed (`assets/rejections.jsonl`) |
| github.com — kayquer/rally-cars-low-poly-3d-models | 6 GLBs, `catalog.json`, `specs/*.json`, `LICENSE`, `CITATION.cff` | `LICENSE` is the full CC0 1.0 text; CITATION.cff author Kayque Rotondo → `licenses/kayquer-RallyCars-CC0.txt` | used (low-poly fallback) |
| github.com — mvb78/3dcity-assets | 3 GLBs, `LICENSE`, `README.md` | `LICENSE`: "Models and images Copyright (c) 2026 Michael van Bonn … CC BY 4.0" → `licenses/mvb78-3dcity-assets-CC-BY-4.0.txt` | used (low-poly fallback) |
| github.com — anjalafghan/tata-altroz-3d | `README.md`, `LICENSE` | CC-BY-4.0, but the README states the mesh is built by scripts ("one mathematical shape", OpenVDB, "with help from Claude") | **rejected**: procedurally generated geometry |
| github.com — cariacou/fisker-ocean-3d | `LICENSE` | Attribution-NonCommercial-ShareAlike 4.0 | **rejected**: NonCommercial |
| quaternius.com | pack pages (`cars.html`, `ultimatevehicles.html`) | pages only link to patreon.com/quaternius; no direct download | **blocked**: login required |
| kenney.nl, ambientcg.com, poly.pizza | — | — | blocked (403 / timeout); Kenney packs were taken from the author's own OpenGameArt uploads with Kenney's `License.txt` inside |
| creativecommons.org | legalcode.txt for CC0-1.0, CC-BY-4.0, CC-BY-3.0, CC-BY-SA-4.0 | — | stored in `licenses/` |

## Cars

Geometry values (`body_size`, `wheelbase_m`, `track_width_m`, `wheel_radius_m`) were measured from the converted mesh in Blender (axle positions of the WheelFL/FR/RL/RR nodes where the source has separate wheels; otherwise derived from the bounding box). Physics values (`mass_kg` … `downforce`) are plausible class values; for the kayquer cars mass, power, drive, wheelbase, track and wheel radius come from the author's `specs/<id>.json` (recorded in `extra.source_physics`). Every car is Y-up, metres, pivot at ground centre, forward −Z, and has a `<car_id>_hull.glb` convex hull.

| id | class | source (licence) | tris | normal map | wheels | quality |
|---|---|---|---|---|---|---|
| `car_concept` | gt | Khronos Car Concept (Eric Chadwick, DGG) (CC-BY-4.0) | 145,419 | yes | separate nodes | photoreal PBR |
| `toy_car` | touring | Khronos Toy Car (Guido Odendahl, Eric Chadwick) (CC0-1.0) | 91,331 | yes | in body mesh (null) | textured PBR (toy-styled) |
| `rally_tufao` | rally | Tufão (1986 hatchback) — Kayque Rotondo, Rally Cars Low Poly 3D Models (CC0-1.0) | 4,184 | no | separate nodes | low-poly fallback |
| `rally_redemoinho` | rally | Redemoinho 22 (1994 coupe) — Kayque Rotondo, Rally Cars Low Poly 3D Models (CC0-1.0) | 4,138 | no | separate nodes | low-poly fallback |
| `rally_bonanca` | rally | Bonança (2000 wagon) — Kayque Rotondo, Rally Cars Low Poly 3D Models (CC0-1.0) | 3,894 | no | separate nodes | low-poly fallback |
| `rally_jararaca` | rally | Jararaca 30 (1995 cross-country pickup) — Kayque Rotondo, Rally Cars Low Poly 3D Models (CC0-1.0) | 3,626 | no | separate nodes | low-poly fallback |
| `rally_ametista` | rally | Ametista 16 (2009 hatchback) — Kayque Rotondo, Rally Cars Low Poly 3D Models (CC0-1.0) | 3,982 | no | separate nodes | low-poly fallback |
| `rally_sertao` | rally | Sertão (1982 cross-country SUV) — Kayque Rotondo, Rally Cars Low Poly 3D Models (CC0-1.0) | 4,414 | no | separate nodes | low-poly fallback |
| `city_sedan_sports` | touring | Sportlimousine (sedan-sports) — Michael van Bonn, 3dcity-assets (CC-BY-4.0) | 2,118 | no | in body mesh (null) | low-poly fallback |
| `city_coupe` | touring | Coupé — Michael van Bonn, 3dcity-assets (CC-BY-4.0) | 2,072 | no | in body mesh (null) | low-poly fallback |
| `city_hatchback_sports` | touring | Sportlicher Kompaktwagen (hatchback-sports) — Michael van Bonn, 3dcity-assets (CC-BY-4.0) | 2,032 | no | in body mesh (null) | low-poly fallback |
| `formula_red` | open_wheel | Formula Car, red (eracoon Racing Assets v1) (CC0-1.0) | 1,554 | no | in body mesh (null) | low-poly fallback |

Conversion notes per car:

* **`car_concept`** — default KHR_materials_variants material 'Carmine Candy' kept (the other two variants were never assigned and are dropped on export); cameras and non-mesh nodes removed; rotated 180° so the car faces -Z; tyre/rim/brake meshes grouped per wheel into WheelFL/FR/RL/RR with the origin on the axle; everything else joined into 'Body'; LOD0 collapse-decimated from 213,347 to <=150k triangles; convex hull of the body. Hull: 111 vertices (87% of the true hull volume). Attribution: Eric Chadwick / Darmstadt Graphics Group GmbH (© 2024, CC-BY-4.0); started from a public-domain model by Unity Fan. Source: https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/CarConcept/glTF-Binary/CarConcept.glb
* **`toy_car`** — kept the 'ToyCar' and 'Glass' meshes (the showcase 'Fabric' ground and 8 cameras were dropped); scaled x105 so the 3.8 cm toy is 4.03 m long; rotated 180° to face -Z; wheels are part of the single body mesh (wheel_nodes null); convex hull of the body. Hull: 105 vertices (82% of the true hull volume). Attribution: Guido Odendahl (initial car model); Eric Chadwick (extensions and scene composition). Source: https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/ToyCar/glTF-Binary/ToyCar.glb
* **`rally_tufao`** — 'Shadow' flat quad dropped; rotated 180° so the car faces -Z (source faces +Z); four separate wheels renamed WheelFL/FR/RL/RR with the origin on the axle; doors/hood/tailgate/interior joined into 'Body'; convex hull of the body. Hull: 64 vertices (99% of the true hull volume). Attribution: Kayque Rotondo (kayquer). Source: https://raw.githubusercontent.com/kayquer/rally-cars-low-poly-3d-models/main/models/rally_hatchback_tufao.glb
* **`rally_redemoinho`** — 'Shadow' flat quad dropped; rotated 180° so the car faces -Z (source faces +Z); four separate wheels renamed WheelFL/FR/RL/RR with the origin on the axle; doors/hood/tailgate/interior joined into 'Body'; convex hull of the body. Hull: 61 vertices (99% of the true hull volume). Attribution: Kayque Rotondo (kayquer). Source: https://raw.githubusercontent.com/kayquer/rally-cars-low-poly-3d-models/main/models/rally_coupe_redemoinho.glb
* **`rally_bonanca`** — 'Shadow' flat quad dropped; rotated 180° so the car faces -Z (source faces +Z); four separate wheels renamed WheelFL/FR/RL/RR with the origin on the axle; doors/hood/tailgate/interior joined into 'Body'; convex hull of the body. Hull: 53 vertices (94% of the true hull volume). Attribution: Kayque Rotondo (kayquer). Source: https://raw.githubusercontent.com/kayquer/rally-cars-low-poly-3d-models/main/models/rally_wagon_bonanca.glb
* **`rally_jararaca`** — 'Shadow' flat quad dropped; rotated 180° so the car faces -Z (source faces +Z); four separate wheels renamed WheelFL/FR/RL/RR with the origin on the axle; doors/hood/tailgate/interior joined into 'Body'; convex hull of the body. Hull: 64 vertices (99% of the true hull volume). Attribution: Kayque Rotondo (kayquer). Source: https://raw.githubusercontent.com/kayquer/rally-cars-low-poly-3d-models/main/models/rally_pickup_jararaca.glb
* **`rally_ametista`** — 'Shadow' flat quad dropped; rotated 180° so the car faces -Z (source faces +Z); four separate wheels renamed WheelFL/FR/RL/RR with the origin on the axle; doors/hood/tailgate/interior joined into 'Body'; convex hull of the body. Hull: 62 vertices (99% of the true hull volume). Attribution: Kayque Rotondo (kayquer). Source: https://raw.githubusercontent.com/kayquer/rally-cars-low-poly-3d-models/main/models/rally_hatchback_ametista.glb
* **`rally_sertao`** — 'Shadow' flat quad dropped; rotated 180° so the car faces -Z (source faces +Z); four separate wheels renamed WheelFL/FR/RL/RR with the origin on the axle; doors/hood/tailgate/interior joined into 'Body'; convex hull of the body. Hull: 61 vertices (99% of the true hull volume). Attribution: Kayque Rotondo (kayquer). Source: https://raw.githubusercontent.com/kayquer/rally-cars-low-poly-3d-models/main/models/rally_suv_sertao.glb
* **`city_sedan_sports`** — rotated 90° so the car faces -Z (source length axis is +X with the lamps at +X); parts joined into 'Body'; flat-colour materials without textures or UVs; wheels are part of the body mesh (wheel_nodes null); convex hull of the body. Hull: 64 vertices (96% of the true hull volume). Attribution: Michael van Bonn (3dcity.live). Source: https://raw.githubusercontent.com/mvb78/3dcity-assets/main/models/vehicles/sedan-sports.glb
* **`city_coupe`** — rotated 90° so the car faces -Z (source length axis is +X with the lamps at +X); parts joined into 'Body'; flat-colour materials without textures or UVs; wheels are part of the body mesh (wheel_nodes null); convex hull of the body. Hull: 60 vertices (96% of the true hull volume). Attribution: Michael van Bonn (3dcity.live). Source: https://raw.githubusercontent.com/mvb78/3dcity-assets/main/models/vehicles/coupe.glb
* **`city_hatchback_sports`** — rotated 90° so the car faces -Z (source length axis is +X with the lamps at +X); parts joined into 'Body'; flat-colour materials without textures or UVs; wheels are part of the body mesh (wheel_nodes null); convex hull of the body. Hull: 62 vertices (97% of the true hull volume). Attribution: Michael van Bonn (3dcity.live). Source: https://raw.githubusercontent.com/mvb78/3dcity-assets/main/models/vehicles/hatchback-sports.glb
* **`formula_red`** — archive extracted in-tool (--member obj/car-formula-red.obj); . Hull: 52 vertices (100% of the true hull volume). Attribution: eracoon (racoon-media.nl). Source: https://opengameart.org/sites/default/files/racing_assets_v1_oga.zip

## Props

Every prop: origin at the base centre (bottom at y = 0), metres, glTF Y-up. LOD1 is ≤ 30 % of LOD0 triangles; for LOD0 < 2000 triangles the LOD1 file is a copy of LOD0 (allowed by the asset rules) and `extra.lod1_note` says so.

| id | category | source (licence) | tris LOD0 / LOD1 | footprint w×d (m) | height (m) | normal / ORM |
|---|---|---|---|---|---|---|
| `barrier_concrete` | barrier | Concrete Road Barrier 02 (Poly Haven) (CC0-1.0) | 23,822 / 6,788 | 1.56 × 0.44 | 1.11 | yes / yes |
| `barrier_chainlink` | barrier | Modular Chainlink Fence — double panel (Poly Haven) (CC0-1.0) | 3,054 / 869 | 1.91 × 0.05 | 2.37 | yes / yes |
| `tire_stack` | tire | Tyre Stack — four stacked Old Tyre instances (Poly Haven) (CC0-1.0) | 11,520 / 3,280 | 0.60 × 0.60 | 0.66 | yes / yes |
| `tree_fir_01` | tree | Fir Tree 01 — variant a (Poly Haven) (CC0-1.0) | 145,500 / 41,768 | 6.31 × 6.19 | 18.87 | yes / yes |
| `tree_pine_01` | tree | Pine Tree 01 — variant b (Poly Haven) (CC0-1.0) | 145,500 / 42,344 | 7.20 × 7.57 | 14.85 | yes / yes |
| `tree_island_01` | tree | Island Tree 01 (Poly Haven) (CC0-1.0) | 145,500 / 41,467 | 4.75 × 4.82 | 5.03 | yes / yes |
| `tree_island_02` | tree | Island Tree 02 (Poly Haven) (CC0-1.0) | 145,500 / 41,467 | 4.20 × 4.07 | 3.41 | yes / yes |
| `grandstand_seat` | seat | Modular Street Seating — double bench with backrest (Poly Haven) (CC0-1.0) | 11,646 / 3,313 | 2.45 × 0.67 | 0.87 | yes / yes |
| `flood_light` | light | Flood Lights — standing double A (Poly Haven) (CC0-1.0) | 11,758 / 3,348 | 0.78 × 1.28 | 1.79 | yes / yes |
| `boulder_01` | rock | Boulder 01 (Poly Haven) (CC0-1.0) | 29,099 / 8,292 | 1.27 × 1.84 | 1.01 | yes / yes |
| `grass_medium_01` | grass | Grass Medium 01 — mid tuft a (Poly Haven) (CC0-1.0) | 2,287 / 651 | 0.22 × 0.22 | 0.22 | yes / yes |
| `electricity_pole` | pole | Modular Electricity Poles — preset 01 (Poly Haven) (CC0-1.0) | 31,932 / 9,085 | 1.20 × 1.96 | 6.13 | yes / yes |
| `cone_traffic` | cone | Traffic Cone (Calinou, OpenGameArt) (CC0-1.0) | 320 / 320 | 0.68 × 0.68 | 0.75 | yes / yes |
| `marshal_post` | post | Checkered Flag on Pole (Kenney Racing Kit) (CC0-1.0) | 30 / 30 | 0.57 × 0.06 | 3.66 | no / no |
| `sign_start` | sign | Billboard 3D (GGBotNet, OpenGameArt) (CC0-1.0) | 500 / 500 | 3.56 × 1.49 | 4.79 | no / no |
| `grandstand_bleachers` | seat | Bleachers (flavio, OpenGameArt) (CC-BY-SA-4.0) | 6,060 / 1,727 | 1.01 × 5.00 | 1.50 | no / yes |

Conversion notes per prop:

* **`barrier_concrete`** — 1k glTF set converted to a single GLB: origin at base centre, AO channel wired to glTF occlusion, LOD1 decimated to <=30 % of LOD0.
* **`barrier_chainlink`** — kept kit node 'modular_chainlink_fence_double' (1.91 m x 2.37 m panel with its post); wire material switched from BLEND to alpha-clip (MASK); AO wired; LOD1 decimated.
* **`tire_stack`** — the single CC0 tyre mesh (0.6 m diameter, 0.165 m wide) laid flat (--rotate-x 90) and instanced 4x at 0.165 m pitch with --array: pure instancing of the imported geometry, no new geometry is created; AO wired; LOD1 decimated from a welded copy.
* **`tree_fir_01`** — kept node fir_tree_01_a_LOD0; foliage material switched from BLEND to alpha-clip; LOD0 collapse-decimated to a 150k-triangle budget (source has 1–4 M triangles); LOD1 decimated to <=30 % of LOD0.
* **`tree_pine_01`** — kept node pine_tree_01_b_LOD0; foliage material switched from BLEND to alpha-clip; LOD0 collapse-decimated to a 150k-triangle budget (source has 1–4 M triangles); LOD1 decimated to <=30 % of LOD0.
* **`tree_island_01`** — kept node island_tree_01_LOD0; foliage material switched from BLEND to alpha-clip; LOD0 collapse-decimated to a 150k-triangle budget (source has 1–4 M triangles); LOD1 decimated to <=30 % of LOD0.
* **`tree_island_02`** — kept node island_tree_02_LOD0; foliage material switched from BLEND to alpha-clip; LOD0 collapse-decimated to a 150k-triangle budget (source has 1–4 M triangles); LOD1 decimated to <=30 % of LOD0.
* **`grandstand_seat`** — bench assembled from the Poly Haven kit at the authored positions: seat, seat_back, back_support_l/r, suspended_support_01, crossbar, arm_rest_01/02 and legs_single; legs_single is instanced a second time (+2.32 m in x) so both armrests stand on the same leg part (the kit's 'legs_double' belongs to the backless bench). Instancing only — no new geometry; AO wired; LOD1 decimated.
* **`flood_light`** — kept the 9 parts of 'flood_lights_standing_double_a_' (tripod twin work light, 1.79 m); AO wired; LOD1 decimated.
* **`boulder_01`** — LOD0 collapse-decimated from 66,122 to a 30k-triangle budget; LOD1 decimated from a welded copy to <=30 % of LOD0.
* **`grass_medium_01`** — kept tuft 'grass_medium_01_mid_a_LOD0' (2,287 triangles); alpha-clip; AO wired; LOD1 decimated.
* **`electricity_pole`** — kept the 27 parts of preset 'preset_01_' (wooden pole with transformer, 6.1 m); AO wired; LOD1 decimated.
* **`cone_traffic`** — archive extracted in-tool (--member cone01/model.obj); OBJ ships without .mtl: material assigned in Blender from the bundled textures (diffuse.jpg base colour, normal.jpg normal map, ORM packed in-tool as R=255 G=255-specular.jpg B=0); scaled 0.3409 so the cone is 0.75 m tall; LOD1 is a copy (LOD0 < 2000 triangles). Licence evidence: OpenGameArt page https://opengameart.org/content/traffic-cone lists License(s): CC0 (author Calinou); cone01.zip bundles cone01/LICENSE.md (CC0 1.0) and README.md 'Copyright (c) 2015 Calinou, CC0 1.0 Universal'.
* **`marshal_post`** — archive extracted in-tool (--member Models/OBJ format/flagCheckers.obj); flag-pole piece of Kenney Racing Kit scaled 0.3 (3.66 m pole); LOD1 is a copy (LOD0 < 2000 triangles). Licence evidence: OpenGameArt page https://opengameart.org/content/racing-kit lists License(s): CC0 (author Kenney); Racing Kit (1.2).zip bundles Kenney's own License.txt (CC0), stored as licenses/Kenney-RacingKit-CC0.txt. Cohesion: low-poly fallback.
* **`sign_start`** — archive extracted in-tool (--member Billboard.obj); OBJ scaled 0.1 (4.8 m tall); 256 px textures; LOD1 is a copy (LOD0 < 2000 triangles). Licence evidence: OpenGameArt page https://opengameart.org/content/billboard-3d lists License(s): CC0 (author GGBotNet). No licence file inside billboard3d_v1.1.zip. Cohesion: low-poly fallback.
* **`grandstand_bleachers`** — archive extracted in-tool (--member bleachers/bleachers.gltf); authored at 10x scale: scaled 0.1 (5.0 m long, 1.5 m high stepped stand); base colour + metal/roughness textures; no normal/AO map in the source glTF; LOD1 decimated. Licence evidence: OpenGameArt page https://opengameart.org/content/bleachers lists License(s): CC-BY-SA 4.0, CC-BY-SA 3.0, GPL 3.0, GPL 2.0 (author flavio); CC-BY-SA 4.0 chosen. No licence file inside bleachers.zip. This GLB is a derivative of a CC-BY-SA 4.0 work and is distributed under the same licence (CC-BY-SA 4.0); it is a separate asset and is not covered by the repository's MIT licence.

### Why these substitutions

* **Trees / boulder**: the Poly Haven sources have 1–7 million triangles each. They were collapse-decimated in Blender to a 150k (trees) / 30k (boulder) LOD0 budget and a ≤ 30 % LOD1; foliage materials were switched from alpha-blend to alpha-clip for real-time rendering; tangents are not stored for trees (Godot generates them on import). The geometry is still the scanned/modelled mesh, only simplified. `pine_tree_01` uses variant b because variant a (6.95 M tris) exceeded the build machine's memory.
* **tire_stack**: no CC0/CC-BY tyre-stack model exists on Poly Haven; the stack is four instances of Poly Haven's `old_tyre` at 0.165 m pitch (instancing only — no vertex was added or moved within a tyre).
* **grandstand_seat**: Poly Haven has no stadium seating; `modular_street_seating` (a photoreal park bench) is used, and the real stepped stand `grandstand_bleachers` (flavio, CC-BY-SA 4.0) is shipped as an extra prop for grandstands.
* **marshal_post / sign_start**: no photoreal hut, booth, gantry or sign is licensed-downloadable from the reachable sources (Poly Haven has none; OpenGameArt only has Kenney's flat-shaded kit and a 256-px billboard). The checkered flag pole (Kenney, CC0) and the billboard (GGBotNet, CC0) are shipped as `low-poly fallback` and logged in BLOCKERS.md.
* **cone_traffic**: Calinou's cone has only 320 triangles but a 2048² photograph-based texture set (diffuse, normal, specular, height); its OBJ ships without an MTL, so the material was assigned from the bundled maps (roughness = 1 − specular, packed as an ORM texture inside `blender_validate.py`).

## Texture sets

`assets/textures/<set>/{albedo,normal,height}.jpg` are byte-identical copies of the Poly Haven 1k JPGs (Diffuse, NorGL, Displacement); `orm.jpg` is packed by `tools/assets/pack_orm.py` (R = AO, G = Roughness, B = 0) from the downloaded AO and Rough JPGs (JPEG q90, 4:4:4). The five original maps are kept under `source/` with their own manifest entries.

| set | albedo | normal | ORM | height |
|---|---|---|---|---|
| `asphalt_02` | 1aa5ce99f5… | 42a1c381b5… | 200c3017cf… | 9e651a0fdb… |
| `asphalt_pit_lane` | 8aad5097f6… | a215356a11… | 861d4aad1d… | 8c760ab68b… |
| `brown_mud_leaves_01` | c598c555f1… | 8dd5166ddc… | 8c07aefb33… | 8b0974a739… |
| `concrete_wall_007` | 1a5ff668a6… | cccb184190… | 80fb5399d5… | 1164303214… |
| `gravel_concrete` | 3d4a5160e8… | 43d762a41c… | c39e2767a5… | 9567710244… |
| `gravel_ground_01` | c3a12b0e3a… | 3a832b2727… | a94e8a45e9… | 9c496aef8c… |
| `gravelly_sand` | bc1624594c… | 7ccb08525d… | 128c09f0ad… | 46ee8adede… |

**puddle_mask** (`assets/textures/puddle_mask/puddle.jpg`): Poly Haven has no wet/puddle/wet-asphalt set (all 879 textures were checked by tag, category and condition; none is tagged wet). The roughness map of `brown_mud_02` was chosen because it has the strongest large-scale contrast of any roughness map analysed (5th–95th percentile 208–255; 16×16 low-frequency standard deviation 5.5 versus ≤ 2.8 for every other roughness map) and because the scanned surface is wet mud, so its low-roughness patches are where water stands. The shader must contrast-stretch it (e.g. `smoothstep(0.80, 0.95, mask)`) to carve puddles. If a height-based mask is preferred, `asphalt_02/height.jpg` (the Displacement map) has the strongest low-frequency structure of all maps.

## HDRIs

| id | Poly Haven asset | conditions | white balance | authors |
|---|---|---|---|---|
| `hdri_sky_clear` | kloofendal_48d_partly_cloudy_puresky | midday, partly_cloudy, high contrast | 5400 K | Greg Zaal, Jarod Guest |
| `hdri_sky_overcast` | kloofendal_overcast_puresky | afternoon, overcast, low contrast | 5303 K | Greg Zaal |
| `hdri_sky_golden` | kloppenheim_06_puresky | sunset, partly_cloudy, low contrast | 5319 K | Greg Zaal, Jarod Guest |
| `hdri_sky_night` | kloppenheim_02_puresky | night, clear, high contrast | 3776 K | Greg Zaal, Jarod Guest |

All four are Poly Haven "pure skies" (no ground), 1024×512 Radiance .hdr, byte-identical downloads (md5 checked against the files API).

## UI icon

`assets/ui/icon.png` is Poly Haven's own 512×512 render thumbnail of the CC0 `old_tyre` model (RGBA, square) downloaded byte-for-byte from cdn.polyhaven.com; no crop or edit was needed.

## Verification

* `blender --background --python tools/assets/blender_validate.py -- --glb <file>` was run on every car and prop GLB; the JSON reports are in `docs/verification/asset_validation/<id>.json` (28 files: triangles, vertices, UV/tangent/normal-map presence, per-material ORM/metallic/roughness, bounding box, wheel nodes, hull and LOD1 counts).
* `python3 tools/assets/check_visual_manifest.py` confirms every `file` in `visual.json` exists with a matching sha256, every `license_file` exists under `licenses/`, every model has a validation report and nothing under `assets/models|textures|hdri|ui/icon*` is missing from the manifest.
* `fetch_assets.py --rebuild` reproduces each converted file from `fetch.input_urls` + `fetch.args` (flat `NN_<basename>` download layout, `{in_dir}`/`{out}` placeholders, `--member` for zip archives, `--resolve-flat` for Poly Haven's relative glTF layout). `python3 tools/assets/repro_check.py <id>` re-runs an entry that way; it was run on `barrier_concrete`, `barrier_concrete_lod1`, `barrier_chainlink`, `cone_traffic`, `cone_traffic_lod1`, `marshal_post`, `tire_stack_lod1`, `tree_island_02`, `tree_island_02_lod1`, `boulder_01_lod1`, `electricity_pole_lod1`, `car_concept_hull`, `rally_tufao`, `rally_tufao_hull`, `city_coupe_hull`, `toy_car_hull`, `formula_red`, `grandstand_seat_lod1`, `grandstand_bleachers_lod1` and `sign_start`: all matched the stored sha256.
* `pack_orm.py --inputs <ao> <rough> --out <orm>` (the manifest's `repack` method) reproduces `orm.jpg` byte-for-byte.
* `python3 tools/assets/validate_assets.py` passes for the merged manifest (sha256, licences, coverage, size limits).
