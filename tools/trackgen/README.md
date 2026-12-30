# Slipstream track generator

Builds the game's circuits from **real OpenStreetMap geometry and real elevation data**.
Nothing in a track is invented: the centerline is the ordered node list of OSM
`highway=raceway` ways (relation members, or the longest closed cycle of raceway ways in the
venue bbox), heights come from Mapzen Terrarium tiles (cross-checked against Open-Meteo), and
every derived feature (kerbs, gravel traps, walls, banking, props) is a documented function of
that geometry. Full details: [`docs/TRACKGEN.md`](../../docs/TRACKGEN.md).

## Run

```bash
python3 tools/trackgen/fetch_osm.py --all            # OSM -> data/tracks/raw/<id>/ (cached)
python3 tools/trackgen/build_track.py --all         # -> game/data/tracks/<id>/{track.json,track.glb}
python3 tools/trackgen/validate_track.py [--blender]  # contract + GLB checks (Blender 4.5 import optional)
python3 tools/trackgen/verify_layout.py              # -> docs/verification/tracks/<id>_reference.png + summary.json
```

Every script also accepts `--track <id>`. All steps are deterministic; network responses are
cached under `data/tracks/raw/<id>/` and committed, so rebuilding never needs the network.
`--force` on `build_track.py` re-downloads the Open-Meteo cross-check.

Requirements: Python 3.12, `numpy`, `requests`, `Pillow` (`tools/trackgen/requirements.txt`).
No Blender, shapely or pyproj are needed.

## Files

| File | Purpose |
|---|---|
| `tracks.json` | Catalogue of the 14 real circuits: OSM relation id (or bbox discovery), official length/turns with the Wikipedia URL and quoted value, base road width, reference racing direction, flora mix, material → texture-set map |
| `common.py` | Paths, HTTP cache with retries, the local projection, deterministic seeding |
| `fetch_osm.py` | Overpass mirror / OSM API fetch, loop extraction (backtracking way chain), start/finish node, pit lane |
| `elevation.py` | Terrarium tile cache + bilinear sampler, Open-Meteo cross-check |
| `build_track.py` | Spline, elevation, banking, cross-section meshes, walls, props, `track.json` |
| `glb.py` | Minimal glTF 2.0 GLB writer (relative texture URIs, vertex colours on the kerbs) |
| `validate_track.py` | Contract/GLB validator, optional Blender import |
| `verify_layout.py` | Reference images and `summary.json` |

## Data sources and attribution

* Centerlines: © OpenStreetMap contributors, **ODbL 1.0** (`licenses/ODbL-1.0.txt`). Every
  `track.json` carries `attribution` = "© OpenStreetMap contributors (ODbL 1.0); terrain:
  Mapzen Terrain Tiles (AWS Open Data) / Copernicus DEM", the OSM relation/way ids and the
  fetch timestamp.
* Elevation: Mapzen Terrarium tiles (AWS Open Data), zoom 14, decoded as
  `(R*256 + G + B/256) - 32768`; cross-checked with Open-Meteo (Copernicus DEM).
* Official lengths/turns: Wikipedia infoboxes (URL recorded per track).
* Verification images only: OpenStreetMap raster tiles (≤ 4 per track, cached), printed with
  "© OpenStreetMap contributors".

## Coordinates

Local equirectangular plane per track, origin at the catalogue `center_lat/center_lon`:
`x = (lon - lon0) * 111320 * cos(lat0)` (east), `z = -(lat - lat0) * 111320` (south, so `-z`
is north), metres, `y` up. Heading fields (`grid[..][3]`, `start_heading_deg`) are bearings
in the same frame: `atan2(dx, -dz)`, i.e. 0 = north (`-Z`), +90° = east (`+X`); in Godot use
`rotation.y = -heading`. Prop quaternions are true rotations: they turn a model's `-Z`
forward onto the given direction (barriers, fences, seats, signs face the track).

## GLB

One root node `Track` with one child node per mesh. Mesh and material names are exactly
`Road`, `Kerb`, `Grass`, `Sand`, `Walls`, plus optional `PitLane` and `Terrain`. Materials
reference textures by relative URI `../../../assets/textures/<set_id>/{albedo,orm,normal}.jpg`
(never embedded); the mapping mesh → set id is in `tracks.json` and in each `track.json`
under `materials`. The `Kerb` material uses vertex colours (`COLOR_0`, red/white stripes).
