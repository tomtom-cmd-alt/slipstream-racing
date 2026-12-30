# Architecture — Slipstream

One Godot 4.7 project (`game/`) built from a repo-root asset tree (`assets/`) that is
fetched by `tools/assets/fetch_assets.py` from `tools/assets/manifest.json`, and from
real-world track data produced by `tools/trackgen/`. This document is the **contract**
between those three parts; changing a path or field here requires updating all of them.

## 1. Repository map

```
README.md  AI_DISCLOSURE.md  CREDITS.md (generated)  ASSETS.md (generated)  LICENSE
docs/        ART_DIRECTION.md RENDERING.md ARCHITECTURE.md CONTROLS.md VERIFICATION.md BLOCKERS.md
docs/verification/   screenshots (*.png) + perf captures (perf/*.json) + tracks/ reference images
tools/assets/   manifest.json  fetch_assets.py  stage_assets.py  validate_assets.py  generate_credits.py  blender_validate.py
tools/trackgen/ fetch_osm.py  elevation.py  build_track.py  verify_layout.py  tracks.json
tools/setup/    setup_godot.sh  setup_blender.sh (documented reproducible toolchain install)
game/          Godot 4.7 project (project.godot at this level)
assets/        downloaded, hashed, licensed assets (committed)
licenses/      full license texts, one file per license
data/tracks/raw/ cached OSM / elevation responses (committed for reproducibility)
.github/workflows/  ci.yml  release.yml  pages.yml
```

`game/assets/` and `game/.godot/` are **build artefacts** (git-ignored). They are created
by `tools/assets/stage_assets.py` (copy + write `.import` files) and a two-pass
`godot --headless --import` with `tools/assets/fix_extracted_imports.py` in between (textures
that the glTF importer extracts from the car/prop GLBs are downscaled to the texel budget and
re-imported as lossy WebP; the standalone texture sets are staged with the same settings by
`stage_assets.py`, HDRIs stay lossless).

## 2. Asset manifest schema (`tools/assets/manifest.json`)

```json
{
  "version": 1,
  "assets": [
    {
      "id": "car_concept_body",
      "type": "model",
      "file": "assets/models/cars/car_concept/car_concept.glb",
      "name": "Khronos Car Concept (Eric Chadwick, DGG)",
      "author": "Eric Chadwick / Darmstadt Graphics Group GmbH; original CC0 model by Unity Fan",
      "source_url": "https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/CarConcept/glTF-Binary/CarConcept.glb",
      "license": "CC-BY-4.0",
      "license_file": "licenses/CC-BY-4.0.txt",
      "downloaded_at": "2026-12-30T00:00:00Z",
      "sha256": "…",
      "attribution_required": true,
      "fetch": { "method": "direct" },
      "extra": { }
    }
  ]
}
```

* `type` ∈ `model | texture | hdri | audio | music | font | trackdata | ui | lut`.
* `fetch.method` ∈
  * `direct` – HTTP GET of `source_url`, saved byte-for-byte to `file`.
  * `http_get_json` – `source_url` returns JSON; `fetch.select` (dot-path) yields the real
    download URL (used for Poly Haven's API).
  * `zip_member` – download `source_url`, extract `fetch.member` to `file`.
  * `convert` – download `fetch.input_url` to a temp file, run `fetch.tool` (`ffmpeg` or
    `sox`) with `fetch.args` (the strings `{in}` and `{out}` are substituted), write `file`.
  * `glb_extract` – download a GLB and split/convert it via Blender (`blender_validate.py`).
* `sha256` is of the **final file in `assets/`**. `fetch_assets.py --rebuild` deletes and
  re-downloads everything; a hash mismatch, HTTP 404 or missing license file is a hard
  failure (exit 1) with the asset id in the message.
* `extra` carries game metadata. For cars it is the car spec (§4). For props it is
  `{ "lod1_file": "...", "category": "barrier|cone|tree|seat|post|sign|tire" }`. For audio
  it is `{ "loop": true, "kind": "engine|tire|road|kerb|impact|ui|ambience|rain" }`.

### Directory contract

```
assets/models/cars/<car_id>/<car_id>.glb            + textures/*.png|jpg (relative URIs)
assets/models/cars/<car_id>/<car_id>_hull.glb       (convex collision hull, Blender-generated)
assets/models/props/<prop_id>/<prop_id>.glb
assets/models/props/<prop_id>/<prop_id>_lod1.glb
assets/textures/<set_id>/{albedo,normal,orm,height}.{jpg|png}
assets/hdri/<id>.hdr
assets/audio/<kind>/<name>.ogg
assets/music/<id>.ogg
assets/fonts/<id>.ttf
assets/ui/<name>.png
assets/ui/controller_glyphs/{xbox,playstation,nintendo}/<button>.png
assets/lut/<id>.png
```

## 3. Track data contract (output of `tools/trackgen/build_track.py`)

Each track is written to `game/data/tracks/<id>/`:

* `track.json`
  ```json
  {
    "id": "monza", "name": "Autodromo Nazionale Monza", "country": "IT", "city": "Monza",
    "osm": { "type": "relation", "id": 2540927, "tags": {"highway": "raceway"} },
    "elevation_source": "Mapzen Terrarium tiles (AWS Open Data), Copernicus DEM/SRTM",
    "attribution": "© OpenStreetMap contributors, ODbL 1.0; terrain © Mapzen/AWS",
    "length_m": 5793.0, "width_m": 12.0, "laps_default": 5,
    "start_heading_deg": 0.0,
    "spline": [[x,y,z, nx,ny,nz(, banking_deg)], ...],      // centripetal Catmull-Rom, 2 m spacing, meters
    "grid": [[x,y,z,heading_rad], ...],                       // 20 slots, 8 m stagger
    "sectors": [0.33, 0.66],                                  // fractions of spline
    "props": { "<prop_id>": [[x,y,z,qx,qy,qz,qw,s], ...] },
    "glb": "track.glb",
    "bounds": [[minx,miny,minz],[maxx,maxy,maxz]],
    "geo_bounds": [[lat,lon],[lat,lon]]
  }
  ```
* `track.glb` — meshes named `Road`, `Kerb`, `Grass`, `Sand`, `Walls`, `PitLane`, `Terrain`
  (the names are listed in `track.json#glb_meshes`) with PBR materials whose textures are
  relative URIs into `../../../assets/textures/<set>/…` (Poly Haven sets: `asphalt_02`,
  `gravel_concrete`, `brown_mud_leaves_01`, `gravelly_sand`, …; `albedo`/`orm`/`normal`).
  `game/core/track.gd` maps mesh names to surfaces (`road`, `kerb`, `grass`, `sand`, `wall`,
  `pit`) for the per-wheel grip and particle logic.
* Raw OSM XML/JSON and elevation rasters are cached in `data/tracks/raw/<id>/`.

`tools/trackgen/tracks.json` lists the real circuits (OSM ids, names, raceway
relations/ways). Only real `highway=raceway` geometry is accepted; an invented centerline
fails `verify_layout.py`.

## 4. Car spec (`extra` for car models)

```json
{ "car_id": "car_concept", "display_name": "DGG Concept V", "class": "gt",
  "mass_kg": 1280, "power_hp": 520, "torque_nm": 480, "top_speed_kmh": 310,
  "drivetrain": "rwd|awd|fwd", "gears": 6, "wheelbase_m": 2.65, "track_width_m": 1.62,
  "wheel_radius_m": 0.34, "wheel_width_m": 0.28, "wheel_nodes": {"fl":"WheelFL","fr":"WheelFR","rl":"WheelRL","rr":"WheelRR"} | null,
  "engine_sound": "engine_gt", "body_size": [1.95, 1.15, 4.5], "height_offset_m": 0.0,
  "grip": 1.0, "downforce": 1.0, "unlock": {"type":"default|stars|credits","value":0} }
```

`game/core/CarFactory.gd` turns a spec into a `Car` (VehicleBody3D): body mesh from the
GLB, `ConvexPolygonShape3D` from `<car_id>_hull.glb`, four `VehicleWheel3D` nodes placed
from `wheel_nodes` if present, else derived from `body_size`/`wheelbase_m`/`track_width_m`.
Classes: `gt`, `touring`, `open_wheel`, `rally` — each with an engine loop, torque curve
and default setup in `game/data/car_classes.json`.

## 5. Godot project layout

```
game/project.godot              main scene res://ui/screens/MainMenu.tscn, autoloads
game/export_presets.cfg         "Windows Desktop" and "Web" presets
game/autoload/App.gd            app/session state, scene router, settings, pause
game/autoload/AssetDB.gd        loads manifest-derived game/data/*.json (cars, props, audio)
game/autoload/InputManager.gd   device hot-plug, JoyDeviceType → glyph set, deadzones, remap, rumble
game/autoload/SaveSystem.gd     user://profile.json (campaign, unlocks, stars, settings)
game/autoload/AudioDirector.gd  buses, music, engine loop pool, SFX helpers
game/core/   Car.gd CarFactory.gd CarInput*.  AIController.gd  RaceManager.gd  RaceFormat.gd
             Track.gd TrackResource.gd  PropField.gd  CameraRig.gd  SplitScreen.gd
             WeatherController.gd  DayNight.gd  Effects.gd (particles)  PostFX.gd
game/shaders/ sky_clouds.gdshader  road_wet.gdshader  car_paint.gdshader  rain_ripple.gdshader
game/world/  RaceWorld.tscn  Environment presets (game/data/weather/*.tres)
game/ui/     screens/*.tscn+gd  hud/HUD.tscn  theme/  (fonts + panel textures from assets/ui)
game/data/   campaign.json car_classes.json weather_presets.json tracks/<id>/… credits.json
game/tests/  TestRunner.tscn run_tests.gd test_core.gd test_campaign_playthrough.gd test_physics_smoke.gd
game/tools/  screenshot_tour.gd (ScreenshotTour.tscn)  perf_capture.gd (PerfCapture.tscn)  dev/tune_physics.gd
```

### Race session flow

`RaceWorld.tscn` is given a `RaceConfig` (track id, list of entrants = {car_id, is_player,
device_id, ai_skill}, format, laps/time, weather preset, time of day). It builds:
`Track` (loads `track.json` + `track.glb`, builds prop MultiMeshes), spawns cars on the
grid, creates `SplitScreen` viewports for players, and starts `RaceManager`.

`RaceManager` signals: `lap_completed(entrant, lap, time)`, `race_finished(results)`,
`positions_changed(order)`, `countdown_step(n)`. Formats (`RaceFormat.gd`): `circuit`,
`sprint`, `time_trial`, `elimination`, `endurance`, `reverse_grid`, plus weather
modifiers. Results carry `position`, `best_lap`, `total_time`, `stars` (from objectives).

### Campaign

`game/data/campaign.json`: `championships[] → events[]` with `objectives[]`
(`{type: win|podium|fastest_lap|beat_time|clean|finish, value}`), `unlock` requirements,
`reward` credits. `SaveSystem` stores `{ "version":1, "credits":…, "events": {event_id:
{"stars":n,"best_lap":…,"best_position":…}}, "unlocked_cars":[…], "settings": {…} }`.
`game/tests/campaign_playthrough.gd` completes every event through `RaceManager` with
simulated results and asserts the progression unlocks everything.

### Splitscreen

`SplitScreen.gd` builds N `SubViewport`s sharing one `World3D`: layouts `2h` (stacked),
`2v` (side-by-side), `3` (1 top + 2 bottom), `4` (2×2). Each viewport owns a `CameraRig`,
a `HUD` (`CanvasLayer` child of the viewport) and a `PlayerInput` bound to one joypad
device. `PlayerInput` reads **only** `Input.get_joy_*` APIs for its `device_id`; keyboard
actions are never consulted. Per-viewport LOD: each frame the farthest camera distance to
each prop field sets `MultiMeshInstance3D.lod_bias` and `visible_instance_count` ranges.

### Controller support

`InputManager` derives the device family from `Input.get_joy_info(device)` (vendor id and
name; Godot 4.7 has no `Input.get_joy_type`) → `xbox`, `playstation`, `nintendo`, else
`generic`, and picks the glyph folder accordingly (only the Xbox/generic sets exist as
assets — see `docs/BLOCKERS.md`); hot-plug via
`Input.joy_connection_changed`; rumble via `Input.start_joy_vibration`; deadzone and
trigger curves are per-device settings saved in the profile; bindings are remappable in
Settings → Controls and validated on the Controller Test screen (live axes/buttons).

## 6. Build and CI

* `python3 tools/assets/fetch_assets.py [--rebuild]` → `assets/`.
* `python3 tools/trackgen/build_track.py --all` → `game/data/tracks/<id>/`.
* `python3 tools/assets/stage_assets.py` → `game/assets/` + `.import` files.
* `godot --headless --path game --import` → `python3 tools/assets/fix_extracted_imports.py`
  (`--max-cars 1024` for the web profile) → `godot --headless --path game --import`.
* `godot --headless --path game res://tests/TestRunner.tscn` (a `--script` SceneTree script
  cannot resolve the autoloads, so the suite runs through a scene).
* `tools/build.sh [all|windows|web]` runs the whole chain locally.
* `godot --headless --path game --export-release "Windows Desktop" build/windows/Slipstream.exe`.
* `godot --headless --path game --export-release "Web" build/web/index.html`.
* `ci.yml`: `lint` (gdlint/gdformat via `gdtoolkit`), `validate-assets`, `test` (headless
  import + unit tests), `build-web` smoke export.
* `release.yml` (tag `v*`): Windows zip + checksums + CREDITS.md on a GitHub Release.
* `pages.yml` (push to main): web export → `actions/deploy-pages`; the page uses
  no threads (`variant/thread_support=false`), so it needs neither SharedArrayBuffer nor the cross-origin-isolation headers GitHub Pages cannot send.

## 7. Honesty rules for verification

Every screenshot in `docs/verification/` is produced by `game/tools/screenshot_tour.gd`
running the real game under Godot 4.7.2 with the Forward+ renderer on a software Vulkan
driver (lavapipe); the capture script records the exact feature toggles active in
`docs/verification/manifest.json`. Frame-time numbers come from `game/tools/perf_capture.gd`
and are labelled with the renderer and the fact that the capture machine has no GPU;
hardware frame-budget claims are therefore marked **unverified on real hardware** until
measured on one.

## 8. Performance budgets (design targets)

| Scenario | Target | Settings |
|---|---|---|
| Single player, 1080p | 60 fps | high preset, TAA, 12 cars, all effects on |
| Splitscreen 2-up, 1080p | 60 fps | high preset, MSAA 4× + FXAA |
| Splitscreen 3–4-up, 1080p | 60 fps | per-viewport `scaling_3d_scale` 0.8, MSAA 2× |
| Web (WebGL 2.0) | 30 fps at 720p | compatibility renderer, reduced effects (see RENDERING.md) |

Reference hardware: a mid-range discrete GPU (GTX 1660 / RX 5600 class) with a 4-core CPU.
Per-frame budgets: ≤ 2 500 draw calls, ≤ 3 M triangles, ≤ 256 MB of per-frame CPU
allocation. Draw-call and primitive counts are recorded by `game/tools/perf_capture.gd` and
stored with each capture; frame **times** measured on the software rasteriser are labelled as
such and are not evidence that the targets are met.
